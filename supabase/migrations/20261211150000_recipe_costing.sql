-- RD-11.02 (FR-12, FR-13, FE-023, FE-024, FT-09, FT-11, BRD-055): rendimiento por ingrediente y costo teórico de una versión
-- de receta. Solo lectura sobre el promedio ponderado de la sucursal; insumos y empaques (ADR-023, decisión 2).
-- Un costo desconocido nunca se trata como cero: la línea queda sin costo y el resultado marcado incompleto.

-- postgres is not a superuser on the managed platform: it replaces functions owned by the writer role only as a member.
GRANT tavora_inventory_writer TO postgres;

-- Net quantity (qty) stays the quantity that ends in the product; gross = net / yield (FE-023). The yield applies once.
ALTER TABLE inventory.recipe_lines
  ADD COLUMN ingredient_yield numeric(7,6) NOT NULL DEFAULT 1 CHECK (ingredient_yield>0 AND ingredient_yield<=1);
GRANT UPDATE (ingredient_yield) ON inventory.recipe_lines TO tavora_inventory_writer;

CREATE OR REPLACE FUNCTION inventory.set_recipe_draft(
  p_tenant_id uuid,p_branch_id uuid,p_version_id uuid,p_expected_version bigint,p_yield_qty text,p_yield_unit text,
  p_instructions text,p_lines jsonb,p_subrecipes jsonb,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('set_recipe_draft',p_version_id,p_expected_version,p_yield_qty,
    p_yield_unit,p_instructions,p_lines,p_subrecipes));
  prior jsonb;
  actor uuid;
  yield numeric;
  unit uuid;
  v record;
  e jsonb;
  v_item uuid;
  line_yield numeric;
  kept uuid[] := '{}';
  line_unit uuid;
  next_row bigint;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'recipes.manage',true,p_operation_id,'set_recipe_draft',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  yield := inventory.inv_decimal(p_yield_qty);
  IF p_version_id IS NULL OR p_expected_version IS NULL OR yield IS NULL OR yield<=0 OR p_yield_unit IS NULL
    OR (p_instructions IS NOT NULL AND char_length(p_instructions)>2000)
    OR p_lines IS NULL OR jsonb_typeof(p_lines)<>'array' OR jsonb_array_length(p_lines)>60
    OR p_subrecipes IS NULL OR jsonb_typeof(p_subrecipes)<>'array' OR jsonb_array_length(p_subrecipes)>30 THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT u.id INTO unit FROM inventory.units u WHERE u.code=p_yield_unit;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  SELECT x.status,x.row_version INTO v FROM inventory.recipe_versions x
  WHERE x.tenant_id=p_tenant_id AND x.id=p_version_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF v.status<>'draft' THEN RAISE EXCEPTION 'inventory_recipe_published' USING ERRCODE='PT409'; END IF;
  IF v.row_version<>p_expected_version THEN RAISE EXCEPTION 'inventory_version_conflict' USING ERRCODE='PT409'; END IF;

  -- Upsert the item lines and remove the ones that are gone (a line referenced by a modifier adjustment cannot go).
  FOR e IN SELECT value FROM jsonb_array_elements(p_lines)
  LOOP
    v_item := (e->>'itemId')::uuid;
    SELECT u.id INTO line_unit FROM inventory.units u WHERE u.code=e->>'unit';
    line_yield := COALESCE(inventory.inv_decimal(e->>'yield'),1);
    IF v_item IS NULL OR NOT FOUND OR inventory.inv_decimal(e->>'qty')<=0 OR v_item=ANY(kept)
      OR line_yield<=0 OR line_yield>1 THEN
      RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
    END IF;
    kept := kept || v_item;
    INSERT INTO inventory.recipe_lines (tenant_id,recipe_version_id,stock_item_id,unit_id,qty,ingredient_yield)
    VALUES (p_tenant_id,p_version_id,v_item,line_unit,inventory.inv_decimal(e->>'qty'),line_yield)
    ON CONFLICT (tenant_id,recipe_version_id,stock_item_id) DO UPDATE
      SET qty=EXCLUDED.qty,unit_id=EXCLUDED.unit_id,ingredient_yield=EXCLUDED.ingredient_yield;
  END LOOP;
  DELETE FROM inventory.recipe_lines l WHERE l.tenant_id=p_tenant_id AND l.recipe_version_id=p_version_id
    AND NOT (l.stock_item_id=ANY(kept));
  DELETE FROM inventory.recipe_subrecipes s WHERE s.tenant_id=p_tenant_id AND s.recipe_version_id=p_version_id;
  FOR e IN SELECT value FROM jsonb_array_elements(p_subrecipes)
  LOOP
    SELECT u.id INTO line_unit FROM inventory.units u WHERE u.code=e->>'unit';
    IF NOT FOUND OR inventory.inv_decimal(e->>'qty')<=0 OR (e->>'mode') NOT IN ('stored','virtual') THEN
      RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
    END IF;
    INSERT INTO inventory.recipe_subrecipes (tenant_id,recipe_version_id,subrecipe_version_id,qty,unit_id,mode)
    VALUES (p_tenant_id,p_version_id,(e->>'versionId')::uuid,inventory.inv_decimal(e->>'qty'),line_unit,e->>'mode');
  END LOOP;
  PERFORM inventory.validate_recipe_components(p_tenant_id,p_version_id);
  yield := inventory.inv_decimal(p_yield_qty);
  UPDATE inventory.recipe_versions x SET yield_qty=yield,yield_unit_id=unit,instructions=NULLIF(btrim(p_instructions),''),
    row_version=x.row_version+1
  WHERE x.tenant_id=p_tenant_id AND x.id=p_version_id RETURNING x.row_version INTO next_row;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.recipe_draft','recipe_versions',p_version_id,
    jsonb_build_object('lines',jsonb_array_length(p_lines),'subrecipes',jsonb_array_length(p_subrecipes),
      'yield',p_yield_qty,'unit',p_yield_unit),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'set_recipe_draft',hash,
    jsonb_build_object('versionId',p_version_id,'status','draft','rowVersion',next_row));
EXCEPTION
  WHEN invalid_text_representation OR numeric_value_out_of_range OR invalid_parameter_value THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  WHEN foreign_key_violation THEN
    RAISE EXCEPTION 'inventory_recipe_component_unavailable' USING ERRCODE='PT409';
  WHEN unique_violation THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
END;
$$;

CREATE OR REPLACE FUNCTION inventory.new_recipe_revision(
  p_tenant_id uuid,p_branch_id uuid,p_recipe_id uuid,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('new_recipe_revision',p_recipe_id));
  prior jsonb;
  actor uuid;
  base record;
  version uuid := gen_random_uuid();
  next_revision integer;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'recipes.manage',true,p_operation_id,'new_recipe_revision',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_recipe_id IS NULL THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  actor := inventory.inv_actor(p_tenant_id);
  PERFORM pg_advisory_xact_lock(hashtextextended('inventory.recipe:' || p_tenant_id || ':' || p_recipe_id,0));
  PERFORM 1 FROM inventory.recipes r WHERE r.tenant_id=p_tenant_id AND r.id=p_recipe_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF EXISTS (SELECT FROM inventory.recipe_versions v WHERE v.tenant_id=p_tenant_id AND v.recipe_id=p_recipe_id
    AND v.status='draft') THEN
    RAISE EXCEPTION 'inventory_recipe_draft_exists' USING ERRCODE='PT409';
  END IF;
  SELECT v.id,v.yield_qty,v.yield_unit_id,v.instructions INTO base FROM inventory.recipe_versions v
  WHERE v.tenant_id=p_tenant_id AND v.recipe_id=p_recipe_id AND v.status='published'
  ORDER BY v.revision DESC LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_invalid_state' USING ERRCODE='PT409'; END IF;
  SELECT COALESCE(max(v.revision),0)+1 INTO next_revision FROM inventory.recipe_versions v
  WHERE v.tenant_id=p_tenant_id AND v.recipe_id=p_recipe_id;
  INSERT INTO inventory.recipe_versions (id,tenant_id,recipe_id,revision,yield_qty,yield_unit_id,instructions,status,created_by)
  VALUES (version,p_tenant_id,p_recipe_id,next_revision,base.yield_qty,base.yield_unit_id,base.instructions,'draft',actor);
  INSERT INTO inventory.recipe_lines (tenant_id,recipe_version_id,stock_item_id,unit_id,qty,ingredient_yield)
  SELECT l.tenant_id,version,l.stock_item_id,l.unit_id,l.qty,l.ingredient_yield FROM inventory.recipe_lines l
  WHERE l.tenant_id=p_tenant_id AND l.recipe_version_id=base.id;
  INSERT INTO inventory.recipe_subrecipes (tenant_id,recipe_version_id,subrecipe_version_id,qty,unit_id,mode)
  SELECT s.tenant_id,version,s.subrecipe_version_id,s.qty,s.unit_id,s.mode FROM inventory.recipe_subrecipes s
  WHERE s.tenant_id=p_tenant_id AND s.recipe_version_id=base.id;
  INSERT INTO inventory.modifier_recipe_adjustments (tenant_id,recipe_version_id,option_id,target_item_id,
    replacement_item_id,operation,qty,unit_id)
  SELECT a.tenant_id,version,a.option_id,a.target_item_id,a.replacement_item_id,a.operation,a.qty,a.unit_id
  FROM inventory.modifier_recipe_adjustments a WHERE a.tenant_id=p_tenant_id AND a.recipe_version_id=base.id;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.recipe_revision','recipe_versions',version,
    jsonb_build_object('recipeId',p_recipe_id,'revision',next_revision,'basedOn',base.id),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'new_recipe_revision',hash,
    jsonb_build_object('recipeId',p_recipe_id,'versionId',version,'revision',next_revision,'status','draft','rowVersion',1));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'inventory_recipe_draft_exists' USING ERRCODE='PT409';
END;
$$;

CREATE OR REPLACE FUNCTION inventory.get_recipe_version(p_tenant_id uuid,p_branch_id uuid,p_version_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  v record;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'recipes.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'recipes.manage',p_branch_id)
    OR api.has_permission(p_tenant_id,'recipes.publish',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT x.id,x.recipe_id,x.revision,x.status,x.yield_qty,x.row_version,x.instructions,x.published_at,
    r.name,r.variant_id,r.output_item_id,u.code yield_unit
  INTO v FROM inventory.recipe_versions x
  JOIN inventory.recipes r ON r.tenant_id=x.tenant_id AND r.id=x.recipe_id
  LEFT JOIN inventory.units u ON u.id=x.yield_unit_id
  WHERE x.tenant_id=p_tenant_id AND x.id=p_version_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  RETURN jsonb_build_object('versionId',v.id,'recipeId',v.recipe_id,'name',v.name,'variantId',v.variant_id,
    'outputItemId',v.output_item_id,'revision',v.revision,'status',v.status,'rowVersion',v.row_version,
    'yieldQty',trim_scale(v.yield_qty)::text,'yieldUnit',v.yield_unit,'instructions',v.instructions,
    'publishedAt',v.published_at,
    'versions',(SELECT jsonb_agg(jsonb_build_object('versionId',o.id,'revision',o.revision,'status',o.status)
      ORDER BY o.revision) FROM inventory.recipe_versions o WHERE o.tenant_id=p_tenant_id AND o.recipe_id=v.recipe_id),
    'lines',(SELECT COALESCE(jsonb_agg(jsonb_build_object('itemId',i.id,'sku',i.sku,'name',i.name,
      'qty',trim_scale(l.qty)::text,'yield',trim_scale(l.ingredient_yield)::text,'unit',u.code) ORDER BY i.sku),'[]'::jsonb)
      FROM inventory.recipe_lines l JOIN inventory.stock_items i ON i.tenant_id=l.tenant_id AND i.id=l.stock_item_id
      JOIN inventory.units u ON u.id=l.unit_id WHERE l.tenant_id=p_tenant_id AND l.recipe_version_id=p_version_id),
    'subrecipes',(SELECT COALESCE(jsonb_agg(jsonb_build_object('versionId',sv.id,'recipeId',sr.id,'name',sr.name,
      'revision',sv.revision,'qty',trim_scale(s.qty)::text,'unit',u.code,'mode',s.mode) ORDER BY sr.name,sv.revision),'[]'::jsonb)
      FROM inventory.recipe_subrecipes s
      JOIN inventory.recipe_versions sv ON sv.tenant_id=s.tenant_id AND sv.id=s.subrecipe_version_id
      JOIN inventory.recipes sr ON sr.tenant_id=sv.tenant_id AND sr.id=sv.recipe_id
      JOIN inventory.units u ON u.id=s.unit_id WHERE s.tenant_id=p_tenant_id AND s.recipe_version_id=p_version_id));
END;
$$;

-- ---------------------------------------------------------------- costing
CREATE FUNCTION inventory.recipe_cost(p_tenant_id uuid,p_branch_id uuid,p_version_id uuid,p_depth integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  v record;
  l record;
  s record;
  sub jsonb;
  lines jsonb := '[]'::jsonb;
  total numeric := 0;
  complete boolean := true;
  gross numeric;
  base_qty numeric;
  val numeric;
  costed numeric;
  avg_cost numeric;
  line_cost numeric;
  source text;
  portion numeric;
BEGIN
  IF p_depth>8 THEN RAISE EXCEPTION 'inventory_recipe_too_deep' USING ERRCODE='PT409'; END IF;
  SELECT x.id,x.recipe_id,x.status,x.yield_qty,r.name,r.output_item_id,u.code yield_unit,u.factor yield_factor
  INTO v FROM inventory.recipe_versions x
  JOIN inventory.recipes r ON r.tenant_id=x.tenant_id AND r.id=x.recipe_id
  LEFT JOIN inventory.units u ON u.id=x.yield_unit_id
  WHERE x.tenant_id=p_tenant_id AND x.id=p_version_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;

  FOR l IN
    SELECT i.id,i.sku,i.name,c.qty,c.ingredient_yield y,lu.code unit,lu.factor lf,bu.factor bf
    FROM inventory.recipe_lines c
    JOIN inventory.stock_items i ON i.tenant_id=c.tenant_id AND i.id=c.stock_item_id
    JOIN inventory.units lu ON lu.id=c.unit_id
    JOIN inventory.units bu ON bu.id=i.base_unit_id
    WHERE c.tenant_id=p_tenant_id AND c.recipe_version_id=p_version_id
    ORDER BY i.sku
  LOOP
    gross := l.qty/l.y;
    base_qty := gross*l.lf/l.bf;
    SELECT sum(x.value),sum(x.costed_qty) INTO val,costed FROM inventory.stock_valuations x
    WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.stock_item_id=l.id AND x.costed_qty>0;
    avg_cost := CASE WHEN costed>0 THEN val/costed END;
    line_cost := CASE WHEN avg_cost IS NULL THEN NULL ELSE round(base_qty*avg_cost,8) END;
    IF line_cost IS NULL THEN complete := false; ELSE total := total+line_cost; END IF;
    lines := lines || jsonb_build_object('kind','item','itemId',l.id,'sku',l.sku,'name',l.name,
      'qty',trim_scale(l.qty)::text,'yield',trim_scale(l.y)::text,'grossQty',trim_scale(round(gross,6))::text,
      'unit',l.unit,'unitCost',CASE WHEN avg_cost IS NULL THEN NULL ELSE trim_scale(round(avg_cost,8))::text END,
      'cost',CASE WHEN line_cost IS NULL THEN NULL ELSE trim_scale(line_cost)::text END,
      'source',CASE WHEN line_cost IS NULL THEN 'unknown' ELSE 'inventory' END);
  END LOOP;

  FOR s IN
    SELECT sv.id version_id,sr.name,sv.revision,sr.output_item_id,c.qty,c.mode,su.code unit,su.factor sf,
      sv.yield_qty sub_yield,yu.factor sub_yield_factor,oi.base_unit_id,ou.factor out_factor
    FROM inventory.recipe_subrecipes c
    JOIN inventory.recipe_versions sv ON sv.tenant_id=c.tenant_id AND sv.id=c.subrecipe_version_id
    JOIN inventory.recipes sr ON sr.tenant_id=sv.tenant_id AND sr.id=sv.recipe_id
    JOIN inventory.units su ON su.id=c.unit_id
    LEFT JOIN inventory.units yu ON yu.id=sv.yield_unit_id
    LEFT JOIN inventory.stock_items oi ON oi.tenant_id=sr.tenant_id AND oi.id=sr.output_item_id
    LEFT JOIN inventory.units ou ON ou.id=oi.base_unit_id
    WHERE c.tenant_id=p_tenant_id AND c.recipe_version_id=p_version_id
    ORDER BY sr.name,sv.revision
  LOOP
    line_cost := NULL;
    source := 'unknown';
    -- A stored sub-recipe is bought from its own stock when that stock has a cost.
    IF s.mode='stored' AND s.output_item_id IS NOT NULL THEN
      SELECT sum(x.value),sum(x.costed_qty) INTO val,costed FROM inventory.stock_valuations x
      WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.stock_item_id=s.output_item_id AND x.costed_qty>0;
      IF costed>0 THEN
        line_cost := round(s.qty*s.sf/s.out_factor*(val/costed),8);
        source := 'inventory';
      END IF;
    END IF;
    -- Otherwise its theoretical cost, in proportion to what the recipe yields.
    IF line_cost IS NULL AND s.sub_yield_factor IS NOT NULL THEN
      sub := inventory.recipe_cost(p_tenant_id,p_branch_id,s.version_id,p_depth+1);
      IF (sub->>'complete')::boolean THEN
        portion := s.qty*s.sf/s.sub_yield_factor/s.sub_yield;
        line_cost := round((sub->>'total')::numeric*portion,8);
        source := 'recipe';
      END IF;
    END IF;
    IF line_cost IS NULL THEN complete := false; ELSE total := total+line_cost; END IF;
    lines := lines || jsonb_build_object('kind','subrecipe','versionId',s.version_id,'name',s.name,'revision',s.revision,
      'mode',s.mode,'qty',trim_scale(s.qty)::text,'unit',s.unit,
      'cost',CASE WHEN line_cost IS NULL THEN NULL ELSE trim_scale(line_cost)::text END,'source',source);
  END LOOP;

  RETURN jsonb_build_object('versionId',v.id,'recipeId',v.recipe_id,'name',v.name,'status',v.status,
    'yieldQty',trim_scale(v.yield_qty)::text,'yieldUnit',v.yield_unit,
    'total',trim_scale(round(total,8))::text,'complete',complete,
    'costPerYield',CASE WHEN complete THEN trim_scale(round(total/v.yield_qty,8))::text END,
    'lines',lines);
END;
$$;

CREATE FUNCTION inventory.get_recipe_cost(p_tenant_id uuid,p_branch_id uuid,p_version_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  -- Cost comes from the stock valuation, so it needs both a recipe permission and stock reading (as the valuation reads do).
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
      OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id))
    OR NOT (api.has_permission(p_tenant_id,'recipes.read',p_branch_id)
      OR api.has_permission(p_tenant_id,'recipes.manage',p_branch_id)
      OR api.has_permission(p_tenant_id,'recipes.publish',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  RETURN inventory.recipe_cost(p_tenant_id,p_branch_id,p_version_id,0);
END;
$$;

GRANT CREATE ON SCHEMA inventory TO tavora_inventory_writer;
ALTER FUNCTION inventory.recipe_cost(uuid,uuid,uuid,integer) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.get_recipe_cost(uuid,uuid,uuid) OWNER TO tavora_inventory_writer;
REVOKE CREATE ON SCHEMA inventory FROM tavora_inventory_writer;
REVOKE ALL ON FUNCTION inventory.recipe_cost(uuid,uuid,uuid,integer),inventory.get_recipe_cost(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION inventory.get_recipe_cost(uuid,uuid,uuid) TO authenticated;
REVOKE tavora_inventory_writer FROM postgres;

CREATE FUNCTION api.get_recipe_cost(p_tenant_id uuid,p_branch_id uuid,p_version_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.get_recipe_cost(p_tenant_id,p_branch_id,p_version_id) $$;
REVOKE ALL ON FUNCTION api.get_recipe_cost(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.get_recipe_cost(uuid,uuid,uuid) TO authenticated;

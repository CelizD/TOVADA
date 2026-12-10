-- RD-11.01 (FR-12, FR-13, AT-12, AT-13, AT-X08, BRD-020, BRD-021, BRD-055, SECX-019): recipe authoring.
-- Versioned recipes with sub-recipes pinned to a published version, no cycles, compatible units and an immutable
-- published version. Commands run as the restricted inventory writer behind api.* wrappers. Cost, yield loss and
-- production are later cuts (RD-11.02 to RD-11.04). ADR-023.

-- postgres is not a superuser on the managed platform: it replaces functions owned by the writer role only as a member.
GRANT tavora_inventory_writer TO postgres;

-- recipes.publish already exists since phase 04; only the read and draft permissions are new.
INSERT INTO core.permissions (code,description) VALUES
  ('recipes.read','Consultar recetas y subrecetas'),
  ('recipes.manage','Crear y editar borradores de recetas');
CREATE POLICY onboarding_read_recipe_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code IN ('recipes.read','recipes.manage','recipes.publish'));
CREATE OR REPLACE FUNCTION core.grant_cash_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id,created_by)
  SELECT NEW.tenant_id,NEW.id,id,NEW.created_by FROM core.permissions
  WHERE code IN ('cash.read','cash.open','cash.adjust','cash.close','payments.capture',
    'refunds.request','refunds.approve','refunds.execute','finance.read','finance.post',
    'tables.read','tables.manage','tables.assign','reservations.read','reservations.write',
    'reservations.override','stations.manage','kds.read','kds.operate','kds.recover',
    'warehouses.manage','stock.manage','stock.read','stock.move','stock.adjust','stock.approve',
    'recipes.read','recipes.manage','recipes.publish')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active'
  AND p.code IN ('recipes.read','recipes.manage','recipes.publish')
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

-- ---------------------------------------------------------------- expand-only schema changes
ALTER TABLE inventory.recipes
  ALTER COLUMN variant_id DROP NOT NULL,
  ADD COLUMN output_item_id uuid,
  ADD COLUMN created_by uuid,
  ADD COLUMN created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  ADD CONSTRAINT recipe_destination CHECK (variant_id IS NOT NULL OR output_item_id IS NOT NULL),
  ADD CONSTRAINT recipe_output_unique UNIQUE (tenant_id,output_item_id),
  ADD CONSTRAINT recipe_output_item FOREIGN KEY (tenant_id,output_item_id) REFERENCES inventory.stock_items(tenant_id,id);
CREATE INDEX recipe_output_item_idx ON inventory.recipes(tenant_id,output_item_id) WHERE output_item_id IS NOT NULL;

ALTER TABLE inventory.recipe_versions
  ADD COLUMN yield_unit_id uuid REFERENCES inventory.units(id),
  ADD COLUMN instructions text CHECK (instructions IS NULL OR char_length(instructions)<=2000),
  ADD COLUMN row_version bigint NOT NULL DEFAULT 1 CHECK (row_version>0),
  ADD COLUMN created_by uuid,
  ADD COLUMN created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  ADD COLUMN published_by uuid;
CREATE UNIQUE INDEX recipe_one_draft ON inventory.recipe_versions(tenant_id,recipe_id) WHERE status='draft';
CREATE INDEX recipe_version_unit ON inventory.recipe_versions(yield_unit_id) WHERE yield_unit_id IS NOT NULL;

CREATE TABLE inventory.recipe_subrecipes (
  tenant_id uuid NOT NULL,
  recipe_version_id uuid NOT NULL,
  subrecipe_version_id uuid NOT NULL,
  qty numeric(20,6) NOT NULL CHECK (qty>0),
  unit_id uuid NOT NULL REFERENCES inventory.units(id),
  mode text NOT NULL CHECK (mode IN ('stored','virtual')),
  PRIMARY KEY (tenant_id,recipe_version_id,subrecipe_version_id),
  CHECK (recipe_version_id<>subrecipe_version_id),
  FOREIGN KEY (tenant_id,recipe_version_id) REFERENCES inventory.recipe_versions(tenant_id,id),
  FOREIGN KEY (tenant_id,subrecipe_version_id) REFERENCES inventory.recipe_versions(tenant_id,id)
);
CREATE INDEX recipe_subrecipe_child ON inventory.recipe_subrecipes(tenant_id,subrecipe_version_id);
CREATE INDEX recipe_subrecipe_unit ON inventory.recipe_subrecipes(unit_id);

-- A stored sub-recipe is produced beforehand and consumed as its finished item; a virtual one is exploded into its
-- components. A line is one or the other, never both (BRD-021): the primary key allows one row per sub-recipe version.

-- ---------------------------------------------------------------- guards
CREATE FUNCTION inventory.recipe_reaches(p_tenant_id uuid,p_version_id uuid,p_recipe_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$
  WITH RECURSIVE walk(version_id) AS (
    SELECT s.subrecipe_version_id FROM inventory.recipe_subrecipes s
    WHERE s.tenant_id=p_tenant_id AND s.recipe_version_id=p_version_id
    UNION
    SELECT s.subrecipe_version_id FROM walk w JOIN inventory.recipe_subrecipes s
      ON s.tenant_id=p_tenant_id AND s.recipe_version_id=w.version_id
  )
  SELECT EXISTS (SELECT FROM walk w JOIN inventory.recipe_versions v
    ON v.tenant_id=p_tenant_id AND v.id=w.version_id WHERE v.recipe_id=p_recipe_id)
$$;

CREATE FUNCTION inventory.guard_recipe_subrecipe() RETURNS trigger
LANGUAGE plpgsql SET search_path=''
AS $$
DECLARE
  parent_recipe uuid;
  child record;
BEGIN
  SELECT v.recipe_id INTO parent_recipe FROM inventory.recipe_versions v
  WHERE v.tenant_id=NEW.tenant_id AND v.id=NEW.recipe_version_id;
  SELECT v.recipe_id,v.status,r.output_item_id INTO child
  FROM inventory.recipe_versions v JOIN inventory.recipes r ON r.tenant_id=v.tenant_id AND r.id=v.recipe_id
  WHERE v.tenant_id=NEW.tenant_id AND v.id=NEW.subrecipe_version_id;
  IF parent_recipe IS NULL OR NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF child.status<>'published' THEN RAISE EXCEPTION 'inventory_recipe_unpublished' USING ERRCODE='PT409'; END IF;
  IF child.recipe_id=parent_recipe OR inventory.recipe_reaches(NEW.tenant_id,NEW.subrecipe_version_id,parent_recipe) THEN
    RAISE EXCEPTION 'inventory_recipe_cycle' USING ERRCODE='PT409';
  END IF;
  IF NEW.mode='stored' AND child.output_item_id IS NULL THEN
    RAISE EXCEPTION 'inventory_recipe_not_storable' USING ERRCODE='PT409';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER guard_recipe_subrecipe BEFORE INSERT ON inventory.recipe_subrecipes
  FOR EACH ROW EXECUTE FUNCTION inventory.guard_recipe_subrecipe();
CREATE TRIGGER published_recipe_subrecipes BEFORE INSERT OR UPDATE OR DELETE ON inventory.recipe_subrecipes
  FOR EACH ROW EXECUTE FUNCTION inventory.protect_recipe_components();

-- ---------------------------------------------------------------- RLS and grants for the writer
ALTER TABLE inventory.recipe_subrecipes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON inventory.recipe_subrecipes FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON inventory.recipes,inventory.recipe_versions,inventory.recipe_lines,inventory.recipe_subrecipes,
  inventory.modifier_recipe_adjustments TO tavora_inventory_writer;
GRANT INSERT (id,tenant_id,variant_id,output_item_id,name,created_by) ON inventory.recipes TO tavora_inventory_writer;
GRANT DELETE ON inventory.recipes TO tavora_inventory_writer;
GRANT INSERT (id,tenant_id,recipe_id,revision,yield_qty,yield_unit_id,instructions,status,created_by)
  ON inventory.recipe_versions TO tavora_inventory_writer;
GRANT UPDATE (yield_qty,yield_unit_id,instructions,row_version,status,published_at,published_by)
  ON inventory.recipe_versions TO tavora_inventory_writer;
GRANT DELETE ON inventory.recipe_versions TO tavora_inventory_writer;
GRANT INSERT,DELETE ON inventory.recipe_lines,inventory.recipe_subrecipes,inventory.modifier_recipe_adjustments
  TO tavora_inventory_writer;
GRANT UPDATE (qty,unit_id) ON inventory.recipe_lines TO tavora_inventory_writer;

CREATE POLICY rec_recipe_read ON inventory.recipes FOR SELECT TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=recipes.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY rec_recipe_insert ON inventory.recipes FOR INSERT TO tavora_inventory_writer
  WITH CHECK (api.has_permission(tenant_id,'recipes.manage',NULL));
CREATE POLICY rec_recipe_delete ON inventory.recipes FOR DELETE TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'recipes.manage',NULL));
CREATE POLICY rec_version_read ON inventory.recipe_versions FOR SELECT TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=recipe_versions.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY rec_version_insert ON inventory.recipe_versions FOR INSERT TO tavora_inventory_writer
  WITH CHECK (api.has_permission(tenant_id,'recipes.manage',NULL));
CREATE POLICY rec_version_update ON inventory.recipe_versions FOR UPDATE TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'recipes.manage',NULL) OR api.has_permission(tenant_id,'recipes.publish',NULL))
  WITH CHECK (api.has_permission(tenant_id,'recipes.manage',NULL) OR api.has_permission(tenant_id,'recipes.publish',NULL));
CREATE POLICY rec_version_delete ON inventory.recipe_versions FOR DELETE TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'recipes.manage',NULL));
CREATE POLICY rec_line_read ON inventory.recipe_lines FOR SELECT TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=recipe_lines.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY rec_line_insert ON inventory.recipe_lines FOR INSERT TO tavora_inventory_writer
  WITH CHECK (api.has_permission(tenant_id,'recipes.manage',NULL));
CREATE POLICY rec_line_update ON inventory.recipe_lines FOR UPDATE TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'recipes.manage',NULL))
  WITH CHECK (api.has_permission(tenant_id,'recipes.manage',NULL));
CREATE POLICY rec_line_delete ON inventory.recipe_lines FOR DELETE TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'recipes.manage',NULL));
CREATE POLICY rec_sub_read ON inventory.recipe_subrecipes FOR SELECT TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=recipe_subrecipes.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY rec_sub_insert ON inventory.recipe_subrecipes FOR INSERT TO tavora_inventory_writer
  WITH CHECK (api.has_permission(tenant_id,'recipes.manage',NULL));
CREATE POLICY rec_sub_delete ON inventory.recipe_subrecipes FOR DELETE TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'recipes.manage',NULL));
CREATE POLICY rec_adjustment_read ON inventory.modifier_recipe_adjustments FOR SELECT TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=modifier_recipe_adjustments.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY rec_adjustment_insert ON inventory.modifier_recipe_adjustments FOR INSERT TO tavora_inventory_writer
  WITH CHECK (api.has_permission(tenant_id,'recipes.manage',NULL));
CREATE POLICY rec_adjustment_delete ON inventory.modifier_recipe_adjustments FOR DELETE TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'recipes.manage',NULL));

ALTER POLICY audit_inventory ON ops.audit_events
  WITH CHECK (action IN ('inventory.warehouse_create','inventory.warehouse_update','inventory.warehouse_archive',
      'inventory.item_create','inventory.item_archive','inventory.lot_create','inventory.lot_status',
      'inventory.balance_open','inventory.limits','inventory.receipt','inventory.issue','inventory.policy',
      'inventory.count_open','inventory.count_close','inventory.adjustment_request','inventory.adjustment_decide',
      'inventory.recipe_create','inventory.recipe_draft','inventory.recipe_revision','inventory.recipe_publish',
      'inventory.recipe_discard')
    AND resource_type IN ('warehouses','stock_items','lots','stock_balances','stock_limits','stock_movements',
      'stock_policies','stock_counts','stock_adjustments','recipes','recipe_versions')
    AND result='applied' AND reason_code='inventory' AND actor_user_id=(SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=audit_events.tenant_id
      AND m.id=audit_events.actor_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND (api.has_permission(tenant_id,'warehouses.manage',branch_id) OR api.has_permission(tenant_id,'stock.manage',branch_id)
      OR api.has_permission(tenant_id,'stock.move',branch_id) OR api.has_permission(tenant_id,'stock.adjust',branch_id)
      OR api.has_permission(tenant_id,'stock.approve',branch_id)
      OR api.has_permission(tenant_id,'recipes.manage',branch_id) OR api.has_permission(tenant_id,'recipes.publish',branch_id)));

-- ---------------------------------------------------------------- shared validation
-- Checks that every component of a version is usable: active stock items, unit dimensions compatible with the
-- item (or with the finished item / yield of a sub-recipe) and published, acyclic sub-recipes.
CREATE FUNCTION inventory.validate_recipe_components(p_tenant_id uuid,p_version_id uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $$
DECLARE
  parent_recipe uuid;
  c record;
BEGIN
  SELECT v.recipe_id INTO parent_recipe FROM inventory.recipe_versions v
  WHERE v.tenant_id=p_tenant_id AND v.id=p_version_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  FOR c IN
    SELECT i.status,iu.dimension idim,lu.dimension ldim
    FROM inventory.recipe_lines l
    JOIN inventory.stock_items i ON i.tenant_id=l.tenant_id AND i.id=l.stock_item_id
    JOIN inventory.units iu ON iu.id=i.base_unit_id
    JOIN inventory.units lu ON lu.id=l.unit_id
    WHERE l.tenant_id=p_tenant_id AND l.recipe_version_id=p_version_id
  LOOP
    IF c.status<>'active' THEN RAISE EXCEPTION 'inventory_recipe_item_archived' USING ERRCODE='PT409'; END IF;
    IF c.idim<>c.ldim THEN RAISE EXCEPTION 'inventory_unit_mismatch' USING ERRCODE='PT422'; END IF;
  END LOOP;
  FOR c IN
    SELECT s.mode,sv.status vstatus,sv.recipe_id child_recipe,
      COALESCE(oi.status,'active') ostatus,
      CASE WHEN s.mode='stored' THEN ou.dimension ELSE yu.dimension END target_dim,
      lu.dimension ldim,r.output_item_id
    FROM inventory.recipe_subrecipes s
    JOIN inventory.recipe_versions sv ON sv.tenant_id=s.tenant_id AND sv.id=s.subrecipe_version_id
    JOIN inventory.recipes r ON r.tenant_id=sv.tenant_id AND r.id=sv.recipe_id
    JOIN inventory.units lu ON lu.id=s.unit_id
    LEFT JOIN inventory.stock_items oi ON oi.tenant_id=r.tenant_id AND oi.id=r.output_item_id
    LEFT JOIN inventory.units ou ON ou.id=oi.base_unit_id
    LEFT JOIN inventory.units yu ON yu.id=sv.yield_unit_id
    WHERE s.tenant_id=p_tenant_id AND s.recipe_version_id=p_version_id
  LOOP
    IF c.vstatus<>'published' THEN RAISE EXCEPTION 'inventory_recipe_unpublished' USING ERRCODE='PT409'; END IF;
    IF c.child_recipe=parent_recipe OR inventory.recipe_reaches(p_tenant_id,p_version_id,parent_recipe) THEN
      RAISE EXCEPTION 'inventory_recipe_cycle' USING ERRCODE='PT409';
    END IF;
    IF c.mode='stored' AND c.output_item_id IS NULL THEN
      RAISE EXCEPTION 'inventory_recipe_not_storable' USING ERRCODE='PT409';
    END IF;
    IF c.mode='stored' AND c.ostatus<>'active' THEN
      RAISE EXCEPTION 'inventory_recipe_item_archived' USING ERRCODE='PT409';
    END IF;
    IF c.target_dim IS NULL OR c.target_dim<>c.ldim THEN
      RAISE EXCEPTION 'inventory_unit_mismatch' USING ERRCODE='PT422';
    END IF;
  END LOOP;
END;
$$;

-- ---------------------------------------------------------------- commands
CREATE FUNCTION inventory.create_recipe(
  p_tenant_id uuid,p_branch_id uuid,p_name text,p_variant_id uuid,p_output_item_id uuid,
  p_yield_qty text,p_yield_unit text,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('create_recipe',btrim(p_name),p_variant_id,p_output_item_id,
    p_yield_qty,p_yield_unit));
  prior jsonb;
  actor uuid;
  yield numeric;
  unit uuid;
  recipe uuid := gen_random_uuid();
  version uuid := gen_random_uuid();
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'recipes.manage',true,p_operation_id,'create_recipe',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  yield := inventory.inv_decimal(p_yield_qty);
  IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 120 OR yield IS NULL OR yield<=0
    OR p_yield_unit IS NULL OR (p_variant_id IS NULL AND p_output_item_id IS NULL) THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT u.id INTO unit FROM inventory.units u WHERE u.code=p_yield_unit;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  IF p_output_item_id IS NOT NULL AND NOT EXISTS (SELECT FROM inventory.stock_items i
    WHERE i.tenant_id=p_tenant_id AND i.id=p_output_item_id AND i.status='active') THEN
    RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404';
  END IF;
  INSERT INTO inventory.recipes (id,tenant_id,variant_id,output_item_id,name,created_by)
  VALUES (recipe,p_tenant_id,p_variant_id,p_output_item_id,btrim(p_name),actor);
  INSERT INTO inventory.recipe_versions (id,tenant_id,recipe_id,revision,yield_qty,yield_unit_id,status,created_by)
  VALUES (version,p_tenant_id,recipe,1,yield,unit,'draft',actor);
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.recipe_create','recipes',recipe,
    jsonb_build_object('after',jsonb_build_object('name',btrim(p_name),'variantId',p_variant_id,
      'outputItemId',p_output_item_id,'yield',p_yield_qty,'unit',p_yield_unit)),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'create_recipe',hash,
    jsonb_build_object('recipeId',recipe,'versionId',version,'revision',1,'status','draft','rowVersion',1));
EXCEPTION
  WHEN unique_violation THEN RAISE EXCEPTION 'inventory_recipe_destination_taken' USING ERRCODE='PT409';
  WHEN foreign_key_violation THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404';
END;
$$;

CREATE FUNCTION inventory.set_recipe_draft(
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
    IF v_item IS NULL OR NOT FOUND OR inventory.inv_decimal(e->>'qty')<=0 OR v_item=ANY(kept) THEN
      RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
    END IF;
    kept := kept || v_item;
    INSERT INTO inventory.recipe_lines (tenant_id,recipe_version_id,stock_item_id,unit_id,qty)
    VALUES (p_tenant_id,p_version_id,v_item,line_unit,inventory.inv_decimal(e->>'qty'))
    ON CONFLICT (tenant_id,recipe_version_id,stock_item_id) DO UPDATE SET qty=EXCLUDED.qty,unit_id=EXCLUDED.unit_id;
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

CREATE FUNCTION inventory.new_recipe_revision(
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
  INSERT INTO inventory.recipe_lines (tenant_id,recipe_version_id,stock_item_id,unit_id,qty)
  SELECT l.tenant_id,version,l.stock_item_id,l.unit_id,l.qty FROM inventory.recipe_lines l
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

CREATE FUNCTION inventory.publish_recipe(
  p_tenant_id uuid,p_branch_id uuid,p_version_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('publish_recipe',p_version_id,p_expected_version));
  prior jsonb;
  actor uuid;
  v record;
  components integer;
  next_row bigint;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'recipes.publish',true,p_operation_id,'publish_recipe',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_version_id IS NULL OR p_expected_version IS NULL THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT x.status,x.row_version,x.recipe_id,x.revision,x.yield_qty,x.yield_unit_id INTO v
  FROM inventory.recipe_versions x WHERE x.tenant_id=p_tenant_id AND x.id=p_version_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF v.status<>'draft' THEN RAISE EXCEPTION 'inventory_recipe_published' USING ERRCODE='PT409'; END IF;
  IF v.row_version<>p_expected_version THEN RAISE EXCEPTION 'inventory_version_conflict' USING ERRCODE='PT409'; END IF;
  IF v.yield_qty<=0 OR v.yield_unit_id IS NULL THEN RAISE EXCEPTION 'inventory_invalid_state' USING ERRCODE='PT409'; END IF;
  SELECT (SELECT count(*) FROM inventory.recipe_lines l WHERE l.tenant_id=p_tenant_id AND l.recipe_version_id=p_version_id)
    +(SELECT count(*) FROM inventory.recipe_subrecipes s WHERE s.tenant_id=p_tenant_id AND s.recipe_version_id=p_version_id)
  INTO components;
  IF components=0 THEN RAISE EXCEPTION 'inventory_recipe_empty' USING ERRCODE='PT409'; END IF;
  PERFORM inventory.validate_recipe_components(p_tenant_id,p_version_id);
  UPDATE inventory.recipe_versions x SET status='published',published_at=statement_timestamp(),published_by=actor,
    row_version=x.row_version+1
  WHERE x.tenant_id=p_tenant_id AND x.id=p_version_id RETURNING x.row_version INTO next_row;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.recipe_publish','recipe_versions',p_version_id,
    jsonb_build_object('recipeId',v.recipe_id,'revision',v.revision,'components',components),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'publish_recipe',hash,
    jsonb_build_object('recipeId',v.recipe_id,'versionId',p_version_id,'revision',v.revision,'status','published',
      'rowVersion',next_row));
END;
$$;

CREATE FUNCTION inventory.discard_recipe_draft(
  p_tenant_id uuid,p_branch_id uuid,p_version_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('discard_recipe_draft',p_version_id,p_expected_version));
  prior jsonb;
  actor uuid;
  v record;
  recipe_gone boolean := false;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'recipes.manage',true,p_operation_id,'discard_recipe_draft',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_version_id IS NULL OR p_expected_version IS NULL THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT x.status,x.row_version,x.recipe_id INTO v FROM inventory.recipe_versions x
  WHERE x.tenant_id=p_tenant_id AND x.id=p_version_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF v.status<>'draft' THEN RAISE EXCEPTION 'inventory_recipe_published' USING ERRCODE='PT409'; END IF;
  IF v.row_version<>p_expected_version THEN RAISE EXCEPTION 'inventory_version_conflict' USING ERRCODE='PT409'; END IF;
  DELETE FROM inventory.modifier_recipe_adjustments a WHERE a.tenant_id=p_tenant_id AND a.recipe_version_id=p_version_id;
  DELETE FROM inventory.recipe_lines l WHERE l.tenant_id=p_tenant_id AND l.recipe_version_id=p_version_id;
  DELETE FROM inventory.recipe_subrecipes s WHERE s.tenant_id=p_tenant_id AND s.recipe_version_id=p_version_id;
  DELETE FROM inventory.recipe_versions x WHERE x.tenant_id=p_tenant_id AND x.id=p_version_id;
  IF NOT EXISTS (SELECT FROM inventory.recipe_versions x WHERE x.tenant_id=p_tenant_id AND x.recipe_id=v.recipe_id) THEN
    DELETE FROM inventory.recipes r WHERE r.tenant_id=p_tenant_id AND r.id=v.recipe_id;
    recipe_gone := true;
  END IF;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.recipe_discard','recipe_versions',p_version_id,
    jsonb_build_object('recipeId',v.recipe_id,'recipeRemoved',recipe_gone),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'discard_recipe_draft',hash,
    jsonb_build_object('recipeId',v.recipe_id,'versionId',p_version_id,'status','discarded','recipeRemoved',recipe_gone));
EXCEPTION WHEN foreign_key_violation THEN
  RAISE EXCEPTION 'inventory_recipe_component_unavailable' USING ERRCODE='PT409';
END;
$$;

-- ---------------------------------------------------------------- reads
CREATE FUNCTION inventory.list_recipes(
  p_tenant_id uuid,p_branch_id uuid,p_after_name text,p_after_id uuid,p_limit integer
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  page_size integer := least(greatest(COALESCE(p_limit,50),1),100);
  rows jsonb;
  total integer;
  last_row record;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'recipes.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'recipes.manage',p_branch_id)
    OR api.has_permission(p_tenant_id,'recipes.publish',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  IF (p_after_name IS NULL) <> (p_after_id IS NULL) THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  SELECT count(*) INTO total FROM (SELECT 1 FROM inventory.recipes r
    WHERE r.tenant_id=p_tenant_id AND (p_after_name IS NULL OR (r.name,r.id)>(p_after_name,p_after_id))
    ORDER BY r.name,r.id LIMIT page_size+1) c;
  WITH page AS (
    SELECT r.id,r.name,r.variant_id,r.output_item_id FROM inventory.recipes r
    WHERE r.tenant_id=p_tenant_id AND (p_after_name IS NULL OR (r.name,r.id)>(p_after_name,p_after_id))
    ORDER BY r.name,r.id LIMIT page_size
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id',p.id,'name',p.name,'variantId',p.variant_id,'outputItemId',p.output_item_id,
    'draft',(SELECT jsonb_build_object('versionId',v.id,'revision',v.revision,'rowVersion',v.row_version)
      FROM inventory.recipe_versions v WHERE v.tenant_id=p_tenant_id AND v.recipe_id=p.id AND v.status='draft'),
    'published',(SELECT jsonb_build_object('versionId',v.id,'revision',v.revision,'publishedAt',v.published_at)
      FROM inventory.recipe_versions v WHERE v.tenant_id=p_tenant_id AND v.recipe_id=p.id AND v.status='published'
      ORDER BY v.revision DESC LIMIT 1)
  ) ORDER BY p.name,p.id),'[]'::jsonb) INTO rows FROM page p;
  SELECT x.name,x.id INTO last_row FROM (SELECT r.name,r.id FROM inventory.recipes r
    WHERE r.tenant_id=p_tenant_id AND (p_after_name IS NULL OR (r.name,r.id)>(p_after_name,p_after_id))
    ORDER BY r.name,r.id LIMIT page_size) x ORDER BY x.name DESC,x.id DESC LIMIT 1;
  RETURN jsonb_build_object('recipes',rows,
    'next',CASE WHEN total>page_size THEN jsonb_build_object('name',last_row.name,'id',last_row.id) ELSE NULL END);
END;
$$;

CREATE FUNCTION inventory.get_recipe_version(p_tenant_id uuid,p_branch_id uuid,p_version_id uuid) RETURNS jsonb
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
      'qty',trim_scale(l.qty)::text,'unit',u.code) ORDER BY i.sku),'[]'::jsonb)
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

-- ---------------------------------------------------------------- ownership and grants
GRANT CREATE ON SCHEMA inventory TO tavora_inventory_writer;
ALTER FUNCTION inventory.recipe_reaches(uuid,uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.guard_recipe_subrecipe() OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.validate_recipe_components(uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.create_recipe(uuid,uuid,text,uuid,uuid,text,text,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.set_recipe_draft(uuid,uuid,uuid,bigint,text,text,text,jsonb,jsonb,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.new_recipe_revision(uuid,uuid,uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.publish_recipe(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.discard_recipe_draft(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.list_recipes(uuid,uuid,text,uuid,integer) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.get_recipe_version(uuid,uuid,uuid) OWNER TO tavora_inventory_writer;
REVOKE CREATE ON SCHEMA inventory FROM tavora_inventory_writer;
REVOKE ALL ON FUNCTION inventory.recipe_reaches(uuid,uuid,uuid),inventory.guard_recipe_subrecipe(),
  inventory.validate_recipe_components(uuid,uuid),
  inventory.create_recipe(uuid,uuid,text,uuid,uuid,text,text,uuid),
  inventory.set_recipe_draft(uuid,uuid,uuid,bigint,text,text,text,jsonb,jsonb,uuid),
  inventory.new_recipe_revision(uuid,uuid,uuid,uuid),
  inventory.publish_recipe(uuid,uuid,uuid,bigint,uuid),
  inventory.discard_recipe_draft(uuid,uuid,uuid,bigint,uuid),
  inventory.list_recipes(uuid,uuid,text,uuid,integer),
  inventory.get_recipe_version(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION inventory.create_recipe(uuid,uuid,text,uuid,uuid,text,text,uuid),
  inventory.set_recipe_draft(uuid,uuid,uuid,bigint,text,text,text,jsonb,jsonb,uuid),
  inventory.new_recipe_revision(uuid,uuid,uuid,uuid),
  inventory.publish_recipe(uuid,uuid,uuid,bigint,uuid),
  inventory.discard_recipe_draft(uuid,uuid,uuid,bigint,uuid),
  inventory.list_recipes(uuid,uuid,text,uuid,integer),
  inventory.get_recipe_version(uuid,uuid,uuid) TO authenticated;
-- The writer calls the helpers while running as the invoker of the commands.
GRANT EXECUTE ON FUNCTION inventory.recipe_reaches(uuid,uuid,uuid),inventory.validate_recipe_components(uuid,uuid)
  TO tavora_inventory_writer;
REVOKE tavora_inventory_writer FROM postgres;

CREATE FUNCTION api.create_recipe(p_tenant_id uuid,p_branch_id uuid,p_name text,p_variant_id uuid,p_output_item_id uuid,p_yield_qty text,p_yield_unit text,p_operation_id uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.create_recipe(p_tenant_id,p_branch_id,p_name,p_variant_id,p_output_item_id,p_yield_qty,p_yield_unit,p_operation_id) $$;
CREATE FUNCTION api.set_recipe_draft(p_tenant_id uuid,p_branch_id uuid,p_version_id uuid,p_expected_version bigint,p_yield_qty text,p_yield_unit text,p_instructions text,p_lines jsonb,p_subrecipes jsonb,p_operation_id uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.set_recipe_draft(p_tenant_id,p_branch_id,p_version_id,p_expected_version,p_yield_qty,p_yield_unit,p_instructions,p_lines,p_subrecipes,p_operation_id) $$;
CREATE FUNCTION api.new_recipe_revision(p_tenant_id uuid,p_branch_id uuid,p_recipe_id uuid,p_operation_id uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.new_recipe_revision(p_tenant_id,p_branch_id,p_recipe_id,p_operation_id) $$;
CREATE FUNCTION api.publish_recipe(p_tenant_id uuid,p_branch_id uuid,p_version_id uuid,p_expected_version bigint,p_operation_id uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.publish_recipe(p_tenant_id,p_branch_id,p_version_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.discard_recipe_draft(p_tenant_id uuid,p_branch_id uuid,p_version_id uuid,p_expected_version bigint,p_operation_id uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.discard_recipe_draft(p_tenant_id,p_branch_id,p_version_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.list_recipes(p_tenant_id uuid,p_branch_id uuid,p_after_name text,p_after_id uuid,p_limit integer) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.list_recipes(p_tenant_id,p_branch_id,p_after_name,p_after_id,p_limit) $$;
CREATE FUNCTION api.get_recipe_version(p_tenant_id uuid,p_branch_id uuid,p_version_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.get_recipe_version(p_tenant_id,p_branch_id,p_version_id) $$;
REVOKE ALL ON FUNCTION api.create_recipe(uuid,uuid,text,uuid,uuid,text,text,uuid),
  api.set_recipe_draft(uuid,uuid,uuid,bigint,text,text,text,jsonb,jsonb,uuid),
  api.new_recipe_revision(uuid,uuid,uuid,uuid),
  api.publish_recipe(uuid,uuid,uuid,bigint,uuid),
  api.discard_recipe_draft(uuid,uuid,uuid,bigint,uuid),
  api.list_recipes(uuid,uuid,text,uuid,integer),
  api.get_recipe_version(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.create_recipe(uuid,uuid,text,uuid,uuid,text,text,uuid),
  api.set_recipe_draft(uuid,uuid,uuid,bigint,text,text,text,jsonb,jsonb,uuid),
  api.new_recipe_revision(uuid,uuid,uuid,uuid),
  api.publish_recipe(uuid,uuid,uuid,bigint,uuid),
  api.discard_recipe_draft(uuid,uuid,uuid,bigint,uuid),
  api.list_recipes(uuid,uuid,text,uuid,integer),
  api.get_recipe_version(uuid,uuid,uuid) TO authenticated;

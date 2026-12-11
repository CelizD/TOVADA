-- RD-11.04 (FR-12, FR-13, FR-14, BRD-027, FE-023, AT-11): the POS reserves what a recipe really needs.
-- Until now the reservation of a prepared product used only the direct lines of its recipe, at net quantity.
-- Now it also applies the ingredient yield (gross = net / yield, FE-023) and expands sub-recipes WITHOUT counting
-- anything twice (AGENTS §7): a stored sub-recipe is taken from the stock of its finished item (the kitchen made it
-- earlier with a production order), a virtual one is expanded into its own ingredients in proportion.
-- The kitchen consumes the reservations of the order line, so it follows with no change of its own.

-- postgres is not a superuser on the managed platform: it replaces functions owned by the writer role only as a member.
GRANT tavora_inventory_writer TO postgres;

-- What the sub-recipes of ONE batch of a version need, in the base unit of each item (the direct lines are not
-- included: the caller handles them, with modifiers). Same walk as production_plan, so both always agree.
CREATE FUNCTION inventory.recipe_sub_plan(p_tenant_id uuid,p_version_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$
  WITH RECURSIVE walk(version_id,factor,depth) AS (
    SELECT p_version_id,1::numeric,0
    UNION ALL
    SELECT s.subrecipe_version_id,w.factor*(s.qty*su.factor/yu.factor/sv.yield_qty),w.depth+1
    FROM walk w
    JOIN inventory.recipe_subrecipes s ON s.tenant_id=p_tenant_id AND s.recipe_version_id=w.version_id AND s.mode='virtual'
    JOIN inventory.recipe_versions sv ON sv.tenant_id=s.tenant_id AND sv.id=s.subrecipe_version_id
    JOIN inventory.units su ON su.id=s.unit_id
    JOIN inventory.units yu ON yu.id=sv.yield_unit_id
    WHERE w.depth<8
  ), needs AS (
    SELECT l.stock_item_id AS item,l.qty/l.ingredient_yield*lu.factor/bu.factor*w.factor AS qty
    FROM walk w
    JOIN inventory.recipe_lines l ON l.tenant_id=p_tenant_id AND l.recipe_version_id=w.version_id
    JOIN inventory.units lu ON lu.id=l.unit_id
    JOIN inventory.stock_items i ON i.tenant_id=l.tenant_id AND i.id=l.stock_item_id
    JOIN inventory.units bu ON bu.id=i.base_unit_id
    WHERE w.depth>0
    UNION ALL
    SELECT sr.output_item_id,s.qty*su.factor/ou.factor*w.factor
    FROM walk w
    JOIN inventory.recipe_subrecipes s ON s.tenant_id=p_tenant_id AND s.recipe_version_id=w.version_id AND s.mode='stored'
    JOIN inventory.recipe_versions sv ON sv.tenant_id=s.tenant_id AND sv.id=s.subrecipe_version_id
    JOIN inventory.recipes sr ON sr.tenant_id=sv.tenant_id AND sr.id=sv.recipe_id
    JOIN inventory.stock_items oi ON oi.tenant_id=sr.tenant_id AND oi.id=sr.output_item_id
    JOIN inventory.units ou ON ou.id=oi.base_unit_id
    JOIN inventory.units su ON su.id=s.unit_id
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object('item',t.item,'qty',t.qty,'track_lots',i.track_lots,
    'active',i.status='active') ORDER BY t.item),'[]'::jsonb)
  FROM (SELECT n.item,sum(n.qty) AS qty FROM needs n GROUP BY n.item) t
  JOIN inventory.stock_items i ON i.tenant_id=p_tenant_id AND i.id=t.item;
$$;

GRANT CREATE ON SCHEMA inventory TO tavora_inventory_writer;
ALTER FUNCTION inventory.recipe_sub_plan(uuid,uuid) OWNER TO tavora_inventory_writer;
REVOKE CREATE ON SCHEMA inventory FROM tavora_inventory_writer;
REVOKE ALL ON FUNCTION inventory.recipe_sub_plan(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION inventory.recipe_sub_plan(uuid,uuid) TO tavora_order_writer;
REVOKE tavora_inventory_writer FROM postgres;

-- Demands of the prepared lines of an order. Direct lines: net quantity as before (exact or the sale is refused), and
-- gross = net / ingredient yield rounded UP to 6 decimals so that nothing is under-reserved. A modifier that states its
-- own quantity replaces the line and its yield (the quantity is already the one to use). Sub-recipes: see the header.
CREATE OR REPLACE FUNCTION inventory.prepared_pos_demands(p_tenant_id uuid,p_branch_id uuid,p_order_id uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
DECLARE
  line record;
  component record;
  sub record;
  selected uuid[];
  count_components integer;
  net_qty numeric;
  demand_qty numeric;
  demands jsonb := '[]'::jsonb;
BEGIN
  FOR line IN
    SELECT l.id,l.quantity,l.snapshot,rv.id version_id,rv.yield_qty,w.id warehouse_id
    FROM sales.order_lines l
    JOIN catalog.variants v ON v.tenant_id=l.tenant_id AND v.id=l.variant_id
    JOIN catalog.products p ON p.tenant_id=v.tenant_id AND p.id=v.product_id AND p.type='prepared'
    LEFT JOIN inventory.pos_recipe_sources s ON s.tenant_id=l.tenant_id AND s.branch_id=l.branch_id AND s.variant_id=l.variant_id
    LEFT JOIN inventory.recipe_versions rv ON rv.tenant_id=s.tenant_id AND rv.id=s.recipe_version_id
    LEFT JOIN inventory.recipes r ON r.tenant_id=rv.tenant_id AND r.id=rv.recipe_id AND r.variant_id=l.variant_id
    LEFT JOIN inventory.warehouses w ON w.tenant_id=s.tenant_id AND w.branch_id=s.branch_id AND w.id=s.warehouse_id AND r.id IS NOT NULL
    WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.order_id=p_order_id
    ORDER BY l.position
  LOOP
    IF line.version_id IS NULL OR line.warehouse_id IS NULL THEN
      RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409';
    END IF;
    SELECT ARRAY(SELECT (m.value->>'id')::uuid FROM jsonb_array_elements(line.snapshot->'modifiers') m(value))
    INTO selected;
    IF cardinality(selected)<>(SELECT count(DISTINCT id) FROM unnest(selected) AS option_id(id))
      OR EXISTS (SELECT FROM unnest(selected) AS option_id(id) WHERE NOT EXISTS (
        SELECT FROM inventory.modifier_recipe_adjustments a
        WHERE a.tenant_id=p_tenant_id AND a.recipe_version_id=line.version_id AND a.option_id=option_id.id
      ))
      OR EXISTS (SELECT FROM inventory.modifier_recipe_adjustments a
        WHERE a.tenant_id=p_tenant_id AND a.recipe_version_id=line.version_id AND a.option_id=ANY(selected)
        GROUP BY a.target_item_id HAVING count(*)>1) THEN
      RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409';
    END IF;

    count_components := 0;
    FOR component IN
      SELECT COALESCE(a.replacement_item_id,c.stock_item_id) item_id,
        COALESCE(a.qty,c.qty) recipe_qty,COALESCE(a.unit_id,c.unit_id) unit_id,i.base_unit_id,i.track_lots,
        CASE WHEN a.qty IS NULL THEN c.ingredient_yield ELSE 1 END ingredient_yield
      FROM inventory.recipe_lines c
      LEFT JOIN inventory.modifier_recipe_adjustments a
        ON a.tenant_id=c.tenant_id AND a.recipe_version_id=c.recipe_version_id
        AND a.target_item_id=c.stock_item_id AND a.option_id=ANY(selected)
      LEFT JOIN inventory.stock_items i ON i.tenant_id=c.tenant_id AND i.id=COALESCE(a.replacement_item_id,c.stock_item_id)
      WHERE c.tenant_id=p_tenant_id AND c.recipe_version_id=line.version_id
    LOOP
      count_components := count_components + 1;
      net_qty := component.recipe_qty*line.quantity/line.yield_qty;
      IF component.base_unit_id IS DISTINCT FROM component.unit_id
        OR net_qty<=0 OR net_qty>99999999999999.999999
        OR round(net_qty,6)*line.yield_qty<>component.recipe_qty*line.quantity THEN
        RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409';
      END IF;
      demand_qty := ceil(net_qty/component.ingredient_yield*1000000)/1000000;
      IF demand_qty>99999999999999.999999 THEN
        RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409';
      END IF;
      demands := demands || jsonb_build_array(jsonb_build_object('line_id',line.id,'qty',demand_qty,
        'warehouse_id',line.warehouse_id,'item_id',component.item_id,'track_lots',component.track_lots));
    END LOOP;

    FOR sub IN
      SELECT (x->>'item')::uuid item_id,(x->>'qty')::numeric qty,(x->>'track_lots')::boolean track_lots,
        (x->>'active')::boolean active
      FROM jsonb_array_elements(inventory.recipe_sub_plan(p_tenant_id,line.version_id)) x
    LOOP
      count_components := count_components + 1;
      demand_qty := ceil(sub.qty*line.quantity/line.yield_qty*1000000)/1000000;
      IF NOT sub.active OR demand_qty<=0 OR demand_qty>99999999999999.999999 THEN
        RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409';
      END IF;
      demands := demands || jsonb_build_array(jsonb_build_object('line_id',line.id,'qty',demand_qty,
        'warehouse_id',line.warehouse_id,'item_id',sub.item_id,'track_lots',sub.track_lots));
    END LOOP;

    IF count_components=0 THEN RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409'; END IF;
    UPDATE sales.order_lines l SET recipe_version_id=line.version_id
    WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.order_id=p_order_id AND l.id=line.id;
    IF NOT FOUND THEN RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409'; END IF;
  END LOOP;
  RETURN demands;
END;
$$;

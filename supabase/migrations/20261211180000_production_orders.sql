-- RD-11.03 (FR-12, FR-13, FR-14, BRD-020, BRD-052, FE-022, FE-024, SECX-019): production orders.
-- One command turns the ingredients of a published recipe version into stock of its finished item, in a single
-- transaction: FEFO consumption of every ingredient, a receipt of the output carrying the real ingredient cost, a
-- cost snapshot and an immutable order. Normal production loss stays in the unit cost (ADR-023, decision 3).
-- No double deduction (AGENTS §7): a stored sub-recipe is taken from the stock of its finished item; a virtual
-- one is expanded into its own ingredients, in proportion. The POS and the KDS are not touched by this cut.
-- Permission: stock.move (the command moves stock); the recipe must be published.

-- postgres is not a superuser on the managed platform: it replaces functions owned by the writer role only as a member.
GRANT tavora_inventory_writer TO postgres;

-- ---------------------------------------------------------------- ledger kinds
ALTER TABLE inventory.stock_movements
  DROP CONSTRAINT stock_movement_kind,
  DROP CONSTRAINT stock_movement_source,
  DROP CONSTRAINT stock_movement_sign,
  ADD CONSTRAINT stock_movement_kind CHECK (kind IN ('opening','receipt','issue','consumption','adjustment','waste',
    'production_out','production_in')),
  ADD CONSTRAINT stock_movement_source CHECK (source_type IN ('opening','manual','order_line','adjustment','production')),
  ADD CONSTRAINT stock_movement_sign CHECK ((kind IN ('opening','receipt','production_in') AND qty_delta>0)
    OR (kind IN ('issue','consumption','waste','production_out') AND qty_delta<0) OR kind='adjustment'),
  ADD CONSTRAINT stock_movement_production CHECK ((kind IN ('production_out','production_in'))
    = (source_type='production') AND (source_type<>'production' OR source_id IS NOT NULL));

-- post_movement: a production receipt carries cost like a purchase receipt (same signature, same owner).
CREATE OR REPLACE FUNCTION inventory.post_movement(
  p_tenant_id uuid,p_branch_id uuid,p_balance_id uuid,p_kind text,p_delta numeric,p_release_reserved numeric,
  p_unit_cost numeric,p_cost_known boolean,p_source_type text,p_source_id uuid,p_reason text,p_operation_id uuid,
  p_actor uuid
) RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  after_qty numeric;
  warehouse uuid;
  item uuid;
  cost record;
  movement uuid := gen_random_uuid();
  sequence_number bigint;
BEGIN
  UPDATE inventory.stock_balances b SET qty=b.qty+p_delta,reserved=b.reserved-p_release_reserved
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=p_balance_id
  RETURNING b.qty,b.warehouse_id,b.stock_item_id INTO after_qty,warehouse,item;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  SELECT * INTO cost FROM inventory.apply_valuation(p_tenant_id,p_branch_id,warehouse,item,p_delta,
    p_unit_cost,p_cost_known AND p_kind IN ('receipt','production_in'));
  INSERT INTO inventory.stock_movements (id,tenant_id,branch_id,balance_id,kind,qty_delta,balance_after,unit_cost,
    cost_known,cost_total,source_type,source_id,reason,operation_id,actor_id)
  VALUES (movement,p_tenant_id,p_branch_id,p_balance_id,p_kind,p_delta,after_qty,cost.o_unit_cost,cost.o_cost_known,
    cost.o_cost_total,p_source_type,p_source_id,p_reason,p_operation_id,p_actor) RETURNING seq INTO sequence_number;
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,
    correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'stock.moved','stock_balance',p_balance_id,sequence_number,p_operation_id,
    jsonb_build_object('movementId',movement,'balanceId',p_balance_id,'kind',p_kind));
  RETURN movement;
END;
$$;

-- ---------------------------------------------------------------- tables
CREATE TABLE inventory.production_orders (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  recipe_version_id uuid NOT NULL,
  output_item_id uuid NOT NULL,
  source_warehouse_id uuid NOT NULL,
  output_balance_id uuid NOT NULL,
  batches numeric(14,6) NOT NULL CHECK (batches>0),
  planned_qty numeric(20,6) NOT NULL CHECK (planned_qty>0),
  actual_qty numeric(20,6) NOT NULL CHECK (actual_qty>0),
  total_cost numeric(28,8) CHECK (total_cost IS NULL OR total_cost>=0),
  unit_cost numeric(20,8) CHECK (unit_cost IS NULL OR unit_cost>=0),
  cost_complete boolean NOT NULL,
  status text NOT NULL DEFAULT 'completed' CHECK (status IN ('completed')),
  operation_id uuid NOT NULL,
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,id),
  UNIQUE (tenant_id,branch_id,operation_id),
  CHECK (cost_complete = (total_cost IS NOT NULL AND unit_cost IS NOT NULL)),
  FOREIGN KEY (tenant_id,recipe_version_id) REFERENCES inventory.recipe_versions(tenant_id,id),
  FOREIGN KEY (tenant_id,output_item_id) REFERENCES inventory.stock_items(tenant_id,id),
  FOREIGN KEY (tenant_id,branch_id,source_warehouse_id) REFERENCES inventory.warehouses(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id,output_balance_id) REFERENCES inventory.stock_balances(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX production_order_branch ON inventory.production_orders(tenant_id,branch_id,created_at DESC,id DESC);
CREATE INDEX production_order_version ON inventory.production_orders(tenant_id,recipe_version_id);

CREATE TABLE inventory.production_order_lines (
  tenant_id uuid NOT NULL,
  order_id uuid NOT NULL,
  stock_item_id uuid NOT NULL,
  qty numeric(20,6) NOT NULL CHECK (qty>0),
  cost_total numeric(28,8) CHECK (cost_total IS NULL OR cost_total>=0),
  cost_known boolean NOT NULL,
  PRIMARY KEY (tenant_id,order_id,stock_item_id),
  CHECK (cost_known = (cost_total IS NOT NULL)),
  FOREIGN KEY (tenant_id,order_id) REFERENCES inventory.production_orders(tenant_id,id),
  FOREIGN KEY (tenant_id,stock_item_id) REFERENCES inventory.stock_items(tenant_id,id)
);
CREATE INDEX production_line_item ON inventory.production_order_lines(tenant_id,stock_item_id);

-- Orders and their cost snapshot never change, not even for the table owner (compensations are new orders).
CREATE FUNCTION inventory.forbid_production_change() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  RAISE EXCEPTION 'production_order_immutable' USING ERRCODE='PT409';
END;
$$;
CREATE TRIGGER production_order_no_change BEFORE UPDATE OR DELETE ON inventory.production_orders
  FOR EACH ROW EXECUTE FUNCTION inventory.forbid_production_change();
CREATE TRIGGER production_line_no_change BEFORE UPDATE OR DELETE ON inventory.production_order_lines
  FOR EACH ROW EXECUTE FUNCTION inventory.forbid_production_change();
CREATE TRIGGER production_order_no_truncate BEFORE TRUNCATE ON inventory.production_orders
  FOR EACH STATEMENT EXECUTE FUNCTION inventory.forbid_production_change();
CREATE TRIGGER production_line_no_truncate BEFORE TRUNCATE ON inventory.production_order_lines
  FOR EACH STATEMENT EXECUTE FUNCTION inventory.forbid_production_change();
REVOKE ALL ON FUNCTION inventory.forbid_production_change() FROM PUBLIC,anon,authenticated,service_role;

ALTER TABLE inventory.production_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.production_order_lines ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON inventory.production_orders,inventory.production_order_lines FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT,INSERT ON inventory.production_orders,inventory.production_order_lines TO tavora_inventory_writer;
CREATE POLICY prod_order_read ON inventory.production_orders FOR SELECT TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=production_orders.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY prod_order_insert ON inventory.production_orders FOR INSERT TO tavora_inventory_writer
  WITH CHECK (api.has_permission(tenant_id,'stock.move',branch_id));
CREATE POLICY prod_line_read ON inventory.production_order_lines FOR SELECT TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=production_order_lines.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY prod_line_insert ON inventory.production_order_lines FOR INSERT TO tavora_inventory_writer
  WITH CHECK (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=production_order_lines.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
-- The writer reads recipes and units while it produces.
GRANT SELECT ON inventory.recipes,inventory.recipe_versions,inventory.recipe_lines,inventory.recipe_subrecipes,
  inventory.units,inventory.stock_items TO tavora_inventory_writer;

ALTER POLICY audit_inventory ON ops.audit_events
  WITH CHECK (action IN ('inventory.warehouse_create','inventory.warehouse_update','inventory.warehouse_archive',
      'inventory.item_create','inventory.item_archive','inventory.lot_create','inventory.lot_status',
      'inventory.balance_open','inventory.limits','inventory.receipt','inventory.issue','inventory.policy',
      'inventory.count_open','inventory.count_close','inventory.adjustment_request','inventory.adjustment_decide',
      'inventory.recipe_create','inventory.recipe_draft','inventory.recipe_revision','inventory.recipe_publish',
      'inventory.recipe_discard','inventory.production')
    AND resource_type IN ('warehouses','stock_items','lots','stock_balances','stock_limits','stock_movements',
      'stock_policies','stock_counts','stock_adjustments','recipes','recipe_versions','production_orders')
    AND result='applied' AND reason_code='inventory' AND actor_user_id=(SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=audit_events.tenant_id
      AND m.id=audit_events.actor_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND (api.has_permission(tenant_id,'warehouses.manage',branch_id) OR api.has_permission(tenant_id,'stock.manage',branch_id)
      OR api.has_permission(tenant_id,'stock.move',branch_id) OR api.has_permission(tenant_id,'stock.adjust',branch_id)
      OR api.has_permission(tenant_id,'stock.approve',branch_id)
      OR api.has_permission(tenant_id,'recipes.manage',branch_id) OR api.has_permission(tenant_id,'recipes.publish',branch_id)));

-- ---------------------------------------------------------------- plan
-- What ONE batch of a version needs, in the base unit of each item: direct lines at gross quantity (net / ingredient
-- yield, FE-023), stored sub-recipes as stock of their finished item, virtual sub-recipes expanded in proportion
-- (their own lines, with the yield applied once). Nothing is counted twice.
CREATE FUNCTION inventory.production_plan(p_tenant_id uuid,p_version_id uuid) RETURNS jsonb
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
  SELECT COALESCE(jsonb_agg(jsonb_build_object('item',t.item,'qty',t.qty) ORDER BY t.item),'[]'::jsonb)
  FROM (SELECT n.item,sum(n.qty) AS qty FROM needs n GROUP BY n.item) t;
$$;

-- ---------------------------------------------------------------- command
CREATE FUNCTION inventory.produce(
  p_tenant_id uuid,p_branch_id uuid,p_version_id uuid,p_source_warehouse_id uuid,p_output_balance_id uuid,
  p_batches text,p_actual_qty text,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('produce',p_branch_id,p_version_id,p_source_warehouse_id,
    p_output_balance_id,p_batches,p_actual_qty));
  prior jsonb;
  actor uuid;
  batches numeric;
  actual numeric;
  v record;
  out_item record;
  out_bal record;
  warehouse record;
  lot record;
  planned_base numeric;
  actual_base numeric;
  plan jsonb;
  items uuid[];
  e jsonb;
  need numeric;
  remaining numeric;
  take numeric;
  local_date date;
  c record;
  val record;
  movement uuid;
  cost record;
  line_cost numeric;
  line_known boolean;
  total_cost numeric := 0;
  all_known boolean := true;
  order_id uuid := gen_random_uuid();
  unit_cost numeric;
  lines jsonb := '[]'::jsonb;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.move',false,p_operation_id,'produce',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_version_id IS NULL OR p_source_warehouse_id IS NULL OR p_output_balance_id IS NULL THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  batches := inventory.inv_decimal(p_batches);
  actual := inventory.inv_decimal(p_actual_qty);
  IF batches IS NULL OR batches<=0 OR (p_actual_qty IS NOT NULL AND (actual IS NULL OR actual<=0)) THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  actor := inventory.inv_actor(p_tenant_id);

  SELECT x.id,x.status,x.yield_qty,yu.factor AS yield_factor,yu.dimension AS yield_dimension,r.output_item_id
  INTO v FROM inventory.recipe_versions x
  JOIN inventory.recipes r ON r.tenant_id=x.tenant_id AND r.id=x.recipe_id
  LEFT JOIN inventory.units yu ON yu.id=x.yield_unit_id
  WHERE x.tenant_id=p_tenant_id AND x.id=p_version_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF v.status<>'published' THEN RAISE EXCEPTION 'inventory_recipe_not_published' USING ERRCODE='PT409'; END IF;
  IF v.output_item_id IS NULL THEN RAISE EXCEPTION 'inventory_recipe_no_output' USING ERRCODE='PT409'; END IF;

  SELECT i.status,u.factor,u.dimension INTO out_item FROM inventory.stock_items i
  JOIN inventory.units u ON u.id=i.base_unit_id
  WHERE i.tenant_id=p_tenant_id AND i.id=v.output_item_id;
  IF out_item.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  IF out_item.dimension<>v.yield_dimension THEN RAISE EXCEPTION 'inventory_unit_mismatch' USING ERRCODE='PT422'; END IF;

  SELECT b.warehouse_id,b.stock_item_id,b.lot_id INTO out_bal FROM inventory.stock_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=p_output_balance_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF out_bal.stock_item_id<>v.output_item_id THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  -- Lock order: warehouses by id, then items by id, then balances by id, then valuations (as every other command).
  FOR warehouse IN SELECT w.id,w.status FROM inventory.warehouses w
    WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id AND w.id IN (p_source_warehouse_id,out_bal.warehouse_id)
    ORDER BY w.id FOR SHARE
  LOOP
    IF warehouse.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  END LOOP;
  IF NOT EXISTS (SELECT FROM inventory.warehouses w WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id
    AND w.id=p_source_warehouse_id) THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF out_bal.lot_id IS NOT NULL THEN
    SELECT l.status INTO lot FROM inventory.lots l
    WHERE l.tenant_id=p_tenant_id AND l.stock_item_id=v.output_item_id AND l.id=out_bal.lot_id;
    IF lot.status='recalled' THEN RAISE EXCEPTION 'inventory_invalid_state' USING ERRCODE='PT409'; END IF;
  END IF;

  planned_base := round(v.yield_qty*batches*v.yield_factor/out_item.factor,6);
  actual_base := CASE WHEN actual IS NULL THEN planned_base ELSE round(actual*v.yield_factor/out_item.factor,6) END;
  IF planned_base<=0 OR actual_base<=0 THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;

  plan := inventory.production_plan(p_tenant_id,p_version_id);
  IF jsonb_array_length(plan)=0 THEN RAISE EXCEPTION 'inventory_recipe_empty' USING ERRCODE='PT409'; END IF;
  SELECT array_agg((x->>'item')::uuid ORDER BY (x->>'item')::uuid) INTO items FROM jsonb_array_elements(plan) x;
  PERFORM 1 FROM inventory.stock_items i WHERE i.tenant_id=p_tenant_id AND i.id=ANY(items) ORDER BY i.id FOR SHARE;
  IF EXISTS (SELECT FROM inventory.stock_items i WHERE i.tenant_id=p_tenant_id AND i.id=ANY(items) AND i.status<>'active') THEN
    RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409';
  END IF;

  PERFORM 1 FROM inventory.stock_balances b WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id
    AND ((b.warehouse_id=p_source_warehouse_id AND b.stock_item_id=ANY(items)) OR b.id=p_output_balance_id)
  ORDER BY b.id FOR UPDATE;
  INSERT INTO inventory.stock_valuations (tenant_id,branch_id,warehouse_id,stock_item_id)
  SELECT p_tenant_id,p_branch_id,k.w,k.i FROM (
    SELECT p_source_warehouse_id AS w,unnest(items) AS i
    UNION SELECT out_bal.warehouse_id,v.output_item_id) k
  ORDER BY k.w,k.i ON CONFLICT DO NOTHING;
  PERFORM 1 FROM inventory.stock_valuations s WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id
    AND ((s.warehouse_id=p_source_warehouse_id AND s.stock_item_id=ANY(items))
      OR (s.warehouse_id=out_bal.warehouse_id AND s.stock_item_id=v.output_item_id))
  ORDER BY s.warehouse_id,s.stock_item_id FOR UPDATE;

  SELECT (statement_timestamp() AT TIME ZONE br.timezone)::date INTO local_date FROM core.branches br
  WHERE br.tenant_id=p_tenant_id AND br.id=p_branch_id;

  -- Consumption, FEFO per ingredient. Only usable lots serve; reserved and quarantined units are not taken.
  FOR e IN SELECT x FROM jsonb_array_elements(plan) x ORDER BY (x->>'item')::uuid
  LOOP
    need := greatest(round((e->>'qty')::numeric*batches,6),0.000001);
    -- The cost is known only when every unit of the item in the warehouse has one.
    SELECT s.qty,s.costed_qty INTO val FROM inventory.stock_valuations s WHERE s.tenant_id=p_tenant_id
      AND s.branch_id=p_branch_id AND s.warehouse_id=p_source_warehouse_id AND s.stock_item_id=(e->>'item')::uuid;
    line_known := val.qty>0 AND val.costed_qty>=val.qty;
    line_cost := 0;
    remaining := need;
    FOR c IN SELECT b.id,b.qty-b.reserved-b.quarantined AS available FROM inventory.stock_balances b
      LEFT JOIN inventory.lots l ON l.tenant_id=b.tenant_id AND l.stock_item_id=b.stock_item_id AND l.id=b.lot_id
      WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.warehouse_id=p_source_warehouse_id
        AND b.stock_item_id=(e->>'item')::uuid AND b.qty-b.reserved-b.quarantined>0
        AND (b.lot_id IS NULL OR (l.status='active' AND (l.expiry_date IS NULL OR l.expiry_date>=local_date)))
      ORDER BY l.expiry_date NULLS LAST,l.received_at NULLS LAST,l.id NULLS LAST,b.id
    LOOP
      EXIT WHEN remaining<=0;
      take := least(c.available,remaining);
      movement := inventory.post_movement(p_tenant_id,p_branch_id,c.id,'production_out',-take,0,0,false,'production',
        order_id,NULL,p_operation_id,actor);
      SELECT m.cost_known,m.cost_total INTO cost FROM inventory.stock_movements m
      WHERE m.tenant_id=p_tenant_id AND m.id=movement;
      IF cost.cost_known THEN line_cost := line_cost+cost.cost_total; ELSE line_known := false; END IF;
      remaining := remaining-take;
    END LOOP;
    IF remaining>0 THEN RAISE EXCEPTION 'inventory_insufficient_stock' USING ERRCODE='PT409'; END IF;
    IF line_known THEN total_cost := total_cost+line_cost; ELSE all_known := false; END IF;
    lines := lines || jsonb_build_array(jsonb_build_object('item',e->>'item','qty',need,
      'cost',CASE WHEN line_known THEN line_cost END,'known',line_known));
  END LOOP;

  -- Output: the unit cost is the whole ingredient cost over what really came out (normal loss stays inside it).
  unit_cost := CASE WHEN all_known THEN round(total_cost/actual_base,8) END;
  PERFORM inventory.post_movement(p_tenant_id,p_branch_id,p_output_balance_id,'production_in',actual_base,0,
    COALESCE(unit_cost,0),all_known,'production',order_id,NULL,p_operation_id,actor);

  INSERT INTO inventory.production_orders (id,tenant_id,branch_id,recipe_version_id,output_item_id,
    source_warehouse_id,output_balance_id,batches,planned_qty,actual_qty,total_cost,unit_cost,cost_complete,
    operation_id,created_by)
  VALUES (order_id,p_tenant_id,p_branch_id,p_version_id,v.output_item_id,p_source_warehouse_id,p_output_balance_id,
    batches,planned_base,actual_base,CASE WHEN all_known THEN total_cost END,unit_cost,all_known,p_operation_id,actor);
  INSERT INTO inventory.production_order_lines (tenant_id,order_id,stock_item_id,qty,cost_total,cost_known)
  SELECT p_tenant_id,order_id,(x->>'item')::uuid,(x->>'qty')::numeric,
    CASE WHEN (x->>'known')::boolean THEN (x->>'cost')::numeric END,(x->>'known')::boolean
  FROM jsonb_array_elements(lines) x;

  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.production','production_orders',order_id,
    jsonb_build_object('versionId',p_version_id,'batches',trim_scale(batches)::text,
      'outputQty',trim_scale(actual_base)::text,'lines',jsonb_array_length(lines),'costKnown',all_known),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'produce',hash,
    jsonb_build_object('orderId',order_id,'versionId',p_version_id,'outputItemId',v.output_item_id,
      'batches',trim_scale(batches)::text,'plannedQty',trim_scale(planned_base)::text,
      'actualQty',trim_scale(actual_base)::text,'costComplete',all_known,
      'totalCost',CASE WHEN all_known THEN trim_scale(total_cost)::text END,
      'unitCost',CASE WHEN all_known THEN trim_scale(unit_cost)::text END,'lines',jsonb_array_length(lines)));
END;
$$;

-- ---------------------------------------------------------------- reads
CREATE FUNCTION inventory.get_production_order(p_tenant_id uuid,p_branch_id uuid,p_order_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  o record;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id)
    OR api.has_permission(p_tenant_id,'stock.move',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT x.*,i.sku,i.name AS item_name,r.name AS recipe_name,rv.revision INTO o
  FROM inventory.production_orders x
  JOIN inventory.stock_items i ON i.tenant_id=x.tenant_id AND i.id=x.output_item_id
  JOIN inventory.recipe_versions rv ON rv.tenant_id=x.tenant_id AND rv.id=x.recipe_version_id
  JOIN inventory.recipes r ON r.tenant_id=rv.tenant_id AND r.id=rv.recipe_id
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.id=p_order_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  RETURN jsonb_build_object('orderId',o.id,'versionId',o.recipe_version_id,'recipeName',o.recipe_name,
    'revision',o.revision,'outputItemId',o.output_item_id,'outputSku',o.sku,'outputName',o.item_name,
    'sourceWarehouseId',o.source_warehouse_id,'outputBalanceId',o.output_balance_id,
    'batches',trim_scale(o.batches)::text,'plannedQty',trim_scale(o.planned_qty)::text,
    'actualQty',trim_scale(o.actual_qty)::text,'costComplete',o.cost_complete,
    'totalCost',CASE WHEN o.cost_complete THEN trim_scale(o.total_cost)::text END,
    'unitCost',CASE WHEN o.cost_complete THEN trim_scale(o.unit_cost)::text END,
    'status',o.status,'createdAt',o.created_at,
    'lines',COALESCE((SELECT jsonb_agg(jsonb_build_object('itemId',l.stock_item_id,'sku',si.sku,'name',si.name,
        'qty',trim_scale(l.qty)::text,'costKnown',l.cost_known,
        'costTotal',CASE WHEN l.cost_known THEN trim_scale(l.cost_total)::text END) ORDER BY si.sku)
      FROM inventory.production_order_lines l
      JOIN inventory.stock_items si ON si.tenant_id=l.tenant_id AND si.id=l.stock_item_id
      WHERE l.tenant_id=o.tenant_id AND l.order_id=o.id),'[]'::jsonb));
END;
$$;

CREATE FUNCTION inventory.list_production_orders(
  p_tenant_id uuid,p_branch_id uuid,p_after_created timestamptz,p_after_id uuid,p_limit integer
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  page_size integer := least(greatest(COALESCE(p_limit,50),1),100);
  rows jsonb;
  total integer;
  last_row record;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id)
    OR api.has_permission(p_tenant_id,'stock.move',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  IF (p_after_created IS NULL) <> (p_after_id IS NULL) THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  SELECT count(*) INTO total FROM (SELECT 1 FROM inventory.production_orders o
    WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id
      AND (p_after_created IS NULL OR (o.created_at,o.id)<(p_after_created,p_after_id))
    ORDER BY o.created_at DESC,o.id DESC LIMIT page_size+1) c;
  WITH page AS (
    SELECT o.*,i.sku,i.name AS item_name FROM inventory.production_orders o
    JOIN inventory.stock_items i ON i.tenant_id=o.tenant_id AND i.id=o.output_item_id
    WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id
      AND (p_after_created IS NULL OR (o.created_at,o.id)<(p_after_created,p_after_id))
    ORDER BY o.created_at DESC,o.id DESC LIMIT page_size
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object('orderId',p.id,'versionId',p.recipe_version_id,
    'outputItemId',p.output_item_id,'outputSku',p.sku,'outputName',p.item_name,
    'batches',trim_scale(p.batches)::text,'actualQty',trim_scale(p.actual_qty)::text,
    'costComplete',p.cost_complete,'totalCost',CASE WHEN p.cost_complete THEN trim_scale(p.total_cost)::text END,
    'unitCost',CASE WHEN p.cost_complete THEN trim_scale(p.unit_cost)::text END,'createdAt',p.created_at)
    ORDER BY p.created_at DESC,p.id DESC),'[]'::jsonb) INTO rows FROM page p;
  SELECT x.created_at,x.id INTO last_row FROM (SELECT o.created_at,o.id FROM inventory.production_orders o
    WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id
      AND (p_after_created IS NULL OR (o.created_at,o.id)<(p_after_created,p_after_id))
    ORDER BY o.created_at DESC,o.id DESC LIMIT page_size) x ORDER BY x.created_at ASC,x.id ASC LIMIT 1;
  RETURN jsonb_build_object('orders',rows,
    'next',CASE WHEN total>page_size THEN jsonb_build_object('createdAt',last_row.created_at,'id',last_row.id) ELSE NULL END);
END;
$$;

-- ---------------------------------------------------------------- ownership, grants, wrappers
GRANT CREATE ON SCHEMA inventory TO tavora_inventory_writer;
ALTER FUNCTION inventory.production_plan(uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.produce(uuid,uuid,uuid,uuid,uuid,text,text,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.get_production_order(uuid,uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.list_production_orders(uuid,uuid,timestamptz,uuid,integer) OWNER TO tavora_inventory_writer;
REVOKE CREATE ON SCHEMA inventory FROM tavora_inventory_writer;
REVOKE ALL ON FUNCTION inventory.production_plan(uuid,uuid),
  inventory.produce(uuid,uuid,uuid,uuid,uuid,text,text,uuid),
  inventory.get_production_order(uuid,uuid,uuid),
  inventory.list_production_orders(uuid,uuid,timestamptz,uuid,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION inventory.production_plan(uuid,uuid) TO tavora_inventory_writer;
GRANT EXECUTE ON FUNCTION inventory.produce(uuid,uuid,uuid,uuid,uuid,text,text,uuid),
  inventory.get_production_order(uuid,uuid,uuid),
  inventory.list_production_orders(uuid,uuid,timestamptz,uuid,integer) TO authenticated;
REVOKE tavora_inventory_writer FROM postgres;

CREATE FUNCTION api.produce(p_tenant_id uuid,p_branch_id uuid,p_version_id uuid,p_source_warehouse_id uuid,p_output_balance_id uuid,p_batches text,p_actual_qty text,p_operation_id uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.produce(p_tenant_id,p_branch_id,p_version_id,p_source_warehouse_id,p_output_balance_id,p_batches,p_actual_qty,p_operation_id) $$;
CREATE FUNCTION api.get_production_order(p_tenant_id uuid,p_branch_id uuid,p_order_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.get_production_order(p_tenant_id,p_branch_id,p_order_id) $$;
CREATE FUNCTION api.list_production_orders(p_tenant_id uuid,p_branch_id uuid,p_after_created timestamptz,p_after_id uuid,p_limit integer) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.list_production_orders(p_tenant_id,p_branch_id,p_after_created,p_after_id,p_limit) $$;
REVOKE ALL ON FUNCTION api.produce(uuid,uuid,uuid,uuid,uuid,text,text,uuid),
  api.get_production_order(uuid,uuid,uuid),
  api.list_production_orders(uuid,uuid,timestamptz,uuid,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.produce(uuid,uuid,uuid,uuid,uuid,text,text,uuid),
  api.get_production_order(uuid,uuid,uuid),
  api.list_production_orders(uuid,uuid,timestamptz,uuid,integer) TO authenticated;

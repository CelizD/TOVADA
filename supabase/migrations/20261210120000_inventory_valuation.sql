-- RD-10.03 / ADR-022 decision 7: weighted-average valuation per item and warehouse, with the ledger as its source,
-- and a FEFO issue by item. Costs are recorded, never invented: stock whose cost is unknown stays unvalued.

-- postgres is not a superuser on the managed platform: it replaces the functions owned by the writer role (post_movement,
-- consume_reservations, list_stock_movements) only as a member of that role, until the end of this migration.
GRANT tavora_inventory_writer TO postgres;

ALTER TABLE inventory.stock_movements
  ADD COLUMN cost_total numeric(28,8) CHECK (cost_total IS NULL OR cost_total>=0);
COMMENT ON COLUMN inventory.stock_movements.cost_total IS
  'Value moved by this movement (receipt cost, or the average cost taken out). NULL = not recorded (before RD-10.03 or unknown cost).';

CREATE TABLE inventory.stock_valuations (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  warehouse_id uuid NOT NULL,
  stock_item_id uuid NOT NULL,
  qty numeric(20,6) NOT NULL DEFAULT 0 CHECK (qty>=0),
  costed_qty numeric(20,6) NOT NULL DEFAULT 0 CHECK (costed_qty>=0),
  value numeric(28,8) NOT NULL DEFAULT 0 CHECK (value>=0),
  PRIMARY KEY (tenant_id,branch_id,warehouse_id,stock_item_id),
  CHECK (costed_qty<=qty),
  CHECK (costed_qty>0 OR value=0),
  FOREIGN KEY (tenant_id,branch_id,warehouse_id) REFERENCES inventory.warehouses(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,stock_item_id) REFERENCES inventory.stock_items(tenant_id,id)
);
ALTER TABLE inventory.stock_valuations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON inventory.stock_valuations FROM PUBLIC,anon,authenticated,service_role;

-- Applies one movement to the valuation of its warehouse and item and returns the cost it carries.
-- qty is every unit; costed_qty the units with a known cost; value the money in those units.
-- Receipt with cost: value grows. Issue or consumption: the average cost (value / costed_qty) leaves, the share of
-- costed units is proportional, and the last unit out absorbs the residue so nothing is left over (FE-022).
CREATE FUNCTION inventory.apply_valuation(
  p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_item_id uuid,p_delta numeric,p_unit_cost numeric,
  p_cost_known boolean,OUT o_unit_cost numeric,OUT o_cost_known boolean,OUT o_cost_total numeric
) RETURNS record LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  v record;
  q numeric;
  new_qty numeric;
  new_costed numeric;
  new_value numeric;
  removed numeric;
BEGIN
  INSERT INTO inventory.stock_valuations (tenant_id,branch_id,warehouse_id,stock_item_id)
  VALUES (p_tenant_id,p_branch_id,p_warehouse_id,p_item_id) ON CONFLICT DO NOTHING;
  SELECT s.qty,s.costed_qty,s.value INTO v FROM inventory.stock_valuations s
  WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.warehouse_id=p_warehouse_id
    AND s.stock_item_id=p_item_id FOR UPDATE;
  o_unit_cost := 0; o_cost_known := false; o_cost_total := NULL;
  IF p_delta>0 THEN
    new_qty := v.qty+p_delta; new_costed := v.costed_qty; new_value := v.value;
    IF p_cost_known THEN
      o_cost_total := round(p_delta*p_unit_cost,8);
      new_costed := v.costed_qty+p_delta; new_value := v.value+o_cost_total;
      o_unit_cost := p_unit_cost; o_cost_known := true;
    END IF;
  ELSE
    q := -p_delta; new_qty := v.qty-q; new_costed := v.costed_qty; new_value := v.value;
    -- A projection that is behind the balances must never stop the kitchen: the movement posts with unknown cost,
    -- the valuation is emptied and valuation_check reports the difference for reconciliation.
    IF new_qty<0 THEN
      UPDATE inventory.stock_valuations s SET qty=0,costed_qty=0,value=0
      WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.warehouse_id=p_warehouse_id
        AND s.stock_item_id=p_item_id;
      RETURN;
    END IF;
    IF v.costed_qty>0 THEN
      o_unit_cost := round(v.value/v.costed_qty,8); o_cost_known := true;
      new_costed := least(round(v.costed_qty*new_qty/v.qty,6),new_qty);
      IF new_qty=0 OR new_costed=0 THEN
        removed := v.value; new_costed := 0; new_value := 0;
      ELSE
        removed := round(v.value*q/v.qty,8); new_value := v.value-removed;
      END IF;
      o_cost_total := removed;
    END IF;
  END IF;
  UPDATE inventory.stock_valuations s SET qty=new_qty,costed_qty=new_costed,value=new_value
  WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.warehouse_id=p_warehouse_id
    AND s.stock_item_id=p_item_id;
END;
$$;

-- Existing history enters the valuation by replaying the ledger in order (unknown costs stay unknown).
DO $$
DECLARE
  m record;
  bad integer;
BEGIN
  FOR m IN SELECT x.tenant_id,x.branch_id,b.warehouse_id,b.stock_item_id,x.qty_delta,x.unit_cost,x.cost_known
    FROM inventory.stock_movements x JOIN inventory.stock_balances b
      ON b.tenant_id=x.tenant_id AND b.branch_id=x.branch_id AND b.id=x.balance_id ORDER BY x.seq
  LOOP
    PERFORM inventory.apply_valuation(m.tenant_id,m.branch_id,m.warehouse_id,m.stock_item_id,m.qty_delta,
      m.unit_cost,m.cost_known AND m.qty_delta>0);
  END LOOP;
  SELECT count(*) INTO bad FROM (
    SELECT b.tenant_id,b.branch_id,b.warehouse_id,b.stock_item_id,sum(b.qty) q FROM inventory.stock_balances b
    GROUP BY 1,2,3,4) t
  LEFT JOIN inventory.stock_valuations s ON s.tenant_id=t.tenant_id AND s.branch_id=t.branch_id
    AND s.warehouse_id=t.warehouse_id AND s.stock_item_id=t.stock_item_id
  WHERE s.qty IS DISTINCT FROM t.q AND NOT (s.qty IS NULL AND t.q=0);
  IF bad>0 THEN RAISE EXCEPTION 'inventory_valuation_backfill_drift'; END IF;
END;
$$;

GRANT SELECT,INSERT,UPDATE ON inventory.stock_valuations TO tavora_inventory_writer;
CREATE POLICY inv_valuation_member ON inventory.stock_valuations FOR ALL TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_valuations.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'))
  WITH CHECK (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_valuations.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
GRANT INSERT (cost_total) ON inventory.stock_movements TO tavora_inventory_writer;

-- post_movement now takes the cost of an outgoing movement from the valuation (same signature, same owner).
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
    p_unit_cost,p_cost_known AND p_kind='receipt');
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

-- Consumption: every lock is taken before any posting, always in the same order (reservations, balances by id,
-- valuations by warehouse and item), so concurrent kitchens, issues and receipts cannot deadlock on valuation rows.
CREATE OR REPLACE FUNCTION inventory.consume_reservations(
  p_tenant_id uuid,p_branch_id uuid,p_actor uuid,p_order_line_ids uuid[],p_operation_id uuid
) RETURNS integer LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  plan jsonb;
  r jsonb;
  total integer := 0;
BEGIN
  IF (SELECT auth.uid()) IS NULL OR p_actor IS NULL OR NOT EXISTS (SELECT FROM core.memberships m
    WHERE m.tenant_id=p_tenant_id AND m.id=p_actor AND m.user_id=(SELECT auth.uid()) AND m.status='active') THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id',x.id,'balance',x.balance_id,'line',x.order_line_id,
    'amount',x.qty-x.released_qty) ORDER BY x.balance_id,x.id),'[]'::jsonb) INTO plan
  FROM (SELECT y.id,y.balance_id,y.order_line_id,y.qty,y.released_qty FROM inventory.stock_reservations y
    WHERE y.tenant_id=p_tenant_id AND y.branch_id=p_branch_id AND y.order_line_id=ANY(p_order_line_ids)
      AND y.consumed_qty=0 AND y.qty-y.released_qty>0 ORDER BY y.balance_id,y.id FOR UPDATE) x;
  IF jsonb_array_length(plan)=0 THEN RETURN 0; END IF;
  PERFORM 1 FROM inventory.stock_balances b WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id
    AND b.id IN (SELECT (e->>'balance')::uuid FROM jsonb_array_elements(plan) e) ORDER BY b.id FOR UPDATE;
  INSERT INTO inventory.stock_valuations (tenant_id,branch_id,warehouse_id,stock_item_id)
  SELECT DISTINCT b.tenant_id,b.branch_id,b.warehouse_id,b.stock_item_id FROM inventory.stock_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id
    AND b.id IN (SELECT (e->>'balance')::uuid FROM jsonb_array_elements(plan) e)
  ORDER BY b.warehouse_id,b.stock_item_id ON CONFLICT DO NOTHING;
  PERFORM 1 FROM inventory.stock_valuations s WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id
    AND (s.warehouse_id,s.stock_item_id) IN (SELECT b.warehouse_id,b.stock_item_id FROM inventory.stock_balances b
      WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id
        AND b.id IN (SELECT (e->>'balance')::uuid FROM jsonb_array_elements(plan) e))
  ORDER BY s.warehouse_id,s.stock_item_id FOR UPDATE;
  FOR r IN SELECT e FROM jsonb_array_elements(plan) e LOOP
    UPDATE inventory.stock_reservations x SET consumed_qty=(r->>'amount')::numeric WHERE x.id=(r->>'id')::uuid;
    PERFORM inventory.post_movement(p_tenant_id,p_branch_id,(r->>'balance')::uuid,'consumption',
      -(r->>'amount')::numeric,(r->>'amount')::numeric,0,false,'order_line',(r->>'line')::uuid,NULL,p_operation_id,p_actor);
    total := total+1;
  END LOOP;
  RETURN total;
END;
$$;

-- ---------------------------------------------------------------- FEFO issue by item
-- Issues from a warehouse without naming the lot: the earliest expiry that is still usable goes first (BRD-052).
-- Quarantined, recalled and expired lots never serve; reserved and quarantined units are not taken. All or nothing.
CREATE FUNCTION inventory.issue_stock_fefo(
  p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_item_id uuid,p_qty text,p_reason text,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('issue_fefo',p_branch_id,p_warehouse_id,p_item_id,p_qty,
    btrim(COALESCE(p_reason,''))));
  prior jsonb;
  actor uuid;
  qty numeric;
  remaining numeric;
  take numeric;
  reason text := NULLIF(btrim(COALESCE(p_reason,'')),'');
  warehouse record;
  item record;
  local_date date;
  c record;
  movement uuid;
  moves jsonb := '[]'::jsonb;
  total_cost numeric := 0;
  any_cost boolean := false;
  cost record;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.move',false,p_operation_id,'issue_fefo',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_warehouse_id IS NULL OR p_item_id IS NULL OR reason IS NULL OR char_length(reason) NOT BETWEEN 3 AND 200 THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  qty := inventory.inv_decimal(p_qty);
  IF qty IS NULL OR qty<=0 THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT w.status INTO warehouse FROM inventory.warehouses w
  WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id AND w.id=p_warehouse_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF warehouse.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  SELECT i.status INTO item FROM inventory.stock_items i WHERE i.tenant_id=p_tenant_id AND i.id=p_item_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF item.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  SELECT (statement_timestamp() AT TIME ZONE br.timezone)::date INTO local_date FROM core.branches br
  WHERE br.tenant_id=p_tenant_id AND br.id=p_branch_id;
  -- Balances first, by id; the valuation row after them (same order as every other command).
  PERFORM 1 FROM inventory.stock_balances b WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id
    AND b.warehouse_id=p_warehouse_id AND b.stock_item_id=p_item_id ORDER BY b.id FOR UPDATE;
  INSERT INTO inventory.stock_valuations (tenant_id,branch_id,warehouse_id,stock_item_id)
  VALUES (p_tenant_id,p_branch_id,p_warehouse_id,p_item_id) ON CONFLICT DO NOTHING;
  PERFORM 1 FROM inventory.stock_valuations s WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id
    AND s.warehouse_id=p_warehouse_id AND s.stock_item_id=p_item_id FOR UPDATE;
  remaining := qty;
  FOR c IN SELECT b.id,b.qty-b.reserved-b.quarantined AS available,l.lot_code FROM inventory.stock_balances b
    LEFT JOIN inventory.lots l ON l.tenant_id=b.tenant_id AND l.stock_item_id=b.stock_item_id AND l.id=b.lot_id
    WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.warehouse_id=p_warehouse_id
      AND b.stock_item_id=p_item_id AND b.qty-b.reserved-b.quarantined>0
      AND (b.lot_id IS NULL OR (l.status='active' AND (l.expiry_date IS NULL OR l.expiry_date>=local_date)))
    ORDER BY l.expiry_date NULLS LAST,l.received_at NULLS LAST,l.id NULLS LAST,b.id
  LOOP
    EXIT WHEN remaining<=0;
    take := least(c.available,remaining);
    movement := inventory.post_movement(p_tenant_id,p_branch_id,c.id,'issue',-take,0,0,false,'manual',NULL,reason,
      p_operation_id,actor);
    SELECT m.cost_known,m.cost_total INTO cost FROM inventory.stock_movements m
    WHERE m.tenant_id=p_tenant_id AND m.id=movement;
    IF cost.cost_known THEN any_cost := true; total_cost := total_cost+cost.cost_total; END IF;
    moves := moves || jsonb_build_array(jsonb_build_object('movementId',movement,'balanceId',c.id,
      'lotCode',c.lot_code,'qtyDelta',trim_scale(-take)::text));
    remaining := remaining-take;
  END LOOP;
  IF remaining>0 THEN RAISE EXCEPTION 'inventory_insufficient_stock' USING ERRCODE='PT409'; END IF;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.issue','stock_movements',
    (moves->0->>'movementId')::uuid,
    jsonb_build_object('warehouseId',p_warehouse_id,'itemId',p_item_id,'qty',trim_scale(qty)::text,
      'movements',jsonb_array_length(moves),'reason',reason),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'issue_fefo',hash,
    jsonb_build_object('warehouseId',p_warehouse_id,'itemId',p_item_id,'qty',trim_scale(qty)::text,
      'movements',moves,'costKnown',any_cost,'costTotal',CASE WHEN any_cost THEN trim_scale(total_cost)::text END));
END;
$$;

-- ---------------------------------------------------------------- reads
CREATE FUNCTION inventory.list_stock_valuation(
  p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_after_warehouse uuid,p_after_item uuid,p_limit integer
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  page_size integer := least(greatest(COALESCE(p_limit,50),1),100);
  rows jsonb;
  total integer;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  IF (p_after_warehouse IS NULL) <> (p_after_item IS NULL) THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT COALESCE(jsonb_agg(x.entry ORDER BY x.warehouse_id,x.stock_item_id),'[]'::jsonb),count(*) INTO rows,total FROM (
    SELECT s.warehouse_id,s.stock_item_id,jsonb_build_object('warehouseId',s.warehouse_id,'itemId',s.stock_item_id,
      'sku',i.sku,'qty',trim_scale(s.qty)::text,'costedQty',trim_scale(s.costed_qty)::text,
      'unknownCostQty',trim_scale(s.qty-s.costed_qty)::text,'value',trim_scale(s.value)::text,
      'averageCost',CASE WHEN s.costed_qty>0 THEN trim_scale(round(s.value/s.costed_qty,8))::text END) entry
    FROM inventory.stock_valuations s
    JOIN inventory.stock_items i ON i.tenant_id=s.tenant_id AND i.id=s.stock_item_id
    WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id
      AND (p_warehouse_id IS NULL OR s.warehouse_id=p_warehouse_id)
      AND (p_after_warehouse IS NULL OR (s.warehouse_id,s.stock_item_id)>(p_after_warehouse,p_after_item))
    ORDER BY s.warehouse_id,s.stock_item_id LIMIT page_size+1) x;
  IF total>page_size THEN
    RETURN jsonb_build_object('valuations',rows-page_size,
      'next',jsonb_build_object('warehouseId',rows->(page_size-1)->>'warehouseId','itemId',rows->(page_size-1)->>'itemId'));
  END IF;
  RETURN jsonb_build_object('valuations',rows,'next',NULL);
END;
$$;

-- Same read as RD-10.02 plus the value each movement carried (null when it was not recorded).
CREATE OR REPLACE FUNCTION inventory.list_stock_movements(
  p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_item_id uuid,p_after_seq bigint,p_limit integer
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  page_size integer := least(greatest(COALESCE(p_limit,50),1),100);
  rows jsonb;
  total integer;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id)
    OR api.has_permission(p_tenant_id,'stock.move',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_after_seq IS NOT NULL AND p_after_seq<1 THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  SELECT COALESCE(jsonb_agg(x.entry ORDER BY x.seq DESC),'[]'::jsonb),count(*) INTO rows,total FROM (
    SELECT m.seq,jsonb_build_object('seq',m.seq,'id',m.id,'balanceId',m.balance_id,'warehouseId',b.warehouse_id,
      'itemId',b.stock_item_id,'sku',i.sku,'lotCode',l.lot_code,'kind',m.kind,
      'qtyDelta',trim_scale(m.qty_delta)::text,'balanceAfter',trim_scale(m.balance_after)::text,
      'costKnown',m.cost_known,
      'unitCost',CASE WHEN m.cost_known THEN trim_scale(m.unit_cost)::text END,
      'costTotal',CASE WHEN m.cost_total IS NOT NULL THEN trim_scale(m.cost_total)::text END,
      'sourceType',m.source_type,'sourceId',m.source_id,'reason',m.reason,'createdAt',m.created_at) entry
    FROM inventory.stock_movements m
    JOIN inventory.stock_balances b ON b.tenant_id=m.tenant_id AND b.branch_id=m.branch_id AND b.id=m.balance_id
    JOIN inventory.stock_items i ON i.tenant_id=b.tenant_id AND i.id=b.stock_item_id
    LEFT JOIN inventory.lots l ON l.tenant_id=b.tenant_id AND l.stock_item_id=b.stock_item_id AND l.id=b.lot_id
    WHERE m.tenant_id=p_tenant_id AND m.branch_id=p_branch_id
      AND (p_warehouse_id IS NULL OR b.warehouse_id=p_warehouse_id)
      AND (p_item_id IS NULL OR b.stock_item_id=p_item_id)
      AND (p_after_seq IS NULL OR m.seq<p_after_seq)
    ORDER BY m.seq DESC LIMIT page_size+1) x;
  IF total>page_size THEN
    RETURN jsonb_build_object('movements',rows-page_size,'next',(rows->(page_size-1)->>'seq')::bigint);
  END IF;
  RETURN jsonb_build_object('movements',rows,'next',NULL);
END;
$$;

-- The valuation must agree with the balances it summarises; differences are reported, never repaired here.
CREATE FUNCTION inventory.valuation_check(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  checked integer;
  drift jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT count(*),COALESCE(jsonb_agg(jsonb_build_object('warehouseId',x.warehouse_id,'itemId',x.stock_item_id,
    'valuationQty',trim_scale(x.vq)::text,'balanceQty',trim_scale(x.bq)::text)
    ORDER BY x.warehouse_id,x.stock_item_id) FILTER (WHERE x.vq<>x.bq),'[]'::jsonb) INTO checked,drift FROM (
    SELECT t.warehouse_id,t.stock_item_id,t.bq,COALESCE(s.qty,0) vq FROM (
      SELECT b.warehouse_id,b.stock_item_id,sum(b.qty) bq FROM inventory.stock_balances b
      WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id GROUP BY 1,2) t
    LEFT JOIN inventory.stock_valuations s ON s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id
      AND s.warehouse_id=t.warehouse_id AND s.stock_item_id=t.stock_item_id) x;
  RETURN jsonb_build_object('checkedItems',checked,'consistent',jsonb_array_length(drift)=0,'mismatches',drift);
END;
$$;

-- ---------------------------------------------------------------- ownership, grants and API wrappers
GRANT CREATE ON SCHEMA inventory TO tavora_inventory_writer;
ALTER FUNCTION inventory.apply_valuation(uuid,uuid,uuid,uuid,numeric,numeric,boolean) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.issue_stock_fefo(uuid,uuid,uuid,uuid,text,text,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.list_stock_valuation(uuid,uuid,uuid,uuid,uuid,integer) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.valuation_check(uuid,uuid) OWNER TO tavora_inventory_writer;
REVOKE CREATE ON SCHEMA inventory FROM tavora_inventory_writer;
REVOKE ALL ON FUNCTION inventory.apply_valuation(uuid,uuid,uuid,uuid,numeric,numeric,boolean),
  inventory.issue_stock_fefo(uuid,uuid,uuid,uuid,text,text,uuid),
  inventory.list_stock_valuation(uuid,uuid,uuid,uuid,uuid,integer),
  inventory.valuation_check(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION inventory.issue_stock_fefo(uuid,uuid,uuid,uuid,text,text,uuid),
  inventory.list_stock_valuation(uuid,uuid,uuid,uuid,uuid,integer),
  inventory.valuation_check(uuid,uuid) TO authenticated;
REVOKE tavora_inventory_writer FROM postgres;

CREATE FUNCTION api.issue_stock_fefo(p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_item_id uuid,p_qty text,p_reason text,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.issue_stock_fefo(p_tenant_id,p_branch_id,p_warehouse_id,p_item_id,p_qty,p_reason,p_operation_id) $$;
CREATE FUNCTION api.list_stock_valuation(p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_after_warehouse uuid,p_after_item uuid,p_limit integer)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.list_stock_valuation(p_tenant_id,p_branch_id,p_warehouse_id,p_after_warehouse,p_after_item,p_limit) $$;
CREATE FUNCTION api.valuation_check(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.valuation_check(p_tenant_id,p_branch_id) $$;
REVOKE ALL ON FUNCTION api.issue_stock_fefo(uuid,uuid,uuid,uuid,text,text,uuid),
  api.list_stock_valuation(uuid,uuid,uuid,uuid,uuid,integer),
  api.valuation_check(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.issue_stock_fefo(uuid,uuid,uuid,uuid,text,text,uuid),
  api.list_stock_valuation(uuid,uuid,uuid,uuid,uuid,integer),
  api.valuation_check(uuid,uuid) TO authenticated;

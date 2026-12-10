-- RD-10.02 (FR-14, AT-14, AT-X04, BRD-052, BRD-053, BRD-056, SECX-019, SECX-064): immutable stock movement ledger,
-- manual receipts and issues, an opening movement for every existing balance and real consumption of the KDS.
-- Decisions of the owner of 2026-12-10 (ADR-022, decisions 5 and 6): stock_balances becomes a projection that only
-- changes together with a movement written in the same transaction; existing balances get one 'opening' movement
-- with unknown cost (cost_known=false) until the owner reconciles it; the first start of a kitchen ticket consumes
-- its reservation as 'consumption' movements. Adjustments with approval, counts and waste belong to RD-10.04;
-- valuation (weighted average) belongs to RD-10.03, so unit_cost is only recorded here.

INSERT INTO core.permissions (code,description) VALUES
  ('stock.move','Registrar entradas y salidas manuales de inventario');
CREATE POLICY onboarding_read_stock_move_permission ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code='stock.move');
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
    'warehouses.manage','stock.manage','stock.read','stock.move')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active' AND p.code='stock.move'
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

CREATE TABLE inventory.stock_movements (
  seq bigint GENERATED ALWAYS AS IDENTITY,
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  balance_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('opening','receipt','issue','consumption')),
  qty_delta numeric(20,6) NOT NULL CHECK (qty_delta<>0),
  balance_after numeric(20,6) NOT NULL CHECK (balance_after>=0),
  unit_cost numeric(20,8) NOT NULL DEFAULT 0 CHECK (unit_cost>=0),
  cost_known boolean NOT NULL DEFAULT false,
  source_type text NOT NULL CHECK (source_type IN ('opening','manual','order_line')),
  source_id uuid,
  reason text CHECK (reason IS NULL OR char_length(reason) BETWEEN 3 AND 200),
  operation_id uuid,
  actor_id uuid,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (seq),
  CHECK ((kind IN ('opening','receipt') AND qty_delta>0) OR (kind IN ('issue','consumption') AND qty_delta<0)),
  CHECK (kind<>'issue' OR (reason IS NOT NULL AND source_type='manual')),
  CHECK (kind<>'consumption' OR (source_type='order_line' AND source_id IS NOT NULL)),
  FOREIGN KEY (tenant_id,branch_id,balance_id) REFERENCES inventory.stock_balances(tenant_id,branch_id,id)
);
CREATE INDEX stock_movement_balance ON inventory.stock_movements(tenant_id,branch_id,balance_id,seq);
CREATE INDEX stock_movement_branch ON inventory.stock_movements(tenant_id,branch_id,seq DESC);
-- A reservation line is consumed at most once per balance (BRD-027), whatever the caller does.
CREATE UNIQUE INDEX stock_movement_consumption_once ON inventory.stock_movements(tenant_id,source_id,balance_id)
  WHERE kind='consumption';

-- Existing balances enter the ledger as one opening movement with unknown cost (ADR-022, decision 6); then the
-- reservations that the previous kitchen version only marked as consumed leave the balance as consumption movements.
-- Done before the guard triggers exist; on an empty database it does nothing.
INSERT INTO inventory.stock_movements (tenant_id,branch_id,balance_id,kind,qty_delta,balance_after,source_type,reason)
SELECT b.tenant_id,b.branch_id,b.id,'opening',b.qty,b.qty,'opening','Saldo existente al activar el libro'
FROM inventory.stock_balances b WHERE b.qty>0 ORDER BY b.id;
DO $$
DECLARE
  r record;
  after_qty numeric;
BEGIN
  FOR r IN SELECT x.tenant_id,x.branch_id,x.balance_id,x.order_line_id,x.consumed_qty
    FROM inventory.stock_reservations x WHERE x.consumed_qty>0 ORDER BY x.balance_id,x.id
  LOOP
    UPDATE inventory.stock_balances b SET qty=b.qty-r.consumed_qty,reserved=b.reserved-r.consumed_qty
    WHERE b.tenant_id=r.tenant_id AND b.branch_id=r.branch_id AND b.id=r.balance_id RETURNING b.qty INTO after_qty;
    INSERT INTO inventory.stock_movements (tenant_id,branch_id,balance_id,kind,qty_delta,balance_after,source_type,
      source_id,reason)
    VALUES (r.tenant_id,r.branch_id,r.balance_id,'consumption',-r.consumed_qty,after_qty,'order_line',r.order_line_id,NULL);
  END LOOP;
END;
$$;

ALTER TABLE inventory.stock_movements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON inventory.stock_movements FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION inventory.forbid_movement_change() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  RAISE EXCEPTION 'stock_movement_immutable' USING ERRCODE='PT409';
END;
$$;
CREATE TRIGGER stock_movement_no_change BEFORE UPDATE OR DELETE ON inventory.stock_movements
  FOR EACH ROW EXECUTE FUNCTION inventory.forbid_movement_change();
CREATE TRIGGER stock_movement_no_truncate BEFORE TRUNCATE ON inventory.stock_movements
  FOR EACH STATEMENT EXECUTE FUNCTION inventory.forbid_movement_change();
REVOKE ALL ON FUNCTION inventory.forbid_movement_change() FROM PUBLIC,anon,authenticated,service_role;

-- The projection and the ledger never disagree at the moment a movement is written.
CREATE FUNCTION inventory.check_movement() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  current_qty numeric;
BEGIN
  SELECT b.qty INTO current_qty FROM inventory.stock_balances b
  WHERE b.tenant_id=NEW.tenant_id AND b.branch_id=NEW.branch_id AND b.id=NEW.balance_id;
  IF current_qty IS DISTINCT FROM NEW.balance_after THEN
    RAISE EXCEPTION 'stock_movement_balance_mismatch' USING ERRCODE='PT409';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER stock_movement_check BEFORE INSERT ON inventory.stock_movements
  FOR EACH ROW EXECUTE FUNCTION inventory.check_movement();
REVOKE ALL ON FUNCTION inventory.check_movement() FROM PUBLIC,anon,authenticated,service_role;

-- Grants of the inventory writer role for the ledger. Its functions are the only code that reaches these tables; each
-- command checks its own permission first. The internal policies below only require an active member of the tenant
-- so that the consumption of the kitchen (which has no stock permission) can run through the same code.
GRANT SELECT,INSERT ON inventory.stock_movements TO tavora_inventory_writer;
GRANT UPDATE (qty,reserved) ON inventory.stock_balances TO tavora_inventory_writer;
GRANT SELECT ON inventory.stock_reservations TO tavora_inventory_writer;
GRANT UPDATE (consumed_qty) ON inventory.stock_reservations TO tavora_inventory_writer;
GRANT INSERT ON ops.outbox_events TO tavora_inventory_writer;
CREATE POLICY inv_movement_read ON inventory.stock_movements FOR SELECT TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'stock.read',branch_id) OR api.has_permission(tenant_id,'warehouses.manage',branch_id)
    OR api.has_permission(tenant_id,'stock.move',branch_id) OR EXISTS (SELECT FROM core.memberships m
      WHERE m.tenant_id=stock_movements.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY inv_movement_insert ON inventory.stock_movements FOR INSERT TO tavora_inventory_writer
  WITH CHECK (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_movements.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY inv_balance_member_read ON inventory.stock_balances FOR SELECT TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_balances.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY inv_balance_member_update ON inventory.stock_balances FOR UPDATE TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_balances.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'))
  WITH CHECK (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_balances.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY inv_reservation_read ON inventory.stock_reservations FOR SELECT TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_reservations.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY inv_reservation_consume ON inventory.stock_reservations FOR UPDATE TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_reservations.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'))
  WITH CHECK (consumed_qty>0 AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_reservations.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
-- Row locks (FOR SHARE) on the warehouse and the item taken by a movement are UPDATE-policy checked; they never
-- allow a write because the WITH CHECK is false.
CREATE POLICY inv_warehouse_lock ON inventory.warehouses FOR UPDATE TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'stock.move',branch_id)) WITH CHECK (false);
CREATE POLICY inv_item_lock ON inventory.stock_items FOR UPDATE TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_items.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active')) WITH CHECK (false);
CREATE POLICY inv_outbox_insert ON ops.outbox_events FOR INSERT TO tavora_inventory_writer
  WITH CHECK (aggregate_type='stock_balance' AND event_type='stock.moved' AND EXISTS (SELECT FROM core.memberships m
    WHERE m.tenant_id=outbox_events.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
ALTER POLICY audit_inventory ON ops.audit_events
  WITH CHECK (action IN ('inventory.warehouse_create','inventory.warehouse_update','inventory.warehouse_archive',
      'inventory.item_create','inventory.item_archive','inventory.lot_create','inventory.lot_status',
      'inventory.balance_open','inventory.limits','inventory.receipt','inventory.issue')
    AND resource_type IN ('warehouses','stock_items','lots','stock_balances','stock_limits','stock_movements')
    AND result='applied' AND reason_code='inventory' AND actor_user_id=(SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=audit_events.tenant_id
      AND m.id=audit_events.actor_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND (api.has_permission(tenant_id,'warehouses.manage',branch_id) OR api.has_permission(tenant_id,'stock.manage',branch_id)
      OR api.has_permission(tenant_id,'stock.move',branch_id)));
-- The kitchen no longer touches reservations: the consumption function of the inventory does.
DROP POLICY kds_reservation_consume ON inventory.stock_reservations;
REVOKE UPDATE (consumed_qty) ON inventory.stock_reservations FROM tavora_kds_writer;

-- ---------------------------------------------------------------- internal posting
-- Applies one movement to its balance and records it with its outbox event. Only called by the commands below.
CREATE FUNCTION inventory.post_movement(
  p_tenant_id uuid,p_branch_id uuid,p_balance_id uuid,p_kind text,p_delta numeric,p_release_reserved numeric,
  p_unit_cost numeric,p_cost_known boolean,p_source_type text,p_source_id uuid,p_reason text,p_operation_id uuid,
  p_actor uuid
) RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  after_qty numeric;
  movement uuid := gen_random_uuid();
  sequence_number bigint;
BEGIN
  UPDATE inventory.stock_balances b SET qty=b.qty+p_delta,reserved=b.reserved-p_release_reserved
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=p_balance_id RETURNING b.qty INTO after_qty;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  INSERT INTO inventory.stock_movements (id,tenant_id,branch_id,balance_id,kind,qty_delta,balance_after,unit_cost,
    cost_known,source_type,source_id,reason,operation_id,actor_id)
  VALUES (movement,p_tenant_id,p_branch_id,p_balance_id,p_kind,p_delta,after_qty,p_unit_cost,p_cost_known,
    p_source_type,p_source_id,p_reason,p_operation_id,p_actor) RETURNING seq INTO sequence_number;
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,
    correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'stock.moved','stock_balance',p_balance_id,sequence_number,p_operation_id,
    jsonb_build_object('movementId',movement,'balanceId',p_balance_id,'kind',p_kind));
  RETURN movement;
END;
$$;

-- ---------------------------------------------------------------- manual receipts and issues
CREATE FUNCTION inventory.receive_stock(
  p_tenant_id uuid,p_branch_id uuid,p_balance_id uuid,p_qty text,p_unit_cost text,p_reason text,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('receive',p_branch_id,p_balance_id,p_qty,p_unit_cost,
    NULLIF(btrim(COALESCE(p_reason,'')),'')));
  prior jsonb;
  actor uuid;
  qty numeric;
  cost numeric;
  reason text := NULLIF(btrim(COALESCE(p_reason,'')),'');
  bal record;
  warehouse record;
  item record;
  lot record;
  movement uuid;
  after_qty numeric;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.move',false,p_operation_id,'receive',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_balance_id IS NULL OR (reason IS NOT NULL AND char_length(reason) NOT BETWEEN 3 AND 200) THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  qty := inventory.inv_decimal(p_qty);
  cost := inventory.inv_decimal(p_unit_cost);
  IF qty IS NULL OR qty<=0 THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT b.warehouse_id,b.stock_item_id,b.lot_id INTO bal FROM inventory.stock_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=p_balance_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  -- Lock order: warehouse, item, balance (the archive commands take the first two in the same order).
  SELECT w.status INTO warehouse FROM inventory.warehouses w
  WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id AND w.id=bal.warehouse_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF warehouse.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  SELECT i.status INTO item FROM inventory.stock_items i WHERE i.tenant_id=p_tenant_id AND i.id=bal.stock_item_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF item.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  IF bal.lot_id IS NOT NULL THEN
    SELECT l.status INTO lot FROM inventory.lots l
    WHERE l.tenant_id=p_tenant_id AND l.stock_item_id=bal.stock_item_id AND l.id=bal.lot_id;
    IF lot.status='recalled' THEN RAISE EXCEPTION 'inventory_invalid_state' USING ERRCODE='PT409'; END IF;
  END IF;
  PERFORM 1 FROM inventory.stock_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=p_balance_id FOR UPDATE;
  movement := inventory.post_movement(p_tenant_id,p_branch_id,p_balance_id,'receipt',qty,0,COALESCE(cost,0),
    cost IS NOT NULL,'manual',NULL,reason,p_operation_id,actor);
  SELECT b.qty INTO after_qty FROM inventory.stock_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=p_balance_id;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.receipt','stock_movements',movement,
    jsonb_build_object('balanceId',p_balance_id,'qty',trim_scale(qty)::text,'costKnown',cost IS NOT NULL),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'receive',hash,
    jsonb_build_object('movementId',movement,'balanceId',p_balance_id,'kind','receipt',
      'qtyDelta',trim_scale(qty)::text,'balanceQty',trim_scale(after_qty)::text));
END;
$$;

-- AT-14 / AT-X04: the balance row is locked, availability is checked after the lock, and nothing goes negative.
CREATE FUNCTION inventory.issue_stock(
  p_tenant_id uuid,p_branch_id uuid,p_balance_id uuid,p_qty text,p_reason text,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('issue',p_branch_id,p_balance_id,p_qty,btrim(COALESCE(p_reason,''))));
  prior jsonb;
  actor uuid;
  qty numeric;
  reason text := NULLIF(btrim(COALESCE(p_reason,'')),'');
  bal record;
  warehouse record;
  item record;
  lot record;
  local_date date;
  movement uuid;
  after_qty numeric;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.move',false,p_operation_id,'issue',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_balance_id IS NULL OR reason IS NULL OR char_length(reason) NOT BETWEEN 3 AND 200 THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  qty := inventory.inv_decimal(p_qty);
  IF qty IS NULL OR qty<=0 THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT b.warehouse_id,b.stock_item_id,b.lot_id INTO bal FROM inventory.stock_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=p_balance_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  SELECT w.status INTO warehouse FROM inventory.warehouses w
  WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id AND w.id=bal.warehouse_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF warehouse.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  SELECT i.status INTO item FROM inventory.stock_items i WHERE i.tenant_id=p_tenant_id AND i.id=bal.stock_item_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF item.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  -- A quarantined, recalled or expired lot is not available for normal consumption (AT-17, AT-X15).
  IF bal.lot_id IS NOT NULL THEN
    SELECT (statement_timestamp() AT TIME ZONE br.timezone)::date INTO local_date FROM core.branches br
    WHERE br.tenant_id=p_tenant_id AND br.id=p_branch_id;
    SELECT l.status,l.expiry_date INTO lot FROM inventory.lots l
    WHERE l.tenant_id=p_tenant_id AND l.stock_item_id=bal.stock_item_id AND l.id=bal.lot_id;
    IF lot.status<>'active' OR (lot.expiry_date IS NOT NULL AND lot.expiry_date<local_date) THEN
      RAISE EXCEPTION 'inventory_lot_unavailable' USING ERRCODE='PT409';
    END IF;
  END IF;
  SELECT b.qty,b.reserved,b.quarantined INTO bal FROM inventory.stock_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=p_balance_id FOR UPDATE;
  IF qty>bal.qty-bal.reserved-bal.quarantined THEN
    RAISE EXCEPTION 'inventory_insufficient_stock' USING ERRCODE='PT409';
  END IF;
  movement := inventory.post_movement(p_tenant_id,p_branch_id,p_balance_id,'issue',-qty,0,0,false,'manual',NULL,
    reason,p_operation_id,actor);
  SELECT b.qty INTO after_qty FROM inventory.stock_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=p_balance_id;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.issue','stock_movements',movement,
    jsonb_build_object('balanceId',p_balance_id,'qty',trim_scale(qty)::text,'reason',reason),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'issue',hash,
    jsonb_build_object('movementId',movement,'balanceId',p_balance_id,'kind','issue',
      'qtyDelta',trim_scale(-qty)::text,'balanceQty',trim_scale(after_qty)::text));
END;
$$;

-- ---------------------------------------------------------------- consumption of reservations (kitchen)
-- Called inside the kitchen's first-start transaction. Balances are locked in id order (BRD-053); a reservation is
-- consumed once (consumed_qty=0 and the unique consumption index); the reserved amount leaves the balance with the
-- physical stock, so available does not move.
CREATE FUNCTION inventory.consume_reservations(
  p_tenant_id uuid,p_branch_id uuid,p_actor uuid,p_order_line_ids uuid[],p_operation_id uuid
) RETURNS integer LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  r record;
  amount numeric;
  total integer := 0;
BEGIN
  IF (SELECT auth.uid()) IS NULL OR p_actor IS NULL OR NOT EXISTS (SELECT FROM core.memberships m
    WHERE m.tenant_id=p_tenant_id AND m.id=p_actor AND m.user_id=(SELECT auth.uid()) AND m.status='active') THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  FOR r IN SELECT x.id,x.balance_id,x.order_line_id,x.qty,x.released_qty FROM inventory.stock_reservations x
    WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.order_line_id=ANY(p_order_line_ids)
      AND x.consumed_qty=0 AND x.qty-x.released_qty>0
    ORDER BY x.balance_id,x.id FOR UPDATE
  LOOP
    amount := r.qty-r.released_qty;
    PERFORM 1 FROM inventory.stock_balances b
    WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=r.balance_id FOR UPDATE;
    UPDATE inventory.stock_reservations x SET consumed_qty=amount WHERE x.id=r.id;
    PERFORM inventory.post_movement(p_tenant_id,p_branch_id,r.balance_id,'consumption',-amount,amount,0,false,
      'order_line',r.order_line_id,NULL,p_operation_id,p_actor);
    total := total+1;
  END LOOP;
  RETURN total;
END;
$$;

-- ---------------------------------------------------------------- reads
CREATE FUNCTION inventory.list_stock_movements(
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

-- BRD-056 / TD-11: the projection must equal the sum of its ledger; any difference is reported, never repaired here.
CREATE FUNCTION inventory.ledger_check(p_tenant_id uuid,p_branch_id uuid)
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
  SELECT count(*),COALESCE(jsonb_agg(jsonb_build_object('balanceId',x.id,'qty',trim_scale(x.qty)::text,
    'ledgerQty',trim_scale(x.ledger)::text) ORDER BY x.id) FILTER (WHERE x.qty<>x.ledger),'[]'::jsonb)
  INTO checked,drift FROM (
    SELECT b.id,b.qty,COALESCE((SELECT sum(m.qty_delta) FROM inventory.stock_movements m
      WHERE m.tenant_id=b.tenant_id AND m.branch_id=b.branch_id AND m.balance_id=b.id),0) ledger
    FROM inventory.stock_balances b WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id) x;
  RETURN jsonb_build_object('checkedBalances',checked,'consistent',jsonb_array_length(drift)=0,
    'mismatches',drift);
END;
$$;

-- ---------------------------------------------------------------- ownership, grants and API wrappers
GRANT tavora_inventory_writer TO postgres;
GRANT tavora_kds_writer TO postgres;
GRANT CREATE ON SCHEMA inventory TO tavora_inventory_writer;
ALTER FUNCTION inventory.check_movement() OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.post_movement(uuid,uuid,uuid,text,numeric,numeric,numeric,boolean,text,uuid,text,uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.receive_stock(uuid,uuid,uuid,text,text,text,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.issue_stock(uuid,uuid,uuid,text,text,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.consume_reservations(uuid,uuid,uuid,uuid[],uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.list_stock_movements(uuid,uuid,uuid,uuid,bigint,integer) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.ledger_check(uuid,uuid) OWNER TO tavora_inventory_writer;
REVOKE CREATE ON SCHEMA inventory FROM tavora_inventory_writer;
REVOKE ALL ON FUNCTION inventory.post_movement(uuid,uuid,uuid,text,numeric,numeric,numeric,boolean,text,uuid,text,uuid,uuid),
  inventory.receive_stock(uuid,uuid,uuid,text,text,text,uuid),
  inventory.issue_stock(uuid,uuid,uuid,text,text,uuid),
  inventory.consume_reservations(uuid,uuid,uuid,uuid[],uuid),
  inventory.list_stock_movements(uuid,uuid,uuid,uuid,bigint,integer),
  inventory.ledger_check(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION inventory.receive_stock(uuid,uuid,uuid,text,text,text,uuid),
  inventory.issue_stock(uuid,uuid,uuid,text,text,uuid),
  inventory.list_stock_movements(uuid,uuid,uuid,uuid,bigint,integer),
  inventory.ledger_check(uuid,uuid) TO authenticated;
-- The kitchen function (owner tavora_kds_writer) is the only caller of the consumption.
GRANT EXECUTE ON FUNCTION inventory.consume_reservations(uuid,uuid,uuid,uuid[],uuid) TO tavora_kds_writer;
GRANT USAGE ON SCHEMA inventory TO tavora_kds_writer;

-- Kitchen first start now consumes through the ledger (replaces the RD-09 definition; owner and grants are kept).
CREATE OR REPLACE FUNCTION sales.transition_kitchen_ticket(
  p_tenant_id uuid,p_branch_id uuid,p_ticket_id uuid,p_target text,p_expected_version bigint,p_reason text,
  p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.kitchen_hash(jsonb_build_array('transition',p_branch_id,p_ticket_id,p_target,p_expected_version,
    NULLIF(btrim(COALESCE(p_reason,'')),'')));
  prior jsonb;
  actor uuid;
  tk record;
  backward boolean;
  revision bigint;
  consumed integer := 0;
  event_name text;
  reason text := NULLIF(btrim(COALESCE(p_reason,'')),'');
  now_at timestamptz := statement_timestamp();
BEGIN
  prior := sales.kitchen_gate(p_tenant_id,p_branch_id,'kds.operate',p_operation_id,'transition',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_ticket_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1
    OR p_target NOT IN ('accepted','in_progress','ready','delivered') THEN
    RAISE EXCEPTION 'kds_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.kitchen_actor(p_tenant_id);
  SELECT t.* INTO tk FROM sales.kitchen_tickets t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id=p_ticket_id FOR UPDATE;
  IF NOT FOUND OR NOT sales.kitchen_can_see(p_tenant_id,p_branch_id,tk.station_id) THEN
    RAISE EXCEPTION 'kds_not_found' USING ERRCODE='PT404';
  END IF;
  IF tk.version<>p_expected_version THEN RAISE EXCEPTION 'kds_version_conflict' USING ERRCODE='PT409'; END IF;
  backward := (tk.status='ready' AND p_target='in_progress') OR (tk.status='delivered' AND p_target='ready');
  IF NOT backward AND NOT (
    (tk.status='new' AND p_target IN ('accepted','in_progress'))
    OR (tk.status='accepted' AND p_target='in_progress')
    OR (tk.status='in_progress' AND p_target='ready')
    OR (tk.status='ready' AND p_target='delivered')) THEN
    RAISE EXCEPTION 'kds_state' USING ERRCODE='PT409';
  END IF;
  IF backward THEN
    IF NOT api.has_permission(p_tenant_id,'kds.recover',p_branch_id) THEN
      RAISE EXCEPTION 'kds_forbidden' USING ERRCODE='42501';
    END IF;
    IF reason IS NULL OR char_length(reason) NOT BETWEEN 3 AND 300 THEN
      RAISE EXCEPTION 'kds_invalid' USING ERRCODE='PT422';
    END IF;
  END IF;
  -- First start of the ticket: the reservation of its lines is consumed once, as a ledger movement; recovery never consumes again.
  IF p_target='in_progress' AND tk.started_at IS NULL THEN
    consumed := inventory.consume_reservations(p_tenant_id,p_branch_id,actor,
      ARRAY(SELECT l.order_line_id FROM sales.kitchen_ticket_lines l
        WHERE l.tenant_id=p_tenant_id AND l.ticket_id=p_ticket_id ORDER BY l.order_line_id),p_operation_id);
  END IF;
  UPDATE sales.kitchen_tickets SET status=p_target,version=version+1,
    accepted_at=CASE WHEN p_target='accepted' THEN now_at ELSE accepted_at END,
    started_at=CASE WHEN p_target='in_progress' AND started_at IS NULL THEN now_at ELSE started_at END,
    ready_at=CASE WHEN p_target='ready' THEN now_at WHEN backward AND p_target='in_progress' THEN NULL ELSE ready_at END,
    delivered_at=CASE WHEN p_target='delivered' THEN now_at WHEN backward AND p_target='ready' THEN NULL ELSE delivered_at END
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_ticket_id RETURNING version INTO STRICT revision;
  event_name := CASE WHEN backward THEN 'recovered' WHEN p_target='accepted' THEN 'accepted'
    WHEN p_target='in_progress' THEN 'started' WHEN p_target='ready' THEN 'ready' ELSE 'delivered' END;
  PERFORM sales.kitchen_event(p_tenant_id,p_branch_id,p_ticket_id,tk.station_id,event_name,tk.status,p_target,actor,reason);
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'kitchen.ticket_' || event_name,'kitchen_ticket',p_ticket_id,revision,p_operation_id,
    jsonb_build_object('ticketId',p_ticket_id,'orderId',tk.order_id,'stationId',tk.station_id,'status',p_target,'version',revision));
  IF backward THEN
    INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
    VALUES (p_tenant_id,p_branch_id,actor,'kds.recover','kitchen_tickets',p_ticket_id,'applied','kds',
      jsonb_build_object('before',jsonb_build_object('status',tk.status),'after',jsonb_build_object('status',p_target,'reason',reason)),
      p_operation_id);
  END IF;
  RETURN sales.kitchen_finish(p_tenant_id,p_branch_id,p_operation_id,'transition',hash,
    jsonb_build_object('ticketId',p_ticket_id,'status',p_target,'version',revision,'consumedReservations',consumed,
      'orderKitchenStatus',sales.order_kitchen_state(p_tenant_id,tk.order_id)));
END;
$$;

REVOKE tavora_kds_writer FROM postgres;
REVOKE tavora_inventory_writer FROM postgres;

CREATE FUNCTION api.receive_stock(p_tenant_id uuid,p_branch_id uuid,p_balance_id uuid,p_qty text,p_unit_cost text,p_reason text,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.receive_stock(p_tenant_id,p_branch_id,p_balance_id,p_qty,p_unit_cost,p_reason,p_operation_id) $$;
CREATE FUNCTION api.issue_stock(p_tenant_id uuid,p_branch_id uuid,p_balance_id uuid,p_qty text,p_reason text,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.issue_stock(p_tenant_id,p_branch_id,p_balance_id,p_qty,p_reason,p_operation_id) $$;
CREATE FUNCTION api.list_stock_movements(p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_item_id uuid,p_after_seq bigint,p_limit integer)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.list_stock_movements(p_tenant_id,p_branch_id,p_warehouse_id,p_item_id,p_after_seq,p_limit) $$;
CREATE FUNCTION api.ledger_check(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.ledger_check(p_tenant_id,p_branch_id) $$;
REVOKE ALL ON FUNCTION api.receive_stock(uuid,uuid,uuid,text,text,text,uuid),
  api.issue_stock(uuid,uuid,uuid,text,text,uuid),
  api.list_stock_movements(uuid,uuid,uuid,uuid,bigint,integer),
  api.ledger_check(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.receive_stock(uuid,uuid,uuid,text,text,text,uuid),
  api.issue_stock(uuid,uuid,uuid,text,text,uuid),
  api.list_stock_movements(uuid,uuid,uuid,uuid,bigint,integer),
  api.ledger_check(uuid,uuid) TO authenticated;

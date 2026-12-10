-- RD-10.04 (FR-14, AT-14, AT-17, BRD-052, BRD-056, BRD-059, SECX-019, SECX-064): physical counts, adjustments and waste
-- with approval by a different person, per-tenant thresholds, expiry alerts and a reconciliation report.
-- ADR-022, decision 8. Every change of stock goes through the movement ledger; an adjustment is a request that becomes a
-- movement only when it is applied. Requests above the tenant threshold (or whose value is unknown) need an approver
-- who is not the requester; requests at or below a threshold greater than zero apply at once and are marked automatic.

-- postgres is not a superuser on the managed platform: it replaces functions owned by the writer role only as a member.
GRANT tavora_inventory_writer TO postgres;

INSERT INTO core.permissions (code,description) VALUES
  ('stock.adjust','Contar inventario y solicitar ajustes y mermas'),
  ('stock.approve','Aprobar o rechazar ajustes y mermas de inventario');
CREATE POLICY onboarding_read_stock_review_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code IN ('stock.adjust','stock.approve'));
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
    'warehouses.manage','stock.manage','stock.read','stock.move','stock.adjust','stock.approve')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active' AND p.code IN ('stock.adjust','stock.approve')
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

-- ---------------------------------------------------------------- ledger kinds
ALTER TABLE inventory.stock_movements
  DROP CONSTRAINT stock_movements_kind_check,
  DROP CONSTRAINT stock_movements_source_type_check,
  DROP CONSTRAINT stock_movements_check,
  ADD CONSTRAINT stock_movement_kind CHECK (kind IN ('opening','receipt','issue','consumption','adjustment','waste')),
  ADD CONSTRAINT stock_movement_source CHECK (source_type IN ('opening','manual','order_line','adjustment')),
  ADD CONSTRAINT stock_movement_sign CHECK ((kind IN ('opening','receipt') AND qty_delta>0)
    OR (kind IN ('issue','consumption','waste') AND qty_delta<0) OR kind='adjustment'),
  ADD CONSTRAINT stock_movement_review CHECK (kind NOT IN ('adjustment','waste')
    OR (source_type='adjustment' AND source_id IS NOT NULL AND reason IS NOT NULL));

-- ---------------------------------------------------------------- tables
CREATE TABLE inventory.stock_policies (
  tenant_id uuid PRIMARY KEY REFERENCES core.tenants(id),
  auto_approve_value numeric(20,2) NOT NULL DEFAULT 0 CHECK (auto_approve_value>=0),
  expiry_alert_days integer NOT NULL DEFAULT 7 CHECK (expiry_alert_days BETWEEN 1 AND 90),
  version bigint NOT NULL DEFAULT 1 CHECK (version>0),
  updated_at timestamptz NOT NULL DEFAULT statement_timestamp()
);

CREATE TABLE inventory.stock_counts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  warehouse_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','closed')),
  opened_by uuid NOT NULL,
  opened_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  closed_by uuid,
  closed_at timestamptz,
  version bigint NOT NULL DEFAULT 1 CHECK (version>0),
  UNIQUE (tenant_id,branch_id,id),
  CHECK ((status='open' AND closed_by IS NULL AND closed_at IS NULL) OR (status='closed' AND closed_by IS NOT NULL AND closed_at IS NOT NULL)),
  FOREIGN KEY (tenant_id,branch_id,warehouse_id) REFERENCES inventory.warehouses(tenant_id,branch_id,id)
);
CREATE UNIQUE INDEX stock_count_one_open ON inventory.stock_counts(tenant_id,branch_id,warehouse_id) WHERE status='open';

CREATE TABLE inventory.stock_count_lines (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  count_id uuid NOT NULL,
  balance_id uuid NOT NULL,
  expected_qty numeric(20,6) NOT NULL CHECK (expected_qty>=0),
  counted_qty numeric(20,6) CHECK (counted_qty IS NULL OR counted_qty>=0),
  counted_by uuid,
  counted_at timestamptz,
  PRIMARY KEY (count_id,balance_id),
  CHECK ((counted_qty IS NULL) = (counted_by IS NULL)),
  FOREIGN KEY (tenant_id,branch_id,count_id) REFERENCES inventory.stock_counts(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id,balance_id) REFERENCES inventory.stock_balances(tenant_id,branch_id,id)
);

CREATE TABLE inventory.stock_adjustments (
  seq bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  balance_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('adjustment','waste')),
  qty_delta numeric(20,6) NOT NULL CHECK (qty_delta<>0),
  waste_reason text CHECK (waste_reason IN ('expired','damaged','spoiled','preparation_error','lost','other')),
  reason text NOT NULL CHECK (char_length(reason) BETWEEN 3 AND 200),
  count_id uuid,
  expected_qty numeric(20,6) CHECK (expected_qty IS NULL OR expected_qty>=0),
  estimated_value numeric(28,8) CHECK (estimated_value IS NULL OR estimated_value>=0),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','applied','rejected')),
  requested_by uuid NOT NULL,
  requested_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  decided_by uuid,
  decided_at timestamptz,
  decision_reason text CHECK (decision_reason IS NULL OR char_length(decision_reason) BETWEEN 3 AND 200),
  auto_applied boolean NOT NULL DEFAULT false,
  movement_id uuid,
  version bigint NOT NULL DEFAULT 1 CHECK (version>0),
  UNIQUE (tenant_id,branch_id,id),
  CHECK ((kind='waste' AND qty_delta<0 AND waste_reason IS NOT NULL) OR (kind='adjustment' AND waste_reason IS NULL)),
  CHECK ((status='pending' AND decided_by IS NULL AND decided_at IS NULL AND movement_id IS NULL AND NOT auto_applied)
    OR (status='applied' AND decided_by IS NOT NULL AND decided_at IS NOT NULL AND movement_id IS NOT NULL)
    OR (status='rejected' AND decided_by IS NOT NULL AND decided_at IS NOT NULL AND movement_id IS NULL AND decision_reason IS NOT NULL AND NOT auto_applied)),
  -- Two-person rule: a human decision is never taken by the requester; only an automatic application is.
  CHECK (status='pending' OR (auto_applied AND status='applied' AND decided_by=requested_by)
    OR (NOT auto_applied AND decided_by<>requested_by)),
  FOREIGN KEY (tenant_id,branch_id,balance_id) REFERENCES inventory.stock_balances(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id,count_id) REFERENCES inventory.stock_counts(tenant_id,branch_id,id)
);
CREATE INDEX stock_adjustment_branch ON inventory.stock_adjustments(tenant_id,branch_id,status,seq DESC);

-- A decided request is history: it never changes again and is never deleted.
CREATE FUNCTION inventory.guard_adjustment() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  IF TG_OP='DELETE' OR OLD.status<>'pending' THEN RAISE EXCEPTION 'stock_adjustment_immutable' USING ERRCODE='PT409'; END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER stock_adjustment_guard BEFORE UPDATE OR DELETE ON inventory.stock_adjustments
  FOR EACH ROW EXECUTE FUNCTION inventory.guard_adjustment();
REVOKE ALL ON FUNCTION inventory.guard_adjustment() FROM PUBLIC,anon,authenticated,service_role;

ALTER TABLE inventory.stock_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.stock_counts ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.stock_count_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.stock_adjustments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON inventory.stock_policies,inventory.stock_counts,inventory.stock_count_lines,inventory.stock_adjustments
  FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT,INSERT ON inventory.stock_policies,inventory.stock_counts,inventory.stock_count_lines,inventory.stock_adjustments
  TO tavora_inventory_writer;
GRANT UPDATE (auto_approve_value,expiry_alert_days,version,updated_at) ON inventory.stock_policies TO tavora_inventory_writer;
GRANT UPDATE (status,closed_by,closed_at,version) ON inventory.stock_counts TO tavora_inventory_writer;
GRANT UPDATE (counted_qty,counted_by,counted_at) ON inventory.stock_count_lines TO tavora_inventory_writer;
GRANT UPDATE (status,decided_by,decided_at,decision_reason,auto_applied,movement_id,version) ON inventory.stock_adjustments
  TO tavora_inventory_writer;
-- Internal policies: the commands check the permission first; these only keep the rows inside the member's tenant.
CREATE POLICY inv_policy_member ON inventory.stock_policies FOR ALL TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_policies.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'))
  WITH CHECK (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_policies.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY inv_count_member ON inventory.stock_counts FOR ALL TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_counts.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'))
  WITH CHECK (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_counts.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY inv_count_line_member ON inventory.stock_count_lines FOR ALL TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_count_lines.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'))
  WITH CHECK (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_count_lines.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY inv_adjustment_member ON inventory.stock_adjustments FOR ALL TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_adjustments.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'))
  WITH CHECK (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_adjustments.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));

-- The new roles also read and lock the warehouse they work in; events and audit accept the new actions.
ALTER POLICY inv_warehouse_read ON inventory.warehouses
  USING (api.has_permission(tenant_id,'stock.read',branch_id) OR api.has_permission(tenant_id,'warehouses.manage',branch_id)
    OR api.has_permission(tenant_id,'stock.move',branch_id) OR api.has_permission(tenant_id,'stock.adjust',branch_id)
    OR api.has_permission(tenant_id,'stock.approve',branch_id));
ALTER POLICY inv_warehouse_lock ON inventory.warehouses
  USING (api.has_permission(tenant_id,'stock.move',branch_id) OR api.has_permission(tenant_id,'stock.adjust',branch_id)
    OR api.has_permission(tenant_id,'stock.approve',branch_id));
ALTER POLICY inv_outbox_insert ON ops.outbox_events
  WITH CHECK (((aggregate_type='stock_balance' AND event_type='stock.moved')
      OR (aggregate_type='stock_adjustment' AND event_type IN ('stock.adjustment_requested','stock.adjustment_decided')))
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=outbox_events.tenant_id
      AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
ALTER POLICY audit_inventory ON ops.audit_events
  WITH CHECK (action IN ('inventory.warehouse_create','inventory.warehouse_update','inventory.warehouse_archive',
      'inventory.item_create','inventory.item_archive','inventory.lot_create','inventory.lot_status',
      'inventory.balance_open','inventory.limits','inventory.receipt','inventory.issue','inventory.policy',
      'inventory.count_open','inventory.count_close','inventory.adjustment_request','inventory.adjustment_decide')
    AND resource_type IN ('warehouses','stock_items','lots','stock_balances','stock_limits','stock_movements',
      'stock_policies','stock_counts','stock_adjustments')
    AND result='applied' AND reason_code='inventory' AND actor_user_id=(SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=audit_events.tenant_id
      AND m.id=audit_events.actor_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND (api.has_permission(tenant_id,'warehouses.manage',branch_id) OR api.has_permission(tenant_id,'stock.manage',branch_id)
      OR api.has_permission(tenant_id,'stock.move',branch_id) OR api.has_permission(tenant_id,'stock.adjust',branch_id)
      OR api.has_permission(tenant_id,'stock.approve',branch_id)));

-- ---------------------------------------------------------------- policy
CREATE FUNCTION inventory.get_stock_policy(p_tenant_id uuid,p_branch_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  p record;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id)
    OR api.has_permission(p_tenant_id,'stock.adjust',p_branch_id)
    OR api.has_permission(p_tenant_id,'stock.approve',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT s.auto_approve_value,s.expiry_alert_days,s.version INTO p FROM inventory.stock_policies s WHERE s.tenant_id=p_tenant_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('autoApproveValue','0','expiryAlertDays',7,'version',0);
  END IF;
  RETURN jsonb_build_object('autoApproveValue',trim_scale(p.auto_approve_value)::text,
    'expiryAlertDays',p.expiry_alert_days,'version',p.version);
END;
$$;

CREATE FUNCTION inventory.set_stock_policy(
  p_tenant_id uuid,p_branch_id uuid,p_auto_approve_value text,p_expiry_alert_days integer,p_expected_version bigint,
  p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('policy',p_auto_approve_value,p_expiry_alert_days,p_expected_version));
  prior jsonb;
  actor uuid;
  amount numeric;
  current_version bigint;
  new_version bigint;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.manage',true,p_operation_id,'policy',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_auto_approve_value IS NULL OR p_auto_approve_value !~ '^(0|[1-9][0-9]{0,17})(\.[0-9]{1,2})?$'
    OR p_expiry_alert_days IS NULL OR p_expiry_alert_days NOT BETWEEN 1 AND 90
    OR p_expected_version IS NULL OR p_expected_version<0 THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  amount := p_auto_approve_value::numeric;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT s.version INTO current_version FROM inventory.stock_policies s WHERE s.tenant_id=p_tenant_id FOR UPDATE;
  IF NOT FOUND THEN
    IF p_expected_version<>0 THEN RAISE EXCEPTION 'inventory_version_conflict' USING ERRCODE='PT409'; END IF;
    INSERT INTO inventory.stock_policies (tenant_id,auto_approve_value,expiry_alert_days)
    VALUES (p_tenant_id,amount,p_expiry_alert_days) RETURNING version INTO new_version;
  ELSE
    IF current_version<>p_expected_version THEN RAISE EXCEPTION 'inventory_version_conflict' USING ERRCODE='PT409'; END IF;
    UPDATE inventory.stock_policies s SET auto_approve_value=amount,expiry_alert_days=p_expiry_alert_days,
      version=s.version+1,updated_at=statement_timestamp() WHERE s.tenant_id=p_tenant_id RETURNING s.version INTO new_version;
  END IF;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.policy','stock_policies',p_tenant_id,
    jsonb_build_object('autoApproveValue',trim_scale(amount)::text,'expiryAlertDays',p_expiry_alert_days),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'policy',hash,
    jsonb_build_object('autoApproveValue',trim_scale(amount)::text,'expiryAlertDays',p_expiry_alert_days,'version',new_version));
END;
$$;

-- ---------------------------------------------------------------- adjustments and waste
-- Applies a pending request as one ledger movement. Lock order: request, warehouse, item, balance, valuation.
CREATE FUNCTION inventory.apply_adjustment(
  p_tenant_id uuid,p_branch_id uuid,p_adjustment_id uuid,p_actor uuid,p_auto boolean,p_decision_reason text,
  p_operation_id uuid
) RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  a record;
  bal record;
  warehouse record;
  item record;
  cur record;
  movement uuid;
  version_after bigint;
BEGIN
  SELECT x.balance_id,x.kind,x.qty_delta,x.reason,x.expected_qty,x.count_id INTO a FROM inventory.stock_adjustments x
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.id=p_adjustment_id AND x.status='pending' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_invalid_state' USING ERRCODE='PT409'; END IF;
  SELECT b.warehouse_id,b.stock_item_id INTO bal FROM inventory.stock_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=a.balance_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  SELECT w.status INTO warehouse FROM inventory.warehouses w
  WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id AND w.id=bal.warehouse_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF warehouse.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  SELECT i.status INTO item FROM inventory.stock_items i WHERE i.tenant_id=p_tenant_id AND i.id=bal.stock_item_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF item.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  SELECT b.qty,b.reserved,b.quarantined INTO cur FROM inventory.stock_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=a.balance_id FOR UPDATE;
  -- A count adjustment is only valid while the balance is as it was when it was counted.
  IF a.expected_qty IS NOT NULL AND cur.qty<>a.expected_qty THEN
    RAISE EXCEPTION 'inventory_count_stale' USING ERRCODE='PT409';
  END IF;
  IF cur.qty+a.qty_delta<cur.reserved+cur.quarantined THEN
    RAISE EXCEPTION 'inventory_insufficient_stock' USING ERRCODE='PT409';
  END IF;
  movement := inventory.post_movement(p_tenant_id,p_branch_id,a.balance_id,a.kind,a.qty_delta,0,0,false,'adjustment',
    p_adjustment_id,a.reason,p_operation_id,p_actor);
  UPDATE inventory.stock_adjustments x SET status='applied',decided_by=p_actor,decided_at=statement_timestamp(),
    decision_reason=p_decision_reason,auto_applied=p_auto,movement_id=movement,version=x.version+1
  WHERE x.tenant_id=p_tenant_id AND x.id=p_adjustment_id RETURNING x.version INTO version_after;
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,
    correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'stock.adjustment_decided','stock_adjustment',p_adjustment_id,version_after,
    p_operation_id,jsonb_build_object('adjustmentId',p_adjustment_id,'status','applied','kind',a.kind,'auto',p_auto));
  RETURN movement;
END;
$$;

-- Creates a request; when its value is known and not above a positive tenant threshold it is applied at once.
CREATE FUNCTION inventory.new_adjustment(
  p_tenant_id uuid,p_branch_id uuid,p_actor uuid,p_balance_id uuid,p_kind text,p_delta numeric,p_waste_reason text,
  p_reason text,p_count_id uuid,p_expected_qty numeric,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  bal record;
  estimate numeric;
  threshold numeric;
  adjustment uuid := gen_random_uuid();
  auto boolean;
  movement uuid;
BEGIN
  SELECT b.warehouse_id,b.stock_item_id INTO bal FROM inventory.stock_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=p_balance_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  -- The balance is locked before the request row exists: inserting the row takes a key-share lock on the balance, and two
  -- requests that each held it and then asked for the update lock would deadlock. Order: warehouse, item, balance.
  PERFORM 1 FROM inventory.warehouses w WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id
    AND w.id=bal.warehouse_id FOR SHARE;
  PERFORM 1 FROM inventory.stock_items i WHERE i.tenant_id=p_tenant_id AND i.id=bal.stock_item_id FOR SHARE;
  PERFORM 1 FROM inventory.stock_balances b WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id
    AND b.id=p_balance_id FOR UPDATE;
  SELECT CASE WHEN s.costed_qty>0 THEN round(abs(p_delta)*s.value/s.costed_qty,8) END INTO estimate
  FROM inventory.stock_valuations s WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id
    AND s.warehouse_id=bal.warehouse_id AND s.stock_item_id=bal.stock_item_id;
  SELECT s.auto_approve_value INTO threshold FROM inventory.stock_policies s WHERE s.tenant_id=p_tenant_id;
  auto := COALESCE(threshold,0)>0 AND estimate IS NOT NULL AND estimate<=threshold;
  INSERT INTO inventory.stock_adjustments (id,tenant_id,branch_id,balance_id,kind,qty_delta,waste_reason,reason,count_id,
    expected_qty,estimated_value,requested_by)
  VALUES (adjustment,p_tenant_id,p_branch_id,p_balance_id,p_kind,p_delta,p_waste_reason,p_reason,p_count_id,
    p_expected_qty,estimate,p_actor);
  IF auto THEN
    movement := inventory.apply_adjustment(p_tenant_id,p_branch_id,adjustment,p_actor,true,NULL,p_operation_id);
    RETURN jsonb_build_object('adjustmentId',adjustment,'status','applied','autoApplied',true,'movementId',movement,'version',2);
  END IF;
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,
    correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'stock.adjustment_requested','stock_adjustment',adjustment,1,p_operation_id,
    jsonb_build_object('adjustmentId',adjustment,'kind',p_kind));
  RETURN jsonb_build_object('adjustmentId',adjustment,'status','pending','autoApplied',false,'movementId',NULL,'version',1);
END;
$$;

CREATE FUNCTION inventory.request_adjustment(
  p_tenant_id uuid,p_branch_id uuid,p_balance_id uuid,p_kind text,p_qty text,p_waste_reason text,p_reason text,
  p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('request_adjustment',p_branch_id,p_balance_id,p_kind,p_qty,
    p_waste_reason,btrim(COALESCE(p_reason,''))));
  prior jsonb;
  actor uuid;
  delta numeric;
  reason text := NULLIF(btrim(COALESCE(p_reason,'')),'');
  result jsonb;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.adjust',false,p_operation_id,'request_adjustment',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_balance_id IS NULL OR p_kind NOT IN ('adjustment','waste') OR reason IS NULL
    OR char_length(reason) NOT BETWEEN 3 AND 200 OR p_qty IS NULL
    OR p_qty !~ '^-?(0|[1-9][0-9]{0,13})(\.[0-9]{1,6})?$'
    OR (p_kind='waste' AND (p_waste_reason IS NULL OR p_waste_reason NOT IN ('expired','damaged','spoiled','preparation_error','lost','other')))
    OR (p_kind='adjustment' AND p_waste_reason IS NOT NULL) THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  delta := p_qty::numeric;
  IF p_kind='waste' THEN
    IF delta<=0 THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
    delta := -delta;
  END IF;
  IF delta=0 THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  actor := inventory.inv_actor(p_tenant_id);
  result := inventory.new_adjustment(p_tenant_id,p_branch_id,actor,p_balance_id,p_kind,delta,p_waste_reason,reason,NULL,NULL,
    p_operation_id);
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.adjustment_request','stock_adjustments',
    (result->>'adjustmentId')::uuid,jsonb_build_object('balanceId',p_balance_id,'kind',p_kind,
      'qtyDelta',trim_scale(delta)::text,'wasteReason',p_waste_reason,'reason',reason,
      'autoApplied',result->'autoApplied'),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'request_adjustment',hash,result);
END;
$$;

CREATE FUNCTION inventory.decide_adjustment(
  p_tenant_id uuid,p_branch_id uuid,p_adjustment_id uuid,p_decision text,p_expected_version bigint,p_reason text,
  p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('decide_adjustment',p_branch_id,p_adjustment_id,p_decision,
    p_expected_version,btrim(COALESCE(p_reason,''))));
  prior jsonb;
  actor uuid;
  a record;
  note text := NULLIF(btrim(COALESCE(p_reason,'')),'');
  movement uuid;
  version_after bigint;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.approve',false,p_operation_id,'decide_adjustment',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_adjustment_id IS NULL OR p_decision NOT IN ('approve','reject') OR p_expected_version IS NULL OR p_expected_version<1
    OR (note IS NOT NULL AND char_length(note) NOT BETWEEN 3 AND 200)
    OR (p_decision='reject' AND note IS NULL) THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT x.status,x.version,x.requested_by,x.kind INTO a FROM inventory.stock_adjustments x
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.id=p_adjustment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF a.requested_by=actor THEN RAISE EXCEPTION 'inventory_self_approval' USING ERRCODE='42501'; END IF;
  IF a.version<>p_expected_version THEN RAISE EXCEPTION 'inventory_version_conflict' USING ERRCODE='PT409'; END IF;
  IF a.status<>'pending' THEN RAISE EXCEPTION 'inventory_invalid_state' USING ERRCODE='PT409'; END IF;
  IF p_decision='approve' THEN
    movement := inventory.apply_adjustment(p_tenant_id,p_branch_id,p_adjustment_id,actor,false,note,p_operation_id);
    version_after := p_expected_version+1;
  ELSE
    UPDATE inventory.stock_adjustments x SET status='rejected',decided_by=actor,decided_at=statement_timestamp(),
      decision_reason=note,version=x.version+1
    WHERE x.tenant_id=p_tenant_id AND x.id=p_adjustment_id RETURNING x.version INTO version_after;
    INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,
      correlation_id,payload)
    VALUES (p_tenant_id,p_branch_id,'stock.adjustment_decided','stock_adjustment',p_adjustment_id,version_after,
      p_operation_id,jsonb_build_object('adjustmentId',p_adjustment_id,'status','rejected','kind',a.kind,'auto',false));
  END IF;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.adjustment_decide','stock_adjustments',
    p_adjustment_id,jsonb_build_object('decision',p_decision,'reason',note),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'decide_adjustment',hash,
    jsonb_build_object('adjustmentId',p_adjustment_id,'status',CASE WHEN p_decision='approve' THEN 'applied' ELSE 'rejected' END,
      'movementId',movement,'version',version_after));
END;
$$;

-- ---------------------------------------------------------------- counts
CREATE FUNCTION inventory.open_stock_count(p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_operation_id uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('open_count',p_branch_id,p_warehouse_id));
  prior jsonb;
  actor uuid;
  warehouse record;
  count_id uuid := gen_random_uuid();
  lines integer;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.adjust',false,p_operation_id,'open_count',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_warehouse_id IS NULL THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT w.status INTO warehouse FROM inventory.warehouses w
  WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id AND w.id=p_warehouse_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF warehouse.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  BEGIN
    INSERT INTO inventory.stock_counts (id,tenant_id,branch_id,warehouse_id,opened_by)
    VALUES (count_id,p_tenant_id,p_branch_id,p_warehouse_id,actor);
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'inventory_count_open' USING ERRCODE='PT409';
  END;
  INSERT INTO inventory.stock_count_lines (tenant_id,branch_id,count_id,balance_id,expected_qty)
  SELECT b.tenant_id,b.branch_id,count_id,b.id,b.qty FROM inventory.stock_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.warehouse_id=p_warehouse_id;
  GET DIAGNOSTICS lines = ROW_COUNT;
  IF lines=0 THEN RAISE EXCEPTION 'inventory_invalid_state' USING ERRCODE='PT409'; END IF;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.count_open','stock_counts',count_id,
    jsonb_build_object('warehouseId',p_warehouse_id,'lines',lines),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'open_count',hash,
    jsonb_build_object('countId',count_id,'warehouseId',p_warehouse_id,'status','open','version',1,'lines',lines));
END;
$$;

CREATE FUNCTION inventory.record_count_line(
  p_tenant_id uuid,p_branch_id uuid,p_count_id uuid,p_balance_id uuid,p_counted_qty text,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('count_line',p_branch_id,p_count_id,p_balance_id,p_counted_qty));
  prior jsonb;
  actor uuid;
  counted numeric;
  c record;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.adjust',false,p_operation_id,'count_line',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_count_id IS NULL OR p_balance_id IS NULL THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  counted := inventory.inv_decimal(p_counted_qty);
  IF counted IS NULL THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT x.status INTO c FROM inventory.stock_counts x
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.id=p_count_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF c.status<>'open' THEN RAISE EXCEPTION 'inventory_invalid_state' USING ERRCODE='PT409'; END IF;
  UPDATE inventory.stock_count_lines l SET counted_qty=counted,counted_by=actor,counted_at=statement_timestamp()
  WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.count_id=p_count_id AND l.balance_id=p_balance_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'count_line',hash,
    jsonb_build_object('countId',p_count_id,'balanceId',p_balance_id,'countedQty',trim_scale(counted)::text));
END;
$$;

-- Closing turns every difference into a request (or applies it when it is automatic). Uncounted lines are left alone.
CREATE FUNCTION inventory.close_stock_count(p_tenant_id uuid,p_branch_id uuid,p_count_id uuid,p_operation_id uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('close_count',p_branch_id,p_count_id));
  prior jsonb;
  actor uuid;
  c record;
  l record;
  cur numeric;
  made jsonb;
  total integer := 0;
  automatic integer := 0;
  counted_lines integer := 0;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.adjust',false,p_operation_id,'close_count',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_count_id IS NULL THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT x.status,x.version INTO c FROM inventory.stock_counts x
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.id=p_count_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF c.status<>'open' THEN RAISE EXCEPTION 'inventory_invalid_state' USING ERRCODE='PT409'; END IF;
  FOR l IN SELECT x.balance_id,x.expected_qty,x.counted_qty FROM inventory.stock_count_lines x
    WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.count_id=p_count_id AND x.counted_qty IS NOT NULL
    ORDER BY x.balance_id
  LOOP
    counted_lines := counted_lines+1;
    SELECT b.qty INTO cur FROM inventory.stock_balances b
    WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=l.balance_id;
    IF cur<>l.expected_qty THEN RAISE EXCEPTION 'inventory_count_stale' USING ERRCODE='PT409'; END IF;
    IF l.counted_qty<>l.expected_qty THEN
      made := inventory.new_adjustment(p_tenant_id,p_branch_id,actor,l.balance_id,'adjustment',l.counted_qty-l.expected_qty,
        NULL,'Diferencia de conteo físico',p_count_id,l.expected_qty,p_operation_id);
      total := total+1;
      IF (made->>'autoApplied')::boolean THEN automatic := automatic+1; END IF;
    END IF;
  END LOOP;
  IF counted_lines=0 THEN RAISE EXCEPTION 'inventory_invalid_state' USING ERRCODE='PT409'; END IF;
  UPDATE inventory.stock_counts x SET status='closed',closed_by=actor,closed_at=statement_timestamp(),version=x.version+1
  WHERE x.tenant_id=p_tenant_id AND x.id=p_count_id;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.count_close','stock_counts',p_count_id,
    jsonb_build_object('countedLines',counted_lines,'adjustments',total,'autoApplied',automatic),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'close_count',hash,
    jsonb_build_object('countId',p_count_id,'status','closed','version',c.version+1,'countedLines',counted_lines,
      'adjustments',total,'autoApplied',automatic,'pending',total-automatic));
END;
$$;

CREATE FUNCTION inventory.get_stock_count(p_tenant_id uuid,p_branch_id uuid,p_count_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  c record;
  lines jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'stock.adjust',p_branch_id)
    OR api.has_permission(p_tenant_id,'stock.approve',p_branch_id)
    OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT x.id,x.warehouse_id,x.status,x.version,x.opened_at,x.closed_at INTO c FROM inventory.stock_counts x
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.id=p_count_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object('balanceId',l.balance_id,'sku',i.sku,'lotCode',lt.lot_code,
    'expectedQty',trim_scale(l.expected_qty)::text,
    'countedQty',CASE WHEN l.counted_qty IS NOT NULL THEN trim_scale(l.counted_qty)::text END)
    ORDER BY i.sku,lt.lot_code NULLS FIRST,l.balance_id),'[]'::jsonb) INTO lines
  FROM inventory.stock_count_lines l
  JOIN inventory.stock_balances b ON b.tenant_id=l.tenant_id AND b.branch_id=l.branch_id AND b.id=l.balance_id
  JOIN inventory.stock_items i ON i.tenant_id=b.tenant_id AND i.id=b.stock_item_id
  LEFT JOIN inventory.lots lt ON lt.tenant_id=b.tenant_id AND lt.stock_item_id=b.stock_item_id AND lt.id=b.lot_id
  WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.count_id=p_count_id;
  RETURN jsonb_build_object('countId',c.id,'warehouseId',c.warehouse_id,'status',c.status,'version',c.version,
    'openedAt',c.opened_at,'closedAt',c.closed_at,'lines',lines);
END;
$$;

-- ---------------------------------------------------------------- reads
CREATE FUNCTION inventory.list_adjustments(
  p_tenant_id uuid,p_branch_id uuid,p_status text,p_count_id uuid,p_after_seq bigint,p_limit integer
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  page_size integer := least(greatest(COALESCE(p_limit,50),1),100);
  rows jsonb;
  total integer;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'stock.adjust',p_branch_id)
    OR api.has_permission(p_tenant_id,'stock.approve',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  IF (p_status IS NOT NULL AND p_status NOT IN ('pending','applied','rejected'))
    OR (p_after_seq IS NOT NULL AND p_after_seq<1) THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT COALESCE(jsonb_agg(x.entry ORDER BY x.seq DESC),'[]'::jsonb),count(*) INTO rows,total FROM (
    SELECT a.seq,jsonb_build_object('seq',a.seq,'id',a.id,'balanceId',a.balance_id,'sku',i.sku,'lotCode',lt.lot_code,
      'kind',a.kind,'qtyDelta',trim_scale(a.qty_delta)::text,'wasteReason',a.waste_reason,'reason',a.reason,
      'countId',a.count_id,'status',a.status,'autoApplied',a.auto_applied,'requestedBy',a.requested_by,
      'requestedAt',a.requested_at,'decidedBy',a.decided_by,'decidedAt',a.decided_at,'decisionReason',a.decision_reason,
      'estimatedValue',CASE WHEN a.estimated_value IS NOT NULL THEN trim_scale(a.estimated_value)::text END,
      'movementId',a.movement_id,'version',a.version) entry
    FROM inventory.stock_adjustments a
    JOIN inventory.stock_balances b ON b.tenant_id=a.tenant_id AND b.branch_id=a.branch_id AND b.id=a.balance_id
    JOIN inventory.stock_items i ON i.tenant_id=b.tenant_id AND i.id=b.stock_item_id
    LEFT JOIN inventory.lots lt ON lt.tenant_id=b.tenant_id AND lt.stock_item_id=b.stock_item_id AND lt.id=b.lot_id
    WHERE a.tenant_id=p_tenant_id AND a.branch_id=p_branch_id
      AND (p_status IS NULL OR a.status=p_status) AND (p_count_id IS NULL OR a.count_id=p_count_id)
      AND (p_after_seq IS NULL OR a.seq<p_after_seq)
    ORDER BY a.seq DESC LIMIT page_size+1) x;
  IF total>page_size THEN
    RETURN jsonb_build_object('adjustments',rows-page_size,'next',(rows->(page_size-1)->>'seq')::bigint);
  END IF;
  RETURN jsonb_build_object('adjustments',rows,'next',NULL);
END;
$$;

-- Lots with stock that are expired or expire within the tenant's alert window (BRD-052/054). Quantities only.
CREATE FUNCTION inventory.list_expiry_alerts(p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  days integer;
  local_date date;
  rows jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'stock.adjust',p_branch_id)
    OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT COALESCE((SELECT s.expiry_alert_days FROM inventory.stock_policies s WHERE s.tenant_id=p_tenant_id),7) INTO days;
  SELECT (statement_timestamp() AT TIME ZONE br.timezone)::date INTO local_date FROM core.branches br
  WHERE br.tenant_id=p_tenant_id AND br.id=p_branch_id;
  SELECT COALESCE(jsonb_agg(x.entry ORDER BY x.expiry_date,x.sku,x.balance_id),'[]'::jsonb) INTO rows FROM (
    SELECT l.expiry_date,i.sku,b.id AS balance_id,jsonb_build_object('balanceId',b.id,'warehouseId',b.warehouse_id,
      'itemId',b.stock_item_id,'sku',i.sku,'lotCode',l.lot_code,'lotStatus',l.status,'expiryDate',l.expiry_date,
      'daysLeft',(l.expiry_date-local_date),'qty',trim_scale(b.qty)::text,
      'available',trim_scale(CASE WHEN l.status='active' AND l.expiry_date>=local_date
        THEN b.qty-b.reserved-b.quarantined ELSE 0 END)::text,
      'level',CASE WHEN l.expiry_date<local_date THEN 'expired' ELSE 'expiring' END) AS entry
    FROM inventory.stock_balances b
    JOIN inventory.lots l ON l.tenant_id=b.tenant_id AND l.stock_item_id=b.stock_item_id AND l.id=b.lot_id
    JOIN inventory.stock_items i ON i.tenant_id=b.tenant_id AND i.id=b.stock_item_id
    WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.qty>0 AND l.expiry_date IS NOT NULL
      AND l.status<>'recalled' AND l.expiry_date<=local_date+days
      AND (p_warehouse_id IS NULL OR b.warehouse_id=p_warehouse_id)) x;
  RETURN jsonb_build_object('alertDays',days,'alerts',rows);
END;
$$;

-- One report that gathers the ledger check, the valuation check and what still waits for a person (BRD-056).
CREATE FUNCTION inventory.reconcile_inventory(p_tenant_id uuid,p_branch_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  ledger jsonb;
  valuation jsonb;
  pending integer;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  ledger := inventory.ledger_check(p_tenant_id,p_branch_id);
  valuation := inventory.valuation_check(p_tenant_id,p_branch_id);
  SELECT count(*) INTO pending FROM inventory.stock_adjustments a
  WHERE a.tenant_id=p_tenant_id AND a.branch_id=p_branch_id AND a.status='pending';
  RETURN jsonb_build_object('ledger',ledger,'valuation',valuation,'pendingAdjustments',pending,
    'consistent',(ledger->>'consistent')::boolean AND (valuation->>'consistent')::boolean);
END;
$$;

-- ---------------------------------------------------------------- ownership, grants and API wrappers
GRANT CREATE ON SCHEMA inventory TO tavora_inventory_writer;
ALTER FUNCTION inventory.get_stock_policy(uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.set_stock_policy(uuid,uuid,text,integer,bigint,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.apply_adjustment(uuid,uuid,uuid,uuid,boolean,text,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.new_adjustment(uuid,uuid,uuid,uuid,text,numeric,text,text,uuid,numeric,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.request_adjustment(uuid,uuid,uuid,text,text,text,text,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.decide_adjustment(uuid,uuid,uuid,text,bigint,text,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.open_stock_count(uuid,uuid,uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.record_count_line(uuid,uuid,uuid,uuid,text,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.close_stock_count(uuid,uuid,uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.get_stock_count(uuid,uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.list_adjustments(uuid,uuid,text,uuid,bigint,integer) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.list_expiry_alerts(uuid,uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.reconcile_inventory(uuid,uuid) OWNER TO tavora_inventory_writer;
REVOKE CREATE ON SCHEMA inventory FROM tavora_inventory_writer;
REVOKE ALL ON FUNCTION inventory.get_stock_policy(uuid,uuid),
  inventory.set_stock_policy(uuid,uuid,text,integer,bigint,uuid),
  inventory.apply_adjustment(uuid,uuid,uuid,uuid,boolean,text,uuid),
  inventory.new_adjustment(uuid,uuid,uuid,uuid,text,numeric,text,text,uuid,numeric,uuid),
  inventory.request_adjustment(uuid,uuid,uuid,text,text,text,text,uuid),
  inventory.decide_adjustment(uuid,uuid,uuid,text,bigint,text,uuid),
  inventory.open_stock_count(uuid,uuid,uuid,uuid),
  inventory.record_count_line(uuid,uuid,uuid,uuid,text,uuid),
  inventory.close_stock_count(uuid,uuid,uuid,uuid),
  inventory.get_stock_count(uuid,uuid,uuid),
  inventory.list_adjustments(uuid,uuid,text,uuid,bigint,integer),
  inventory.list_expiry_alerts(uuid,uuid,uuid),
  inventory.reconcile_inventory(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION inventory.get_stock_policy(uuid,uuid),
  inventory.set_stock_policy(uuid,uuid,text,integer,bigint,uuid),
  inventory.request_adjustment(uuid,uuid,uuid,text,text,text,text,uuid),
  inventory.decide_adjustment(uuid,uuid,uuid,text,bigint,text,uuid),
  inventory.open_stock_count(uuid,uuid,uuid,uuid),
  inventory.record_count_line(uuid,uuid,uuid,uuid,text,uuid),
  inventory.close_stock_count(uuid,uuid,uuid,uuid),
  inventory.get_stock_count(uuid,uuid,uuid),
  inventory.list_adjustments(uuid,uuid,text,uuid,bigint,integer),
  inventory.list_expiry_alerts(uuid,uuid,uuid),
  inventory.reconcile_inventory(uuid,uuid) TO authenticated;
REVOKE tavora_inventory_writer FROM postgres;

CREATE FUNCTION api.get_stock_policy(p_tenant_id uuid,p_branch_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.get_stock_policy(p_tenant_id,p_branch_id) $$;
CREATE FUNCTION api.set_stock_policy(p_tenant_id uuid,p_branch_id uuid,p_auto_approve_value text,p_expiry_alert_days integer,p_expected_version bigint,p_operation_id uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.set_stock_policy(p_tenant_id,p_branch_id,p_auto_approve_value,p_expiry_alert_days,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.request_adjustment(p_tenant_id uuid,p_branch_id uuid,p_balance_id uuid,p_kind text,p_qty text,p_waste_reason text,p_reason text,p_operation_id uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.request_adjustment(p_tenant_id,p_branch_id,p_balance_id,p_kind,p_qty,p_waste_reason,p_reason,p_operation_id) $$;
CREATE FUNCTION api.decide_adjustment(p_tenant_id uuid,p_branch_id uuid,p_adjustment_id uuid,p_decision text,p_expected_version bigint,p_reason text,p_operation_id uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.decide_adjustment(p_tenant_id,p_branch_id,p_adjustment_id,p_decision,p_expected_version,p_reason,p_operation_id) $$;
CREATE FUNCTION api.open_stock_count(p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_operation_id uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.open_stock_count(p_tenant_id,p_branch_id,p_warehouse_id,p_operation_id) $$;
CREATE FUNCTION api.record_count_line(p_tenant_id uuid,p_branch_id uuid,p_count_id uuid,p_balance_id uuid,p_counted_qty text,p_operation_id uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.record_count_line(p_tenant_id,p_branch_id,p_count_id,p_balance_id,p_counted_qty,p_operation_id) $$;
CREATE FUNCTION api.close_stock_count(p_tenant_id uuid,p_branch_id uuid,p_count_id uuid,p_operation_id uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.close_stock_count(p_tenant_id,p_branch_id,p_count_id,p_operation_id) $$;
CREATE FUNCTION api.get_stock_count(p_tenant_id uuid,p_branch_id uuid,p_count_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.get_stock_count(p_tenant_id,p_branch_id,p_count_id) $$;
CREATE FUNCTION api.list_adjustments(p_tenant_id uuid,p_branch_id uuid,p_status text,p_count_id uuid,p_after_seq bigint,p_limit integer) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.list_adjustments(p_tenant_id,p_branch_id,p_status,p_count_id,p_after_seq,p_limit) $$;
CREATE FUNCTION api.list_expiry_alerts(p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.list_expiry_alerts(p_tenant_id,p_branch_id,p_warehouse_id) $$;
CREATE FUNCTION api.reconcile_inventory(p_tenant_id uuid,p_branch_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT inventory.reconcile_inventory(p_tenant_id,p_branch_id) $$;
REVOKE ALL ON FUNCTION api.get_stock_policy(uuid,uuid),
  api.set_stock_policy(uuid,uuid,text,integer,bigint,uuid),
  api.request_adjustment(uuid,uuid,uuid,text,text,text,text,uuid),
  api.decide_adjustment(uuid,uuid,uuid,text,bigint,text,uuid),
  api.open_stock_count(uuid,uuid,uuid,uuid),
  api.record_count_line(uuid,uuid,uuid,uuid,text,uuid),
  api.close_stock_count(uuid,uuid,uuid,uuid),
  api.get_stock_count(uuid,uuid,uuid),
  api.list_adjustments(uuid,uuid,text,uuid,bigint,integer),
  api.list_expiry_alerts(uuid,uuid,uuid),
  api.reconcile_inventory(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.get_stock_policy(uuid,uuid),
  api.set_stock_policy(uuid,uuid,text,integer,bigint,uuid),
  api.request_adjustment(uuid,uuid,uuid,text,text,text,text,uuid),
  api.decide_adjustment(uuid,uuid,uuid,text,bigint,text,uuid),
  api.open_stock_count(uuid,uuid,uuid,uuid),
  api.record_count_line(uuid,uuid,uuid,uuid,text,uuid),
  api.close_stock_count(uuid,uuid,uuid,uuid),
  api.get_stock_count(uuid,uuid,uuid),
  api.list_adjustments(uuid,uuid,text,uuid,bigint,integer),
  api.list_expiry_alerts(uuid,uuid,uuid),
  api.reconcile_inventory(uuid,uuid) TO authenticated;

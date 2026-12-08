-- RD-07.03 (cut 1): reserved, approved and executed cash refunds.
-- BR-05, BRD-041/044, FE-042/094, SECX-061/062. No provider, no ledger entries (RD-07.04),
-- no stock movement (phase 10). Every refund needs approval unless an approved policy row exists.

-- Owners receive the refund permissions like the other cash permissions.
CREATE POLICY onboarding_read_refund_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code IN ('refunds.request','refunds.approve','refunds.execute'));
CREATE OR REPLACE FUNCTION core.grant_cash_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id,created_by)
  SELECT NEW.tenant_id,NEW.id,id,NEW.created_by FROM core.permissions
  WHERE code IN ('cash.read','cash.open','cash.adjust','payments.capture',
    'refunds.request','refunds.approve','refunds.execute')
  -- A conflict target would require SELECT on role_permissions for the insert-only onboarder.
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active'
  AND p.code IN ('refunds.request','refunds.approve','refunds.execute')
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

-- Cash ledger: a refund is a signed negative movement sourced from exactly one refund.
ALTER TABLE sales.cash_movements DROP CONSTRAINT cash_movements_kind_check,
  DROP CONSTRAINT cash_movements_sign_check,
  ADD CONSTRAINT cash_movements_kind_check CHECK (kind IN ('manual_in','manual_out','payment','refund')),
  ADD CONSTRAINT cash_movements_sign_check CHECK (
    (kind='manual_in' AND amount_delta>0) OR (kind='manual_out' AND amount_delta<0)
    OR (kind='payment' AND amount_delta>0 AND source_id IS NOT NULL)
    OR (kind='refund' AND amount_delta<0 AND source_id IS NOT NULL)
  );
CREATE UNIQUE INDEX cash_movement_refund_source ON sales.cash_movements(tenant_id,branch_id,source_id)
  WHERE kind='refund';
CREATE UNIQUE INDEX cash_movements_scope_id ON sales.cash_movements(tenant_id,branch_id,id);

-- Approved parameters. An empty table means that every refund requires approval.
CREATE TABLE sales.refund_policies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  currency text NOT NULL CHECK (currency IN ('MXN','USD')),
  auto_approve_up_to numeric(20,6) NOT NULL
    CHECK (auto_approve_up_to>=0 AND auto_approve_up_to=round(auto_approve_up_to,2)),
  effective_from timestamptz NOT NULL,
  approved_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,currency,effective_from),
  FOREIGN KEY (tenant_id,approved_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX refund_policy_approver ON sales.refund_policies(tenant_id,approved_by);

CREATE TABLE sales.refunds (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  payment_id uuid NOT NULL,
  order_id uuid NOT NULL,
  currency text NOT NULL CHECK (currency IN ('MXN','USD')),
  amount numeric(20,6) NOT NULL CHECK (amount>0 AND amount=round(amount,2)),
  reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 3 AND 240),
  status text NOT NULL CHECK (status IN
    ('requested','approved','completed','rejected','cancelled','failed','uncertain')),
  version bigint NOT NULL DEFAULT 1 CHECK (version>0),
  requested_by uuid NOT NULL,
  approved_by uuid,
  auto_approved boolean NOT NULL DEFAULT false,
  decision_reason text CHECK (decision_reason IS NULL OR char_length(btrim(decision_reason)) BETWEEN 3 AND 240),
  decided_at timestamptz,
  executed_by uuid,
  cash_session_id uuid,
  cash_movement_id uuid,
  completed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,branch_id,id),
  UNIQUE (tenant_id,branch_id,order_id,id),
  CHECK (approved_by IS NULL OR approved_by<>requested_by),
  CHECK (NOT auto_approved OR approved_by IS NULL),
  CHECK (status NOT IN ('approved','completed') OR approved_by IS NOT NULL OR auto_approved),
  CHECK ((status='completed')=(executed_by IS NOT NULL AND cash_session_id IS NOT NULL
    AND cash_movement_id IS NOT NULL AND completed_at IS NOT NULL)),
  FOREIGN KEY (tenant_id,branch_id,payment_id) REFERENCES sales.cash_payments(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id,order_id) REFERENCES sales.orders(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,requested_by) REFERENCES core.memberships(tenant_id,id),
  FOREIGN KEY (tenant_id,approved_by) REFERENCES core.memberships(tenant_id,id),
  FOREIGN KEY (tenant_id,executed_by) REFERENCES core.memberships(tenant_id,id),
  FOREIGN KEY (tenant_id,branch_id,cash_session_id) REFERENCES sales.cash_sessions(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id,cash_movement_id) REFERENCES sales.cash_movements(tenant_id,branch_id,id)
);
CREATE INDEX refund_payment ON sales.refunds(tenant_id,branch_id,payment_id,status);
CREATE INDEX refund_order ON sales.refunds(tenant_id,branch_id,order_id);
CREATE INDEX refund_requester ON sales.refunds(tenant_id,requested_by);
CREATE INDEX refund_approver ON sales.refunds(tenant_id,approved_by) WHERE approved_by IS NOT NULL;
CREATE INDEX refund_executor ON sales.refunds(tenant_id,executed_by) WHERE executed_by IS NOT NULL;
CREATE INDEX refund_session ON sales.refunds(tenant_id,branch_id,cash_session_id) WHERE cash_session_id IS NOT NULL;
CREATE INDEX refund_movement ON sales.refunds(tenant_id,branch_id,cash_movement_id) WHERE cash_movement_id IS NOT NULL;

CREATE TABLE sales.refund_lines (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  order_id uuid NOT NULL,
  refund_id uuid NOT NULL,
  line_id uuid NOT NULL,
  quantity numeric(20,6) NOT NULL CHECK (quantity>0),
  amount numeric(20,6) NOT NULL CHECK (amount>0 AND amount=round(amount,2)),
  tax numeric(20,6) NOT NULL CHECK (tax>=0 AND tax=round(tax,2) AND tax<=amount),
  disposition text NOT NULL DEFAULT 'pending_inspection'
    CHECK (disposition IN ('pending_inspection','restock','quarantine','waste','none')),
  PRIMARY KEY (tenant_id,branch_id,refund_id,line_id),
  FOREIGN KEY (tenant_id,branch_id,order_id,refund_id) REFERENCES sales.refunds(tenant_id,branch_id,order_id,id),
  FOREIGN KEY (tenant_id,branch_id,order_id,line_id) REFERENCES sales.order_lines(tenant_id,branch_id,order_id,line_id)
);
CREATE INDEX refund_line_order_line ON sales.refund_lines(tenant_id,branch_id,order_id,line_id);

CREATE TABLE sales.refund_operation_receipts (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  operation_id uuid NOT NULL,
  command text NOT NULL CHECK (command IN ('request','approve','reject','cancel','execute')),
  refund_id uuid NOT NULL,
  request_hash bytea NOT NULL CHECK (octet_length(request_hash)=32),
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  PRIMARY KEY (tenant_id,operation_id),
  FOREIGN KEY (tenant_id,branch_id,refund_id) REFERENCES sales.refunds(tenant_id,branch_id,id)
);
CREATE INDEX refund_receipt_refund ON sales.refund_operation_receipts(tenant_id,branch_id,refund_id);

ALTER TABLE sales.refund_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.refunds ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.refund_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.refund_operation_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sales.refund_policies,sales.refunds,sales.refund_lines,sales.refund_operation_receipts
  FROM PUBLIC,anon,authenticated,service_role;

-- Defense in depth: transitions, immutable facts and append-only children.
CREATE FUNCTION sales.protect_refund() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'refund_records_immutable' USING ERRCODE='42501';
  END IF;
  IF (NEW.id,NEW.tenant_id,NEW.branch_id,NEW.payment_id,NEW.order_id,NEW.currency,NEW.amount,
      NEW.reason,NEW.requested_by,NEW.created_at)
    IS DISTINCT FROM (OLD.id,OLD.tenant_id,OLD.branch_id,OLD.payment_id,OLD.order_id,OLD.currency,
      OLD.amount,OLD.reason,OLD.requested_by,OLD.created_at) THEN
    RAISE EXCEPTION 'refund_facts_immutable' USING ERRCODE='42501';
  END IF;
  IF NEW.version<>OLD.version+1 THEN
    RAISE EXCEPTION 'refund_version_conflict' USING ERRCODE='PT409';
  END IF;
  IF NOT ((OLD.status='requested' AND NEW.status IN ('approved','rejected','cancelled'))
    OR (OLD.status='approved' AND NEW.status IN ('completed','cancelled'))) THEN
    RAISE EXCEPTION 'refund_invalid_transition' USING ERRCODE='PT409';
  END IF;
  RETURN NEW;
END;
$$;
CREATE FUNCTION sales.reject_refund_rewrite() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  RAISE EXCEPTION 'refund_records_immutable' USING ERRCODE='42501';
END;
$$;
REVOKE ALL ON FUNCTION sales.protect_refund(),sales.reject_refund_rewrite()
  FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER refunds_protect BEFORE UPDATE OR DELETE ON sales.refunds
  FOR EACH ROW EXECUTE FUNCTION sales.protect_refund();
CREATE TRIGGER refund_lines_append_only BEFORE UPDATE OR DELETE ON sales.refund_lines
  FOR EACH ROW EXECUTE FUNCTION sales.reject_refund_rewrite();
CREATE TRIGGER refund_receipts_append_only BEFORE UPDATE OR DELETE ON sales.refund_operation_receipts
  FOR EACH ROW EXECUTE FUNCTION sales.reject_refund_rewrite();

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='tavora_refund_writer') THEN
    CREATE ROLE tavora_refund_writer NOLOGIN;
  END IF;
END;
$$;
GRANT authenticated TO tavora_refund_writer;
GRANT USAGE ON SCHEMA ops TO tavora_refund_writer;
GRANT SELECT ON sales.refund_policies,sales.refund_lines,sales.refund_operation_receipts,
  sales.cash_payments,sales.cash_sessions,sales.cash_opening_balances,sales.cash_movements
  TO tavora_refund_writer;
GRANT SELECT (tenant_id,branch_id,order_id,line_id,quantity,snapshot) ON sales.order_lines TO tavora_refund_writer;
GRANT SELECT,INSERT ON sales.refunds TO tavora_refund_writer;
GRANT UPDATE (status,version,approved_by,decision_reason,decided_at,executed_by,cash_session_id,
  cash_movement_id,completed_at,updated_at) ON sales.refunds TO tavora_refund_writer;
GRANT INSERT ON sales.refund_lines,sales.refund_operation_receipts,sales.cash_movements,
  ops.outbox_events TO tavora_refund_writer;
-- Row-lock privilege on the open shift; the command only bumps its version.
GRANT UPDATE (version) ON sales.cash_sessions TO tavora_refund_writer;
GRANT INSERT (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,
  changes,request_id) ON ops.audit_events TO tavora_refund_writer;

CREATE FUNCTION sales.has_refund_access(p_tenant_id uuid,p_branch_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$
  SELECT api.has_permission(p_tenant_id,'refunds.request',p_branch_id)
    OR api.has_permission(p_tenant_id,'refunds.approve',p_branch_id)
    OR api.has_permission(p_tenant_id,'refunds.execute',p_branch_id)
$$;
REVOKE ALL ON FUNCTION sales.has_refund_access(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.has_refund_access(uuid,uuid) TO tavora_refund_writer;

CREATE POLICY refund_policy_read ON sales.refund_policies FOR SELECT TO tavora_refund_writer
  USING (EXISTS (SELECT FROM core.branches b WHERE b.tenant_id=refund_policies.tenant_id
    AND sales.has_refund_access(b.tenant_id,b.id)));
CREATE POLICY refund_payment_read ON sales.cash_payments FOR SELECT TO tavora_refund_writer
  USING (sales.has_refund_access(tenant_id,branch_id));
CREATE POLICY refund_line_source_read ON sales.order_lines FOR SELECT TO tavora_refund_writer
  USING (sales.has_refund_access(tenant_id,branch_id));
CREATE POLICY refund_session_read ON sales.cash_sessions FOR SELECT TO tavora_refund_writer
  USING (sales.has_refund_access(tenant_id,branch_id));
CREATE POLICY refund_session_lock ON sales.cash_sessions FOR UPDATE TO tavora_refund_writer
  USING (api.has_permission(tenant_id,'refunds.execute',branch_id))
  WITH CHECK (status='open' AND api.has_permission(tenant_id,'refunds.execute',branch_id));
CREATE POLICY refund_opening_read ON sales.cash_opening_balances FOR SELECT TO tavora_refund_writer
  USING (sales.has_refund_access(tenant_id,branch_id));
CREATE POLICY refund_movement_read ON sales.cash_movements FOR SELECT TO tavora_refund_writer
  USING (sales.has_refund_access(tenant_id,branch_id));
CREATE POLICY refund_movement_insert ON sales.cash_movements FOR INSERT TO tavora_refund_writer
  WITH CHECK (kind='refund' AND api.has_permission(tenant_id,'refunds.execute',branch_id)
    AND operator_id IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=cash_movements.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY refund_read ON sales.refunds FOR SELECT TO tavora_refund_writer
  USING (sales.has_refund_access(tenant_id,branch_id));
CREATE POLICY refund_insert ON sales.refunds FOR INSERT TO tavora_refund_writer
  WITH CHECK (api.has_permission(tenant_id,'refunds.request',branch_id)
    AND (status='requested' OR (status='approved' AND auto_approved))
    AND requested_by IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=refunds.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY refund_update ON sales.refunds FOR UPDATE TO tavora_refund_writer
  USING (sales.has_refund_access(tenant_id,branch_id))
  WITH CHECK (sales.has_refund_access(tenant_id,branch_id));
CREATE POLICY refund_line_read ON sales.refund_lines FOR SELECT TO tavora_refund_writer
  USING (sales.has_refund_access(tenant_id,branch_id));
CREATE POLICY refund_line_insert ON sales.refund_lines FOR INSERT TO tavora_refund_writer
  WITH CHECK (api.has_permission(tenant_id,'refunds.request',branch_id));
CREATE POLICY refund_receipt_read ON sales.refund_operation_receipts FOR SELECT TO tavora_refund_writer
  USING (sales.has_refund_access(tenant_id,branch_id));
CREATE POLICY refund_receipt_insert ON sales.refund_operation_receipts FOR INSERT TO tavora_refund_writer
  WITH CHECK (sales.has_refund_access(tenant_id,branch_id));
CREATE POLICY refund_outbox_insert ON ops.outbox_events FOR INSERT TO tavora_refund_writer
  WITH CHECK (aggregate_type='refund' AND event_type='refund.completed'
    AND api.has_permission(tenant_id,'refunds.execute',branch_id));
CREATE POLICY audit_cash_refund ON ops.audit_events FOR INSERT TO tavora_refund_writer
  WITH CHECK (action IN ('refund.request','refund.approve','refund.reject','refund.cancel','refund.execute')
    AND resource_type='refunds' AND result='applied' AND reason_code='cash_refund'
    AND actor_user_id=(SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=audit_events.tenant_id
      AND m.id=audit_events.actor_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND sales.has_refund_access(tenant_id,branch_id));

-- Request: validates the refundable maximum under locks, reserves it and records lines.
CREATE FUNCTION sales.request_cash_refund(
  p_tenant_id uuid,p_branch_id uuid,p_payment_id uuid,p_amount text,p_reason text,
  p_lines jsonb,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  refund_id uuid := gen_random_uuid();
  amt numeric;
  reason text := btrim(COALESCE(p_reason,''));
  lines jsonb := COALESCE(p_lines,'[]'::jsonb);
  item jsonb;
  normalized jsonb;
  digest bytea;
  prior record;
  pay record;
  ol record;
  done numeric;
  reserved numeric;
  remaining numeric;
  prior_qty numeric;
  prior_amount numeric;
  line_remaining numeric;
  line_total numeric;
  line_amount numeric;
  qty numeric;
  rate numeric;
  rows jsonb := '[]'::jsonb;
  sum_lines numeric := 0;
  threshold numeric;
  auto boolean := false;
  new_status text;
  result jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'refunds.request',p_branch_id) THEN
    RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_payment_id IS NULL OR p_operation_id IS NULL OR p_amount IS NULL
    OR p_amount !~ '^[0-9]{1,14}([.][0-9]{1,2})?$' OR char_length(reason) NOT BETWEEN 3 AND 240
    OR jsonb_typeof(lines)<>'array' OR jsonb_array_length(lines)>100 THEN
    RAISE EXCEPTION 'refund_invalid' USING ERRCODE='PT422';
  END IF;
  amt := round(p_amount::numeric,2);
  IF amt<=0 THEN RAISE EXCEPTION 'refund_invalid' USING ERRCODE='PT422'; END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(lines) LOOP
    IF jsonb_typeof(item)<>'object'
      OR (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(item) k) IS DISTINCT FROM ARRAY['orderLineId','quantity']
      OR jsonb_typeof(item->'orderLineId')<>'string' OR jsonb_typeof(item->'quantity')<>'string'
      OR item->>'orderLineId' !~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      OR item->>'quantity' !~ '^[0-9]{1,14}([.][0-9]{1,6})?$'
      OR (item->>'quantity')::numeric<=0 THEN
      RAISE EXCEPTION 'refund_invalid' USING ERRCODE='PT422';
    END IF;
  END LOOP;
  IF (SELECT count(DISTINCT lower(i->>'orderLineId')) FROM jsonb_array_elements(lines) i)
    <> jsonb_array_length(lines) THEN
    RAISE EXCEPTION 'refund_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object('l',lower(i->>'orderLineId'),
    'q',trim_scale((i->>'quantity')::numeric)) ORDER BY lower(i->>'orderLineId')),'[]'::jsonb)
  INTO normalized FROM jsonb_array_elements(lines) i;
  digest := sha256(convert_to(jsonb_build_array('request',p_branch_id,p_payment_id,amt,reason,
    normalized)::text,'UTF8'));

  PERFORM pg_advisory_xact_lock(hashtextextended('sales.refund-operation:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT r.command,r.request_hash,r.result INTO prior FROM sales.refund_operation_receipts r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.command<>'request' OR prior.request_hash<>digest THEN
      RAISE EXCEPTION 'refund_key_conflict' USING ERRCODE='PT409';
    END IF;
    RETURN prior.result;
  END IF;

  SELECT p.order_id,p.currency,p.applied INTO pay FROM sales.cash_payments p
  WHERE p.tenant_id=p_tenant_id AND p.branch_id=p_branch_id AND p.id=p_payment_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'refund_payment_not_found' USING ERRCODE='PT404'; END IF;
  -- Stable lock order for every refund request: operation, order, payment.
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.refund-order:' || p_tenant_id || ':' || pay.order_id,0));
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.refund-payment:' || p_tenant_id || ':' || p_payment_id,0));

  SELECT COALESCE(sum(r.amount) FILTER (WHERE r.status='completed'),0),
    COALESCE(sum(r.amount) FILTER (WHERE r.status IN ('requested','approved','uncertain')),0)
  INTO done,reserved FROM sales.refunds r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.payment_id=p_payment_id;
  remaining := pay.applied-done-reserved;
  IF amt>remaining THEN RAISE EXCEPTION 'refund_limit_exceeded' USING ERRCODE='PT422'; END IF;

  FOR item IN SELECT value FROM jsonb_array_elements(lines) LOOP
    qty := (item->>'quantity')::numeric;
    SELECT l.quantity,l.snapshot INTO ol FROM sales.order_lines l
    WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.order_id=pay.order_id
      AND l.line_id=(item->>'orderLineId')::uuid;
    IF NOT FOUND THEN RAISE EXCEPTION 'refund_line_not_found' USING ERRCODE='PT422'; END IF;
    SELECT COALESCE(sum(rl.quantity),0),COALESCE(sum(rl.amount),0) INTO prior_qty,prior_amount
    FROM sales.refund_lines rl
    JOIN sales.refunds r ON (r.tenant_id,r.branch_id,r.id)=(rl.tenant_id,rl.branch_id,rl.refund_id)
    WHERE rl.tenant_id=p_tenant_id AND rl.branch_id=p_branch_id AND rl.order_id=pay.order_id
      AND rl.line_id=(item->>'orderLineId')::uuid AND r.status IN ('requested','approved','uncertain','completed');
    line_remaining := ol.quantity-prior_qty;
    IF qty>line_remaining THEN RAISE EXCEPTION 'refund_line_quantity_exceeded' USING ERRCODE='PT422'; END IF;
    -- Historical unit price, modifiers, line discount and tax from the frozen quote (BRD-044).
    rate := (ol.snapshot->'tax'->>'rate')::numeric;
    line_total := (ol.quantity*((ol.snapshot->>'unitPrice')::numeric
      + COALESCE((SELECT sum(m.amount::numeric)
        FROM jsonb_array_elements_text(ol.snapshot->'unitModifierAmounts') m(amount)),0))
      - (ol.snapshot->>'lineDiscount')::numeric)
      * CASE WHEN (ol.snapshot->'tax'->>'inclusive')::boolean THEN 1 ELSE 1+rate END;
    -- Refunding the last units returns the exact remainder, so rounding never leaks cents.
    IF qty=line_remaining THEN line_amount := round(line_total,2)-prior_amount;
    ELSE line_amount := round(line_total*qty/ol.quantity,2); END IF;
    IF line_amount<=0 THEN RAISE EXCEPTION 'refund_line_invalid' USING ERRCODE='PT422'; END IF;
    sum_lines := sum_lines+line_amount;
    rows := rows || jsonb_build_array(jsonb_build_object('line_id',item->>'orderLineId','quantity',qty,
      'amount',line_amount,'tax',round(line_amount-line_amount/(1+rate),2)));
  END LOOP;
  IF jsonb_array_length(lines)>0 AND sum_lines<>amt THEN
    RAISE EXCEPTION 'refund_amount_mismatch' USING ERRCODE='PT422';
  END IF;

  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501'; END IF;

  SELECT pol.auto_approve_up_to INTO threshold FROM sales.refund_policies pol
  WHERE pol.tenant_id=p_tenant_id AND pol.currency=pay.currency AND pol.effective_from<=statement_timestamp()
  ORDER BY pol.effective_from DESC LIMIT 1;
  IF FOUND AND amt<=threshold THEN auto := true; END IF;
  new_status := CASE WHEN auto THEN 'approved' ELSE 'requested' END;

  INSERT INTO sales.refunds (id,tenant_id,branch_id,payment_id,order_id,currency,amount,reason,status,
    requested_by,auto_approved,decided_at)
  VALUES (refund_id,p_tenant_id,p_branch_id,p_payment_id,pay.order_id,pay.currency,amt,reason,new_status,
    actor,auto,CASE WHEN auto THEN statement_timestamp() END);
  INSERT INTO sales.refund_lines (tenant_id,branch_id,order_id,refund_id,line_id,quantity,amount,tax)
  SELECT p_tenant_id,p_branch_id,pay.order_id,refund_id,x.line_id,x.quantity,x.amount,x.tax
  FROM jsonb_to_recordset(rows) AS x(line_id uuid,quantity numeric,amount numeric,tax numeric);

  result := jsonb_build_object('refundId',refund_id,'paymentId',p_payment_id,'orderId',pay.order_id,
    'status',new_status,'version','1','currency',pay.currency,'amount',amt::text,
    'approvalRequired',NOT auto,'refundableRemaining',round(remaining-amt,2)::text,
    'lines',(SELECT COALESCE(jsonb_agg(jsonb_build_object('orderLineId',x.line_id,
      'quantity',trim_scale(x.quantity)::text,'amount',round(x.amount,2)::text,'tax',round(x.tax,2)::text)
      ORDER BY x.line_id),'[]'::jsonb) FROM jsonb_to_recordset(rows) AS x(line_id uuid,quantity numeric,amount numeric,tax numeric)));
  INSERT INTO sales.refund_operation_receipts (tenant_id,branch_id,operation_id,command,refund_id,request_hash,result)
  VALUES (p_tenant_id,p_branch_id,p_operation_id,'request',refund_id,digest,result);
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,
    reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'refund.request','refunds',refund_id,'applied','cash_refund',
    jsonb_build_object('after',jsonb_build_object('status',new_status,'currency',pay.currency,
      'amount',round(amt,2)::text,'paymentId',p_payment_id,'autoApproved',auto)),p_operation_id);
  RETURN result;
EXCEPTION
  WHEN unique_violation THEN RAISE EXCEPTION 'refund_key_conflict' USING ERRCODE='PT409';
END;
$$;

-- Approve or reject: a different member than the requester, with step-up (MFA) permission.
CREATE FUNCTION sales.decide_cash_refund(
  p_tenant_id uuid,p_branch_id uuid,p_refund_id uuid,p_expected_version bigint,
  p_decision text,p_note text,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  note text := NULLIF(btrim(COALESCE(p_note,'')),'');
  digest bytea;
  prior record;
  target record;
  new_status text;
  revision bigint;
  result jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'refunds.approve',p_branch_id) THEN
    RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_refund_id IS NULL OR p_operation_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1
    OR p_decision NOT IN ('approve','reject')
    OR (note IS NOT NULL AND char_length(note) NOT BETWEEN 3 AND 240)
    OR (p_decision='reject' AND note IS NULL) THEN
    RAISE EXCEPTION 'refund_invalid' USING ERRCODE='PT422';
  END IF;
  digest := sha256(convert_to(jsonb_build_array(p_decision,p_branch_id,p_refund_id,p_expected_version,
    note)::text,'UTF8'));
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.refund-operation:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT r.command,r.request_hash,r.result INTO prior FROM sales.refund_operation_receipts r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.command<>p_decision OR prior.request_hash<>digest THEN
      RAISE EXCEPTION 'refund_key_conflict' USING ERRCODE='PT409';
    END IF;
    RETURN prior.result;
  END IF;

  SELECT r.status,r.version,r.requested_by,r.currency,r.amount INTO target FROM sales.refunds r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_refund_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'refund_not_found' USING ERRCODE='PT404'; END IF;
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501'; END IF;
  -- FE-094: requester and approver are different people.
  IF actor=target.requested_by THEN RAISE EXCEPTION 'refund_self_approval' USING ERRCODE='42501'; END IF;
  IF target.status<>'requested' THEN RAISE EXCEPTION 'refund_invalid_state' USING ERRCODE='PT409'; END IF;
  IF target.version<>p_expected_version THEN RAISE EXCEPTION 'refund_version_conflict' USING ERRCODE='PT409'; END IF;

  new_status := CASE p_decision WHEN 'approve' THEN 'approved' ELSE 'rejected' END;
  revision := target.version+1;
  UPDATE sales.refunds SET status=new_status,version=revision,approved_by=actor,decision_reason=note,
    decided_at=statement_timestamp(),updated_at=statement_timestamp()
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_refund_id;
  result := jsonb_build_object('refundId',p_refund_id,'status',new_status,'version',revision::text);
  INSERT INTO sales.refund_operation_receipts (tenant_id,branch_id,operation_id,command,refund_id,request_hash,result)
  VALUES (p_tenant_id,p_branch_id,p_operation_id,p_decision,p_refund_id,digest,result);
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,
    reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'refund.'||p_decision,'refunds',p_refund_id,'applied','cash_refund',
    jsonb_build_object('before',jsonb_build_object('status','requested'),
      'after',jsonb_build_object('status',new_status,'currency',target.currency,'amount',round(target.amount,2)::text)),
    p_operation_id);
  RETURN result;
EXCEPTION
  WHEN unique_violation THEN RAISE EXCEPTION 'refund_key_conflict' USING ERRCODE='PT409';
END;
$$;

-- Cancel: the requester, or any member allowed to approve, releases the reservation.
CREATE FUNCTION sales.cancel_cash_refund(
  p_tenant_id uuid,p_branch_id uuid,p_refund_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  digest bytea;
  prior record;
  target record;
  revision bigint;
  result jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT sales.has_refund_access(p_tenant_id,p_branch_id) THEN
    RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_refund_id IS NULL OR p_operation_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'refund_invalid' USING ERRCODE='PT422';
  END IF;
  digest := sha256(convert_to(jsonb_build_array('cancel',p_branch_id,p_refund_id,p_expected_version)::text,'UTF8'));
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.refund-operation:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT r.command,r.request_hash,r.result INTO prior FROM sales.refund_operation_receipts r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.command<>'cancel' OR prior.request_hash<>digest THEN
      RAISE EXCEPTION 'refund_key_conflict' USING ERRCODE='PT409';
    END IF;
    RETURN prior.result;
  END IF;

  SELECT r.status,r.version,r.requested_by,r.currency,r.amount INTO target FROM sales.refunds r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_refund_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'refund_not_found' USING ERRCODE='PT404'; END IF;
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501'; END IF;
  IF NOT (api.has_permission(p_tenant_id,'refunds.approve',p_branch_id)
    OR (actor=target.requested_by AND api.has_permission(p_tenant_id,'refunds.request',p_branch_id))) THEN
    RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501';
  END IF;
  IF target.status NOT IN ('requested','approved') THEN
    RAISE EXCEPTION 'refund_invalid_state' USING ERRCODE='PT409';
  END IF;
  IF target.version<>p_expected_version THEN RAISE EXCEPTION 'refund_version_conflict' USING ERRCODE='PT409'; END IF;

  revision := target.version+1;
  UPDATE sales.refunds SET status='cancelled',version=revision,decided_at=statement_timestamp(),
    updated_at=statement_timestamp()
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_refund_id;
  result := jsonb_build_object('refundId',p_refund_id,'status','cancelled','version',revision::text);
  INSERT INTO sales.refund_operation_receipts (tenant_id,branch_id,operation_id,command,refund_id,request_hash,result)
  VALUES (p_tenant_id,p_branch_id,p_operation_id,'cancel',p_refund_id,digest,result);
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,
    reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'refund.cancel','refunds',p_refund_id,'applied','cash_refund',
    jsonb_build_object('before',jsonb_build_object('status',target.status),
      'after',jsonb_build_object('status','cancelled','currency',target.currency,'amount',round(target.amount,2)::text)),
    p_operation_id);
  RETURN result;
EXCEPTION
  WHEN unique_violation THEN RAISE EXCEPTION 'refund_key_conflict' USING ERRCODE='PT409';
END;
$$;

-- Execute: pays the approved refund out of an open shift of the same currency.
CREATE FUNCTION sales.execute_cash_refund(
  p_tenant_id uuid,p_branch_id uuid,p_refund_id uuid,p_cash_session_id uuid,
  p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  movement_id uuid := gen_random_uuid();
  digest bytea;
  prior record;
  target record;
  shift record;
  available numeric;
  session_version bigint;
  revision bigint;
  result jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'refunds.execute',p_branch_id) THEN
    RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_refund_id IS NULL OR p_cash_session_id IS NULL OR p_operation_id IS NULL
    OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'refund_invalid' USING ERRCODE='PT422';
  END IF;
  digest := sha256(convert_to(jsonb_build_array('execute',p_branch_id,p_refund_id,p_cash_session_id,
    p_expected_version)::text,'UTF8'));
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.refund-operation:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT r.command,r.request_hash,r.result INTO prior FROM sales.refund_operation_receipts r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.command<>'execute' OR prior.request_hash<>digest THEN
      RAISE EXCEPTION 'refund_key_conflict' USING ERRCODE='PT409';
    END IF;
    RETURN prior.result;
  END IF;

  -- Lock order: refund first, then the cash shift.
  SELECT r.status,r.version,r.currency,r.amount,r.order_id,r.payment_id INTO target FROM sales.refunds r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_refund_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'refund_not_found' USING ERRCODE='PT404'; END IF;
  IF target.status<>'approved' THEN RAISE EXCEPTION 'refund_invalid_state' USING ERRCODE='PT409'; END IF;
  IF target.version<>p_expected_version THEN RAISE EXCEPTION 'refund_version_conflict' USING ERRCODE='PT409'; END IF;

  SELECT s.status INTO shift FROM sales.cash_sessions s
  WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.id=p_cash_session_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_session_not_found' USING ERRCODE='PT404'; END IF;
  IF shift.status<>'open' THEN RAISE EXCEPTION 'cash_session_not_open' USING ERRCODE='PT409'; END IF;
  SELECT b.amount+COALESCE((SELECT sum(m.amount_delta) FROM sales.cash_movements m
    WHERE m.tenant_id=b.tenant_id AND m.branch_id=b.branch_id AND m.cash_session_id=b.cash_session_id
      AND m.currency=b.currency),0)
  INTO available FROM sales.cash_opening_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.cash_session_id=p_cash_session_id
    AND b.currency=target.currency;
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_currency_not_open' USING ERRCODE='PT422'; END IF;
  IF available<target.amount THEN RAISE EXCEPTION 'cash_insufficient_funds' USING ERRCODE='PT409'; END IF;
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501'; END IF;

  UPDATE sales.cash_sessions SET version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_cash_session_id
  RETURNING version INTO session_version;
  INSERT INTO sales.cash_movements (id,tenant_id,branch_id,cash_session_id,operator_id,currency,
    amount_delta,kind,source_id,operation_id,reason)
  VALUES (movement_id,p_tenant_id,p_branch_id,p_cash_session_id,actor,target.currency,-target.amount,
    'refund',p_refund_id,p_operation_id,'Devolución en efectivo');
  revision := target.version+1;
  UPDATE sales.refunds SET status='completed',version=revision,executed_by=actor,
    cash_session_id=p_cash_session_id,cash_movement_id=movement_id,completed_at=statement_timestamp(),
    updated_at=statement_timestamp()
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_refund_id;
  result := jsonb_build_object('refundId',p_refund_id,'paymentId',target.payment_id,'orderId',target.order_id,
    'status','completed','version',revision::text,'sessionId',p_cash_session_id,'currency',target.currency,
    'amount',round(target.amount,2)::text,'sessionVersion',session_version::text);
  INSERT INTO sales.refund_operation_receipts (tenant_id,branch_id,operation_id,command,refund_id,request_hash,result)
  VALUES (p_tenant_id,p_branch_id,p_operation_id,'execute',p_refund_id,digest,result);
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,
    aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'refund.completed','refund',p_refund_id,revision,p_operation_id,result);
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,
    reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'refund.execute','refunds',p_refund_id,'applied','cash_refund',
    jsonb_build_object('before',jsonb_build_object('status','approved'),
      'after',jsonb_build_object('status','completed','currency',target.currency,
        'amount',round(target.amount,2)::text,'sessionId',p_cash_session_id)),p_operation_id);
  RETURN result;
EXCEPTION
  WHEN unique_violation THEN RAISE EXCEPTION 'refund_key_conflict' USING ERRCODE='PT409';
END;
$$;

-- Read models: detail of one refund and the derived refundable state of a payment.
CREATE FUNCTION sales.cash_refund_detail(p_tenant_id uuid,p_branch_id uuid,p_refund_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  detail jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT sales.has_refund_access(p_tenant_id,p_branch_id) THEN
    RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT jsonb_build_object('refundId',r.id,'paymentId',r.payment_id,'orderId',r.order_id,
    'status',r.status,'version',r.version::text,'currency',r.currency,'amount',round(r.amount,2)::text,
    'autoApproved',r.auto_approved,'sessionId',r.cash_session_id,
    'lines',(SELECT COALESCE(jsonb_agg(jsonb_build_object('orderLineId',rl.line_id,
      'quantity',trim_scale(rl.quantity)::text,'amount',round(rl.amount,2)::text,'tax',round(rl.tax,2)::text,
      'disposition',rl.disposition) ORDER BY rl.line_id),'[]'::jsonb)
      FROM sales.refund_lines rl WHERE (rl.tenant_id,rl.branch_id,rl.refund_id)=(r.tenant_id,r.branch_id,r.id)))
  INTO detail FROM sales.refunds r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_refund_id;
  IF detail IS NULL THEN RAISE EXCEPTION 'refund_not_found' USING ERRCODE='PT404'; END IF;
  RETURN detail;
END;
$$;
CREATE FUNCTION sales.cash_payment_refund_state(p_tenant_id uuid,p_branch_id uuid,p_payment_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  pay record;
  done numeric;
  reserved numeric;
BEGIN
  IF p_branch_id IS NULL OR NOT sales.has_refund_access(p_tenant_id,p_branch_id) THEN
    RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT p.order_id,p.currency,p.applied INTO pay FROM sales.cash_payments p
  WHERE p.tenant_id=p_tenant_id AND p.branch_id=p_branch_id AND p.id=p_payment_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'refund_payment_not_found' USING ERRCODE='PT404'; END IF;
  SELECT COALESCE(sum(r.amount) FILTER (WHERE r.status='completed'),0),
    COALESCE(sum(r.amount) FILTER (WHERE r.status IN ('requested','approved','uncertain')),0)
  INTO done,reserved FROM sales.refunds r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.payment_id=p_payment_id;
  RETURN jsonb_build_object('paymentId',p_payment_id,'orderId',pay.order_id,'currency',pay.currency,
    'captured',round(pay.applied,2)::text,'refunded',round(done,2)::text,'reserved',round(reserved,2)::text,
    'refundableRemaining',round(pay.applied-done-reserved,2)::text,
    'paymentStatus',CASE WHEN done=0 THEN 'captured' WHEN done<pay.applied THEN 'partially_refunded'
      ELSE 'refunded' END);
END;
$$;

GRANT tavora_refund_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_refund_writer;
ALTER FUNCTION sales.request_cash_refund(uuid,uuid,uuid,text,text,jsonb,uuid) OWNER TO tavora_refund_writer;
ALTER FUNCTION sales.decide_cash_refund(uuid,uuid,uuid,bigint,text,text,uuid) OWNER TO tavora_refund_writer;
ALTER FUNCTION sales.cancel_cash_refund(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_refund_writer;
ALTER FUNCTION sales.execute_cash_refund(uuid,uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_refund_writer;
ALTER FUNCTION sales.cash_refund_detail(uuid,uuid,uuid) OWNER TO tavora_refund_writer;
ALTER FUNCTION sales.cash_payment_refund_state(uuid,uuid,uuid) OWNER TO tavora_refund_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_refund_writer;
REVOKE tavora_refund_writer FROM postgres;
REVOKE ALL ON FUNCTION sales.request_cash_refund(uuid,uuid,uuid,text,text,jsonb,uuid),
  sales.decide_cash_refund(uuid,uuid,uuid,bigint,text,text,uuid),
  sales.cancel_cash_refund(uuid,uuid,uuid,bigint,uuid),
  sales.execute_cash_refund(uuid,uuid,uuid,uuid,bigint,uuid),
  sales.cash_refund_detail(uuid,uuid,uuid),
  sales.cash_payment_refund_state(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.request_cash_refund(uuid,uuid,uuid,text,text,jsonb,uuid),
  sales.decide_cash_refund(uuid,uuid,uuid,bigint,text,text,uuid),
  sales.cancel_cash_refund(uuid,uuid,uuid,bigint,uuid),
  sales.execute_cash_refund(uuid,uuid,uuid,uuid,bigint,uuid),
  sales.cash_refund_detail(uuid,uuid,uuid),
  sales.cash_payment_refund_state(uuid,uuid,uuid) TO authenticated;

CREATE FUNCTION api.request_cash_refund(
  p_tenant_id uuid,p_branch_id uuid,p_payment_id uuid,p_amount text,p_reason text,
  p_lines jsonb,p_operation_id uuid
) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.request_cash_refund(p_tenant_id,p_branch_id,p_payment_id,p_amount,p_reason,p_lines,p_operation_id) $$;
CREATE FUNCTION api.decide_cash_refund(
  p_tenant_id uuid,p_branch_id uuid,p_refund_id uuid,p_expected_version bigint,
  p_decision text,p_note text,p_operation_id uuid
) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.decide_cash_refund(p_tenant_id,p_branch_id,p_refund_id,p_expected_version,p_decision,p_note,p_operation_id) $$;
CREATE FUNCTION api.cancel_cash_refund(
  p_tenant_id uuid,p_branch_id uuid,p_refund_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.cancel_cash_refund(p_tenant_id,p_branch_id,p_refund_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.execute_cash_refund(
  p_tenant_id uuid,p_branch_id uuid,p_refund_id uuid,p_cash_session_id uuid,
  p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.execute_cash_refund(p_tenant_id,p_branch_id,p_refund_id,p_cash_session_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.cash_refund_detail(p_tenant_id uuid,p_branch_id uuid,p_refund_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.cash_refund_detail(p_tenant_id,p_branch_id,p_refund_id) $$;
CREATE FUNCTION api.cash_payment_refund_state(p_tenant_id uuid,p_branch_id uuid,p_payment_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.cash_payment_refund_state(p_tenant_id,p_branch_id,p_payment_id) $$;
REVOKE ALL ON FUNCTION api.request_cash_refund(uuid,uuid,uuid,text,text,jsonb,uuid),
  api.decide_cash_refund(uuid,uuid,uuid,bigint,text,text,uuid),
  api.cancel_cash_refund(uuid,uuid,uuid,bigint,uuid),
  api.execute_cash_refund(uuid,uuid,uuid,uuid,bigint,uuid),
  api.cash_refund_detail(uuid,uuid,uuid),
  api.cash_payment_refund_state(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.request_cash_refund(uuid,uuid,uuid,text,text,jsonb,uuid),
  api.decide_cash_refund(uuid,uuid,uuid,bigint,text,text,uuid),
  api.cancel_cash_refund(uuid,uuid,uuid,bigint,uuid),
  api.execute_cash_refund(uuid,uuid,uuid,uuid,bigint,uuid),
  api.cash_refund_detail(uuid,uuid,uuid),
  api.cash_payment_refund_state(uuid,uuid,uuid) TO authenticated;

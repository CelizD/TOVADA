-- RD-07.04 (cut A): shift close with a declared count per currency. FE-040, BRD-049, AT-X09.
-- Expected cash = opening + signed movements (payments net of change, refunds, manual entries and
-- withdrawals), computed under the same shift lock as every other cash command. The difference is
-- stored per currency and is never turned into an expense. No ledger entries (cut B).

-- Owners also receive cash.close (the permission already exists in the catalogue).
CREATE POLICY onboarding_read_cash_close_permission ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code='cash.close');
CREATE OR REPLACE FUNCTION core.grant_cash_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id,created_by)
  SELECT NEW.tenant_id,NEW.id,id,NEW.created_by FROM core.permissions
  WHERE code IN ('cash.read','cash.open','cash.adjust','cash.close','payments.capture',
    'refunds.request','refunds.approve','refunds.execute')
  -- A conflict target would require SELECT on role_permissions for the insert-only onboarder.
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active' AND p.code='cash.close'
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

-- Approved parameters. An empty table means that every non-zero difference needs a reason.
CREATE TABLE sales.cash_close_policies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  currency text NOT NULL CHECK (currency IN ('MXN','USD')),
  reason_required_above numeric(20,6) NOT NULL
    CHECK (reason_required_above>=0 AND reason_required_above=round(reason_required_above,2)),
  effective_from timestamptz NOT NULL,
  approved_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,currency,effective_from),
  FOREIGN KEY (tenant_id,approved_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX cash_close_policy_approver ON sales.cash_close_policies(tenant_id,approved_by);

CREATE TABLE sales.cash_closures (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  cash_session_id uuid NOT NULL,
  currency text NOT NULL CHECK (currency IN ('MXN','USD')),
  expected numeric(20,6) NOT NULL CHECK (expected>=0 AND expected=round(expected,2)),
  counted numeric(20,6) NOT NULL CHECK (counted>=0 AND counted=round(counted,2)),
  difference numeric(20,6) NOT NULL CHECK (difference=counted-expected),
  reason text CHECK (reason IS NULL OR char_length(btrim(reason)) BETWEEN 3 AND 240),
  closed_by uuid NOT NULL,
  closed_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  PRIMARY KEY (tenant_id,branch_id,cash_session_id,currency),
  FOREIGN KEY (tenant_id,branch_id,cash_session_id,currency)
    REFERENCES sales.cash_opening_balances(tenant_id,branch_id,cash_session_id,currency),
  FOREIGN KEY (tenant_id,closed_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX cash_closure_closer ON sales.cash_closures(tenant_id,closed_by);

ALTER TABLE sales.cash_close_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.cash_closures ENABLE ROW LEVEL SECURITY;

CREATE FUNCTION sales.guard_cash_close_records() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  IF TG_TABLE_NAME='cash_closures' THEN
    RAISE EXCEPTION 'cash_close_records_immutable' USING ERRCODE='42501';
  END IF;
  -- cash_sessions: a closed shift never changes again.
  IF OLD.status='closed' THEN
    RAISE EXCEPTION 'cash_session_closed' USING ERRCODE='PT409';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION sales.guard_cash_close_records() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER cash_closures_immutable BEFORE UPDATE OR DELETE ON sales.cash_closures
  FOR EACH ROW EXECUTE FUNCTION sales.guard_cash_close_records();
CREATE TRIGGER cash_session_closed_guard BEFORE UPDATE ON sales.cash_sessions
  FOR EACH ROW EXECUTE FUNCTION sales.guard_cash_close_records();

ALTER TABLE sales.cash_operation_receipts DROP CONSTRAINT cash_operation_receipts_command_check,
  ADD CONSTRAINT cash_operation_receipts_command_check CHECK (command IN ('open','adjust','close'));

-- Least privilege for the existing cash writer; every new access is bound to cash.close.
GRANT SELECT ON sales.cash_close_policies TO tavora_cash_writer;
GRANT SELECT,INSERT ON sales.cash_closures TO tavora_cash_writer;
GRANT UPDATE (status,closed_at) ON sales.cash_sessions TO tavora_cash_writer;
GRANT INSERT (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,
  request_id) ON ops.audit_events TO tavora_cash_writer;
GRANT SELECT (tenant_id,branch_id,cash_session_id,currency,expected,counted,difference,closed_at)
  ON sales.cash_closures TO authenticated;

CREATE POLICY cash_close_policy_read ON sales.cash_close_policies FOR SELECT TO tavora_cash_writer
  USING (EXISTS (SELECT FROM core.branches b WHERE b.tenant_id=cash_close_policies.tenant_id
    AND api.has_permission(b.tenant_id,'cash.close',b.id)));
CREATE POLICY cash_closure_read ON sales.cash_closures FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id,'cash.read',branch_id));
CREATE POLICY cash_closure_writer_read ON sales.cash_closures FOR SELECT TO tavora_cash_writer
  USING (api.has_permission(tenant_id,'cash.close',branch_id));
CREATE POLICY cash_closure_insert ON sales.cash_closures FOR INSERT TO tavora_cash_writer
  WITH CHECK (api.has_permission(tenant_id,'cash.close',branch_id)
    AND closed_by IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=cash_closures.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY cash_session_close_read ON sales.cash_sessions FOR SELECT TO tavora_cash_writer
  USING (api.has_permission(tenant_id,'cash.close',branch_id));
CREATE POLICY cash_session_close ON sales.cash_sessions FOR UPDATE TO tavora_cash_writer
  USING (status='open' AND api.has_permission(tenant_id,'cash.close',branch_id))
  WITH CHECK (status='closed' AND api.has_permission(tenant_id,'cash.close',branch_id));
CREATE POLICY cash_opening_close_read ON sales.cash_opening_balances FOR SELECT TO tavora_cash_writer
  USING (api.has_permission(tenant_id,'cash.close',branch_id));
CREATE POLICY cash_movement_close_read ON sales.cash_movements FOR SELECT TO tavora_cash_writer
  USING (api.has_permission(tenant_id,'cash.close',branch_id));
CREATE POLICY cash_receipt_close_read ON sales.cash_operation_receipts FOR SELECT TO tavora_cash_writer
  USING (command='close' AND api.has_permission(tenant_id,'cash.close',branch_id));
CREATE POLICY cash_receipt_close_insert ON sales.cash_operation_receipts FOR INSERT TO tavora_cash_writer
  WITH CHECK (command='close' AND api.has_permission(tenant_id,'cash.close',branch_id));
CREATE POLICY cash_close_outbox_insert ON ops.outbox_events FOR INSERT TO tavora_cash_writer
  WITH CHECK (aggregate_type='cash_session' AND event_type='cash.closed'
    AND api.has_permission(tenant_id,'cash.close',branch_id));
CREATE POLICY audit_cash_close ON ops.audit_events FOR INSERT TO tavora_cash_writer
  WITH CHECK (action='cash.close' AND resource_type='cash_sessions' AND result='applied'
    AND reason_code='cash_close' AND actor_user_id=(SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=audit_events.tenant_id
      AND m.id=audit_events.actor_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND api.has_permission(tenant_id,'cash.close',branch_id));

CREATE FUNCTION sales.close_cash_session(
  p_tenant_id uuid,p_branch_id uuid,p_cash_session_id uuid,p_counts jsonb,
  p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  target record;
  prior record;
  item jsonb;
  opening record;
  digest bytea;
  normalized jsonb;
  counted numeric;
  expected numeric;
  diff numeric;
  threshold numeric;
  note text;
  revision bigint;
  closing timestamptz := statement_timestamp();
  rows jsonb := '[]'::jsonb;
  result jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'cash.close',p_branch_id) THEN
    RAISE EXCEPTION 'cash_close_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_cash_session_id IS NULL OR p_operation_id IS NULL OR p_expected_version IS NULL
    OR p_expected_version<1 OR jsonb_typeof(p_counts) IS DISTINCT FROM 'array'
    OR jsonb_array_length(p_counts) NOT BETWEEN 1 AND 2 THEN
    RAISE EXCEPTION 'cash_close_invalid' USING ERRCODE='PT422';
  END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(p_counts) LOOP
    IF jsonb_typeof(item)<>'object'
      OR EXISTS (SELECT FROM jsonb_object_keys(item) k WHERE k NOT IN ('currency','counted','reason'))
      OR jsonb_typeof(item->'currency') IS DISTINCT FROM 'string' OR item->>'currency' NOT IN ('MXN','USD')
      OR jsonb_typeof(item->'counted') IS DISTINCT FROM 'string'
      OR item->>'counted' !~ '^[0-9]{1,14}([.][0-9]{1,2})?$'
      OR (item ? 'reason' AND (jsonb_typeof(item->'reason') IS DISTINCT FROM 'string'
        OR char_length(btrim(item->>'reason')) NOT BETWEEN 3 AND 240)) THEN
      RAISE EXCEPTION 'cash_close_invalid' USING ERRCODE='PT422';
    END IF;
  END LOOP;
  IF (SELECT count(DISTINCT e->>'currency') FROM jsonb_array_elements(p_counts) e)
    <> jsonb_array_length(p_counts) THEN
    RAISE EXCEPTION 'cash_close_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object('c',x->>'currency',
    'n',round((x->>'counted')::numeric,2)::text,'r',nullif(btrim(x->>'reason'),'')) ORDER BY x->>'currency'),'[]'::jsonb)
  INTO normalized FROM jsonb_array_elements(p_counts) x;
  digest := sha256(convert_to(jsonb_build_array('close',p_branch_id,p_cash_session_id,normalized,
    p_expected_version)::text,'UTF8'));
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.cash-close:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT r.request_hash,r.result INTO prior FROM sales.cash_operation_receipts r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.command='close' AND r.operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.request_hash<>digest THEN RAISE EXCEPTION 'cash_idempotency_conflict' USING ERRCODE='PT409'; END IF;
    RETURN prior.result;
  END IF;

  -- Same lock as capture, refund and manual movements: the expected amount is stable from here on.
  SELECT s.status,s.version INTO target FROM sales.cash_sessions s
  WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.id=p_cash_session_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_session_not_found' USING ERRCODE='PT404'; END IF;
  IF target.status<>'open' THEN RAISE EXCEPTION 'cash_session_not_open' USING ERRCODE='PT409'; END IF;
  IF target.version<>p_expected_version THEN RAISE EXCEPTION 'cash_version_conflict' USING ERRCODE='PT409'; END IF;
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_close_forbidden' USING ERRCODE='42501'; END IF;

  -- Every currency of the opening must be counted, and only those.
  IF (SELECT array_agg(b.currency ORDER BY b.currency) FROM sales.cash_opening_balances b
      WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.cash_session_id=p_cash_session_id)
    IS DISTINCT FROM (SELECT array_agg(x->>'currency' ORDER BY x->>'currency') FROM jsonb_array_elements(p_counts) x) THEN
    RAISE EXCEPTION 'cash_close_currency_mismatch' USING ERRCODE='PT422';
  END IF;

  FOR opening IN SELECT b.currency,b.amount FROM sales.cash_opening_balances b
    WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.cash_session_id=p_cash_session_id
    ORDER BY b.currency LOOP
    SELECT x INTO item FROM jsonb_array_elements(p_counts) x WHERE x->>'currency'=opening.currency;
    counted := round((item->>'counted')::numeric,2);
    expected := round(opening.amount+COALESCE((SELECT sum(m.amount_delta) FROM sales.cash_movements m
      WHERE m.tenant_id=p_tenant_id AND m.branch_id=p_branch_id AND m.cash_session_id=p_cash_session_id
        AND m.currency=opening.currency),0),2);
    diff := counted-expected;
    SELECT pol.reason_required_above INTO threshold FROM sales.cash_close_policies pol
    WHERE pol.tenant_id=p_tenant_id AND pol.currency=opening.currency AND pol.effective_from<=closing
    ORDER BY pol.effective_from DESC LIMIT 1;
    threshold := COALESCE(threshold,0);
    note := nullif(btrim(item->>'reason'),'');
    IF abs(diff)>threshold AND note IS NULL THEN
      RAISE EXCEPTION 'cash_close_reason_required' USING ERRCODE='PT422';
    END IF;
    INSERT INTO sales.cash_closures (tenant_id,branch_id,cash_session_id,currency,expected,counted,difference,
      reason,closed_by,closed_at)
    VALUES (p_tenant_id,p_branch_id,p_cash_session_id,opening.currency,expected,counted,diff,
      CASE WHEN diff<>0 THEN note END,actor,closing);
    rows := rows || jsonb_build_array(jsonb_build_object('currency',opening.currency,
      'expected',expected::text,'counted',counted::text,'difference',diff::text));
  END LOOP;

  revision := target.version+1;
  UPDATE sales.cash_sessions SET status='closed',closed_at=closing,version=revision
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_cash_session_id;
  result := jsonb_build_object('sessionId',p_cash_session_id,'status','closed','version',revision::text,
    'closures',rows);
  INSERT INTO sales.cash_operation_receipts (tenant_id,branch_id,cash_session_id,command,operation_id,request_hash,result)
  VALUES (p_tenant_id,p_branch_id,p_cash_session_id,'close',p_operation_id,digest,result);
  -- Amounts stay out of the event: consumers read them from an authorized channel.
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,
    correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'cash.closed','cash_session',p_cash_session_id,revision,p_operation_id,
    jsonb_build_object('sessionId',p_cash_session_id,'status','closed','version',revision::text));
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,
    reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'cash.close','cash_sessions',p_cash_session_id,'applied','cash_close',
    jsonb_build_object('before',jsonb_build_object('status','open'),
      'after',jsonb_build_object('status','closed','differences',
        (SELECT jsonb_object_agg(r->>'currency',r->>'difference') FROM jsonb_array_elements(rows) r))),
    p_operation_id);
  RETURN result;
END;
$$;

GRANT tavora_cash_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_cash_writer;
ALTER FUNCTION sales.close_cash_session(uuid,uuid,uuid,jsonb,bigint,uuid) OWNER TO tavora_cash_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_cash_writer;
-- Changed while postgres is still a member of the owner role (a non-owner REVOKE removes nothing).
REVOKE ALL ON FUNCTION sales.close_cash_session(uuid,uuid,uuid,jsonb,bigint,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.close_cash_session(uuid,uuid,uuid,jsonb,bigint,uuid) TO authenticated;
REVOKE tavora_cash_writer FROM postgres;

CREATE FUNCTION api.close_cash_session(
  p_tenant_id uuid,p_branch_id uuid,p_cash_session_id uuid,p_counts jsonb,
  p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.close_cash_session(p_tenant_id,p_branch_id,p_cash_session_id,p_counts,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.cash_session_closure(p_tenant_id uuid,p_branch_id uuid,p_cash_session_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$
  SELECT jsonb_agg(jsonb_build_object('currency',c.currency,'expected',round(c.expected,2)::text,
    'counted',round(c.counted,2)::text,'difference',round(c.difference,2)::text) ORDER BY c.currency)
  FROM sales.cash_closures c
  WHERE c.tenant_id=p_tenant_id AND c.branch_id=p_branch_id AND c.cash_session_id=p_cash_session_id
$$;
REVOKE ALL ON FUNCTION api.close_cash_session(uuid,uuid,uuid,jsonb,bigint,uuid),
  api.cash_session_closure(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.close_cash_session(uuid,uuid,uuid,jsonb,bigint,uuid),
  api.cash_session_closure(uuid,uuid,uuid) TO authenticated;

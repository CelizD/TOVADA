-- RD-07.03 open decisions, resolved conservatively and as data (owner approval of 2026-12-09):
-- (1) A sole owner cannot approve own requests (FE-094 segregation stays); instead an approver, after MFA,
--     may set an auto-approval ceiling per currency. Refunds above it still need a second person.
-- (2) Requested or approved refunds can expire after a configurable number of hours; no value means never.
--     Expiry runs lazily before each refund command and when the POS panel loads, as an ordinary cancellation.
-- Tips are not refundable here: cash payments do not separate tips, so the refundable maximum is the applied
-- amount. Rounding residue keeps the line-based rule of cut 1 (ADR-005, pending the accountant).

ALTER TABLE sales.refund_policies
  ADD COLUMN request_expires_after_hours integer
    CHECK (request_expires_after_hours IS NULL OR request_expires_after_hours BETWEEN 1 AND 720);

GRANT INSERT ON sales.refund_policies TO tavora_refund_writer;
CREATE POLICY refund_policy_insert ON sales.refund_policies FOR INSERT TO tavora_refund_writer
  WITH CHECK (EXISTS (SELECT FROM core.branches b WHERE b.tenant_id=refund_policies.tenant_id
      AND api.has_permission(b.tenant_id,'refunds.approve',b.id))
    AND approved_by IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=refund_policies.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY audit_refund_policy ON ops.audit_events FOR INSERT TO tavora_refund_writer
  WITH CHECK (action='refund.policy' AND resource_type='refund_policies' AND result='applied'
    AND reason_code='refund_policy' AND actor_user_id=(SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=audit_events.tenant_id
      AND m.id=audit_events.actor_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND api.has_permission(tenant_id,'refunds.approve',branch_id));

CREATE FUNCTION sales.set_refund_policy(
  p_tenant_id uuid,p_branch_id uuid,p_currency text,p_auto_approve_up_to text,p_expires_after_hours integer
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  ceiling numeric(20,6);
  current_policy record;
  stored record;
BEGIN
  -- refunds.approve is a step-up permission: it is false below AAL2 (SECX-031).
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'refunds.approve',p_branch_id) THEN
    RAISE EXCEPTION 'refund_policy_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_currency IS NULL OR p_currency NOT IN ('MXN','USD') OR p_auto_approve_up_to IS NULL
    OR p_auto_approve_up_to !~ '^[0-9]{1,14}([.][0-9]{1,2})?$'
    OR (p_expires_after_hours IS NOT NULL AND p_expires_after_hours NOT BETWEEN 1 AND 720) THEN
    RAISE EXCEPTION 'refund_policy_invalid' USING ERRCODE='PT422';
  END IF;
  ceiling := round(p_auto_approve_up_to::numeric,2);
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'refund_policy_forbidden' USING ERRCODE='42501'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.refund-policy:' || p_tenant_id || ':' || p_currency,0));
  SELECT pol.* INTO current_policy FROM sales.refund_policies pol
  WHERE pol.tenant_id=p_tenant_id AND pol.currency=p_currency AND pol.effective_from<=statement_timestamp()
  ORDER BY pol.effective_from DESC LIMIT 1;
  -- Same values again: nothing to record (idempotent by content).
  IF FOUND AND current_policy.auto_approve_up_to=ceiling
    AND current_policy.request_expires_after_hours IS NOT DISTINCT FROM p_expires_after_hours THEN
    stored := current_policy;
  ELSE
    BEGIN
      INSERT INTO sales.refund_policies (tenant_id,currency,auto_approve_up_to,effective_from,approved_by,
        request_expires_after_hours)
      VALUES (p_tenant_id,p_currency,ceiling,statement_timestamp(),actor,p_expires_after_hours)
      RETURNING * INTO stored;
    EXCEPTION WHEN unique_violation THEN
      RAISE EXCEPTION 'refund_policy_conflict' USING ERRCODE='PT409';
    END;
    INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,
      reason_code,changes,request_id)
    VALUES (p_tenant_id,p_branch_id,actor,'refund.policy','refund_policies',stored.id,'applied','refund_policy',
      jsonb_build_object('before',CASE WHEN current_policy.id IS NULL THEN NULL ELSE jsonb_build_object(
          'autoApproveUpTo',round(current_policy.auto_approve_up_to,2)::text,
          'expiresAfterHours',current_policy.request_expires_after_hours) END,
        'after',jsonb_build_object('currency',p_currency,'autoApproveUpTo',ceiling::text,
          'expiresAfterHours',p_expires_after_hours)),
      gen_random_uuid());
  END IF;
  RETURN jsonb_build_object('policyId',stored.id,'currency',stored.currency,
    'autoApproveUpTo',round(stored.auto_approve_up_to,2)::text,
    'expiresAfterHours',stored.request_expires_after_hours,'effectiveFrom',stored.effective_from);
END;
$$;

CREATE FUNCTION sales.current_refund_policies(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  IF p_branch_id IS NULL OR NOT sales.has_refund_access(p_tenant_id,p_branch_id) THEN
    RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501';
  END IF;
  RETURN (SELECT COALESCE(jsonb_agg(jsonb_build_object('currency',x.currency,
    'autoApproveUpTo',round(x.auto_approve_up_to,2)::text,'expiresAfterHours',x.request_expires_after_hours,
    'effectiveFrom',x.effective_from) ORDER BY x.currency),'[]'::jsonb)
    FROM (SELECT DISTINCT ON (pol.currency) pol.* FROM sales.refund_policies pol
      WHERE pol.tenant_id=p_tenant_id AND pol.effective_from<=statement_timestamp()
      ORDER BY pol.currency,pol.effective_from DESC) x);
END;
$$;

-- Cancels requested or approved refunds older than the policy allows; a normal cancellation for every purpose.
CREATE FUNCTION sales.expire_stale_refunds(p_tenant_id uuid,p_branch_id uuid)
RETURNS integer LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  target record;
  expired integer := 0;
BEGIN
  IF p_branch_id IS NULL OR NOT sales.has_refund_access(p_tenant_id,p_branch_id) THEN
    RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501'; END IF;
  FOR target IN
    SELECT r.id,r.status,r.version,r.currency,r.amount FROM sales.refunds r
    WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.status IN ('requested','approved')
      AND r.created_at+make_interval(hours=>(
        SELECT pol.request_expires_after_hours FROM sales.refund_policies pol
        WHERE pol.tenant_id=r.tenant_id AND pol.currency=r.currency AND pol.effective_from<=statement_timestamp()
        ORDER BY pol.effective_from DESC LIMIT 1))<=statement_timestamp()
    ORDER BY r.id FOR UPDATE OF r SKIP LOCKED
  LOOP
    UPDATE sales.refunds SET status='cancelled',version=target.version+1,decided_at=statement_timestamp(),
      updated_at=statement_timestamp()
    WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=target.id;
    INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,
      reason_code,changes,request_id)
    VALUES (p_tenant_id,p_branch_id,actor,'refund.cancel','refunds',target.id,'applied','cash_refund',
      jsonb_build_object('before',jsonb_build_object('status',target.status),
        'after',jsonb_build_object('status','cancelled','expired',true,'currency',target.currency,
          'amount',round(target.amount,2)::text)),
      gen_random_uuid());
    expired := expired+1;
  END LOOP;
  RETURN expired;
END;
$$;

GRANT tavora_refund_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_refund_writer;
ALTER FUNCTION sales.set_refund_policy(uuid,uuid,text,text,integer) OWNER TO tavora_refund_writer;
ALTER FUNCTION sales.current_refund_policies(uuid,uuid) OWNER TO tavora_refund_writer;
ALTER FUNCTION sales.expire_stale_refunds(uuid,uuid) OWNER TO tavora_refund_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_refund_writer;
-- Changed while postgres is still a member of the owner role (a non-owner REVOKE removes nothing).
REVOKE ALL ON FUNCTION sales.set_refund_policy(uuid,uuid,text,text,integer),
  sales.current_refund_policies(uuid,uuid),sales.expire_stale_refunds(uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.set_refund_policy(uuid,uuid,text,text,integer),
  sales.current_refund_policies(uuid,uuid),sales.expire_stale_refunds(uuid,uuid) TO authenticated;
REVOKE tavora_refund_writer FROM postgres;

CREATE FUNCTION api.set_refund_policy(
  p_tenant_id uuid,p_branch_id uuid,p_currency text,p_auto_approve_up_to text,p_expires_after_hours integer
) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.set_refund_policy(p_tenant_id,p_branch_id,p_currency,p_auto_approve_up_to,p_expires_after_hours) $$;
CREATE FUNCTION api.current_refund_policies(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.current_refund_policies(p_tenant_id,p_branch_id) $$;
CREATE FUNCTION api.expire_stale_refunds(p_tenant_id uuid,p_branch_id uuid)
RETURNS integer LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.expire_stale_refunds(p_tenant_id,p_branch_id) $$;
REVOKE ALL ON FUNCTION api.set_refund_policy(uuid,uuid,text,text,integer),
  api.current_refund_policies(uuid,uuid),api.expire_stale_refunds(uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.set_refund_policy(uuid,uuid,text,text,integer),
  api.current_refund_policies(uuid,uuid),api.expire_stale_refunds(uuid,uuid) TO authenticated;

-- Commands expire stale requests first, so an expired request is cancelled instead of acted upon.
CREATE OR REPLACE FUNCTION api.request_cash_refund(
  p_tenant_id uuid,p_branch_id uuid,p_payment_id uuid,p_amount text,p_reason text,
  p_lines jsonb,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  PERFORM sales.expire_stale_refunds(p_tenant_id,p_branch_id);
  RETURN sales.request_cash_refund(p_tenant_id,p_branch_id,p_payment_id,p_amount,p_reason,p_lines,p_operation_id);
END;
$$;
CREATE OR REPLACE FUNCTION api.decide_cash_refund(
  p_tenant_id uuid,p_branch_id uuid,p_refund_id uuid,p_expected_version bigint,
  p_decision text,p_note text,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  PERFORM sales.expire_stale_refunds(p_tenant_id,p_branch_id);
  RETURN sales.decide_cash_refund(p_tenant_id,p_branch_id,p_refund_id,p_expected_version,p_decision,p_note,p_operation_id);
END;
$$;
CREATE OR REPLACE FUNCTION api.execute_cash_refund(
  p_tenant_id uuid,p_branch_id uuid,p_refund_id uuid,p_cash_session_id uuid,
  p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  PERFORM sales.expire_stale_refunds(p_tenant_id,p_branch_id);
  RETURN sales.execute_cash_refund(p_tenant_id,p_branch_id,p_refund_id,p_cash_session_id,p_expected_version,p_operation_id);
END;
$$;

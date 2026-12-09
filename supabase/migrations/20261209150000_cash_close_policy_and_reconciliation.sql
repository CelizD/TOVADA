-- RD-07.04 cut C (owner approval of 2026-12-09, ADR-018/019 provisional):
-- (1) write path for the reason threshold of cash close differences (finance.post + audit);
-- (2) read-only reconciliation of the cash subledger against ledger account 1100 per shift and currency.

GRANT INSERT ON sales.cash_close_policies TO tavora_cash_writer;
CREATE POLICY cash_close_policy_insert ON sales.cash_close_policies FOR INSERT TO tavora_cash_writer
  WITH CHECK (EXISTS (SELECT FROM core.branches b WHERE b.tenant_id=cash_close_policies.tenant_id
      AND api.has_permission(b.tenant_id,'finance.post',b.id))
    AND approved_by IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=cash_close_policies.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY cash_close_policy_read_post ON sales.cash_close_policies FOR SELECT TO tavora_cash_writer
  USING (EXISTS (SELECT FROM core.branches b WHERE b.tenant_id=cash_close_policies.tenant_id
    AND api.has_permission(b.tenant_id,'finance.post',b.id)));
CREATE POLICY audit_cash_close_policy ON ops.audit_events FOR INSERT TO tavora_cash_writer
  WITH CHECK (action='cash.close_policy' AND resource_type='cash_close_policies' AND result='applied'
    AND reason_code='cash_close_policy' AND actor_user_id=(SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=audit_events.tenant_id
      AND m.id=audit_events.actor_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND api.has_permission(tenant_id,'finance.post',branch_id));

CREATE FUNCTION sales.set_cash_close_policy(
  p_tenant_id uuid,p_branch_id uuid,p_currency text,p_reason_required_above text
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  threshold numeric(20,6);
  current_policy record;
  stored record;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'finance.post',p_branch_id) THEN
    RAISE EXCEPTION 'cash_close_policy_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_currency IS NULL OR p_currency NOT IN ('MXN','USD') OR p_reason_required_above IS NULL
    OR p_reason_required_above !~ '^[0-9]{1,14}([.][0-9]{1,2})?$' THEN
    RAISE EXCEPTION 'cash_close_policy_invalid' USING ERRCODE='PT422';
  END IF;
  threshold := round(p_reason_required_above::numeric,2);
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_close_policy_forbidden' USING ERRCODE='42501'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.close-policy:' || p_tenant_id || ':' || p_currency,0));
  SELECT pol.* INTO current_policy FROM sales.cash_close_policies pol
  WHERE pol.tenant_id=p_tenant_id AND pol.currency=p_currency AND pol.effective_from<=statement_timestamp()
  ORDER BY pol.effective_from DESC LIMIT 1;
  IF FOUND AND current_policy.reason_required_above=threshold THEN
    stored := current_policy;
  ELSE
    BEGIN
      INSERT INTO sales.cash_close_policies (tenant_id,currency,reason_required_above,effective_from,approved_by)
      VALUES (p_tenant_id,p_currency,threshold,statement_timestamp(),actor) RETURNING * INTO stored;
    EXCEPTION WHEN unique_violation THEN
      RAISE EXCEPTION 'cash_close_policy_conflict' USING ERRCODE='PT409';
    END;
    INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,
      reason_code,changes,request_id)
    VALUES (p_tenant_id,p_branch_id,actor,'cash.close_policy','cash_close_policies',stored.id,'applied',
      'cash_close_policy',
      jsonb_build_object('before',CASE WHEN current_policy.id IS NULL THEN NULL
          ELSE jsonb_build_object('reasonRequiredAbove',round(current_policy.reason_required_above,2)::text) END,
        'after',jsonb_build_object('currency',p_currency,'reasonRequiredAbove',threshold::text)),
      gen_random_uuid());
  END IF;
  RETURN jsonb_build_object('policyId',stored.id,'currency',stored.currency,
    'reasonRequiredAbove',round(stored.reason_required_above,2)::text,'effectiveFrom',stored.effective_from);
END;
$$;

CREATE FUNCTION sales.current_cash_close_policies(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'finance.post',p_branch_id)
    OR api.has_permission(p_tenant_id,'cash.close',p_branch_id)) THEN
    RAISE EXCEPTION 'cash_close_policy_forbidden' USING ERRCODE='42501';
  END IF;
  RETURN (SELECT COALESCE(jsonb_agg(jsonb_build_object('currency',x.currency,
    'reasonRequiredAbove',round(x.reason_required_above,2)::text,'effectiveFrom',x.effective_from)
    ORDER BY x.currency),'[]'::jsonb)
    FROM (SELECT DISTINCT ON (pol.currency) pol.* FROM sales.cash_close_policies pol
      WHERE pol.tenant_id=p_tenant_id AND pol.effective_from<=statement_timestamp()
      ORDER BY pol.currency,pol.effective_from DESC) x);
END;
$$;

-- Subledger (opening + movements) against ledger account 1100, per shift and currency. A closed shift empties
-- 1100 (counted cash returned, difference expensed), so its expected value is the live subledger minus the
-- expected amount frozen at close: zero unless a closure disagrees with its own facts.
CREATE FUNCTION finance.cash_reconciliation(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'finance.read',p_branch_id) THEN
    RAISE EXCEPTION 'reconciliation_forbidden' USING ERRCODE='42501';
  END IF;
  RETURN (
    WITH sess AS (
      SELECT s.id,s.business_date,s.status FROM sales.cash_sessions s
      JOIN finance.ledgered_cash_sessions l ON l.tenant_id=s.tenant_id AND l.branch_id=s.branch_id
        AND l.cash_session_id=s.id
      WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id
      ORDER BY s.business_date DESC,s.id DESC LIMIT 100
    ), sub AS (
      SELECT o.cash_session_id sid,o.currency,
        round(o.amount+COALESCE((SELECT sum(m.amount_delta) FROM sales.cash_movements m
          WHERE m.tenant_id=o.tenant_id AND m.branch_id=o.branch_id AND m.cash_session_id=o.cash_session_id
            AND m.currency=o.currency),0)
          -COALESCE((SELECT c.expected FROM sales.cash_closures c
          WHERE c.tenant_id=o.tenant_id AND c.branch_id=o.branch_id AND c.cash_session_id=o.cash_session_id
            AND c.currency=o.currency),0),2) subledger
      FROM sales.cash_opening_balances o
      WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id AND o.cash_session_id IN (SELECT id FROM sess)
    ), led AS (
      SELECT e.cash_session_id sid,l.currency,
        round(sum(CASE WHEN l.debit>0 THEN l.original_amount ELSE -l.original_amount END),2) ledger
      FROM finance.journal_entries e
      JOIN finance.journal_lines l ON l.tenant_id=e.tenant_id AND l.entry_id=e.id
      JOIN finance.accounts a ON a.tenant_id=l.tenant_id AND a.id=l.account_id AND a.code='1100'
      WHERE e.tenant_id=p_tenant_id AND e.branch_id=p_branch_id AND e.cash_session_id IN (SELECT id FROM sess)
      GROUP BY e.cash_session_id,l.currency
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object('sessionId',s.id,'businessDate',s.business_date,
      'status',s.status,'currency',sub.currency,'subledger',sub.subledger::text,
      'ledger',COALESCE(led.ledger,0)::text,'difference',(sub.subledger-COALESCE(led.ledger,0))::text,
      'reconciled',sub.subledger=COALESCE(led.ledger,0))
      ORDER BY s.business_date DESC,s.id,sub.currency),'[]'::jsonb)
    FROM sess s JOIN sub ON sub.sid=s.id LEFT JOIN led ON led.sid=s.id AND led.currency=sub.currency);
END;
$$;

GRANT tavora_cash_writer TO postgres;
GRANT tavora_ledger_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_cash_writer;
GRANT CREATE ON SCHEMA finance TO tavora_ledger_writer;
ALTER FUNCTION sales.set_cash_close_policy(uuid,uuid,text,text) OWNER TO tavora_cash_writer;
ALTER FUNCTION sales.current_cash_close_policies(uuid,uuid) OWNER TO tavora_cash_writer;
ALTER FUNCTION finance.cash_reconciliation(uuid,uuid) OWNER TO tavora_ledger_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_cash_writer;
REVOKE CREATE ON SCHEMA finance FROM tavora_ledger_writer;
REVOKE ALL ON FUNCTION sales.set_cash_close_policy(uuid,uuid,text,text),
  sales.current_cash_close_policies(uuid,uuid),finance.cash_reconciliation(uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.set_cash_close_policy(uuid,uuid,text,text),
  sales.current_cash_close_policies(uuid,uuid),finance.cash_reconciliation(uuid,uuid) TO authenticated;
REVOKE tavora_cash_writer FROM postgres;
REVOKE tavora_ledger_writer FROM postgres;

CREATE FUNCTION api.set_cash_close_policy(p_tenant_id uuid,p_branch_id uuid,p_currency text,p_reason_required_above text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.set_cash_close_policy(p_tenant_id,p_branch_id,p_currency,p_reason_required_above) $$;
CREATE FUNCTION api.current_cash_close_policies(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.current_cash_close_policies(p_tenant_id,p_branch_id) $$;
CREATE FUNCTION api.cash_reconciliation(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT finance.cash_reconciliation(p_tenant_id,p_branch_id) $$;
REVOKE ALL ON FUNCTION api.set_cash_close_policy(uuid,uuid,text,text),
  api.current_cash_close_policies(uuid,uuid),api.cash_reconciliation(uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.set_cash_close_policy(uuid,uuid,text,text),
  api.current_cash_close_policies(uuid,uuid),api.cash_reconciliation(uuid,uuid) TO authenticated;

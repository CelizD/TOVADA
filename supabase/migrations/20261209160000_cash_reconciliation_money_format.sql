-- Fix: a shift without ledger lines reported ledger/difference as '0' instead of two decimals, which the
-- API contract (and its response validation) rejects. CREATE OR REPLACE keeps owner and grants.
GRANT tavora_ledger_writer TO postgres;
CREATE OR REPLACE FUNCTION finance.cash_reconciliation(p_tenant_id uuid,p_branch_id uuid)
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
      'ledger',round(COALESCE(led.ledger,0),2)::text,
      'difference',round(sub.subledger-COALESCE(led.ledger,0),2)::text,
      'reconciled',sub.subledger=COALESCE(led.ledger,0))
      ORDER BY s.business_date DESC,s.id,sub.currency),'[]'::jsonb)
    FROM sess s JOIN sub ON sub.sid=s.id LEFT JOIN led ON led.sid=s.id AND led.currency=sub.currency);
END;
$$;
REVOKE tavora_ledger_writer FROM postgres;

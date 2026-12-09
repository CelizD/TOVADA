-- RD-07.04 cut A: shift close with a declared count per currency (FE-040, BRD-049, AT-X09, E2E-04, TF-12).
-- One transaction, rolled back. Payments and refunds enter as ledger rows with their own kinds because
-- the close only reads signed movements; their commands are covered by the payment and refund tests.
BEGIN;
SELECT set_config('test.claims_a',:'catalog_claims_a',true),set_config('test.claims_b',:'catalog_claims_b',true);
CREATE FUNCTION pg_temp.act(who text) RETURNS void LANGUAGE sql
AS $$ SELECT set_config('request.jwt.claims',current_setting('test.claims_' || who),true) $$;
CREATE FUNCTION pg_temp.expect(p_state text,p_message text,p_stmt text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_stmt;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE<>p_state OR (p_message IS NOT NULL AND SQLERRM<>p_message) THEN
      RAISE EXCEPTION 'Expected % / % but got % / % for: %',p_state,p_message,SQLSTATE,SQLERRM,p_stmt;
    END IF;
    RETURN;
  END;
  RAISE EXCEPTION 'Statement unexpectedly succeeded: %',p_stmt;
END;
$$;

SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('07040000-0000-4000-8000-000000000001',
    'Cash close tests','cash-close-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;
-- ADR-019: a USD movement needs the manual rate in force (registered through the real path).
SELECT api.record_exchange_rate(current_setting('test.tenant')::uuid,current_setting('test.branch')::uuid,'USD',
  '18.5000000000',statement_timestamp()-interval '1 hour',statement_timestamp()+interval '6 days',
  'Prueba sintética',gen_random_uuid());
RESET ROLE;
INSERT INTO sales.cash_registers (tenant_id,branch_id,code)
SELECT current_setting('test.tenant')::uuid,current_setting('test.branch')::uuid,c
FROM unnest(ARRAY['CL-1','CL-2','CL-3','CL-4']) c;
SELECT set_config('test.reg_' || replace(code,'-','_'),id::text,true) FROM sales.cash_registers
WHERE tenant_id=current_setting('test.tenant')::uuid;

-- E2E-04 / TF-12 / AT-X09: MXN 500 + net payments 900 - withdrawal 100 - refund 50 = 1250; USD 20 + 5.50.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  s uuid;
BEGIN
  s := (api.open_cash_session(t,b,current_setting('test.reg_CL_1')::uuid,
    '{"MXN":"500.00","USD":"20.00"}',gen_random_uuid())->>'sessionId')::uuid;
  PERFORM set_config('test.s1',s::text,true);
  PERFORM api.record_cash_movement(t,b,s,'out','MXN','100.00','Retiro a caja fuerte',1,gen_random_uuid());
  PERFORM api.record_cash_movement(t,b,s,'in','USD','5.50','Cambio en dólares',2,gen_random_uuid());
END;
$$;
RESET ROLE;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  s uuid := current_setting('test.s1')::uuid;
  op uuid;
BEGIN
  SELECT m.id INTO op FROM core.memberships m WHERE m.tenant_id=t
    AND m.user_id=(current_setting('test.claims_a')::jsonb->>'sub')::uuid;
  INSERT INTO sales.cash_movements (tenant_id,branch_id,cash_session_id,operator_id,currency,amount_delta,kind,
    source_id,operation_id,reason)
  VALUES (t,b,s,op,'MXN',900.00,'payment',gen_random_uuid(),gen_random_uuid(),'Cobros netos'),
    (t,b,s,op,'MXN',-50.00,'refund',gen_random_uuid(),gen_random_uuid(),'Devolución');
END;
$$;

SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  s uuid := current_setting('test.s1')::uuid;
  v bigint := (api.cash_session_state(t,b,s)->>'version')::bigint;
  good jsonb := '[{"currency":"MXN","counted":"1240.00","reason":"Faltante en el conteo"},{"currency":"USD","counted":"25.00","reason":"Faltan 0.50 USD"}]';
  op uuid := gen_random_uuid();
  result jsonb;
BEGIN
  IF v<>3 THEN RAISE EXCEPTION 'Unexpected shift version %',v; END IF;
  -- Invalid shapes never reach the ledger.
  PERFORM pg_temp.expect('PT422','cash_close_invalid',format($q$SELECT api.close_cash_session(%L,%L,%L,'[]',%s,%L)$q$,t,b,s,v,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','cash_close_invalid',format($q$SELECT api.close_cash_session(%L,%L,%L,'{"MXN":"1"}',%s,%L)$q$,t,b,s,v,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','cash_close_invalid',format($q$SELECT api.close_cash_session(%L,%L,%L,'[{"currency":"MXN","counted":"12.345"}]',%s,%L)$q$,t,b,s,v,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','cash_close_invalid',format($q$SELECT api.close_cash_session(%L,%L,%L,'[{"currency":"MXN","counted":"1","extra":"x"}]',%s,%L)$q$,t,b,s,v,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','cash_close_invalid',format($q$SELECT api.close_cash_session(%L,%L,%L,'[{"currency":"MXN","counted":"1"},{"currency":"MXN","counted":"2"}]',%s,%L)$q$,t,b,s,v,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','cash_close_invalid',format($q$SELECT api.close_cash_session(%L,%L,%L,'[{"currency":"MXN","counted":"1","reason":"ab"}]',%s,%L)$q$,t,b,s,v,gen_random_uuid()));
  -- Every opening currency must be counted, and only those.
  PERFORM pg_temp.expect('PT422','cash_close_currency_mismatch',format($q$SELECT api.close_cash_session(%L,%L,%L,'[{"currency":"MXN","counted":"1250.00"}]',%s,%L)$q$,t,b,s,v,gen_random_uuid()));
  -- A stale version and a missing reason leave the shift open.
  PERFORM pg_temp.expect('PT409','cash_version_conflict',format($q$SELECT api.close_cash_session(%L,%L,%L,%L::jsonb,1,%L)$q$,t,b,s,good,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','cash_close_reason_required',format($q$SELECT api.close_cash_session(%L,%L,%L,'[{"currency":"MXN","counted":"1240.00"},{"currency":"USD","counted":"25.00","reason":"Faltan 0.50 USD"}]',%s,%L)$q$,t,b,s,v,gen_random_uuid()));
  IF (api.cash_session_state(t,b,s)->>'status')<>'open' THEN
    RAISE EXCEPTION 'A rejected close changed the shift';
  END IF;

  result := api.close_cash_session(t,b,s,good,v,op);
  IF result->>'status'<>'closed' OR result->>'version'<>'4'
    OR NOT (result->'closures') @> '[{"currency":"MXN","expected":"1250.00","counted":"1240.00","difference":"-10.00"}]'
    OR NOT (result->'closures') @> '[{"currency":"USD","expected":"25.50","counted":"25.00","difference":"-0.50"}]'
    OR jsonb_array_length(result->'closures')<>2 THEN
    RAISE EXCEPTION 'Close result wrong (per-currency differences): %',result;
  END IF;
  IF api.close_cash_session(t,b,s,good,v,op) IS DISTINCT FROM result THEN
    RAISE EXCEPTION 'A replay did not return the original close';
  END IF;
  PERFORM pg_temp.expect('PT409','cash_idempotency_conflict',format($q$SELECT api.close_cash_session(%L,%L,%L,'[{"currency":"MXN","counted":"1.00","reason":"Otro conteo"},{"currency":"USD","counted":"1.00","reason":"Otro conteo"}]',%s,%L)$q$,t,b,s,v,op));
  PERFORM pg_temp.expect('PT409','cash_session_not_open',format($q$SELECT api.close_cash_session(%L,%L,%L,%L::jsonb,%s,%L)$q$,t,b,s,good,v+1,gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','cash_session_not_open',format($q$SELECT api.record_cash_movement(%L,%L,%L,'in','MXN','1.00','Después del cierre',4,%L)$q$,t,b,s,gen_random_uuid()));
  IF api.cash_session_closure(t,b,s) IS DISTINCT FROM (result->'closures') THEN
    RAISE EXCEPTION 'The stored closure differs from the close result';
  END IF;
END;
$$;
RESET ROLE;

-- Closed facts never change again.
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  s uuid := current_setting('test.s1')::uuid;
BEGIN
  PERFORM pg_temp.expect('PT409','cash_session_closed',format($q$UPDATE sales.cash_sessions SET version=version+1 WHERE id=%L$q$,s));
  PERFORM pg_temp.expect('42501','cash_close_records_immutable',format($q$UPDATE sales.cash_closures SET counted=1000 WHERE cash_session_id=%L$q$,s));
  PERFORM pg_temp.expect('42501','cash_close_records_immutable',format($q$DELETE FROM sales.cash_closures WHERE cash_session_id=%L$q$,s));
  PERFORM pg_temp.expect('PT409','cash_session_closed',format($q$UPDATE sales.cash_sessions SET status='open',closed_at=NULL WHERE id=%L$q$,s));
END;
$$;

-- Threshold policy (parameter table) and zero differences.
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  approver uuid;
BEGIN
  SELECT m.id INTO approver FROM core.memberships m WHERE m.tenant_id=t
    AND m.user_id=(current_setting('test.claims_a')::jsonb->>'sub')::uuid;
  INSERT INTO sales.cash_close_policies (tenant_id,currency,reason_required_above,effective_from,approved_by)
  VALUES (t,'MXN',5.00,statement_timestamp()-interval '1 day',approver);
END;
$$;
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  s2 uuid;
  s3 uuid;
  s4 uuid;
  r jsonb;
BEGIN
  s2 := (api.open_cash_session(t,b,current_setting('test.reg_CL_2')::uuid,'{"MXN":"100.00"}',gen_random_uuid())->>'sessionId')::uuid;
  s3 := (api.open_cash_session(t,b,current_setting('test.reg_CL_3')::uuid,'{"MXN":"100.00"}',gen_random_uuid())->>'sessionId')::uuid;
  s4 := (api.open_cash_session(t,b,current_setting('test.reg_CL_4')::uuid,'{"MXN":"100.00"}',gen_random_uuid())->>'sessionId')::uuid;
  -- Exact count: no reason needed and none stored.
  r := api.close_cash_session(t,b,s2,'[{"currency":"MXN","counted":"100.00"}]',1,gen_random_uuid());
  IF NOT (r->'closures') @> '[{"currency":"MXN","expected":"100.00","counted":"100.00","difference":"0.00"}]' THEN
    RAISE EXCEPTION 'Exact close wrong: %',r;
  END IF;
  -- Within the approved threshold (-4.00 <= 5.00): no reason; above it (-6.00): reason required.
  r := api.close_cash_session(t,b,s3,'[{"currency":"MXN","counted":"96.00"}]',1,gen_random_uuid());
  IF NOT (r->'closures') @> '[{"currency":"MXN","difference":"-4.00"}]' THEN
    RAISE EXCEPTION 'Threshold close wrong: %',r;
  END IF;
  PERFORM pg_temp.expect('PT422','cash_close_reason_required',format($q$SELECT api.close_cash_session(%L,%L,%L,'[{"currency":"MXN","counted":"94.00"}]',1,%L)$q$,t,b,s4,gen_random_uuid()));
  r := api.close_cash_session(t,b,s4,'[{"currency":"MXN","counted":"94.00","reason":"Billete roto"}]',1,gen_random_uuid());
  IF NOT (r->'closures') @> '[{"currency":"MXN","difference":"-6.00"}]' THEN
    RAISE EXCEPTION 'Close above the threshold wrong: %',r;
  END IF;
END;
$$;

-- A user without membership cannot close or read closures.
SELECT pg_temp.act('b');
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  s uuid := current_setting('test.s1')::uuid;
BEGIN
  PERFORM pg_temp.expect('42501','cash_close_forbidden',format($q$SELECT api.close_cash_session(%L,%L,%L,'[{"currency":"MXN","counted":"1"}]',1,%L)$q$,t,b,s,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','cash_close_forbidden',format($q$SELECT api.close_cash_session(%L,NULL,%L,'[{"currency":"MXN","counted":"1"}]',1,%L)$q$,t,s,gen_random_uuid()));
  IF api.cash_session_closure(t,b,s) IS NOT NULL THEN
    RAISE EXCEPTION 'A foreign user read a closure';
  END IF;
END;
$$;
RESET ROLE;

-- Exact effects and privileges.
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
BEGIN
  IF (SELECT count(*) FROM sales.cash_sessions WHERE tenant_id=t AND status='closed')<>4
    OR (SELECT count(*) FROM sales.cash_closures WHERE tenant_id=t)<>5
    OR (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=t AND event_type='cash.closed')<>4
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='cash.close')<>4
    OR (SELECT count(*) FROM sales.cash_operation_receipts WHERE tenant_id=t AND command='close')<>4 THEN
    RAISE EXCEPTION 'Close effects duplicated or missing';
  END IF;
  IF EXISTS (SELECT FROM ops.outbox_events WHERE tenant_id=t AND event_type='cash.closed'
      AND (payload::text ~ '[0-9]+[.][0-9]{2}' OR payload ? 'closures'))
    OR EXISTS (SELECT FROM ops.audit_events WHERE tenant_id=t AND action='cash.close'
      AND (changes::text LIKE '%Faltante%' OR changes::text LIKE '%Billete%' OR actor_id IS NULL OR session_id IS NULL)) THEN
    RAISE EXCEPTION 'Close event or audit leaks amounts or free text';
  END IF;
  IF has_table_privilege('authenticated','sales.cash_closures','INSERT,UPDATE,DELETE')
    OR has_table_privilege('authenticated','sales.cash_close_policies','SELECT,INSERT,UPDATE,DELETE')
    OR has_function_privilege('anon','api.close_cash_session(uuid,uuid,uuid,jsonb,bigint,uuid)','EXECUTE')
    OR has_function_privilege('anon','sales.close_cash_session(uuid,uuid,uuid,jsonb,bigint,uuid)','EXECUTE')
    OR has_function_privilege('service_role','sales.close_cash_session(uuid,uuid,uuid,jsonb,bigint,uuid)','EXECUTE')
    OR (SELECT pg_get_userbyid(p.proowner) FROM pg_proc p
      WHERE p.oid='sales.close_cash_session(uuid,uuid,uuid,jsonb,bigint,uuid)'::regprocedure)<>'tavora_cash_writer' THEN
    RAISE EXCEPTION 'Close tables or functions are reachable by API roles';
  END IF;
END;
$$;

-- RD-07.04 cut C: reason threshold write path and cash reconciliation against ledger account 1100.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
BEGIN
  PERFORM pg_temp.expect('42501','cash_close_policy_forbidden',format($q$SELECT api.set_cash_close_policy(%L,%L,'MXN','5.00')$q$,t,b));
  PERFORM pg_temp.expect('42501','cash_close_policy_forbidden',format($q$SELECT api.current_cash_close_policies(%L,%L)$q$,t,b));
  PERFORM pg_temp.expect('42501','reconciliation_forbidden',format($q$SELECT api.cash_reconciliation(%L,%L)$q$,t,b));
END;
$$;
RESET ROLE;
INSERT INTO sales.cash_registers (tenant_id,branch_id,code)
VALUES (current_setting('test.tenant')::uuid,current_setting('test.branch')::uuid,'CL-ZERO');
SELECT set_config('test.reg_cl_zero',id::text,true) FROM sales.cash_registers WHERE code='CL-ZERO'
  AND tenant_id=current_setting('test.tenant')::uuid;
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  v jsonb;
  w jsonb;
  rec jsonb;
BEGIN
  PERFORM pg_temp.expect('PT422','cash_close_policy_invalid',format($q$SELECT api.set_cash_close_policy(%L,%L,'EUR','5.00')$q$,t,b));
  PERFORM pg_temp.expect('PT422','cash_close_policy_invalid',format($q$SELECT api.set_cash_close_policy(%L,%L,'MXN','-1')$q$,t,b));
  PERFORM pg_temp.expect('PT422','cash_close_policy_invalid',format($q$SELECT api.set_cash_close_policy(%L,%L,'MXN','5.001')$q$,t,b));
  v := api.set_cash_close_policy(t,b,'MXN','7.00');
  w := api.set_cash_close_policy(t,b,'MXN','7.00');
  IF v->>'policyId'<>w->>'policyId' OR v->>'reasonRequiredAbove'<>'7.00' THEN
    RAISE EXCEPTION 'Close policy is not idempotent by content: % / %',v,w;
  END IF;
  IF NOT api.current_cash_close_policies(t,b) @> jsonb_build_array(jsonb_build_object('currency','MXN',
    'reasonRequiredAbove','7.00','effectiveFrom',v->'effectiveFrom')) THEN
    RAISE EXCEPTION 'Current close policies are wrong: %',api.current_cash_close_policies(t,b);
  END IF;
  -- A shift opened with a zero USD drawer has no ledger lines for USD: amounts still need two decimals.
  PERFORM api.open_cash_session(t,b,current_setting('test.reg_cl_zero')::uuid,
    '{"MXN":"10.00","USD":"0"}',gen_random_uuid());
  rec := api.cash_reconciliation(t,b);
  IF EXISTS (SELECT FROM jsonb_array_elements(rec) r WHERE r->>'ledger' !~ '^-?[0-9]+[.][0-9]{2}$'
    OR r->>'subledger' !~ '^-?[0-9]+[.][0-9]{2}$' OR r->>'difference' !~ '^-?[0-9]+[.][0-9]{2}$') THEN
    RAISE EXCEPTION 'Reconciliation amounts must have two decimals: %',rec;
  END IF;
  IF jsonb_array_length(rec)<2 OR EXISTS (SELECT FROM jsonb_array_elements(rec) r WHERE (r->>'reconciled')<>'true') THEN
    RAISE EXCEPTION 'Reconciliation is not clean: %',rec;
  END IF;
END;
$$;
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=current_setting('test.tenant')::uuid
      AND action='cash.close_policy')<>1 THEN RAISE EXCEPTION 'Close policy audit missing or duplicated'; END IF;
END;
$$;
-- A drift between subledger and ledger is detected (simulated with a superuser-only tamper, then undone by rollback).
SET CONSTRAINTS ALL IMMEDIATE;
ALTER TABLE finance.journal_lines DISABLE TRIGGER USER;
UPDATE finance.journal_lines SET original_amount=original_amount+1.00,debit=debit+1.00
WHERE id=(SELECT l.id FROM finance.journal_lines l JOIN finance.accounts a ON a.id=l.account_id AND a.code='1100'
  WHERE l.tenant_id=current_setting('test.tenant')::uuid AND l.debit>0 AND l.currency='MXN' LIMIT 1);
ALTER TABLE finance.journal_lines ENABLE TRIGGER USER;
SET CONSTRAINTS ALL DEFERRED;
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(api.cash_reconciliation(current_setting('test.tenant')::uuid,
    current_setting('test.branch')::uuid)) r WHERE (r->>'reconciled')='false' AND r->>'currency'='MXN') THEN
    RAISE EXCEPTION 'Reconciliation did not flag a ledger drift';
  END IF;
END;
$$;
RESET ROLE;
ROLLBACK;

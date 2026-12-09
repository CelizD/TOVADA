-- RD-07.04 cut B: double-entry ledger for cash events (ADR-019, FE-030/031/050, FT-36, FT-43).
-- One transaction, rolled back. Payments and refunds enter as subledger rows (their commands are covered by
-- the payment and refund tests); the triggers must publish the same entries for them.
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
-- Net balance (debit - credit) of one account for one shift and currency, in original currency units.
CREATE FUNCTION pg_temp.net(p_session uuid,p_code text,p_currency text) RETURNS numeric LANGUAGE sql
AS $$ SELECT COALESCE(sum(CASE WHEN l.debit>0 THEN l.original_amount ELSE -l.original_amount END),0)
  FROM finance.journal_lines l JOIN finance.journal_entries e ON (e.tenant_id,e.id)=(l.tenant_id,l.entry_id)
  JOIN finance.accounts a ON (a.tenant_id,a.id)=(l.tenant_id,l.account_id)
  WHERE e.cash_session_id=p_session AND a.code=p_code AND l.currency=p_currency $$;

-- Tenant A (owner a) and tenant B (owner b).
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('07041000-0000-4000-8000-000000000001',
    'Ledger tests A','ledger-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.ta',info->>'tenantId',true),set_config('test.ba',info->>'branchId',true) FROM onboard;
RESET ROLE;
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('07041000-0000-4000-8000-000000000002',
    'Ledger tests B','ledger-b','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tb',info->>'tenantId',true),set_config('test.bb',info->>'branchId',true) FROM onboard;
RESET ROLE;
INSERT INTO sales.cash_registers (tenant_id,branch_id,code)
SELECT current_setting('test.ta')::uuid,current_setting('test.ba')::uuid,c FROM unnest(ARRAY['LG-1','LG-2','LG-3']) c;
INSERT INTO sales.cash_registers (tenant_id,branch_id,code)
SELECT current_setting('test.tb')::uuid,current_setting('test.bb')::uuid,c FROM unnest(ARRAY['LB-1','LB-2']) c;
SELECT set_config('test.reg_' || replace(code,'-','_'),id::text,true) FROM sales.cash_registers
WHERE tenant_id IN (current_setting('test.ta')::uuid,current_setting('test.tb')::uuid);

-- FX rate registration: permission, shapes, idempotency, overlap, audit.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.ta')::uuid;
  b uuid := current_setting('test.ba')::uuid;
  op uuid := gen_random_uuid();
  now_ timestamptz := statement_timestamp();
  stored jsonb;
BEGIN
  stored := api.record_exchange_rate(t,b,'USD','18.5000000000',now_-interval '1 hour',now_+interval '6 days','Tasa del día',op);
  IF stored->>'currency'<>'USD' OR stored->>'rate'<>'18.5000000000' THEN RAISE EXCEPTION 'Rate result %',stored; END IF;
  IF api.record_exchange_rate(t,b,'USD','18.5',now_-interval '1 hour',now_+interval '6 days','Tasa del día',op)
    IS DISTINCT FROM stored THEN RAISE EXCEPTION 'Replay must return the stored rate'; END IF;
  PERFORM pg_temp.expect('PT409','fx_idempotency_conflict',format(
    $q$SELECT api.record_exchange_rate(%L,%L,'USD','19',%L,%L,'Tasa del día',%L)$q$,t,b,now_-interval '1 hour',now_+interval '6 days',op));
  PERFORM pg_temp.expect('PT409','fx_overlap',format(
    $q$SELECT api.record_exchange_rate(%L,%L,'USD','19',%L,%L,'Otra fuente',%L)$q$,t,b,now_-interval '1 hour',now_+interval '6 days',gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','fx_invalid',format($q$SELECT api.record_exchange_rate(%L,%L,'MXN','1',%L,%L,'Tasa del día',%L)$q$,t,b,now_,now_+interval '1 day',gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','fx_invalid',format($q$SELECT api.record_exchange_rate(%L,%L,'USD','0',%L,%L,'Tasa del día',%L)$q$,t,b,now_,now_+interval '1 day',gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','fx_invalid',format($q$SELECT api.record_exchange_rate(%L,%L,'USD','-1',%L,%L,'Tasa del día',%L)$q$,t,b,now_,now_+interval '1 day',gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','fx_invalid',format($q$SELECT api.record_exchange_rate(%L,%L,'USD','18.5',%L,%L,'Tasa del día',%L)$q$,t,b,now_,now_+interval '8 days',gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','fx_invalid',format($q$SELECT api.record_exchange_rate(%L,%L,'USD','18.5',%L,%L,'ab',%L)$q$,t,b,now_,now_+interval '1 day',gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','fx_invalid',format($q$SELECT api.record_exchange_rate(%L,%L,'USD','18.5',%L,%L,'Tasa del día',%L)$q$,t,b,now_,now_-interval '1 day',gen_random_uuid()));
  IF jsonb_array_length(api.current_exchange_rates(t,b))<>1
    OR api.current_exchange_rates(t,b)->0->>'rate'<>'18.5000000000' THEN
    RAISE EXCEPTION 'Current rates wrong: %',api.current_exchange_rates(t,b);
  END IF;
END;
$$;
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=current_setting('test.ta')::uuid
    AND action='finance.fx_rate')<>1 THEN
    RAISE EXCEPTION 'A rate must leave exactly one audit event, replays none';
  END IF;
END;
$$;
-- Foreign tenant user: no permission on tenant A.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect('42501','fx_forbidden',format(
  $q$SELECT api.record_exchange_rate(%L,%L,'USD','18',%L,%L,'Intento ajeno',%L)$q$,
  current_setting('test.ta'),current_setting('test.ba'),statement_timestamp(),statement_timestamp()+interval '1 day',gen_random_uuid()));
SELECT pg_temp.expect('42501','fx_forbidden',format($q$SELECT api.current_exchange_rates(%L,%L)$q$,
  current_setting('test.ta'),current_setting('test.ba')));
RESET ROLE;

-- E2E-04 as ledger entries: MXN 500 + payments 900 - withdrawal 100 - refund 50, count 1240 (-10.00);
-- USD 20 + 5.50, count 25.00 (-0.50) at 18.5.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.ta')::uuid;
  b uuid := current_setting('test.ba')::uuid;
  s uuid;
BEGIN
  s := (api.open_cash_session(t,b,current_setting('test.reg_LG_1')::uuid,
    '{"MXN":"500.00","USD":"20.00"}',gen_random_uuid())->>'sessionId')::uuid;
  PERFORM set_config('test.s1',s::text,true);
  PERFORM api.record_cash_movement(t,b,s,'out','MXN','100.00','Retiro a caja fuerte',1,gen_random_uuid());
  PERFORM api.record_cash_movement(t,b,s,'in','USD','5.50','Cambio en dólares',2,gen_random_uuid());
END;
$$;
RESET ROLE;
DO $$
DECLARE
  t uuid := current_setting('test.ta')::uuid;
  b uuid := current_setting('test.ba')::uuid;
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
SELECT api.close_cash_session(current_setting('test.ta')::uuid,current_setting('test.ba')::uuid,
  current_setting('test.s1')::uuid,
  '[{"currency":"MXN","counted":"1240.00","reason":"Faltante en el conteo"},{"currency":"USD","counted":"25.00","reason":"Faltan 0.50 USD"}]',
  (api.cash_session_state(current_setting('test.ta')::uuid,current_setting('test.ba')::uuid,
    current_setting('test.s1')::uuid)->>'version')::bigint,
  '07041000-0000-4000-8000-000000000010');
RESET ROLE;
DO $$
DECLARE
  s uuid := current_setting('test.s1')::uuid;
BEGIN
  IF (SELECT count(*) FROM finance.journal_entries WHERE cash_session_id=s)<>10
    OR (SELECT count(*) FROM finance.journal_lines l JOIN finance.journal_entries e
        ON (e.tenant_id,e.id)=(l.tenant_id,l.entry_id) WHERE e.cash_session_id=s)<>20 THEN
    RAISE EXCEPTION 'Expected 10 entries and 20 lines for the shift';
  END IF;
  -- Every entry balances in base currency and every line has exactly one positive side.
  IF EXISTS (SELECT FROM finance.journal_lines l GROUP BY l.tenant_id,l.entry_id
    HAVING sum(l.debit)<>sum(l.credit)) THEN
    RAISE EXCEPTION 'An entry is unbalanced';
  END IF;
  -- The drawer is empty after the close and holds exactly what was counted along the way.
  IF pg_temp.net(s,'1100','MXN')<>0 OR pg_temp.net(s,'1100','USD')<>0 THEN
    RAISE EXCEPTION 'The drawer account must be zero after the close';
  END IF;
  IF pg_temp.net(s,'1105','MXN')<>840.00 THEN
    RAISE EXCEPTION 'Safe MXN expected 840.00 (withdrawal 100 + returned 1240 - fund 500) got %',pg_temp.net(s,'1105','MXN');
  END IF;
  IF pg_temp.net(s,'1105','USD')<>(25.00-20.00-5.50) THEN
    RAISE EXCEPTION 'Safe USD wrong: %',pg_temp.net(s,'1105','USD');
  END IF;
  IF pg_temp.net(s,'2120','MXN')<>-850.00 THEN
    RAISE EXCEPTION 'Customer advances expected 850.00 credit got %',pg_temp.net(s,'2120','MXN');
  END IF;
  IF pg_temp.net(s,'6130','MXN')<>10.00 OR pg_temp.net(s,'6130','USD')<>0.50 THEN
    RAISE EXCEPTION 'Cash differences wrong (MXN % USD %)',pg_temp.net(s,'6130','MXN'),pg_temp.net(s,'6130','USD');
  END IF;
  -- Base amounts of the USD fund: 20.00 x 18.5 = 370.00, difference 0.50 x 18.5 = 9.25.
  IF NOT EXISTS (SELECT FROM finance.journal_entries e JOIN finance.journal_lines l ON (l.tenant_id,l.entry_id)=(e.tenant_id,e.id)
    WHERE e.cash_session_id=s AND e.posting_kind='open:USD' AND e.fx_rate=18.5 AND l.debit=370.00)
    OR NOT EXISTS (SELECT FROM finance.journal_entries e JOIN finance.journal_lines l ON (l.tenant_id,l.entry_id)=(e.tenant_id,e.id)
    WHERE e.cash_session_id=s AND e.posting_kind='difference:USD' AND l.debit=9.25) THEN
    RAISE EXCEPTION 'USD base amounts wrong';
  END IF;
  -- Source identity: one entry per fact and posting kind.
  IF EXISTS (SELECT FROM finance.journal_entries GROUP BY tenant_id,source_type,source_id,posting_kind HAVING count(*)>1) THEN
    RAISE EXCEPTION 'Duplicate posting for one source';
  END IF;
  IF (SELECT count(*) FROM finance.accounts WHERE tenant_id=current_setting('test.ta')::uuid)<>31 THEN
    RAISE EXCEPTION 'Default chart of accounts not seeded';
  END IF;
END;
$$;

-- Replays do not post again (FT-36).
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.ta')::uuid;
  b uuid := current_setting('test.ba')::uuid;
  s uuid;
  op uuid := gen_random_uuid();
BEGIN
  s := (api.open_cash_session(t,b,current_setting('test.reg_LG_2')::uuid,'{"MXN":"50.00"}',gen_random_uuid())->>'sessionId')::uuid;
  PERFORM set_config('test.s2',s::text,true);
  PERFORM api.record_cash_movement(t,b,s,'in','MXN','10.00','Fondo adicional',1,op);
  PERFORM api.record_cash_movement(t,b,s,'in','MXN','10.00','Fondo adicional',1,op);
END;
$$;
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM finance.journal_entries WHERE cash_session_id=current_setting('test.s2')::uuid)<>2 THEN
    RAISE EXCEPTION 'A replayed movement must not post twice';
  END IF;
END;
$$;

-- Without a rate in force the operation is refused and nothing is left behind.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect('PT409','ledger_fx_rate_required',format(
  $q$SELECT api.open_cash_session(%L,%L,%L,'{"USD":"10.00"}',gen_random_uuid())$q$,
  current_setting('test.tb'),current_setting('test.bb'),current_setting('test.reg_LB_1')));
RESET ROLE;
DO $$
BEGIN
  IF EXISTS (SELECT FROM sales.cash_sessions WHERE tenant_id=current_setting('test.tb')::uuid) THEN
    RAISE EXCEPTION 'A refused ledger posting must roll the shift back';
  END IF;
END;
$$;
-- An expired rate does not count either.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
SELECT api.record_exchange_rate(current_setting('test.tb')::uuid,current_setting('test.bb')::uuid,'USD','17',
  statement_timestamp()-interval '3 days',statement_timestamp()-interval '1 day','Tasa vencida',gen_random_uuid());
SELECT pg_temp.expect('PT409','ledger_fx_rate_required',format(
  $q$SELECT api.open_cash_session(%L,%L,%L,'{"USD":"10.00"}',gen_random_uuid())$q$,
  current_setting('test.tb'),current_setting('test.bb'),current_setting('test.reg_LB_1')));
-- A zero USD fund needs no rate and posts nothing for that currency.
DO $$
DECLARE
  s uuid;
BEGIN
  s := (api.open_cash_session(current_setting('test.tb')::uuid,current_setting('test.bb')::uuid,
    current_setting('test.reg_LB_1')::uuid,'{"MXN":"10.00","USD":"0"}',gen_random_uuid())->>'sessionId')::uuid;
  PERFORM set_config('test.sb',s::text,true);
END;
$$;
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM finance.journal_entries WHERE cash_session_id=current_setting('test.sb')::uuid)<>1 THEN
    RAISE EXCEPTION 'Only the MXN fund may be posted';
  END IF;
END;
$$;

-- A closed accounting period refuses new cash facts; correction is a compensating entry elsewhere (FE-032).
INSERT INTO finance.accounting_periods (tenant_id,period_start,period_end,status)
VALUES (current_setting('test.tb')::uuid,current_date-30,current_date+30,'closed');
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect('PT409','ledger_period_closed',format(
  $q$SELECT api.record_cash_movement(%L,%L,%L,'in','MXN','1.00','Movimiento en periodo cerrado',1,%L)$q$,
  current_setting('test.tb'),current_setting('test.bb'),current_setting('test.sb'),gen_random_uuid()));
RESET ROLE;
DO $$
BEGIN
  IF EXISTS (SELECT FROM sales.cash_movements WHERE cash_session_id=current_setting('test.sb')::uuid) THEN
    RAISE EXCEPTION 'The movement must roll back with its refused entry';
  END IF;
END;
$$;

-- Immutability and balance guards.
SELECT pg_temp.expect('42501','ledger_records_immutable','UPDATE finance.journal_entries SET status=status');
SELECT pg_temp.expect('42501','ledger_records_immutable','DELETE FROM finance.journal_entries');
SELECT pg_temp.expect('42501','ledger_records_immutable','UPDATE finance.journal_lines SET debit=debit');
SELECT pg_temp.expect('42501','ledger_records_immutable','DELETE FROM finance.journal_lines');
SELECT pg_temp.expect('42501','ledger_records_immutable','UPDATE finance.exchange_rates SET rate=rate');
SELECT pg_temp.expect('42501','ledger_records_immutable','DELETE FROM finance.accounts');
SELECT pg_temp.expect('23514',NULL,format($q$INSERT INTO finance.journal_lines (tenant_id,entry_id,line_no,account_id,currency,
  original_amount,fx_rate,debit,credit) SELECT l.tenant_id,l.entry_id,9,l.account_id,'MXN',1.00,1,1.00,1.00
  FROM finance.journal_lines l LIMIT 1$q$));
SET CONSTRAINTS finance.journal_lines_balanced IMMEDIATE;
SELECT pg_temp.expect('23514','ledger_entry_unbalanced',format($q$INSERT INTO finance.journal_lines (tenant_id,entry_id,line_no,
  account_id,currency,original_amount,fx_rate,debit,credit) SELECT e.tenant_id,e.id,9,a.id,'MXN',1.00,1,1.00,0
  FROM finance.journal_entries e JOIN finance.accounts a ON a.tenant_id=e.tenant_id AND a.code='1100'
  WHERE e.cash_session_id=%L LIMIT 1$q$,current_setting('test.s2')));
SET CONSTRAINTS finance.journal_lines_balanced DEFERRED;

-- Reads: finance.read inside the tenant, nothing across tenants, no client writes.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  IF (SELECT count(*) FROM finance.journal_entries WHERE cash_session_id=current_setting('test.s1')::uuid)<>10
    OR (SELECT count(*) FROM finance.journal_lines WHERE tenant_id=current_setting('test.ta')::uuid)=0
    OR (SELECT count(*) FROM finance.accounts WHERE tenant_id=current_setting('test.ta')::uuid)<>31 THEN
    RAISE EXCEPTION 'The owner must read the ledger of the own tenant';
  END IF;
  IF EXISTS (SELECT FROM finance.journal_entries WHERE tenant_id=current_setting('test.tb')::uuid) THEN
    RAISE EXCEPTION 'Tenant A reads tenant B ledger';
  END IF;
  PERFORM pg_temp.expect('42501',NULL,'INSERT INTO finance.journal_entries (tenant_id) VALUES (gen_random_uuid())');
  PERFORM pg_temp.expect('42501',NULL,'SELECT 1 FROM finance.exchange_rates LIMIT 1');
END;
$$;
RESET ROLE;
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  IF EXISTS (SELECT FROM finance.journal_entries WHERE tenant_id=current_setting('test.ta')::uuid)
    OR EXISTS (SELECT FROM finance.journal_lines l WHERE l.tenant_id=current_setting('test.ta')::uuid)
    OR EXISTS (SELECT FROM finance.accounts WHERE tenant_id=current_setting('test.ta')::uuid) THEN
    RAISE EXCEPTION 'Tenant B reads tenant A ledger';
  END IF;
END;
$$;
RESET ROLE;

-- Privileges and ownership: internal functions are not callable by clients.
DO $$
DECLARE
  internal text[] := ARRAY['finance.post_cash_entry(uuid,uuid,uuid,text,uuid,text,text,numeric,text,text)',
    'finance.post_cash_opening()','finance.post_cash_movement()','finance.post_cash_closure()',
    'finance.ensure_default_accounts(uuid)','finance.check_entry_balance()'];
  exposed text[] := ARRAY['api.record_exchange_rate(uuid,uuid,text,text,timestamptz,timestamptz,text,uuid)',
    'api.current_exchange_rates(uuid,uuid)','finance.record_exchange_rate(uuid,uuid,text,text,timestamptz,timestamptz,text,uuid)',
    'finance.current_exchange_rates(uuid,uuid)'];
  f text;
  r text;
BEGIN
  FOREACH f IN ARRAY internal LOOP
    FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
      IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION '% must not be executable by %',f,r; END IF;
    END LOOP;
    IF pg_get_userbyid((SELECT proowner FROM pg_proc WHERE oid=f::regprocedure))<>'tavora_ledger_writer' THEN
      RAISE EXCEPTION '% must be owned by tavora_ledger_writer',f;
    END IF;
  END LOOP;
  FOREACH f IN ARRAY exposed LOOP
    IF has_function_privilege('anon',f,'EXECUTE') OR has_function_privilege('service_role',f,'EXECUTE')
      OR NOT has_function_privilege('authenticated',f,'EXECUTE') THEN
      RAISE EXCEPTION 'Wrong execute privileges for %',f;
    END IF;
  END LOOP;
  IF has_table_privilege('anon','finance.journal_lines','SELECT') OR has_table_privilege('authenticated','finance.journal_lines','INSERT')
    OR has_table_privilege('authenticated','finance.exchange_rates','SELECT')
    OR has_table_privilege('service_role','finance.journal_entries','SELECT') THEN
    RAISE EXCEPTION 'Ledger tables must stay closed to clients';
  END IF;
END;
$$;
ROLLBACK;

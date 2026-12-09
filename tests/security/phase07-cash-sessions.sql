BEGIN;
SET LOCAL request.jwt.claims = :'catalog_claims_a';
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('07010000-0000-4000-8000-000000000001',
    'Cash fixture A','cash-fixture-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.cash_tenant',info->>'tenantId',true),
  set_config('test.cash_branch',info->>'branchId',true) FROM onboard;
-- ADR-019: a USD movement needs the manual rate in force (registered through the real path).
SELECT api.record_exchange_rate(current_setting('test.cash_tenant')::uuid,current_setting('test.cash_branch')::uuid,'USD',
  '18.5000000000',statement_timestamp()-interval '1 hour',statement_timestamp()+interval '6 days',
  'Prueba sintética',gen_random_uuid());
RESET ROLE;
WITH register AS (
  INSERT INTO sales.cash_registers (tenant_id,branch_id,code)
  VALUES (current_setting('test.cash_tenant')::uuid,current_setting('test.cash_branch')::uuid,'POS-01')
  RETURNING id
)
SELECT set_config('test.cash_register',id::text,true) FROM register;

SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.cash_tenant')::uuid;
  b uuid := current_setting('test.cash_branch')::uuid;
  r uuid := current_setting('test.cash_register')::uuid;
  open_op uuid := '07010000-0000-4000-8000-000000000002';
  in_op uuid := '07010000-0000-4000-8000-000000000003';
  out_op uuid := '07010000-0000-4000-8000-000000000004';
  usd_op uuid := '07010000-0000-4000-8000-000000000005';
  receipt jsonb;
  entered jsonb;
  session_id uuid;
  state jsonb;
BEGIN
  receipt := api.open_cash_session(t,b,r,'{"MXN":"100.00","USD":"0"}',open_op);
  session_id := (receipt->>'sessionId')::uuid;
  PERFORM set_config('test.cash_session',session_id::text,true);
  IF receipt->>'version' IS DISTINCT FROM '1'
    OR api.open_cash_session(t,b,r,'{"USD":"0.00","MXN":"100"}',open_op) IS DISTINCT FROM receipt THEN
    RAISE EXCEPTION 'Opening did not return or replay its original shift';
  END IF;

  BEGIN
    PERFORM api.open_cash_session(t,b,r,'{"MXN":"101.00","USD":"0"}',open_op);
    RAISE EXCEPTION 'Opening accepted different content under the same operation';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'cash_idempotency_conflict' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM api.open_cash_session(t,b,r,'{"MXN":"100"}',gen_random_uuid());
    RAISE EXCEPTION 'There are two active shifts for one register';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'cash_register_already_open' THEN RAISE; END IF;
  END;
  entered := api.record_cash_movement(t,b,session_id,'in','MXN','12.10','Cambio adicional',1,in_op);
  IF entered->>'version' IS DISTINCT FROM '2'
    OR api.record_cash_movement(t,b,session_id,'in','MXN','12.1',' Cambio adicional ',1,in_op) IS DISTINCT FROM entered THEN
    RAISE EXCEPTION 'Cash movement did not return or replay its original receipt';
  END IF;
  BEGIN
    PERFORM api.record_cash_movement(t,b,session_id,'out','MXN','1','Caja fuerte',1,gen_random_uuid());
    RAISE EXCEPTION 'A stale version accepted a cash movement';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'cash_version_conflict' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM api.record_cash_movement(t,b,session_id,'out','USD','1','Caja fuerte',2,gen_random_uuid());
    RAISE EXCEPTION 'MXN was counted for a USD withdrawal';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'cash_insufficient_funds' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM api.record_cash_movement(t,b,session_id,'in','MXN','0.001','Cambio adicional',2,gen_random_uuid());
    RAISE EXCEPTION 'Cash rounded a fraction of a cent';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  PERFORM api.record_cash_movement(t,b,session_id,'out','MXN','10.05','Caja fuerte',2,out_op);
  PERFORM api.record_cash_movement(t,b,session_id,'in','USD','5.50','Cambio adicional',3,usd_op);
  state := api.cash_session_state(t,b,session_id);
  IF state->>'version' IS DISTINCT FROM '4'
    OR state->'balances' IS DISTINCT FROM '[
      {"currency":"MXN","opening":"100.00","available":"102.05"},
      {"currency":"USD","opening":"0.00","available":"5.50"}
    ]'::jsonb THEN
    RAISE EXCEPTION 'Cash balances did not reconcile per currency';
  END IF;

  BEGIN
    DELETE FROM sales.cash_movements WHERE cash_session_id=session_id;
    RAISE EXCEPTION 'A normal session user could delete movements';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
RESET ROLE;
SET LOCAL request.jwt.claims = :'catalog_claims_b';
SET LOCAL ROLE authenticated;
SELECT api.onboard_company('07010000-0000-4000-8000-000000000006',
  'Cash fixture B','cash-fixture-b','Playas','MXN','America/Tijuana','04:00');
DO $$
DECLARE
  t uuid := current_setting('test.cash_tenant')::uuid;
  b uuid := current_setting('test.cash_branch')::uuid;
  s uuid := current_setting('test.cash_session')::uuid;
BEGIN
  IF api.cash_session_state(t,b,s) IS NOT NULL THEN
    RAISE EXCEPTION 'A foreign company could read a cash shift';
  END IF;
  BEGIN
    PERFORM api.record_cash_movement(t,b,s,'in','MXN','1','Cambio adicional',4,gen_random_uuid());
    RAISE EXCEPTION 'A foreign company could record a cash movement';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
RESET ROLE;
DO $$
DECLARE
  t uuid := current_setting('test.cash_tenant')::uuid;
  s uuid := current_setting('test.cash_session')::uuid;
BEGIN
  IF (SELECT count(*) FROM sales.cash_sessions WHERE tenant_id=t AND status='open')<>1
    OR (SELECT count(*) FROM sales.cash_movements WHERE tenant_id=t AND cash_session_id=s)<>3
    OR (SELECT count(*) FROM sales.cash_operation_receipts WHERE tenant_id=t AND cash_session_id=s)<>4
    OR (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=t AND aggregate_id=s AND event_type='cash.opened')<>1
    OR (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=t AND aggregate_id=s AND event_type='cash.movement_recorded')<>3 THEN
    RAISE EXCEPTION 'Cash retries or rejected requests left incorrect effects';
  END IF;
END;
$$;
ROLLBACK;

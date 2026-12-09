-- RD-07.04 cut A2: shift overview read model for the POS panel. One transaction, rolled back.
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
  SELECT api.onboard_company('07040000-0000-4000-8000-0000000000a1',
    'Shift overview tests','shift-overview-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;
-- ADR-019: a USD movement needs the manual rate in force (registered through the real path).
SELECT api.record_exchange_rate(current_setting('test.tenant')::uuid,current_setting('test.branch')::uuid,'USD',
  '18.5000000000',statement_timestamp()-interval '1 hour',statement_timestamp()+interval '6 days',
  'Prueba sintética',gen_random_uuid());
RESET ROLE;
INSERT INTO sales.cash_registers (tenant_id,branch_id,code)
SELECT current_setting('test.tenant')::uuid,current_setting('test.branch')::uuid,c FROM unnest(ARRAY['SO-1','SO-2']) c;
INSERT INTO sales.cash_registers (tenant_id,branch_id,code,status)
VALUES (current_setting('test.tenant')::uuid,current_setting('test.branch')::uuid,'SO-OFF','archived');
SELECT set_config('test.reg_so1',id::text,true) FROM sales.cash_registers WHERE code='SO-1'
  AND tenant_id=current_setting('test.tenant')::uuid;

SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  v jsonb;
  s uuid;
BEGIN
  v := api.cash_shift_overview(t,b);
  IF v->>'canOpen'<>'true' OR v->>'canClose'<>'true' OR jsonb_array_length(v->'registers')<>2
    OR EXISTS (SELECT FROM jsonb_array_elements(v->'registers') r WHERE r->>'code'='SO-OFF' OR jsonb_typeof(r->'session')<>'null') THEN
    RAISE EXCEPTION 'Overview before opening is wrong: %',v;
  END IF;
  s := (api.open_cash_session(t,b,current_setting('test.reg_so1')::uuid,
    '{"MXN":"500.00","USD":"20.00"}',gen_random_uuid())->>'sessionId')::uuid;
  PERFORM api.record_cash_movement(t,b,s,'out','MXN','100.00','Retiro a caja fuerte',1,gen_random_uuid());
  v := api.cash_shift_overview(t,b);
  IF jsonb_array_length(v->'registers')<>2
    OR NOT EXISTS (SELECT FROM jsonb_array_elements(v->'registers') r
      WHERE r->>'code'='SO-1' AND r#>>'{session,sessionId}'=s::text AND r#>>'{session,version}'='2'
        AND r#>'{session,balances}'='[{"currency":"MXN","opening":"500.00","available":"400.00"},
          {"currency":"USD","opening":"20.00","available":"20.00"}]'::jsonb)
    OR NOT EXISTS (SELECT FROM jsonb_array_elements(v->'registers') r
      WHERE r->>'code'='SO-2' AND jsonb_typeof(r->'session')='null') THEN
    RAISE EXCEPTION 'Overview with an open shift is wrong: %',v;
  END IF;
  PERFORM api.close_cash_session(t,b,s,'[{"currency":"MXN","counted":"400.00"},{"currency":"USD","counted":"20.00"}]'::jsonb,
    2,gen_random_uuid());
  v := api.cash_shift_overview(t,b);
  IF EXISTS (SELECT FROM jsonb_array_elements(v->'registers') r WHERE r->>'code'='SO-1'
    AND jsonb_typeof(r->'session')<>'null') THEN
    RAISE EXCEPTION 'A closed shift must not be reported as open: %',v;
  END IF;
END;
$$;
RESET ROLE;

-- Another tenant's user is refused; anon and service_role cannot execute the functions.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect('42501','cash_shift_forbidden',
  format('SELECT api.cash_shift_overview(%L,%L)',current_setting('test.tenant'),current_setting('test.branch')));
RESET ROLE;
DO $$
BEGIN
  IF has_function_privilege('anon','api.cash_shift_overview(uuid,uuid)','EXECUTE')
    OR has_function_privilege('service_role','api.cash_shift_overview(uuid,uuid)','EXECUTE')
    OR has_function_privilege('anon','sales.cash_shift_overview(uuid,uuid)','EXECUTE')
    OR has_function_privilege('service_role','sales.cash_shift_overview(uuid,uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'Shift overview must not be executable by anon or service_role';
  END IF;
  IF pg_get_userbyid((SELECT proowner FROM pg_proc WHERE oid='sales.cash_shift_overview(uuid,uuid)'::regprocedure))
    <>'tavora_cash_writer' THEN
    RAISE EXCEPTION 'Shift overview must be owned by tavora_cash_writer';
  END IF;
END;
$$;
ROLLBACK;

-- RD-07.03 cut 1: cash refunds. Requester = claims A (owner), approver/executor = claims B once
-- it is made a member. AAL2 is simulated through the token claim; real TOTP step-up is covered by
-- the phase 03 MFA checks. Everything runs in one transaction that is rolled back.
BEGIN;
SELECT set_config('test.claims_a',:'catalog_claims_a',true),
  set_config('test.claims_a2',((:'catalog_claims_a')::jsonb || '{"aal":"aal2"}'::jsonb)::text,true),
  set_config('test.claims_b',:'catalog_claims_b',true),
  set_config('test.claims_b2',((:'catalog_claims_b')::jsonb || '{"aal":"aal2"}'::jsonb)::text,true);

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
  SELECT api.onboard_company('07030000-0000-4000-8000-000000000001',
    'Cash refund tests','cash-refund-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;
-- ADR-019: a USD movement needs the manual rate in force (registered through the real path).
SELECT api.record_exchange_rate(current_setting('test.tenant')::uuid,current_setting('test.branch')::uuid,'USD',
  '18.5000000000',statement_timestamp()-interval '1 hour',statement_timestamp()+interval '6 days',
  'Prueba sintética',gen_random_uuid());

DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  category uuid;
  rule uuid;
  product uuid;
  variant uuid;
  at_now timestamptz := statement_timestamp();
  line jsonb;
BEGIN
  category := api.create_catalog_item(t,'categories','POS Stock');
  PERFORM api.change_catalog_lifecycle(t,'categories',category,1,'activate');
  rule := api.create_publication_tax_rule(t,'STOCK-DEMO','Regla sintética','Solo pruebas','transfer','0.16',false);

  product := api.create_catalog_item(t,'products','Agua',category,'AGUA','stocked');
  variant := api.create_catalog_item(t,'variants','Botella',product,'AGUA-B');
  PERFORM api.schedule_variant_revision(t,variant,NULL,1,at_now,'MXN','20.00');
  PERFORM api.schedule_variant_revision(t,variant,b,2,at_now,p_channel=>'pos',p_enabled=>true);
  PERFORM api.publish_variant(t,b,variant,3,rule,'pos');
  PERFORM set_config('test.water',variant::text,true);
  line := jsonb_build_object('id',gen_random_uuid(),'variantId',variant,'quantity','3','modifierIds','[]'::jsonb);
  PERFORM set_config('test.o1',api.save_order_draft(t,b,gen_random_uuid(),jsonb_build_array(line))::text,true);
  line := jsonb_build_object('id',gen_random_uuid(),'variantId',variant,'quantity','3','modifierIds','[]'::jsonb);
  PERFORM set_config('test.o2',api.save_order_draft(t,b,gen_random_uuid(),jsonb_build_array(line))::text,true);

  product := api.create_catalog_item(t,'products','Sal',category,'SAL','stocked');
  variant := api.create_catalog_item(t,'variants','Bolsa',product,'SAL-B');
  PERFORM api.schedule_variant_revision(t,variant,NULL,1,at_now,'MXN','3.33');
  PERFORM api.schedule_variant_revision(t,variant,b,2,at_now,p_channel=>'pos',p_enabled=>true);
  PERFORM api.publish_variant(t,b,variant,3,rule,'pos');
  PERFORM set_config('test.salt',variant::text,true);
  line := jsonb_build_object('id',gen_random_uuid(),'variantId',variant,'quantity','3','modifierIds','[]'::jsonb);
  PERFORM set_config('test.o3',api.save_order_draft(t,b,gen_random_uuid(),jsonb_build_array(line))::text,true);
END;
$$;
RESET ROLE;

DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  warehouse uuid;
  item uuid;
  balance uuid;
  sku text;
BEGIN
  INSERT INTO inventory.warehouses (tenant_id,branch_id,code,name,kind,status)
  VALUES (t,b,'POS','Almacén sintético','sale','active') RETURNING id INTO warehouse;
  FOREACH sku IN ARRAY ARRAY['AGUA-B','SAL-B'] LOOP
    INSERT INTO inventory.stock_items (tenant_id,sku,name,base_unit_id,kind,status)
    SELECT t,sku,sku,id,'resale','active' FROM inventory.units WHERE code='EA' RETURNING id INTO item;
    INSERT INTO inventory.stock_balances (tenant_id,branch_id,warehouse_id,stock_item_id,qty,quarantined)
    VALUES (t,b,warehouse,item,20,0) RETURNING id INTO balance;
    INSERT INTO inventory.pos_stock_sources (tenant_id,branch_id,variant_id,balance_id)
    VALUES (t,b,CASE sku WHEN 'AGUA-B' THEN current_setting('test.water')::uuid
      ELSE current_setting('test.salt')::uuid END,balance);
  END LOOP;
  INSERT INTO sales.cash_registers (tenant_id,branch_id,code) VALUES (t,b,'REF-01'),(t,b,'REF-02'),(t,b,'REF-03');
  PERFORM set_config('test.reg1',(SELECT id::text FROM sales.cash_registers WHERE tenant_id=t AND code='REF-01'),true);
  PERFORM set_config('test.reg2',(SELECT id::text FROM sales.cash_registers WHERE tenant_id=t AND code='REF-02'),true);
  PERFORM set_config('test.reg3',(SELECT id::text FROM sales.cash_registers WHERE tenant_id=t AND code='REF-03'),true);
END;
$$;

-- Confirm, open shifts and capture the payments that will be refunded.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  s1 uuid;
  s2 uuid;
  s3 uuid;
  r jsonb;
BEGIN
  PERFORM api.confirm_pos_order(t,b,current_setting('test.o1')::uuid,1,gen_random_uuid());
  PERFORM api.confirm_pos_order(t,b,current_setting('test.o2')::uuid,1,gen_random_uuid());
  PERFORM api.confirm_pos_order(t,b,current_setting('test.o3')::uuid,1,gen_random_uuid());
  s1 := (api.open_cash_session(t,b,current_setting('test.reg1')::uuid,'{"MXN":"100.00","USD":"0"}',gen_random_uuid())->>'sessionId')::uuid;
  s2 := (api.open_cash_session(t,b,current_setting('test.reg2')::uuid,'{"MXN":"1.00","USD":"0"}',gen_random_uuid())->>'sessionId')::uuid;
  s3 := (api.open_cash_session(t,b,current_setting('test.reg3')::uuid,'{"USD":"5.00"}',gen_random_uuid())->>'sessionId')::uuid;
  PERFORM set_config('test.s1',s1::text,true);
  PERFORM set_config('test.s2',s2::text,true);
  PERFORM set_config('test.s3',s3::text,true);
  r := api.capture_cash_payment(t,b,current_setting('test.o1')::uuid,s1,'MXN','40.00','40.00',gen_random_uuid());
  PERFORM set_config('test.p1',r->>'paymentId',true);
  r := api.capture_cash_payment(t,b,current_setting('test.o1')::uuid,s1,'MXN','29.60','29.60',gen_random_uuid());
  PERFORM set_config('test.p2',r->>'paymentId',true);
  r := api.capture_cash_payment(t,b,current_setting('test.o2')::uuid,s1,'MXN','100.00','69.60',gen_random_uuid());
  PERFORM set_config('test.p3',r->>'paymentId',true);
  r := api.capture_cash_payment(t,b,current_setting('test.o3')::uuid,s1,'MXN','11.59','11.59',gen_random_uuid());
  PERFORM set_config('test.p4',r->>'paymentId',true);
END;
$$;
RESET ROLE;
SELECT set_config('test.o2line',(SELECT line_id::text FROM sales.order_lines WHERE order_id=current_setting('test.o2')::uuid),true),
  set_config('test.o3line',(SELECT line_id::text FROM sales.order_lines WHERE order_id=current_setting('test.o3')::uuid),true);

-- A user without membership cannot touch refunds (cross-tenant isolation).
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  p1 uuid := current_setting('test.p1')::uuid;
BEGIN
  PERFORM pg_temp.expect('42501','refund_forbidden',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'5.00','Motivo de prueba',NULL,%L)$q$,t,b,p1,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','refund_forbidden',format(
    $q$SELECT api.cash_payment_refund_state(%L,%L,%L)$q$,t,b,p1));
  PERFORM pg_temp.expect('42501','refund_forbidden',format(
    $q$SELECT api.cash_refund_detail(%L,%L,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','refund_forbidden',format(
    $q$SELECT api.cancel_cash_refund(%L,%L,%L,1,%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM sales.refunds');
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM sales.refund_lines');
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM sales.refund_operation_receipts');
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM sales.refund_policies');
END;
$$;
RESET ROLE;

-- B becomes the approver/executor of the tenant (separate person from the requester).
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b_user uuid := (current_setting('test.claims_b')::jsonb->>'sub')::uuid;
  membership uuid;
  role_id uuid;
BEGIN
  INSERT INTO core.memberships (tenant_id,user_id,status) VALUES (t,b_user,'active') RETURNING id INTO membership;
  INSERT INTO core.roles (tenant_id,code,name,scope,status) VALUES (t,'refund_approver','Aprobador','tenant','active')
  RETURNING id INTO role_id;
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
  SELECT t,role_id,id FROM core.permissions WHERE code IN ('refunds.approve','refunds.execute');
  INSERT INTO core.branch_memberships (tenant_id,membership_id,branch_id)
  VALUES (t,membership,current_setting('test.branch')::uuid);
  INSERT INTO core.membership_roles (tenant_id,membership_id,role_id) VALUES (t,membership,role_id);
  PERFORM set_config('test.member_b',membership::text,true);
  PERFORM set_config('test.member_a',(SELECT m.id::text FROM core.memberships m
    WHERE m.tenant_id=t AND m.user_id=(current_setting('test.claims_a')::jsonb->>'sub')::uuid),true);
END;
$$;

-- Input validation, refundable maximum, reservations and idempotency (amount-only refunds on P1 = 40.00).
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  p1 uuid := current_setting('test.p1')::uuid;
  k1 uuid := '07030000-0000-4000-8000-000000000011';
  r1 jsonb;
  r2 jsonb;
  r3 jsonb;
  state jsonb;
BEGIN
  PERFORM pg_temp.expect('PT422','refund_invalid',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'10.001','Motivo de prueba',NULL,%L)$q$,t,b,p1,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','refund_invalid',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'0.00','Motivo de prueba',NULL,%L)$q$,t,b,p1,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','refund_invalid',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'-5','Motivo de prueba',NULL,%L)$q$,t,b,p1,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','refund_invalid',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'5.00','ab',NULL,%L)$q$,t,b,p1,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','refund_invalid',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'5.00','Motivo de prueba','{"a":1}'::jsonb,%L)$q$,t,b,p1,gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','refund_payment_not_found',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'5.00','Motivo de prueba',NULL,%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  -- P1 captured 40.00: 40.01 is beyond the refundable maximum.
  PERFORM pg_temp.expect('PT422','refund_limit_exceeded',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'40.01','Motivo de prueba',NULL,%L)$q$,t,b,p1,gen_random_uuid()));

  r1 := api.request_cash_refund(t,b,p1,'15.00','Producto en mal estado',NULL,k1);
  IF r1->>'status' IS DISTINCT FROM 'requested' OR r1->>'version' IS DISTINCT FROM '1'
    OR r1->>'refundableRemaining' IS DISTINCT FROM '25.00' OR (r1->>'approvalRequired')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Reservation miscalculated: %',r1;
  END IF;
  FOR attempt IN 1..20 LOOP
    IF api.request_cash_refund(t,b,p1,'15.00','Producto en mal estado',NULL,k1) IS DISTINCT FROM r1 THEN
      RAISE EXCEPTION 'Replay changed the receipt';
    END IF;
  END LOOP;
  PERFORM pg_temp.expect('PT409','refund_key_conflict',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'15.01','Producto en mal estado',NULL,%L)$q$,t,b,p1,k1));
  PERFORM pg_temp.expect('PT409','refund_key_conflict',format(
    $q$SELECT api.cancel_cash_refund(%L,%L,%L,1,%L)$q$,t,b,r1->>'refundId',k1));
  r2 := api.request_cash_refund(t,b,p1,'10.00','Cobro duplicado',NULL,gen_random_uuid());
  IF r2->>'refundableRemaining' IS DISTINCT FROM '15.00' THEN RAISE EXCEPTION 'Second reservation: %',r2; END IF;
  PERFORM pg_temp.expect('PT422','refund_limit_exceeded',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'15.01','Motivo de prueba',NULL,%L)$q$,t,b,p1,gen_random_uuid()));
  r3 := api.request_cash_refund(t,b,p1,'15.00','Cliente se retiró',NULL,gen_random_uuid());
  IF r3->>'refundableRemaining' IS DISTINCT FROM '0.00' THEN RAISE EXCEPTION 'Third reservation: %',r3; END IF;
  PERFORM pg_temp.expect('PT422','refund_limit_exceeded',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'0.01','Motivo de prueba',NULL,%L)$q$,t,b,p1,gen_random_uuid()));
  state := api.cash_payment_refund_state(t,b,p1);
  IF state->>'reserved' IS DISTINCT FROM '40.00' OR state->>'refunded' IS DISTINCT FROM '0.00'
    OR state->>'paymentStatus' IS DISTINCT FROM 'captured' OR state->>'refundableRemaining' IS DISTINCT FROM '0.00' THEN
    RAISE EXCEPTION 'Payment state wrong: %',state;
  END IF;
  PERFORM set_config('test.r1',r1->>'refundId',true);
  PERFORM set_config('test.r2',r2->>'refundId',true);
  PERFORM set_config('test.r3',r3->>'refundId',true);
END;
$$;
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM sales.refunds WHERE payment_id=current_setting('test.p1')::uuid)<>3
    OR (SELECT count(*) FROM sales.refund_operation_receipts WHERE command='request')<>3 THEN
    RAISE EXCEPTION 'Replays or rejected requests left extra effects';
  END IF;
END;
$$;

-- Approval: segregation of duties, MFA step-up, versions and release of reservations.
SELECT pg_temp.act('a2');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
BEGIN
  -- The requester holds refunds.approve through the owner role and AAL2, but not for their own request.
  PERFORM pg_temp.expect('42501','refund_self_approval',format(
    $q$SELECT api.decide_cash_refund(%L,%L,%L,1,'approve',NULL,%L)$q$,t,b,current_setting('test.r1'),gen_random_uuid()));
END;
$$;
SELECT pg_temp.act('b');
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
BEGIN
  -- AAL1 token: refunds.approve is a step-up permission.
  PERFORM pg_temp.expect('42501','refund_forbidden',format(
    $q$SELECT api.decide_cash_refund(%L,%L,%L,1,'approve',NULL,%L)$q$,t,b,current_setting('test.r1'),gen_random_uuid()));
  -- The approver holds no request permission.
  PERFORM pg_temp.expect('42501','refund_forbidden',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'1.00','Motivo de prueba',NULL,%L)$q$,t,b,current_setting('test.p2'),gen_random_uuid()));
END;
$$;
SELECT pg_temp.act('b2');
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  k uuid := '07030000-0000-4000-8000-000000000021';
  approved jsonb;
  rejected jsonb;
  state jsonb;
BEGIN
  PERFORM pg_temp.expect('PT422','refund_invalid',format(
    $q$SELECT api.decide_cash_refund(%L,%L,%L,1,'reject',NULL,%L)$q$,t,b,current_setting('test.r2'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','refund_version_conflict',format(
    $q$SELECT api.decide_cash_refund(%L,%L,%L,7,'approve',NULL,%L)$q$,t,b,current_setting('test.r1'),gen_random_uuid()));
  approved := api.decide_cash_refund(t,b,current_setting('test.r1')::uuid,1,'approve',NULL,k);
  IF approved->>'status' IS DISTINCT FROM 'approved' OR approved->>'version' IS DISTINCT FROM '2' THEN
    RAISE EXCEPTION 'Approval wrong: %',approved;
  END IF;
  FOR attempt IN 1..10 LOOP
    IF api.decide_cash_refund(t,b,current_setting('test.r1')::uuid,1,'approve',NULL,k) IS DISTINCT FROM approved THEN
      RAISE EXCEPTION 'Approval replay changed the result';
    END IF;
  END LOOP;
  PERFORM pg_temp.expect('PT409','refund_key_conflict',format(
    $q$SELECT api.decide_cash_refund(%L,%L,%L,1,'reject','Cambio de decisión',%L)$q$,t,b,current_setting('test.r1'),k));
  PERFORM pg_temp.expect('PT409','refund_invalid_state',format(
    $q$SELECT api.decide_cash_refund(%L,%L,%L,2,'approve',NULL,%L)$q$,t,b,current_setting('test.r1'),gen_random_uuid()));
  -- Rejecting releases the reservation immediately.
  rejected := api.decide_cash_refund(t,b,current_setting('test.r2')::uuid,1,'reject','No procede el reembolso',gen_random_uuid());
  IF rejected->>'status' IS DISTINCT FROM 'rejected' THEN RAISE EXCEPTION 'Rejection wrong: %',rejected; END IF;
  state := api.cash_payment_refund_state(t,b,current_setting('test.p1')::uuid);
  IF state->>'reserved' IS DISTINCT FROM '30.00' OR state->>'refundableRemaining' IS DISTINCT FROM '10.00' THEN
    RAISE EXCEPTION 'Rejected refund still reserved: %',state;
  END IF;
  PERFORM pg_temp.expect('PT409','refund_invalid_state',format(
    $q$SELECT api.decide_cash_refund(%L,%L,%L,2,'approve',NULL,%L)$q$,t,b,current_setting('test.r2'),gen_random_uuid()));
END;
$$;

-- Cancel: the requester releases a reservation.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  cancelled jsonb;
BEGIN
  cancelled := api.cancel_cash_refund(t,b,current_setting('test.r3')::uuid,1,gen_random_uuid());
  IF cancelled->>'status' IS DISTINCT FROM 'cancelled' OR cancelled->>'version' IS DISTINCT FROM '2' THEN
    RAISE EXCEPTION 'Cancel wrong: %',cancelled;
  END IF;
  IF (api.cash_payment_refund_state(t,b,current_setting('test.p1')::uuid))->>'refundableRemaining' IS DISTINCT FROM '25.00' THEN
    RAISE EXCEPTION 'Cancelled refund still reserved';
  END IF;
  PERFORM pg_temp.expect('PT409','refund_invalid_state',format(
    $q$SELECT api.cancel_cash_refund(%L,%L,%L,2,%L)$q$,t,b,current_setting('test.r3'),gen_random_uuid()));
END;
$$;

-- Execution: signed cash movement, shift balance, outbox, replay and failure modes.
SELECT pg_temp.act('b2');
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  s1 uuid := current_setting('test.s1')::uuid;
  k uuid := '07030000-0000-4000-8000-000000000031';
  done jsonb;
  state jsonb;
  detail jsonb;
BEGIN
  PERFORM pg_temp.expect('PT409','refund_invalid_state',format(
    $q$SELECT api.execute_cash_refund(%L,%L,%L,%L,2,%L)$q$,t,b,current_setting('test.r3'),s1,gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','refund_version_conflict',format(
    $q$SELECT api.execute_cash_refund(%L,%L,%L,%L,1,%L)$q$,t,b,current_setting('test.r1'),s1,gen_random_uuid()));
  -- Shift 2 holds only MXN 1.00; shift 3 has no MXN balance.
  PERFORM pg_temp.expect('PT409','cash_insufficient_funds',format(
    $q$SELECT api.execute_cash_refund(%L,%L,%L,%L,2,%L)$q$,t,b,current_setting('test.r1'),current_setting('test.s2'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','cash_currency_not_open',format(
    $q$SELECT api.execute_cash_refund(%L,%L,%L,%L,2,%L)$q$,t,b,current_setting('test.r1'),current_setting('test.s3'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','cash_session_not_found',format(
    $q$SELECT api.execute_cash_refund(%L,%L,%L,%L,2,%L)$q$,t,b,current_setting('test.r1'),gen_random_uuid(),gen_random_uuid()));

  PERFORM pg_temp.act('a');
  state := api.cash_session_state(t,b,s1);
  PERFORM pg_temp.act('b2');
  -- Opening 100.00 + payments 40.00 + 29.60 + 69.60 + 11.59 = 250.79.
  IF state->'balances'->0->>'available' IS DISTINCT FROM '250.79' THEN RAISE EXCEPTION 'Pre-refund balance: %',state; END IF;
  done := api.execute_cash_refund(t,b,current_setting('test.r1')::uuid,s1,2,k);
  IF done->>'status' IS DISTINCT FROM 'completed' OR done->>'version' IS DISTINCT FROM '3'
    OR done->>'amount' IS DISTINCT FROM '15.00' THEN
    RAISE EXCEPTION 'Execution wrong: %',done;
  END IF;
  FOR attempt IN 1..10 LOOP
    IF api.execute_cash_refund(t,b,current_setting('test.r1')::uuid,s1,2,k) IS DISTINCT FROM done THEN
      RAISE EXCEPTION 'Execution replay changed the result';
    END IF;
  END LOOP;
  PERFORM pg_temp.expect('PT409','refund_key_conflict',format(
    $q$SELECT api.execute_cash_refund(%L,%L,%L,%L,2,%L)$q$,t,b,current_setting('test.r1'),current_setting('test.s2'),k));
  PERFORM pg_temp.expect('PT409','refund_invalid_state',format(
    $q$SELECT api.execute_cash_refund(%L,%L,%L,%L,3,%L)$q$,t,b,current_setting('test.r1'),s1,gen_random_uuid()));
  PERFORM pg_temp.act('a');
  state := api.cash_session_state(t,b,s1);
  PERFORM pg_temp.act('b2');
  IF state->'balances'->0->>'available' IS DISTINCT FROM '235.79' THEN RAISE EXCEPTION 'Post-refund balance: %',state; END IF;
  state := api.cash_payment_refund_state(t,b,current_setting('test.p1')::uuid);
  IF state->>'refunded' IS DISTINCT FROM '15.00' OR state->>'paymentStatus' IS DISTINCT FROM 'partially_refunded'
    OR state->>'refundableRemaining' IS DISTINCT FROM '25.00' THEN
    RAISE EXCEPTION 'Derived payment state wrong: %',state;
  END IF;
  detail := api.cash_refund_detail(t,b,current_setting('test.r1')::uuid);
  IF detail->>'status' IS DISTINCT FROM 'completed' OR detail->>'sessionId' IS DISTINCT FROM s1::text THEN
    RAISE EXCEPTION 'Detail wrong: %',detail;
  END IF;
END;
$$;

-- Approved policy: refunds up to the approved threshold skip the approval step, never the execution step.
RESET ROLE;
INSERT INTO sales.refund_policies (tenant_id,currency,auto_approve_up_to,effective_from,approved_by)
VALUES (current_setting('test.tenant')::uuid,'MXN',5.00,statement_timestamp()-interval '1 hour',
  current_setting('test.member_b')::uuid);
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  small jsonb;
  large jsonb;
BEGIN
  small := api.request_cash_refund(t,b,current_setting('test.p2')::uuid,'5.00','Propina mal cobrada',NULL,gen_random_uuid());
  large := api.request_cash_refund(t,b,current_setting('test.p2')::uuid,'5.01','Producto frío',NULL,gen_random_uuid());
  IF small->>'status' IS DISTINCT FROM 'approved' OR (small->>'approvalRequired')::boolean IS NOT FALSE
    OR large->>'status' IS DISTINCT FROM 'requested' OR (large->>'approvalRequired')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Threshold policy wrong: % %',small,large;
  END IF;
  PERFORM set_config('test.small',small->>'refundId',true);
  PERFORM set_config('test.large',large->>'refundId',true);
END;
$$;
SELECT pg_temp.act('b2');
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
BEGIN
  PERFORM pg_temp.expect('PT409','refund_invalid_state',format(
    $q$SELECT api.decide_cash_refund(%L,%L,%L,1,'approve',NULL,%L)$q$,t,b,current_setting('test.small'),gen_random_uuid()));
  PERFORM api.execute_cash_refund(t,b,current_setting('test.small')::uuid,current_setting('test.s1')::uuid,1,gen_random_uuid());
END;
$$;
SELECT pg_temp.act('a');
DO $$
BEGIN
  PERFORM api.cancel_cash_refund(current_setting('test.tenant')::uuid,current_setting('test.branch')::uuid,
    current_setting('test.large')::uuid,1,gen_random_uuid());
END;
$$;

-- Line refunds on P3 (order O2: 3 x 23.20): quantities, exact amounts, tax and mismatch checks.
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  p3 uuid := current_setting('test.p3')::uuid;
  line text := current_setting('test.o2line');
  first jsonb;
  second jsonb;
  detail jsonb;
BEGIN
  PERFORM pg_temp.expect('PT422','refund_amount_mismatch',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'23.19','Motivo de prueba',%L::jsonb,%L)$q$,t,b,p3,
    jsonb_build_array(jsonb_build_object('orderLineId',line,'quantity','1'))::text,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','refund_line_quantity_exceeded',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'23.20','Motivo de prueba',%L::jsonb,%L)$q$,t,b,p3,
    jsonb_build_array(jsonb_build_object('orderLineId',line,'quantity','4'))::text,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','refund_line_not_found',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'23.20','Motivo de prueba',%L::jsonb,%L)$q$,t,b,p3,
    jsonb_build_array(jsonb_build_object('orderLineId',current_setting('test.o3line'),'quantity','1'))::text,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','refund_invalid',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'46.40','Motivo de prueba',%L::jsonb,%L)$q$,t,b,p3,
    jsonb_build_array(jsonb_build_object('orderLineId',line,'quantity','1'),
      jsonb_build_object('orderLineId',line,'quantity','1'))::text,gen_random_uuid()));
  first := api.request_cash_refund(t,b,p3,'23.20','Una botella dañada',
    jsonb_build_array(jsonb_build_object('orderLineId',line,'quantity','1')),gen_random_uuid());
  IF first->'lines'->0->>'amount' IS DISTINCT FROM '23.20' OR first->'lines'->0->>'tax' IS DISTINCT FROM '3.20'
    OR first->'lines'->0->>'quantity' IS DISTINCT FROM '1' THEN
    RAISE EXCEPTION 'Line amount or tax wrong: %',first;
  END IF;
  -- One unit is reserved of three: asking for all three again exceeds the line remainder.
  PERFORM pg_temp.expect('PT422','refund_line_quantity_exceeded',format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'46.40','Motivo de prueba',%L::jsonb,%L)$q$,t,b,p3,
    jsonb_build_array(jsonb_build_object('orderLineId',line,'quantity','3'))::text,gen_random_uuid()));
  second := api.request_cash_refund(t,b,p3,'46.40','Resto del pedido',
    jsonb_build_array(jsonb_build_object('orderLineId',line,'quantity','2')),gen_random_uuid());
  IF second->>'refundableRemaining' IS DISTINCT FROM '0.00' THEN RAISE EXCEPTION 'Remainder wrong: %',second; END IF;
  PERFORM pg_temp.expect('PT422',NULL,format(
    $q$SELECT api.request_cash_refund(%L,%L,%L,'0.01','Motivo de prueba',%L::jsonb,%L)$q$,t,b,p3,
    jsonb_build_array(jsonb_build_object('orderLineId',line,'quantity','1'))::text,gen_random_uuid()));
  detail := api.cash_refund_detail(t,b,(first->>'refundId')::uuid);
  IF detail->'lines'->0->>'disposition' IS DISTINCT FROM 'pending_inspection' THEN
    RAISE EXCEPTION 'Physical disposition must wait for inspection: %',detail;
  END IF;
  PERFORM set_config('test.l1',first->>'refundId',true);
  PERFORM set_config('test.l2',second->>'refundId',true);
END;
$$;
SELECT pg_temp.act('b2');
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  s1 uuid := current_setting('test.s1')::uuid;
BEGIN
  PERFORM api.decide_cash_refund(t,b,current_setting('test.l1')::uuid,1,'approve',NULL,gen_random_uuid());
  PERFORM api.decide_cash_refund(t,b,current_setting('test.l2')::uuid,1,'approve',NULL,gen_random_uuid());
  PERFORM api.execute_cash_refund(t,b,current_setting('test.l1')::uuid,s1,2,gen_random_uuid());
  PERFORM api.execute_cash_refund(t,b,current_setting('test.l2')::uuid,s1,2,gen_random_uuid());
  IF (api.cash_payment_refund_state(t,b,current_setting('test.p3')::uuid))->>'paymentStatus' IS DISTINCT FROM 'refunded' THEN
    RAISE EXCEPTION 'Fully refunded payment not derived as refunded';
  END IF;
END;
$$;

-- Rounding residue: three single-unit refunds of 3 x 3.33 (total 11.59) add up to exactly the payment.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  p4 uuid := current_setting('test.p4')::uuid;
  line text := current_setting('test.o3line');
  step jsonb;
  amounts text[] := ARRAY['3.86','3.86','3.87'];
  i integer;
BEGIN
  FOR i IN 1..3 LOOP
    step := api.request_cash_refund(t,b,p4,amounts[i],'Unidad devuelta '||i,
      jsonb_build_array(jsonb_build_object('orderLineId',line,'quantity','1')),gen_random_uuid());
    IF step->'lines'->0->>'amount' IS DISTINCT FROM amounts[i] THEN
      RAISE EXCEPTION 'Rounding step % wrong: %',i,step;
    END IF;
  END LOOP;
  IF step->>'refundableRemaining' IS DISTINCT FROM '0.00' THEN RAISE EXCEPTION 'Residue left: %',step; END IF;
END;
$$;

-- Direct access: API roles cannot read or write the refund tables or the cash ledger.
DO $$
BEGIN
  PERFORM pg_temp.expect('42501',NULL,'DELETE FROM sales.refunds');
  PERFORM pg_temp.expect('42501',NULL,'UPDATE sales.refunds SET status=''completed''');
  PERFORM pg_temp.expect('42501',NULL,'INSERT INTO sales.refunds (id) VALUES (gen_random_uuid())');
  PERFORM pg_temp.expect('42501',NULL,'DELETE FROM sales.cash_movements');
END;
$$;
RESET ROLE;

-- Immutability enforced below the API as well.
DO $$
BEGIN
  PERFORM pg_temp.expect('42501','refund_facts_immutable',format(
    'UPDATE sales.refunds SET amount=amount+1 WHERE id=%L',current_setting('test.r1')));
  PERFORM pg_temp.expect('PT409','refund_invalid_transition',format(
    'UPDATE sales.refunds SET status=''approved'',version=version+1 WHERE id=%L',current_setting('test.r1')));
  PERFORM pg_temp.expect('PT409','refund_version_conflict',format(
    'UPDATE sales.refunds SET status=''cancelled'' WHERE id=%L',current_setting('test.large')));
  PERFORM pg_temp.expect('42501','refund_records_immutable','DELETE FROM sales.refunds');
  PERFORM pg_temp.expect('42501','refund_records_immutable','DELETE FROM sales.refund_lines');
  PERFORM pg_temp.expect('42501','refund_records_immutable','UPDATE sales.refund_operation_receipts SET command=''cancel''');
  PERFORM pg_temp.expect('23514',NULL,
    'UPDATE sales.cash_movements SET amount_delta=amount_delta*-1 WHERE kind=''refund''');
  IF has_table_privilege('authenticated','sales.refunds','SELECT,INSERT,UPDATE,DELETE')
    OR has_table_privilege('authenticated','sales.refund_lines','SELECT,INSERT,UPDATE,DELETE')
    OR has_table_privilege('authenticated','sales.refund_operation_receipts','SELECT,INSERT,UPDATE,DELETE')
    OR has_table_privilege('authenticated','sales.refund_policies','SELECT,INSERT,UPDATE,DELETE')
    OR has_function_privilege('anon','api.request_cash_refund(uuid,uuid,uuid,text,text,jsonb,uuid)','EXECUTE')
    OR has_function_privilege('authenticated','sales.has_refund_access(uuid,uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'Refund tables or helpers are reachable by API roles';
  END IF;
END;
$$;

-- Exact effects: ledger, outbox, audit, receipts and one movement per completed refund.
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  completed integer;
  refunded numeric;
BEGIN
  SELECT count(*),COALESCE(sum(amount),0) INTO completed,refunded FROM sales.refunds
  WHERE tenant_id=t AND status='completed';
  IF completed<>4 OR refunded<>15.00+5.00+23.20+46.40 THEN
    RAISE EXCEPTION 'Completed refunds wrong: % %',completed,refunded;
  END IF;
  IF (SELECT count(*) FROM sales.cash_movements WHERE tenant_id=t AND kind='refund')<>completed
    OR (SELECT COALESCE(sum(amount_delta),0) FROM sales.cash_movements WHERE tenant_id=t AND kind='refund')<>-refunded
    OR (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=t AND event_type='refund.completed')<>completed
    OR (SELECT count(DISTINCT source_id) FROM sales.cash_movements WHERE tenant_id=t AND kind='refund')<>completed THEN
    RAISE EXCEPTION 'Refund ledger or outbox effects duplicated or missing';
  END IF;
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='refund.execute')<>completed
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='refund.reject')<>1
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='refund.cancel')<>2
    OR EXISTS (SELECT FROM ops.audit_events WHERE tenant_id=t AND action LIKE 'refund.%'
      AND (changes::text LIKE '%Producto en mal estado%' OR actor_id IS NULL OR session_id IS NULL)) THEN
    RAISE EXCEPTION 'Refund audit incomplete or leaking free text';
  END IF;
  IF EXISTS (SELECT FROM sales.refunds r WHERE r.tenant_id=t AND r.approved_by IS NOT NULL
    AND r.approved_by=r.requested_by) THEN
    RAISE EXCEPTION 'Self-approved refund stored';
  END IF;
END;
$$;

-- RD-07.03 cut 3: read model of the POS refund panel (server-confirmed refundable remainder, UX-33).
RESET ROLE;
SELECT set_config('test.o1refunds',(SELECT count(*)::text FROM sales.refunds
  WHERE tenant_id=current_setting('test.tenant')::uuid AND order_id=current_setting('test.o1')::uuid),true);
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  view jsonb;
  pay jsonb;
  state jsonb;
BEGIN
  view := api.order_cash_refund_overview(t,b,current_setting('test.o1')::uuid);
  IF jsonb_array_length(view->'payments')<>2 OR view->>'orderId'<>current_setting('test.o1') THEN
    RAISE EXCEPTION 'Overview payments wrong: %',view;
  END IF;
  FOR pay IN SELECT value FROM jsonb_array_elements(view->'payments') LOOP
    state := api.cash_payment_refund_state(t,b,(pay->>'paymentId')::uuid);
    IF pay->>'refundableRemaining'<>state->>'refundableRemaining'
      OR pay->>'captured'<>state->>'captured' OR pay->>'refunded'<>state->>'refunded'
      OR pay->>'reserved'<>state->>'reserved' THEN
      RAISE EXCEPTION 'Overview disagrees with payment state: % vs %',pay,state;
    END IF;
  END LOOP;
  IF (SELECT count(*) FROM jsonb_array_elements(view->'refunds') r
      WHERE (r->>'requestedByMe')::boolean IS NOT TRUE)<>0
    OR jsonb_array_length(view->'refunds')<>current_setting('test.o1refunds')::int THEN
    RAISE EXCEPTION 'Overview refunds wrong for the requester: %',view->'refunds';
  END IF;
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(view->'sessions') x
    WHERE x->>'id'=current_setting('test.s1') AND x->>'currency'='MXN' AND x->>'code'='REF-01') THEN
    RAISE EXCEPTION 'Overview lacks the open MXN shift: %',view->'sessions';
  END IF;
  IF view::text LIKE '%Producto%' OR view::text LIKE '%reason%' THEN
    RAISE EXCEPTION 'Overview leaks free text';
  END IF;
  view := api.order_cash_refund_overview(t,b,gen_random_uuid());
  IF view->'payments'<>'[]'::jsonb OR view->'refunds'<>'[]'::jsonb OR view->'sessions'<>'[]'::jsonb THEN
    RAISE EXCEPTION 'Unknown order must yield an empty overview: %',view;
  END IF;
END;
$$;

SELECT pg_temp.act('b2');
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
BEGIN
  IF EXISTS (SELECT FROM jsonb_array_elements(
      api.order_cash_refund_overview(t,b,current_setting('test.o1')::uuid)->'refunds') r
    WHERE (r->>'requestedByMe')::boolean) THEN
    RAISE EXCEPTION 'The approver must not appear as requester';
  END IF;
END;
$$;
SELECT pg_temp.expect('42501','refund_forbidden',
  format('SELECT api.order_cash_refund_overview(%L,%L,%L)',gen_random_uuid(),
    current_setting('test.branch'),current_setting('test.o1')));
SELECT pg_temp.expect('42501','refund_forbidden',
  format('SELECT api.order_cash_refund_overview(%L,NULL,%L)',current_setting('test.tenant'),
    current_setting('test.o1')));
RESET ROLE;
DO $$
DECLARE
  owner_name text;
  api_definer boolean;
BEGIN
  SELECT pg_get_userbyid(p.proowner) INTO owner_name FROM pg_proc p
  WHERE p.oid='sales.order_cash_refund_overview(uuid,uuid,uuid)'::regprocedure;
  SELECT p.prosecdef INTO api_definer FROM pg_proc p
  WHERE p.oid='api.order_cash_refund_overview(uuid,uuid,uuid)'::regprocedure;
  IF has_function_privilege('anon','api.order_cash_refund_overview(uuid,uuid,uuid)','EXECUTE')
    OR has_function_privilege('anon','sales.order_cash_refund_overview(uuid,uuid,uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'Overview is reachable by anon';
  END IF;
  IF EXISTS (SELECT FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='sales' AND (p.proname LIKE '%cash_refund%' OR p.proname='request_cash_refund')
      AND (has_function_privilege('anon',p.oid,'EXECUTE')
        OR has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN
    RAISE EXCEPTION 'A refund function in schema sales is executable by anon or service_role';
  END IF;
  IF NOT has_function_privilege('authenticated','api.order_cash_refund_overview(uuid,uuid,uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'Overview is not executable by authenticated';
  END IF;
  IF api_definer THEN RAISE EXCEPTION 'The API wrapper must be SECURITY INVOKER'; END IF;
  IF owner_name IS DISTINCT FROM 'tavora_refund_writer' THEN
    RAISE EXCEPTION 'Overview owner is %',owner_name;
  END IF;
END;
$$;

-- RD-07.03 open decisions: approval ceiling per currency (set after MFA) and request expiry.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
BEGIN
  PERFORM pg_temp.expect('42501','refund_policy_forbidden',format(
    $q$SELECT api.set_refund_policy(%L,%L,'MXN','50.00',24)$q$,t,b));
  PERFORM pg_temp.expect('42501','refund_forbidden',format($q$SELECT api.current_refund_policies(%L,%L)$q$,t,b));
  PERFORM pg_temp.expect('42501','refund_forbidden',format($q$SELECT api.expire_stale_refunds(%L,%L)$q$,t,b));
END;
$$;
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
BEGIN
  -- AAL1: step-up permission is not granted.
  PERFORM pg_temp.expect('42501','refund_policy_forbidden',format(
    $q$SELECT api.set_refund_policy(%L,%L,'MXN','50.00',24)$q$,t,b));
END;
$$;
SELECT pg_temp.act('a2');
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
  v jsonb;
  w jsonb;
  req jsonb;
  rid uuid;
  n integer;
BEGIN
  PERFORM pg_temp.expect('PT422','refund_policy_invalid',format(
    $q$SELECT api.set_refund_policy(%L,%L,'EUR','50.00',24)$q$,t,b));
  PERFORM pg_temp.expect('PT422','refund_policy_invalid',format(
    $q$SELECT api.set_refund_policy(%L,%L,'MXN','-1',24)$q$,t,b));
  PERFORM pg_temp.expect('PT422','refund_policy_invalid',format(
    $q$SELECT api.set_refund_policy(%L,%L,'MXN','50.001',24)$q$,t,b));
  PERFORM pg_temp.expect('PT422','refund_policy_invalid',format(
    $q$SELECT api.set_refund_policy(%L,%L,'MXN','50.00',0)$q$,t,b));
  PERFORM pg_temp.expect('PT422','refund_policy_invalid',format(
    $q$SELECT api.set_refund_policy(%L,%L,'MXN','50.00',721)$q$,t,b));
  v := api.set_refund_policy(t,b,'MXN','50.00',1);
  w := api.set_refund_policy(t,b,'MXN','50.00',1);
  IF v->>'policyId'<>w->>'policyId' OR v->>'autoApproveUpTo'<>'50.00' OR (v->>'expiresAfterHours')::int<>1 THEN
    RAISE EXCEPTION 'Policy is not idempotent by content: % / %',v,w;
  END IF;
  IF api.current_refund_policies(t,b)<>jsonb_build_array(jsonb_build_object('currency','MXN',
    'autoApproveUpTo','50.00','expiresAfterHours',1,'effectiveFrom',v->'effectiveFrom')) THEN
    RAISE EXCEPTION 'Current policies are wrong: %',api.current_refund_policies(t,b);
  END IF;
  -- Nothing is stale yet.
  IF api.expire_stale_refunds(t,b)<>0 THEN RAISE EXCEPTION 'Nothing should expire yet'; END IF;
  FOR n IN 1..4 LOOP
    IF (api.cash_payment_refund_state(t,b,current_setting('test.p' || n)::uuid)->>'refundableRemaining')::numeric>=1
      AND api.cash_payment_refund_state(t,b,current_setting('test.p' || n)::uuid)->>'paymentStatus'<>'refunded' THEN
      req := api.request_cash_refund(t,b,current_setting('test.p' || n)::uuid,'1.00','Expiración de prueba',NULL,gen_random_uuid());
      EXIT;
    END IF;
  END LOOP;
  IF req IS NULL THEN RAISE EXCEPTION 'No payment with refundable balance left: %',
    api.cash_payment_refund_state(t,b,current_setting('test.p1')::uuid); END IF;
  rid := (req->>'refundId')::uuid;
  PERFORM set_config('test.exp_refund',rid::text,true);
END;
$$;
RESET ROLE;
ALTER TABLE sales.refunds DISABLE TRIGGER USER;
UPDATE sales.refunds SET created_at=statement_timestamp()-interval '2 hours' WHERE id=current_setting('test.exp_refund')::uuid;
ALTER TABLE sales.refunds ENABLE TRIGGER USER;
SELECT pg_temp.act('a2');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.tenant')::uuid;
  b uuid := current_setting('test.branch')::uuid;
BEGIN
  IF api.expire_stale_refunds(t,b)<>1 THEN RAISE EXCEPTION 'The stale request did not expire'; END IF;
  IF api.expire_stale_refunds(t,b)<>0 THEN RAISE EXCEPTION 'Expiry is not idempotent'; END IF;
  IF api.cash_refund_detail(t,b,current_setting('test.exp_refund')::uuid)->>'status' IS DISTINCT FROM 'cancelled' THEN
    RAISE EXCEPTION 'Expired refund state is wrong';
  END IF;
  -- Never-expire policy: no hours means no expiry.
  PERFORM api.set_refund_policy(t,b,'MXN','50.00',NULL);
  IF api.expire_stale_refunds(t,b)<>0 THEN RAISE EXCEPTION 'Policy without hours must not expire anything'; END IF;
END;
$$;
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=current_setting('test.tenant')::uuid
      AND action='refund.policy')<>2 THEN RAISE EXCEPTION 'Policy audit missing or duplicated'; END IF;
  IF NOT EXISTS (SELECT FROM ops.audit_events WHERE tenant_id=current_setting('test.tenant')::uuid
      AND action='refund.cancel' AND resource_id=current_setting('test.exp_refund')::uuid
      AND (changes#>>'{after,expired}')='true') THEN RAISE EXCEPTION 'Expiry audit missing'; END IF;
END;
$$;
ROLLBACK;

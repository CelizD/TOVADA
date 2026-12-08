BEGIN;
SET LOCAL request.jwt.claims = :'catalog_claims_a';
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('07020000-0000-4000-8000-000000000001',
    'Cash payment tests', 'cash-payment-a', 'Centro', 'MXN', 'America/Tijuana', '04:00') info
)
SELECT set_config('test.payment_tenant', info->>'tenantId', true),
       set_config('test.payment_branch', info->>'branchId', true) FROM onboard;

DO $$
DECLARE
  tenant uuid := current_setting('test.payment_tenant')::uuid;
  branch uuid := current_setting('test.payment_branch')::uuid;
  category uuid;
  rule uuid;
  product uuid;
  variant uuid;
  at_now timestamptz := statement_timestamp();
  line jsonb;
BEGIN
  category := api.create_catalog_item(tenant,'categories','POS Stock');
  PERFORM api.change_catalog_lifecycle(tenant,'categories',category,1,'activate');
  rule := api.create_publication_tax_rule(tenant,'STOCK-DEMO','Regla sintética','Solo pruebas','transfer','0.16',false);

  product := api.create_catalog_item(tenant,'products','Agua',category,'AGUA','stocked');
  variant := api.create_catalog_item(tenant,'variants','Botella',product,'AGUA-B');
  PERFORM api.schedule_variant_revision(tenant,variant,NULL,1,at_now,'MXN','20.00');
  PERFORM api.schedule_variant_revision(tenant,variant,branch,2,at_now,p_channel=>'pos',p_enabled=>true);
  PERFORM api.publish_variant(tenant,branch,variant,3,rule,'pos');
  PERFORM set_config('test.payment_variant',variant::text,true);
  line := jsonb_build_object('id',gen_random_uuid(),'variantId',variant,'quantity','1','modifierIds','[]'::jsonb);
  PERFORM set_config('test.payment_order',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);
  PERFORM set_config('test.payment_other',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);
  PERFORM set_config('test.payment_stale',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);

  product := api.create_catalog_item(tenant,'products','Chocolate',category,'CHOC','prepared');
  variant := api.create_catalog_item(tenant,'variants','Taza',product,'CHOC-T');
  PERFORM api.schedule_variant_revision(tenant,variant,NULL,1,at_now,'MXN','30.00');
  PERFORM api.schedule_variant_revision(tenant,variant,branch,2,at_now,p_channel=>'pos',p_enabled=>true);
  PERFORM api.publish_variant(tenant,branch,variant,3,rule,'pos');
  line := jsonb_build_object('id',gen_random_uuid(),'variantId',variant,'quantity','1','modifierIds','[]'::jsonb);
  PERFORM set_config('test.payment_recipe',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);
END;
$$;
RESET ROLE;
DO $$
DECLARE
  tenant uuid := current_setting('test.payment_tenant')::uuid;
  branch uuid := current_setting('test.payment_branch')::uuid;
  variant uuid := current_setting('test.payment_variant')::uuid;
  warehouse uuid;
  item uuid;
  balance uuid;
BEGIN
  INSERT INTO inventory.warehouses (tenant_id,branch_id,code,name,kind,status)
  VALUES (tenant,branch,'POS','Almacén sintético','sale','active') RETURNING id INTO warehouse;
  INSERT INTO inventory.stock_items (tenant_id,sku,name,base_unit_id,kind,status)
  SELECT tenant,'AGUA-B','Botella',id,'resale','active' FROM inventory.units WHERE code='EA'
  RETURNING id INTO item;
  INSERT INTO inventory.stock_balances (tenant_id,branch_id,warehouse_id,stock_item_id,qty,quarantined)
  VALUES (tenant,branch,warehouse,item,2,1) RETURNING id INTO balance;
  INSERT INTO inventory.pos_stock_sources (tenant_id,branch_id,variant_id,balance_id)
  VALUES (tenant,branch,variant,balance);
  PERFORM set_config('test.payment_balance',balance::text,true);
END;
$$;

WITH register AS (
  INSERT INTO sales.cash_registers (tenant_id,branch_id,code)
  VALUES (current_setting('test.payment_tenant')::uuid,current_setting('test.payment_branch')::uuid,'PAY-01')
  RETURNING id
)
SELECT set_config('test.payment_register',id::text,true) FROM register;
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := current_setting('test.payment_tenant')::uuid;
  b uuid := current_setting('test.payment_branch')::uuid;
  o uuid := current_setting('test.payment_order')::uuid;
  draft uuid := current_setting('test.payment_other')::uuid;
  s uuid;
  k uuid := '07020000-0000-4000-8000-000000000002';
  receipt jsonb;
  final_payment jsonb;
  state jsonb;
BEGIN
  PERFORM api.confirm_pos_order(t,b,o,1,gen_random_uuid());
  s := (api.open_cash_session(t,b,current_setting('test.payment_register')::uuid,
    '{"MXN":"10.00","USD":"0"}',gen_random_uuid())->>'sessionId')::uuid;
  PERFORM set_config('test.payment_session',s::text,true);
  BEGIN
    PERFORM api.capture_cash_payment(t,b,draft,s,'MXN','10','10',gen_random_uuid());
    RAISE EXCEPTION 'Draft order accepted payment';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'cash_payment_order_not_confirmed' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM api.capture_cash_payment(t,b,o,s,'USD','10','10',gen_random_uuid());
    RAISE EXCEPTION 'Cross-currency payment accepted';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  BEGIN
    PERFORM api.capture_cash_payment(t,b,o,s,'MXN','10','10.001',gen_random_uuid());
    RAISE EXCEPTION 'Fractional cent accepted';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  receipt := api.capture_cash_payment(t,b,o,s,'MXN','20.00','10.00',k);
  IF receipt->>'remaining' IS DISTINCT FROM '13.20'
    OR receipt->>'change' IS DISTINCT FROM '10.00'
    OR receipt->>'version' IS DISTINCT FROM '2' THEN
    RAISE EXCEPTION 'Partial payment miscalculated';
  END IF;
  FOR attempt IN 1..20 LOOP
    IF api.capture_cash_payment(t,b,o,s,'MXN','20','10',k) IS DISTINCT FROM receipt THEN
      RAISE EXCEPTION 'Replay changed the receipt';
    END IF;
  END LOOP;
  BEGIN
    PERFORM api.capture_cash_payment(t,b,o,s,'MXN','21','10',k);
    RAISE EXCEPTION 'Key accepted changed payload';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'cash_payment_key_conflict' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM api.capture_cash_payment(t,b,o,s,'MXN','20','13.21',gen_random_uuid());
    RAISE EXCEPTION 'Overpayment applied';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'cash_payment_exceeds_balance' THEN RAISE; END IF;
  END;
  final_payment := api.capture_cash_payment(t,b,o,s,'MXN','15','13.20',gen_random_uuid());
  IF final_payment->>'remaining' IS DISTINCT FROM '0.00'
    OR final_payment->>'change' IS DISTINCT FROM '1.80' THEN
    RAISE EXCEPTION 'Final payment miscalculated';
  END IF;
  state := api.cash_session_state(t,b,s);
  IF state->>'version' IS DISTINCT FROM '3'
    OR state->'balances' IS DISTINCT FROM '[
      {"currency":"MXN","opening":"10.00","available":"33.20"},
      {"currency":"USD","opening":"0.00","available":"0.00"}
    ]'::jsonb THEN
    RAISE EXCEPTION 'Change incorrectly included in cash balance';
  END IF;
  PERFORM api.record_cash_movement(t,b,s,'out','MXN','30','Retiro de prueba',3,gen_random_uuid());
  BEGIN
    DELETE FROM sales.cash_payments WHERE order_id=o;
    RAISE EXCEPTION 'Raw payment deletion available';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
RESET ROLE;
UPDATE sales.cash_sessions SET status='closed',closed_at=statement_timestamp()
WHERE id=current_setting('test.payment_session')::uuid;
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  PERFORM api.capture_cash_payment(current_setting('test.payment_tenant')::uuid,
    current_setting('test.payment_branch')::uuid,current_setting('test.payment_order')::uuid,
    current_setting('test.payment_session')::uuid,'MXN','1','1',gen_random_uuid());
  RAISE EXCEPTION 'Closed cash session accepted payment';
EXCEPTION WHEN SQLSTATE 'PT409' THEN
  IF SQLERRM<>'cash_session_not_open' THEN RAISE; END IF;
END;
$$;
RESET ROLE;
SET LOCAL request.jwt.claims = :'catalog_claims_b';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  PERFORM api.capture_cash_payment(current_setting('test.payment_tenant')::uuid,
    current_setting('test.payment_branch')::uuid,current_setting('test.payment_order')::uuid,
    current_setting('test.payment_session')::uuid,'MXN','20','10',
    '07020000-0000-4000-8000-000000000002');
  RAISE EXCEPTION 'Foreign tenant accessed payment replay';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END;
$$;
RESET ROLE;
DO $$
DECLARE
  t uuid := current_setting('test.payment_tenant')::uuid;
  s uuid := current_setting('test.payment_session')::uuid;
BEGIN
  IF (SELECT count(*) FROM sales.cash_payments WHERE tenant_id=t)<>2
    OR (SELECT sum(applied) FROM sales.cash_payments WHERE tenant_id=t)<>23.20
    OR (SELECT count(*) FROM sales.cash_movements WHERE tenant_id=t AND cash_session_id=s AND kind='payment')<>2
    OR (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=t AND aggregate_id=s
      AND event_type='cash.payment_recorded')<>2 THEN
    RAISE EXCEPTION 'Payment effects duplicated or missing';
  END IF;
END;
$$;
ROLLBACK;

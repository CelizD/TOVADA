BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company(gen_random_uuid(),
    'Cash refund race tests', 'refund-race-' || left(gen_random_uuid()::text,12), 'Centro', 'MXN', 'America/Tijuana', '04:00') info
)
SELECT set_config('test.payment_tenant', info->>'tenantId', true),
       set_config('test.payment_branch', info->>'branchId', true) AS branch_context FROM onboard \gset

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

INSERT INTO sales.cash_registers (tenant_id,branch_id,code)
VALUES (current_setting('test.payment_tenant')::uuid,current_setting('test.payment_branch')::uuid,'REF-RACE-A')
RETURNING id AS register_a \gset
INSERT INTO sales.cash_registers (tenant_id,branch_id,code)
VALUES (current_setting('test.payment_tenant')::uuid,current_setting('test.payment_branch')::uuid,'REF-RACE-B')
RETURNING id AS register_b \gset
SET LOCAL ROLE authenticated;
SELECT api.confirm_pos_order(current_setting('test.payment_tenant')::uuid,
  current_setting('test.payment_branch')::uuid,current_setting('test.payment_order')::uuid,1,gen_random_uuid()) AS confirmed \gset
SELECT api.open_cash_session(current_setting('test.payment_tenant')::uuid,
  current_setting('test.payment_branch')::uuid,:'register_a'::uuid,
  '{"MXN":"100.00","USD":"0"}',gen_random_uuid())->>'sessionId' AS session_a \gset
SELECT api.open_cash_session(current_setting('test.payment_tenant')::uuid,
  current_setting('test.payment_branch')::uuid,:'register_b'::uuid,
  '{"MXN":"100.00","USD":"0"}',gen_random_uuid())->>'sessionId' AS session_b \gset
SELECT api.capture_cash_payment(current_setting('test.payment_tenant')::uuid,
  current_setting('test.payment_branch')::uuid,current_setting('test.payment_order')::uuid,
  :'session_a'::uuid,'MXN','23.20','23.20',gen_random_uuid())->>'paymentId' AS payment \gset
SELECT jsonb_build_object('tenantId',current_setting('test.payment_tenant'),
  'branchId',current_setting('test.payment_branch'),'orderId',current_setting('test.payment_order'),
  'paymentId',:'payment','sessionA',:'session_a','sessionB',:'session_b');
COMMIT;

BEGIN;
SET LOCAL request.jwt.claims = :'catalog_claims_a';
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('06030000-0000-4000-8000-000000000001',
    'POS stock tests', 'pos-stock-a', 'Centro', 'MXN', 'America/Tijuana', '04:00') info
)
SELECT set_config('test.confirm_tenant', info->>'tenantId', true),
       set_config('test.confirm_branch', info->>'branchId', true) FROM onboard;

DO $$
DECLARE
  tenant uuid := current_setting('test.confirm_tenant')::uuid;
  branch uuid := current_setting('test.confirm_branch')::uuid;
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
  PERFORM set_config('test.confirm_variant',variant::text,true);
  line := jsonb_build_object('id',gen_random_uuid(),'variantId',variant,'quantity','1','modifierIds','[]'::jsonb);
  PERFORM set_config('test.confirm_order',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);
  PERFORM set_config('test.confirm_other',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);
  PERFORM set_config('test.confirm_stale',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);

  product := api.create_catalog_item(tenant,'products','Chocolate',category,'CHOC','prepared');
  variant := api.create_catalog_item(tenant,'variants','Taza',product,'CHOC-T');
  PERFORM api.schedule_variant_revision(tenant,variant,NULL,1,at_now,'MXN','30.00');
  PERFORM api.schedule_variant_revision(tenant,variant,branch,2,at_now,p_channel=>'pos',p_enabled=>true);
  PERFORM api.publish_variant(tenant,branch,variant,3,rule,'pos');
  line := jsonb_build_object('id',gen_random_uuid(),'variantId',variant,'quantity','1','modifierIds','[]'::jsonb);
  PERFORM set_config('test.confirm_recipe',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);
END;
$$;
RESET ROLE;
DO $$
DECLARE
  tenant uuid := current_setting('test.confirm_tenant')::uuid;
  branch uuid := current_setting('test.confirm_branch')::uuid;
  variant uuid := current_setting('test.confirm_variant')::uuid;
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
  PERFORM set_config('test.confirm_balance',balance::text,true);
END;
$$;

SET LOCAL ROLE authenticated;
DO $$
DECLARE
  tenant uuid := current_setting('test.confirm_tenant')::uuid;
  branch uuid := current_setting('test.confirm_branch')::uuid;
  first_order uuid := current_setting('test.confirm_order')::uuid;
  key uuid := '06030000-0000-4000-8000-000000000002';
  expected jsonb := jsonb_build_object('orderId',first_order,'status','confirmed','version','2');
BEGIN
  BEGIN
    PERFORM api.confirm_pos_order(tenant,branch,current_setting('test.confirm_recipe')::uuid,1,gen_random_uuid());
    RAISE EXCEPTION 'Prepared product incorrectly bypassed recipe allocation';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'order_confirm_stock_source_required' THEN RAISE; END IF;
  END;
  IF api.confirm_pos_order(tenant,branch,first_order,1,key) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Stocked order did not commit confirmation';
  END IF;
  IF NOT EXISTS (
    SELECT FROM api.pos_recent_orders(tenant,branch) r
    WHERE r.id=first_order AND r.status='confirmed' AND r.folio='POS-1'
  ) OR api.pos_order_detail(tenant,branch,first_order)->>'folio' IS DISTINCT FROM 'POS-1' THEN
    RAISE EXCEPTION 'The confirmed POS order or its folio could not be reopened';
  END IF;

  -- AT-X02 is checked against the same committed result, including persistent effect counts below.
  FOR attempt IN 1..20 LOOP
    IF api.confirm_pos_order(tenant,branch,first_order,1,key) IS DISTINCT FROM expected THEN
      RAISE EXCEPTION 'A retry changed the confirmation response';
    END IF;
  END LOOP;
  BEGIN
    PERFORM api.confirm_pos_order(tenant,branch,current_setting('test.confirm_other')::uuid,1,key);
    RAISE EXCEPTION 'A reused confirmation key affected another order';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'order_confirm_key_conflict' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM api.confirm_pos_order(tenant,branch,current_setting('test.confirm_other')::uuid,1,gen_random_uuid());
    RAISE EXCEPTION 'Last unit was reserved twice or quarantine was counted as sellable';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'order_confirm_insufficient_stock' THEN RAISE; END IF;
  END;
  PERFORM api.change_catalog_lifecycle(tenant,'variants',current_setting('test.confirm_variant')::uuid,4,'archive');
  BEGIN
    PERFORM api.confirm_pos_order(tenant,branch,current_setting('test.confirm_stale')::uuid,1,gen_random_uuid());
    RAISE EXCEPTION 'Archived offer was confirmed';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'order_confirm_offer_changed' THEN RAISE; END IF;
  END;
END;
$$;
RESET ROLE;
SET LOCAL request.jwt.claims = :'catalog_claims_b';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  IF api.pos_order_detail(current_setting('test.confirm_tenant')::uuid,
    current_setting('test.confirm_branch')::uuid,current_setting('test.confirm_order')::uuid) IS NOT NULL THEN
    RAISE EXCEPTION 'The second identity could read a confirmed order';
  END IF;
  BEGIN
    PERFORM api.confirm_pos_order(current_setting('test.confirm_tenant')::uuid,
      current_setting('test.confirm_branch')::uuid,current_setting('test.confirm_order')::uuid,1,
      '06030000-0000-4000-8000-000000000002');
    RAISE EXCEPTION 'The second identity accessed another company confirmation';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    SELECT id FROM inventory.stock_balances LIMIT 1;
    RAISE EXCEPTION 'A browser role obtained raw stock balance grants';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
RESET ROLE;
DO $$
DECLARE
  tenant uuid := current_setting('test.confirm_tenant')::uuid;
  first_order uuid := current_setting('test.confirm_order')::uuid;
  balance uuid := current_setting('test.confirm_balance')::uuid;
BEGIN
  IF (SELECT count(*) FROM sales.orders WHERE tenant_id=tenant AND status='confirmed' AND folio='POS-1')<>1
    OR (SELECT count(*) FROM sales.order_confirmation_receipts WHERE tenant_id=tenant AND order_id=first_order)<>1
    OR (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=tenant AND event_type='order.confirmed' AND aggregate_id=first_order)<>1
    OR (SELECT count(*) FROM inventory.stock_reservations WHERE tenant_id=tenant AND balance_id=balance AND qty=1)<>1
    OR NOT EXISTS (SELECT FROM inventory.stock_balances WHERE id=balance AND qty=2 AND reserved=1 AND quarantined=1)
    OR (SELECT count(*) FROM sales.orders WHERE tenant_id=tenant AND status='draft')<>3
  THEN RAISE EXCEPTION 'Confirmation did not atomically persist one folio, reserve and event'; END IF;
END;
$$;
ROLLBACK;

BEGIN;
SET LOCAL request.jwt.claims = :'catalog_claims_a';
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('06040000-0000-4000-8000-000000000001',
    'POS lot tests', 'pos-lots-a', 'Centro', 'MXN', 'America/Tijuana', '04:00') info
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
  PERFORM set_config('test.confirm_product',product::text,true);
  line := jsonb_build_object('id',gen_random_uuid(),'variantId',variant,'quantity','3','modifierIds','[]'::jsonb);
  PERFORM set_config('test.confirm_order',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);
  line := jsonb_set(line,'{quantity}','"4"');
  PERFORM set_config('test.confirm_other',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);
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
  today date := (statement_timestamp() AT TIME ZONE 'America/Tijuana')::date;
BEGIN
  INSERT INTO inventory.warehouses (tenant_id,branch_id,code,name,kind,status)
  VALUES (tenant,branch,'POS-LOT','Almacén sintético','sale','active') RETURNING id INTO warehouse;
  INSERT INTO inventory.stock_items (tenant_id,sku,name,base_unit_id,kind,status,track_lots)
  SELECT tenant,'AGUA-B','Botella',id,'resale','active',true FROM inventory.units WHERE code='EA'
  RETURNING id INTO item;

  WITH inputs(code,expiry,received_at,status,qty,quarantined) AS (
    VALUES ('EXPIRED',today-1,now()-interval '4 days','active',10,0),
           ('HELD',today,now()-interval '4 days','quarantined',10,0),
           ('RECALL',today+1,now()-interval '4 days','recalled',10,0),
           ('A',today+1,now()-interval '3 days','active',2,1),
           ('B',today+1,now()-interval '2 days','active',2,0),
           ('C',today+3,now()-interval '3 days','active',1,0),
           ('UNDATED',NULL,now()-interval '4 days','active',2,0)
  ), lots AS (
    INSERT INTO inventory.lots (tenant_id,stock_item_id,lot_code,expiry_date,received_at,status)
    SELECT tenant,item,code,expiry,received_at,status FROM inputs RETURNING id,lot_code
  )
  INSERT INTO inventory.stock_balances (tenant_id,branch_id,warehouse_id,stock_item_id,lot_id,track_lots,qty,quarantined)
  SELECT tenant,branch,warehouse,item,lots.id,true,i.qty,i.quarantined
  FROM lots JOIN inputs i ON i.code=lots.lot_code;

  -- The binding selects the warehouse and item even if this anchor lot has expired.
  INSERT INTO inventory.pos_stock_sources (tenant_id,branch_id,variant_id,balance_id)
  SELECT tenant,branch,variant,b.id FROM inventory.stock_balances b
  JOIN inventory.lots l ON l.tenant_id=b.tenant_id AND l.stock_item_id=b.stock_item_id AND l.id=b.lot_id
  WHERE b.tenant_id=tenant AND b.branch_id=branch AND b.warehouse_id=warehouse AND l.lot_code='EXPIRED';

  BEGIN
    INSERT INTO inventory.stock_balances (tenant_id,branch_id,warehouse_id,stock_item_id,qty)
    VALUES (tenant,branch,warehouse,item,1);
    RAISE EXCEPTION 'Lot-tracked stock accepted a balance without a lot';
  EXCEPTION WHEN foreign_key_violation OR check_violation THEN NULL;
  END;
END;
$$;

SET LOCAL ROLE authenticated;
DO $$
DECLARE
  tenant uuid := current_setting('test.confirm_tenant')::uuid;
  branch uuid := current_setting('test.confirm_branch')::uuid;
  order_id uuid := current_setting('test.confirm_order')::uuid;
  op uuid := '06040000-0000-4000-8000-000000000002';
  reply jsonb;
  variant uuid := current_setting('test.confirm_variant')::uuid;
  product uuid := current_setting('test.confirm_product')::uuid;
  product_version bigint;
  confirmed_snapshot jsonb;
BEGIN
  reply := api.confirm_pos_order(tenant,branch,order_id,1,op);
  IF reply->>'status' IS DISTINCT FROM 'confirmed'
    OR api.confirm_pos_order(tenant,branch,order_id,1,op) IS DISTINCT FROM reply THEN
    RAISE EXCEPTION 'The lot confirmation could not be replayed';
  END IF;
  BEGIN
    PERFORM api.confirm_pos_order(tenant,branch,current_setting('test.confirm_other')::uuid,1,gen_random_uuid());
    RAISE EXCEPTION 'Not enough eligible lots should prevent confirmation';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'order_confirm_insufficient_stock' THEN RAISE; END IF;
  END;
  confirmed_snapshot := api.pos_order_detail(tenant,branch,order_id);
  IF confirmed_snapshot->>'status' IS DISTINCT FROM 'confirmed' THEN
    RAISE EXCEPTION 'Confirmed sale snapshot was not visible';
  END IF;
  PERFORM api.change_catalog_lifecycle(tenant,'variants',variant,4,'archive');
  SELECT p.version::bigint INTO STRICT product_version FROM api.my_catalog_products p
  WHERE p.tenant_id=tenant AND p.id=product;
  PERFORM api.change_catalog_lifecycle(tenant,'products',product,product_version,'archive');
  IF api.pos_order_detail(tenant,branch,order_id) IS DISTINCT FROM confirmed_snapshot THEN
    RAISE EXCEPTION 'Archiving a sold product changed the historical POS order';
  END IF;
END;
$$;
RESET ROLE;

DO $$
DECLARE
  tenant uuid := current_setting('test.confirm_tenant')::uuid;
  actual jsonb;
BEGIN
  SELECT jsonb_object_agg(l.lot_code,r.qty) INTO actual
  FROM inventory.stock_reservations r
  JOIN inventory.stock_balances b ON b.tenant_id=r.tenant_id AND b.branch_id=r.branch_id AND b.id=r.balance_id
  JOIN inventory.lots l ON l.tenant_id=b.tenant_id AND l.stock_item_id=b.stock_item_id AND l.id=b.lot_id
  WHERE r.tenant_id=tenant;
  IF actual IS DISTINCT FROM '{"A":1,"B":2}'::jsonb
    OR (SELECT count(*) FROM sales.orders WHERE tenant_id=tenant AND status='confirmed')<>1
    OR (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=tenant AND event_type='order.confirmed')<>1
    OR EXISTS (SELECT FROM inventory.stock_balances b JOIN inventory.lots l
      ON l.tenant_id=b.tenant_id AND l.stock_item_id=b.stock_item_id AND l.id=b.lot_id
      WHERE b.tenant_id=tenant AND b.reserved>0 AND l.lot_code NOT IN ('A','B')) THEN
    RAISE EXCEPTION 'FEFO, lot eligibility or rollback did not match the stored effects';
  END IF;
END;
$$;
ROLLBACK;

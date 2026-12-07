BEGIN;
SET LOCAL request.jwt.claims = :'catalog_claims_a';
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('06110000-0000-4000-8000-000000000001',
    'POS recipe tests','pos-recipe-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.recipe_tenant',info->>'tenantId',true),
  set_config('test.recipe_branch',info->>'branchId',true) FROM onboard;

DO $$
DECLARE
  tenant uuid := current_setting('test.recipe_tenant')::uuid;
  branch uuid := current_setting('test.recipe_branch')::uuid;
  category uuid;
  product uuid;
  variant uuid;
  modifiers uuid;
  oat uuid;
  soy uuid;
  tax_rule uuid;
  at_now timestamptz := statement_timestamp();
  line jsonb;
BEGIN
  category := api.create_catalog_item(tenant,'categories','Bebidas');
  PERFORM api.change_catalog_lifecycle(tenant,'categories',category,1,'activate');
  product := api.create_catalog_item(tenant,'products','Latte',category,'LATTE-REC','prepared');
  variant := api.create_catalog_item(tenant,'variants','Mediano',product,'LATTE-M');
  modifiers := api.configure_modifier(tenant,'group',p_name=>'Leche',p_min=>0,p_max=>1);
  oat := api.configure_modifier(tenant,'option',modifiers,1,'Avena',p_delta=>'2.00',p_currency=>'MXN');
  soy := api.configure_modifier(tenant,'option',modifiers,2,'Soya',p_delta=>'2.00',p_currency=>'MXN');
  PERFORM api.configure_modifier(tenant,'assign',modifiers,3,p_first=>product);
  tax_rule := api.create_publication_tax_rule(tenant,'RECIPE-DEMO','Regla sintética','Solo pruebas','transfer','0.16',false);
  PERFORM api.schedule_variant_revision(tenant,variant,NULL,1,at_now,'MXN','40.00');
  PERFORM api.schedule_variant_revision(tenant,variant,branch,2,at_now,p_channel=>'pos',p_enabled=>true);
  PERFORM api.publish_variant(tenant,branch,variant,3,tax_rule,'pos');

  PERFORM set_config('test.recipe_variant',variant::text,true);
  PERFORM set_config('test.recipe_option',oat::text,true);
  line := jsonb_build_object('id',gen_random_uuid(),'variantId',variant,'quantity','2','modifierIds',jsonb_build_array(oat));
  PERFORM set_config('test.recipe_oat_order',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);
  line := jsonb_set(jsonb_set(line,'{quantity}','"1"'),'{modifierIds}','[]');
  PERFORM set_config('test.recipe_milk_order',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);
  line := jsonb_set(line,'{modifierIds}',jsonb_build_array(soy));
  PERFORM set_config('test.recipe_unmapped_order',api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line))::text,true);
END;
$$;
RESET ROLE;

DO $$
DECLARE
  tenant uuid := current_setting('test.recipe_tenant')::uuid;
  branch uuid := current_setting('test.recipe_branch')::uuid;
  variant uuid := current_setting('test.recipe_variant')::uuid;
  oat_option uuid := current_setting('test.recipe_option')::uuid;
  warehouse uuid;
  milk uuid;
  oat uuid;
  unit uuid;
  recipe uuid;
  version uuid;
BEGIN
  SELECT id INTO STRICT unit FROM inventory.units WHERE code='EA';
  INSERT INTO inventory.warehouses (tenant_id,branch_id,code,name,kind,status)
  VALUES (tenant,branch,'REC','Almacén sintético','sale','active') RETURNING id INTO warehouse;
  INSERT INTO inventory.stock_items (tenant_id,sku,name,base_unit_id,kind,status)
  VALUES (tenant,'MILK-TEST','Leche',unit,'ingredient','active') RETURNING id INTO milk;
  INSERT INTO inventory.stock_items (tenant_id,sku,name,base_unit_id,kind,status)
  VALUES (tenant,'OAT-TEST','Avena',unit,'ingredient','active') RETURNING id INTO oat;
  INSERT INTO inventory.stock_balances (tenant_id,branch_id,warehouse_id,stock_item_id,qty)
  VALUES (tenant,branch,warehouse,milk,20),(tenant,branch,warehouse,oat,20);

  INSERT INTO inventory.recipes (tenant_id,variant_id,name) VALUES (tenant,variant,'Latte sintético') RETURNING id INTO recipe;
  INSERT INTO inventory.recipe_versions (tenant_id,recipe_id,revision,yield_qty)
  VALUES (tenant,recipe,1,2) RETURNING id INTO version;
  INSERT INTO inventory.recipe_lines (tenant_id,recipe_version_id,stock_item_id,unit_id,qty)
  VALUES (tenant,version,milk,unit,4);
  INSERT INTO inventory.modifier_recipe_adjustments (
    tenant_id,recipe_version_id,option_id,target_item_id,replacement_item_id,operation,qty,unit_id
  ) VALUES (tenant,version,oat_option,milk,oat,'replace',6,unit);
  UPDATE inventory.recipe_versions SET status='published',published_at=statement_timestamp() WHERE id=version;
  INSERT INTO inventory.pos_recipe_sources (tenant_id,branch_id,variant_id,recipe_version_id,warehouse_id)
  VALUES (tenant,branch,variant,version,warehouse);
  PERFORM set_config('test.recipe_published',version::text,true);
  BEGIN
    UPDATE inventory.recipe_lines SET qty=5 WHERE tenant_id=tenant AND recipe_version_id=version;
    RAISE EXCEPTION 'A published recipe component accepted an update';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'published_recipe_is_immutable' THEN RAISE; END IF;
  END;
END;
$$;

SET LOCAL ROLE authenticated;
DO $$
DECLARE
  tenant uuid := current_setting('test.recipe_tenant')::uuid;
  branch uuid := current_setting('test.recipe_branch')::uuid;
  oat_order uuid := current_setting('test.recipe_oat_order')::uuid;
  milk_order uuid := current_setting('test.recipe_milk_order')::uuid;
  operation_id uuid := '06110000-0000-4000-8000-000000000002';
  receipt jsonb;
BEGIN
  receipt := api.confirm_pos_order(tenant,branch,oat_order,1,operation_id);
  IF receipt->>'status' IS DISTINCT FROM 'confirmed'
    OR api.confirm_pos_order(tenant,branch,oat_order,1,operation_id) IS DISTINCT FROM receipt
    OR api.confirm_pos_order(tenant,branch,milk_order,1,gen_random_uuid())->>'status' IS DISTINCT FROM 'confirmed'
  THEN RAISE EXCEPTION 'Prepared orders did not confirm and replay'; END IF;

  BEGIN
    PERFORM api.confirm_pos_order(tenant,branch,current_setting('test.recipe_unmapped_order')::uuid,1,gen_random_uuid());
    RAISE EXCEPTION 'An ingredient substitution was inferred from an unmapped option';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'order_confirm_stock_source_required' THEN RAISE; END IF;
  END;
END;
$$;
RESET ROLE;

DO $$
DECLARE
  tenant uuid := current_setting('test.recipe_tenant')::uuid;
  oat_order uuid := current_setting('test.recipe_oat_order')::uuid;
  milk_order uuid := current_setting('test.recipe_milk_order')::uuid;
  version uuid := current_setting('test.recipe_published')::uuid;
  actual jsonb;
BEGIN
  SELECT jsonb_object_agg(l.order_id::text,jsonb_build_array(i.sku,r.qty,l.recipe_version_id)) INTO actual
  FROM inventory.stock_reservations r
  JOIN inventory.stock_balances b ON b.tenant_id=r.tenant_id AND b.branch_id=r.branch_id AND b.id=r.balance_id
  JOIN inventory.stock_items i ON i.tenant_id=b.tenant_id AND i.id=b.stock_item_id
  JOIN sales.order_lines l ON l.tenant_id=r.tenant_id AND l.branch_id=r.branch_id AND l.id=r.order_line_id
  WHERE r.tenant_id=tenant;
  IF actual IS DISTINCT FROM jsonb_build_object(oat_order::text,jsonb_build_array('OAT-TEST',6,version),
    milk_order::text,jsonb_build_array('MILK-TEST',2,version))
    OR (SELECT count(*) FROM inventory.stock_reservations WHERE tenant_id=tenant)<>2
    OR (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=tenant AND event_type='order.confirmed')<>2
    OR (SELECT count(*) FROM sales.order_lines WHERE tenant_id=tenant AND recipe_version_id=version)<>2 THEN
    RAISE EXCEPTION 'AT-11: the original ingredient was not replaced exactly or the recipe version was lost';
  END IF;
END;
$$;
ROLLBACK;

BEGIN;
SET LOCAL request.jwt.claims = :'catalog_claims_a';
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('05030000-0000-4000-8000-000000000003',
    'Price lists company', 'catalog-lists-a', 'Sucursal A', 'MXN', 'America/Tijuana', '04:00') info
)
SELECT set_config('test.lists_tenant', info ->> 'tenantId', true),
       set_config('test.lists_branch', info ->> 'branchId', true) FROM onboard;

DO $$
DECLARE
  tenant uuid := current_setting('test.lists_tenant')::uuid;
  branch uuid := current_setting('test.lists_branch')::uuid;
  category uuid;
  product uuid;
  variant uuid;
  list_one uuid;
  list_two uuid;
  conflict_list uuid;
  one_price uuid;
  two_price uuid;
  base_price uuid;
  start_at timestamptz := statement_timestamp() + interval '1 day';
  midpoint timestamptz := statement_timestamp() + interval '2 days';
  end_at timestamptz := statement_timestamp() + interval '3 days';
  late_time timestamptz := statement_timestamp() + interval '4 days';
BEGIN
  category := api.create_catalog_item(tenant,'categories','Bebidas');
  product := api.create_catalog_item(tenant,'products','Latte',category,'LATTE','prepared');
  variant := api.create_catalog_item(tenant,'variants','Grande',product,'LATTE-G');
  base_price := api.schedule_variant_revision(tenant,variant,NULL,1,start_at,'MXN','50.00');
  list_one := api.configure_price_list(tenant,'list','Promoción A','MXN',10,start_at,end_at);
  list_two := api.configure_price_list(tenant,'list','Promoción B','MXN',20,midpoint,end_at);
  conflict_list := api.configure_price_list(tenant,'list','Promoción C','MXN',10,midpoint,late_time);
  PERFORM set_config('test.lists_item', list_one::text, true);
  PERFORM set_config('test.lists_variant', variant::text, true);
  one_price := api.configure_price_list(tenant,'assign',p_list_id=>list_one,p_branch_id=>branch,
    p_variant_id=>variant,p_expected_version=>2,p_amount=>'45.25');
  two_price := api.configure_price_list(tenant,'assign',p_list_id=>list_two,p_branch_id=>branch,
    p_variant_id=>variant,p_expected_version=>3,p_amount=>'42.75');
  BEGIN
    PERFORM api.configure_price_list(tenant,'assign',p_list_id=>conflict_list,p_branch_id=>branch,
      p_variant_id=>variant,p_expected_version=>4,p_amount=>'39.00');
    RAISE EXCEPTION 'Overlapping equal-priority prices were accepted';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'price_list_priority_conflict' THEN RAISE; END IF;
  END;
  IF NOT EXISTS (SELECT FROM api.resolve_variant_settings(tenant,variant,branch,'MXN','pos',start_at)
                WHERE price_id=one_price AND amount='45.250000')
     OR NOT EXISTS (SELECT FROM api.resolve_variant_settings(tenant,variant,branch,'MXN','pos',midpoint)
                WHERE price_id=two_price AND amount='42.750000')
     OR NOT EXISTS (SELECT FROM api.resolve_variant_settings(tenant,variant,branch,'MXN','pos',end_at)
                WHERE price_id=base_price AND amount='50.000000')
     OR (SELECT version FROM api.my_catalog_variants WHERE id=variant)<>'4'
     OR (SELECT count(*) FROM api.my_branch_list_prices WHERE variant_id=variant)<>2 THEN
    RAISE EXCEPTION 'Priority, expiration or version rollback were incorrect';
  END IF;
END;
$$;
RESET ROLE;
SET LOCAL request.jwt.claims = :'catalog_claims_b';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  IF EXISTS (SELECT FROM api.my_price_lists WHERE id=current_setting('test.lists_item')::uuid)
     OR EXISTS (SELECT FROM api.my_branch_list_prices WHERE variant_id=current_setting('test.lists_variant')::uuid) THEN
    RAISE EXCEPTION 'Another company read the price list';
  END IF;
END;
$$;
RESET ROLE;
ROLLBACK;

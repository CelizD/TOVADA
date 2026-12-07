BEGIN;
SET LOCAL request.jwt.claims = :'catalog_claims_a';
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('05040000-0000-4000-8000-000000000002',
    'Publication company', 'catalog-publication-a', 'Sucursal A', 'MXN', 'America/Tijuana', '04:00') info
)
SELECT set_config('test.publication_tenant', info ->> 'tenantId', true),
       set_config('test.publication_branch', info ->> 'branchId', true)
FROM onboard;
DO $$
DECLARE
  tenant uuid := current_setting('test.publication_tenant')::uuid;
  branch uuid := current_setting('test.publication_branch')::uuid;
  category uuid;
  product uuid;
  variant uuid;
  rule uuid;
  effective timestamptz := statement_timestamp();
BEGIN
  category := api.create_catalog_item(tenant,'categories','Bebidas');
  product := api.create_catalog_item(tenant,'products','Latte',category,'LATTE','prepared');
  variant := api.create_catalog_item(tenant,'variants','Grande',product,'LATTE-G');
  rule := api.create_publication_tax_rule(tenant,'DEMO-EXENTO','Regla sintética','Solo pruebas','exempt','0',false);
  PERFORM set_config('test.publication_rule', rule::text, true);
  PERFORM set_config('test.publication_variant', variant::text, true);
  BEGIN
    PERFORM api.create_publication_tax_rule(tenant,'INVALID','Regla inválida','Solo pruebas','exempt','0.05',false);
    RAISE EXCEPTION 'An exempt rule was allowed to charge a nonzero rate';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  BEGIN
    PERFORM api.publish_variant(tenant,branch,variant,1,rule,'pos');
    RAISE EXCEPTION 'A draft category was accepted for publication';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN
    IF SQLERRM <> 'catalog_publish_category_inactive' THEN RAISE; END IF;
  END;
  PERFORM api.change_catalog_lifecycle(tenant,'categories',category,1,'activate');
  BEGIN
    PERFORM api.publish_variant(tenant,branch,variant,1,rule,'pos');
    RAISE EXCEPTION 'Variant was published before having a sellable offer';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN
    IF SQLERRM <> 'catalog_publish_offer_missing' THEN RAISE; END IF;
  END;
  PERFORM api.schedule_variant_revision(tenant,variant,NULL,1,effective,'MXN','55.50');
  PERFORM api.schedule_variant_revision(tenant,variant,branch,2,effective,p_channel=>'pos',p_enabled=>true);
  BEGIN
    PERFORM api.publish_variant(tenant,branch,variant,3,rule,'web');
    RAISE EXCEPTION 'Web publication succeeded without web availability';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN
    IF SQLERRM <> 'catalog_publish_offer_missing' THEN RAISE; END IF;
  END;

  IF api.publish_variant(tenant,branch,variant,3,rule,'pos') <> variant THEN
    RAISE EXCEPTION 'Expected the valid variant to publish';
  END IF;
  IF NOT EXISTS (SELECT FROM api.my_catalog_variants WHERE id = variant AND status = 'active' AND version = '4')
     OR NOT EXISTS (SELECT FROM api.my_catalog_products WHERE id = product AND status = 'active' AND version = '2')
     OR NOT EXISTS (SELECT FROM api.my_catalog_tax_rules WHERE id = rule AND kind = 'exempt' AND rate = '0.00000000') THEN
    RAISE EXCEPTION 'Publication did not persist the expected statuses and rule version';
  END IF;
  BEGIN
    PERFORM api.change_catalog_lifecycle(tenant,'categories',category,2,'archive');
    RAISE EXCEPTION 'A category with a published product was archived';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM <> 'catalog_category_in_use' THEN RAISE; END IF;
  END;
END;
$$;
RESET ROLE;
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT FROM ops.audit_events
    WHERE resource_id = current_setting('test.publication_variant')::uuid
      AND action = 'catalog.variant.publish'
      AND changes ?& ARRAY['price_id','tax_version_id','channel']
  ) THEN
    RAISE EXCEPTION 'Publication did not retain its audit evidence';
  END IF;
END;
$$;
SET LOCAL request.jwt.claims = :'catalog_claims_b';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  IF EXISTS (SELECT FROM api.my_catalog_tax_rules WHERE id = current_setting('test.publication_rule')::uuid) THEN
    RAISE EXCEPTION 'Fiscal rules leaked across tenants';
  END IF;
END;
$$;
RESET ROLE;
ROLLBACK;

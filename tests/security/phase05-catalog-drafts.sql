BEGIN;
SET LOCAL request.jwt.claims = :'catalog_claims_a';
SET LOCAL ROLE authenticated;
SELECT set_config('test.catalog_a', api.onboard_company(
  '05010000-0000-4000-8000-000000000001', 'Catalog A', 'catalog-draft-a',
  'Sucursal A', 'MXN', 'America/Tijuana', '04:00') ->> 'tenantId', true);
DO $$
DECLARE
  tenant uuid := current_setting('test.catalog_a')::uuid;
  category uuid;
  product uuid;
  variant uuid;
BEGIN
  category := api.create_catalog_item(tenant, 'categories', 'Bebidas');
  PERFORM set_config('test.catalog_category_a', category::text, true);
  PERFORM api.create_catalog_item(tenant, 'categories', 'Cafés', category);
  product := api.create_catalog_item(tenant, 'products', 'Latte', category, ' latte ', 'prepared', 'Café con leche');
  variant := api.create_catalog_item(tenant, 'variants', 'Grande', product, 'latte-g');
  BEGIN
    PERFORM api.create_catalog_item(tenant, 'variants', 'Duplicado', product, 'LATTE');
    RAISE EXCEPTION 'Duplicate SKU was accepted';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  IF NOT EXISTS (SELECT FROM api.my_catalog_categories WHERE id = category AND status = 'draft')
     OR NOT EXISTS (SELECT FROM api.my_catalog_products WHERE id = product AND sku = 'LATTE' AND status = 'draft')
     OR NOT EXISTS (SELECT FROM api.my_catalog_variants WHERE id = variant AND sku = 'LATTE-G' AND status = 'draft')
     OR (SELECT count(*) FROM catalog.variants WHERE tenant_id = tenant) <> 1 THEN
    RAISE EXCEPTION 'Expected draft projections and atomic SKU reservation';
  END IF;
  IF has_table_privilege('authenticated', 'catalog.products', 'INSERT,UPDATE,DELETE')
     OR has_function_privilege('anon', 'api.create_catalog_item(uuid,text,text,uuid,text,text,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Unexpected catalog privileges';
  END IF;
END;
$$;
RESET ROLE;

SET LOCAL request.jwt.claims = :'catalog_claims_b';
SET LOCAL ROLE authenticated;
SELECT set_config('test.catalog_b', api.onboard_company(
  '05010000-0000-4000-8000-000000000002', 'Catalog B', 'catalog-draft-b',
  'Sucursal B', 'MXN', 'America/Tijuana', '04:00') ->> 'tenantId', true);
DO $$
DECLARE
  tenant_a uuid := current_setting('test.catalog_a')::uuid;
  tenant_b uuid := current_setting('test.catalog_b')::uuid;
  category_a uuid := current_setting('test.catalog_category_a')::uuid;
  category_b uuid;
BEGIN
  IF EXISTS (SELECT FROM api.my_catalog_categories WHERE tenant_id = tenant_a)
     OR EXISTS (SELECT FROM api.my_catalog_products WHERE tenant_id = tenant_a)
     OR EXISTS (SELECT FROM api.my_catalog_variants WHERE tenant_id = tenant_a) THEN
    RAISE EXCEPTION 'Catalog leaked across tenants';
  END IF;
  BEGIN
    PERFORM api.create_catalog_item(tenant_a, 'categories', 'Forbidden');
    RAISE EXCEPTION 'Cross-tenant creation was accepted';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM api.create_catalog_item(tenant_b, 'products', 'Latte', category_a, 'LATTE', 'prepared');
    RAISE EXCEPTION 'Catalog linked a category from another tenant';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  category_b := api.create_catalog_item(tenant_b, 'categories', 'Bebidas');
  PERFORM api.create_catalog_item(tenant_b, 'products', 'Latte', category_b, 'LATTE', 'prepared');
  IF (SELECT count(*) FROM api.my_catalog_products WHERE tenant_id = tenant_b AND sku = 'LATTE') <> 1 THEN
    RAISE EXCEPTION 'Independent tenants cannot reuse the same SKU';
  END IF;
END;
$$;
RESET ROLE;
ROLLBACK;

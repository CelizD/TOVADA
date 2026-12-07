BEGIN;
SET LOCAL request.jwt.claims = :'catalog_claims_a';
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('05040000-0000-4000-8000-000000000001',
    'Lifecycle company', 'catalog-lifecycle-a', 'Sucursal A', 'MXN', 'America/Tijuana', '04:00') AS info
)
SELECT set_config('test.lifecycle_tenant', info ->> 'tenantId', true),
       set_config('test.lifecycle_branch', info ->> 'branchId', true)
FROM onboard;

DO $$
DECLARE
  tenant uuid := current_setting('test.lifecycle_tenant')::uuid;
  branch uuid := current_setting('test.lifecycle_branch')::uuid;
  parent uuid;
  child uuid;
  product uuid;
  variant uuid;
  effective timestamptz := now() + interval '1 day';
BEGIN
  parent := api.create_catalog_item(tenant, 'categories', 'Bebidas');
  child := api.create_catalog_item(tenant, 'categories', 'Café', parent);
  PERFORM set_config('test.lifecycle_category', parent::text, true);
  BEGIN
    PERFORM api.change_catalog_lifecycle(tenant, 'categories', child, 1, 'activate');
    RAISE EXCEPTION 'A child with an inactive parent was activated';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  IF api.change_catalog_lifecycle(tenant, 'categories', parent, 1, 'activate') <> '2'
     OR api.change_catalog_lifecycle(tenant, 'categories', child, 1, 'activate') <> '2' THEN
    RAISE EXCEPTION 'Expected category revisions';
  END IF;
  BEGIN
    PERFORM api.change_catalog_lifecycle(tenant, 'categories', parent, 2, 'archive');
    RAISE EXCEPTION 'A parent with an active child was archived';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;

  product := api.create_catalog_item(tenant, 'products', 'Latte', child, 'LATTE', 'prepared');
  variant := api.create_catalog_item(tenant, 'variants', 'Grande', product, 'LATTE-G');
  PERFORM api.schedule_variant_revision(tenant, variant, NULL, 1, effective, 'MXN', '50.00');
  BEGIN
    PERFORM api.change_catalog_lifecycle(tenant, 'products', product, 1, 'activate');
    RAISE EXCEPTION 'Product was activated without publication checks';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  IF api.change_catalog_lifecycle(tenant, 'products', product, 1, 'archive') <> '2' THEN
    RAISE EXCEPTION 'Product did not advance when archived';
  END IF;
  IF NOT EXISTS (SELECT FROM api.my_catalog_products WHERE id = product AND sku = 'LATTE' AND status = 'archived')
     OR NOT EXISTS (SELECT FROM api.my_variant_prices WHERE variant_id = variant AND amount = '50.000000')
     OR EXISTS (SELECT FROM api.resolve_variant_settings(tenant, variant, branch, 'MXN', 'pos', effective)) THEN
    RAISE EXCEPTION 'Archived product lost history or retained offer resolution';
  END IF;

  BEGIN
    PERFORM api.create_catalog_item(tenant, 'products', 'Latte duplicado', child, 'LATTE', 'prepared');
    RAISE EXCEPTION 'Archived SKU was reused';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  BEGIN
    PERFORM api.create_catalog_item(tenant, 'variants', 'Otra variante', product, 'LATTE-L');
    RAISE EXCEPTION 'A variant linked to an archived parent';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  BEGIN
    PERFORM api.schedule_variant_revision(tenant, variant, NULL, 2, effective + interval '1 day', 'MXN', '60.00');
    RAISE EXCEPTION 'An archived product accepted new price revisions';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
END;
$$;

RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM ops.audit_events
    WHERE tenant_id = current_setting('test.lifecycle_tenant')::uuid AND reason_code = 'catalog_lifecycle') <> 3 THEN
    RAISE EXCEPTION 'Lifecycle history does not match the accepted transitions';
  END IF;
END;
$$;
SET LOCAL request.jwt.claims = :'catalog_claims_b';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  BEGIN
    PERFORM api.change_catalog_lifecycle(current_setting('test.lifecycle_tenant')::uuid, 'categories',
      current_setting('test.lifecycle_category')::uuid, 2, 'archive');
    RAISE EXCEPTION 'Another tenant changed catalog lifecycle';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
RESET ROLE;
ROLLBACK;

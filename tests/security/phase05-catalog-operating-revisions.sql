BEGIN;
SET LOCAL request.jwt.claims = :'catalog_claims_a';
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company(
    '05030000-0000-4000-8000-000000000001', 'Pricing company', 'catalog-pricing-a',
    'Sucursal A', 'MXN', 'America/Tijuana', '04:00') AS info
)
SELECT set_config('test.prices_tenant', info ->> 'tenantId', true),
       set_config('test.prices_branch', info ->> 'branchId', true)
FROM onboard;

DO $$
DECLARE
  tenant uuid := current_setting('test.prices_tenant')::uuid;
  branch uuid := current_setting('test.prices_branch')::uuid;
  category uuid;
  product uuid;
  variant uuid;
  base_price uuid;
  branch_price uuid;
  first_date timestamptz := now() + interval '1 day';
  second_date timestamptz := now() + interval '2 days';
  third_date timestamptz := now() + interval '3 days';
BEGIN
  category := api.create_catalog_item(tenant, 'categories', 'Bebidas');
  product := api.create_catalog_item(tenant, 'products', 'Latte', category, 'LATTE', 'prepared');
  variant := api.create_catalog_item(tenant, 'variants', 'Grande', product, 'LATTE-G');
  PERFORM set_config('test.prices_variant', variant::text, true);
  base_price := api.schedule_variant_revision(tenant, variant, NULL, 1, first_date, 'MXN', '55.50');
  branch_price := api.schedule_variant_revision(tenant, variant, branch, 2, second_date, 'MXN', '59.00');

  BEGIN
    PERFORM api.schedule_variant_revision(tenant, variant, branch, 3, second_date, 'MXN', '60.00');
    RAISE EXCEPTION 'Ambiguous price at the same instant was accepted';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  BEGIN
    PERFORM api.schedule_variant_revision(tenant, variant, branch, 3, now() - interval '1 minute', 'MXN', '60.00');
    RAISE EXCEPTION 'Retroactive price was accepted';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  BEGIN
    PERFORM api.schedule_variant_revision(tenant, variant, branch, 3, third_date, 'MXN', '60.000');
    RAISE EXCEPTION 'Invalid price scale was accepted';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;

  PERFORM api.schedule_variant_revision(tenant, variant, branch, 3, second_date, p_channel => 'pos', p_enabled => true);
  PERFORM api.schedule_variant_revision(tenant, variant, branch, 4, third_date, 'MXN');
  IF NOT EXISTS (
    SELECT FROM api.resolve_variant_settings(tenant, variant, branch, 'MXN', 'pos', first_date)
    WHERE price_id = base_price AND amount = '55.500000' AND NOT enabled
  ) OR NOT EXISTS (
    SELECT FROM api.resolve_variant_settings(tenant, variant, branch, 'MXN', 'pos', second_date)
    WHERE price_id = branch_price AND amount = '59.000000' AND enabled
  ) OR NOT EXISTS (
    SELECT FROM api.resolve_variant_settings(tenant, variant, branch, 'MXN', 'web', third_date)
    WHERE price_id = base_price AND amount = '55.500000' AND NOT enabled
  ) OR NOT EXISTS (
    SELECT FROM api.resolve_variant_settings(tenant, variant, branch, 'USD', 'pos', third_date)
    WHERE price_id IS NULL AND amount IS NULL AND enabled
  ) THEN
    RAISE EXCEPTION 'Expected effective price, fallback and scope isolation';
  END IF;
  IF has_table_privilege('authenticated', 'catalog.variant_price_revisions', 'INSERT,UPDATE,DELETE')
     OR (SELECT version FROM api.my_catalog_variants WHERE id = variant) <> '5' THEN
    RAISE EXCEPTION 'Expected append-only writes and aggregate version';
  END IF;
END;
$$;
RESET ROLE;

DO $$
BEGIN
  IF (SELECT count(*) FROM ops.audit_events
      WHERE resource_id = current_setting('test.prices_variant')::uuid
        AND resource_type = 'variants' AND action IN ('catalog.price.schedule', 'catalog.availability.schedule')) <> 4 THEN
    RAISE EXCEPTION 'Expected exactly one audit event per accepted revision';
  END IF;
END;
$$;
SET LOCAL request.jwt.claims = :'catalog_claims_b';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  IF EXISTS (SELECT FROM api.my_variant_prices WHERE variant_id = current_setting('test.prices_variant')::uuid)
     OR EXISTS (SELECT FROM api.my_variant_availability WHERE variant_id = current_setting('test.prices_variant')::uuid) THEN
    RAISE EXCEPTION 'Pricing or availability leaked across tenants';
  END IF;
END;
$$;
RESET ROLE;
ROLLBACK;

BEGIN;
SET LOCAL request.jwt.claims = :'catalog_claims_a';
SET LOCAL ROLE authenticated;
SELECT set_config('test.modifier_tenant', api.onboard_company(
  '05020000-0000-4000-8000-000000000001', 'Modifier A', 'catalog-modifier-a',
  'Sucursal A', 'MXN', 'America/Tijuana', '04:00') ->> 'tenantId', true);
DO $$
DECLARE
  tenant uuid := current_setting('test.modifier_tenant')::uuid;
  category uuid;
  product uuid;
  milk uuid;
  other_group uuid;
  regular uuid;
  oat uuid;
  other_option uuid;
BEGIN
  category := api.create_catalog_item(tenant, 'categories', 'Bebidas');
  product := api.create_catalog_item(tenant, 'products', 'Latte', category, 'LATTE', 'prepared');
  BEGIN
    PERFORM api.configure_modifier(tenant, 'group', p_name => 'No válido', p_min => 3, p_max => 2);
    RAISE EXCEPTION 'Invalid limits were accepted';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;

  milk := api.configure_modifier(tenant, 'group', p_name => 'Leche', p_min => 1, p_max => 2);
  PERFORM set_config('test.modifier_group', milk::text, true);
  regular := api.configure_modifier(tenant, 'option', milk, 1, 'Entera', p_delta => '0.00', p_currency => 'MXN');
  oat := api.configure_modifier(tenant, 'option', milk, 2, 'Avena', p_delta => '8.25', p_currency => 'MXN');
  other_group := api.configure_modifier(tenant, 'group', p_name => 'Jarabe', p_min => 0, p_max => 1);
  other_option := api.configure_modifier(tenant, 'option', other_group, 1, 'Vainilla', p_delta => '5.00', p_currency => 'MXN');

  BEGIN
    PERFORM api.configure_modifier(tenant, 'exclude', milk, 3, p_first => regular, p_second => other_option);
    RAISE EXCEPTION 'Cross-group exclusion was accepted';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  IF api.check_modifier_selection(tenant, milk, ARRAY[]::uuid[])
     OR NOT api.check_modifier_selection(tenant, milk, ARRAY[regular, oat])
     OR api.check_modifier_selection(tenant, milk, ARRAY[regular, regular, oat])
     OR api.check_modifier_selection(tenant, milk, ARRAY[other_option])
     OR NOT api.check_modifier_selection(tenant, other_group, ARRAY[]::uuid[]) THEN
    RAISE EXCEPTION 'Selection limits or membership were not enforced';
  END IF;

  PERFORM api.configure_modifier(tenant, 'exclude', milk, 3, p_first => regular, p_second => oat);
  BEGIN
    PERFORM api.configure_modifier(tenant, 'exclude', milk, 4, p_first => oat, p_second => regular);
    RAISE EXCEPTION 'Reverse duplicate exclusion was accepted';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  IF api.check_modifier_selection(tenant, milk, ARRAY[oat, regular])
     OR NOT api.check_modifier_selection(tenant, milk, ARRAY[oat]) THEN
    RAISE EXCEPTION 'Mutual exclusion was not enforced';
  END IF;

  PERFORM api.configure_modifier(tenant, 'assign', milk, 4, p_first => product);
  BEGIN
    PERFORM api.configure_modifier(tenant, 'option', milk, 4, 'Obsoleta', p_delta => '0', p_currency => 'MXN');
    RAISE EXCEPTION 'Stale group revision was accepted';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  IF NOT EXISTS (SELECT FROM api.my_modifier_groups WHERE id = milk AND version = '5' AND status = 'draft')
     OR NOT EXISTS (SELECT FROM api.my_modifier_options WHERE id = oat AND price_delta = '8.250000')
     OR NOT EXISTS (SELECT FROM api.my_product_modifier_groups WHERE product_id = product AND group_id = milk)
     OR (SELECT count(*) FROM api.my_modifier_options WHERE group_id = milk) <> 2 THEN
    RAISE EXCEPTION 'Modifier changes, exact price or atomic revision not preserved';
  END IF;
END;
$$;
RESET ROLE;
SET LOCAL request.jwt.claims = :'catalog_claims_b';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  tenant uuid := current_setting('test.modifier_tenant')::uuid;
  group_id uuid := current_setting('test.modifier_group')::uuid;
BEGIN
  IF EXISTS (SELECT FROM api.my_modifier_groups WHERE id = group_id)
     OR api.check_modifier_selection(tenant, group_id, ARRAY[]::uuid[]) THEN
    RAISE EXCEPTION 'Another company accessed modifier drafts';
  END IF;
  BEGIN
    PERFORM api.configure_modifier(tenant, 'group', p_name => 'Sin permiso', p_min => 0, p_max => 1);
    RAISE EXCEPTION 'Another company modified the catalog';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
RESET ROLE;
ROLLBACK;

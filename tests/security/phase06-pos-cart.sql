BEGIN;
SET LOCAL request.jwt.claims = :'catalog_claims_a';
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('06010000-0000-4000-8000-000000000001',
    'POS company', 'pos-cart-a', 'Sucursal A', 'MXN', 'America/Tijuana', '04:00') info
)
SELECT set_config('test.pos_tenant', info ->> 'tenantId', true),
       set_config('test.pos_branch', info ->> 'branchId', true) FROM onboard;

DO $$
DECLARE
  tenant uuid := current_setting('test.pos_tenant')::uuid;
  branch uuid := current_setting('test.pos_branch')::uuid;
  category uuid;
  product uuid;
  variant uuid;
  group_id uuid;
  option_id uuid;
  rule uuid;
  at_now timestamptz := statement_timestamp();
  line jsonb;
  result jsonb;
BEGIN
  category := api.create_catalog_item(tenant,'categories','Bebidas');
  PERFORM api.change_catalog_lifecycle(tenant,'categories',category,1,'activate');
  product := api.create_catalog_item(tenant,'products','Latte',category,'LATTE','prepared');
  variant := api.create_catalog_item(tenant,'variants','Grande',product,'LATTE-G');
  group_id := api.configure_modifier(tenant,'group',p_name=>'Leche',p_min=>1,p_max=>1);
  option_id := api.configure_modifier(tenant,'option',group_id,1,'Avena',p_delta=>'2.00',p_currency=>'MXN');
  PERFORM api.configure_modifier(tenant,'assign',group_id,2,p_first=>product);
  rule := api.create_publication_tax_rule(tenant,'DEMO-TRASLADO','Regla sintética','Solo pruebas','transfer','0.16',false);
  PERFORM api.schedule_variant_revision(tenant,variant,NULL,1,at_now,'MXN','50.00');
  PERFORM api.schedule_variant_revision(tenant,variant,branch,2,at_now,p_channel=>'pos',p_enabled=>true);
  IF EXISTS (SELECT FROM api.pos_cart_catalog(tenant,branch)) THEN
    RAISE EXCEPTION 'The POS displayed an unpublished product';
  END IF;
  PERFORM api.publish_variant(tenant,branch,variant,3,rule,'pos');
  IF NOT EXISTS (SELECT FROM api.pos_cart_catalog(tenant,branch) WHERE id=variant AND sku='LATTE-G') THEN
    RAISE EXCEPTION 'The published offer is missing from the POS catalog';
  END IF;

  line := jsonb_build_object('id','06010000-0000-4000-8000-000000000002',
    'variantId',variant,'quantity','2','modifierIds',jsonb_build_array(option_id));
  result := api.pos_quote_inputs(tenant,branch,jsonb_build_array(line));
  IF result->>'currency' <> 'MXN'
     OR result->'lines'->0->>'unitPrice' <> '50.000000'
     OR result->'lines'->0->'unitModifierAmounts' <> '["2.000000"]'::jsonb
     OR result->'lines'->0->'tax' <> '{"rate":"0.16000000","inclusive":false}'::jsonb THEN
    RAISE EXCEPTION 'The POS did not source its price and fiscal inputs from the server';
  END IF;
  BEGIN
    PERFORM api.pos_quote_inputs(tenant,branch,jsonb_build_array(line || '{"modifierIds":[]}'::jsonb));
    RAISE EXCEPTION 'The POS accepted a missing required option';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN
    IF SQLERRM<>'pos_quote_modifiers_invalid' THEN RAISE; END IF;
  END;
  PERFORM api.change_catalog_lifecycle(tenant,'variants',variant,4,'archive');
  BEGIN
    PERFORM api.pos_quote_inputs(tenant,branch,jsonb_build_array(line));
    RAISE EXCEPTION 'The POS quoted an archived variant';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN
    IF SQLERRM<>'pos_quote_unavailable' THEN RAISE; END IF;
  END;
END;
$$;
RESET ROLE;
SET LOCAL request.jwt.claims = :'catalog_claims_b';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  tenant uuid := current_setting('test.pos_tenant')::uuid;
  branch uuid := current_setting('test.pos_branch')::uuid;
BEGIN
  IF EXISTS (SELECT FROM api.pos_cart_catalog(tenant,branch)) THEN
    RAISE EXCEPTION 'Another company read the POS catalog';
  END IF;
  BEGIN
    PERFORM api.pos_quote_inputs(tenant,branch,'[]');
    RAISE EXCEPTION 'Another company ran a POS quote';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
RESET ROLE;
ROLLBACK;

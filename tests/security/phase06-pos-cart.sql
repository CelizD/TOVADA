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
  draft uuid;
  api_draft uuid;
  api_key uuid := '06010000-0000-4000-8000-000000000009';
  saved jsonb;
  edit_key uuid := '06010000-0000-4000-8000-000000000005';
  draft_key uuid := '06010000-0000-4000-8000-000000000003';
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

  IF NOT EXISTS (SELECT FROM api.pos_search_catalog(tenant,branch,NULL,'latte-g') WHERE id=variant)
    OR EXISTS (SELECT FROM api.pos_search_catalog(tenant,branch,NULL,'NOT AVAILABLE')) THEN
    RAISE EXCEPTION 'POS catalog search did not match SKU or suppress unrelated variants';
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
  draft := api.save_order_draft(tenant,branch,draft_key,jsonb_build_array(line));
  PERFORM set_config('test.pos_draft',draft::text,true);
  saved := api.pos_order_draft(tenant,branch,draft);
  IF saved IS NULL OR saved->>'status'<>'draft' OR saved->>'version'<>'1'
    OR saved->'lines'->0->>'name'<>'Latte · Grande'
    OR saved->'lines'->0->>'unitPrice'<>'50.000000'
    OR saved->'lines'->0->'modifiers'->0->>'name'<>'Avena'
    OR saved->'lines'->0->>'taxVersionId' IS NULL
    OR saved->'lines'->0->>'priceId' IS NULL
    OR (SELECT count(*) FROM api.pos_order_drafts(tenant,branch))<>1 THEN
    RAISE EXCEPTION 'The persistent draft did not freeze the validated offer';
  END IF;
  IF api.save_order_draft(tenant,branch,draft_key,
      jsonb_build_array(line || '{"quantity":"2.000","price":"0.01"}'::jsonb)) IS DISTINCT FROM draft THEN
    RAISE EXCEPTION 'Retry with the same effective request created another draft';
  END IF;
  BEGIN
    PERFORM api.save_order_draft(tenant,branch,draft_key,jsonb_build_array(line || '{"quantity":"3"}'));
    RAISE EXCEPTION 'A conflicting idempotency key was accepted';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  BEGIN
    PERFORM api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line,line));
    RAISE EXCEPTION 'A duplicate order line was accepted';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  BEGIN
    PERFORM api.save_order_draft(tenant,branch,gen_random_uuid(),
      jsonb_build_array(line || '{"quantity":"99999999999999"}'));
    RAISE EXCEPTION 'An unrepresentable quote was persisted';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  BEGIN
    UPDATE sales.order_lines SET snapshot='{}' WHERE order_id=draft;
    RAISE EXCEPTION 'The caller received a direct write grant on snapshots';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  IF api.edit_order_draft(tenant,branch,draft,1,edit_key,
      jsonb_build_array(line || '{"quantity":"3"}')) IS DISTINCT FROM '2' THEN
    RAISE EXCEPTION 'The draft was not edited to version 2';
  END IF;
  IF api.edit_order_draft(tenant,branch,draft,1,edit_key,
      jsonb_build_array(line || '{"quantity":"3.000"}')) IS DISTINCT FROM '2' THEN
    RAISE EXCEPTION 'Retry did not replay the original edit version';
  END IF;
  BEGIN
    PERFORM api.edit_order_draft(tenant,branch,draft,1,gen_random_uuid(),jsonb_build_array(line));
    RAISE EXCEPTION 'A stale draft version was written';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'order_draft_version_conflict' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM api.edit_order_draft(tenant,branch,draft,1,edit_key,jsonb_build_array(line));
    RAISE EXCEPTION 'A reused edit key accepted different content';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN
    IF SQLERRM<>'order_draft_conflict' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM api.edit_order_draft(tenant,branch,draft,2,gen_random_uuid(),
      jsonb_build_array(line || '{"modifierIds":[]}'));
    RAISE EXCEPTION 'The edit accepted an invalid replacement';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  saved := api.pos_order_draft(tenant,branch,draft);
  IF saved->>'version'<>'2' OR saved->'lines'->0->>'quantity'<>'3' THEN
    RAISE EXCEPTION 'The draft was changed by a failed command';
  END IF;

  BEGIN
    BEGIN
      PERFORM api.create_pos_order(tenant,branch,api_key,jsonb_build_array(line),'USD');
      RAISE EXCEPTION 'An incompatible order currency was accepted';
    EXCEPTION WHEN SQLSTATE 'PT422' THEN
      IF SQLERRM<>'order_draft_currency_mismatch' THEN RAISE; END IF;
    END;
    api_draft := api.create_pos_order(tenant,branch,api_key,jsonb_build_array(line),'MXN');
    IF api_draft IS NULL OR api_draft IS DISTINCT FROM api.create_pos_order(tenant,branch,api_key,jsonb_build_array(line),'MXN')
      OR (SELECT count(*) FROM api.list_pos_orders(tenant,branch,2,NULL,NULL))<>2 THEN
      RAISE EXCEPTION 'HTTP order persistence and replay did not share the draft store';
    END IF;
    BEGIN
      PERFORM api.create_pos_order(tenant,branch,api_key,jsonb_build_array(line),'USD');
      RAISE EXCEPTION 'Changing the currency reused an idempotency key';
    EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
    END;
    IF NOT EXISTS (
      SELECT FROM api.list_pos_orders(tenant,branch,1,NULL,NULL) first
      CROSS JOIN LATERAL api.list_pos_orders(tenant,branch,1,first.created_at,first.id) second
      WHERE first.id<>second.id
    ) THEN RAISE EXCEPTION 'Order list did not advance with the keyset cursor'; END IF;
    RAISE EXCEPTION 'rollback_test_order' USING ERRCODE='PT499';
  EXCEPTION WHEN SQLSTATE 'PT499' THEN NULL;
  END;

  PERFORM api.change_catalog_lifecycle(tenant,'variants',variant,4,'archive');
  IF api.pos_order_draft(tenant,branch,draft) IS DISTINCT FROM saved OR
      api.save_order_draft(tenant,branch,draft_key,jsonb_build_array(line)) IS DISTINCT FROM draft THEN
    RAISE EXCEPTION 'Archival changed a saved snapshot or its retry result';
  END IF;
  BEGIN
    PERFORM api.save_order_draft(tenant,branch,gen_random_uuid(),jsonb_build_array(line));
    RAISE EXCEPTION 'An archived variant was accepted for a new draft';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN NULL;
  END;
  IF (SELECT count(*) FROM api.pos_order_drafts(tenant,branch))<>1 THEN
    RAISE EXCEPTION 'A failed draft left partial state';
  END IF;
  BEGIN
    PERFORM api.pos_quote_inputs(tenant,branch,jsonb_build_array(line));
    RAISE EXCEPTION 'The POS quoted an archived variant';
  EXCEPTION WHEN SQLSTATE 'PT422' THEN
    IF SQLERRM<>'pos_quote_unavailable' THEN RAISE; END IF;
  END;
END;
$$;
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM sales.order_revisions
      WHERE order_id=current_setting('test.pos_draft')::uuid)<>1
    OR NOT EXISTS (SELECT FROM sales.order_revisions
      WHERE order_id=current_setting('test.pos_draft')::uuid AND version=1
        AND previous_lines->0->>'quantity'='2') THEN
    RAISE EXCEPTION 'The prior draft snapshot was not retained';
  END IF;
END;
$$;
SET LOCAL request.jwt.claims = :'catalog_claims_b';
SET LOCAL ROLE authenticated;
SELECT api.onboard_company('06010000-0000-4000-8000-000000000004',
  'Other POS company', 'pos-cart-b', 'Sucursal B', 'MXN', 'America/Tijuana', '04:00');
DO $$
DECLARE
  tenant uuid := current_setting('test.pos_tenant')::uuid;
  branch uuid := current_setting('test.pos_branch')::uuid;
BEGIN
  IF api.pos_order_draft(tenant,branch,current_setting('test.pos_draft')::uuid) IS NOT NULL
    OR EXISTS (SELECT FROM api.pos_order_drafts(tenant,branch)) THEN
    RAISE EXCEPTION 'Another company read persisted order data';
  END IF;
  BEGIN
    PERFORM api.save_order_draft(tenant,branch,'06010000-0000-4000-8000-000000000003','[]');
    RAISE EXCEPTION 'Another company reused a draft key';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM api.edit_order_draft(tenant,branch,current_setting('test.pos_draft')::uuid,
      2,gen_random_uuid(),'[]');
    RAISE EXCEPTION 'Another company attempted to edit the draft';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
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

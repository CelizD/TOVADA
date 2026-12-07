-- RD-06.01: server-authorized inputs for the draft cart quote.
CREATE POLICY onboarding_read_cart_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code = 'orders.create');

CREATE OR REPLACE FUNCTION core.grant_catalog_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id, role_id, permission_id, created_by)
  SELECT NEW.tenant_id, NEW.id, id, NEW.created_by FROM core.permissions
  WHERE code IN ('categories.read','categories.write','products.read','products.write','variants.read','variants.write',
                 'modifier-groups.read','modifier-groups.write','prices.publish',
                 'tax-rules.read','tax-rules.write','products.publish','orders.create');
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active' AND p.code='orders.create'
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

CREATE FUNCTION api.pos_cart_catalog(p_tenant_id uuid,p_branch_id uuid,p_after uuid DEFAULT NULL)
RETURNS TABLE(id uuid,product_id uuid,name text,sku text,currency text,amount text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT v.id,p.id,p.name || ' · ' || v.name,s.sku,b.currency::text,offer.amount
  FROM catalog.variants v
  JOIN catalog.products p ON p.tenant_id=v.tenant_id AND p.id=v.product_id AND p.status='active'
  JOIN catalog.categories c ON c.tenant_id=p.tenant_id AND c.id=p.category_id AND c.status='active'
  JOIN catalog.sku_registry s ON s.tenant_id=v.tenant_id AND s.variant_id=v.id
  JOIN core.branches b ON b.tenant_id=v.tenant_id AND b.id=p_branch_id AND b.status='active'
  JOIN api.my_catalog_tax_rules tax ON tax.tenant_id=p.tenant_id AND tax.id=p.tax_rule_id
  CROSS JOIN LATERAL api.resolve_variant_settings(v.tenant_id,v.id,b.id,b.currency::text,'pos',statement_timestamp()) offer
  WHERE v.tenant_id=p_tenant_id AND v.status='active' AND offer.price_id IS NOT NULL AND offer.enabled
    AND p_branch_id IS NOT NULL AND api.has_permission(p_tenant_id,'orders.create',p_branch_id)
    AND (p_after IS NULL OR v.id>p_after)
  ORDER BY v.id LIMIT 51;
$$;
REVOKE ALL ON FUNCTION api.pos_cart_catalog(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.pos_cart_catalog(uuid,uuid,uuid) TO authenticated;

CREATE FUNCTION api.pos_quote_inputs(p_tenant_id uuid,p_branch_id uuid,p_lines jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = ''
AS $$
DECLARE
  item jsonb;
  output jsonb := '[]'::jsonb;
  variant uuid;
  options uuid[];
  resolved record;
  unit_modifiers jsonb;
  operating_currency text;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'orders.create',p_branch_id)
     OR NOT api.has_permission(p_tenant_id,'modifier-groups.read') THEN
    RAISE EXCEPTION 'pos_quote_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_lines IS NULL OR jsonb_typeof(p_lines)<>'array' OR jsonb_array_length(p_lines)>200 THEN
    RAISE EXCEPTION 'pos_quote_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT b.currency::text INTO STRICT operating_currency FROM core.branches b
  WHERE b.tenant_id=p_tenant_id AND b.id=p_branch_id AND b.status='active';
  FOR item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    IF jsonb_typeof(item)<>'object' OR item->>'id' IS NULL OR item->>'variantId' IS NULL
       OR item->>'quantity' IS NULL OR item->>'quantity' !~ '^(0|[1-9][0-9]{0,13})([.][0-9]{1,6})?$'
       OR jsonb_typeof(item->'modifierIds') IS DISTINCT FROM 'array'
       OR jsonb_array_length(item->'modifierIds')>100 THEN
      RAISE EXCEPTION 'pos_quote_invalid' USING ERRCODE='PT422';
    END IF;
    variant := (item->>'variantId')::uuid;
    SELECT coalesce(array_agg(value::uuid),ARRAY[]::uuid[]) INTO options
    FROM jsonb_array_elements_text(item->'modifierIds');
    SELECT p.id AS product_id,offer.amount,tax.rate,tax.inclusive
      INTO resolved
    FROM catalog.variants v
    JOIN catalog.products p ON p.tenant_id=v.tenant_id AND p.id=v.product_id AND p.status='active'
    JOIN catalog.categories c ON c.tenant_id=p.tenant_id AND c.id=p.category_id AND c.status='active'
    JOIN api.my_catalog_tax_rules tax ON tax.tenant_id=p.tenant_id AND tax.id=p.tax_rule_id
    CROSS JOIN LATERAL api.resolve_variant_settings(p_tenant_id,v.id,p_branch_id,operating_currency,'pos',statement_timestamp()) offer
    WHERE v.tenant_id=p_tenant_id AND v.id=variant AND v.status='active' AND offer.price_id IS NOT NULL AND offer.enabled;
    IF NOT FOUND THEN RAISE EXCEPTION 'pos_quote_unavailable' USING ERRCODE='PT422'; END IF;
    IF EXISTS (
      SELECT FROM unnest(options) AS chosen(id)
      WHERE NOT EXISTS (
        SELECT FROM catalog.modifier_options o
        JOIN catalog.product_modifier_groups l ON l.tenant_id=o.tenant_id AND l.group_id=o.group_id
        WHERE o.tenant_id=p_tenant_id AND o.id=chosen.id
          AND l.product_id=resolved.product_id AND o.status<>'archived' AND o.currency=operating_currency
      )
    ) OR EXISTS (
      SELECT FROM catalog.product_modifier_groups l
      WHERE l.tenant_id=p_tenant_id AND l.product_id=resolved.product_id
        AND NOT api.check_modifier_selection(p_tenant_id,l.group_id,ARRAY(
          SELECT o.id FROM unnest(options) AS chosen(id)
          JOIN catalog.modifier_options o ON o.tenant_id=p_tenant_id AND o.id=chosen.id
          WHERE o.group_id=l.group_id
        ))
    ) THEN
      RAISE EXCEPTION 'pos_quote_modifiers_invalid' USING ERRCODE='PT422';
    END IF;
    SELECT coalesce(jsonb_agg(o.price_delta::text ORDER BY chosen.position),'[]'::jsonb) INTO unit_modifiers
    FROM unnest(options) WITH ORDINALITY AS chosen(id,position)
    JOIN catalog.modifier_options o ON o.tenant_id=p_tenant_id AND o.id=chosen.id;
    output := output || jsonb_build_array(jsonb_build_object(
      'id',(item->>'id')::uuid,'currency',operating_currency,'quantity',item->>'quantity',
      'unitPrice',resolved.amount,'unitModifierAmounts',unit_modifiers,'lineDiscount','0.00',
      'tax',jsonb_build_object('rate',resolved.rate,'inclusive',resolved.inclusive)
    ));
  END LOOP;
  RETURN jsonb_build_object('currency',operating_currency,'lines',output);
EXCEPTION WHEN invalid_text_representation OR no_data_found THEN
  RAISE EXCEPTION 'pos_quote_invalid' USING ERRCODE='PT422';
END;
$$;
REVOKE ALL ON FUNCTION api.pos_quote_inputs(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.pos_quote_inputs(uuid,uuid,jsonb) TO authenticated;

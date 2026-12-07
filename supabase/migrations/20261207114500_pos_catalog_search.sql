-- RD-06.04: scoped search of the full POS catalog using the existing cursor.
CREATE FUNCTION api.pos_search_catalog(p_tenant_id uuid,p_branch_id uuid,p_after uuid,p_query text)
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
    AND (p_query IS NULL OR (char_length(p_query)<=100
      AND (strpos(lower(p.name || ' · ' || v.name),lower(p_query))>0
        OR strpos(lower(s.sku),lower(p_query))>0)))
  ORDER BY v.id LIMIT 51;
$$;
REVOKE ALL ON FUNCTION api.pos_search_catalog(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.pos_search_catalog(uuid,uuid,uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION api.pos_cart_catalog(p_tenant_id uuid,p_branch_id uuid,p_after uuid DEFAULT NULL)
RETURNS TABLE(id uuid,product_id uuid,name text,sku text,currency text,amount text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT * FROM api.pos_search_catalog(p_tenant_id,p_branch_id,p_after,NULL)
$$;

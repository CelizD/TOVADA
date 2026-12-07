-- RD-06.03: authorization-scoped POS projections for confirmed orders and their folios.
GRANT SELECT (folio) ON sales.orders TO authenticated;

CREATE FUNCTION api.pos_order_detail(p_tenant_id uuid,p_branch_id uuid,p_order_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT jsonb_strip_nulls(jsonb_build_object(
    'id',o.id,'version',o.version::text,'status',o.status,'folio',o.folio,
    'businessDate',o.business_date,'currency',o.currency,
    'lines',(SELECT jsonb_agg(l.snapshot ORDER BY l.position) FROM sales.order_lines l
      WHERE l.tenant_id=o.tenant_id AND l.branch_id=o.branch_id AND l.order_id=o.id)
  ))
  FROM sales.orders o
  WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id AND o.id=p_order_id
    AND o.status IN ('draft','confirmed')
$$;

CREATE FUNCTION api.pos_recent_orders(p_tenant_id uuid,p_branch_id uuid)
RETURNS TABLE (id uuid,business_date date,status text,folio text) LANGUAGE sql STABLE
SECURITY INVOKER SET search_path = ''
AS $$
  SELECT o.id,o.business_date,o.status,o.folio FROM sales.orders o
  WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id AND o.status IN ('draft','confirmed')
  ORDER BY o.created_at DESC,o.id DESC LIMIT 20
$$;

REVOKE ALL ON FUNCTION api.pos_order_detail(uuid,uuid,uuid),api.pos_recent_orders(uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.pos_order_detail(uuid,uuid,uuid),api.pos_recent_orders(uuid,uuid)
  TO authenticated;

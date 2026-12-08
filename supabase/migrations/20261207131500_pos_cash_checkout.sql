-- RD-07.02: scoped read model for the POS cash checkout.
GRANT SELECT (id,tenant_id,branch_id,code) ON sales.cash_registers TO tavora_payment_writer;
CREATE POLICY cash_payment_register_read ON sales.cash_registers FOR SELECT TO tavora_payment_writer
  USING (api.has_permission(tenant_id,'payments.capture',branch_id));

CREATE FUNCTION sales.pos_cash_checkout(p_tenant_id uuid,p_branch_id uuid,p_order_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  order_currency text;
  paid numeric;
  sessions jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'payments.capture',p_branch_id) THEN
    RAISE EXCEPTION 'cash_payment_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT o.currency INTO order_currency FROM sales.orders o
  WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id AND o.id=p_order_id AND o.status='confirmed';
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_payment_order_not_found' USING ERRCODE='PT404'; END IF;
  SELECT round(COALESCE(sum(p.applied),0),2) INTO paid FROM sales.cash_payments p
  WHERE p.tenant_id=p_tenant_id AND p.branch_id=p_branch_id AND p.order_id=p_order_id;
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id',s.id,'code',r.code) ORDER BY r.code,s.id),'[]'::jsonb)
  INTO sessions FROM sales.cash_sessions s
  JOIN sales.cash_registers r ON (r.tenant_id,r.branch_id,r.id)=(s.tenant_id,s.branch_id,s.register_id)
  JOIN sales.cash_opening_balances b ON (b.tenant_id,b.branch_id,b.cash_session_id)=(s.tenant_id,s.branch_id,s.id)
  WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.status='open' AND b.currency=order_currency;
  RETURN jsonb_build_object('paid',paid::text,'sessions',sessions);
END;
$$;
GRANT tavora_payment_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_payment_writer;
ALTER FUNCTION sales.pos_cash_checkout(uuid,uuid,uuid) OWNER TO tavora_payment_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_payment_writer;
REVOKE tavora_payment_writer FROM postgres;
REVOKE ALL ON FUNCTION sales.pos_cash_checkout(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.pos_cash_checkout(uuid,uuid,uuid) TO authenticated;

CREATE FUNCTION api.pos_cash_checkout(p_tenant_id uuid,p_branch_id uuid,p_order_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.pos_cash_checkout(p_tenant_id,p_branch_id,p_order_id) $$;
REVOKE ALL ON FUNCTION api.pos_cash_checkout(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.pos_cash_checkout(uuid,uuid,uuid) TO authenticated;

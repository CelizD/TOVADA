-- RD-07.03 (cut 3): read model for the POS refund panel. Read-only; no new write path.
-- One order: its cash payments with the server-confirmed refundable remainder (UX-33), its refunds,
-- whether the caller requested each one, and the open shifts of the order currency for execution.
GRANT SELECT (tenant_id,branch_id,id,code) ON sales.cash_registers TO tavora_refund_writer;
CREATE POLICY refund_register_read ON sales.cash_registers FOR SELECT TO tavora_refund_writer
  USING (sales.has_refund_access(tenant_id,branch_id));

CREATE FUNCTION sales.order_cash_refund_overview(p_tenant_id uuid,p_branch_id uuid,p_order_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  payments jsonb;
  refunds jsonb;
  sessions jsonb;
BEGIN
  IF p_branch_id IS NULL OR p_order_id IS NULL OR NOT sales.has_refund_access(p_tenant_id,p_branch_id) THEN
    RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS (SELECT FROM sales.cash_payments p
    WHERE p.tenant_id=p_tenant_id AND p.branch_id=p_branch_id AND p.order_id=p_order_id) THEN
    RETURN jsonb_build_object('orderId',p_order_id,'payments','[]'::jsonb,'refunds','[]'::jsonb,
      'sessions','[]'::jsonb);
  END IF;
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'refund_forbidden' USING ERRCODE='42501'; END IF;

  SELECT COALESCE(jsonb_agg(jsonb_build_object('paymentId',p.id,'currency',p.currency,
    'captured',round(p.applied,2)::text,
    'refunded',round(COALESCE(x.done,0),2)::text,
    'reserved',round(COALESCE(x.held,0),2)::text,
    'refundableRemaining',round(p.applied-COALESCE(x.done,0)-COALESCE(x.held,0),2)::text,
    'createdAt',p.created_at) ORDER BY p.created_at,p.id),'[]'::jsonb)
  INTO payments FROM sales.cash_payments p
  LEFT JOIN LATERAL (
    SELECT sum(r.amount) FILTER (WHERE r.status='completed') AS done,
      sum(r.amount) FILTER (WHERE r.status IN ('requested','approved','uncertain')) AS held
    FROM sales.refunds r WHERE (r.tenant_id,r.branch_id,r.payment_id)=(p.tenant_id,p.branch_id,p.id)) x ON true
  WHERE p.tenant_id=p_tenant_id AND p.branch_id=p_branch_id AND p.order_id=p_order_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object('refundId',r.id,'paymentId',r.payment_id,
    'status',r.status,'version',r.version::text,'currency',r.currency,'amount',round(r.amount,2)::text,
    'autoApproved',r.auto_approved,'requestedByMe',r.requested_by=actor,'createdAt',r.created_at)
    ORDER BY r.created_at,r.id),'[]'::jsonb)
  INTO refunds FROM sales.refunds r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.order_id=p_order_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object('id',s.id,'code',g.code,'currency',b.currency)
    ORDER BY g.code,s.id),'[]'::jsonb)
  INTO sessions FROM sales.cash_sessions s
  JOIN sales.cash_registers g ON (g.tenant_id,g.branch_id,g.id)=(s.tenant_id,s.branch_id,s.register_id)
  JOIN sales.cash_opening_balances b ON (b.tenant_id,b.branch_id,b.cash_session_id)=(s.tenant_id,s.branch_id,s.id)
  WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.status='open';

  RETURN jsonb_build_object('orderId',p_order_id,'payments',payments,'refunds',refunds,'sessions',sessions);
END;
$$;

GRANT tavora_refund_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_refund_writer;
ALTER FUNCTION sales.order_cash_refund_overview(uuid,uuid,uuid) OWNER TO tavora_refund_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_refund_writer;
-- Privileges must be changed while postgres still acts as member of the owner role: a REVOKE issued by
-- a non-owner silently removes nothing, which would leave default grants to anon on these functions.
-- The same statement hardens the refund functions of cut 1, which kept those default grants.
REVOKE ALL ON FUNCTION sales.order_cash_refund_overview(uuid,uuid,uuid),
  sales.request_cash_refund(uuid,uuid,uuid,text,text,jsonb,uuid),
  sales.decide_cash_refund(uuid,uuid,uuid,bigint,text,text,uuid),
  sales.cancel_cash_refund(uuid,uuid,uuid,bigint,uuid),
  sales.execute_cash_refund(uuid,uuid,uuid,uuid,bigint,uuid),
  sales.cash_refund_detail(uuid,uuid,uuid),
  sales.cash_payment_refund_state(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.order_cash_refund_overview(uuid,uuid,uuid),
  sales.request_cash_refund(uuid,uuid,uuid,text,text,jsonb,uuid),
  sales.decide_cash_refund(uuid,uuid,uuid,bigint,text,text,uuid),
  sales.cancel_cash_refund(uuid,uuid,uuid,bigint,uuid),
  sales.execute_cash_refund(uuid,uuid,uuid,uuid,bigint,uuid),
  sales.cash_refund_detail(uuid,uuid,uuid),
  sales.cash_payment_refund_state(uuid,uuid,uuid) TO authenticated;
REVOKE tavora_refund_writer FROM postgres;

CREATE FUNCTION api.order_cash_refund_overview(p_tenant_id uuid,p_branch_id uuid,p_order_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.order_cash_refund_overview(p_tenant_id,p_branch_id,p_order_id) $$;
REVOKE ALL ON FUNCTION api.order_cash_refund_overview(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.order_cash_refund_overview(uuid,uuid,uuid) TO authenticated;

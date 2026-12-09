-- RD-07.04 (cut A2): read model for the POS shift panel. Read-only; no new write path.
-- Active registers of one branch with their open shift (if any) and server-computed balances.
-- Visible to whoever may open or close shifts; extra read policies let each of those permissions
-- see the rows the overview needs (registers for close, opening balances and movements for open).
CREATE POLICY cash_register_close_read ON sales.cash_registers FOR SELECT TO tavora_cash_writer
  USING (status='active' AND api.has_permission(tenant_id,'cash.close',branch_id));
CREATE POLICY cash_opening_open_read ON sales.cash_opening_balances FOR SELECT TO tavora_cash_writer
  USING (api.has_permission(tenant_id,'cash.open',branch_id));
CREATE POLICY cash_movement_open_read ON sales.cash_movements FOR SELECT TO tavora_cash_writer
  USING (api.has_permission(tenant_id,'cash.open',branch_id));

CREATE FUNCTION sales.cash_shift_overview(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  can_open boolean;
  can_close boolean;
  registers jsonb;
BEGIN
  IF p_tenant_id IS NULL OR p_branch_id IS NULL THEN
    RAISE EXCEPTION 'cash_shift_forbidden' USING ERRCODE='42501';
  END IF;
  can_open := api.has_permission(p_tenant_id,'cash.open',p_branch_id);
  can_close := api.has_permission(p_tenant_id,'cash.close',p_branch_id);
  IF NOT (can_open OR can_close) THEN
    RAISE EXCEPTION 'cash_shift_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object('registerId',g.id,'code',g.code,'session',
    CASE WHEN s.id IS NULL THEN NULL ELSE jsonb_build_object('sessionId',s.id,'version',s.version::text,
      'openedAt',s.opened_at,'balances',(SELECT COALESCE(jsonb_agg(jsonb_build_object('currency',b.currency,
        'opening',round(b.amount,2)::text,'available',round(b.amount+COALESCE((
          SELECT sum(m.amount_delta) FROM sales.cash_movements m
          WHERE (m.tenant_id,m.branch_id,m.cash_session_id,m.currency)=(b.tenant_id,b.branch_id,b.cash_session_id,b.currency)
        ),0),2)::text) ORDER BY b.currency),'[]'::jsonb)
        FROM sales.cash_opening_balances b
        WHERE (b.tenant_id,b.branch_id,b.cash_session_id)=(s.tenant_id,s.branch_id,s.id))) END)
    ORDER BY g.code,g.id),'[]'::jsonb)
  INTO registers FROM sales.cash_registers g
  LEFT JOIN sales.cash_sessions s ON (s.tenant_id,s.branch_id,s.register_id)=(g.tenant_id,g.branch_id,g.id)
    AND s.status='open'
  WHERE g.tenant_id=p_tenant_id AND g.branch_id=p_branch_id AND g.status='active';
  RETURN jsonb_build_object('canOpen',can_open,'canClose',can_close,'registers',registers);
END;
$$;

GRANT tavora_cash_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_cash_writer;
ALTER FUNCTION sales.cash_shift_overview(uuid,uuid) OWNER TO tavora_cash_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_cash_writer;
-- Changed while postgres is still a member of the owner role (a non-owner REVOKE removes nothing).
REVOKE ALL ON FUNCTION sales.cash_shift_overview(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.cash_shift_overview(uuid,uuid) TO authenticated;
REVOKE tavora_cash_writer FROM postgres;

CREATE FUNCTION api.cash_shift_overview(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.cash_shift_overview(p_tenant_id,p_branch_id) $$;
REVOKE ALL ON FUNCTION api.cash_shift_overview(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.cash_shift_overview(uuid,uuid) TO authenticated;

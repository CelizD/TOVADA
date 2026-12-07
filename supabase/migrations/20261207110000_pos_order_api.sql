-- RD-06.02: versioned order HTTP adapters reuse the transaction and quote snapshots.
GRANT tavora_order_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_order_writer;
SET ROLE tavora_order_writer;
CREATE FUNCTION sales.save_order_draft(
  p_tenant_id uuid, p_branch_id uuid, p_key uuid, p_lines jsonb, p_expected_currency text
) RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  actor uuid;
  day date;
  request_lines jsonb;
  request_hash bytea;
  existing record;
  quote jsonb;
  order_id uuid := gen_random_uuid();
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'orders.create',p_branch_id) THEN
    RAISE EXCEPTION 'order_draft_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_key IS NULL OR (p_expected_currency IS NOT NULL AND p_expected_currency NOT IN ('MXN','USD')) THEN
    RAISE EXCEPTION 'order_draft_invalid' USING ERRCODE='PT422';
  END IF;
  request_lines := sales.normalize_pos_draft_lines(p_lines);

  request_hash := sha256(convert_to((CASE WHEN p_expected_currency IS NULL
    THEN jsonb_build_array(p_branch_id,request_lines)
    ELSE jsonb_build_array(p_branch_id,request_lines,p_expected_currency)
  END)::text,'UTF8'));
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.order-draft:' || p_tenant_id || ':' || p_key,0));
  SELECT o.id,o.draft_hash INTO existing FROM sales.orders o
  WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id AND o.draft_key=p_key;
  IF FOUND THEN
    IF existing.draft_hash <> request_hash THEN
      RAISE EXCEPTION 'order_draft_conflict' USING ERRCODE='PT409';
    END IF;
    RETURN existing.id;
  END IF;

  SELECT m.id INTO STRICT actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  SELECT core.operating_date(statement_timestamp(),b.timezone,b.business_cutoff) INTO STRICT day
  FROM core.branches b WHERE b.tenant_id=p_tenant_id AND b.id=p_branch_id AND b.status='active';
  quote := api.pos_quote_inputs(p_tenant_id,p_branch_id,request_lines);
  IF p_expected_currency IS NOT NULL AND quote->>'currency'<>p_expected_currency THEN
    RAISE EXCEPTION 'order_draft_currency_mismatch' USING ERRCODE='PT422';
  END IF;
  PERFORM sales.assert_pos_draft_gross(quote);

  INSERT INTO sales.orders (id,tenant_id,branch_id,channel,currency,business_date,created_by,draft_key,draft_hash)
  VALUES (order_id,p_tenant_id,p_branch_id,'pos',quote->>'currency',day,actor,p_key,request_hash)
  ON CONFLICT (tenant_id,draft_key) DO NOTHING;
  IF NOT FOUND THEN RAISE EXCEPTION 'order_draft_invalid' USING ERRCODE='PT422'; END IF;
  INSERT INTO sales.order_lines (tenant_id,branch_id,order_id,line_id,position,variant_id,tax_version_id,quantity,snapshot)
  SELECT p_tenant_id,p_branch_id,order_id,(l.value->>'id')::uuid,l.position,
    (l.value->>'variantId')::uuid,(l.value->>'taxVersionId')::uuid,(l.value->>'quantity')::numeric,l.value
  FROM jsonb_array_elements(quote->'lines') WITH ORDINALITY l(value,position);
  RETURN order_id;
EXCEPTION
  WHEN invalid_text_representation OR invalid_parameter_value OR no_data_found THEN
    RAISE EXCEPTION 'order_draft_invalid' USING ERRCODE='PT422';
END;
$$;

CREATE OR REPLACE FUNCTION sales.save_order_draft(
  p_tenant_id uuid,p_branch_id uuid,p_key uuid,p_lines jsonb
) RETURNS uuid LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT sales.save_order_draft(p_tenant_id,p_branch_id,p_key,p_lines,NULL)
$$;
REVOKE ALL ON FUNCTION sales.save_order_draft(uuid,uuid,uuid,jsonb,text)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.save_order_draft(uuid,uuid,uuid,jsonb,text) TO authenticated;
RESET ROLE;
REVOKE CREATE ON SCHEMA sales FROM tavora_order_writer;
REVOKE tavora_order_writer FROM postgres;

CREATE FUNCTION api.create_pos_order(
  p_tenant_id uuid,p_branch_id uuid,p_key uuid,p_lines jsonb,p_currency text
) RETURNS uuid LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT sales.save_order_draft(p_tenant_id,p_branch_id,p_key,p_lines,COALESCE(p_currency,''))
$$;
CREATE FUNCTION api.list_pos_orders(
  p_tenant_id uuid,p_branch_id uuid,p_limit integer,p_before_at timestamptz,p_before_id uuid
) RETURNS TABLE (id uuid,business_date date,created_at timestamptz,status text,version text,currency text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT o.id,o.business_date,o.created_at,o.status,o.version::text,o.currency
  FROM sales.orders o
  WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id AND o.status='draft'
    AND ((p_before_at IS NULL AND p_before_id IS NULL)
      OR (o.created_at,o.id)<(p_before_at,p_before_id))
  ORDER BY o.created_at DESC,o.id DESC
  LIMIT greatest(1,least(p_limit,101))
$$;

REVOKE ALL ON FUNCTION api.create_pos_order(uuid,uuid,uuid,jsonb,text),
  api.list_pos_orders(uuid,uuid,integer,timestamptz,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.create_pos_order(uuid,uuid,uuid,jsonb,text),
  api.list_pos_orders(uuid,uuid,integer,timestamptz,uuid) TO authenticated;

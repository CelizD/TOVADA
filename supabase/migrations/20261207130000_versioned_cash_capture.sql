-- RD-07.02: versioned HTTP command, preserving existing RPC and receipt hashes.
CREATE FUNCTION sales.capture_cash_payment(
  p_tenant_id uuid,p_branch_id uuid,p_order_id uuid,p_cash_session_id uuid,
  p_currency text,p_received text,p_applied text,p_operation_id uuid,p_expected_version bigint
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
  payment_id uuid := gen_random_uuid();
  received numeric;
  applied numeric;
  total numeric;
  paid numeric;
  available numeric;
  digest bytea;
  prior record;
  target record;
  shift record;
  revision bigint;
  result jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'payments.capture',p_branch_id) THEN
    RAISE EXCEPTION 'cash_payment_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_order_id IS NULL OR p_cash_session_id IS NULL OR p_operation_id IS NULL
    OR p_currency IS NULL OR p_currency NOT IN ('MXN','USD')
    OR p_received IS NULL OR p_received !~ '^[0-9]{1,14}([.][0-9]{1,2})?$'
    OR p_applied IS NULL OR p_applied !~ '^[0-9]{1,14}([.][0-9]{1,2})?$' THEN
    RAISE EXCEPTION 'cash_payment_invalid' USING ERRCODE='PT422';
  END IF;
  IF p_expected_version IS NOT NULL AND p_expected_version<1 THEN
    RAISE EXCEPTION 'cash_payment_invalid' USING ERRCODE='PT422';
  END IF;
  received := round(p_received::numeric,2);
  applied := round(p_applied::numeric,2);
  IF applied<=0 OR received<applied THEN
    RAISE EXCEPTION 'cash_payment_invalid' USING ERRCODE='PT422';
  END IF;
  digest := sha256(convert_to(jsonb_build_array(p_branch_id,p_order_id,p_cash_session_id,
    p_currency,received,applied)::text,'UTF8'));
  IF p_expected_version IS NOT NULL THEN
    digest := sha256(convert_to(jsonb_build_array(p_branch_id,p_order_id,p_cash_session_id,
      p_currency,received,applied,p_expected_version)::text,'UTF8'));
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.cash-payment:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT p.request_hash,p.result INTO prior FROM sales.cash_payments p
  WHERE p.tenant_id=p_tenant_id AND p.branch_id=p_branch_id AND p.operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.request_hash<>digest THEN
      RAISE EXCEPTION 'cash_payment_key_conflict' USING ERRCODE='PT409';
    END IF;
    RETURN prior.result;
  END IF;

  -- Global order: order first, then cash session. All simultaneous captures serialize on the order.
  SELECT o.status,o.currency,o.version INTO target FROM sales.orders o
  WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id AND o.id=p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_payment_order_not_found' USING ERRCODE='PT404'; END IF;
  IF target.status<>'confirmed' THEN RAISE EXCEPTION 'cash_payment_order_not_confirmed' USING ERRCODE='PT409'; END IF;
  IF p_expected_version IS NOT NULL AND target.version<>p_expected_version THEN
    RAISE EXCEPTION 'cash_payment_version_conflict' USING ERRCODE='PT409';
  END IF;
  IF target.currency<>p_currency THEN RAISE EXCEPTION 'cash_payment_currency_mismatch' USING ERRCODE='PT422'; END IF;

  SELECT s.status,s.version INTO shift FROM sales.cash_sessions s
  WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.id=p_cash_session_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_session_not_found' USING ERRCODE='PT404'; END IF;
  IF shift.status<>'open' THEN RAISE EXCEPTION 'cash_session_not_open' USING ERRCODE='PT409'; END IF;

  -- Exactly the current POS quote's document-level total (no global discount in RD-06).
  SELECT round(sum((l.quantity*((l.snapshot->>'unitPrice')::numeric
    + COALESCE((SELECT sum(m.amount::numeric)
      FROM jsonb_array_elements_text(l.snapshot->'unitModifierAmounts') m(amount)),0))
    - (l.snapshot->>'lineDiscount')::numeric)
    * CASE WHEN (l.snapshot->'tax'->>'inclusive')::boolean THEN 1
      ELSE 1+(l.snapshot->'tax'->>'rate')::numeric END),2)
  INTO total FROM sales.order_lines l
  WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.order_id=p_order_id;
  IF total IS NULL OR total<0 OR total>99999999999999.99 THEN
    RAISE EXCEPTION 'cash_payment_invalid_order_total' USING ERRCODE='PT422';
  END IF;
  SELECT COALESCE(sum(p.applied),0) INTO paid FROM sales.cash_payments p
  WHERE p.tenant_id=p_tenant_id AND p.branch_id=p_branch_id AND p.order_id=p_order_id;
  IF applied>total-paid THEN RAISE EXCEPTION 'cash_payment_exceeds_balance' USING ERRCODE='PT409'; END IF;

  SELECT m.id INTO STRICT actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  SELECT b.amount+COALESCE((SELECT sum(m.amount_delta) FROM sales.cash_movements m
    WHERE m.tenant_id=b.tenant_id AND m.branch_id=b.branch_id AND m.cash_session_id=b.cash_session_id
      AND m.currency=b.currency),0)
  INTO available FROM sales.cash_opening_balances b
  WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.cash_session_id=p_cash_session_id
    AND b.currency=p_currency;
  IF NOT FOUND THEN RAISE EXCEPTION 'cash_currency_not_open' USING ERRCODE='PT422'; END IF;
  IF available+applied>99999999999999.99 THEN RAISE EXCEPTION 'cash_payment_invalid' USING ERRCODE='PT422'; END IF;

  UPDATE sales.cash_sessions SET version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_cash_session_id
  RETURNING version INTO STRICT revision;
  result := jsonb_build_object('paymentId',payment_id,'orderId',p_order_id,'sessionId',p_cash_session_id,
    'currency',p_currency,'received',received::text,'applied',applied::text,
    'change',round(received-applied,2)::text,'remaining',round(total-paid-applied,2)::text,
    'version',revision::text);
  INSERT INTO sales.cash_payments (id,tenant_id,branch_id,order_id,cash_session_id,operator_id,
    currency,received,applied,change_given,operation_id,request_hash,result)
  VALUES (payment_id,p_tenant_id,p_branch_id,p_order_id,p_cash_session_id,actor,
    p_currency,received,applied,received-applied,p_operation_id,digest,result);
  INSERT INTO sales.cash_movements (tenant_id,branch_id,cash_session_id,operator_id,currency,
    amount_delta,kind,source_id,operation_id,reason)
  VALUES (p_tenant_id,p_branch_id,p_cash_session_id,actor,p_currency,applied,'payment',
    payment_id,p_operation_id,'Cobro en efectivo');
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,
    aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'cash.payment_recorded','cash_session',p_cash_session_id,
    revision,p_operation_id,result);
  RETURN result;
EXCEPTION
  WHEN unique_violation THEN RAISE EXCEPTION 'cash_payment_key_conflict' USING ERRCODE='PT409';
END;
$$;
GRANT tavora_payment_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_payment_writer;
ALTER FUNCTION sales.capture_cash_payment(uuid,uuid,uuid,uuid,text,text,text,uuid,bigint) OWNER TO tavora_payment_writer;
CREATE OR REPLACE FUNCTION sales.capture_cash_payment(
  p_tenant_id uuid,p_branch_id uuid,p_order_id uuid,p_cash_session_id uuid,
  p_currency text,p_received text,p_applied text,p_operation_id uuid
) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $$ SELECT sales.capture_cash_payment(p_tenant_id,p_branch_id,p_order_id,p_cash_session_id,
  p_currency,p_received,p_applied,p_operation_id,NULL::bigint) $$;
REVOKE CREATE ON SCHEMA sales FROM tavora_payment_writer;
REVOKE tavora_payment_writer FROM postgres;
REVOKE ALL ON FUNCTION sales.capture_cash_payment(uuid,uuid,uuid,uuid,text,text,text,uuid,bigint)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.capture_cash_payment(uuid,uuid,uuid,uuid,text,text,text,uuid,bigint) TO authenticated;

CREATE FUNCTION api.capture_versioned_cash_payment(
  p_tenant_id uuid,p_branch_id uuid,p_order_id uuid,p_cash_session_id uuid,
  p_currency text,p_received text,p_applied text,p_operation_id uuid,p_expected_version bigint
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  IF p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'cash_payment_invalid' USING ERRCODE='PT422';
  END IF;
  RETURN sales.capture_cash_payment(p_tenant_id,p_branch_id,p_order_id,p_cash_session_id,
    p_currency,p_received,p_applied,p_operation_id,p_expected_version);
END;
$$;
REVOKE ALL ON FUNCTION api.capture_versioned_cash_payment(uuid,uuid,uuid,uuid,text,text,text,uuid,bigint)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.capture_versioned_cash_payment(uuid,uuid,uuid,uuid,text,text,text,uuid,bigint) TO authenticated;

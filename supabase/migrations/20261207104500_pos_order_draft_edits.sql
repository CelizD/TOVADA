-- RD-06.02: version draft edits, retain the previous quote and make retries safe.
CREATE TABLE sales.order_revisions (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  order_id uuid NOT NULL,
  version bigint NOT NULL CHECK (version > 0),
  actor_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  currency text NOT NULL CHECK (currency IN ('MXN','USD')),
  previous_lines jsonb NOT NULL CHECK (jsonb_typeof(previous_lines) = 'array'),
  request_key uuid NOT NULL,
  request_hash bytea NOT NULL CHECK (octet_length(request_hash) = 32),
  PRIMARY KEY (tenant_id,branch_id,order_id,version),
  UNIQUE (tenant_id,request_key),
  FOREIGN KEY (tenant_id,branch_id,order_id) REFERENCES sales.orders(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,actor_id) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX order_revision_actor ON sales.order_revisions(tenant_id,actor_id);
ALTER TABLE sales.order_revisions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sales.order_revisions FROM PUBLIC,anon,authenticated,service_role;

GRANT UPDATE (version,currency) ON sales.orders TO tavora_order_writer;
GRANT DELETE ON sales.order_lines TO tavora_order_writer;
GRANT SELECT, INSERT ON sales.order_revisions TO tavora_order_writer;

CREATE POLICY order_draft_edit ON sales.orders FOR UPDATE TO tavora_order_writer
  USING (status='draft' AND api.has_permission(tenant_id,'orders.create',branch_id))
  WITH CHECK (status='draft' AND api.has_permission(tenant_id,'orders.create',branch_id));
CREATE POLICY order_lines_before_edit ON sales.order_lines FOR SELECT TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.create',branch_id));
CREATE POLICY order_lines_edit ON sales.order_lines FOR DELETE TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.create',branch_id));
CREATE POLICY order_revision_replay ON sales.order_revisions FOR SELECT TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.create',branch_id));
CREATE POLICY order_revision_insert ON sales.order_revisions FOR INSERT TO tavora_order_writer
  WITH CHECK (
    api.has_permission(tenant_id,'orders.create',branch_id)
    AND actor_id IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=order_revisions.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
  );

CREATE FUNCTION sales.normalize_pos_draft_lines(p_lines jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = ''
AS $$
DECLARE
  request_lines jsonb;
BEGIN
  IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_lines) NOT BETWEEN 1 AND 200 OR pg_column_size(p_lines)>900000 THEN
    RAISE EXCEPTION 'order_draft_invalid' USING ERRCODE='PT422';
  END IF;
  IF EXISTS (SELECT FROM jsonb_array_elements(p_lines) AS l(value)
    WHERE jsonb_typeof(l.value->'modifierIds') IS DISTINCT FROM 'array'
      OR jsonb_array_length(l.value->'modifierIds')>100
      OR l.value->>'id' IS NULL OR l.value->>'variantId' IS NULL
      OR COALESCE(l.value->>'quantity','') !~ '^(0|[1-9][0-9]{0,13})([.][0-9]{1,6})?$'
      OR (l.value->>'quantity')::numeric<=0
  ) THEN
    RAISE EXCEPTION 'order_draft_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT jsonb_agg(jsonb_build_object('id',(l.value->>'id')::uuid,
    'variantId',(l.value->>'variantId')::uuid,
    'quantity',trim_scale((l.value->>'quantity')::numeric)::text,
    'modifierIds',COALESCE((
      SELECT jsonb_agg(m.id::uuid ORDER BY m.id::uuid)
      FROM jsonb_array_elements_text(l.value->'modifierIds') AS m(id)
    ),'[]'::jsonb)) ORDER BY l.position)
  INTO request_lines FROM jsonb_array_elements(p_lines) WITH ORDINALITY AS l(value,position);
  IF (SELECT count(DISTINCT l.value->>'id') FROM jsonb_array_elements(request_lines) l(value))
     <> jsonb_array_length(request_lines) THEN
    RAISE EXCEPTION 'order_draft_invalid' USING ERRCODE='PT422';
  END IF;

  RETURN request_lines;
EXCEPTION WHEN invalid_text_representation OR invalid_parameter_value THEN
  RAISE EXCEPTION 'order_draft_invalid' USING ERRCODE='PT422';
END;
$$;
REVOKE ALL ON FUNCTION sales.normalize_pos_draft_lines(jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.normalize_pos_draft_lines(jsonb) TO tavora_order_writer;

CREATE FUNCTION sales.assert_pos_draft_gross(quote jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  -- Check the exact gross limit before persistence; rounded totals use the shared domain engine.
  IF (SELECT round(sum((l.value->>'quantity')::numeric * ((l.value->>'unitPrice')::numeric
      + COALESCE((SELECT sum(m.amount::numeric)
        FROM jsonb_array_elements_text(l.value->'unitModifierAmounts') m(amount)),0))
      * CASE WHEN (l.value->'tax'->>'inclusive')::boolean THEN 1
        ELSE 1 + (l.value->'tax'->>'rate')::numeric END),2)
      FROM jsonb_array_elements(quote->'lines') l(value)) > 99999999999999.99 THEN
    RAISE EXCEPTION 'order_draft_amount_invalid' USING ERRCODE='PT422';
  END IF;

END;
$$;
REVOKE ALL ON FUNCTION sales.assert_pos_draft_gross(jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.assert_pos_draft_gross(jsonb) TO tavora_order_writer;

CREATE FUNCTION sales.edit_order_draft(
  p_tenant_id uuid,p_branch_id uuid,p_order_id uuid,p_expected_version bigint,p_key uuid,p_lines jsonb
) RETURNS text LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  request_lines jsonb;
  request_hash bytea;
  actor uuid;
  current_order record;
  previous record;
  quote jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'orders.create',p_branch_id) THEN
    RAISE EXCEPTION 'order_draft_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_order_id IS NULL OR p_key IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'order_draft_invalid' USING ERRCODE='PT422';
  END IF;
  request_lines := sales.normalize_pos_draft_lines(p_lines);
  request_hash := sha256(convert_to(jsonb_build_array(p_branch_id,p_order_id,p_expected_version,request_lines)::text,'UTF8'));

  -- Canonical edit key precedes the order row lock. Concurrent versions resolve under the row lock.
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.order-draft-edit:' || p_tenant_id || ':' || p_key,0));
  SELECT r.version,r.request_hash INTO previous FROM sales.order_revisions r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.order_id=p_order_id AND r.request_key=p_key;
  IF FOUND THEN
    IF previous.request_hash<>request_hash THEN
      RAISE EXCEPTION 'order_draft_conflict' USING ERRCODE='PT409';
    END IF;
    RETURN (previous.version+1)::text;
  END IF;

  SELECT o.version,o.currency INTO current_order FROM sales.orders o
  WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id AND o.id=p_order_id AND o.status='draft'
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'order_draft_not_found' USING ERRCODE='PT404'; END IF;
  IF current_order.version<>p_expected_version THEN
    RAISE EXCEPTION 'order_draft_version_conflict' USING ERRCODE='PT409';
  END IF;

  SELECT m.id INTO STRICT actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  quote := api.pos_quote_inputs(p_tenant_id,p_branch_id,request_lines);
  PERFORM sales.assert_pos_draft_gross(quote);

  INSERT INTO sales.order_revisions (tenant_id,branch_id,order_id,version,actor_id,currency,previous_lines,request_key,request_hash)
  SELECT p_tenant_id,p_branch_id,p_order_id,current_order.version,actor,current_order.currency,
    jsonb_agg(l.snapshot ORDER BY l.position),p_key,request_hash
  FROM sales.order_lines l
  WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.order_id=p_order_id
  ON CONFLICT (tenant_id,request_key) DO NOTHING;
  IF NOT FOUND THEN RAISE EXCEPTION 'order_draft_invalid' USING ERRCODE='PT422'; END IF;

  DELETE FROM sales.order_lines l
  WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.order_id=p_order_id;
  INSERT INTO sales.order_lines (tenant_id,branch_id,order_id,line_id,position,variant_id,tax_version_id,quantity,snapshot)
  SELECT p_tenant_id,p_branch_id,p_order_id,(l.value->>'id')::uuid,l.position,
    (l.value->>'variantId')::uuid,(l.value->>'taxVersionId')::uuid,(l.value->>'quantity')::numeric,l.value
  FROM jsonb_array_elements(quote->'lines') WITH ORDINALITY l(value,position);
  UPDATE sales.orders SET version=current_order.version+1,currency=quote->>'currency'
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_order_id;
  RETURN (current_order.version+1)::text;
EXCEPTION WHEN no_data_found THEN
  RAISE EXCEPTION 'order_draft_forbidden' USING ERRCODE='42501';
END;
$$;

GRANT tavora_order_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_order_writer;
SET ROLE tavora_order_writer;
CREATE OR REPLACE FUNCTION sales.save_order_draft(
  p_tenant_id uuid, p_branch_id uuid, p_key uuid, p_lines jsonb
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
  IF p_key IS NULL THEN
    RAISE EXCEPTION 'order_draft_invalid' USING ERRCODE='PT422';
  END IF;
  request_lines := sales.normalize_pos_draft_lines(p_lines);

  request_hash := sha256(convert_to(jsonb_build_array(p_branch_id,request_lines)::text,'UTF8'));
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
RESET ROLE;
ALTER FUNCTION sales.edit_order_draft(uuid,uuid,uuid,bigint,uuid,jsonb) OWNER TO tavora_order_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_order_writer;
REVOKE tavora_order_writer FROM postgres;
REVOKE ALL ON FUNCTION sales.edit_order_draft(uuid,uuid,uuid,bigint,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.edit_order_draft(uuid,uuid,uuid,bigint,uuid,jsonb) TO authenticated;

CREATE FUNCTION api.edit_order_draft(
  p_tenant_id uuid,p_branch_id uuid,p_order_id uuid,p_expected_version bigint,p_key uuid,p_lines jsonb
) RETURNS text LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$ SELECT sales.edit_order_draft(p_tenant_id,p_branch_id,p_order_id,p_expected_version,p_key,p_lines) $$;
REVOKE ALL ON FUNCTION api.edit_order_draft(uuid,uuid,uuid,bigint,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.edit_order_draft(uuid,uuid,uuid,bigint,uuid,jsonb) TO authenticated;

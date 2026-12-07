-- RD-06.02: orders start as drafts with server-resolved historical quote inputs.
CREATE POLICY onboarding_read_order_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code = 'orders.read');

CREATE OR REPLACE FUNCTION core.grant_catalog_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id, role_id, permission_id, created_by)
  SELECT NEW.tenant_id, NEW.id, id, NEW.created_by FROM core.permissions
  WHERE code IN ('categories.read','categories.write','products.read','products.write','variants.read','variants.write',
                 'modifier-groups.read','modifier-groups.write','prices.publish',
                 'tax-rules.read','tax-rules.write','products.publish','orders.create','orders.read');
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active' AND p.code='orders.read'
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

CREATE OR REPLACE FUNCTION api.pos_quote_inputs(p_tenant_id uuid,p_branch_id uuid,p_lines jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = ''
AS $$
DECLARE
  item jsonb;
  output jsonb := '[]'::jsonb;
  variant uuid;
  options uuid[];
  resolved record;
  unit_modifiers jsonb;
  modifier_snapshots jsonb;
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
    SELECT p.id AS product_id, p.name || ' · ' || v.name AS name,
      offer.amount, offer.price_id, tax.rate, tax.inclusive, tax.version_id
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
    SELECT coalesce(jsonb_agg(o.price_delta::text ORDER BY chosen.position),'[]'::jsonb),
      coalesce(jsonb_agg(jsonb_build_object('id',o.id,'name',o.name,'amount',o.price_delta::text)
        ORDER BY chosen.position),'[]'::jsonb)
      INTO unit_modifiers, modifier_snapshots
    FROM unnest(options) WITH ORDINALITY AS chosen(id,position)
    JOIN catalog.modifier_options o ON o.tenant_id=p_tenant_id AND o.id=chosen.id;
    output := output || jsonb_build_array(jsonb_build_object(
      'id',(item->>'id')::uuid,'currency',operating_currency,'quantity',item->>'quantity',
      'variantId',variant,'name',resolved.name,'priceId',resolved.price_id,
      'taxVersionId',resolved.version_id,'modifiers',modifier_snapshots,
      'unitPrice',resolved.amount,'unitModifierAmounts',unit_modifiers,'lineDiscount','0.00',
      'tax',jsonb_build_object('rate',resolved.rate,'inclusive',resolved.inclusive)
    ));
  END LOOP;
  RETURN jsonb_build_object('currency',operating_currency,'lines',output);
EXCEPTION WHEN invalid_text_representation OR no_data_found THEN
  RAISE EXCEPTION 'pos_quote_invalid' USING ERRCODE='PT422';
END;
$$;

CREATE TABLE sales.orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  channel text NOT NULL CHECK (channel = 'pos'),
  status text NOT NULL DEFAULT 'draft' CHECK (status = 'draft'),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  currency text NOT NULL CHECK (currency IN ('MXN','USD')),
  business_date date NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  created_by uuid NOT NULL,
  draft_key uuid NOT NULL,
  draft_hash bytea NOT NULL CHECK (octet_length(draft_hash) = 32),
  UNIQUE (tenant_id,branch_id,id),
  UNIQUE (tenant_id,draft_key),
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id),
  FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX order_draft_recent ON sales.orders(tenant_id,branch_id,created_at DESC,id DESC);
CREATE INDEX order_draft_actor ON sales.orders(tenant_id,created_by);

CREATE TABLE sales.order_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  order_id uuid NOT NULL,
  line_id uuid NOT NULL,
  position integer NOT NULL CHECK (position BETWEEN 1 AND 200),
  variant_id uuid NOT NULL,
  tax_version_id uuid NOT NULL,
  quantity numeric(20,6) NOT NULL CHECK (quantity > 0),
  snapshot jsonb NOT NULL CHECK (jsonb_typeof(snapshot) = 'object'),
  UNIQUE (tenant_id,branch_id,order_id,line_id),
  UNIQUE (tenant_id,branch_id,order_id,position),
  FOREIGN KEY (tenant_id,branch_id,order_id) REFERENCES sales.orders(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,variant_id) REFERENCES catalog.variants(tenant_id,id),
  FOREIGN KEY (tenant_id,tax_version_id) REFERENCES fiscal.tax_rule_versions(tenant_id,id)
);
CREATE INDEX order_line_variant ON sales.order_lines(tenant_id,variant_id);
CREATE INDEX order_line_tax ON sales.order_lines(tenant_id,tax_version_id);

ALTER TABLE sales.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.order_lines ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sales.orders, sales.order_lines FROM PUBLIC, anon, authenticated, service_role;
GRANT USAGE ON SCHEMA sales TO authenticated;
GRANT SELECT (id,tenant_id,branch_id,status,version,currency,business_date,created_at)
  ON sales.orders TO authenticated;
GRANT SELECT (tenant_id,branch_id,order_id,position,snapshot) ON sales.order_lines TO authenticated;

CREATE POLICY orders_read ON sales.orders FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id,'orders.read',branch_id));
CREATE POLICY order_lines_read ON sales.order_lines FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id,'orders.read',branch_id));

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'tavora_order_writer') THEN
    CREATE ROLE tavora_order_writer NOLOGIN;
  END IF;
END;
$$;

GRANT authenticated TO tavora_order_writer;
GRANT SELECT (draft_key,draft_hash) ON sales.orders TO tavora_order_writer;
GRANT INSERT ON sales.orders, sales.order_lines TO tavora_order_writer;
CREATE POLICY order_draft_replay ON sales.orders FOR SELECT TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.create',branch_id));
CREATE POLICY order_draft_insert ON sales.orders FOR INSERT TO tavora_order_writer
  WITH CHECK (
    api.has_permission(tenant_id,'orders.create',branch_id)
    AND created_by IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=orders.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
  );
CREATE POLICY order_draft_lines_insert ON sales.order_lines FOR INSERT TO tavora_order_writer
  WITH CHECK (api.has_permission(tenant_id,'orders.create',branch_id));

CREATE FUNCTION sales.save_order_draft(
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
  IF p_key IS NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array'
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
  -- Only supported fields enter the hash. Modifier order has no commercial meaning.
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
  -- Check the exact gross limit before persistence; rounded totals use the shared domain engine.
  IF (SELECT round(sum((l.value->>'quantity')::numeric * ((l.value->>'unitPrice')::numeric
      + COALESCE((SELECT sum(m.amount::numeric)
        FROM jsonb_array_elements_text(l.value->'unitModifierAmounts') m(amount)),0))
      * CASE WHEN (l.value->'tax'->>'inclusive')::boolean THEN 1
        ELSE 1 + (l.value->'tax'->>'rate')::numeric END),2)
      FROM jsonb_array_elements(quote->'lines') l(value)) > 99999999999999.99 THEN
    RAISE EXCEPTION 'order_draft_amount_invalid' USING ERRCODE='PT422';
  END IF;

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
GRANT tavora_order_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_order_writer;
ALTER FUNCTION sales.save_order_draft(uuid,uuid,uuid,jsonb) OWNER TO tavora_order_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_order_writer;
REVOKE tavora_order_writer FROM postgres;
REVOKE ALL ON FUNCTION sales.save_order_draft(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.save_order_draft(uuid,uuid,uuid,jsonb) TO authenticated;

CREATE FUNCTION api.save_order_draft(p_tenant_id uuid,p_branch_id uuid,p_key uuid,p_lines jsonb)
RETURNS uuid LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$ SELECT sales.save_order_draft(p_tenant_id,p_branch_id,p_key,p_lines) $$;

CREATE FUNCTION api.pos_order_drafts(p_tenant_id uuid,p_branch_id uuid)
RETURNS TABLE (id uuid, business_date date, status text) LANGUAGE sql STABLE
SECURITY INVOKER SET search_path = ''
AS $$
  SELECT o.id,o.business_date,o.status FROM sales.orders o
  WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id AND o.status='draft'
  ORDER BY o.created_at DESC,o.id DESC LIMIT 20
$$;

CREATE FUNCTION api.pos_order_draft(p_tenant_id uuid,p_branch_id uuid,p_order_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT jsonb_build_object('id',o.id,'version',o.version::text,'status',o.status,
    'businessDate',o.business_date,'currency',o.currency,
    'lines',(SELECT jsonb_agg(l.snapshot ORDER BY l.position) FROM sales.order_lines l
      WHERE l.tenant_id=o.tenant_id AND l.branch_id=o.branch_id AND l.order_id=o.id))
  FROM sales.orders o
  WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id AND o.id=p_order_id AND o.status='draft'
$$;

REVOKE ALL ON FUNCTION api.save_order_draft(uuid,uuid,uuid,jsonb),
  api.pos_order_drafts(uuid,uuid), api.pos_order_draft(uuid,uuid,uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.save_order_draft(uuid,uuid,uuid,jsonb),
  api.pos_order_drafts(uuid,uuid), api.pos_order_draft(uuid,uuid,uuid) TO authenticated;

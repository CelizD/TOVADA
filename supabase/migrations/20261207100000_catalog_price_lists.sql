-- RD-05.03: named price lists for branch-specific, time-bound overrides.
CREATE TABLE catalog.price_lists (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  name text NOT NULL CHECK (name = btrim(name) AND char_length(name) BETWEEN 2 AND 100),
  currency char(3) NOT NULL CHECK (currency IN ('MXN','USD')),
  priority integer NOT NULL CHECK (priority BETWEEN 1 AND 100),
  valid_from timestamptz NOT NULL CHECK (isfinite(valid_from)),
  valid_to timestamptz CHECK (isfinite(valid_to) AND valid_to > valid_from),
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id,id),
  FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX price_lists_actor ON catalog.price_lists(tenant_id,created_by);

CREATE TABLE catalog.branch_prices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  branch_id uuid NOT NULL,
  variant_id uuid NOT NULL,
  price_list_id uuid NOT NULL,
  amount numeric(20,6) NOT NULL CHECK (amount >= 0),
  aggregate_version bigint NOT NULL CHECK (aggregate_version > 0),
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id,id),
  UNIQUE (tenant_id,branch_id,variant_id,price_list_id),
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id),
  FOREIGN KEY (tenant_id,variant_id) REFERENCES catalog.variants(tenant_id,id),
  FOREIGN KEY (tenant_id,price_list_id) REFERENCES catalog.price_lists(tenant_id,id),
  FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX branch_prices_list ON catalog.branch_prices(tenant_id,price_list_id);
CREATE INDEX branch_prices_variant ON catalog.branch_prices(tenant_id,variant_id);
CREATE INDEX branch_prices_actor ON catalog.branch_prices(tenant_id,created_by);

ALTER TABLE catalog.price_lists ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.branch_prices ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON catalog.price_lists, catalog.branch_prices FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON catalog.price_lists, catalog.branch_prices TO authenticated;
GRANT INSERT ON catalog.price_lists, catalog.branch_prices TO tavora_catalog_writer;
CREATE POLICY price_list_read ON catalog.price_lists FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id,'variants.read'));
CREATE POLICY branch_list_price_read ON catalog.branch_prices FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id,'variants.read',branch_id));
CREATE POLICY price_list_create ON catalog.price_lists FOR INSERT TO tavora_catalog_writer
  WITH CHECK (api.has_permission(tenant_id,'prices.publish'));
CREATE POLICY branch_list_price_create ON catalog.branch_prices FOR INSERT TO tavora_catalog_writer
  WITH CHECK (api.has_permission(tenant_id,'prices.publish',branch_id)
         AND api.has_permission(tenant_id,'variants.write',branch_id));

CREATE VIEW api.my_price_lists WITH (security_invoker=true) AS
 SELECT id,tenant_id,name,currency,priority,valid_from,valid_to FROM catalog.price_lists;
CREATE VIEW api.my_branch_list_prices WITH (security_invoker=true) AS
 SELECT b.id,b.tenant_id,b.branch_id,b.variant_id,b.price_list_id,b.amount::text AS amount,
        l.name,l.currency,l.priority,l.valid_from,l.valid_to
 FROM catalog.branch_prices b JOIN catalog.price_lists l
 ON l.tenant_id=b.tenant_id AND l.id=b.price_list_id;
REVOKE ALL ON api.my_price_lists, api.my_branch_list_prices FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON api.my_price_lists, api.my_branch_list_prices TO authenticated;

CREATE POLICY audit_price_lists ON ops.audit_events
  FOR INSERT TO tavora_catalog_writer WITH CHECK (
    result = 'applied' AND reason_code = 'scheduled_catalog_list'
    AND actor_user_id = (SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (
      SELECT FROM core.memberships m WHERE m.tenant_id = audit_events.tenant_id
        AND m.id = audit_events.actor_id AND m.user_id = (SELECT auth.uid()) AND m.status = 'active'
    )
    AND (
      (action='catalog.price_list.create' AND resource_type='price_lists' AND branch_id IS NULL
       AND api.has_permission(tenant_id,'prices.publish'))
      OR
      (action='catalog.price_list.assign' AND resource_type='variants' AND branch_id IS NOT NULL
       AND api.has_permission(tenant_id,'prices.publish',branch_id) AND api.has_permission(tenant_id,'variants.write',branch_id))
    )
  );

CREATE FUNCTION catalog.configure_price_list(
  p_tenant_id uuid,p_action text,p_name text,p_currency text,p_priority integer,
  p_from timestamptz,p_to timestamptz,p_list_id uuid,p_branch_id uuid,p_variant_id uuid,
  p_expected_version bigint,p_amount text
) RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  item_id uuid := gen_random_uuid();
  actor uuid;
  selected catalog.price_lists%ROWTYPE;
BEGIN
  IF p_action IS NULL OR p_action NOT IN ('list','assign') THEN
    RAISE EXCEPTION 'price_list_invalid' USING ERRCODE='PT422';
  END IF;
  IF p_tenant_id IS NULL
     OR NOT api.has_permission(p_tenant_id,'prices.publish',CASE WHEN p_action='assign' THEN p_branch_id END)
     OR NOT EXISTS (SELECT FROM core.company_onboarding_actor) THEN
    RAISE EXCEPTION 'price_list_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT id INTO STRICT actor FROM core.memberships
  WHERE tenant_id=p_tenant_id AND user_id=(SELECT auth.uid()) AND status='active';
  IF p_action='list' THEN
    IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 2 AND 100
       OR p_currency IS NULL OR p_currency NOT IN ('MXN','USD')
       OR p_priority IS NULL OR p_priority NOT BETWEEN 1 AND 100
       OR p_from IS NULL OR NOT isfinite(p_from) OR p_from < statement_timestamp()
       OR (p_to IS NOT NULL AND (p_to <= p_from OR NOT isfinite(p_to))) THEN
      RAISE EXCEPTION 'price_list_invalid' USING ERRCODE='PT422';
    END IF;
    INSERT INTO catalog.price_lists(id,tenant_id,name,currency,priority,valid_from,valid_to,created_by)
    VALUES (item_id,p_tenant_id,btrim(p_name),p_currency,p_priority,p_from,p_to,actor);
    INSERT INTO ops.audit_events(tenant_id,actor_id,action,resource_type,resource_id,result,reason_code,changes)
    VALUES (p_tenant_id,actor,'catalog.price_list.create','price_lists',item_id,'applied','scheduled_catalog_list',
      jsonb_build_object('currency',p_currency,'priority',p_priority,'from',p_from,'to',p_to));
    RETURN item_id;
  END IF;

  IF p_branch_id IS NULL OR p_variant_id IS NULL OR p_list_id IS NULL
     OR p_expected_version IS NULL OR p_expected_version < 1
     OR p_amount IS NULL OR p_amount !~ '^(0|[1-9][0-9]{0,13})([.][0-9]{1,2})?$' THEN
    RAISE EXCEPTION 'price_list_invalid' USING ERRCODE='PT422';
  END IF;
  IF NOT api.has_permission(p_tenant_id,'variants.write',p_branch_id) THEN
    RAISE EXCEPTION 'price_list_forbidden' USING ERRCODE='42501';
  END IF;
  PERFORM catalog.lock_catalog_structure(p_tenant_id);
  SELECT * INTO selected FROM catalog.price_lists WHERE tenant_id=p_tenant_id AND id=p_list_id;
  IF NOT FOUND OR selected.valid_from < statement_timestamp() THEN
    RAISE EXCEPTION 'price_list_unavailable' USING ERRCODE='PT422';
  END IF;
  UPDATE catalog.variants SET version=version+1, updated_at=statement_timestamp()
  WHERE tenant_id=p_tenant_id AND id=p_variant_id AND version=p_expected_version AND status<>'archived'
    AND EXISTS (SELECT FROM catalog.products p WHERE p.tenant_id=catalog.variants.tenant_id
                 AND p.id=catalog.variants.product_id AND p.status<>'archived');
  IF NOT FOUND THEN RAISE EXCEPTION 'price_list_stale' USING ERRCODE='PT409'; END IF;

  IF EXISTS (
    SELECT FROM catalog.branch_prices b
    JOIN catalog.price_lists l ON l.tenant_id=b.tenant_id AND l.id=b.price_list_id
    WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.variant_id=p_variant_id
      AND l.currency=selected.currency AND l.priority=selected.priority
      AND tstzrange(l.valid_from,l.valid_to,'[)') && tstzrange(selected.valid_from,selected.valid_to,'[)')
  ) THEN
    RAISE EXCEPTION 'price_list_priority_conflict' USING ERRCODE='PT409';
  END IF;
  INSERT INTO catalog.branch_prices(id,tenant_id,branch_id,variant_id,price_list_id,amount,aggregate_version,created_by)
  VALUES (item_id,p_tenant_id,p_branch_id,p_variant_id,p_list_id,p_amount::numeric,p_expected_version+1,actor);
  INSERT INTO ops.audit_events(tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes)
  VALUES (p_tenant_id,p_branch_id,actor,'catalog.price_list.assign','variants',p_variant_id,'applied','scheduled_catalog_list',
    jsonb_build_object('price_id',item_id,'list_id',p_list_id,'amount',p_amount,'currency',selected.currency,
                       'version',(p_expected_version+1)::text));
  RETURN item_id;
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'price_list_duplicate' USING ERRCODE='PT409';
END;
$$;
REVOKE ALL ON FUNCTION catalog.configure_price_list(uuid,text,text,text,integer,timestamptz,timestamptz,uuid,uuid,uuid,bigint,text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION catalog.configure_price_list(uuid,text,text,text,integer,timestamptz,timestamptz,uuid,uuid,uuid,bigint,text) TO authenticated;
GRANT tavora_catalog_writer TO postgres;
GRANT CREATE ON SCHEMA catalog TO tavora_catalog_writer;
ALTER FUNCTION catalog.configure_price_list(uuid,text,text,text,integer,timestamptz,timestamptz,uuid,uuid,uuid,bigint,text) OWNER TO tavora_catalog_writer;
REVOKE CREATE ON SCHEMA catalog FROM tavora_catalog_writer;
REVOKE tavora_catalog_writer FROM postgres;

CREATE FUNCTION api.configure_price_list(
  p_tenant_id uuid,p_action text,p_name text DEFAULT NULL,p_currency text DEFAULT NULL,p_priority integer DEFAULT NULL,
  p_from timestamptz DEFAULT NULL,p_to timestamptz DEFAULT NULL,p_list_id uuid DEFAULT NULL,
  p_branch_id uuid DEFAULT NULL,p_variant_id uuid DEFAULT NULL,p_expected_version bigint DEFAULT NULL,p_amount text DEFAULT NULL
) RETURNS uuid LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
 SELECT catalog.configure_price_list(p_tenant_id,p_action,p_name,p_currency,p_priority,p_from,p_to,
   p_list_id,p_branch_id,p_variant_id,p_expected_version,p_amount);
$$;
REVOKE ALL ON FUNCTION api.configure_price_list(uuid,text,text,text,integer,timestamptz,timestamptz,uuid,uuid,uuid,bigint,text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.configure_price_list(uuid,text,text,text,integer,timestamptz,timestamptz,uuid,uuid,uuid,bigint,text) TO authenticated;

CREATE OR REPLACE FUNCTION api.resolve_variant_settings(
  p_tenant_id uuid,p_variant_id uuid,p_branch_id uuid,p_currency text,p_channel text,p_at timestamptz
)
RETURNS TABLE(price_id uuid,amount text,enabled boolean)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT coalesce(list_price.id,branch_price.id,base_price.id),
         coalesce(list_price.amount,branch_price.amount,base_price.amount)::text,
         coalesce(availability.enabled,false)
  FROM catalog.variants v
  JOIN catalog.products p ON p.tenant_id=v.tenant_id AND p.id=v.product_id AND p.status<>'archived'
  LEFT JOIN LATERAL (
    SELECT b.id,b.amount FROM catalog.branch_prices b
    JOIN catalog.price_lists l ON l.tenant_id=b.tenant_id AND l.id=b.price_list_id
    WHERE b.tenant_id=v.tenant_id AND b.variant_id=v.id AND b.branch_id=p_branch_id
      AND l.currency=p_currency AND l.valid_from<=p_at AND (l.valid_to IS NULL OR l.valid_to>p_at)
    ORDER BY l.priority DESC LIMIT 1
  ) list_price ON true
  LEFT JOIN LATERAL (
    SELECT id,amount FROM catalog.variant_price_revisions
    WHERE tenant_id=v.tenant_id AND variant_id=v.id AND branch_id IS NULL
      AND currency=p_currency AND effective_at<=p_at ORDER BY effective_at DESC LIMIT 1
  ) base_price ON true
  LEFT JOIN LATERAL (
    SELECT id,amount FROM catalog.variant_price_revisions
    WHERE tenant_id=v.tenant_id AND variant_id=v.id AND branch_id=p_branch_id
      AND currency=p_currency AND effective_at<=p_at ORDER BY effective_at DESC LIMIT 1
  ) branch_price ON branch_price.amount IS NOT NULL
  LEFT JOIN LATERAL (
    SELECT enabled FROM catalog.channel_availability_revisions
    WHERE tenant_id=v.tenant_id AND variant_id=v.id AND branch_id=p_branch_id
      AND channel=p_channel AND effective_at<=p_at ORDER BY effective_at DESC LIMIT 1
  ) availability ON true
  WHERE v.tenant_id=p_tenant_id AND v.id=p_variant_id AND v.status<>'archived'
    AND p_branch_id IS NOT NULL AND api.has_permission(p_tenant_id,'variants.read',p_branch_id);
$$;

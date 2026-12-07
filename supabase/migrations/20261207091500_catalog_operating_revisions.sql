-- RD-05.03: append-only price and availability revisions.
CREATE TABLE catalog.variant_price_revisions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  variant_id uuid NOT NULL,
  branch_id uuid,
  currency char(3) NOT NULL CHECK (currency IN ('MXN', 'USD')),
  amount numeric(20,6) CHECK (amount >= 0),
  effective_at timestamptz NOT NULL CHECK (isfinite(effective_at)),
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  aggregate_version bigint NOT NULL CHECK (aggregate_version > 0),
  UNIQUE (tenant_id,id),
  UNIQUE NULLS NOT DISTINCT (tenant_id, variant_id, branch_id, currency, effective_at),
  CHECK (branch_id IS NOT NULL OR amount IS NOT NULL),
  FOREIGN KEY (tenant_id, variant_id) REFERENCES catalog.variants(tenant_id,id),
  FOREIGN KEY (tenant_id, branch_id) REFERENCES core.branches(tenant_id,id),
  FOREIGN KEY (tenant_id, created_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX variant_price_branch ON catalog.variant_price_revisions(tenant_id, branch_id);
CREATE INDEX variant_price_actor ON catalog.variant_price_revisions(tenant_id, created_by);

CREATE TABLE catalog.channel_availability_revisions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  variant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  channel text NOT NULL CHECK (channel IN ('pos', 'qr', 'web', 'delivery')),
  enabled boolean NOT NULL,
  effective_at timestamptz NOT NULL CHECK (isfinite(effective_at)),
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  aggregate_version bigint NOT NULL CHECK (aggregate_version > 0),
  UNIQUE (tenant_id,id),
  UNIQUE (tenant_id, variant_id, branch_id, channel, effective_at),
  FOREIGN KEY (tenant_id, variant_id) REFERENCES catalog.variants(tenant_id,id),
  FOREIGN KEY (tenant_id, branch_id) REFERENCES core.branches(tenant_id,id),
  FOREIGN KEY (tenant_id, created_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX channel_availability_branch ON catalog.channel_availability_revisions(tenant_id, branch_id);
CREATE INDEX channel_availability_actor ON catalog.channel_availability_revisions(tenant_id, created_by);

ALTER TABLE catalog.variant_price_revisions ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.channel_availability_revisions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON catalog.variant_price_revisions, catalog.channel_availability_revisions
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON catalog.variant_price_revisions, catalog.channel_availability_revisions TO authenticated;
GRANT INSERT ON catalog.variant_price_revisions, catalog.channel_availability_revisions TO tavora_catalog_writer;
CREATE POLICY variant_price_read ON catalog.variant_price_revisions FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id, 'variants.read', branch_id));
CREATE POLICY availability_read ON catalog.channel_availability_revisions FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id, 'variants.read', branch_id));
CREATE POLICY variant_price_create ON catalog.variant_price_revisions FOR INSERT TO tavora_catalog_writer
  WITH CHECK (api.has_permission(tenant_id, 'prices.publish', branch_id));
CREATE POLICY availability_create ON catalog.channel_availability_revisions FOR INSERT TO tavora_catalog_writer
  WITH CHECK (api.has_permission(tenant_id, 'variants.write', branch_id));

GRANT UPDATE (version, updated_at) ON catalog.variants TO tavora_catalog_writer;
CREATE POLICY variant_operating_revision ON catalog.variants FOR UPDATE TO tavora_catalog_writer
  USING (status <> 'archived' AND api.has_permission(tenant_id, 'variants.write'))
  WITH CHECK (status <> 'archived' AND api.has_permission(tenant_id, 'variants.write'));

CREATE VIEW api.my_variant_prices WITH (security_invoker = true) AS
 SELECT id, tenant_id, variant_id, branch_id, currency, amount::text AS amount, effective_at,
        aggregate_version::text AS version FROM catalog.variant_price_revisions;
CREATE VIEW api.my_variant_availability WITH (security_invoker = true) AS
 SELECT id, tenant_id, variant_id, branch_id, channel, enabled, effective_at,
        aggregate_version::text AS version FROM catalog.channel_availability_revisions;
REVOKE ALL ON api.my_variant_prices, api.my_variant_availability FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON api.my_variant_prices, api.my_variant_availability TO authenticated;

GRANT INSERT (tenant_id, branch_id, actor_id, action, resource_type, resource_id, result, reason_code, changes)
  ON ops.audit_events TO tavora_catalog_writer;
CREATE POLICY audit_catalog_operating_revision ON ops.audit_events
  FOR INSERT TO tavora_catalog_writer WITH CHECK (
    action IN ('catalog.price.schedule', 'catalog.availability.schedule')
    AND resource_type = 'variants' AND result = 'applied' AND reason_code = 'catalog_operating_revision'
    AND actor_user_id = (SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (
      SELECT FROM core.memberships m
      WHERE m.tenant_id = audit_events.tenant_id AND m.id = audit_events.actor_id
        AND m.user_id = (SELECT auth.uid()) AND m.status = 'active'
    )
    AND api.has_permission(tenant_id, 'variants.write', branch_id)
    AND (action <> 'catalog.price.schedule' OR api.has_permission(tenant_id, 'prices.publish', branch_id))
  );

CREATE FUNCTION catalog.schedule_variant_revision(
  p_tenant_id uuid, p_variant_id uuid, p_branch_id uuid, p_expected_version bigint,
  p_effective_at timestamptz, p_currency text, p_amount text, p_channel text, p_enabled boolean
)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  revision uuid := gen_random_uuid();
  actor uuid;
  previous jsonb;
  current_values jsonb;
BEGIN
  IF p_tenant_id IS NULL OR NOT api.has_permission(p_tenant_id, 'variants.write', p_branch_id)
     OR NOT EXISTS (SELECT FROM core.company_onboarding_actor)
     OR (p_channel IS NULL AND NOT api.has_permission(p_tenant_id, 'prices.publish', p_branch_id)) THEN
    RAISE EXCEPTION 'catalog_revision_forbidden' USING ERRCODE = '42501';
  END IF;
  IF p_expected_version IS NULL OR p_expected_version < 1 OR p_variant_id IS NULL
     OR p_effective_at IS NULL OR NOT isfinite(p_effective_at) OR p_effective_at < statement_timestamp() THEN
    RAISE EXCEPTION 'catalog_revision_invalid' USING ERRCODE = 'PT422';
  END IF;
  IF p_channel IS NULL THEN
    IF p_currency IS NULL OR p_currency NOT IN ('MXN','USD') OR p_enabled IS NOT NULL
       OR (p_amount IS NULL AND p_branch_id IS NULL)
       OR (p_amount IS NOT NULL AND p_amount !~ '^(0|[1-9][0-9]{0,13})([.][0-9]{1,2})?$') THEN
      RAISE EXCEPTION 'catalog_price_invalid' USING ERRCODE = 'PT422';
    END IF;
  ELSIF p_branch_id IS NULL OR p_enabled IS NULL OR p_currency IS NOT NULL OR p_amount IS NOT NULL
     OR p_channel NOT IN ('pos','qr','web','delivery') THEN
    RAISE EXCEPTION 'catalog_availability_invalid' USING ERRCODE = 'PT422';
  END IF;

  SELECT id INTO STRICT actor FROM core.memberships
  WHERE tenant_id = p_tenant_id AND user_id = (SELECT auth.uid()) AND status = 'active';
  UPDATE catalog.variants SET version = version + 1, updated_at = statement_timestamp()
  WHERE tenant_id = p_tenant_id AND id = p_variant_id AND version = p_expected_version AND status <> 'archived';
  IF NOT FOUND THEN RAISE EXCEPTION 'catalog_revision_stale' USING ERRCODE = 'PT409'; END IF;

  IF p_channel IS NULL THEN
    SELECT jsonb_build_object('id', id, 'amount', amount::text, 'effective_at', effective_at) INTO previous
    FROM catalog.variant_price_revisions
    WHERE tenant_id = p_tenant_id AND variant_id = p_variant_id AND branch_id IS NOT DISTINCT FROM p_branch_id
      AND currency = p_currency AND effective_at < p_effective_at
    ORDER BY effective_at DESC LIMIT 1;
    INSERT INTO catalog.variant_price_revisions
      (id, tenant_id, variant_id, branch_id, currency, amount, effective_at, created_by, aggregate_version)
    VALUES (revision, p_tenant_id, p_variant_id, p_branch_id, p_currency, p_amount::numeric, p_effective_at, actor, p_expected_version + 1);
    current_values := jsonb_build_object('id', revision, 'amount', p_amount, 'currency', p_currency, 'effective_at', p_effective_at);
  ELSE
    SELECT jsonb_build_object('id', id, 'enabled', enabled, 'effective_at', effective_at) INTO previous
    FROM catalog.channel_availability_revisions
    WHERE tenant_id = p_tenant_id AND variant_id = p_variant_id AND branch_id = p_branch_id
      AND channel = p_channel AND effective_at < p_effective_at
    ORDER BY effective_at DESC LIMIT 1;
    INSERT INTO catalog.channel_availability_revisions
      (id, tenant_id, variant_id, branch_id, channel, enabled, effective_at, created_by, aggregate_version)
    VALUES (revision, p_tenant_id, p_variant_id, p_branch_id, p_channel, p_enabled, p_effective_at, actor, p_expected_version + 1);
    current_values := jsonb_build_object('id', revision, 'channel', p_channel, 'enabled', p_enabled, 'effective_at', p_effective_at);
  END IF;

  INSERT INTO ops.audit_events (tenant_id, branch_id, actor_id, action, resource_type, resource_id, result, reason_code, changes)
  VALUES (p_tenant_id, p_branch_id, actor,
          CASE WHEN p_channel IS NULL THEN 'catalog.price.schedule' ELSE 'catalog.availability.schedule' END,
          'variants', p_variant_id, 'applied', 'catalog_operating_revision',
          jsonb_build_object('before', previous, 'after', current_values,
                             'from_version', p_expected_version::text, 'to_version', (p_expected_version + 1)::text));
  RETURN revision;
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'catalog_revision_effective_conflict' USING ERRCODE = 'PT409';
END;
$$;
REVOKE ALL ON FUNCTION catalog.schedule_variant_revision(uuid,uuid,uuid,bigint,timestamptz,text,text,text,boolean)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION catalog.schedule_variant_revision(uuid,uuid,uuid,bigint,timestamptz,text,text,text,boolean) TO authenticated;
GRANT tavora_catalog_writer TO postgres;
GRANT CREATE ON SCHEMA catalog TO tavora_catalog_writer;
ALTER FUNCTION catalog.schedule_variant_revision(uuid,uuid,uuid,bigint,timestamptz,text,text,text,boolean) OWNER TO tavora_catalog_writer;
REVOKE CREATE ON SCHEMA catalog FROM tavora_catalog_writer;
REVOKE tavora_catalog_writer FROM postgres;

CREATE FUNCTION api.schedule_variant_revision(
  p_tenant_id uuid, p_variant_id uuid, p_branch_id uuid, p_expected_version bigint,
  p_effective_at timestamptz, p_currency text DEFAULT NULL, p_amount text DEFAULT NULL,
  p_channel text DEFAULT NULL, p_enabled boolean DEFAULT NULL
)
RETURNS uuid LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT catalog.schedule_variant_revision(p_tenant_id,p_variant_id,p_branch_id,p_expected_version,
    p_effective_at,p_currency,p_amount,p_channel,p_enabled);
$$;
REVOKE ALL ON FUNCTION api.schedule_variant_revision(uuid,uuid,uuid,bigint,timestamptz,text,text,text,boolean)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.schedule_variant_revision(uuid,uuid,uuid,bigint,timestamptz,text,text,text,boolean) TO authenticated;

CREATE FUNCTION api.resolve_variant_settings(
  p_tenant_id uuid, p_variant_id uuid, p_branch_id uuid, p_currency text, p_channel text, p_at timestamptz
)
RETURNS TABLE(price_id uuid, amount text, enabled boolean)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT coalesce(branch_price.id, base_price.id),
         coalesce(branch_price.amount, base_price.amount)::text,
         coalesce(availability.enabled, false)
  FROM catalog.variants v
  LEFT JOIN LATERAL (
    SELECT id, amount FROM catalog.variant_price_revisions
    WHERE tenant_id = v.tenant_id AND variant_id = v.id AND branch_id IS NULL
      AND currency = p_currency AND effective_at <= p_at ORDER BY effective_at DESC LIMIT 1
  ) base_price ON true
  LEFT JOIN LATERAL (
    SELECT id, amount FROM catalog.variant_price_revisions
    WHERE tenant_id = v.tenant_id AND variant_id = v.id AND branch_id = p_branch_id
      AND currency = p_currency AND effective_at <= p_at ORDER BY effective_at DESC LIMIT 1
  ) branch_price ON branch_price.amount IS NOT NULL
  LEFT JOIN LATERAL (
    SELECT enabled FROM catalog.channel_availability_revisions
    WHERE tenant_id = v.tenant_id AND variant_id = v.id AND branch_id = p_branch_id
      AND channel = p_channel AND effective_at <= p_at ORDER BY effective_at DESC LIMIT 1
  ) availability ON true
  WHERE v.tenant_id = p_tenant_id AND v.id = p_variant_id AND v.status <> 'archived'
    AND p_branch_id IS NOT NULL AND api.has_permission(p_tenant_id, 'variants.read', p_branch_id);
$$;
REVOKE ALL ON FUNCTION api.resolve_variant_settings(uuid,uuid,uuid,text,text,timestamptz)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.resolve_variant_settings(uuid,uuid,uuid,text,text,timestamptz) TO authenticated;

CREATE POLICY onboarding_read_catalog_price_permission ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code = 'prices.publish');

CREATE OR REPLACE FUNCTION core.grant_catalog_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id, role_id, permission_id, created_by)
  SELECT NEW.tenant_id, NEW.id, id, NEW.created_by FROM core.permissions
  WHERE code IN ('categories.read','categories.write','products.read','products.write','variants.read','variants.write',
                 'modifier-groups.read','modifier-groups.write','prices.publish');
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id, role_id, permission_id)
SELECT r.tenant_id, r.id, p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code = 'owner' AND r.scope = 'tenant' AND r.status = 'active' AND p.code = 'prices.publish'
ON CONFLICT (tenant_id, role_id, permission_id) DO NOTHING;

-- RD-05.02: draft modifier groups, options, product assignments and exclusions.
INSERT INTO core.permissions (code, description) VALUES
  ('modifier-groups.read', 'Consultar grupos de modificadores'),
  ('modifier-groups.write', 'Configurar grupos de modificadores');

CREATE TABLE catalog.modifier_groups (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  name text NOT NULL CHECK (name = btrim(name) AND char_length(name) BETWEEN 2 AND 100),
  min_select integer NOT NULL,
  max_select integer NOT NULL CHECK (min_select BETWEEN 0 AND max_select AND max_select BETWEEN 1 AND 100),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'active', 'archived')),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id)
);

CREATE TABLE catalog.modifier_options (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  group_id uuid NOT NULL,
  name text NOT NULL CHECK (name = btrim(name) AND char_length(name) BETWEEN 2 AND 100),
  price_delta numeric(20,6) NOT NULL CHECK (price_delta >= 0),
  currency char(3) NOT NULL CHECK (currency IN ('MXN', 'USD')),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'active', 'archived')),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, group_id, id),
  FOREIGN KEY (tenant_id, group_id) REFERENCES catalog.modifier_groups(tenant_id, id)
);

CREATE TABLE catalog.product_modifier_groups (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  product_id uuid NOT NULL,
  group_id uuid NOT NULL,
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, product_id, group_id),
  FOREIGN KEY (tenant_id, product_id) REFERENCES catalog.products(tenant_id, id),
  FOREIGN KEY (tenant_id, group_id) REFERENCES catalog.modifier_groups(tenant_id, id)
);
CREATE INDEX product_modifier_group_group ON catalog.product_modifier_groups(tenant_id, group_id);

CREATE TABLE catalog.modifier_exclusions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  group_id uuid NOT NULL,
  option_id uuid NOT NULL,
  excluded_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, group_id, option_id, excluded_id),
  CHECK (option_id < excluded_id),
  FOREIGN KEY (tenant_id, group_id, option_id) REFERENCES catalog.modifier_options(tenant_id, group_id, id),
  FOREIGN KEY (tenant_id, group_id, excluded_id) REFERENCES catalog.modifier_options(tenant_id, group_id, id)
);
CREATE INDEX modifier_exclusions_reverse ON catalog.modifier_exclusions(tenant_id, group_id, excluded_id);

ALTER TABLE catalog.modifier_groups ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON catalog.modifier_groups FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON catalog.modifier_groups TO authenticated;
GRANT INSERT ON catalog.modifier_groups TO tavora_catalog_writer;
CREATE POLICY modifier_groups_read ON catalog.modifier_groups FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id, 'modifier-groups.read'));
CREATE POLICY modifier_groups_create ON catalog.modifier_groups FOR INSERT TO tavora_catalog_writer
  WITH CHECK (api.has_permission(tenant_id, 'modifier-groups.write'));

ALTER TABLE catalog.modifier_options ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON catalog.modifier_options FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON catalog.modifier_options TO authenticated;
GRANT INSERT ON catalog.modifier_options TO tavora_catalog_writer;
CREATE POLICY modifier_options_read ON catalog.modifier_options FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id, 'modifier-groups.read'));
CREATE POLICY modifier_options_create ON catalog.modifier_options FOR INSERT TO tavora_catalog_writer
  WITH CHECK (api.has_permission(tenant_id, 'modifier-groups.write'));

ALTER TABLE catalog.product_modifier_groups ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON catalog.product_modifier_groups FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON catalog.product_modifier_groups TO authenticated;
GRANT INSERT ON catalog.product_modifier_groups TO tavora_catalog_writer;
CREATE POLICY product_modifier_groups_read ON catalog.product_modifier_groups FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id, 'modifier-groups.read'));
CREATE POLICY product_modifier_groups_create ON catalog.product_modifier_groups FOR INSERT TO tavora_catalog_writer
  WITH CHECK (api.has_permission(tenant_id, 'modifier-groups.write'));

ALTER TABLE catalog.modifier_exclusions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON catalog.modifier_exclusions FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON catalog.modifier_exclusions TO authenticated;
GRANT INSERT ON catalog.modifier_exclusions TO tavora_catalog_writer;
CREATE POLICY modifier_exclusions_read ON catalog.modifier_exclusions FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id, 'modifier-groups.read'));
CREATE POLICY modifier_exclusions_create ON catalog.modifier_exclusions FOR INSERT TO tavora_catalog_writer
  WITH CHECK (api.has_permission(tenant_id, 'modifier-groups.write'));

GRANT UPDATE (version, updated_at) ON catalog.modifier_groups TO tavora_catalog_writer;
CREATE POLICY modifier_groups_update ON catalog.modifier_groups FOR UPDATE TO tavora_catalog_writer
  USING (status = 'draft' AND api.has_permission(tenant_id, 'modifier-groups.write'))
  WITH CHECK (status = 'draft' AND api.has_permission(tenant_id, 'modifier-groups.write'));

CREATE VIEW api.my_modifier_groups WITH (security_invoker = true) AS
  SELECT id, tenant_id, name, min_select, max_select, status, version::text AS version
  FROM catalog.modifier_groups;
CREATE VIEW api.my_modifier_options WITH (security_invoker = true) AS
  SELECT id, tenant_id, group_id, name, price_delta::text AS price_delta, currency, status
  FROM catalog.modifier_options;
CREATE VIEW api.my_product_modifier_groups WITH (security_invoker = true) AS
  SELECT id, tenant_id, product_id, group_id FROM catalog.product_modifier_groups;
CREATE VIEW api.my_modifier_exclusions WITH (security_invoker = true) AS
  SELECT id, tenant_id, group_id, option_id, excluded_id FROM catalog.modifier_exclusions;
REVOKE ALL ON api.my_modifier_groups, api.my_modifier_options,
  api.my_product_modifier_groups, api.my_modifier_exclusions FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON api.my_modifier_groups, api.my_modifier_options,
  api.my_product_modifier_groups, api.my_modifier_exclusions TO authenticated;

CREATE FUNCTION catalog.configure_modifier(
  p_tenant_id uuid, p_action text, p_group_id uuid, p_expected_version bigint,
  p_name text, p_min integer, p_max integer, p_delta text, p_currency text,
  p_first uuid, p_second uuid
)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  item_id uuid := gen_random_uuid();
  item_name text := btrim(p_name);
BEGIN
  IF p_tenant_id IS NULL OR NOT api.has_permission(p_tenant_id, 'modifier-groups.read')
     OR NOT api.has_permission(p_tenant_id, 'modifier-groups.write')
     OR NOT EXISTS (SELECT 1 FROM core.company_onboarding_actor) THEN
    RAISE EXCEPTION 'modifier_forbidden' USING ERRCODE = '42501';
  END IF;
  IF p_action IS NULL OR p_action NOT IN ('group', 'option', 'assign', 'exclude')
     OR (p_action IN ('group', 'option') AND (item_name IS NULL OR char_length(item_name) NOT BETWEEN 2 AND 100)) THEN
    RAISE EXCEPTION 'modifier_invalid' USING ERRCODE = 'PT422';
  END IF;
  IF p_action = 'group' THEN
    IF p_min IS NULL OR p_max IS NULL OR p_min < 0 OR p_max NOT BETWEEN 1 AND 100 OR p_min > p_max THEN
      RAISE EXCEPTION 'modifier_limits_invalid' USING ERRCODE = 'PT422';
    END IF;
    INSERT INTO catalog.modifier_groups (id, tenant_id, name, min_select, max_select)
    VALUES (item_id, p_tenant_id, item_name, p_min, p_max);
    RETURN item_id;
  END IF;
  IF p_group_id IS NULL OR p_expected_version IS NULL OR p_expected_version < 1 THEN
    RAISE EXCEPTION 'modifier_invalid' USING ERRCODE = 'PT422';
  END IF;

  UPDATE catalog.modifier_groups SET version = version + 1, updated_at = statement_timestamp()
  WHERE tenant_id = p_tenant_id AND id = p_group_id AND version = p_expected_version AND status = 'draft';
  IF NOT FOUND THEN RAISE EXCEPTION 'modifier_stale' USING ERRCODE = 'PT409'; END IF;

  CASE p_action
    WHEN 'option' THEN
      IF p_delta IS NULL OR p_delta !~ '^(0|[1-9][0-9]{0,13})([.][0-9]{1,2})?$'
         OR p_currency IS NULL OR p_currency NOT IN ('MXN', 'USD') THEN
        RAISE EXCEPTION 'modifier_price_invalid' USING ERRCODE = 'PT422';
      END IF;
      INSERT INTO catalog.modifier_options (id, tenant_id, group_id, name, price_delta, currency)
      VALUES (item_id, p_tenant_id, p_group_id, item_name, p_delta::numeric, p_currency);
    WHEN 'assign' THEN
      IF NOT EXISTS (SELECT FROM catalog.products WHERE tenant_id = p_tenant_id
                      AND id = p_first AND status <> 'archived') THEN
        RAISE EXCEPTION 'modifier_product_unavailable' USING ERRCODE = 'PT422';
      END IF;
      INSERT INTO catalog.product_modifier_groups (id, tenant_id, product_id, group_id)
      VALUES (item_id, p_tenant_id, p_first, p_group_id);
    WHEN 'exclude' THEN
      IF p_first IS NULL OR p_second IS NULL OR p_first = p_second OR (
        SELECT count(*) FROM catalog.modifier_options WHERE tenant_id = p_tenant_id
          AND group_id = p_group_id AND id IN (p_first, p_second) AND status <> 'archived'
      ) <> 2 THEN
        RAISE EXCEPTION 'modifier_pair_invalid' USING ERRCODE = 'PT422';
      END IF;
      INSERT INTO catalog.modifier_exclusions (id, tenant_id, group_id, option_id, excluded_id)
      VALUES (item_id, p_tenant_id, p_group_id, least(p_first, p_second), greatest(p_first, p_second));
  END CASE;
  RETURN item_id;
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'modifier_duplicate' USING ERRCODE = 'PT409';
END;
$$;
REVOKE ALL ON FUNCTION catalog.configure_modifier(uuid,text,uuid,bigint,text,integer,integer,text,text,uuid,uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION catalog.configure_modifier(uuid,text,uuid,bigint,text,integer,integer,text,text,uuid,uuid) TO authenticated;
GRANT tavora_catalog_writer TO postgres;
GRANT CREATE ON SCHEMA catalog TO tavora_catalog_writer;
ALTER FUNCTION catalog.configure_modifier(uuid,text,uuid,bigint,text,integer,integer,text,text,uuid,uuid) OWNER TO tavora_catalog_writer;
REVOKE CREATE ON SCHEMA catalog FROM tavora_catalog_writer;
REVOKE tavora_catalog_writer FROM postgres;

CREATE FUNCTION api.configure_modifier(
  p_tenant_id uuid, p_action text, p_group_id uuid DEFAULT NULL, p_expected_version bigint DEFAULT NULL,
  p_name text DEFAULT NULL, p_min integer DEFAULT NULL, p_max integer DEFAULT NULL,
  p_delta text DEFAULT NULL, p_currency text DEFAULT NULL, p_first uuid DEFAULT NULL, p_second uuid DEFAULT NULL
)
RETURNS uuid LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT catalog.configure_modifier(p_tenant_id,p_action,p_group_id,p_expected_version,
    p_name,p_min,p_max,p_delta,p_currency,p_first,p_second);
$$;
REVOKE ALL ON FUNCTION api.configure_modifier(uuid,text,uuid,bigint,text,integer,integer,text,text,uuid,uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.configure_modifier(uuid,text,uuid,bigint,text,integer,integer,text,text,uuid,uuid) TO authenticated;

-- Internal validation will be reused by quoting and confirmation. It does not publish a draft.
CREATE FUNCTION api.check_modifier_selection(p_tenant_id uuid, p_group_id uuid, p_options uuid[])
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT FROM catalog.modifier_groups g
    WHERE g.tenant_id = p_tenant_id AND g.id = p_group_id AND g.status <> 'archived'
      AND cardinality(p_options) BETWEEN g.min_select AND g.max_select
      AND NOT EXISTS (
        SELECT FROM unnest(p_options) AS chosen(id)
        WHERE NOT EXISTS (
          SELECT FROM catalog.modifier_options o WHERE o.tenant_id = g.tenant_id
            AND o.group_id = g.id AND o.id = chosen.id AND o.status <> 'archived'
        )
      )
      AND NOT EXISTS (
        SELECT FROM catalog.modifier_exclusions e WHERE e.tenant_id = g.tenant_id AND e.group_id = g.id
          AND e.option_id = ANY(p_options) AND e.excluded_id = ANY(p_options)
      )
  );
$$;
REVOKE ALL ON FUNCTION api.check_modifier_selection(uuid,uuid,uuid[]) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.check_modifier_selection(uuid,uuid,uuid[]) TO authenticated;

CREATE POLICY onboarding_read_modifier_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code IN ('modifier-groups.read', 'modifier-groups.write'));

CREATE OR REPLACE FUNCTION core.grant_catalog_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id, role_id, permission_id, created_by)
  SELECT NEW.tenant_id, NEW.id, id, NEW.created_by FROM core.permissions
  WHERE code IN ('categories.read','categories.write','products.read','products.write','variants.read','variants.write',
                 'modifier-groups.read','modifier-groups.write');
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id, role_id, permission_id)
SELECT r.tenant_id, r.id, p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code = 'owner' AND r.scope = 'tenant' AND r.status = 'active'
  AND p.code IN ('modifier-groups.read', 'modifier-groups.write')
ON CONFLICT (tenant_id, role_id, permission_id) DO NOTHING;

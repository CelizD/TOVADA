-- RD-05.01: draft catalog records and shared tenant-scoped SKU identity.
INSERT INTO core.permissions (code, description) VALUES
  ('categories.read', 'categories.read'),
  ('categories.write', 'categories.write'),
  ('products.read', 'products.read'),
  ('products.write', 'products.write'),
  ('variants.read', 'variants.read'),
  ('variants.write', 'variants.write');

CREATE TABLE catalog.categories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  parent_id uuid,
  name text NOT NULL CHECK (name = btrim(name) AND char_length(name) BETWEEN 2 AND 100),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'active', 'archived')),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid NOT NULL,
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, created_by) REFERENCES core.memberships(tenant_id, id),
  CHECK (parent_id <> id),
  FOREIGN KEY (tenant_id, parent_id) REFERENCES catalog.categories(tenant_id, id)
);
CREATE INDEX categories_creator ON catalog.categories(tenant_id, created_by);
CREATE INDEX categories_parent ON catalog.categories(tenant_id, parent_id);

CREATE TABLE catalog.products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  category_id uuid NOT NULL,
  name text NOT NULL CHECK (name = btrim(name) AND char_length(name) BETWEEN 2 AND 100),
  description text CHECK (char_length(description) <= 500),
  type text NOT NULL CHECK (type IN ('stocked', 'prepared', 'service')),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'active', 'archived')),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid NOT NULL,
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, created_by) REFERENCES core.memberships(tenant_id, id),
  FOREIGN KEY (tenant_id, category_id) REFERENCES catalog.categories(tenant_id, id)
);
CREATE INDEX products_creator ON catalog.products(tenant_id, created_by);
CREATE INDEX products_category ON catalog.products(tenant_id, category_id);

CREATE TABLE catalog.variants (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  product_id uuid NOT NULL,
  name text NOT NULL CHECK (name = btrim(name) AND char_length(name) BETWEEN 2 AND 100),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'active', 'archived')),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid NOT NULL,
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, created_by) REFERENCES core.memberships(tenant_id, id),
  FOREIGN KEY (tenant_id, product_id) REFERENCES catalog.products(tenant_id, id)
);
CREATE INDEX variants_creator ON catalog.variants(tenant_id, created_by);
CREATE INDEX variants_product ON catalog.variants(tenant_id, product_id);

CREATE TABLE catalog.sku_registry (
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  sku text NOT NULL CHECK (sku COLLATE "C" ~ '^[A-Z0-9][A-Z0-9._-]{0,63}$'),
  product_id uuid,
  variant_id uuid,
  PRIMARY KEY (tenant_id, sku),
  UNIQUE (tenant_id, product_id),
  UNIQUE (tenant_id, variant_id),
  CHECK (num_nonnulls(product_id, variant_id) = 1),
  FOREIGN KEY (tenant_id, product_id) REFERENCES catalog.products(tenant_id, id),
  FOREIGN KEY (tenant_id, variant_id) REFERENCES catalog.variants(tenant_id, id)
);

ALTER TABLE catalog.categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.variants ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.sku_registry ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON catalog.categories, catalog.products, catalog.variants, catalog.sku_registry
  FROM PUBLIC, anon, authenticated, service_role;

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'tavora_catalog_writer') THEN
    CREATE ROLE tavora_catalog_writer NOLOGIN;
  END IF;
END;
$$;
GRANT authenticated TO tavora_catalog_writer;
GRANT USAGE ON SCHEMA catalog TO authenticated;
GRANT SELECT ON catalog.categories, catalog.products, catalog.variants, catalog.sku_registry TO authenticated;
GRANT SELECT (id) ON core.company_onboarding_actor TO tavora_catalog_writer;
GRANT INSERT (id, tenant_id, parent_id, name, created_by) ON catalog.categories TO tavora_catalog_writer;
GRANT INSERT (id, tenant_id, category_id, name, description, type, created_by) ON catalog.products TO tavora_catalog_writer;
GRANT INSERT (id, tenant_id, product_id, name, created_by) ON catalog.variants TO tavora_catalog_writer;
GRANT INSERT ON catalog.sku_registry TO tavora_catalog_writer;

CREATE POLICY categories_read ON catalog.categories FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id, 'categories.read'));
CREATE POLICY categories_create ON catalog.categories FOR INSERT TO tavora_catalog_writer
  WITH CHECK (status = 'draft' AND api.has_permission(tenant_id, 'categories.write'));

CREATE POLICY products_read ON catalog.products FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id, 'products.read'));
CREATE POLICY products_create ON catalog.products FOR INSERT TO tavora_catalog_writer
  WITH CHECK (status = 'draft' AND api.has_permission(tenant_id, 'products.write'));

CREATE POLICY variants_read ON catalog.variants FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id, 'variants.read'));
CREATE POLICY variants_create ON catalog.variants FOR INSERT TO tavora_catalog_writer
  WITH CHECK (status = 'draft' AND api.has_permission(tenant_id, 'variants.write'));

CREATE POLICY sku_read ON catalog.sku_registry FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id,
    CASE WHEN product_id IS NOT NULL THEN 'products.read' ELSE 'variants.read' END));
CREATE POLICY sku_reserve ON catalog.sku_registry FOR INSERT TO tavora_catalog_writer
  WITH CHECK (api.has_permission(tenant_id,
    CASE WHEN product_id IS NOT NULL THEN 'products.write' ELSE 'variants.write' END));

CREATE VIEW api.my_catalog_categories WITH (security_invoker = true) AS
  SELECT id, tenant_id, parent_id, name, status, version::text AS version FROM catalog.categories;
CREATE VIEW api.my_catalog_products WITH (security_invoker = true) AS
  SELECT p.id, p.tenant_id, p.category_id, p.name, p.description, p.type, s.sku, p.status, p.version::text AS version
  FROM catalog.products p JOIN catalog.sku_registry s ON s.tenant_id = p.tenant_id AND s.product_id = p.id;
CREATE VIEW api.my_catalog_variants WITH (security_invoker = true) AS
  SELECT v.id, v.tenant_id, v.product_id, v.name, s.sku, v.status, v.version::text AS version
  FROM catalog.variants v JOIN catalog.sku_registry s ON s.tenant_id = v.tenant_id AND s.variant_id = v.id;
REVOKE ALL ON api.my_catalog_categories, api.my_catalog_products, api.my_catalog_variants
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON api.my_catalog_categories, api.my_catalog_products, api.my_catalog_variants TO authenticated;

CREATE FUNCTION catalog.create_item(
  p_tenant_id uuid, p_kind text, p_name text, p_parent_id uuid DEFAULT NULL,
  p_sku text DEFAULT NULL, p_type text DEFAULT NULL, p_description text DEFAULT NULL
)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  item_id uuid := gen_random_uuid();
  actor uuid;
  item_name text := btrim(p_name);
  item_sku text := upper(btrim(p_sku) COLLATE "C");
BEGIN
  IF p_kind IS NULL OR p_kind NOT IN ('categories', 'products', 'variants') THEN
    RAISE EXCEPTION 'catalog_invalid' USING ERRCODE = 'PT422';
  END IF;
  IF p_tenant_id IS NULL OR NOT api.has_permission(p_tenant_id, p_kind || '.write')
     OR NOT EXISTS (SELECT 1 FROM core.company_onboarding_actor) THEN
    RAISE EXCEPTION 'catalog_forbidden' USING ERRCODE = '42501';
  END IF;
  IF item_name IS NULL OR char_length(item_name) NOT BETWEEN 2 AND 100
     OR (p_kind <> 'categories' AND (
       item_sku IS NULL OR item_sku COLLATE "C" !~ '^[A-Z0-9][A-Z0-9._-]{0,63}$' OR p_parent_id IS NULL))
     OR (p_kind = 'products' AND (
       p_type IS NULL OR p_type NOT IN ('stocked', 'prepared', 'service') OR char_length(p_description) > 500)) THEN
    RAISE EXCEPTION 'catalog_invalid' USING ERRCODE = 'PT422';
  END IF;

  IF p_kind IN ('categories', 'products') AND p_parent_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM catalog.categories WHERE tenant_id = p_tenant_id AND id = p_parent_id AND status <> 'archived'
  ) THEN
    RAISE EXCEPTION 'catalog_parent_unavailable' USING ERRCODE = 'PT422';
  END IF;
  IF p_kind = 'variants' AND NOT EXISTS (
    SELECT 1 FROM catalog.products WHERE tenant_id = p_tenant_id AND id = p_parent_id AND status <> 'archived'
  ) THEN
    RAISE EXCEPTION 'catalog_parent_unavailable' USING ERRCODE = 'PT422';
  END IF;

  SELECT id INTO STRICT actor FROM core.memberships
  WHERE tenant_id = p_tenant_id AND user_id = (SELECT auth.uid()) AND status = 'active';

  CASE p_kind
    WHEN 'categories' THEN
      INSERT INTO catalog.categories (id, tenant_id, parent_id, name, created_by)
      VALUES (item_id, p_tenant_id, p_parent_id, item_name, actor);
    WHEN 'products' THEN
      INSERT INTO catalog.products (id, tenant_id, category_id, name, description, type, created_by)
      VALUES (item_id, p_tenant_id, p_parent_id, item_name, nullif(btrim(p_description), ''), p_type, actor);
      INSERT INTO catalog.sku_registry (tenant_id, sku, product_id)
      VALUES (p_tenant_id, item_sku, item_id);
    WHEN 'variants' THEN
      INSERT INTO catalog.variants (id, tenant_id, product_id, name, created_by)
      VALUES (item_id, p_tenant_id, p_parent_id, item_name, actor);
      INSERT INTO catalog.sku_registry (tenant_id, sku, variant_id)
      VALUES (p_tenant_id, item_sku, item_id);
  END CASE;
  RETURN item_id;
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'catalog_sku_conflict' USING ERRCODE = 'PT409';
END;
$$;
REVOKE ALL ON FUNCTION catalog.create_item(uuid, text, text, uuid, text, text, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION catalog.create_item(uuid, text, text, uuid, text, text, text) TO authenticated;
GRANT tavora_catalog_writer TO postgres;
GRANT CREATE ON SCHEMA catalog TO tavora_catalog_writer;
ALTER FUNCTION catalog.create_item(uuid, text, text, uuid, text, text, text) OWNER TO tavora_catalog_writer;
REVOKE CREATE ON SCHEMA catalog FROM tavora_catalog_writer;
REVOKE tavora_catalog_writer FROM postgres;

CREATE FUNCTION api.create_catalog_item(
  p_tenant_id uuid, p_kind text, p_name text, p_parent_id uuid DEFAULT NULL,
  p_sku text DEFAULT NULL, p_type text DEFAULT NULL, p_description text DEFAULT NULL
)
RETURNS uuid LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT catalog.create_item(p_tenant_id, p_kind, p_name, p_parent_id, p_sku, p_type, p_description);
$$;
REVOKE ALL ON FUNCTION api.create_catalog_item(uuid, text, text, uuid, text, text, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.create_catalog_item(uuid, text, text, uuid, text, text, text) TO authenticated;

-- Grant the six tenant-level permissions to initial owners without changing
-- the historical onboarding command or granting catalog access to other roles.
CREATE POLICY onboarding_read_catalog_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code IN ('categories.read', 'categories.write', 'products.read', 'products.write', 'variants.read', 'variants.write'));

CREATE FUNCTION core.grant_catalog_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id, role_id, permission_id, created_by)
  SELECT NEW.tenant_id, NEW.id, id, NEW.created_by FROM core.permissions
  WHERE code IN ('categories.read', 'categories.write', 'products.read', 'products.write', 'variants.read', 'variants.write');
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION core.grant_catalog_owner_permissions() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER catalog_initial_owner_permissions AFTER INSERT ON core.roles
  FOR EACH ROW WHEN (NEW.code = 'owner' AND NEW.scope = 'tenant' AND NEW.status = 'active')
  EXECUTE FUNCTION core.grant_catalog_owner_permissions();

INSERT INTO core.role_permissions (tenant_id, role_id, permission_id)
SELECT r.tenant_id, r.id, p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code = 'owner' AND r.scope = 'tenant' AND r.status = 'active'
  AND p.code IN ('categories.read', 'categories.write', 'products.read', 'products.write', 'variants.read', 'variants.write')
ON CONFLICT (tenant_id, role_id, permission_id) DO NOTHING;

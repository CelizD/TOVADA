-- RD-05.04: publication requires a configured, effective fiscal rule.
INSERT INTO core.permissions (code,description) VALUES
  ('tax-rules.read','Consultar reglas fiscales'),
  ('tax-rules.write','Configurar reglas fiscales'),
  ('products.publish','Publicar productos y variantes');

CREATE TABLE fiscal.tax_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  code text NOT NULL CHECK (code COLLATE "C" ~ '^[A-Z0-9][A-Z0-9._-]{0,31}$'),
  name text NOT NULL CHECK (name = btrim(name) AND char_length(name) BETWEEN 2 AND 100),
  jurisdiction text NOT NULL CHECK (jurisdiction = btrim(jurisdiction) AND char_length(jurisdiction) BETWEEN 2 AND 80),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived')),
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid NOT NULL,
  UNIQUE (tenant_id,id),
  UNIQUE (tenant_id,code),
  FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX tax_rules_actor ON fiscal.tax_rules(tenant_id,created_by);

CREATE TABLE fiscal.tax_rule_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  rule_id uuid NOT NULL,
  revision integer NOT NULL CHECK (revision > 0),
  rate numeric(20,8) NOT NULL CHECK (rate BETWEEN 0 AND 1),
  kind text NOT NULL CHECK (kind IN ('transfer','exempt')),
  inclusive boolean NOT NULL,
  effective_from timestamptz NOT NULL CHECK (isfinite(effective_from)),
  effective_to timestamptz CHECK (effective_to > effective_from AND isfinite(effective_to)),
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid NOT NULL,
  UNIQUE (tenant_id,id),
  UNIQUE (tenant_id,rule_id,revision),
  UNIQUE (tenant_id,rule_id,effective_from),
  CHECK (kind <> 'exempt' OR (rate = 0 AND NOT inclusive)),
  FOREIGN KEY (tenant_id,rule_id) REFERENCES fiscal.tax_rules(tenant_id,id),
  FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX tax_rule_versions_actor ON fiscal.tax_rule_versions(tenant_id,created_by);

ALTER TABLE catalog.products ADD COLUMN tax_rule_id uuid,
  ADD FOREIGN KEY (tenant_id,tax_rule_id) REFERENCES fiscal.tax_rules(tenant_id,id);
CREATE INDEX product_tax_rule ON catalog.products(tenant_id,tax_rule_id);
GRANT USAGE ON SCHEMA fiscal TO authenticated;
GRANT UPDATE (tax_rule_id) ON catalog.products TO tavora_catalog_writer;

ALTER TABLE fiscal.tax_rules ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON fiscal.tax_rules FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON fiscal.tax_rules TO authenticated;
GRANT INSERT ON fiscal.tax_rules TO tavora_catalog_writer;
CREATE POLICY tax_rules_catalog_read ON fiscal.tax_rules FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id, 'tax-rules.read'));
CREATE POLICY tax_rules_catalog_create ON fiscal.tax_rules FOR INSERT TO tavora_catalog_writer
  WITH CHECK (api.has_permission(tenant_id, 'tax-rules.write'));

ALTER TABLE fiscal.tax_rule_versions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON fiscal.tax_rule_versions FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON fiscal.tax_rule_versions TO authenticated;
GRANT INSERT ON fiscal.tax_rule_versions TO tavora_catalog_writer;
CREATE POLICY tax_rule_versions_catalog_read ON fiscal.tax_rule_versions FOR SELECT TO authenticated
  USING (api.has_permission(tenant_id, 'tax-rules.read'));
CREATE POLICY tax_rule_versions_catalog_create ON fiscal.tax_rule_versions FOR INSERT TO tavora_catalog_writer
  WITH CHECK (api.has_permission(tenant_id, 'tax-rules.write'));

CREATE VIEW api.my_catalog_tax_rules WITH (security_invoker = true) AS
  SELECT r.id,r.tenant_id,r.code,r.name,r.jurisdiction,v.id AS version_id,
         v.rate::text AS rate,v.kind,v.inclusive
  FROM fiscal.tax_rules r JOIN fiscal.tax_rule_versions v ON v.tenant_id = r.tenant_id AND v.rule_id = r.id
  WHERE r.status = 'active' AND v.effective_from <= statement_timestamp()
    AND (v.effective_to IS NULL OR v.effective_to > statement_timestamp());
REVOKE ALL ON api.my_catalog_tax_rules FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON api.my_catalog_tax_rules TO authenticated;

CREATE POLICY audit_catalog_fiscal_publication ON ops.audit_events
  FOR INSERT TO tavora_catalog_writer WITH CHECK (
    result = 'applied'
    AND actor_user_id = (SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (
      SELECT FROM core.memberships m WHERE m.tenant_id = audit_events.tenant_id
        AND m.id = audit_events.actor_id AND m.user_id = (SELECT auth.uid()) AND m.status = 'active'
    )
    AND (
      (action = 'fiscal.tax_rule.create' AND resource_type = 'tax_rules' AND branch_id IS NULL
       AND reason_code = 'explicit_tax_configuration' AND api.has_permission(tenant_id, 'tax-rules.write'))
      OR
      (action = 'catalog.variant.publish' AND resource_type = 'variants' AND branch_id IS NOT NULL
       AND reason_code = 'validated_catalog_publication' AND api.has_permission(tenant_id, 'products.publish', branch_id))
    )
  );

CREATE FUNCTION catalog.create_publication_tax_rule(
 p_tenant_id uuid,p_code text,p_name text,p_jurisdiction text,p_kind text,p_rate text,p_inclusive boolean
) RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  actor uuid;
  rule uuid := gen_random_uuid();
  normalized_code text := upper(btrim(p_code) COLLATE "C");
BEGIN
  IF p_tenant_id IS NULL OR NOT api.has_permission(p_tenant_id,'tax-rules.write')
     OR NOT EXISTS (SELECT FROM core.company_onboarding_actor) THEN
    RAISE EXCEPTION 'tax_rule_forbidden' USING ERRCODE = '42501';
  END IF;
  IF normalized_code IS NULL OR normalized_code COLLATE "C" !~ '^[A-Z0-9][A-Z0-9._-]{0,31}$'
     OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 2 AND 100
     OR p_jurisdiction IS NULL OR char_length(btrim(p_jurisdiction)) NOT BETWEEN 2 AND 80
     OR p_kind IS NULL OR p_kind NOT IN ('transfer','exempt')
     OR p_inclusive IS NULL OR p_rate IS NULL OR p_rate !~ '^(0|1)([.][0-9]{1,8})?$' THEN
    RAISE EXCEPTION 'tax_rule_invalid' USING ERRCODE = 'PT422';
  END IF;
  IF p_rate::numeric > 1 OR (p_kind = 'exempt' AND (p_rate::numeric <> 0 OR p_inclusive)) THEN
    RAISE EXCEPTION 'tax_rule_invalid' USING ERRCODE = 'PT422';
  END IF;

  SELECT id INTO STRICT actor FROM core.memberships
  WHERE tenant_id = p_tenant_id AND user_id = (SELECT auth.uid()) AND status = 'active';
  INSERT INTO fiscal.tax_rules(id,tenant_id,code,name,jurisdiction,created_by)
  VALUES (rule,p_tenant_id,normalized_code,btrim(p_name),btrim(p_jurisdiction),actor);
  INSERT INTO fiscal.tax_rule_versions(tenant_id,rule_id,revision,rate,kind,inclusive,effective_from,created_by)
  VALUES (p_tenant_id,rule,1,p_rate::numeric,p_kind,p_inclusive,statement_timestamp(),actor);
  INSERT INTO ops.audit_events(tenant_id,actor_id,action,resource_type,resource_id,result,reason_code,changes)
  VALUES (p_tenant_id,actor,'fiscal.tax_rule.create','tax_rules',rule,'applied','explicit_tax_configuration',
          jsonb_build_object('code',normalized_code,'revision',1,'kind',p_kind,'rate',p_rate,'inclusive',p_inclusive));
  RETURN rule;
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'tax_rule_code_conflict' USING ERRCODE = 'PT409';
END;
$$;

CREATE FUNCTION catalog.publish_variant(
 p_tenant_id uuid,p_branch_id uuid,p_variant_id uuid,p_expected_version bigint,
 p_tax_rule uuid,p_channel text
) RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  actor uuid;
  item record;
  tax_version uuid;
  offer record;
  branch_currency text;
BEGIN
  IF p_tenant_id IS NULL OR p_branch_id IS NULL
     OR NOT api.has_permission(p_tenant_id,'products.publish',p_branch_id)
     OR NOT api.has_permission(p_tenant_id,'products.write')
     OR NOT api.has_permission(p_tenant_id,'variants.write')
     OR NOT api.has_permission(p_tenant_id,'modifier-groups.read')
     OR NOT EXISTS (SELECT FROM core.company_onboarding_actor) THEN
    RAISE EXCEPTION 'catalog_publish_forbidden' USING ERRCODE = '42501';
  END IF;
  IF p_variant_id IS NULL OR p_expected_version IS NULL OR p_expected_version < 1
     OR p_tax_rule IS NULL OR p_channel IS NULL OR p_channel NOT IN ('pos','qr','web','delivery') THEN
    RAISE EXCEPTION 'catalog_publish_invalid' USING ERRCODE = 'PT422';
  END IF;
  PERFORM catalog.lock_catalog_structure(p_tenant_id);

  SELECT v.id AS variant_id,p.id AS product_id,p.status AS product_status,p.tax_rule_id,c.status AS category_status
    INTO item
  FROM catalog.variants v
  JOIN catalog.products p ON p.tenant_id = v.tenant_id AND p.id = v.product_id
  JOIN catalog.categories c ON c.tenant_id = p.tenant_id AND c.id = p.category_id
  WHERE v.tenant_id = p_tenant_id AND v.id = p_variant_id AND v.version = p_expected_version
    AND v.status = 'draft' AND p.status <> 'archived';
  IF NOT FOUND THEN RAISE EXCEPTION 'catalog_publish_stale' USING ERRCODE = 'PT409'; END IF;
  IF item.category_status <> 'active' THEN
    RAISE EXCEPTION 'catalog_publish_category_inactive' USING ERRCODE = 'PT422';
  END IF;
  IF item.product_status = 'active' AND item.tax_rule_id IS DISTINCT FROM p_tax_rule THEN
    RAISE EXCEPTION 'catalog_publish_tax_rule_conflict' USING ERRCODE = 'PT409';
  END IF;

  SELECT version_id INTO STRICT tax_version FROM api.my_catalog_tax_rules
  WHERE tenant_id = p_tenant_id AND id = p_tax_rule;
  SELECT currency INTO STRICT branch_currency FROM core.branches
  WHERE tenant_id = p_tenant_id AND id = p_branch_id AND status = 'active';
  SELECT price_id, enabled INTO offer
  FROM api.resolve_variant_settings(p_tenant_id,p_variant_id,p_branch_id,branch_currency,p_channel,statement_timestamp());
  IF NOT FOUND OR offer.price_id IS NULL OR NOT offer.enabled THEN
    RAISE EXCEPTION 'catalog_publish_offer_missing' USING ERRCODE = 'PT422';
  END IF;
  IF EXISTS (
    SELECT FROM catalog.product_modifier_groups l
    JOIN catalog.modifier_groups g ON g.tenant_id = l.tenant_id AND g.id = l.group_id
    WHERE l.tenant_id = p_tenant_id AND l.product_id = item.product_id
      AND (g.status = 'archived' OR (g.min_select > 0 AND NOT EXISTS (
        SELECT FROM catalog.modifier_options o WHERE o.tenant_id = g.tenant_id
          AND o.group_id = g.id AND o.status <> 'archived'
      )))
  ) THEN
    RAISE EXCEPTION 'catalog_publish_modifiers_incomplete' USING ERRCODE = 'PT422';
  END IF;
  SELECT id INTO STRICT actor FROM core.memberships
  WHERE tenant_id = p_tenant_id AND user_id = (SELECT auth.uid()) AND status = 'active';

  UPDATE catalog.variants SET status = 'active', version = version + 1, updated_at = statement_timestamp()
  WHERE tenant_id = p_tenant_id AND id = item.variant_id AND version = p_expected_version AND status = 'draft';
  IF NOT FOUND THEN RAISE EXCEPTION 'catalog_publish_stale' USING ERRCODE = 'PT409'; END IF;
  IF item.product_status = 'draft' THEN
    UPDATE catalog.products SET status = 'active', tax_rule_id = p_tax_rule,
      version = version + 1, updated_at = statement_timestamp()
    WHERE tenant_id = p_tenant_id AND id = item.product_id AND status = 'draft';
    IF NOT FOUND THEN RAISE EXCEPTION 'catalog_publish_stale' USING ERRCODE = 'PT409'; END IF;
  END IF;

  INSERT INTO ops.audit_events(tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes)
  VALUES (p_tenant_id,p_branch_id,actor,'catalog.variant.publish','variants',p_variant_id,'applied','validated_catalog_publication',
          jsonb_build_object('product_id',item.product_id,'price_id',offer.price_id,'tax_version_id',tax_version,
            'channel',p_channel,'before','draft','after','active','version',(p_expected_version + 1)::text));
  RETURN p_variant_id;
EXCEPTION WHEN no_data_found OR too_many_rows THEN
  RAISE EXCEPTION 'catalog_publish_configuration_missing' USING ERRCODE = 'PT422';
END;
$$;

REVOKE ALL ON FUNCTION catalog.create_publication_tax_rule(uuid,text,text,text,text,text,boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION catalog.create_publication_tax_rule(uuid,text,text,text,text,text,boolean) TO authenticated;
GRANT tavora_catalog_writer TO postgres;
GRANT CREATE ON SCHEMA catalog TO tavora_catalog_writer;
ALTER FUNCTION catalog.create_publication_tax_rule(uuid,text,text,text,text,text,boolean) OWNER TO tavora_catalog_writer;
REVOKE CREATE ON SCHEMA catalog FROM tavora_catalog_writer;
REVOKE tavora_catalog_writer FROM postgres;

CREATE FUNCTION api.create_publication_tax_rule(p_tenant_id uuid,p_code text,p_name text,p_jurisdiction text,p_kind text,p_rate text,p_inclusive boolean)
RETURNS uuid LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$ SELECT catalog.create_publication_tax_rule(p_tenant_id,p_code,p_name,p_jurisdiction,p_kind,p_rate,p_inclusive); $$;
REVOKE ALL ON FUNCTION api.create_publication_tax_rule(uuid,text,text,text,text,text,boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.create_publication_tax_rule(uuid,text,text,text,text,text,boolean) TO authenticated;

REVOKE ALL ON FUNCTION catalog.publish_variant(uuid,uuid,uuid,bigint,uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION catalog.publish_variant(uuid,uuid,uuid,bigint,uuid,text) TO authenticated;
GRANT tavora_catalog_writer TO postgres;
GRANT CREATE ON SCHEMA catalog TO tavora_catalog_writer;
ALTER FUNCTION catalog.publish_variant(uuid,uuid,uuid,bigint,uuid,text) OWNER TO tavora_catalog_writer;
REVOKE CREATE ON SCHEMA catalog FROM tavora_catalog_writer;
REVOKE tavora_catalog_writer FROM postgres;

CREATE FUNCTION api.publish_variant(p_tenant_id uuid,p_branch_id uuid,p_variant_id uuid,p_expected_version bigint,p_tax_rule uuid,p_channel text)
RETURNS uuid LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$ SELECT catalog.publish_variant(p_tenant_id,p_branch_id,p_variant_id,p_expected_version,p_tax_rule,p_channel); $$;
REVOKE ALL ON FUNCTION api.publish_variant(uuid,uuid,uuid,bigint,uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.publish_variant(uuid,uuid,uuid,bigint,uuid,text) TO authenticated;

CREATE POLICY onboarding_read_catalog_publication_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code IN ('tax-rules.read','tax-rules.write','products.publish'));

CREATE OR REPLACE FUNCTION core.grant_catalog_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id, role_id, permission_id, created_by)
  SELECT NEW.tenant_id, NEW.id, id, NEW.created_by FROM core.permissions
  WHERE code IN ('categories.read','categories.write','products.read','products.write','variants.read','variants.write',
                 'modifier-groups.read','modifier-groups.write','prices.publish',
                 'tax-rules.read','tax-rules.write','products.publish');
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id, role_id, permission_id)
SELECT r.tenant_id, r.id, p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code = 'owner' AND r.scope = 'tenant' AND r.status = 'active'
  AND p.code IN ('tax-rules.read','tax-rules.write','products.publish')
ON CONFLICT (tenant_id, role_id, permission_id) DO NOTHING;

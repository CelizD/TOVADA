-- RD-05.04 (partial): preserve catalog history through explicit lifecycle commands.
GRANT UPDATE (status, version, updated_at)
  ON catalog.categories, catalog.products, catalog.variants TO tavora_catalog_writer;
CREATE POLICY category_lifecycle ON catalog.categories FOR UPDATE TO tavora_catalog_writer
  USING (api.has_permission(tenant_id, 'categories.write'))
  WITH CHECK (api.has_permission(tenant_id, 'categories.write'));
CREATE POLICY product_lifecycle ON catalog.products FOR UPDATE TO tavora_catalog_writer
  USING (api.has_permission(tenant_id, 'products.write'))
  WITH CHECK (api.has_permission(tenant_id, 'products.write'));
CREATE POLICY variant_lifecycle ON catalog.variants FOR UPDATE TO tavora_catalog_writer
  USING (api.has_permission(tenant_id, 'variants.write'))
  WITH CHECK (api.has_permission(tenant_id, 'variants.write'));

CREATE FUNCTION catalog.lock_catalog_structure(p_tenant_id uuid)
RETURNS void LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT pg_advisory_xact_lock(hashtextextended('catalog-structure:' || p_tenant_id::text, 0));
$$;
REVOKE ALL ON FUNCTION catalog.lock_catalog_structure(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION catalog.lock_catalog_structure(uuid) TO tavora_catalog_writer;

CREATE FUNCTION catalog.check_catalog_parent()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  PERFORM catalog.lock_catalog_structure(NEW.tenant_id);
  IF TG_TABLE_NAME = 'variants' THEN
    IF NOT EXISTS (SELECT FROM catalog.products WHERE tenant_id = NEW.tenant_id
                   AND id = NEW.product_id AND status <> 'archived') THEN
      RAISE EXCEPTION 'catalog_parent_unavailable' USING ERRCODE = 'PT422';
    END IF;
  ELSIF TG_TABLE_NAME = 'products' THEN
    IF NOT EXISTS (SELECT FROM catalog.categories WHERE tenant_id = NEW.tenant_id
                   AND id = NEW.category_id AND status <> 'archived') THEN
      RAISE EXCEPTION 'catalog_parent_unavailable' USING ERRCODE = 'PT422';
    END IF;
  ELSIF NEW.parent_id IS NOT NULL AND NOT EXISTS (
    SELECT FROM catalog.categories WHERE tenant_id = NEW.tenant_id AND id = NEW.parent_id AND status <> 'archived'
  ) THEN
    RAISE EXCEPTION 'catalog_parent_unavailable' USING ERRCODE = 'PT422';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION catalog.check_catalog_parent() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER category_parent_guard BEFORE INSERT ON catalog.categories
  FOR EACH ROW EXECUTE FUNCTION catalog.check_catalog_parent();
CREATE TRIGGER product_category_guard BEFORE INSERT ON catalog.products
  FOR EACH ROW EXECUTE FUNCTION catalog.check_catalog_parent();
CREATE TRIGGER variant_product_guard BEFORE INSERT ON catalog.variants
  FOR EACH ROW EXECUTE FUNCTION catalog.check_catalog_parent();

CREATE POLICY audit_catalog_lifecycle ON ops.audit_events
  FOR INSERT TO tavora_catalog_writer WITH CHECK (
    action IN ('catalog.category.activate', 'catalog.item.archive')
    AND resource_type IN ('categories','products','variants')
    AND result = 'applied' AND reason_code = 'catalog_lifecycle'
    AND actor_user_id = (SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (
      SELECT FROM core.memberships m WHERE m.tenant_id = audit_events.tenant_id
        AND m.id = audit_events.actor_id AND m.user_id = (SELECT auth.uid()) AND m.status = 'active'
    )
    AND api.has_permission(tenant_id, resource_type || '.write')
  );

CREATE FUNCTION catalog.change_catalog_lifecycle(
  p_tenant_id uuid, p_kind text, p_item_id uuid, p_expected_version bigint, p_operation text
)
RETURNS text LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  actor uuid;
  previous_status text;
  target_status text;
  current_version text;
  related_id uuid;
BEGIN
  IF p_kind IS NULL OR p_kind NOT IN ('categories','products','variants')
     OR p_item_id IS NULL OR p_expected_version IS NULL OR p_expected_version < 1
     OR p_operation IS NULL OR p_operation NOT IN ('archive','activate')
     OR (p_operation = 'activate' AND p_kind <> 'categories') THEN
    RAISE EXCEPTION 'catalog_lifecycle_invalid' USING ERRCODE = 'PT422';
  END IF;
  IF p_tenant_id IS NULL OR NOT api.has_permission(p_tenant_id, p_kind || '.read')
     OR NOT api.has_permission(p_tenant_id, p_kind || '.write')
     OR NOT EXISTS (SELECT FROM core.company_onboarding_actor) THEN
    RAISE EXCEPTION 'catalog_lifecycle_forbidden' USING ERRCODE = '42501';
  END IF;
  PERFORM catalog.lock_catalog_structure(p_tenant_id);
  SELECT id INTO STRICT actor FROM core.memberships
  WHERE tenant_id = p_tenant_id AND user_id = (SELECT auth.uid()) AND status = 'active';

  target_status := CASE WHEN p_operation = 'activate' THEN 'active' ELSE 'archived' END;
  CASE p_kind
    WHEN 'categories' THEN
      SELECT status, parent_id INTO previous_status, related_id
      FROM catalog.categories WHERE tenant_id = p_tenant_id AND id = p_item_id AND version = p_expected_version;
      IF previous_status IS NULL OR previous_status = 'archived' OR previous_status = target_status THEN
        RAISE EXCEPTION 'catalog_lifecycle_stale' USING ERRCODE = 'PT409';
      END IF;
      IF p_operation = 'archive' THEN
        -- Require product visibility before allowing a category operation that depends on it.
        IF NOT api.has_permission(p_tenant_id, 'products.read') THEN
          RAISE EXCEPTION 'catalog_lifecycle_forbidden' USING ERRCODE = '42501';
        END IF;
        IF EXISTS (SELECT FROM catalog.products WHERE tenant_id = p_tenant_id AND category_id = p_item_id AND status = 'active')
           OR EXISTS (SELECT FROM catalog.categories WHERE tenant_id = p_tenant_id AND parent_id = p_item_id AND status = 'active') THEN
          RAISE EXCEPTION 'catalog_category_in_use' USING ERRCODE = 'PT409';
        END IF;
      ELSIF related_id IS NOT NULL AND NOT EXISTS (
        SELECT FROM catalog.categories WHERE tenant_id = p_tenant_id AND id = related_id AND status = 'active'
      ) THEN
        RAISE EXCEPTION 'catalog_category_parent_inactive' USING ERRCODE = 'PT409';
      END IF;
      UPDATE catalog.categories SET status = target_status, version = version + 1, updated_at = statement_timestamp()
      WHERE tenant_id = p_tenant_id AND id = p_item_id AND version = p_expected_version
      RETURNING version::text INTO current_version;
    WHEN 'products' THEN
      SELECT status INTO previous_status FROM catalog.products
      WHERE tenant_id = p_tenant_id AND id = p_item_id AND version = p_expected_version;
      UPDATE catalog.products SET status = 'archived', version = version + 1, updated_at = statement_timestamp()
      WHERE tenant_id = p_tenant_id AND id = p_item_id AND version = p_expected_version AND status <> 'archived'
      RETURNING version::text INTO current_version;
    WHEN 'variants' THEN
      SELECT status INTO previous_status FROM catalog.variants
      WHERE tenant_id = p_tenant_id AND id = p_item_id AND version = p_expected_version;
      UPDATE catalog.variants SET status = 'archived', version = version + 1, updated_at = statement_timestamp()
      WHERE tenant_id = p_tenant_id AND id = p_item_id AND version = p_expected_version AND status <> 'archived'
      RETURNING version::text INTO current_version;
  END CASE;
  IF current_version IS NULL THEN RAISE EXCEPTION 'catalog_lifecycle_stale' USING ERRCODE = 'PT409'; END IF;

  INSERT INTO ops.audit_events (tenant_id, actor_id, action, resource_type, resource_id, result, reason_code, changes)
  VALUES (p_tenant_id, actor,
    CASE WHEN p_operation = 'activate' THEN 'catalog.category.activate' ELSE 'catalog.item.archive' END,
    p_kind, p_item_id, 'applied', 'catalog_lifecycle',
    jsonb_build_object('before', jsonb_build_object('status', previous_status, 'version', p_expected_version::text),
                       'after', jsonb_build_object('status', target_status, 'version', current_version)));
  RETURN current_version;
END;
$$;
REVOKE ALL ON FUNCTION catalog.change_catalog_lifecycle(uuid,text,uuid,bigint,text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION catalog.change_catalog_lifecycle(uuid,text,uuid,bigint,text) TO authenticated;
GRANT tavora_catalog_writer TO postgres;
GRANT CREATE ON SCHEMA catalog TO tavora_catalog_writer;
ALTER FUNCTION catalog.change_catalog_lifecycle(uuid,text,uuid,bigint,text) OWNER TO tavora_catalog_writer;
REVOKE CREATE ON SCHEMA catalog FROM tavora_catalog_writer;
REVOKE tavora_catalog_writer FROM postgres;

CREATE FUNCTION api.change_catalog_lifecycle(
  p_tenant_id uuid, p_kind text, p_item_id uuid, p_expected_version bigint, p_operation text
)
RETURNS text LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT catalog.change_catalog_lifecycle(p_tenant_id,p_kind,p_item_id,p_expected_version,p_operation);
$$;
REVOKE ALL ON FUNCTION api.change_catalog_lifecycle(uuid,text,uuid,bigint,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.change_catalog_lifecycle(uuid,text,uuid,bigint,text) TO authenticated;

-- Archived products retain revision history but cannot receive or resolve operating settings.
GRANT tavora_catalog_writer TO postgres;
GRANT CREATE ON SCHEMA catalog TO tavora_catalog_writer;
SET ROLE tavora_catalog_writer;

CREATE OR REPLACE FUNCTION catalog.schedule_variant_revision(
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

  PERFORM catalog.lock_catalog_structure(p_tenant_id);
  SELECT id INTO STRICT actor FROM core.memberships
  WHERE tenant_id = p_tenant_id AND user_id = (SELECT auth.uid()) AND status = 'active';
  UPDATE catalog.variants SET version = version + 1, updated_at = statement_timestamp()
  WHERE tenant_id = p_tenant_id AND id = p_variant_id AND version = p_expected_version AND status <> 'archived'
    AND EXISTS (
      SELECT FROM catalog.products p WHERE p.tenant_id = catalog.variants.tenant_id
        AND p.id = catalog.variants.product_id AND p.status <> 'archived'
    );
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

RESET ROLE;
REVOKE CREATE ON SCHEMA catalog FROM tavora_catalog_writer;
REVOKE tavora_catalog_writer FROM postgres;

CREATE OR REPLACE FUNCTION api.resolve_variant_settings(
  p_tenant_id uuid, p_variant_id uuid, p_branch_id uuid, p_currency text, p_channel text, p_at timestamptz
)
RETURNS TABLE(price_id uuid, amount text, enabled boolean)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT coalesce(branch_price.id, base_price.id),
         coalesce(branch_price.amount, base_price.amount)::text,
         coalesce(availability.enabled, false)
  FROM catalog.variants v
  JOIN catalog.products p ON p.tenant_id = v.tenant_id AND p.id = v.product_id AND p.status <> 'archived'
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

-- RD-04.01 / BRD-111. Only this private command can bootstrap a new owner.
CREATE TABLE core.company_onboarding_requests (
  actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  payload_hash bytea NOT NULL,
  tenant_id uuid NOT NULL REFERENCES core.tenants(id) ON DELETE RESTRICT,
  branch_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (actor_id, request_id),
  FOREIGN KEY (tenant_id, branch_id) REFERENCES core.branches(tenant_id, id)
);
CREATE INDEX company_onboarding_branch ON core.company_onboarding_requests (tenant_id, branch_id);
ALTER TABLE core.company_onboarding_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON core.company_onboarding_requests FROM PUBLIC, anon, authenticated, service_role;

-- Supabase owns its Auth tables. This private view projects only the eligible
-- caller's ID, including MFA step-up for accounts with a verified factor.
CREATE VIEW core.company_onboarding_actor WITH (security_barrier = true) AS
  SELECT u.id FROM auth.users u
  WHERE u.id = (SELECT auth.uid()) AND u.email_confirmed_at IS NOT NULL
    AND (
      (SELECT auth.jwt()) ->> 'aal' = 'aal2'
      OR NOT EXISTS (
        SELECT 1 FROM auth.mfa_factors f
        WHERE f.user_id = u.id AND f.status = 'verified'
      )
    );
REVOKE ALL ON core.company_onboarding_actor FROM PUBLIC, anon, authenticated, service_role;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'tavora_onboarder') THEN
    CREATE ROLE tavora_onboarder NOLOGIN;
  END IF;
END;
$$;

GRANT USAGE ON SCHEMA core, ops TO tavora_onboarder;
GRANT EXECUTE ON FUNCTION auth.uid(), auth.jwt() TO tavora_onboarder;
GRANT SELECT (id) ON core.company_onboarding_actor TO tavora_onboarder;
GRANT SELECT (active) ON core.current_session_state TO tavora_onboarder;
GRANT SELECT (actor_id, request_id, payload_hash, tenant_id, branch_id),
      INSERT (actor_id, request_id, payload_hash, tenant_id, branch_id)
  ON core.company_onboarding_requests TO tavora_onboarder;
GRANT INSERT (id, name, slug, status, base_currency, locale) ON core.tenants TO tavora_onboarder;
GRANT INSERT (id, tenant_id, user_id, status, accepted_at),
      SELECT (tenant_id, user_id, status) ON core.memberships TO tavora_onboarder;
GRANT INSERT (id, tenant_id, code, name, timezone, business_cutoff, currency, status, created_by)
  ON core.branches TO tavora_onboarder;
GRANT INSERT (tenant_id, membership_id, branch_id, created_by) ON core.branch_memberships TO tavora_onboarder;
GRANT INSERT (id, tenant_id, code, name, scope, status, created_by) ON core.roles TO tavora_onboarder;
GRANT INSERT (tenant_id, role_id, permission_id, created_by) ON core.role_permissions TO tavora_onboarder;
GRANT INSERT (tenant_id, membership_id, role_id, created_by) ON core.membership_roles TO tavora_onboarder;
GRANT SELECT (id, code) ON core.permissions TO tavora_onboarder;
GRANT INSERT (tenant_id, branch_id, actor_id, action, resource_type, resource_id, result, request_id)
  ON ops.audit_events TO tavora_onboarder;

CREATE POLICY onboarding_request_read ON core.company_onboarding_requests FOR SELECT TO tavora_onboarder
  USING (actor_id = (SELECT id FROM core.company_onboarding_actor));
CREATE POLICY onboarding_request_insert ON core.company_onboarding_requests FOR INSERT TO tavora_onboarder
  WITH CHECK (actor_id = (SELECT id FROM core.company_onboarding_actor));
CREATE POLICY onboarding_create_tenant ON core.tenants FOR INSERT TO tavora_onboarder
  WITH CHECK (status = 'active');
CREATE POLICY onboarding_create_owner ON core.memberships FOR INSERT TO tavora_onboarder
  WITH CHECK (user_id = (SELECT id FROM core.company_onboarding_actor) AND status = 'active');
CREATE POLICY onboarding_read_owner ON core.memberships FOR SELECT TO tavora_onboarder
  USING (user_id = (SELECT id FROM core.company_onboarding_actor) AND status = 'active');
CREATE POLICY onboarding_create_branch ON core.branches FOR INSERT TO tavora_onboarder
  WITH CHECK (code = 'PRINCIPAL' AND status = 'active');
CREATE POLICY onboarding_create_branch_membership ON core.branch_memberships FOR INSERT TO tavora_onboarder
  WITH CHECK (membership_id = created_by);
CREATE POLICY onboarding_create_role ON core.roles FOR INSERT TO tavora_onboarder
  WITH CHECK (code = 'owner' AND scope = 'tenant' AND status = 'active');
CREATE POLICY onboarding_grant_role_permission ON core.role_permissions FOR INSERT TO tavora_onboarder
  WITH CHECK (true);
CREATE POLICY onboarding_assign_owner_role ON core.membership_roles FOR INSERT TO tavora_onboarder
  WITH CHECK (membership_id = created_by AND branch_id IS NULL);
CREATE POLICY onboarding_read_bootstrap_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code IN ('roles.read', 'roles.write', 'branches.read', 'branches.write',
                  'members.invite', 'members.assign', 'members.revoke', 'audit.read'));
CREATE POLICY onboarding_audit ON ops.audit_events FOR INSERT TO tavora_onboarder
  WITH CHECK (action = 'tenant.onboard' AND resource_type = 'tenant'
              AND tenant_id = resource_id AND result = 'applied'
              AND actor_user_id = (SELECT id FROM core.company_onboarding_actor));

CREATE FUNCTION core.onboard_company(
  p_request_id uuid, p_name text, p_slug text, p_branch_name text,
  p_currency text, p_timezone text, p_cutoff text
)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  actor uuid := (SELECT id FROM core.company_onboarding_actor);
  company_name text := btrim(p_name);
  branch_name text := btrim(p_branch_name);
  tenant uuid := gen_random_uuid();
  branch uuid := gen_random_uuid();
  member uuid := gen_random_uuid();
  owner_role uuid := gen_random_uuid();
  digest bytea;
  previous record;
  grant_count integer;
BEGIN
  IF actor IS NULL OR NOT (SELECT active FROM core.current_session_state) THEN
    RAISE EXCEPTION 'onboarding_session_required' USING ERRCODE = '42501';
  END IF;
  IF p_request_id IS NULL
     OR coalesce(char_length(company_name), 0) NOT BETWEEN 2 AND 100
     OR coalesce(char_length(branch_name), 0) NOT BETWEEN 2 AND 100
     OR p_slug IS NULL OR p_slug !~ '^[a-z0-9][a-z0-9-]{1,46}[a-z0-9]$'
     OR p_currency IS NULL OR p_currency NOT IN ('MXN', 'USD')
     OR p_cutoff IS NULL OR p_cutoff !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
     OR p_timezone IS NULL OR char_length(p_timezone) > 100
     OR (p_timezone <> 'UTC' AND position('/' IN p_timezone) = 0)
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name = p_timezone) THEN
    RAISE EXCEPTION 'onboarding_invalid' USING ERRCODE = 'PT422';
  END IF;

  digest := sha256(convert_to(jsonb_build_array(company_name, p_slug, branch_name,
                         p_currency, p_timezone, p_cutoff)::text, 'UTF8'));
  PERFORM pg_advisory_xact_lock(hashtextextended('company-onboarding:' || actor || ':' || p_request_id, 0));
  SELECT q.tenant_id, q.branch_id, q.payload_hash INTO previous
  FROM core.company_onboarding_requests q
  WHERE q.actor_id = actor AND q.request_id = p_request_id;
  IF FOUND THEN
    IF previous.payload_hash <> digest THEN
      RAISE EXCEPTION 'onboarding_idempotency_conflict' USING ERRCODE = 'PT409';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM core.memberships m WHERE m.tenant_id = previous.tenant_id
                   AND m.user_id = actor AND m.status = 'active') THEN
      RAISE EXCEPTION 'onboarding_session_required' USING ERRCODE = '42501';
    END IF;
    RETURN jsonb_build_object('tenantId', previous.tenant_id, 'branchId', previous.branch_id);
  END IF;

  INSERT INTO core.tenants (id, name, slug, status, base_currency, locale)
  VALUES (tenant, company_name, p_slug, 'active', p_currency, 'es-MX')
  ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN RAISE EXCEPTION 'onboarding_slug_taken' USING ERRCODE = 'PT409'; END IF;

  INSERT INTO core.memberships (id, tenant_id, user_id, status, accepted_at)
  VALUES (member, tenant, actor, 'active', now());
  INSERT INTO core.branches (id, tenant_id, code, name, timezone, business_cutoff, currency, status, created_by)
  VALUES (branch, tenant, 'PRINCIPAL', branch_name, p_timezone, p_cutoff::time, p_currency, 'active', member);
  INSERT INTO core.branch_memberships (tenant_id, membership_id, branch_id, created_by)
  VALUES (tenant, member, branch, member);
  INSERT INTO core.roles (id, tenant_id, code, name, scope, status, created_by)
  VALUES (owner_role, tenant, 'owner', 'Propietario', 'tenant', 'active', member);
  INSERT INTO core.role_permissions (tenant_id, role_id, permission_id, created_by)
  SELECT tenant, owner_role, id, member FROM core.permissions
  WHERE code IN ('roles.read', 'roles.write', 'branches.read', 'branches.write',
                 'members.invite', 'members.assign', 'members.revoke', 'audit.read');
  GET DIAGNOSTICS grant_count = ROW_COUNT;
  IF grant_count <> 8 THEN
    RAISE EXCEPTION 'onboarding_bootstrap_permissions_missing';
  END IF;
  INSERT INTO core.membership_roles (tenant_id, membership_id, role_id, created_by)
  VALUES (tenant, member, owner_role, member);
  INSERT INTO core.company_onboarding_requests (actor_id, request_id, payload_hash, tenant_id, branch_id)
  VALUES (actor, p_request_id, digest, tenant, branch);
  INSERT INTO ops.audit_events (tenant_id, branch_id, actor_id, action, resource_type, resource_id, result, request_id)
  VALUES (tenant, branch, member, 'tenant.onboard', 'tenant', tenant, 'applied', p_request_id);
  RETURN jsonb_build_object('tenantId', tenant, 'branchId', branch);
END;
$$;

REVOKE ALL ON FUNCTION core.onboard_company(uuid, text, text, text, text, text, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION core.onboard_company(uuid, text, text, text, text, text, text) TO authenticated;
GRANT tavora_onboarder TO postgres;
GRANT CREATE ON SCHEMA core TO tavora_onboarder;
ALTER FUNCTION core.onboard_company(uuid, text, text, text, text, text, text) OWNER TO tavora_onboarder;
REVOKE CREATE ON SCHEMA core FROM tavora_onboarder;
REVOKE tavora_onboarder FROM postgres;

CREATE FUNCTION api.onboard_company(
  p_request_id uuid, p_name text, p_slug text, p_branch_name text,
  p_currency text, p_timezone text, p_cutoff text
)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT core.onboard_company(p_request_id, p_name, p_slug, p_branch_name, p_currency, p_timezone, p_cutoff);
$$;
REVOKE ALL ON FUNCTION api.onboard_company(uuid, text, text, text, text, text, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.onboard_company(uuid, text, text, text, text, text, text) TO authenticated;

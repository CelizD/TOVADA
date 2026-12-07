-- SECX-034: an access token is valid for TAVORA only while its Auth session exists.
-- Supabase keeps auth.sessions under provider-owned RLS with no read policies.
-- This private owner-checked view exposes only the caller's session status.
CREATE VIEW core.current_session_state WITH (security_barrier = true) AS
  SELECT EXISTS (
    SELECT 1 FROM auth.sessions AS s
    WHERE s.id = CASE
      WHEN (SELECT auth.jwt()) ->> 'session_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      THEN ((SELECT auth.jwt()) ->> 'session_id')::uuid
    END
      AND s.user_id = (SELECT auth.uid())
      AND (s.not_after IS NULL OR s.not_after > pg_catalog.now())
  ) AS active;
REVOKE ALL ON core.current_session_state FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT (active) ON core.current_session_state TO authenticated;

CREATE FUNCTION api.current_session_active()
RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = ''
AS $$ SELECT active FROM core.current_session_state; $$;
REVOKE ALL ON FUNCTION api.current_session_active() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.current_session_active() TO authenticated;

CREATE POLICY profiles_live_session ON core.profiles AS RESTRICTIVE
  FOR SELECT TO authenticated USING ((SELECT active FROM core.current_session_state));
CREATE POLICY memberships_live_session ON core.memberships AS RESTRICTIVE
  FOR SELECT TO authenticated USING ((SELECT active FROM core.current_session_state));

-- SECX-031: sensitive capabilities are denied at AAL1 regardless of role.
ALTER TABLE core.permissions ADD COLUMN requires_mfa boolean NOT NULL DEFAULT false;
UPDATE core.permissions SET requires_mfa = true
WHERE code IN (
  'refunds.approve', 'refunds.execute', 'finance.export', 'members.invite',
  'members.assign', 'members.revoke', 'roles.write', 'support.grant',
  'tenant.export', 'tenant.delete', 'integrations.manage'
);
GRANT SELECT (requires_mfa) ON core.permissions TO authenticated;

CREATE OR REPLACE FUNCTION api.has_permission(
  p_tenant_id uuid,
  p_permission text,
  p_branch_id uuid DEFAULT NULL
)
RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT (SELECT active FROM core.current_session_state)
    AND EXISTS (
      SELECT 1 FROM core.membership_roles AS mr
      JOIN core.role_permissions AS rp
        ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
      JOIN core.permissions AS p ON p.id = rp.permission_id
      WHERE mr.tenant_id = p_tenant_id
        AND p.code = p_permission
        AND (NOT p.requires_mfa OR (SELECT auth.jwt()) ->> 'aal' = 'aal2')
        AND (mr.branch_id IS NULL OR mr.branch_id = p_branch_id)
    )
    AND (p_branch_id IS NULL OR EXISTS (
      SELECT 1 FROM core.branches AS b
      WHERE b.tenant_id = p_tenant_id AND b.id = p_branch_id AND b.status = 'active'
    ));
$$;

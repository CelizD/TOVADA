-- RD-02.03: versioned minimal identity read surface; all administrative writes denied.
-- No SECURITY DEFINER, no service_role grants and no editable JWT metadata.
GRANT USAGE ON SCHEMA core, api TO authenticated;
GRANT SELECT (id,user_id,display_name,locale) ON core.profiles TO authenticated;
GRANT SELECT (id,tenant_id,user_id,status) ON core.memberships TO authenticated;
CREATE POLICY profiles_read_self ON core.profiles FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()));
CREATE POLICY memberships_read_self ON core.memberships FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()) AND status = 'active');
-- A tenant may be discovered only by its own active member.
GRANT SELECT (id,name,slug,status) ON core.tenants TO authenticated;
CREATE POLICY tenants_read_member ON core.tenants FOR SELECT TO authenticated
  USING (status = 'active' AND EXISTS (
    SELECT 1 FROM core.memberships m
    WHERE m.tenant_id = tenants.id AND m.user_id = (SELECT auth.uid())
      AND m.status = 'active'
  ));
GRANT SELECT (id,tenant_id,membership_id,branch_id) ON core.branch_memberships TO authenticated;
CREATE POLICY branch_memberships_read_self ON core.branch_memberships FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM core.memberships m JOIN core.tenants t ON t.id=m.tenant_id
    WHERE m.tenant_id=branch_memberships.tenant_id AND m.id=branch_memberships.membership_id
      AND m.user_id=(SELECT auth.uid()) AND m.status='active' AND t.status='active'
  ));
GRANT SELECT (id,tenant_id,code,name,timezone,status) ON core.branches TO authenticated;
CREATE POLICY branches_read_assigned ON core.branches FOR SELECT TO authenticated
  USING (status='active' AND EXISTS (
    SELECT 1 FROM core.branch_memberships bm
    WHERE bm.tenant_id=branches.tenant_id AND bm.branch_id=branches.id
  ));
-- Only sanitized read projections. No settings, address, invitation tokens or role assignments.
CREATE VIEW api.my_profile WITH (security_invoker=true) AS
 SELECT id,display_name,locale FROM core.profiles;
CREATE VIEW api.my_tenants WITH (security_invoker=true) AS
 SELECT id,name,slug FROM core.tenants;
CREATE VIEW api.my_branches WITH (security_invoker=true) AS
 SELECT id,tenant_id,code,name,timezone FROM core.branches;
REVOKE ALL ON api.my_profile,api.my_tenants,api.my_branches FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON api.my_profile,api.my_tenants,api.my_branches TO authenticated;
-- No grants on invitations, roles, permissions or role mapping tables.
-- No INSERT, UPDATE or DELETE policies: deny by default.

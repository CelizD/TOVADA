-- RD-04.03: labels for eligible contexts, using the existing tenant and branch RLS.
CREATE VIEW api.my_branch_contexts WITH (security_invoker = true) AS
  SELECT t.id AS tenant_id, t.name AS tenant_name, t.slug AS tenant_slug,
         b.id AS branch_id, b.name AS branch_name, b.code AS branch_code
  FROM api.my_tenants t
  JOIN api.my_branches b ON b.tenant_id = t.id
  WHERE (SELECT api.current_session_active());
REVOKE ALL ON api.my_branch_contexts FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON api.my_branch_contexts TO authenticated;

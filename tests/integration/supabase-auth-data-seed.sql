INSERT INTO core.tenants (id, name, slug, status, base_currency, locale)
VALUES
  ('10000000-0000-4000-8000-000000000001', 'Tenant A', 'auth-data-a', 'active', 'MXN', 'es-MX'),
  ('10000000-0000-4000-8000-000000000002', 'Tenant B', 'auth-data-b', 'active', 'MXN', 'es-MX');

INSERT INTO core.memberships (id, tenant_id, user_id, status)
VALUES
  ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '__USER_A__', 'active'),
  ('20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', '__USER_B__', 'active');

INSERT INTO core.profiles (user_id, display_name, locale)
VALUES
  ('__USER_A__', 'Auth User A', 'es-MX'),
  ('__USER_B__', 'Auth User B', 'es-MX');

INSERT INTO core.branches (id, tenant_id, code, name, timezone, business_cutoff, currency, status)
VALUES
  ('30000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'A1', 'Assigned A', 'America/Tijuana', '04:00', 'MXN', 'active'),
  ('30000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000001', 'A2', 'Unassigned A', 'America/Tijuana', '04:00', 'MXN', 'active'),
  ('30000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000002', 'B1', 'Assigned B', 'America/Tijuana', '04:00', 'MXN', 'active');

INSERT INTO core.branch_memberships (tenant_id, membership_id, branch_id)
VALUES
  ('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000003');

BEGIN;

INSERT INTO core.roles (id, tenant_id, code, name, scope, status) VALUES
  ('40000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'manager', 'Gerente', 'branch', 'active'),
  ('40000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', 'accountant', 'Contador', 'tenant', 'active');

INSERT INTO core.role_permissions (tenant_id, role_id, permission_id)
SELECT '10000000-0000-4000-8000-000000000001'::uuid, '40000000-0000-4000-8000-000000000001'::uuid, id
FROM core.permissions WHERE code IN ('orders.read', 'orders.create', 'roles.read')
UNION ALL
SELECT '10000000-0000-4000-8000-000000000002'::uuid, '40000000-0000-4000-8000-000000000002'::uuid, id
FROM core.permissions WHERE code IN ('finance.read', 'branches.read', 'roles.write', 'roles.read');

INSERT INTO core.branches (id, tenant_id, code, name, timezone, business_cutoff, currency, status)
VALUES ('30000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000002',
        'B2', 'Unassigned B', 'America/Tijuana', '04:00', 'MXN', 'active');

INSERT INTO core.membership_roles (tenant_id, membership_id, role_id, branch_id) VALUES
  ('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '40000000-0000-4000-8000-000000000002', NULL);

DO $$
BEGIN
  BEGIN
    INSERT INTO core.membership_roles (tenant_id, membership_id, role_id) VALUES
      ('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'Branch role accepted a tenant-wide assignment';
  EXCEPTION WHEN foreign_key_violation THEN
    NULL;
  END;

  BEGIN
    INSERT INTO core.membership_roles (tenant_id, membership_id, role_id, branch_id) VALUES
      ('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002');
    RAISE EXCEPTION 'Branch role accepted an unassigned branch';
  EXCEPTION WHEN foreign_key_violation THEN
    NULL;
  END;

  IF has_table_privilege('authenticated', 'core.roles', 'INSERT,UPDATE,DELETE')
     OR has_table_privilege('authenticated', 'core.role_permissions', 'INSERT,UPDATE,DELETE')
     OR has_table_privilege('authenticated', 'core.membership_roles', 'INSERT,UPDATE,DELETE')
     OR has_table_privilege('authenticated', 'core.permissions', 'INSERT,UPDATE,DELETE') THEN
    RAISE EXCEPTION 'Authenticated role can modify grants or the permission catalog';
  END IF;
END;
$$;

COMMIT;

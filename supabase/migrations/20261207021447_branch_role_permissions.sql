-- RD-03.02 / FR-31: explicit grants with current tenant and branch scope.
ALTER TABLE core.roles
  ADD CONSTRAINT roles_scope_check CHECK (scope IN ('tenant', 'branch')),
  ADD CONSTRAINT roles_tenant_id_id_scope_key UNIQUE (tenant_id, id, scope);

ALTER TABLE core.membership_roles
  ADD COLUMN assignment_scope text GENERATED ALWAYS AS (
    CASE WHEN branch_id IS NULL THEN 'tenant' ELSE 'branch' END
  ) STORED;

-- The existing (tenant_id, role_id) index also serves this foreign key.
ALTER TABLE core.membership_roles
  ADD CONSTRAINT membership_roles_role_scope_fk
  FOREIGN KEY (tenant_id, role_id, assignment_scope)
  REFERENCES core.roles (tenant_id, id, scope) ON DELETE RESTRICT,
  ADD CONSTRAINT membership_roles_branch_eligibility_fk
  FOREIGN KEY (tenant_id, membership_id, branch_id)
  REFERENCES core.branch_memberships (tenant_id, membership_id, branch_id) ON DELETE RESTRICT;

INSERT INTO core.permissions (code, description) VALUES
  ('orders.read', 'Leer pedidos'),
  ('orders.create', 'Crear pedidos'),
  ('orders.cancel', 'Cancelar pedidos'),
  ('payments.capture', 'Capturar pagos'),
  ('refunds.request', 'Solicitar reembolsos'),
  ('refunds.approve', 'Aprobar reembolsos'),
  ('refunds.execute', 'Ejecutar reembolsos'),
  ('cash.open', 'Abrir caja'),
  ('cash.close', 'Cerrar caja'),
  ('cash.adjust', 'Ajustar caja'),
  ('stock.read', 'Leer existencias'),
  ('stock.adjust.request', 'Solicitar ajustes de inventario'),
  ('stock.adjust.approve', 'Aprobar ajustes de inventario'),
  ('recipes.publish', 'Publicar recetas'),
  ('prices.publish', 'Publicar precios'),
  ('finance.read', 'Leer información financiera'),
  ('finance.post', 'Registrar operaciones financieras'),
  ('finance.export', 'Exportar información financiera'),
  ('members.invite', 'Invitar miembros'),
  ('members.assign', 'Asignar roles a miembros'),
  ('members.revoke', 'Revocar membresías'),
  ('audit.read', 'Leer auditoría'),
  ('support.grant', 'Conceder acceso de soporte'),
  ('tenant.export', 'Exportar datos de una empresa'),
  ('tenant.delete', 'Solicitar eliminación de una empresa'),
  ('fiscal.issue', 'Emitir comprobantes fiscales'),
  ('fiscal.cancel', 'Cancelar comprobantes fiscales'),
  ('integrations.manage', 'Administrar integraciones'),
  ('roles.read', 'Consultar roles'),
  ('roles.write', 'Administrar definiciones de roles'),
  ('branches.read', 'Consultar sucursales'),
  ('branches.write', 'Administrar sucursales');

GRANT SELECT (tenant_id, membership_id, role_id, branch_id)
  ON core.membership_roles TO authenticated;
GRANT SELECT (tenant_id, id, status) ON core.roles TO authenticated;
GRANT SELECT (tenant_id, role_id, permission_id)
  ON core.role_permissions TO authenticated;
GRANT SELECT (id, code) ON core.permissions TO authenticated;

CREATE POLICY membership_roles_read_own ON core.membership_roles
  FOR SELECT TO authenticated USING (
    EXISTS (
      SELECT 1 FROM core.memberships AS m
      JOIN core.tenants AS t ON t.id = m.tenant_id
      WHERE m.tenant_id = membership_roles.tenant_id
        AND m.id = membership_roles.membership_id
        AND m.user_id = (SELECT auth.uid())
        AND m.status = 'active' AND t.status = 'active'
    )
    AND (branch_id IS NULL OR EXISTS (
      SELECT 1 FROM core.branch_memberships AS bm
      WHERE bm.tenant_id = membership_roles.tenant_id
        AND bm.membership_id = membership_roles.membership_id
        AND bm.branch_id = membership_roles.branch_id
    ))
  );

CREATE POLICY roles_read_assigned ON core.roles
  FOR SELECT TO authenticated USING (
    status = 'active' AND EXISTS (
      SELECT 1 FROM core.membership_roles AS mr
      WHERE mr.tenant_id = roles.tenant_id AND mr.role_id = roles.id
    )
  );

CREATE POLICY role_permissions_read_assigned ON core.role_permissions
  FOR SELECT TO authenticated USING (
    EXISTS (
      SELECT 1 FROM core.roles AS r
      WHERE r.tenant_id = role_permissions.tenant_id AND r.id = role_permissions.role_id
    )
  );

CREATE POLICY permissions_read_catalog ON core.permissions
  FOR SELECT TO authenticated USING (true);

-- Tenant-wide branch discovery requires its own explicit permission.
CREATE POLICY branches_read_tenant_grant ON core.branches
  FOR SELECT TO authenticated USING (
    status = 'active' AND EXISTS (
      SELECT 1 FROM core.membership_roles AS mr
      JOIN core.role_permissions AS rp
        ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
      JOIN core.permissions AS p ON p.id = rp.permission_id
      WHERE mr.tenant_id = branches.tenant_id AND mr.branch_id IS NULL
        AND p.code = 'branches.read'
    )
  );

-- This checks the current actor's capability. Resource ownership, station,
-- sharing, entitlements and step-up remain checks of each business command.
CREATE FUNCTION api.has_permission(
  p_tenant_id uuid,
  p_permission text,
  p_branch_id uuid DEFAULT NULL
)
RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT (SELECT auth.uid()) IS NOT NULL
    AND EXISTS (
      SELECT 1 FROM core.membership_roles AS mr
      JOIN core.role_permissions AS rp
        ON rp.tenant_id = mr.tenant_id AND rp.role_id = mr.role_id
      JOIN core.permissions AS p ON p.id = rp.permission_id
      WHERE mr.tenant_id = p_tenant_id
        AND p.code = p_permission
        AND (mr.branch_id IS NULL OR mr.branch_id = p_branch_id)
    )
    AND (p_branch_id IS NULL OR EXISTS (
      SELECT 1 FROM core.branches AS b
      WHERE b.tenant_id = p_tenant_id AND b.id = p_branch_id AND b.status = 'active'
    ));
$$;

REVOKE ALL ON FUNCTION api.has_permission(uuid, text, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.has_permission(uuid, text, uuid) TO authenticated;

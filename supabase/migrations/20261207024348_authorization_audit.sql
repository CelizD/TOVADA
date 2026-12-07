-- FR-31 / SECX-077: transactional audit of authorization changes and role reads.
CREATE TABLE ops.audit_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id) ON DELETE RESTRICT,
  branch_id uuid,
  requested_branch_id uuid,
  actor_id uuid,
  actor_user_id uuid DEFAULT (
    NULLIF(NULLIF(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid
  ),
  delegated_actor_id uuid,
  session_id uuid DEFAULT (
    NULLIF(NULLIF(current_setting('request.jwt.claims', true), '')::jsonb ->> 'session_id', '')::uuid
  ),
  database_actor name NOT NULL DEFAULT session_user,
  action text NOT NULL DEFAULT 'roles.read',
  resource_type text NOT NULL DEFAULT 'role_assignments',
  resource_id uuid,
  result text NOT NULL CHECK (result IN ('allowed', 'denied', 'applied')),
  request_id uuid NOT NULL DEFAULT gen_random_uuid(),
  changes jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, branch_id) REFERENCES core.branches(tenant_id, id),
  FOREIGN KEY (tenant_id, actor_id) REFERENCES core.memberships(tenant_id, id),
  FOREIGN KEY (tenant_id, delegated_actor_id) REFERENCES core.memberships(tenant_id, id)
);

CREATE INDEX audit_events_tenant_time ON ops.audit_events (tenant_id, created_at, id);
ALTER TABLE ops.audit_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ops.audit_events FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION ops.reject_audit_rewrite()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  RAISE EXCEPTION 'Audit events are append-only' USING ERRCODE = '42501';
END;
$$;
REVOKE ALL ON FUNCTION ops.reject_audit_rewrite() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER audit_events_append_only
  BEFORE UPDATE OR DELETE OR TRUNCATE ON ops.audit_events
  FOR EACH STATEMENT EXECUTE FUNCTION ops.reject_audit_rewrite();

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'tavora_audit_writer') THEN
    CREATE ROLE tavora_audit_writer NOLOGIN;
  END IF;
END;
$$;
GRANT USAGE ON SCHEMA ops TO tavora_audit_writer;
GRANT INSERT ON ops.audit_events TO tavora_audit_writer;
CREATE POLICY audit_authorization_changes ON ops.audit_events FOR INSERT
  TO tavora_audit_writer WITH CHECK (
    result = 'applied' AND action IN ('insert', 'update', 'delete')
    AND resource_type IN ('roles', 'role_permissions', 'membership_roles', 'memberships', 'branch_memberships')
  );

CREATE FUNCTION ops.record_authorization_change()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  previous jsonb := CASE WHEN TG_OP <> 'INSERT' THEN to_jsonb(OLD) END;
  updated jsonb := CASE WHEN TG_OP <> 'DELETE' THEN to_jsonb(NEW) END;
  event_row jsonb := COALESCE(updated, previous);
  before_fields jsonb;
  after_fields jsonb;
  fields constant text[] := ARRAY['status', 'scope', 'role_id', 'permission_id', 'membership_id', 'branch_id'];
BEGIN
  SELECT jsonb_object_agg(key, value) INTO before_fields
    FROM jsonb_each(previous) WHERE key = ANY(fields);
  SELECT jsonb_object_agg(key, value) INTO after_fields
    FROM jsonb_each(updated) WHERE key = ANY(fields);
  IF TG_OP <> 'UPDATE' OR before_fields IS DISTINCT FROM after_fields THEN
    INSERT INTO ops.audit_events (
      tenant_id, branch_id, action, resource_type, resource_id, result, changes
    ) VALUES (
      (event_row ->> 'tenant_id')::uuid, (event_row ->> 'branch_id')::uuid,
      lower(TG_OP), TG_TABLE_NAME, (event_row ->> 'id')::uuid, 'applied',
      jsonb_build_object('before', before_fields, 'after', after_fields)
    );
  END IF;
  RETURN NULL;
END;
$$;

CREATE TRIGGER audit_roles AFTER INSERT OR UPDATE OR DELETE ON core.roles
  FOR EACH ROW EXECUTE FUNCTION ops.record_authorization_change();
CREATE TRIGGER audit_role_permissions AFTER INSERT OR UPDATE OR DELETE ON core.role_permissions
  FOR EACH ROW EXECUTE FUNCTION ops.record_authorization_change();
CREATE TRIGGER audit_membership_roles AFTER INSERT OR UPDATE OR DELETE ON core.membership_roles
  FOR EACH ROW EXECUTE FUNCTION ops.record_authorization_change();
CREATE TRIGGER audit_memberships AFTER INSERT OR UPDATE OR DELETE ON core.memberships
  FOR EACH ROW EXECUTE FUNCTION ops.record_authorization_change();
CREATE TRIGGER audit_branch_memberships AFTER INSERT OR UPDATE OR DELETE ON core.branch_memberships
  FOR EACH ROW EXECUTE FUNCTION ops.record_authorization_change();

REVOKE ALL ON FUNCTION ops.record_authorization_change() FROM PUBLIC, anon, authenticated, service_role;
GRANT tavora_audit_writer TO postgres;
GRANT CREATE ON SCHEMA ops TO tavora_audit_writer;
ALTER FUNCTION ops.record_authorization_change() OWNER TO tavora_audit_writer;
REVOKE CREATE ON SCHEMA ops FROM tavora_audit_writer;
REVOKE tavora_audit_writer FROM postgres;

-- The private table is outside Data API. The invoker RPC can append only a
-- decision matching the same actor, membership, session and authorization check.
GRANT USAGE ON SCHEMA ops TO authenticated;
GRANT INSERT (tenant_id, branch_id, requested_branch_id, actor_id, result)
  ON ops.audit_events TO authenticated;
CREATE POLICY audit_own_role_read ON ops.audit_events FOR INSERT TO authenticated WITH CHECK (
  action = 'roles.read' AND resource_type = 'role_assignments'
  AND actor_user_id = (SELECT auth.uid())
  AND EXISTS (
    SELECT 1 FROM core.memberships m
    JOIN core.tenants t ON t.id = m.tenant_id
    WHERE m.tenant_id = audit_events.tenant_id AND m.id = audit_events.actor_id
      AND m.user_id = (SELECT auth.uid()) AND m.status = 'active' AND t.status = 'active'
  )
  AND result = CASE WHEN api.has_permission(tenant_id, 'roles.read', requested_branch_id)
                    THEN 'allowed' ELSE 'denied' END
  AND branch_id IS NOT DISTINCT FROM (
    CASE WHEN result = 'allowed' THEN requested_branch_id END
  )
);

GRANT SELECT (code, name) ON core.roles TO authenticated;
CREATE FUNCTION api.my_role_assignments(p_tenant_id uuid, p_branch_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
DECLARE
  actor uuid;
  allowed boolean;
  assignments jsonb := '[]'::jsonb;
BEGIN
  SELECT m.id INTO actor FROM core.memberships m
    JOIN core.tenants t ON t.id = m.tenant_id
    WHERE m.tenant_id = p_tenant_id AND m.user_id = (SELECT auth.uid())
      AND m.status = 'active' AND t.status = 'active';
  IF actor IS NULL THEN
    RETURN jsonb_build_object('allowed', false, 'assignments', assignments);
  END IF;

  -- Check and project in the same statement snapshot. Audit RLS checks again
  -- before appending, so a concurrent permission change cannot leak the result.
  SELECT q.permitted,
    CASE WHEN q.permitted THEN COALESCE((
      SELECT jsonb_agg(jsonb_build_object('roleId', r.id, 'code', r.code,
                                        'name', r.name, 'branchId', mr.branch_id)
                       ORDER BY r.code, r.id)
      FROM core.membership_roles mr
      JOIN core.roles r ON r.tenant_id = mr.tenant_id AND r.id = mr.role_id
      WHERE mr.tenant_id = p_tenant_id AND mr.membership_id = actor
        AND (mr.branch_id IS NULL OR mr.branch_id = p_branch_id)
    ), '[]'::jsonb) ELSE '[]'::jsonb END
  INTO allowed, assignments
  FROM (SELECT api.has_permission(p_tenant_id, 'roles.read', p_branch_id) AS permitted) q;

  INSERT INTO ops.audit_events (tenant_id, branch_id, requested_branch_id, actor_id, result)
  VALUES (p_tenant_id, CASE WHEN allowed THEN p_branch_id END, p_branch_id, actor,
          CASE WHEN allowed THEN 'allowed' ELSE 'denied' END);
  RETURN jsonb_build_object('allowed', allowed, 'assignments', assignments);
END;
$$;
REVOKE ALL ON FUNCTION api.my_role_assignments(uuid, uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.my_role_assignments(uuid, uuid) TO authenticated;

DO $$
DECLARE
  own_tenant constant uuid := '10000000-0000-4000-8000-000000000001';
  own_branch constant uuid := '30000000-0000-4000-8000-000000000001';
  own_membership constant uuid := '20000000-0000-4000-8000-000000000001';
  role_read uuid := (SELECT id FROM core.permissions WHERE code = 'roles.read');
  before_count bigint;
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM ops.audit_events allowed
    JOIN ops.audit_events change ON change.tenant_id = allowed.tenant_id
    JOIN ops.audit_events denied ON denied.tenant_id = allowed.tenant_id
    JOIN core.memberships m ON m.tenant_id = allowed.tenant_id AND m.id = allowed.actor_id
    WHERE allowed.tenant_id = own_tenant AND allowed.actor_id = own_membership
      AND allowed.action = 'roles.read' AND allowed.result = 'allowed'
      AND allowed.actor_user_id = m.user_id AND allowed.session_id IS NOT NULL
      AND allowed.branch_id = own_branch
      AND change.action = 'delete' AND change.resource_type = 'role_permissions'
      AND change.changes -> 'before' ->> 'permission_id' = role_read::text
      AND denied.action = 'roles.read' AND denied.result = 'denied'
      AND denied.actor_id = allowed.actor_id AND denied.actor_user_id = allowed.actor_user_id
      AND denied.session_id = allowed.session_id AND denied.requested_branch_id = own_branch
      AND denied.branch_id IS NULL
      AND allowed.created_at < change.created_at AND change.created_at < denied.created_at
      AND allowed.request_id <> denied.request_id
  ) THEN
    RAISE EXCEPTION 'AT-X12 audit sequence not found for the same actor and session';
  END IF;

  IF EXISTS (
    SELECT 1 FROM ops.audit_events
    WHERE action = 'roles.read' AND (changes <> '{}'::jsonb OR actor_user_id IS NULL)
  ) THEN
    RAISE EXCEPTION 'Read events have unexpected payload or actor';
  END IF;
  IF has_table_privilege('authenticated', 'ops.audit_events', 'SELECT,UPDATE,DELETE,TRUNCATE')
     OR has_table_privilege('anon', 'ops.audit_events', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
     OR has_column_privilege('authenticated', 'ops.audit_events', 'actor_user_id', 'INSERT')
     OR has_function_privilege('authenticated', 'ops.record_authorization_change()', 'EXECUTE') THEN
    RAISE EXCEPTION 'Unexpected audit read, tamper or actor-forgery privileges';
  END IF;

  BEGIN
    UPDATE ops.audit_events SET result = 'allowed' WHERE tenant_id = own_tenant;
    RAISE EXCEPTION 'Audit rewrite succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    DELETE FROM ops.audit_events WHERE tenant_id = own_tenant;
    RAISE EXCEPTION 'Audit deletion succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    TRUNCATE ops.audit_events;
    RAISE EXCEPTION 'Audit truncation succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  SELECT count(*) INTO before_count FROM ops.audit_events;
  BEGIN
    UPDATE core.roles SET status = 'inactive'
    WHERE id = '40000000-0000-4000-8000-000000000001';
    RAISE EXCEPTION 'rollback probe' USING ERRCODE = 'P4321';
  EXCEPTION WHEN SQLSTATE 'P4321' THEN NULL;
  END;
  IF (SELECT count(*) FROM ops.audit_events) <> before_count THEN
    RAISE EXCEPTION 'Rolled-back change left an audit event';
  END IF;
END;
$$;

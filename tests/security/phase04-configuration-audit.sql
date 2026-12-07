BEGIN;

SET LOCAL request.jwt.claims = :'audit_claims';
SET LOCAL ROLE authenticated;

SELECT set_config('test.audit_tenant', company ->> 'tenantId', true) AS tenant_context,
       set_config('test.audit_branch', company ->> 'branchId', true) AS branch_context
FROM api.onboard_company('04040000-0000-4000-8000-000000000001',
  'Audit company', 'audit-config-rd0404', 'Audit branch', 'MXN', 'America/Tijuana', '04:00') AS company;

DO $$
DECLARE
  tenant uuid := current_setting('test.audit_tenant')::uuid;
  branch uuid := current_setting('test.audit_branch')::uuid;
BEGIN
  IF api.update_branch_operating_settings(tenant, branch, 1, 'USD', 'America/Mexico_City', '05:30') <> '2' THEN
    RAISE EXCEPTION 'Expected revision 2';
  END IF;
  BEGIN
    PERFORM api.update_branch_operating_settings(tenant, branch, 1, 'MXN', 'America/Tijuana', '06:00');
    RAISE EXCEPTION 'Stale revision was accepted';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  IF api.update_branch_operating_settings(tenant, branch, 2, 'USD', 'America/Mexico_City', '05:30') <> '3' THEN
    RAISE EXCEPTION 'Expected compatible revision on unchanged save';
  END IF;
  IF api.update_branch_operating_settings(tenant, branch, 3, 'USD', 'America/Mexico_City', '06:00') <> '4' THEN
    RAISE EXCEPTION 'Expected revision 4';
  END IF;
  BEGIN
    UPDATE ops.audit_events SET changes = '{}';
    RAISE EXCEPTION 'Authenticated writer modified audit';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    DELETE FROM ops.audit_events;
    RAISE EXCEPTION 'Authenticated writer removed audit';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;

RESET ROLE;
DO $$
DECLARE
  tenant uuid := current_setting('test.audit_tenant')::uuid;
  branch uuid := current_setting('test.audit_branch')::uuid;
BEGIN
  IF has_column_privilege('authenticated', 'ops.audit_events', 'action', 'INSERT')
     OR has_column_privilege('authenticated', 'ops.audit_events', 'changes', 'SELECT')
     OR has_function_privilege('authenticated', 'ops.record_branch_operating_settings_change()', 'EXECUTE')
     OR has_table_privilege('tavora_branch_configurator', 'ops.audit_events', 'SELECT,UPDATE,DELETE,TRUNCATE') THEN
    RAISE EXCEPTION 'Unexpected audit privileges';
  END IF;
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id = tenant AND action = 'branch.settings.update') <> 2 THEN
    RAISE EXCEPTION 'Expected one event per real change, with none for stale or unchanged saves';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM ops.audit_events a
    JOIN core.memberships m ON m.tenant_id = a.tenant_id AND m.id = a.actor_id
    WHERE a.tenant_id = tenant AND a.branch_id = branch AND a.resource_id = branch
      AND a.actor_user_id = m.user_id AND a.actor_user_id = auth.uid()
      AND a.session_id = (auth.jwt() ->> 'session_id')::uuid
      AND a.created_at IS NOT NULL AND a.request_id IS NOT NULL
      AND a.action = 'branch.settings.update' AND a.resource_type = 'branches'
      AND a.result = 'applied' AND a.reason_code = 'operating_settings_adjustment'
      AND a.changes = '{
        "before":{"currency":"MXN","timezone":"America/Tijuana","business_cutoff":"04:00:00"},
        "after":{"currency":"USD","timezone":"America/Mexico_City","business_cutoff":"05:30:00"},
        "from_version":"1","to_version":"2"
      }'::jsonb
  ) THEN
    RAISE EXCEPTION 'Expected the exact sanitized change, actor, scope, session and reason';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM ops.audit_events
    WHERE tenant_id = tenant AND action = 'branch.settings.update'
      AND changes = '{"before":{"business_cutoff":"05:30:00"},"after":{"business_cutoff":"06:00:00"},
                      "from_version":"3","to_version":"4"}'::jsonb
  ) THEN
    RAISE EXCEPTION 'Unchanged fields were included or the change was lost';
  END IF;
END;
$$;

-- Reject the new audit event after the settings UPDATE has reached the trigger.
-- Existing events are untouched and the entire fixture is disposable.
ALTER TABLE ops.audit_events ADD CONSTRAINT audit_failure_probe
  CHECK (action <> 'branch.settings.update') NOT VALID;
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  rejected_constraint text;
BEGIN
  BEGIN
    PERFORM api.update_branch_operating_settings(
      current_setting('test.audit_tenant')::uuid, current_setting('test.audit_branch')::uuid,
      4, 'USD', 'America/Mexico_City', '07:00'
    );
    RAISE EXCEPTION 'Change succeeded without audit';
  EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS rejected_constraint = CONSTRAINT_NAME;
    IF rejected_constraint <> 'audit_failure_probe' THEN RAISE; END IF;
  END;
END;
$$;
RESET ROLE;
ALTER TABLE ops.audit_events DROP CONSTRAINT audit_failure_probe;

DO $$
DECLARE
  tenant uuid := current_setting('test.audit_tenant')::uuid;
  branch uuid := current_setting('test.audit_branch')::uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM core.branches WHERE id = branch AND version = 4 AND business_cutoff = '06:00')
     OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id = tenant AND action = 'branch.settings.update') <> 2 THEN
    RAISE EXCEPTION 'Failed audit insertion did not roll back the setting and version';
  END IF;

  PERFORM set_config('request.jwt.claims', '{}', true);
  UPDATE core.branches SET timezone = 'fixture-secret-do-not-log',
    address = '{"marker":"fixture-address-do-not-log"}'
  WHERE id = branch;
  IF NOT EXISTS (
    SELECT 1 FROM ops.audit_events
    WHERE tenant_id = tenant AND action = 'branch.settings.update' AND actor_id IS NULL
      AND actor_user_id IS NULL AND session_id IS NULL AND database_actor = session_user
      AND changes -> 'after' = '{"timezone":"[redactado]"}'::jsonb
  ) OR EXISTS (
    SELECT 1 FROM ops.audit_events
    WHERE tenant_id = tenant AND changes::text LIKE '%do-not-log%'
  ) THEN
    RAISE EXCEPTION 'Administrative audit did not redact non-operating or invalid values';
  END IF;
END;
$$;

ROLLBACK;

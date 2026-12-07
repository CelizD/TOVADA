-- RD-04.04: append only the changed operating values in the same transaction.
ALTER TABLE ops.audit_events ADD COLUMN reason_code text;

GRANT INSERT (tenant_id, branch_id, actor_id, action, resource_type, resource_id,
              result, reason_code, changes)
  ON ops.audit_events TO tavora_branch_configurator;

CREATE POLICY audit_branch_operating_settings ON ops.audit_events
  FOR INSERT TO tavora_branch_configurator WITH CHECK (
    action = 'branch.settings.update'
    AND resource_type = 'branches'
    AND resource_id = branch_id
    AND result = 'applied'
    AND reason_code = 'operating_settings_adjustment'
    AND actor_user_id = (SELECT auth.uid())
    AND session_id IS NOT NULL
    AND EXISTS (
      SELECT 1 FROM core.memberships m
      WHERE m.tenant_id = audit_events.tenant_id AND m.id = audit_events.actor_id
        AND m.user_id = (SELECT auth.uid()) AND m.status = 'active'
    )
    AND api.has_permission(tenant_id, 'branches.write', branch_id)
  );

CREATE FUNCTION ops.record_branch_operating_settings_change()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
DECLARE
  actor uuid;
  previous_timezone text;
  updated_timezone text;
BEGIN
  SELECT id INTO actor FROM core.memberships
  WHERE tenant_id = NEW.tenant_id AND user_id = (SELECT auth.uid()) AND status = 'active';

  -- Legacy rows and administrative writes may contain values the application
  -- would reject. Never copy arbitrary text from a timezone column into audit.
  IF OLD.timezone IS DISTINCT FROM NEW.timezone THEN
    SELECT max(name) FILTER (WHERE name = OLD.timezone),
           max(name) FILTER (WHERE name = NEW.timezone)
      INTO previous_timezone, updated_timezone
    FROM pg_catalog.pg_timezone_names
    WHERE name IN (OLD.timezone, NEW.timezone);
    previous_timezone := coalesce(previous_timezone, '[redactado]');
    updated_timezone := coalesce(updated_timezone, '[redactado]');
  END IF;

  INSERT INTO ops.audit_events (
    tenant_id, branch_id, actor_id, action, resource_type, resource_id,
    result, reason_code, changes
  ) VALUES (
    NEW.tenant_id, NEW.id, actor, 'branch.settings.update', 'branches', NEW.id,
    'applied', 'operating_settings_adjustment',
    jsonb_build_object(
      'before', jsonb_strip_nulls(jsonb_build_object(
        'currency', CASE WHEN OLD.currency IS DISTINCT FROM NEW.currency THEN OLD.currency END,
        'timezone', previous_timezone,
        'business_cutoff', CASE WHEN OLD.business_cutoff IS DISTINCT FROM NEW.business_cutoff
                                THEN OLD.business_cutoff END
      )),
      'after', jsonb_strip_nulls(jsonb_build_object(
        'currency', CASE WHEN OLD.currency IS DISTINCT FROM NEW.currency THEN NEW.currency END,
        'timezone', updated_timezone,
        'business_cutoff', CASE WHEN OLD.business_cutoff IS DISTINCT FROM NEW.business_cutoff
                                THEN NEW.business_cutoff END
      )),
      'from_version', OLD.version::text,
      'to_version', NEW.version::text
    )
  );
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION ops.record_branch_operating_settings_change()
  FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER audit_branch_operating_settings
  AFTER UPDATE OF currency, timezone, business_cutoff ON core.branches
  FOR EACH ROW
  WHEN ((OLD.currency, OLD.timezone, OLD.business_cutoff)
        IS DISTINCT FROM (NEW.currency, NEW.timezone, NEW.business_cutoff))
  EXECUTE FUNCTION ops.record_branch_operating_settings_change();

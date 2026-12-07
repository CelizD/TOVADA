-- RD-04.02: versioned operating settings per branch.
CREATE FUNCTION core.operating_date(p_at timestamptz, p_timezone text, p_cutoff time)
RETURNS date LANGUAGE sql STABLE STRICT SET search_path = ''
AS $$
  SELECT local_day - CASE
    WHEN p_at < ((local_day + p_cutoff) AT TIME ZONE p_timezone) THEN 1 ELSE 0 END
  FROM (SELECT (p_at AT TIME ZONE p_timezone)::date AS local_day) d;
$$;
REVOKE ALL ON FUNCTION core.operating_date(timestamptz, text, time)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION core.operating_date(timestamptz, text, time) TO authenticated;

GRANT SELECT (currency, business_cutoff, version) ON core.branches TO authenticated;

CREATE VIEW api.my_branch_operating_settings WITH (security_invoker = true) AS
  SELECT b.id, b.tenant_id, t.name AS tenant_name, b.name, b.currency, b.timezone,
         to_char(date '2000-01-01' + b.business_cutoff, 'HH24:MI') AS cutoff, b.version::text AS version,
         core.operating_date(statement_timestamp(), b.timezone, b.business_cutoff) AS operating_date,
         api.has_permission(b.tenant_id, 'branches.write', b.id) AS can_write
  FROM core.branches b
  JOIN core.tenants t ON t.id = b.tenant_id
  WHERE api.has_permission(b.tenant_id, 'branches.read', b.id);
REVOKE ALL ON api.my_branch_operating_settings FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON api.my_branch_operating_settings TO authenticated;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'tavora_branch_configurator') THEN
    CREATE ROLE tavora_branch_configurator NOLOGIN;
  END IF;
END;
$$;
-- The command owner inherits the caller-scoped read policies and alone can update these columns.
GRANT authenticated TO tavora_branch_configurator;
GRANT UPDATE (currency, timezone, business_cutoff, version, updated_at, updated_by)
  ON core.branches TO tavora_branch_configurator;
GRANT SELECT (id) ON core.company_onboarding_actor TO tavora_branch_configurator;
CREATE POLICY branch_operating_settings_update ON core.branches
  FOR UPDATE TO tavora_branch_configurator
  USING (status = 'active' AND (SELECT active FROM core.current_session_state))
  WITH CHECK (status = 'active');

CREATE FUNCTION core.update_branch_operating_settings(
  p_tenant_id uuid, p_branch_id uuid, p_expected_version bigint,
  p_currency text, p_timezone text, p_cutoff text
)
RETURNS text LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  actor uuid;
  new_version text;
BEGIN
  IF p_tenant_id IS NULL OR p_branch_id IS NULL
     OR NOT api.has_permission(p_tenant_id, 'branches.read', p_branch_id)
     OR NOT api.has_permission(p_tenant_id, 'branches.write', p_branch_id)
     OR NOT EXISTS (SELECT 1 FROM core.company_onboarding_actor) THEN
    RAISE EXCEPTION 'branch_settings_forbidden' USING ERRCODE = '42501';
  END IF;

  IF p_expected_version IS NULL OR p_expected_version < 1
     OR p_currency IS NULL OR p_currency NOT IN ('MXN', 'USD')
     OR p_cutoff IS NULL OR p_cutoff !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
     OR p_timezone IS NULL OR char_length(p_timezone) > 100
     OR (p_timezone <> 'UTC' AND position('/' IN p_timezone) = 0)
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name = p_timezone) THEN
    RAISE EXCEPTION 'branch_settings_invalid' USING ERRCODE = 'PT422';
  END IF;

  SELECT id INTO STRICT actor FROM core.memberships
  WHERE tenant_id = p_tenant_id AND user_id = (SELECT auth.uid()) AND status = 'active';

  UPDATE core.branches
  SET currency = p_currency, timezone = p_timezone, business_cutoff = p_cutoff::time,
      version = version + 1, updated_at = statement_timestamp(), updated_by = actor
  WHERE tenant_id = p_tenant_id AND id = p_branch_id AND version = p_expected_version
    AND api.has_permission(p_tenant_id, 'branches.write', p_branch_id)
    AND EXISTS (SELECT 1 FROM core.company_onboarding_actor)
  RETURNING version::text INTO new_version;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'branch_settings_stale' USING ERRCODE = 'PT409';
  END IF;
  RETURN new_version;
END;
$$;
REVOKE ALL ON FUNCTION core.update_branch_operating_settings(uuid, uuid, bigint, text, text, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION core.update_branch_operating_settings(uuid, uuid, bigint, text, text, text)
  TO authenticated;
GRANT tavora_branch_configurator TO postgres;
GRANT CREATE ON SCHEMA core TO tavora_branch_configurator;
ALTER FUNCTION core.update_branch_operating_settings(uuid, uuid, bigint, text, text, text)
  OWNER TO tavora_branch_configurator;
REVOKE CREATE ON SCHEMA core FROM tavora_branch_configurator;
REVOKE tavora_branch_configurator FROM postgres;

CREATE FUNCTION api.update_branch_operating_settings(
  p_tenant_id uuid, p_branch_id uuid, p_expected_version bigint,
  p_currency text, p_timezone text, p_cutoff text
)
RETURNS text LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT core.update_branch_operating_settings(
    p_tenant_id, p_branch_id, p_expected_version, p_currency, p_timezone, p_cutoff);
$$;
REVOKE ALL ON FUNCTION api.update_branch_operating_settings(uuid, uuid, bigint, text, text, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION api.update_branch_operating_settings(uuid, uuid, bigint, text, text, text)
  TO authenticated;

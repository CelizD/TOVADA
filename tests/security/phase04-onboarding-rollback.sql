BEGIN;

-- Remove one required grant only inside this isolated transaction. The command
-- reaches a failure after inserting the company, branch and owner.
DELETE FROM core.permissions WHERE code = 'audit.read';
SELECT set_config('request.jwt.claims', :'onboarding_claims', true) AS fixture_claims \gset
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  BEGIN
    PERFORM api.onboard_company(
      '04010000-0000-4000-8000-000000000001', 'Rollback fixture', 'rollback-rd0401',
      'First branch', 'MXN', 'America/Tijuana', '04:00'
    );
    RAISE EXCEPTION 'Expected provisioning to fail after its initial writes';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'onboarding_bootstrap_permissions_missing' THEN RAISE; END IF;
  END;
END;
$$;
RESET ROLE;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM core.tenants WHERE slug = 'rollback-rd0401')
     OR EXISTS (SELECT 1 FROM core.company_onboarding_requests WHERE request_id = '04010000-0000-4000-8000-000000000001')
     OR EXISTS (SELECT 1 FROM ops.audit_events WHERE request_id = '04010000-0000-4000-8000-000000000001') THEN
    RAISE EXCEPTION 'Provisioning failure left company, receipt or audit state';
  END IF;
END;
$$;
ROLLBACK;

BEGIN;
DO $$ BEGIN
 IF (SELECT count(*) FROM core.tenants) <> 2 OR (SELECT count(*) FROM core.memberships) <> 2 OR (SELECT count(*) FROM core.branches) <> 3 OR (SELECT count(*) FROM core.profiles) <> 2 OR (SELECT count(*) FROM core.branch_memberships) <> 2 THEN
  RAISE EXCEPTION 'Restored row counts differ';
 END IF;
 IF EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='core' AND c.relkind='r' AND NOT c.relrowsecurity) THEN
  RAISE EXCEPTION 'RLS missing after restore';
 END IF;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='api' AND c.relkind='v' AND c.reloptions @> ARRAY['security_invoker=true']) <> 3 THEN
  RAISE EXCEPTION 'Invoker views missing after restore';
 END IF;
 BEGIN
  INSERT INTO core.branch_memberships(tenant_id,membership_id,branch_id) VALUES ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000003');
  RAISE EXCEPTION 'Restored FK permits cross-tenant branch';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
END $$;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
DO $$ BEGIN
 IF (SELECT count(*) FROM api.my_tenants) <> 1 OR NOT EXISTS (SELECT 1 FROM api.my_tenants WHERE slug='rls-a') OR (SELECT count(*) FROM api.my_branches) <> 1 OR NOT EXISTS (SELECT 1 FROM api.my_branches WHERE code='A1') THEN
  RAISE EXCEPTION 'Restored A isolation failed';
 END IF;
 BEGIN
  UPDATE core.memberships SET status='active';
  RAISE EXCEPTION 'Restored privileges allow unauthorized writes';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
DO $$ BEGIN
 IF (SELECT count(*) FROM api.my_tenants) <> 1 OR NOT EXISTS (SELECT 1 FROM api.my_tenants WHERE slug='rls-b') OR (SELECT count(*) FROM api.my_branches) <> 1 OR NOT EXISTS (SELECT 1 FROM api.my_branches WHERE code='B1') THEN
  RAISE EXCEPTION 'Restored B isolation failed';
 END IF;
END $$;
RESET ROLE;
SET LOCAL ROLE anon;
DO $$ BEGIN
 BEGIN
  PERFORM id FROM api.my_tenants;
  RAISE EXCEPTION 'Restored anonymous access permitted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
ROLLBACK;

BEGIN;
INSERT INTO auth.users(id) VALUES ('00000000-0000-4000-8000-000000000001'),('00000000-0000-4000-8000-000000000002');
INSERT INTO core.tenants(id,name,slug,status,base_currency,locale) VALUES
 ('10000000-0000-4000-8000-000000000001','A','rls-a','active','MXN','es-MX'),
 ('10000000-0000-4000-8000-000000000002','B','rls-b','active','MXN','es-MX');
INSERT INTO core.memberships(id,tenant_id,user_id,status) VALUES
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','active'),
 ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000002','active');
INSERT INTO core.profiles(user_id,display_name,locale) VALUES
 ('00000000-0000-4000-8000-000000000001','A','es-MX'),('00000000-0000-4000-8000-000000000002','B','es-MX');
INSERT INTO core.branches(id,tenant_id,code,name,timezone,business_cutoff,currency,status) VALUES
 ('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','A1','Assigned','America/Tijuana','04:00','MXN','active'),
 ('30000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','A2','Unassigned','America/Tijuana','04:00','MXN','active'),
 ('30000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000002','B1','Other','America/Tijuana','04:00','MXN','active');
INSERT INTO core.branch_memberships(tenant_id,membership_id,branch_id) VALUES
 ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001'),
 ('10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000003');
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
DO $$
BEGIN
 IF (SELECT count(*) FROM api.my_profile)<>1 OR (SELECT count(*) FROM api.my_tenants)<>1 OR (SELECT count(*) FROM api.my_branches)<>1 THEN RAISE EXCEPTION 'Unexpected identity visibility'; END IF;
 IF NOT EXISTS (SELECT 1 FROM api.my_branches WHERE code='A1') THEN RAISE EXCEPTION 'Assigned branch missing'; END IF;
 IF EXISTS (SELECT 1 FROM api.my_tenants WHERE slug='rls-b') THEN RAISE EXCEPTION 'Cross-tenant visibility'; END IF;
 IF EXISTS (SELECT 1 FROM api.my_branches WHERE code IN ('A2','B1')) THEN RAISE EXCEPTION 'Unassigned branch visibility'; END IF;
 BEGIN
  INSERT INTO core.memberships(tenant_id,user_id,status) VALUES ('10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001','active');
  RAISE EXCEPTION 'Membership escalation accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  UPDATE core.memberships SET status='active';
  RAISE EXCEPTION 'Unauthorized update accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  DELETE FROM core.memberships;
  RAISE EXCEPTION 'Unauthorized delete accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM token_hash FROM core.invitations;
  RAISE EXCEPTION 'Invitation secret readable';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM settings FROM core.tenants;
  RAISE EXCEPTION 'Tenant settings readable';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
DO $$ BEGIN
 IF (SELECT count(*) FROM api.my_tenants)<>1 OR NOT EXISTS (SELECT 1 FROM api.my_tenants WHERE slug='rls-b') OR (SELECT count(*) FROM api.my_branches)<>1 OR NOT EXISTS (SELECT 1 FROM api.my_branches WHERE code='B1') THEN RAISE EXCEPTION 'Second identity isolation failed'; END IF;
END $$;
RESET ROLE;
UPDATE core.memberships SET status='revoked' WHERE id='20000000-0000-4000-8000-000000000002';
SET LOCAL ROLE authenticated;
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM api.my_tenants) OR EXISTS (SELECT 1 FROM api.my_branches) THEN RAISE EXCEPTION 'Revoked membership retained access'; END IF;
END $$;
SELECT set_config('request.jwt.claim.sub','',true);
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM api.my_profile) OR EXISTS (SELECT 1 FROM api.my_tenants) THEN RAISE EXCEPTION 'Missing identity retained access'; END IF;
END $$;
RESET ROLE;
SET LOCAL ROLE anon;
DO $$ BEGIN
 BEGIN
  PERFORM id FROM api.my_tenants;
  RAISE EXCEPTION 'Anonymous access accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
ROLLBACK;

BEGIN;
DO $$
DECLARE a uuid; b uuid; u uuid := gen_random_uuid(); v uuid := gen_random_uuid(); m uuid; n uuid; br uuid; rr uuid; t text;
BEGIN
 INSERT INTO auth.users VALUES (u),(v);
 INSERT INTO core.tenants(name,slug,status,base_currency,locale) VALUES ('A','a','active','MXN','es-MX') RETURNING id INTO a;
 INSERT INTO core.tenants(name,slug,status,base_currency,locale) VALUES ('B','b','active','MXN','es-MX') RETURNING id INTO b;
 INSERT INTO core.memberships(tenant_id,user_id,status) VALUES (a,u,'active') RETURNING id INTO m;
 INSERT INTO core.memberships(tenant_id,user_id,status) VALUES (b,v,'active') RETURNING id INTO n;
 INSERT INTO core.branches(tenant_id,code,name,timezone,business_cutoff,currency,status) VALUES (b,'01','B','America/Tijuana','04:00','MXN','active') RETURNING id INTO br;
 INSERT INTO core.roles(tenant_id,code,name,scope,status) VALUES (a,'owner','Owner','tenant','active') RETURNING id INTO rr;
 INSERT INTO core.membership_roles(tenant_id,membership_id,role_id) VALUES (a,m,rr);
 BEGIN
  INSERT INTO core.branch_memberships(tenant_id,membership_id,branch_id) VALUES (a,m,br);
  RAISE EXCEPTION 'Cross-tenant branch accepted';
 EXCEPTION WHEN foreign_key_violation THEN NULL;
 END;
 BEGIN
  INSERT INTO core.membership_roles(tenant_id,membership_id,role_id) VALUES (a,n,rr);
  RAISE EXCEPTION 'Cross-tenant member accepted';
 EXCEPTION WHEN foreign_key_violation THEN NULL;
 END;
 BEGIN
  INSERT INTO core.membership_roles(tenant_id,membership_id,role_id) VALUES (a,m,rr);
  RAISE EXCEPTION 'Duplicate tenant-wide role accepted';
 EXCEPTION WHEN unique_violation THEN NULL;
 END;
 BEGIN
  UPDATE core.memberships SET updated_by=n WHERE id=m;
  RAISE EXCEPTION 'Cross-tenant actor accepted';
 EXCEPTION WHEN foreign_key_violation THEN NULL;
 END;
 FOREACH t IN ARRAY ARRAY['tenants','profiles','permissions','memberships','branches','roles','branch_memberships','role_permissions','membership_roles','invitations'] LOOP
  IF NOT EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace WHERE ns.nspname='core' AND c.relname=t AND c.relrowsecurity) THEN
   RAISE EXCEPTION 'Missing RLS: %',t;
  END IF;
  IF has_table_privilege('authenticated',format('core.%I',t),'SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('anon',format('core.%I',t),'SELECT,INSERT,UPDATE,DELETE') THEN
   RAISE EXCEPTION 'Unexpected table privileges: %',t;
  END IF;
 END LOOP;
END $$;
ROLLBACK;

DO $$
DECLARE s text; r text;
BEGIN
  FOREACH s IN ARRAY ARRAY['core', 'catalog', 'sales', 'inventory', 'finance', 'crm', 'workforce', 'fiscal', 'platform', 'ops', 'api'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = s) THEN
      RAISE EXCEPTION 'Missing schema: %', s;
    END IF;
    FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
      IF has_schema_privilege(r,s,'USAGE') OR has_schema_privilege(r,s,'CREATE') THEN
        RAISE EXCEPTION 'Unexpected schema privilege: % %', r,s;
      END IF;
    END LOOP;
  END LOOP;
END $$;

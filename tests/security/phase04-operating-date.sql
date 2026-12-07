DO $$
DECLARE
  sample record;
BEGIN
  FOR sample IN SELECT * FROM (VALUES
    ('2026-12-06 11:59:59+00'::timestamptz, '04:00'::time, '2026-12-05'::date),
    ('2026-12-06 12:00:00+00', '04:00', '2026-12-06'),
    ('2026-03-08 10:29:59+00', '02:30', '2026-03-07'),
    ('2026-03-08 10:30:00+00', '02:30', '2026-03-08'),
    ('2026-11-01 08:30:00+00', '01:30', '2026-10-31'),
    ('2026-11-01 09:29:59+00', '01:30', '2026-10-31'),
    ('2026-11-01 09:30:00+00', '01:30', '2026-11-01')
  ) AS cases(instant, cutoff, expected)
  LOOP
    IF core.operating_date(sample.instant, 'America/Tijuana', sample.cutoff)
       IS DISTINCT FROM sample.expected THEN
      RAISE EXCEPTION 'Wrong operating date for % at cutoff %', sample.instant, sample.cutoff;
    END IF;
  END LOOP;

  IF has_column_privilege('authenticated', 'core.branches', 'currency', 'UPDATE')
     OR has_function_privilege('anon',
       'api.update_branch_operating_settings(uuid,uuid,bigint,text,text,text)', 'EXECUTE')
     OR has_function_privilege('service_role',
       'api.update_branch_operating_settings(uuid,uuid,bigint,text,text,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Branch settings write privileges are too broad';
  END IF;
END;
$$;

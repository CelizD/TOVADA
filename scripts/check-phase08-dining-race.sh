#!/usr/bin/env bash
set -euo pipefail

race_db="${TAVORA_TEST_DB_URL:?Local Supabase database is required}"
race_claims="${TAVORA_TEST_CASH_CLAIMS:?Synthetic operator claims are required}"
if [[ "$race_db" != *"@127.0.0.1:"* ]]; then
  echo 'Dining concurrency requires disposable local Supabase' >&2
  exit 1
fi
race_dir="$(mktemp -d)"
trap 'rm -f "$race_dir"/left.out "$race_dir"/right.out "$race_dir"/left.err "$race_dir"/right.err; rmdir "$race_dir"' EXIT

setup="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
WITH company AS (
  SELECT api.onboard_company(gen_random_uuid(),'Dining concurrency',
    'dining-race-' || left(gen_random_uuid()::text,12),'Centro','MXN','America/Tijuana','04:00') j
)
SELECT j->>'tenantId' AS tenant_id,j->>'branchId' AS branch_id FROM company \gset
SELECT api.create_dining_area(:'tenant_id'::uuid,:'branch_id'::uuid,'Salón',gen_random_uuid())->>'areaId' AS area_id \gset
SELECT api.create_dining_table(:'tenant_id'::uuid,:'branch_id'::uuid,:'area_id'::uuid,'R1',4,gen_random_uuid())->>'tableId' AS table_id \gset
SELECT jsonb_build_object('tenantId',:'tenant_id','branchId',:'branch_id','tableId',:'table_id');
COMMIT;
SQL
)"
tenant_id="$(jq -er '.tenantId' <<< "$setup")"
branch_id="$(jq -er '.branchId' <<< "$setup")"
table_id="$(jq -er '.tableId' <<< "$setup")"

dining_attempt() {
  psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" -v opening="$1" \
    -v tenant_id="$tenant_id" -v branch_id="$branch_id" -v table_id="$table_id" <<'SQL'
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
\if :opening
SELECT api.open_table_session(:'tenant_id'::uuid,:'branch_id'::uuid,:'table_id'::uuid,2,NULL,gen_random_uuid());
\else
SELECT api.create_reservation(:'tenant_id'::uuid,:'branch_id'::uuid,:'table_id'::uuid,
  now() + interval '2 days',now() + interval '2 days 2 hours',2,'Carrera',NULL,NULL,gen_random_uuid());
\endif
COMMIT;
SQL
}

dining_race_pair() {
  local opening="$1" conflict="$2" accepted=0 winner=''
  dining_attempt "$opening" >"$race_dir/left.out" 2>"$race_dir/left.err" &
  local left=$!
  dining_attempt "$opening" >"$race_dir/right.out" 2>"$race_dir/right.err" &
  local right=$!
  if wait "$left"; then
    accepted=$((accepted + 1))
    winner='left'
  fi
  if wait "$right"; then
    accepted=$((accepted + 1))
    winner='right'
  fi
  if [[ "$accepted" -ne 1 ]] || ! grep -qF "$conflict" "$race_dir/left.err" "$race_dir/right.err"; then
    echo "Dining concurrency expected one success and one $conflict" >&2
    cat "$race_dir/left.err" "$race_dir/right.err" >&2
    return 1
  fi
  cat "$race_dir/$winner.out"
}

dining_race_pair true table_occupied > /dev/null
dining_race_pair false reservation_overlap > /dev/null

counts="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v tenant_id="$tenant_id" -v table_id="$table_id" <<'SQL'
SELECT (SELECT count(*) FROM sales.table_sessions WHERE tenant_id=:'tenant_id'::uuid AND table_id=:'table_id'::uuid AND status='open')
  || ',' || (SELECT count(*) FROM sales.reservations WHERE tenant_id=:'tenant_id'::uuid AND table_id=:'table_id'::uuid);
SQL
)"
[[ "$counts" == '1,1' ]] || { echo "Dining concurrency left unexpected rows: $counts" >&2; exit 1; }
echo 'RD-08.04 concurrency: one open session and one overlapping reservation per pair of independent transactions'

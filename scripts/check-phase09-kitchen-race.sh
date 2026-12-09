#!/usr/bin/env bash
set -euo pipefail

race_db="${TAVORA_TEST_DB_URL:?Local Supabase database is required}"
race_claims="${TAVORA_TEST_CASH_CLAIMS:?Synthetic operator claims are required}"
if [[ "$race_db" != *"@127.0.0.1:"* ]]; then
  echo 'Kitchen concurrency requires disposable local Supabase' >&2
  exit 1
fi
race_dir="$(mktemp -d)"
trap 'rm -f "$race_dir"/left.out "$race_dir"/right.out "$race_dir"/left.err "$race_dir"/right.err; rmdir "$race_dir"' EXIT

setup="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
WITH company AS (
  SELECT api.onboard_company(gen_random_uuid(),'Kitchen concurrency',
    'kitchen-race-' || left(gen_random_uuid()::text,12),'Centro','MXN','America/Tijuana','04:00') j
)
SELECT j->>'tenantId' AS tenant_id,j->>'branchId' AS branch_id FROM company \gset
SELECT api.create_kitchen_station(:'tenant_id'::uuid,:'branch_id'::uuid,'Barra',false,gen_random_uuid())->>'stationId' AS station_id \gset
RESET ROLE;
INSERT INTO sales.orders (tenant_id,branch_id,channel,currency,business_date,created_by,draft_key,draft_hash)
SELECT :'tenant_id'::uuid,:'branch_id'::uuid,'pos','MXN',current_date,m.id,gen_random_uuid(),sha256('race'::bytea)
FROM core.memberships m WHERE m.tenant_id=:'tenant_id'::uuid LIMIT 1 RETURNING id AS order_id \gset
INSERT INTO sales.kitchen_tickets (tenant_id,branch_id,order_id,station_id,folio)
VALUES (:'tenant_id'::uuid,:'branch_id'::uuid,:'order_id'::uuid,:'station_id'::uuid,'POS-RACE')
RETURNING jsonb_build_object('tenantId',tenant_id,'branchId',branch_id,'ticketId',id);
COMMIT;
SQL
)"
tenant_id="$(jq -er '.tenantId' <<< "$setup")"
branch_id="$(jq -er '.branchId' <<< "$setup")"
ticket_id="$(jq -er '.ticketId' <<< "$setup")"

kitchen_attempt() {
  psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" -v target="$1" -v expected="$2" \
    -v tenant_id="$tenant_id" -v branch_id="$branch_id" -v ticket_id="$ticket_id" <<'SQL'
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT api.transition_kitchen_ticket(:'tenant_id'::uuid,:'branch_id'::uuid,:'ticket_id'::uuid,:'target',
  :'expected'::bigint,NULL,gen_random_uuid());
COMMIT;
SQL
}

kitchen_race_pair() {
  local target="$1" expected="$2" accepted=0 winner=''
  kitchen_attempt "$target" "$expected" >"$race_dir/left.out" 2>"$race_dir/left.err" &
  local left=$!
  kitchen_attempt "$target" "$expected" >"$race_dir/right.out" 2>"$race_dir/right.err" &
  local right=$!
  if wait "$left"; then
    accepted=$((accepted + 1))
    winner='left'
  fi
  if wait "$right"; then
    accepted=$((accepted + 1))
    winner='right'
  fi
  if [[ "$accepted" -ne 1 ]] || ! grep -qF 'kds_version_conflict' "$race_dir/left.err" "$race_dir/right.err"; then
    echo "Kitchen concurrency expected one success and one kds_version_conflict for $target" >&2
    cat "$race_dir/left.err" "$race_dir/right.err" >&2
    return 1
  fi
  cat "$race_dir/$winner.out"
}

kitchen_race_pair in_progress 1 | jq -e '.status=="in_progress" and .version==2' > /dev/null
kitchen_race_pair ready 2 | jq -e '.status=="ready" and .version==3' > /dev/null

state="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v tenant_id="$tenant_id" -v ticket_id="$ticket_id" <<'SQL'
SELECT (SELECT status || ':' || version FROM sales.kitchen_tickets WHERE id=:'ticket_id'::uuid)
  || ',' || (SELECT count(*) || ':' || count(DISTINCT seq) FROM sales.kitchen_ticket_events WHERE ticket_id=:'ticket_id'::uuid);
SQL
)"
[[ "$state" == 'ready:3,2:2' ]] || { echo "Kitchen concurrency left unexpected state: $state" >&2; exit 1; }
echo 'RD-09.03 concurrency: one start and one finish per pair of independent transactions, one event each'

#!/usr/bin/env bash
set -euo pipefail

race_db="${TAVORA_TEST_DB_URL:?Local Supabase database is required}"
race_claims="${TAVORA_TEST_CASH_CLAIMS:?Synthetic operator claims are required}"
if [[ "$race_db" != *"@127.0.0.1:"* ]]; then
  echo 'Cash concurrency requires disposable local Supabase' >&2
  exit 1
fi
race_dir="$(mktemp -d)"
trap 'rm -f "$race_dir"/left.out "$race_dir"/right.out "$race_dir"/left.err "$race_dir"/right.err; rmdir "$race_dir"' EXIT

setup="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
WITH company AS (
  SELECT api.onboard_company(gen_random_uuid(),'Cash concurrency',
    'cash-race-' || left(gen_random_uuid()::text,12),'Centro','MXN','America/Tijuana','04:00') j
)
SELECT j->>'tenantId' AS tenant_id,j->>'branchId' AS branch_id FROM company \gset
RESET ROLE;
INSERT INTO sales.cash_registers (tenant_id,branch_id,code)
VALUES (:'tenant_id'::uuid,:'branch_id'::uuid,'RACE-01')
RETURNING jsonb_build_object('tenantId',tenant_id,'branchId',branch_id,'registerId',id);
COMMIT;
SQL
)"
tenant_id="$(jq -er '.tenantId' <<< "$setup")"
branch_id="$(jq -er '.branchId' <<< "$setup")"
register_id="$(jq -er '.registerId' <<< "$setup")"
session_id=''

cash_attempt() {
  psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" -v opening="$1" \
    -v tenant_id="$tenant_id" -v branch_id="$branch_id" -v register_id="$register_id" -v session_id="$session_id" <<'SQL'
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
\if :opening
SELECT api.open_cash_session(:'tenant_id'::uuid,:'branch_id'::uuid,:'register_id'::uuid,
  '{"MXN":"100.00","USD":"0.00"}',gen_random_uuid());
\else
SELECT api.record_cash_movement(:'tenant_id'::uuid,:'branch_id'::uuid,:'session_id'::uuid,'out','MXN','80.00',
  'Resguardo de efectivo',1,gen_random_uuid());
\endif
COMMIT;
SQL
}

cash_race_pair() {
  local opening="$1" conflict="$2" accepted=0 winner=''
  cash_attempt "$opening" >"$race_dir/left.out" 2>"$race_dir/left.err" &
  local left=$!
  cash_attempt "$opening" >"$race_dir/right.out" 2>"$race_dir/right.err" &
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
    echo "Cash concurrency expected one success and one $conflict" >&2
    return 1
  fi
  cat "$race_dir/$winner.out"
}

opened="$(cash_race_pair true cash_register_already_open)"
session_id="$(jq -er '.sessionId' <<< "$opened")"
withdrawal="$(cash_race_pair false cash_version_conflict)"
jq -e '.version=="2"' <<< "$withdrawal" > /dev/null

state="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" \
  -v tenant_id="$tenant_id" -v branch_id="$branch_id" -v session_id="$session_id" <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT api.cash_session_state(:'tenant_id'::uuid,:'branch_id'::uuid,:'session_id'::uuid);
COMMIT;
SQL
)"
jq -e '.version=="2" and (.balances == [{"currency":"MXN","opening":"100.00","available":"20.00"},
  {"currency":"USD","opening":"0.00","available":"0.00"}])' <<< "$state" > /dev/null
echo 'RD-07.01 concurrency: one open shift and one withdrawal with each pair of independent transactions'

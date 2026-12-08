#!/usr/bin/env bash
set -euo pipefail

db="${TAVORA_TEST_DB_URL:?Local Supabase database is required}"
claims="${TAVORA_TEST_CASH_CLAIMS:?Synthetic operator claims are required}"
if [[ "$db" != *"@127.0.0.1:"* ]]; then
  echo 'Refund concurrency requires disposable local Supabase' >&2
  exit 1
fi
# AAL2 is simulated through the claim; the TOTP step-up itself belongs to the phase 03 MFA checks.
claims2="$(jq -c '.aal="aal2"' <<< "$claims")"
work="$(mktemp -d)"
trap 'rm -f "$work"/left.out "$work"/right.out "$work"/left.err "$work"/right.err; rmdir "$work"' EXIT

fixture="$(psql "$db" -qAt -v ON_ERROR_STOP=1 -v claims="$claims" -f tests/security/phase07-refund-race-fixture.sql)"
tenant="$(jq -er '.tenantId' <<< "$fixture")"
branch="$(jq -er '.branchId' <<< "$fixture")"
payment="$(jq -er '.paymentId' <<< "$fixture")"
session_a="$(jq -er '.sessionA' <<< "$fixture")"
session_b="$(jq -er '.sessionB' <<< "$fixture")"

# Runs one command in its own transaction and keeps it open so the competitor contends for the locks.
call() {
  psql "$db" -qAt -v ON_ERROR_STOP=1 -v claims="$1" -v tenant="$tenant" -v branch="$branch" \
    -v expression="$2" <<'SQL'
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT (:expression)::text AS receipt \gset
SELECT pg_sleep(1) AS pause \gset
COMMIT;
\echo :receipt
SQL
}

run_pair() {
  call "$1" "$2" >"$work/left.out" 2>"$work/left.err" &
  local left=$!
  call "$1" "$3" >"$work/right.out" 2>"$work/right.err" &
  local right=$!
  accepted=0
  if wait "$left"; then accepted=$((accepted+1)); fi
  if wait "$right"; then accepted=$((accepted+1)); fi
}

request() {
  printf "api.request_cash_refund('%s','%s','%s','%s','Devolución concurrente','[]'::jsonb,'%s')" \
    "$tenant" "$branch" "$payment" "$1" "$2"
}
execute() {
  printf "api.execute_cash_refund('%s','%s','%s','%s',2,'%s')" "$tenant" "$branch" "$1" "$2" "$3"
}
approve_by_fixture() {
  # The approval flow is covered in phase07-cash-refunds.sql; here only the state is prepared.
  psql "$db" -qAt -v ON_ERROR_STOP=1 -v id="$1" <<'SQL'
UPDATE sales.refunds SET status='approved',version=version+1,auto_approved=true,
  decided_at=statement_timestamp() WHERE id=:'id'::uuid AND status='requested';
SQL
}

# 1. Same idempotency key, two independent transactions: identical receipt, one reservation.
key='07030000-0000-4000-8000-000000000101'
run_pair "$claims" "$(request '10.00' "$key")" "$(request '10.00' "$key")"
if [[ "$accepted" != 2 ]] || ! cmp -s "$work/left.out" "$work/right.out"; then
  echo 'Concurrent same-key refund request did not replay the identical receipt' >&2
  cat "$work/left.err" "$work/right.err" >&2
  exit 1
fi
jq -e '.status=="requested" and .amount=="10.00" and .refundableRemaining=="13.20"' "$work/left.out" >/dev/null
first="$(jq -er '.refundId' "$work/left.out")"

# 2. Different keys over the same remainder (13.20): exactly one reservation is accepted.
run_pair "$claims" "$(request '13.20' '07030000-0000-4000-8000-000000000102')" \
  "$(request '13.20' '07030000-0000-4000-8000-000000000103')"
if [[ "$accepted" != 1 ]] || ! grep -qF 'refund_limit_exceeded' "$work/left.err" "$work/right.err"; then
  echo 'Concurrent different-key refunds expected one success and one refundable-limit rejection' >&2
  cat "$work/left.err" "$work/right.err" >&2
  exit 1
fi
cat "$work/left.out" "$work/right.out" | jq -e '.amount=="13.20" and .refundableRemaining=="0.00"' >/dev/null
second="$(cat "$work/left.out" "$work/right.out" | jq -er '.refundId' | head -n 1)"

approve_by_fixture "$first"
approve_by_fixture "$second"

# 3. Two executors, different keys and shifts, same approved refund: one payout only.
run_pair "$claims2" "$(execute "$first" "$session_a" '07030000-0000-4000-8000-000000000104')" \
  "$(execute "$first" "$session_b" '07030000-0000-4000-8000-000000000105')"
if [[ "$accepted" != 1 ]] || ! grep -qF 'refund_invalid_state' "$work/left.err" "$work/right.err"; then
  echo 'Concurrent executions expected one payout and one invalid-state rejection' >&2
  cat "$work/left.err" "$work/right.err" >&2
  exit 1
fi

# 4. Same execution key from two transactions: identical result, one payout.
key='07030000-0000-4000-8000-000000000106'
run_pair "$claims2" "$(execute "$second" "$session_a" "$key")" "$(execute "$second" "$session_a" "$key")"
if [[ "$accepted" != 2 ]] || ! cmp -s "$work/left.out" "$work/right.out"; then
  echo 'Concurrent same-key execution did not replay the identical result' >&2
  cat "$work/left.err" "$work/right.err" >&2
  exit 1
fi
jq -e '.status=="completed" and .amount=="13.20"' "$work/left.out" >/dev/null

counts="$(psql "$db" -qAt -v ON_ERROR_STOP=1 -v tenant="$tenant" -v payment="$payment" <<'SQL'
SELECT jsonb_build_object(
  'refunds',(SELECT count(*) FROM sales.refunds WHERE tenant_id=:'tenant'::uuid AND payment_id=:'payment'::uuid),
  'completed',(SELECT count(*) FROM sales.refunds WHERE tenant_id=:'tenant'::uuid AND status='completed'),
  'refunded',(SELECT sum(amount) FROM sales.refunds WHERE tenant_id=:'tenant'::uuid AND status='completed'),
  'movements',(SELECT count(*) FROM sales.cash_movements WHERE tenant_id=:'tenant'::uuid AND kind='refund'),
  'net',(SELECT sum(amount_delta) FROM sales.cash_movements WHERE tenant_id=:'tenant'::uuid AND kind='refund'),
  'events',(SELECT count(*) FROM ops.outbox_events WHERE tenant_id=:'tenant'::uuid AND event_type='refund.completed'));
SQL
)"
jq -e '.refunds==2 and .completed==2 and .refunded==23.20 and .movements==2 and .net==-23.20 and .events==2' \
  <<< "$counts" >/dev/null
echo 'RD-07.03 concurrency: one reservation per remainder, one payout per refund, exact ledger and outbox effects'

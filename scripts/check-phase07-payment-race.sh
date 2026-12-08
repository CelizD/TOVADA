#!/usr/bin/env bash
set -euo pipefail

db="${TAVORA_TEST_DB_URL:?Local Supabase database is required}"
claims="${TAVORA_TEST_CASH_CLAIMS:?Synthetic operator claims are required}"
if [[ "$db" != *"@127.0.0.1:"* ]]; then
  echo 'Payment concurrency requires disposable local Supabase' >&2
  exit 1
fi
work="$(mktemp -d)"
trap 'rm -f "$work"/left.out "$work"/right.out "$work"/left.err "$work"/right.err; rmdir "$work"' EXIT

fixture="$(psql "$db" -qAt -v ON_ERROR_STOP=1 -v claims="$claims" -f tests/security/phase07-payment-race-fixture.sql)"
tenant="$(jq -er '.tenantId' <<< "$fixture")"
branch="$(jq -er '.branchId' <<< "$fixture")"
order="$(jq -er '.orderId' <<< "$fixture")"
session_a="$(jq -er '.sessionA' <<< "$fixture")"
session_b="$(jq -er '.sessionB' <<< "$fixture")"

capture() {
  psql "$db" -qAt -v ON_ERROR_STOP=1 -v claims="$claims" -v tenant="$tenant" \
    -v branch="$branch" -v order="$order" -v session="$1" -v amount="$2" -v operation="$3" <<'SQL'
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT api.capture_cash_payment(:'tenant'::uuid,:'branch'::uuid,:'order'::uuid,
  :'session'::uuid,'MXN',:'amount',:'amount',:'operation'::uuid) AS receipt \gset
-- Keep the transaction open so the competing backend contends for its locks.
SELECT pg_sleep(1) AS pause \gset
COMMIT;
\echo :receipt
SQL
}

run_pair() {
  capture "$1" "$2" "$3" >"$work/left.out" 2>"$work/left.err" &
  local left=$!
  capture "$4" "$2" "$5" >"$work/right.out" 2>"$work/right.err" &
  local right=$!
  accepted=0
  if wait "$left"; then accepted=$((accepted+1)); fi
  if wait "$right"; then accepted=$((accepted+1)); fi
}

# Same idempotency key, two independent transactions: both return the exact receipt.
key='07020000-0000-4000-8000-000000000011'
run_pair "$session_a" '10.00' "$key" "$session_a" "$key"
if [[ "$accepted" != 2 ]] || ! cmp -s "$work/left.out" "$work/right.out"; then
  echo 'Concurrent same-key cash capture did not replay identical receipts' >&2
  cat "$work/left.err" "$work/right.err" >&2
  exit 1
fi
jq -e '.remaining=="13.20" and .applied=="10.00"' "$work/left.out" >/dev/null

# Different keys, different cash shifts, same outstanding balance: one succeeds.
run_pair "$session_a" '13.20' '07020000-0000-4000-8000-000000000012' \
  "$session_b" '07020000-0000-4000-8000-000000000013'
if [[ "$accepted" != 1 ]] || ! grep -qF 'cash_payment_exceeds_balance' "$work/left.err" "$work/right.err"; then
  echo 'Concurrent different-key captures expected one success and one balance conflict' >&2
  cat "$work/left.err" "$work/right.err" >&2
  exit 1
fi
cat "$work/left.out" "$work/right.out" | jq -e '.remaining=="0.00" and .applied=="13.20"' >/dev/null

counts="$(psql "$db" -qAt -v ON_ERROR_STOP=1 -v tenant="$tenant" -v order="$order" <<'SQL'
SELECT jsonb_build_object(
  'receipts',(SELECT count(*) FROM sales.cash_payments WHERE tenant_id=:'tenant'::uuid AND order_id=:'order'::uuid),
  'applied',(SELECT sum(applied) FROM sales.cash_payments WHERE tenant_id=:'tenant'::uuid AND order_id=:'order'::uuid),
  'movements',(SELECT count(*) FROM sales.cash_movements WHERE tenant_id=:'tenant'::uuid AND kind='payment'),
  'net',(SELECT sum(amount_delta) FROM sales.cash_movements WHERE tenant_id=:'tenant'::uuid AND kind='payment'),
  'events',(SELECT count(*) FROM ops.outbox_events WHERE tenant_id=:'tenant'::uuid AND event_type='cash.payment_recorded'));
SQL
)"
jq -e '.receipts==2 and .applied==23.20 and .movements==2 and .net==23.20 and .events==2' <<< "$counts" >/dev/null
echo 'RD-07.02 concurrency: identical replay and one successful capture across two shifts; exact ledger and outbox effects'

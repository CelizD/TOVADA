#!/usr/bin/env bash
# RD-07.04 cut A2: shift close against concurrent cash capture and against itself.
# Deterministic ordering: the first transaction signals through a marker file once it holds the
# shift lock, then stays open; the competitor starts only after the signal and must wait for it.
set -euo pipefail

db="${TAVORA_TEST_DB_URL:?Local Supabase database is required}"
claims="${TAVORA_TEST_CASH_CLAIMS:?Synthetic operator claims are required}"
if [[ "$db" != *"@127.0.0.1:"* ]]; then
  echo 'Close concurrency requires disposable local Supabase' >&2
  exit 1
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

fixture="$(psql "$db" -qAt -v ON_ERROR_STOP=1 -v claims="$claims" -f tests/security/phase07-payment-race-fixture.sql)"
tenant="$(jq -er '.tenantId' <<< "$fixture")"
branch="$(jq -er '.branchId' <<< "$fixture")"
order="$(jq -er '.orderId' <<< "$fixture")"
session_a="$(jq -er '.sessionA' <<< "$fixture")"
session_b="$(jq -er '.sessionB' <<< "$fixture")"
session_c="$(psql "$db" -qAt -v ON_ERROR_STOP=1 -v claims="$claims" -v tenant="$tenant" -v branch="$branch" <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
INSERT INTO sales.cash_registers (tenant_id,branch_id,code) VALUES (:'tenant'::uuid,:'branch'::uuid,'CLOSE-RACE-C')
RETURNING id AS register_c \gset
SET LOCAL ROLE authenticated;
SELECT api.open_cash_session(:'tenant'::uuid,:'branch'::uuid,:'register_c'::uuid,
  '{"MXN":"10.00","USD":"0"}',gen_random_uuid())->>'sessionId';
COMMIT;
SQL
)"
counts='[{"currency":"MXN","counted":"10.00"},{"currency":"USD","counted":"0"}]'

# Holds the shift lock (capture or close), signals, then keeps the transaction open for a second.
holder() { # kind session operation out err
  MARKER="$work/marker.$3" psql "$db" -qAt -v ON_ERROR_STOP=1 -v claims="$claims" -v tenant="$tenant" \
    -v branch="$branch" -v order="$order" -v session="$2" -v operation="$3" -v counts="$counts" -v kind="$1" \
    >"$4" 2>"$5" <<'SQL'
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT CASE :'kind'
  WHEN 'capture' THEN api.capture_cash_payment(:'tenant'::uuid,:'branch'::uuid,:'order'::uuid,
    :'session'::uuid,'MXN','10.00','10.00',:'operation'::uuid)
  ELSE api.close_cash_session(:'tenant'::uuid,:'branch'::uuid,:'session'::uuid,:'counts'::jsonb,1,:'operation'::uuid)
END AS result \gset
\! touch "$MARKER"
SELECT pg_sleep(1) AS pause \gset
COMMIT;
\echo :result
SQL
}
competitor() { # kind session operation out err
  psql "$db" -qAt -v ON_ERROR_STOP=1 -v claims="$claims" -v tenant="$tenant" \
    -v branch="$branch" -v order="$order" -v session="$2" -v operation="$3" -v counts="$counts" -v kind="$1" \
    >"$4" 2>"$5" <<'SQL'
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT CASE :'kind'
  WHEN 'capture' THEN api.capture_cash_payment(:'tenant'::uuid,:'branch'::uuid,:'order'::uuid,
    :'session'::uuid,'MXN','5.00','5.00',:'operation'::uuid)
  ELSE api.close_cash_session(:'tenant'::uuid,:'branch'::uuid,:'session'::uuid,:'counts'::jsonb,1,:'operation'::uuid)
END AS result \gset
COMMIT;
\echo :result
SQL
}
await_marker() {
  for _ in $(seq 1 200); do
    [[ -e "$work/marker.$1" ]] && return 0
    sleep 0.1
  done
  echo 'Lock holder never signalled' >&2
  return 1
}
fail() { echo "$1" >&2; cat "$work"/*.err >&2 2>/dev/null || true; exit 1; }

# 1. Capture holds the shift; the close started afterwards must see the new version and lose.
op1='07040000-0000-4000-8000-000000000021'
op2='07040000-0000-4000-8000-000000000022'
holder capture "$session_a" "$op1" "$work/a1.out" "$work/a1.err" & first=$!
await_marker "$op1"
set +e; competitor close "$session_a" "$op2" "$work/a2.out" "$work/a2.err"; second=$?; set -e
wait "$first" || fail 'The capture holding the shift must succeed'
[[ "$second" != 0 ]] && grep -qF 'cash_version_conflict' "$work/a2.err" \
  || fail 'Close after a concurrent capture must fail with cash_version_conflict'

# 2. Close holds the shift; the capture started afterwards must be rejected and leave no movement.
op3='07040000-0000-4000-8000-000000000023'
op4='07040000-0000-4000-8000-000000000024'
holder close "$session_b" "$op3" "$work/b1.out" "$work/b1.err" & first=$!
await_marker "$op3"
set +e; competitor capture "$session_b" "$op4" "$work/b2.out" "$work/b2.err"; second=$?; set -e
wait "$first" || fail 'The close holding the shift must succeed'
[[ "$second" != 0 ]] && grep -Eq 'cash_session_closed|cash_session_not_open' "$work/b2.err" \
  || fail 'Capture after a concurrent close must be rejected'
jq -e '.status=="closed" and (.closures|map(select(.currency=="MXN"))[0].expected=="10.00")' "$work/b1.out" >/dev/null \
  || fail 'The close that won must report only the opening fund as expected'

# 3. Same key, two independent transactions: both return the identical result.
op5='07040000-0000-4000-8000-000000000025'
competitor close "$session_c" "$op5" "$work/c1.out" "$work/c1.err" & left=$!
competitor close "$session_c" "$op5" "$work/c2.out" "$work/c2.err" & right=$!
wait "$left" || fail 'Replay close (left) failed'
wait "$right" || fail 'Replay close (right) failed'
cmp -s "$work/c1.out" "$work/c2.out" || fail 'Concurrent same-key close did not replay the identical result'

# 4. Different keys on the same shift: exactly one closes, the other sees a closed shift.
# (Session C is already closed by now; this checks the late closer is rejected, not duplicated.)
set +e; competitor close "$session_c" '07040000-0000-4000-8000-000000000026' "$work/c3.out" "$work/c3.err"; late=$?; set -e
[[ "$late" != 0 ]] && grep -qF 'cash_session_not_open' "$work/c3.err" || fail 'A second close with a new key must be rejected'

summary="$(psql "$db" -qAt -v ON_ERROR_STOP=1 -v tenant="$tenant" -v a="$session_a" -v b="$session_b" -v c="$session_c" <<'SQL'
SELECT jsonb_build_object(
  'closures_a',(SELECT count(*) FROM sales.cash_closures WHERE tenant_id=:'tenant'::uuid AND cash_session_id=:'a'::uuid),
  'closures_b',(SELECT count(*) FROM sales.cash_closures WHERE tenant_id=:'tenant'::uuid AND cash_session_id=:'b'::uuid),
  'closures_c',(SELECT count(*) FROM sales.cash_closures WHERE tenant_id=:'tenant'::uuid AND cash_session_id=:'c'::uuid),
  'payments_a',(SELECT count(*) FROM sales.cash_movements WHERE tenant_id=:'tenant'::uuid AND cash_session_id=:'a'::uuid AND kind='payment'),
  'payments_b',(SELECT count(*) FROM sales.cash_movements WHERE tenant_id=:'tenant'::uuid AND cash_session_id=:'b'::uuid AND kind='payment'),
  'status_a',(SELECT status||':'||version FROM sales.cash_sessions WHERE id=:'a'::uuid),
  'status_b',(SELECT status FROM sales.cash_sessions WHERE id=:'b'::uuid),
  'status_c',(SELECT status FROM sales.cash_sessions WHERE id=:'c'::uuid),
  'late_movements',(SELECT count(*) FROM sales.cash_movements m JOIN sales.cash_sessions s
     ON (s.tenant_id,s.id)=(m.tenant_id,m.cash_session_id)
     WHERE m.tenant_id=:'tenant'::uuid AND s.status='closed' AND m.created_at>s.closed_at),
  'events',(SELECT count(*) FROM ops.outbox_events WHERE tenant_id=:'tenant'::uuid AND event_type='cash.closed'),
  'unbalanced',(SELECT count(*) FROM (SELECT 1 FROM finance.journal_lines WHERE tenant_id=:'tenant'::uuid
     GROUP BY entry_id HAVING sum(debit)<>sum(credit)) x),
  'drawer_b',(SELECT COALESCE(sum(CASE WHEN l.debit>0 THEN l.original_amount ELSE -l.original_amount END),0)
     FROM finance.journal_lines l JOIN finance.journal_entries e ON (e.tenant_id,e.id)=(l.tenant_id,l.entry_id)
     JOIN finance.accounts a ON (a.tenant_id,a.id)=(l.tenant_id,l.account_id)
     WHERE e.cash_session_id=:'b'::uuid AND a.code='1100'),
  'drawer_c',(SELECT COALESCE(sum(CASE WHEN l.debit>0 THEN l.original_amount ELSE -l.original_amount END),0)
     FROM finance.journal_lines l JOIN finance.journal_entries e ON (e.tenant_id,e.id)=(l.tenant_id,l.entry_id)
     JOIN finance.accounts a ON (a.tenant_id,a.id)=(l.tenant_id,l.account_id)
     WHERE e.cash_session_id=:'c'::uuid AND a.code='1100'),
  'movement_entries_a',(SELECT count(*) FROM finance.journal_entries WHERE cash_session_id=:'a'::uuid
     AND source_type='cash_movement'),
  'movement_entries_b',(SELECT count(*) FROM finance.journal_entries WHERE cash_session_id=:'b'::uuid
     AND source_type='cash_movement'));
SQL
)"
jq -e '.closures_a==0 and .closures_b==2 and .closures_c==2 and .payments_a==1 and .payments_b==0
  and .status_a=="open:2" and .status_b=="closed" and .status_c=="closed"
  and .late_movements==0 and .events==2 and .unbalanced==0 and .drawer_b==0 and .drawer_c==0
  and .movement_entries_a==1 and .movement_entries_b==0' <<< "$summary" >/dev/null \
  || fail "Unexpected final state: $summary"
echo 'RD-07.04 concurrency: close vs capture in both orders, identical replay and late close rejected; no movement after close; ledger balanced, drawers emptied and one entry per accepted capture'

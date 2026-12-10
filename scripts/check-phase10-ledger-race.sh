#!/usr/bin/env bash
set -euo pipefail

race_db="${TAVORA_TEST_DB_URL:?Local Supabase database is required}"
race_claims="${TAVORA_TEST_CASH_CLAIMS:?Synthetic operator claims are required}"
if [[ "$race_db" != *"@127.0.0.1:"* ]]; then
  echo 'Ledger concurrency requires disposable local Supabase' >&2
  exit 1
fi
race_dir="$(mktemp -d)"
trap 'rm -f "$race_dir"/left.out "$race_dir"/right.out "$race_dir"/left.err "$race_dir"/right.err; rmdir "$race_dir"' EXIT

setup="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
WITH company AS (
  SELECT api.onboard_company(gen_random_uuid(),'Ledger concurrency',
    'ledger-race-' || left(gen_random_uuid()::text,12),'Centro','MXN','America/Tijuana','04:00') j
)
SELECT j->>'tenantId' AS tenant_id,j->>'branchId' AS branch_id FROM company \gset
SELECT api.create_warehouse(:'tenant_id'::uuid,:'branch_id'::uuid,'ALM1','Almacén','storage',NULL,gen_random_uuid())->>'warehouseId' AS warehouse_id \gset
SELECT api.create_stock_item(:'tenant_id'::uuid,:'branch_id'::uuid,'RACE-1','Insumo','EA','ingredient',false,gen_random_uuid())->>'itemId' AS item_id \gset
SELECT api.open_stock_balance(:'tenant_id'::uuid,:'branch_id'::uuid,:'warehouse_id'::uuid,:'item_id'::uuid,NULL,gen_random_uuid())->>'balanceId' AS balance_id \gset
SELECT api.receive_stock(:'tenant_id'::uuid,:'branch_id'::uuid,:'balance_id'::uuid,'1',NULL,'Última unidad',gen_random_uuid());
SELECT jsonb_build_object('tenantId',:'tenant_id','branchId',:'branch_id','balanceId',:'balance_id');
COMMIT;
SQL
)"
setup="$(tail -n 1 <<< "$setup")"
tenant_id="$(jq -er '.tenantId' <<< "$setup")"
branch_id="$(jq -er '.branchId' <<< "$setup")"
balance_id="$(jq -er '.balanceId' <<< "$setup")"

issue_attempt() {
  psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" -v operation="$1" \
    -v tenant_id="$tenant_id" -v branch_id="$branch_id" -v balance_id="$balance_id" <<'SQL'
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT api.issue_stock(:'tenant_id'::uuid,:'branch_id'::uuid,:'balance_id'::uuid,'1','Competencia por la última unidad',:'operation'::uuid);
COMMIT;
SQL
}

# AT-14 / AT-X04: two independent transactions race for the last unit under different operations.
issue_attempt "$(cat /proc/sys/kernel/random/uuid)" >"$race_dir/left.out" 2>"$race_dir/left.err" &
left=$!
issue_attempt "$(cat /proc/sys/kernel/random/uuid)" >"$race_dir/right.out" 2>"$race_dir/right.err" &
right=$!
accepted=0
if wait "$left"; then accepted=$((accepted + 1)); fi
if wait "$right"; then accepted=$((accepted + 1)); fi
if [[ "$accepted" -ne 1 ]] || ! grep -qF 'inventory_insufficient_stock' "$race_dir/left.err" "$race_dir/right.err"; then
  echo 'Ledger concurrency expected one success and one inventory_insufficient_stock' >&2
  cat "$race_dir/left.err" "$race_dir/right.err" >&2
  exit 1
fi

state="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v balance_id="$balance_id" <<'SQL'
SELECT (SELECT qty FROM inventory.stock_balances WHERE id=:'balance_id'::uuid)
  || ',' || (SELECT count(*) FROM inventory.stock_movements WHERE balance_id=:'balance_id'::uuid)
  || ',' || (SELECT COALESCE(sum(qty_delta),0) FROM inventory.stock_movements WHERE balance_id=:'balance_id'::uuid);
SQL
)"
[[ "$state" == '0.000000,2,0.000000' ]] || { echo "Ledger concurrency left unexpected state: $state" >&2; exit 1; }

# The same operation sent twice at once has one effect (idempotency under concurrency): the balance is refilled first.
psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" -v tenant_id="$tenant_id" -v branch_id="$branch_id" \
  -v balance_id="$balance_id" >/dev/null <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT api.receive_stock(:'tenant_id'::uuid,:'branch_id'::uuid,:'balance_id'::uuid,'5',NULL,'Reposición',gen_random_uuid());
COMMIT;
SQL
same_operation="$(cat /proc/sys/kernel/random/uuid)"
issue_attempt "$same_operation" >"$race_dir/left.out" 2>"$race_dir/left.err" &
left=$!
issue_attempt "$same_operation" >"$race_dir/right.out" 2>"$race_dir/right.err" &
right=$!
wait "$left" || { cat "$race_dir/left.err" >&2; exit 1; }
wait "$right" || { cat "$race_dir/right.err" >&2; exit 1; }
cmp -s <(tail -n 1 "$race_dir/left.out") <(tail -n 1 "$race_dir/right.out") || { echo 'Replays returned different results' >&2; exit 1; }
state="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v balance_id="$balance_id" <<'SQL'
SELECT (SELECT qty FROM inventory.stock_balances WHERE id=:'balance_id'::uuid)
  || ',' || (SELECT count(*) FROM inventory.stock_movements WHERE balance_id=:'balance_id'::uuid);
SQL
)"
[[ "$state" == '4.000000,4' ]] || { echo "Same-operation race left unexpected state: $state" >&2; exit 1; }
echo 'RD-10.02 concurrency: last unit goes to exactly one issue; one operation sent twice has one effect'

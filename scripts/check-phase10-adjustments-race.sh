#!/usr/bin/env bash
set -euo pipefail

race_db="${TAVORA_TEST_DB_URL:?Local Supabase database is required}"
race_claims="${TAVORA_TEST_CASH_CLAIMS:?Synthetic operator claims are required}"
if [[ "$race_db" != *"@127.0.0.1:"* ]]; then
  echo 'Adjustment concurrency requires disposable local Supabase' >&2
  exit 1
fi
race_dir="$(mktemp -d)"
trap 'rm -f "$race_dir"/*.out "$race_dir"/*.err; rmdir "$race_dir"' EXIT

setup="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
WITH company AS (
  SELECT api.onboard_company(gen_random_uuid(),'Adjustment concurrency',
    'adjustment-race-' || left(gen_random_uuid()::text,12),'Centro','MXN','America/Tijuana','04:00') j
)
SELECT j->>'tenantId' AS tenant_id,j->>'branchId' AS branch_id FROM company \gset
SELECT api.create_warehouse(:'tenant_id'::uuid,:'branch_id'::uuid,'ALM1','Almacén','storage',NULL,gen_random_uuid())->>'warehouseId' AS warehouse_id \gset
SELECT api.create_stock_item(:'tenant_id'::uuid,:'branch_id'::uuid,'ARACE-1','Insumo','EA','ingredient',false,gen_random_uuid())->>'itemId' AS item_id \gset
SELECT api.open_stock_balance(:'tenant_id'::uuid,:'branch_id'::uuid,:'warehouse_id'::uuid,:'item_id'::uuid,NULL,gen_random_uuid())->>'balanceId' AS balance_id \gset
SELECT api.receive_stock(:'tenant_id'::uuid,:'branch_id'::uuid,:'balance_id'::uuid,'1','2','Última unidad',gen_random_uuid());
SELECT api.set_stock_policy(:'tenant_id'::uuid,:'branch_id'::uuid,'100',7,0,gen_random_uuid());
SELECT jsonb_build_object('tenantId',:'tenant_id','branchId',:'branch_id','balanceId',:'balance_id');
COMMIT;
SQL
)"
setup="$(tail -n 1 <<< "$setup")"
tenant_id="$(jq -er '.tenantId' <<< "$setup")"
branch_id="$(jq -er '.branchId' <<< "$setup")"
balance_id="$(jq -er '.balanceId' <<< "$setup")"

waste_attempt() {
  psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" -v operation="$1" \
    -v tenant_id="$tenant_id" -v branch_id="$branch_id" -v balance_id="$balance_id" <<'SQL'
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT api.request_adjustment(:'tenant_id'::uuid,:'branch_id'::uuid,:'balance_id'::uuid,'waste','1','damaged','Competencia por la última unidad',:'operation'::uuid);
COMMIT;
SQL
}

# Two automatic wastes race for the last unit: exactly one applies; once it did, the other has no known value left, so it
# waits as a pending request instead of overdrawing the balance.
waste_attempt "$(cat /proc/sys/kernel/random/uuid)" >"$race_dir/left.out" 2>"$race_dir/left.err" &
left=$!
waste_attempt "$(cat /proc/sys/kernel/random/uuid)" >"$race_dir/right.out" 2>"$race_dir/right.err" &
right=$!
wait "$left" || { cat "$race_dir/left.err" >&2; exit 1; }
wait "$right" || { cat "$race_dir/right.err" >&2; exit 1; }
statuses="$(jq -rs 'map(.status) | sort | join(",")' "$race_dir/left.out" "$race_dir/right.out")"
if [[ "$statuses" != 'applied,pending' ]]; then
  echo "Adjustment concurrency expected one applied and one pending request, got: $statuses" >&2
  exit 1
fi
state="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v balance_id="$balance_id" <<'SQL'
SELECT (SELECT qty FROM inventory.stock_balances WHERE id=:'balance_id'::uuid)
  || ',' || (SELECT count(*) FROM inventory.stock_adjustments WHERE balance_id=:'balance_id'::uuid)
  || ',' || (SELECT count(*) FROM inventory.stock_movements WHERE balance_id=:'balance_id'::uuid AND kind='waste')
  || ',' || (SELECT value FROM inventory.stock_valuations v JOIN inventory.stock_balances b
     ON b.tenant_id=v.tenant_id AND b.warehouse_id=v.warehouse_id AND b.stock_item_id=v.stock_item_id WHERE b.id=:'balance_id'::uuid);
SQL
)"
[[ "$state" == '0.000000,2,1,0.00000000' ]] || { echo "Adjustment concurrency left unexpected state: $state" >&2; exit 1; }
# The pending request cannot be applied later: there is nothing left to waste.
pending_id="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v balance_id="$balance_id" <<'SQL'
SELECT id FROM inventory.stock_adjustments WHERE balance_id=:'balance_id'::uuid AND status='pending';
SQL
)"
[[ -n "$pending_id" ]] || { echo 'The pending request is missing' >&2; exit 1; }

# The same operation sent twice at once has one effect.
psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" -v tenant_id="$tenant_id" -v branch_id="$branch_id" \
  -v balance_id="$balance_id" >/dev/null <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT api.receive_stock(:'tenant_id'::uuid,:'branch_id'::uuid,:'balance_id'::uuid,'5','2','Reposición',gen_random_uuid());
COMMIT;
SQL
same_operation="$(cat /proc/sys/kernel/random/uuid)"
waste_attempt "$same_operation" >"$race_dir/left.out" 2>"$race_dir/left.err" &
left=$!
waste_attempt "$same_operation" >"$race_dir/right.out" 2>"$race_dir/right.err" &
right=$!
wait "$left" || { cat "$race_dir/left.err" >&2; exit 1; }
wait "$right" || { cat "$race_dir/right.err" >&2; exit 1; }
cmp -s <(tail -n 1 "$race_dir/left.out") <(tail -n 1 "$race_dir/right.out") || { echo 'Replays returned different results' >&2; exit 1; }
state="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v balance_id="$balance_id" <<'SQL'
SELECT (SELECT qty FROM inventory.stock_balances WHERE id=:'balance_id'::uuid)
  || ',' || (SELECT count(*) FROM inventory.stock_adjustments WHERE balance_id=:'balance_id'::uuid);
SQL
)"
[[ "$state" == '4.000000,3' ]] || { echo "Same-operation race left unexpected state: $state" >&2; exit 1; }
echo 'RD-10.04 concurrency: last unit goes to exactly one automatic waste, the other request waits; one operation sent twice has one effect'

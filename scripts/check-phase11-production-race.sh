#!/usr/bin/env bash
set -euo pipefail

race_db="${TAVORA_TEST_DB_URL:?Local Supabase database is required}"
race_claims="${TAVORA_TEST_CASH_CLAIMS:?Synthetic operator claims are required}"
if [[ "$race_db" != *"@127.0.0.1:"* ]]; then
  echo 'Production concurrency requires disposable local Supabase' >&2
  exit 1
fi
race_dir="$(mktemp -d)"
trap 'rm -f "$race_dir"/*.out "$race_dir"/*.err; rmdir "$race_dir"' EXIT

setup="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
WITH company AS (
  SELECT api.onboard_company(gen_random_uuid(),'Production concurrency',
    'production-race-' || left(gen_random_uuid()::text,12),'Centro','MXN','America/Tijuana','04:00') j
)
SELECT j->>'tenantId' AS tenant_id,j->>'branchId' AS branch_id FROM company \gset
SELECT api.create_warehouse(:'tenant_id'::uuid,:'branch_id'::uuid,'ALM1','Almacén','storage',NULL,gen_random_uuid())->>'warehouseId' AS warehouse_id \gset
SELECT api.create_stock_item(:'tenant_id'::uuid,:'branch_id'::uuid,'PRACE-F','Harina','kg','ingredient',false,gen_random_uuid())->>'itemId' AS flour_id \gset
SELECT api.create_stock_item(:'tenant_id'::uuid,:'branch_id'::uuid,'PRACE-M','Masa','kg','finished',false,gen_random_uuid())->>'itemId' AS dough_id \gset
SELECT api.open_stock_balance(:'tenant_id'::uuid,:'branch_id'::uuid,:'warehouse_id'::uuid,:'flour_id'::uuid,NULL,gen_random_uuid())->>'balanceId' AS flour_balance \gset
SELECT api.open_stock_balance(:'tenant_id'::uuid,:'branch_id'::uuid,:'warehouse_id'::uuid,:'dough_id'::uuid,NULL,gen_random_uuid())->>'balanceId' AS dough_balance \gset
-- Exactly one batch of flour: 100 g net at 80 % yield is 0.125 kg gross.
SELECT api.receive_stock(:'tenant_id'::uuid,:'branch_id'::uuid,:'flour_balance'::uuid,'0.125','20','Una tanda',gen_random_uuid());
SELECT api.create_recipe(:'tenant_id'::uuid,:'branch_id'::uuid,'Masa',NULL,:'dough_id'::uuid,'1','kg',gen_random_uuid())->>'versionId' AS version_id \gset
SELECT api.set_recipe_draft(:'tenant_id'::uuid,:'branch_id'::uuid,:'version_id'::uuid,1,'1','kg',NULL,
  jsonb_build_array(jsonb_build_object('itemId',:'flour_id','qty','100','unit','g','yield','0.8')),'[]',gen_random_uuid())->>'rowVersion' AS row_version \gset
SELECT api.publish_recipe(:'tenant_id'::uuid,:'branch_id'::uuid,:'version_id'::uuid,:'row_version'::bigint,gen_random_uuid());
SELECT jsonb_build_object('tenantId',:'tenant_id','branchId',:'branch_id','warehouseId',:'warehouse_id','versionId',:'version_id',
  'flourBalance',:'flour_balance','doughBalance',:'dough_balance');
COMMIT;
SQL
)"
setup="$(tail -n 1 <<< "$setup")"
tenant_id="$(jq -er '.tenantId' <<< "$setup")"
branch_id="$(jq -er '.branchId' <<< "$setup")"
warehouse_id="$(jq -er '.warehouseId' <<< "$setup")"
version_id="$(jq -er '.versionId' <<< "$setup")"
flour_balance="$(jq -er '.flourBalance' <<< "$setup")"
dough_balance="$(jq -er '.doughBalance' <<< "$setup")"

produce_attempt() {
  psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" -v operation="$1" \
    -v tenant_id="$tenant_id" -v branch_id="$branch_id" -v warehouse_id="$warehouse_id" \
    -v version_id="$version_id" -v dough_balance="$dough_balance" <<'SQL'
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT api.produce(:'tenant_id'::uuid,:'branch_id'::uuid,:'version_id'::uuid,:'warehouse_id'::uuid,:'dough_balance'::uuid,'1',NULL,:'operation'::uuid);
COMMIT;
SQL
}

# Two producers race for the only batch of flour: exactly one succeeds and the other is refused without side effects.
set +e
produce_attempt "$(cat /proc/sys/kernel/random/uuid)" >"$race_dir/left.out" 2>"$race_dir/left.err" &
left=$!
produce_attempt "$(cat /proc/sys/kernel/random/uuid)" >"$race_dir/right.out" 2>"$race_dir/right.err" &
right=$!
wait "$left"; left_rc=$?
wait "$right"; right_rc=$?
set -e
successes=0
[[ $left_rc -eq 0 ]] && successes=$((successes + 1))
[[ $right_rc -eq 0 ]] && successes=$((successes + 1))
if [[ $successes -ne 1 ]]; then
  echo "Production race expected exactly one success, got exit codes $left_rc and $right_rc" >&2
  cat "$race_dir/left.err" "$race_dir/right.err" >&2
  exit 1
fi
cat "$race_dir/left.err" "$race_dir/right.err" | grep -q 'inventory_insufficient_stock' || { echo 'The losing producer must fail with insufficient stock' >&2; exit 1; }
state="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v flour_balance="$flour_balance" -v dough_balance="$dough_balance" -v tenant_id="$tenant_id" <<'SQL'
SELECT (SELECT qty FROM inventory.stock_balances WHERE id=:'flour_balance'::uuid)
  || ',' || (SELECT qty FROM inventory.stock_balances WHERE id=:'dough_balance'::uuid)
  || ',' || (SELECT count(*) FROM inventory.production_orders WHERE tenant_id=:'tenant_id'::uuid)
  || ',' || (SELECT count(*) FROM inventory.stock_movements WHERE tenant_id=:'tenant_id'::uuid AND kind='production_out')
  || ',' || (SELECT count(*) FROM inventory.stock_movements WHERE tenant_id=:'tenant_id'::uuid AND kind='production_in');
SQL
)"
[[ "$state" == '0.000000,1.000000,1,1,1' ]] || { echo "Production race left unexpected state: $state" >&2; exit 1; }

# The same operation sent twice at once has one effect.
psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" -v tenant_id="$tenant_id" -v branch_id="$branch_id" \
  -v balance_id="$flour_balance" >/dev/null <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT api.receive_stock(:'tenant_id'::uuid,:'branch_id'::uuid,:'balance_id'::uuid,'1','20','Reposición',gen_random_uuid());
COMMIT;
SQL
same_operation="$(cat /proc/sys/kernel/random/uuid)"
produce_attempt "$same_operation" >"$race_dir/left.out" 2>"$race_dir/left.err" &
left=$!
produce_attempt "$same_operation" >"$race_dir/right.out" 2>"$race_dir/right.err" &
right=$!
wait "$left" || { cat "$race_dir/left.err" >&2; exit 1; }
wait "$right" || { cat "$race_dir/right.err" >&2; exit 1; }
cmp -s <(tail -n 1 "$race_dir/left.out") <(tail -n 1 "$race_dir/right.out") || { echo 'Replays returned different results' >&2; exit 1; }
state="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v flour_balance="$flour_balance" -v dough_balance="$dough_balance" -v tenant_id="$tenant_id" <<'SQL'
SELECT (SELECT qty FROM inventory.stock_balances WHERE id=:'flour_balance'::uuid)
  || ',' || (SELECT qty FROM inventory.stock_balances WHERE id=:'dough_balance'::uuid)
  || ',' || (SELECT count(*) FROM inventory.production_orders WHERE tenant_id=:'tenant_id'::uuid);
SQL
)"
[[ "$state" == '0.875000,2.000000,2' ]] || { echo "Same-operation race left unexpected state: $state" >&2; exit 1; }
echo 'RD-11.03 concurrency: the only batch of flour goes to exactly one production, the loser changes nothing; one operation sent twice has one effect'

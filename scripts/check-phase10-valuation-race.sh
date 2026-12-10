#!/usr/bin/env bash
set -euo pipefail

race_db="${TAVORA_TEST_DB_URL:?Local Supabase database is required}"
race_claims="${TAVORA_TEST_CASH_CLAIMS:?Synthetic operator claims are required}"
if [[ "$race_db" != *"@127.0.0.1:"* ]]; then
  echo 'Valuation concurrency requires disposable local Supabase' >&2
  exit 1
fi
race_dir="$(mktemp -d)"
trap 'rm -f "$race_dir"/*.out "$race_dir"/*.err; rmdir "$race_dir"' EXIT

setup="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
WITH company AS (
  SELECT api.onboard_company(gen_random_uuid(),'Valuation concurrency',
    'valuation-race-' || left(gen_random_uuid()::text,12),'Centro','MXN','America/Tijuana','04:00') j
)
SELECT j->>'tenantId' AS tenant_id,j->>'branchId' AS branch_id FROM company \gset
SELECT api.create_warehouse(:'tenant_id'::uuid,:'branch_id'::uuid,'ALM1','Almacén','storage',NULL,gen_random_uuid())->>'warehouseId' AS warehouse_id \gset
SELECT api.create_stock_item(:'tenant_id'::uuid,:'branch_id'::uuid,'VRACE-1','Insumo','EA','ingredient',true,gen_random_uuid())->>'itemId' AS item_id \gset
SELECT api.create_lot(:'tenant_id'::uuid,:'branch_id'::uuid,:'item_id'::uuid,'L1',current_date+10,NULL,gen_random_uuid())->>'lotId' AS lot1 \gset
SELECT api.create_lot(:'tenant_id'::uuid,:'branch_id'::uuid,:'item_id'::uuid,'L2',current_date+20,NULL,gen_random_uuid())->>'lotId' AS lot2 \gset
SELECT api.open_stock_balance(:'tenant_id'::uuid,:'branch_id'::uuid,:'warehouse_id'::uuid,:'item_id'::uuid,:'lot1'::uuid,gen_random_uuid())->>'balanceId' AS bal1 \gset
SELECT api.open_stock_balance(:'tenant_id'::uuid,:'branch_id'::uuid,:'warehouse_id'::uuid,:'item_id'::uuid,:'lot2'::uuid,gen_random_uuid())->>'balanceId' AS bal2 \gset
SELECT api.receive_stock(:'tenant_id'::uuid,:'branch_id'::uuid,:'bal1'::uuid,'1','2',NULL,gen_random_uuid());
SELECT api.receive_stock(:'tenant_id'::uuid,:'branch_id'::uuid,:'bal2'::uuid,'1','4',NULL,gen_random_uuid());
SELECT jsonb_build_object('tenantId',:'tenant_id','branchId',:'branch_id','warehouseId',:'warehouse_id','itemId',:'item_id');
COMMIT;
SQL
)"
setup="$(tail -n 1 <<< "$setup")"
tenant_id="$(jq -er '.tenantId' <<< "$setup")"
branch_id="$(jq -er '.branchId' <<< "$setup")"
warehouse_id="$(jq -er '.warehouseId' <<< "$setup")"
item_id="$(jq -er '.itemId' <<< "$setup")"

fefo_attempt() {
  psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" -v operation="$1" \
    -v tenant_id="$tenant_id" -v branch_id="$branch_id" -v warehouse_id="$warehouse_id" -v item_id="$item_id" <<'SQL'
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT api.issue_stock_fefo(:'tenant_id'::uuid,:'branch_id'::uuid,:'warehouse_id'::uuid,:'item_id'::uuid,'1','Competencia FEFO',:'operation'::uuid);
COMMIT;
SQL
}

# Four independent transactions race for two units: exactly two succeed, two are refused, nothing is lost.
pids=()
for n in 1 2 3 4; do
  fefo_attempt "$(cat /proc/sys/kernel/random/uuid)" >"$race_dir/$n.out" 2>"$race_dir/$n.err" &
  pids+=($!)
done
accepted=0
for pid in "${pids[@]}"; do
  if wait "$pid"; then accepted=$((accepted + 1)); fi
done
refused="$(cat "$race_dir"/*.err | grep -cF 'inventory_insufficient_stock' || true)"
if [[ "$accepted" -ne 2 || "$refused" -ne 2 ]]; then
  echo "Valuation concurrency expected 2 accepted and 2 refused, got $accepted and $refused" >&2
  cat "$race_dir"/*.err >&2
  exit 1
fi

state="$(psql "$race_db" -qAt -v ON_ERROR_STOP=1 -v claims="$race_claims" -v tenant_id="$tenant_id" -v branch_id="$branch_id" <<'SQL'
BEGIN;
SET LOCAL request.jwt.claims = :'claims';
SET LOCAL ROLE authenticated;
SELECT (api.list_stock_valuation(:'tenant_id'::uuid,:'branch_id'::uuid,NULL,NULL,NULL,10)->'valuations'->0->>'qty')
  || ',' || (api.list_stock_valuation(:'tenant_id'::uuid,:'branch_id'::uuid,NULL,NULL,NULL,10)->'valuations'->0->>'value')
  || ',' || (api.valuation_check(:'tenant_id'::uuid,:'branch_id'::uuid)->>'consistent')
  || ',' || (api.ledger_check(:'tenant_id'::uuid,:'branch_id'::uuid)->>'consistent');
COMMIT;
SQL
)"
[[ "$(tail -n 1 <<< "$state")" == '0,0,true,true' ]] || { echo "Valuation concurrency left unexpected state: $state" >&2; exit 1; }
echo 'RD-10.03 concurrency: two units go to exactly two FEFO issues; valuation returns to zero and agrees with the ledger'

#!/usr/bin/env bash
set -euo pipefail

# Called by the local Supabase integration suite with its disposable Auth users.
[[ "$db_url" == *"@127.0.0.1:"* && "$api_url" == "http://127.0.0.1:"* ]]
psql "$db_url" -v ON_ERROR_STOP=1 -f tests/security/phase03-role-fixture.sql

tenant_a=10000000-0000-4000-8000-000000000001
tenant_b=10000000-0000-4000-8000-000000000002
branch_a1=30000000-0000-4000-8000-000000000001
branch_a2=30000000-0000-4000-8000-000000000002
branch_b2=30000000-0000-4000-8000-000000000004

permission_request() {
  local token="$1" tenant="$2" permission="$3" branch="$4"
  local body
  body="$(jq -cn --arg tenant "$tenant" --arg permission "$permission" --arg branch "$branch" \
    '{p_tenant_id:$tenant,p_permission:$permission,p_branch_id:(if $branch == "" then null else $branch end)}')"
  curl --silent --show-error "$api_url/rest/v1/rpc/has_permission" \
    --header "apikey: $public_key" --header "Authorization: Bearer $token" \
    --header 'Content-Profile: api' --header 'Content-Type: application/json' \
    --data "$body" "${@:5}"
}

expect_permission() {
  local expected="$1"
  shift
  local actual
  actual="$(permission_request "$@" --fail)"
  if [[ "$actual" != "$expected" ]]; then
    echo "Expected $expected for $3 in tenant $2 and branch ${4:-none}; got $actual" >&2
    exit 1
  fi
}

expect_permission true  "$token_a" "$tenant_a" orders.read "$branch_a1"
expect_permission false "$token_a" "$tenant_a" orders.read "$branch_a2"
expect_permission false "$token_a" "$tenant_a" orders.read ''
expect_permission false "$token_a" "$tenant_a" refunds.approve "$branch_a1"
expect_permission false "$token_a" "$tenant_b" finance.read "$branch_b2"
expect_permission false "$token_b" "$tenant_a" finance.read "$branch_a1"
expect_permission false "$token_b" "$tenant_b" finance.read "$branch_a1"
expect_permission true  "$token_b" "$tenant_b" finance.read "$branch_b2"
expect_permission true  "$token_b" "$tenant_b" finance.read ''
expect_permission false "$token_b" "$tenant_b" finance.export ''
expect_permission false "$token_b" "$tenant_b" roles.write ''

source scripts/check-phase03-audit.sh

anon_status="$(permission_request "$public_key" "$tenant_a" orders.read "$branch_a1" \
  --output /dev/null --write-out '%{http_code}')"
case "$anon_status" in
  401|403|404) ;;
  *) echo "Anonymous permission RPC returned HTTP $anon_status" >&2; exit 1 ;;
esac

psql "$db_url" -v ON_ERROR_STOP=1 \
  -c "UPDATE core.branches SET status='inactive' WHERE id='$branch_b2'"
expect_permission false "$token_b" "$tenant_b" finance.read "$branch_b2"

psql "$db_url" -v ON_ERROR_STOP=1 \
  -c "UPDATE core.roles SET status='inactive' WHERE id='40000000-0000-4000-8000-000000000001'"
expect_permission false "$token_a" "$tenant_a" orders.read "$branch_a1"

# Reuse the original signed JWT after provider logout. It must no longer authorize data.
expect_permission true "$token_b" "$tenant_b" finance.read ''
curl --fail --silent --show-error --output /dev/null \
  -X POST "$api_url/auth/v1/logout?scope=local" \
  -H "apikey: $public_key" -H "Authorization: Bearer $token_b"
expect_permission false "$token_b" "$tenant_b" finance.read ''
assert_json "$(get_api "$token_b" 'my_profile?select=id')" 'length == 0' \
  'A revoked JWT cannot read the profile projection'

echo "RD-03.02 verified: explicit grants, tenant and branch scope, and live role changes"
echo "RD-03.03 verified: AAL1 denied sensitive grant and revoked JWT denied data"

#!/usr/bin/env bash
set -euo pipefail

# Sourced by the disposable Supabase integration suite.
[[ "$db_url" == *"@127.0.0.1:"* && "$api_url" == "http://127.0.0.1:"* ]]

role_assignments() {
  local token="$1" tenant="$2" branch="$3"
  curl --silent --show-error --fail "$api_url/rest/v1/rpc/my_role_assignments" \
    -H "apikey: $public_key" -H "Authorization: Bearer $token" \
    -H 'Content-Profile: api' -H 'Content-Type: application/json' \
    --data "$(jq -cn --arg tenant "$tenant" --arg branch "$branch" \
      '{p_tenant_id:$tenant,p_branch_id:(if $branch == "" then null else $branch end)}')"
}

assert_json "$(role_assignments "$token_a" "$tenant_a" "$branch_a1")" \
  '.allowed == true and (.assignments | length == 1) and .assignments[0].code == "manager"' \
  'AT-X12 allows the role read before the grant changes'
assert_json "$(role_assignments "$token_a" "$tenant_a" "$branch_a2")" \
  '. == {"allowed":false,"assignments":[]}' 'Unassigned branch denied with no role data'
assert_json "$(role_assignments "$token_a" "$tenant_b" "$branch_b2")" \
  '. == {"allowed":false,"assignments":[]}' 'Cross-tenant role read denied with no role data'

spoofed_token="$(curl --silent --show-error --fail "$api_url/auth/v1/signup" \
  -H "apikey: $public_key" -H 'Content-Type: application/json' \
  --data '{"email":"phase03-no-membership@example.test","password":"Phase03-Fixture-Only-2026!","data":{"role":"owner"}}' \
  | jq -er '.access_token')"
assert_json "$(role_assignments "$spoofed_token" "$tenant_a" "$branch_a1")" \
  '. == {"allowed":false,"assignments":[]}' 'Editable owner metadata did not grant membership'
unset spoofed_token

psql "$db_url" -v ON_ERROR_STOP=1 -c "
  DELETE FROM core.role_permissions
  WHERE tenant_id='$tenant_a' AND role_id='40000000-0000-4000-8000-000000000001'
    AND permission_id=(SELECT id FROM core.permissions WHERE code='roles.read');
"

assert_json "$(role_assignments "$token_a" "$tenant_a" "$branch_a1")" \
  '. == {"allowed":false,"assignments":[]}' 'AT-X12 denies the same operation with the original JWT'
expect_permission true "$token_a" "$tenant_a" orders.read "$branch_a1"
assert_json "$(role_assignments "$token_b" "$tenant_b" '')" \
  '.allowed == true and (.assignments | length == 1) and .assignments[0].code == "accountant"' \
  'The other tenant retains independent access'

audit_status="$(curl --silent --show-error --output /dev/null --write-out '%{http_code}' \
  "$api_url/rest/v1/audit_events?select=id" \
  -H "apikey: $public_key" -H "Authorization: Bearer $token_a" -H 'Accept-Profile: ops')"
if [[ "$audit_status" != 406 ]]; then
  echo "Expected private audit schema to return HTTP 406; got $audit_status" >&2
  exit 1
fi

psql "$db_url" -v ON_ERROR_STOP=1 -f tests/security/phase03-audit.sql
mkdir -p security-evidence
jq -n --arg revision "${GITHUB_SHA:-$(git rev-parse HEAD)}" \
  '{revision:$revision,environment:"disposable-supabase",AT_X12:"passed",sameSession:true,
    roleReadBefore:"allowed",roleReadAfter:"denied",auditSequence:"passed",
    auditAppendOnly:"passed",auditRollback:"passed",crossTenant:"denied",
    unassignedBranch:"denied",editableMetadata:"denied"}' > security-evidence/authorization-audit.json
echo 'AT-X12 passed: same JWT denied after grant removal; audit sequence and append-only checks passed'

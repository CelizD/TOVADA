#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Only the disposable CI cluster; never accept a remote connection string.
if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then
  echo "This check is restricted to GitHub-hosted CI." >&2
  exit 1
fi
unset PGHOST PGHOSTADDR PGPORT PGDATABASE PGUSER PGSERVICE PGSERVICEFILE PGPASSWORD PGOPTIONS
export PGHOST=/var/run/postgresql
source_db=tavora_phase02_test
restore_db=tavora_phase02_restore
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p security-evidence
sudo -u postgres psql -X -v ON_ERROR_STOP=1 -d "$source_db" -Atc 'SHOW server_version' | tee security-evidence/phase02-postgres-version.txt
sudo -u postgres psql -X -v ON_ERROR_STOP=1 -d "$source_db" < tests/integration/restore-seed.sql
sudo -u postgres pg_dump --format=custom --dbname="$source_db" > "$work/phase02.dump"
test -s "$work/phase02.dump"
sha256sum "$work/phase02.dump" | cut -d ' ' -f 1 > security-evidence/phase02-backup-sha256.txt
sudo -u postgres createdb --template=template0 "$restore_db"
sudo -u postgres pg_restore --exit-on-error --single-transaction --dbname="$restore_db" < "$work/phase02.dump"
# Compare complete schema definitions (including ACLs, policies and constraints).
for db in "$source_db" "$restore_db"; do
  sudo -u postgres pg_dump --schema-only --dbname="$db" | sed -E '/^\\(un)?restrict /d' > "$work/$db.schema"
  sudo -u postgres psql -X -v ON_ERROR_STOP=1 -d "$db" -At <<'SQL' > "$work/$db.rows"
SELECT 'auth.users', row_to_json(x)::text FROM (SELECT * FROM auth.users ORDER BY id) x;
SELECT 'core.tenants', row_to_json(x)::text FROM (SELECT * FROM core.tenants ORDER BY id) x;
SELECT 'core.profiles', row_to_json(x)::text FROM (SELECT * FROM core.profiles ORDER BY id) x;
SELECT 'core.memberships', row_to_json(x)::text FROM (SELECT * FROM core.memberships ORDER BY id) x;
SELECT 'core.branches', row_to_json(x)::text FROM (SELECT * FROM core.branches ORDER BY id) x;
SELECT 'core.branch_memberships', row_to_json(x)::text FROM (SELECT * FROM core.branch_memberships ORDER BY id) x;
SELECT 'core.roles', row_to_json(x)::text FROM (SELECT * FROM core.roles ORDER BY id) x;
SELECT 'core.permissions', row_to_json(x)::text FROM (SELECT * FROM core.permissions ORDER BY id) x;
SELECT 'core.role_permissions', row_to_json(x)::text FROM (SELECT * FROM core.role_permissions ORDER BY id) x;
SELECT 'core.membership_roles', row_to_json(x)::text FROM (SELECT * FROM core.membership_roles ORDER BY id) x;
SELECT 'core.invitations', row_to_json(x)::text FROM (SELECT * FROM core.invitations ORDER BY id) x;
SQL
done
cmp "$work/$source_db.schema" "$work/$restore_db.schema"
cmp "$work/$source_db.rows" "$work/$restore_db.rows"
sudo -u postgres psql -X -v ON_ERROR_STOP=1 -d "$restore_db" < tests/security/restore-isolation.sql
printf '%s\n' 'DB-T20 synthetic PostgreSQL restore: schema, rows, ACLs, RLS and tenant isolation passed' | tee security-evidence/phase02-restore-result.txt

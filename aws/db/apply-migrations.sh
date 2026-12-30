#!/usr/bin/env bash
# =============================================================================
# apply-migrations.sh: build the database on plain PostgreSQL (AWS RDS)
# =============================================================================
# 1. Runs aws/db/00_supabase_compat.sql (Supabase stand-ins; safe to re-run).
# 2. Runs every supabase/migrations/*.sql in name order, skipping files already
#    applied (recorded in aws_admin.applied_migrations).
#
# The migration files are NOT changed on disk. While running, only lines that
# install pg_cron, pg_net or supabase_vault are turned into comments, because RDS
# cannot install them (the stand-ins replace them). Line numbers stay the same.
#
# Stops at the first error.
#
# Usage:
#   bash aws/db/apply-migrations.sh "host=<endpoint> port=5432 dbname=wizardry user=postgres sslmode=require"
#   bash aws/db/apply-migrations.sh --dry-run     # only list the lines that would be skipped
#
# Password: never pass it on the command line. If PGPASSWORD is not set and there is
# no ~/.pgpass, the script asks for it once (hidden).
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
COMPAT_FILE="$SCRIPT_DIR/00_supabase_compat.sql"
MIGRATIONS_DIR="${MIGRATIONS_DIR:-$REPO_ROOT/supabase/migrations}"

# Lines to skip: "create extension [if not exists] pg_cron|pg_net|supabase_vault ...;"
SKIP_RE='^[[:space:]]*create[[:space:]]+extension[[:space:]]+(if[[:space:]]+not[[:space:]]+exists[[:space:]]+)?"?(pg_cron|pg_net|supabase_vault)"?([[:space:]][^;]*)?;[[:space:]]*$'

filter_file() {
  # 1. Windows line endings -> Linux ones. Git stores the files with Linux endings
  #    (what Supabase received), but a Windows checkout adds \r to every line. Some
  #    migrations check an earlier function's exact text (md5), so the \r must go.
  # 2. Comment out the skipped lines; everything else passes through unchanged.
  sed -E -e 's/\r$//' -e "s/${SKIP_RE}/-- [aws: skipped, stand-in in 00_supabase_compat.sql] &/I" "$1"
}

[[ -f "$COMPAT_FILE" ]] || { echo "Missing $COMPAT_FILE" >&2; exit 1; }
[[ -d "$MIGRATIONS_DIR" ]] || { echo "Missing $MIGRATIONS_DIR" >&2; exit 1; }

shopt -s nullglob
FILES=("$MIGRATIONS_DIR"/*.sql)
shopt -u nullglob
(( ${#FILES[@]} > 0 )) || { echo "No .sql files in $MIGRATIONS_DIR" >&2; exit 1; }

# --- Dry run: show what would be skipped, touch nothing -------------------------
if [[ "${1:-}" == "--dry-run" ]]; then
  echo "Migrations found: ${#FILES[@]}"
  echo "Lines that would be skipped:"
  grep -n -i -E "$SKIP_RE" "${FILES[@]}" | sed "s#^$MIGRATIONS_DIR/#  #" || echo "  (none)"
  exit 0
fi

CONN="${1:?Usage: bash aws/db/apply-migrations.sh \"host=... port=5432 dbname=wizardry user=postgres sslmode=require\"   (or --dry-run)}"

if [[ -z "${PGPASSWORD:-}" && ! -f "$HOME/.pgpass" ]]; then
  read -r -s -p "Database password: " PGPASSWORD
  echo
  export PGPASSWORD
fi

# Hide routine NOTICE messages; warnings and errors still show.
export PGOPTIONS="${PGOPTIONS:-} -c client_min_messages=warning"
PSQL=(psql "$CONN" -X -q -v ON_ERROR_STOP=1)

echo "== Checking connection"
"${PSQL[@]}" -t -A -c "select 'Connected: ' || current_user || ' @ ' || current_database() || ' (PostgreSQL ' || current_setting('server_version') || ')'"

echo "== 1/2 Supabase stand-ins (00_supabase_compat.sql)"
"${PSQL[@]}" -f "$COMPAT_FILE"

"${PSQL[@]}" <<'SQL'
create schema if not exists aws_admin;
revoke all on schema aws_admin from public;
create table if not exists aws_admin.applied_migrations (
  version     text primary key,
  name        text not null,
  applied_at  timestamptz not null default now()
);
SQL

echo "== 2/2 Migrations (${#FILES[@]} files)"
applied=0
skipped_already=0
for f in "${FILES[@]}"; do
  base="$(basename "$f" .sql)"
  version="${base%%_*}"
  name="${base#*_}"

  done_before="$("${PSQL[@]}" -t -A -c "select 1 from aws_admin.applied_migrations where version = '$version'")"
  if [[ "$done_before" == "1" ]]; then
    skipped_already=$((skipped_already + 1))
    continue
  fi

  echo "-- $base"
  if grep -q -i -E '^[[:space:]]*begin[[:space:]]*;' "$f"; then
    # The file manages its own transaction.
    filter_file "$f" | "${PSQL[@]}" -f -
  else
    # No begin/commit in the file: run it as one transaction, so a failure leaves nothing half-done.
    filter_file "$f" | "${PSQL[@]}" --single-transaction -f -
  fi
  "${PSQL[@]}" -c "insert into aws_admin.applied_migrations (version, name) values ('$version', '$name')"
  applied=$((applied + 1))
done

echo "== Done: $applied applied now, $skipped_already already applied before"
echo "== Summary"
"${PSQL[@]}" <<'SQL'
\pset footer off
select n.nspname as schema, count(*) as tables
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
 where c.relkind in ('r', 'p') and n.nspname in ('public', 'private', 'auth', 'storage', 'cron', 'net', 'vault', 'aws_admin')
 group by 1 order by 1;
select n.nspname as schema, count(*) as functions
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname in ('public', 'private', 'auth', 'storage', 'cron', 'net', 'vault')
 group by 1 order by 1;
select (select count(*) from pg_policies)                                                 as rls_policies,
       (select count(*) from pg_trigger where tgrelid = 'auth.users'::regclass and not tgisinternal) as auth_users_triggers,
       (select count(*) from storage.buckets)                                             as storage_buckets,
       (select count(*) from cron.job)                                                    as recorded_jobs,
       (select count(*) from aws_admin.applied_migrations)                                as migrations_applied;
SQL

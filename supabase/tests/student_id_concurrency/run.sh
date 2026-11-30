#!/usr/bin/env bash
# =============================================================================
# 20261130001900 concurrency test — N simultaneous registrations never share an ID.
# STAGING ONLY. Usage: bash supabase/tests/student_id_concurrency/run.sh [sessions=45]
#
# 1. fixture.sql creates the counter for test year 2098 (committed).
# 2. N sessions each create a throwaway account, wait for a common start time, insert a registration
#    dated 2098 at the same instant (the real BEFORE INSERT trigger → allocator), hold the
#    transaction open for 3 s, report their ID, and end WITHOUT commit (rolled back on disconnect).
# 3. All N IDs must be distinct and exactly APWOF019800001 … APWOF0198NNNNN (January 2098).
# 4. cleanup.sql removes the anchor test student and the 2097/2098 test counters; nothing else persists.
# =============================================================================
set -u
cd "$(dirname "$0")/../../.."
[ "$(cat supabase/.temp/project-ref)" = luqrxeagwfwevhskjomn ] || { echo "Refusing: the CLI is not linked to staging"; exit 1; }
N=${1:-45}; D=supabase/tests/student_id_concurrency; T=$(mktemp -d)
q() { npx --no-install supabase db query --remote=luqrxeagwfwevhskjomn "$@"; }
q --yes -f $D/fixture.sql >/dev/null 2>&1 || { echo "fixture failed"; exit 1; }
B=$(date -u -d "+35 seconds" '+%Y-%m-%d %H:%M:%S+00')
sed "s/__BARRIER__/$B/" $D/session.sql > "$T/session.sql"
for i in $(seq 1 "$N"); do (q --yes --output-format json -f "$T/session.sql" > "$T/out_$i.txt" 2>&1) & done; wait
cat "$T"/out_*.txt | grep -oE '"student_code": "[^"]*"' | sort > "$T/codes.txt"
seq -f '"student_code": "APWOF0198%05g"' 1 "$N" > "$T/expected.txt"
q --yes -f $D/cleanup.sql >/dev/null 2>&1
if diff -q "$T/expected.txt" "$T/codes.txt" >/dev/null; then
  echo "PASS: $N simultaneous registrations received $N distinct IDs (APWOF019800001-APWOF0198$(printf %05d "$N"))"; rc=0
else
  echo "FAIL: got $(wc -l < "$T/codes.txt") IDs, $(sort -u "$T/codes.txt" | wc -l) distinct"; rc=1
fi
rm -rf "$T"; exit $rc

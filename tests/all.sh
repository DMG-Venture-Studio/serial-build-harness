#!/bin/sh
# The merge check: the suite under sh and under dash at the same time (each takes several
# minutes; they share nothing, each working in its own temp folder), failing if either fails.
cd "$(dirname "$0")/.." || exit 1
d=$(mktemp -d "${TMPDIR:-/tmp}/sb-all.XXXXXX") || exit 1
sh tests/run.sh sh > "$d/sh.log" 2>&1 & a=$!
sh tests/run.sh dash > "$d/dash.log" 2>&1 & b=$!
wait "$a"; ra=$?
wait "$b"; rb=$?
grep -h -A4 '^FAIL' "$d/sh.log" "$d/dash.log"
tail -n 1 "$d/sh.log"; tail -n 1 "$d/dash.log"
[ "$ra" -eq 0 ] && [ "$rb" -eq 0 ] && rm -rf "$d" || { echo "logs: $d"; exit 1; }

#!/bin/sh
# The merge check: every test file in this folder (each tests/*.sh but this one and helpers.sh,
# which they share) under sh and under dash, all at the same time (the longest takes several
# minutes; they share nothing, each working in its own temp folder), failing if any fails.
# Prints each failed test, then one summary line per file and shell: "<n> passed, 0 failed (sh)".
cd "$(dirname "$0")/.." || exit 1
d=$(mktemp -d "${TMPDIR:-/tmp}/sb-all.XXXXXX") || exit 1
pids=
for t in tests/*.sh; do
  case "${t##*/}" in all.sh|helpers.sh) continue ;; esac
  n=${t##*/}; n=${n%.sh}
  for s in sh dash; do
    sh "$t" "$s" > "$d/$n.$s.log" 2>&1 &
    pids="$pids $!:$n.$s"
  done
done
bad=0
for p in $pids; do
  wait "${p%%:*}" || bad=1
done
grep -h -A4 '^FAIL' "$d"/*.log
for p in $pids; do
  n=${p#*:}
  printf '%s: %s\n' "${n%.*}" "$(tail -n 1 "$d/$n.log")"
done
[ "$bad" -eq 0 ] && rm -rf "$d" || { echo "logs: $d"; exit 1; }

#!/bin/sh
# Which test files are pinned, answered by code so no session has to carry a rule.
# A red test (a failing test the red-breaker agent brought back) is pinned from the
# moment its finding is filed until its gate ships: red-file.sh records its git
# blob hash in the plan's "## Red" section (red-repin.sh records a new one when a
# fix had to change the test), and red-status.sh reopens the finding, so
# ship-gate.sh refuses the gate, while the file is gone or differs from that
# hash. The pins are that record and nothing else: they are read from
# docs/plan.md, the plan of the gate in flight, each time. When the gate ships
# the plan leaves, so its pins are released: from then on each of those files is
# an ordinary test, which any later change may edit, rename or delete under the
# project's normal checks, with no re-pin and no word from the owner. (A proof
# command a done entry still lists must go on passing, as any proof must.)
#
#   red-pins.sh [list]
#     Each pinned test of the gate in flight, one per line:
#     <path><TAB><git blob hash><TAB><red-slug>. A demoted finding pins nothing.
#   red-pins.sh check PATH...
#     Exit 1, naming the finding and the gate, for each PATH that is pinned now.
#     Exit 0 when none is, saying for each whether it was a shipped gate's red
#     test (released) or never one.
#   red-pins.sh release GATE
#     What ship-gate.sh runs as GATE ships: names the tests the ship releases.
#   red-pins.sh migrate
#     Once per project, the first time this version runs there (the session-start
#     hook and red-guard.sh snapshot both run it; later runs print nothing): says
#     how many red tests of already-shipped gates are ordinary tests now, read
#     from the plans filed as docs/decisions/sources/plan-<gate>-<date>.md, and
#     names each line of the project's own instructions (CLAUDE.md and
#     .claude/rules/, the project's and the repository top's) that still says a
#     shipped red test is never edited, since such a line is all that still pins
#     one. It changes no file of the project; that it ran is recorded in the
#     repository's shared .git.
#
# Usage: red-pins.sh [list] | check PATH... | release GATE | migrate    (from the project root)
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
SB_ROOT=$(sb_project_root)
cd "$SB_ROOT" || exit 1
# The whole plan in flight, read through lib.sh's view of it.
plan=$(sb_plan_view)
mode=${1:-list}
[ $# -gt 0 ] && shift

# pins FILE: path<TAB>blob<TAB>slug for each finding FILE records and no line
# demotes; a re-pin's blob replaces the finding's.
pins() {
  [ -f "$1" ] || return 0
  LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$1" | awk -F '\t' '
    $1 == "FIND" && $4 != "-" { if (!($3 in t)) order[++n] = $3; t[$3] = $4 }
    $1 == "REPIN" && $3 != "-" { r[$2] = $3 }
    $1 == "DEMOTE" { d[$2] = 1 }
    END {
      for (i = 1; i <= n; i++) {
        s = order[i]; if (s in d) continue
        v = (s in r) ? r[s] : t[s]
        at = match(v, /@[^@]*$/); if (!at) continue
        printf "%s\t%s\t%s\n", substr(v, 1, RSTART - 1), substr(v, RSTART + 1), s
      }
    }'
}
gate_of() { awk '/^# /{print substr($0, 3); exit}' "$1"; }
# shipped: gate<TAB>path<TAB>slug for each red test of a gate that shipped, from the plans filed at each ship.
shipped() {
  for f in docs/decisions/sources/plan-*.md; do
    [ -f "$f" ] || continue
    g=$(awk '/^# / && !/^# Source: / { print substr($0, 3); exit }' "$f")
    pins "$f" | awk -F '\t' -v g="${g:-?}" '{ print g "\t" $1 "\t" $3 }'
  done
}
# marker: where "the migration ran" is kept: beside the standing order, in the shared .git.
marker() {
  if _l=$(sb_red_lock); then printf '%s/pins-released-%s\n' "${_l%/*}" "${_l##*/red-lock-}"; else printf '%s/pins-released\n' "$(sb_state_dir)"; fi
}

case "$mode" in
  list)
    pins "$plan"
    ;;
  check)
    [ $# -gt 0 ] || { echo "red-pins: usage: red-pins.sh check PATH..." >&2; exit 2; }
    now=$(pins "$plan"); gate=; [ -f "$plan" ] && gate=$(gate_of "$plan")
    was=$(shipped)
    held=0
    for p in "$@"; do
      case "$p" in /*) p=$(sb_rel "$p") ;; esac
      p=${p#./}
      row=$(printf '%s\n' "$now" | awk -F '\t' -v p="$p" '$1 == p { print; exit }')
      if [ -n "$row" ]; then
        slug=${row##*	}
        printf 'red-pins: %s is pinned: it is the test of %s, a red finding of %s, and may not change until that gate ships. Fix the code, not the test; if a correct fix forces the test to change, /serial-build:red re-pins it (red-repin.sh).\n' "$p" "$slug" "${gate:-the gate in flight}"
        held=1
        continue
      fi
      row=$(printf '%s\n' "$was" | awk -F '\t' -v p="$p" '$2 == p { print; exit }')
      if [ -n "$row" ]; then
        printf 'red-pins: %s is not pinned: it was the test of %s for %s, which shipped, so it is an ordinary test now.\n' "$p" "${row##*	}" "${row%%	*}"
      else
        printf 'red-pins: %s is not pinned.\n' "$p"
      fi
    done
    exit "$held"
    ;;
  release)
    gate=${1:-}
    [ -n "$gate" ] || { echo "red-pins: usage: red-pins.sh release GATE" >&2; exit 2; }
    src=$plan
    [ -f "$src" ] && [ "$(gate_of "$src")" = "$gate" ] || src=$(ls docs/decisions/sources/plan-"$gate"-[0-9]*.md 2>/dev/null | tail -n 1)
    freed=$( [ -n "$src" ] && pins "$src" | cut -f 1 | LC_ALL=C sort -u)
    if [ -n "$freed" ]; then
      printf 'red-pins: %s shipped, so its %s red test(s) are released: each is an ordinary test from here on, which any later change may edit under the project'"'"'s normal checks.\n%s\n' "$gate" "$(printf '%s\n' "$freed" | grep -c .)" "$(printf '%s\n' "$freed" | sed 's/^/  /')"
    fi
    exit 0
    ;;
  migrate)
    m=$(marker)
    [ -f "$m" ] && exit 0
    was=$(shipped | awk -F '\t' '{ print $1 "\t" $2 }' | LC_ALL=C sort -u | while IFS='	' read -r g p; do [ -f "$p" ] && printf '%s\t%s\n' "$g" "$p"; done)
    top=$(git rev-parse --show-toplevel 2>/dev/null) || top=$SB_ROOT
    stale=$(for d in "$SB_ROOT" "$top"; do
        for f in "$d/CLAUDE.md" "$d"/.claude/rules/*.md; do
          [ -f "$f" ] || continue
          grep -n -i 'shipped' "$f" | grep -i 'red test' | while IFS= read -r l; do printf '%s:%s\n' "${f#"$top"/}" "$l"; done
        done
        [ "$d" = "$top" ] && break
      done | LC_ALL=C sort -u)
    n=$(printf '%s\n' "$was" | grep -c .)
    if [ "$n" -gt 0 ] || [ -n "$stale" ]; then
      printf 'serial-build: from this version on, a red test is pinned only until its gate ships.'
      if [ "$n" -gt 0 ]; then
        printf ' The %s red test(s) of the %s gate(s) already shipped here are ordinary tests now: any later change may edit them under the project'"'"'s normal checks, with no re-pin and no word from the owner (sh "%s/scripts/red-pins.sh" check <path> says which a file is).' "$n" "$(printf '%s\n' "$was" | cut -f 1 | LC_ALL=C sort -u | grep -c .)" "$SB_PLUGIN"
      fi
      echo
      if [ -n "$stale" ]; then
        printf 'serial-build: these lines of the project'"'"'s own instructions still say a shipped red test is not edited, and they are all that still pins one; change them (this notice is not repeated):\n%s\n' "$(printf '%s\n' "$stale" | cut -c 1-240 | sed 's/^/  /')"
      fi
    fi
    mkdir -p "${m%/*}" 2>/dev/null && date +%Y-%m-%d > "$m"
    exit 0
    ;;
  *)
    echo "red-pins: usage: red-pins.sh [list] | check PATH... | release GATE | migrate" >&2
    exit 2
    ;;
esac

#!/bin/sh
# red-skip.sh: the red lane's thresholds, which spare a red run that could find nothing. Each is
# off unless the project's .claude/serial-build.json turns it on ("red.thresholds", and
# "red.delta_paths"). "Product code" is every file the gate's diff holds outside docs/, the
# generated files and red.test_paths, and, when every lane of red.lanes names its paths, under
# one of them (lib.sh, sb_product_files).
#
#   red-skip.sh no-change [--write]   red.thresholds.no_product_change: no red run is recorded,
#       and the gate's own commits (a lock file, or what red.product_generated names, counting
#       as product code though generated) since its plan was added (read the way short-lane.sh --diff
#       reads them), with any uncommitted change, touch no product code. No red run is due.
#   red-skip.sh clean-run [--write]   red.thresholds.clean_run_ends: the last run found nothing,
#       and the gate's own changes since the commit it was cut from (its first-parent commits and
#       its uncommitted edits, lib.sh sb_red_moved; never what a catch-up merge of another branch
#       brought in) move no product code. No further run is due,
#       even when code moving while it ran filed it as a partial run. When product code did
#       change, only a delta run on what moved is due, and it says so.
#   red-skip.sh delta [--write]       red.delta_paths: the last run had findings, and nothing
#       under red.delta_paths (the shared code other gates run through) was moved by the gate's
#       own changes since the commit it was cut from, so the fixes need no delta run.
#   red-skip.sh class-fix [--write]   red.thresholds.class_fix_ends: the last run had findings,
#       the gate's own commits since the commit it was cut from fixed them, and every kind it
#       found has its Elsewhere line (lib.sh sb_elsewhere_missing): the fix was made across the
#       whole repository, with one test through every place, so no delta run is due.
#   red-skip.sh auto                  for next-step.sh: writes the first of no-change and
#       clean-run that applies.
#   red-skip.sh lanes                 red.thresholds.untouched_lanes: each lane of red.lanes,
#       after the first, whose paths the gate's own commits do not touch, as one
#       "<lane>: <why>" line, the form red-file.sh --skipped takes. The first lane is never
#       skipped: it holds every subprocess and timing attack. None is skipped when the gate
#       touches product code no lane's paths hold (a lock file: lib.sh sb_product_generated).
#
# --write records the skip as a "Red skipped: ..." line at the end of the plan's Red section and
# commits it, as "serial-build: red skipped". red-status.sh checks the reason of every such line
# again each time it runs, so a skip stops counting once the code it rested on changes.
#
# Exit 0: it applies (and with --write, it is recorded). 3: it does not, with why. 1: an error.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
fail() { printf 'red-skip: %s\n' "$1" >&2; exit 1; }
not() { printf 'red-skip: %s\n' "$1"; exit 3; }
usage='usage: red-skip.sh no-change|clean-run|delta|class-fix|auto [--write] | red-skip.sh lanes'
kind=${1:-} write=
case "${2:-}" in --write) write=1 ;; '') ;; *) fail "$usage" ;; esac
[ "$kind" = auto ] && write=1
case "$kind" in no-change|clean-run|delta|class-fix|auto|lanes) ;; *) fail "$usage" ;; esac
sb_load_config || fail "no usable .claude/serial-build.json here, so this is not a serial-build project"
cd "$SB_ROOT" || exit 1
git rev-parse -q --verify HEAD >/dev/null 2>&1 || fail "not a git repository with a commit"
plan=$(sb_plan_file) plan_red=$(sb_red_file) planv=$(sb_plan_view)
[ -f "$plan" ] || fail "no gate is in flight (no $plan)"
# A plan beside its gate's done entry is a stale copy (a branch cut before the gate shipped, merged
# after): the gate is not in flight, and nothing is written for it.
_g=$(sb_active_gate 2>/dev/null) && sb_files_layout && _gd=$(sb_entry_file "$_g") && [ -f "$_gd" ] \
  && fail "$_g has shipped ($_gd), so $plan is a stale copy a merge brought back; remove it, and nothing is skipped for it"
records=$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$planv")
rows() { printf '%s\n' "$records" | awk -F '\t' -v k="$1" '$1 == k'; }
runs=$(rows RUN | grep -c .)
last=$(rows RUN | tail -n 1)
lastline=$(printf '%s\n' "$last" | cut -f 9)
short() { git rev-parse --short "$1" 2>/dev/null || printf '%s' "$1"; }
list() { printf '%s\n' "$1" | awk 'NF && NR <= 5 { printf "%s%s", (NR > 1 ? ", " : ""), $0 } END { if (NR > 5) printf ", and %d more", NR - 5 }'; }
# The commit the last run was cut from, when it names one git still has.
cut=$(printf '%s\n' "$lastline" | sed -n 's/.* Cut from `\([0-9a-f]*\)`.*/\1/p')
[ -n "$cut" ] && ! git cat-file -e "$cut^{commit}" 2>/dev/null && cut=

no_change() {
  sb_red_threshold no_product_change || { why="red.thresholds.no_product_change is not on"; return 1; }
  [ "$runs" -eq 0 ] || { why="a red run is recorded already"; return 1; }
  base=$(sb_plan_added)
  [ -n "$base" ] || { why="the plan has never been committed, so there is no commit the gate started from"; return 1; }
  moved=$(sb_red_gate_product "$base")
  [ -z "$moved" ] || { why="the gate changed product code since $(short "$base"): $(list "$moved")"; return 1; }
  # Where every lane of red.lanes names its paths, code outside all of them is not product code to
  # the red lane (lib.sh sb_product_files): the project ran red by risk, on what its lanes hold.
  _what="docs, tests or generated files"
  _ln=$(sb_count "$SB_CFG" red.lanes) _li=0 _all=
  [ "$_ln" -gt 0 ] && _all=1
  while [ "$_li" -lt "$_ln" ]; do sb_get "$SB_CFG" "red.lanes.$_li.paths.#" >/dev/null 2>&1 || _all=; _li=$((_li + 1)); done
  [ -z "$_all" ] || _what="docs, tests, generated files or code outside every red lane's paths"
  line="Red skipped: no product change since \`$(short "$base")\`. The gate's own commits touch only $_what, so no red run is due."
}
clean_run() {
  sb_red_threshold clean_run_ends || { why="red.thresholds.clean_run_ends is not on"; return 1; }
  [ "$runs" -gt 0 ] || { why="no red run is recorded"; return 1; }
  [ "$(printf '%s\n' "$last" | cut -f 8)" = 0 ] && [ "$(printf '%s\n' "$last" | cut -f 4)" = 0 ] || { why="the last red run had findings"; return 1; }
  case "$lastline" in
    *" Short run."*) why="the last red run was a short-lane run, on only what the gate added"; return 1 ;;
    *" Partial run."*" Code moved while it ran"*) ;;
    *" Partial run."*) why="the last red run was a partial run, on the slices finished then"; return 1 ;;
  esac
  [ -n "$cut" ] || { why="the last red run names no commit it was cut from"; return 1; }
  moved=$(sb_red_moved "$cut")
  [ -z "$moved" ] || { why="the last red run, cut from $(short "$cut"), found nothing, and the gate's own changes moved product code since: $(list "$moved"); a delta run on what moved is due (/serial-build:red --delta)"; return 1; }
  line="Red skipped: the last run, cut from \`$(short "$cut")\`, found nothing, and the gate's own changes have moved no product code since, so no further run is due."
}
delta() {
  sb_get "$SB_CFG" red.delta_paths.# >/dev/null 2>&1 || { why="the config has no red.delta_paths"; return 1; }
  [ "$runs" -gt 0 ] || { why="no red run is recorded"; return 1; }
  [ "$(printf '%s\n' "$last" | cut -f 8)" != 0 ] || { why="the last red run found nothing, so there are no fixes to run a delta on"; return 1; }
  [ -n "$cut" ] || { why="the last red run names no commit it was cut from"; return 1; }
  due=$(sb_red_delta_due "$cut")
  [ -z "$due" ] || { why="the fixes since $(short "$cut") touch red.delta_paths: $(list "$due"); a delta run is due (/serial-build:red --delta)"; return 1; }
  line="Red skipped: no delta run, since the fixes after the run cut from \`$(short "$cut")\` touch none of red.delta_paths."
}
class_fix() {
  sb_red_threshold class_fix_ends || { why="red.thresholds.class_fix_ends is not on"; return 1; }
  [ "$runs" -gt 0 ] || { why="no red run is recorded"; return 1; }
  [ "$(printf '%s\n' "$last" | cut -f 8)" != 0 ] || { why="the last red run found nothing, so there are no fixes to end the loop on"; return 1; }
  case "$lastline" in
    *" Elsewhere due."*) ;;
    *) why="the last red run's line does not say \"Elsewhere due.\" (a run filed before 0.42.0), so no Elsewhere line records that its kinds were fixed across the repository"; return 1 ;;
  esac
  [ -n "$cut" ] || { why="the last red run names no commit it was cut from"; return 1; }
  [ -n "$(sb_red_moved "$cut")" ] || { why="the gate's own changes have moved no product code since the run cut from $(short "$cut"), so its findings are not fixed yet"; return 1; }
  _miss=$(sb_elsewhere_missing "$planv")
  [ -z "$_miss" ] || { why="a fixed kind has no Elsewhere line saying where else in the repository it was looked for and fixed: $(printf '%s\n' "$_miss" | awk -F '\t' '{ printf "%s%s", (NR > 1 ? "; " : ""), ($1 == $2 ? $1 : $1 " (" $2 ")") }'); a delta run is due until each has one"; return 1; }
  line="Red skipped: each kind the run cut from \`$(short "$cut")\` found was fixed across the repository, as its Elsewhere line records, so no delta run is due (red.thresholds.class_fix_ends)."
}

if [ "$kind" = lanes ]; then
  sb_red_threshold untouched_lanes || not "red.thresholds.untouched_lanes is not on"
  base=$(sb_plan_added)
  [ -n "$base" ] || not "the plan has never been committed, so there is no commit the gate started from"
  touched=$(sb_red_gate_product "$base")
  n=$(sb_count "$SB_CFG" red.lanes) i=0 inlanes=
  # A product file no lane's paths hold (a lock file, say) reaches every lane: none is skipped.
  while [ "$i" -lt "$n" ]; do
    if sb_get "$SB_CFG" "red.lanes.$i.paths.#" >/dev/null 2>&1; then
      inlanes="$inlanes$(printf '%s\n' "$touched" | sb_filter "$SB_CFG" "red.lanes.$i.paths")
"
    else inlanes="$inlanes$touched
"; fi
    i=$((i + 1))
  done
  printf '%s\n' "$touched" | while IFS= read -r f; do [ -z "$f" ] || printf '%s\n' "$inlanes" | grep -qxF -- "$f" || exit 1; done || exit 0
  i=1
  while [ "$i" -lt "$n" ]; do
    if sb_get "$SB_CFG" "red.lanes.$i.paths.#" >/dev/null 2>&1 && [ -z "$(printf '%s\n' "$touched" | sb_filter "$SB_CFG" "red.lanes.$i.paths")" ]; then
      printf '%s: the gate'"'"'s own commits since %s touch none of its paths\n' "$(sb_get "$SB_CFG" "red.lanes.$i.name")" "$(short "$base")"
    fi
    i=$((i + 1))
  done
  exit 0
fi

why= line=
case "$kind" in
  no-change) no_change || not "$why" ;;
  clean-run) clean_run || not "$why" ;;
  delta) delta || not "$why" ;;
  class-fix) class_fix || not "$why" ;;
  auto) no_change || { w1=$why; clean_run || not "$w1; $why"; } ;;
esac
if [ -z "$write" ]; then printf 'red-skip: applies: %s\n' "$line"; exit 0; fi

# The record counts only as committed, so the line is committed alone, on a clean record.
if [ -e "$plan_red" ] && { ! git diff --quiet HEAD -- "$plan_red" 2>/dev/null || [ -z "$(git ls-files -- "$plan_red")" ]; }; then
  fail "$plan_red has uncommitted changes; commit or restore them first, so the skip is committed alone"
fi
if grep -q '^## Red[[:space:]]*$' "$plan_red" 2>/dev/null; then
  awk -v add="$line" '
    /^## Red[[:space:]]*$/ { inred = 1; print; next }
    inred && /^## / { print add; print ""; inred = 0; done = 1 }
    { print }
    END { if (!done) { print ""; print add } }' "$plan_red" > "$plan_red.sb-tmp" && mv "$plan_red.sb-tmp" "$plan_red"
else
  { if [ -s "$plan_red" ]; then cat "$plan_red"; echo; fi; printf '## Red\n\n%s\n' "$line"; } > "$plan_red.sb-tmp" && mv "$plan_red.sb-tmp" "$plan_red"
fi
git add -- "$plan_red" && git commit -q -m "serial-build: red skipped" -- "$plan_red" || fail "could not commit the skip in $plan_red"
printf 'red-skip: recorded and committed: %s\n' "$line"
exit 0

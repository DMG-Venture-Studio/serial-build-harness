#!/bin/sh
# Whether a finished tooling-fix pass may merge now, and the merge itself, so that is
# decided by code and never by the session that built the pass (/serial-build:tooling-fix).
#
#   tooling-merge.sh check [<branch>]
#     Exit 0, saying why, when the pass may merge now; exit 1, naming what stops it.
#   tooling-merge.sh merge "<message>" [<branch>]
#     Makes the same check, then merges the branch with --no-ff under that message.
#   tooling-merge.sh allow --said "<the owner's words, verbatim>"
#     Records that the owner allowed a tooling fix to merge while the active gate is in
#     flight. Their words are their act; pass what they said, never a paraphrase.
#   tooling-merge.sh withdraw
#     Takes that record back.
#
# <branch> defaults to the project's tooling-fix branch (lib.sh sb_branch tooling-fix).
#
# With no gate active (no docs/plan.md) the pass merges, as it always has. While a gate is
# active its red lane attacked the check tooling as it stood, so the pass waits for the
# handoff, unless the owner's words allowing the merge are recorded for that gate (allow).
# The record sits beside the standing order, in the repository's shared .git, which no
# commit and no red guard reads, so recording it moves nothing. It names the gate active
# when it was given and ends when that gate ships: the next gate needs the owner's words
# again. A merge made on it carries them in its commit message, as
#   During-Gate: <gate>. The owner said, <date>: "<their words>"
# so the history shows which merges went in under a gate, and on whose word.
#
# Whatever is recorded, a merge is refused when it would spoil the gate in flight:
#   - while a red run is out and the branch changes the code that run is attacking. Nothing
#     voids a red run now and nobody is locked out of the checkout: the red-breaker works in a
#     clone cut at a recorded commit (red-guard.sh snapshot), and red-file.sh files the run as
#     a verdict on that commit. But a first run is filed as a partial run when a tracked file
#     of the project, outside docs/ and the test paths, differs from that commit, and a partial
#     run counts only together with the run after it. So a merge that changes such a file
#     while the run is out costs the gate a second red run, and the same merge made once the
#     run is filed costs nothing: the pass waits for the filing. A branch that changes only
#     docs, tests, or other folders of the repository moves nothing the run attacked, and
#     merges while the run is out. The same holds for each other project of the checkout that
#     has a run out: the merge waits only when the branch changes that project's code;
#   - while the project has uncommitted work: the merge would land in the middle of a
#     build, and undoing a merge whose proofs then fail would lose that work;
#   - when the branch changes what belongs to the gate: docs/plan.md, docs/done.md, the red
#     lane's filed output for the gate, or a test its red record pins (a red test is pinned
#     until its gate ships, red-pins.sh).
# What a merge during a gate does change, by the rules that already hold: files outside
# docs/ moved, so red-status.sh computes the gate's red verdict again on the merged tree
# (each finding's test must still pass there), and what was verified on the commit before
# it is stale: the demo brief's and the agent demo's marks until /serial-build:demo-brief
# verifies the merged code (a gate the owner demos), and a pass of the proofs recorded by
# run-proofs.sh --plan, which ship-gate.sh then runs again (a "Demo by: agent" gate).
#
# Under a project's own roadmap layout ("driver.next"), the active gate is still read from
# docs/plan.md alone. Run from the project root.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
SB_ROOT=$(sb_project_root)
cd "$SB_ROOT" || exit 1
SB_ROOT=$(pwd)
refuse() { printf 'tooling-merge: %s\n' "$1" >&2; exit 1; }
usage() { refuse 'usage: tooling-merge.sh check [<branch>] | merge "<message>" [<branch>] | allow --said "<the owner'"'"'s words, verbatim>" | withdraw'; }
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || refuse "$SB_ROOT is not in a git work tree"
plan=docs/plan.md
gate=; [ -f "$plan" ] && gate=$(awk '/^# /{print substr($0, 3); exit}' "$plan")
# The record of the owner's words, beside the standing order: gate=, date=, words=.
words=$(sb_order_file); _w=${words##*/}; words="${words%/*}/tooling-merge${_w#order}"
recorded() { sed -n "s/^$1=//p" "$words" 2>/dev/null | head -n 1; }
this="sh \"$SB_PLUGIN/scripts/tooling-merge.sh\""

mode=${1:-}
case "$mode" in
  allow)
    [ "${2:-}" = --said ] && [ -n "${3:-}" ] || usage
    [ -n "$gate" ] || refuse "no gate is active (no docs/plan.md), so there is nothing to allow: the pass merges now without it"
    mkdir -p "${words%/*}" 2>/dev/null
    printf 'gate=%s\ndate=%s\nwords=%s\n' "$gate" "$(date +%Y-%m-%d)" "$(printf '%s' "$3" | tr '\n' ' ')" > "$words"
    echo "tooling-merge: recorded: a tooling fix may merge while $gate is in flight, on the owner's words of $(date +%Y-%m-%d). The record ends when $gate ships; withdraw takes it back."
    exit 0 ;;
  withdraw)
    if [ -f "$words" ]; then rm -f "$words"; echo "tooling-merge: the record is withdrawn; a tooling fix waits for the handoff again."
    else echo "tooling-merge: nothing is recorded."; fi
    exit 0 ;;
  check) branch=${2:-} ;;
  merge) [ -n "${2:-}" ] || usage; message=$2; branch=${3:-} ;;
  *) usage ;;
esac
[ -n "$branch" ] || branch=$(sb_branch tooling-fix)
git show-ref -q --verify "refs/heads/$branch" || refuse "there is no branch $branch, so no pass is built and waiting to merge"

# A red run that is out, for this project or one that shares the checkout, and the tracked
# files the branch changes that the run would be filed as not having attacked: those
# red-guard.sh verify lists once they differ from the run's commit (the project's own, outside
# docs/ and its test paths). would_move ROOT prints them for the project at ROOT, nothing when
# no run of its is out.
would_move() (
  SB_AT=$1; sb_load_config || SB_CFG=
  cd "$1" 2>/dev/null || exit 0
  [ -f "$(sb_state_dir)/red-snapshot" ] || exit 0
  all=$(git -c core.quotePath=false diff --name-only --relative "HEAD...$branch" -- 2>/dev/null | grep -v '^docs/' | sed '/^$/d')
  if [ -n "$all" ] && [ "$(sb_count "$SB_CFG" red.test_paths)" -gt 0 ]; then
    tests=$(printf '%s\n' "$all" | sb_filter "$SB_CFG" red.test_paths)
    [ -z "$tests" ] || all=$(printf '%s\n' "$all" | grep -vxF -e "$tests")
  fi
  printf '%s' "$all"
)
# The checkout's top as this project's path reaches it, so each project is named the way its
# own scripts name it (the run's record is kept under that name).
below=$(git rev-parse --show-prefix); below=${below%/}
top=$SB_ROOT; [ -z "$below" ] || top=${SB_ROOT%"/$below"}
red=$( { printf '%s\n' "$SB_ROOT"; sb_projects "$top"; } | LC_ALL=C sort -u | while IFS= read -r _r; do
  _m=$(would_move "$_r"); [ -n "$_m" ] || continue
  printf '%s (cut from %s): %s; ' "$_r" "$(SB_ROOT=$_r; head -n 1 "$(sb_state_dir)/red-snapshot" | cut -c 1-7)" \
    "$(printf '%s\n' "$_m" | awk 'NR <= 5 { printf "%s%s", (NR > 1 ? ", " : ""), $0 } END { if (NR > 5) printf ", and %d more", NR - 5 }')"
done)
[ -z "$red" ] || refuse "a red run is out, and the branch $branch changes code it is attacking: ${red%; }. Nothing would void the run, but red-file.sh would file it as a partial run, which counts only together with the run after it, so the gate would pay for a second red run. The pass waits: merge once /serial-build:red has filed that run (only a run whose session died is dropped, with red-guard.sh abort)"

trailer=
if [ -z "$gate" ]; then
  why="no gate is active"
else
  if [ "$(recorded gate)" != "$gate" ]; then
    was=$(recorded gate) stale=
    [ -z "$was" ] || stale=" The owner's words recorded on $(recorded date) allowed a merge during $was, which is no longer the active gate."
    refuse "a gate is active ($gate), and its red lane attacked the check tooling as it stands, so the pass waits for the handoff: leave the branch and run /serial-build:tooling-fix again after it.$stale It merges during $gate only on the owner's recorded words. When they have said it may, record what they said: $this allow --said \"<the owner's words, verbatim>\""
  fi
  dirty=$(sb_changed_files)
  [ -z "$dirty" ] || refuse "$gate has uncommitted work in this checkout ($(printf '%s' "$dirty" | tr '\n' ' ' | sed 's/ $//')). A merge now would land in the middle of it, and undoing a merge whose proofs fail would lose it. Merge between the driver's steps, when the gate's work is committed and no session is building here"
  owned=$( { printf '%s\n' "$plan" docs/done.md
    LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$plan" | awk -F '\t' '
      $1 == "RUN" && $5 != "-" { print "docs/decisions/sources/" $5 ".md" }
      $1 == "FIND" && $4 != "-" { p = $4; sub(/@[^@]*$/, "", p); print p }
      $1 == "REPIN" && $3 != "-" { p = $3; sub(/@[^@]*$/, "", p); print p }'; } | LC_ALL=C sort -u)
  touched=$(git -c core.quotePath=false diff --name-only --relative "HEAD...$branch" -- 2>/dev/null | grep -xF -e "$owned" | tr '\n' ' ')
  [ -z "$touched" ] || refuse "the branch $branch changes what belongs to $gate (its plan, the done ledger, the red lane's filed output, or a test its red record pins): ${touched% }. A merge during a gate changes none of them: take those changes out of the branch, or merge after the handoff"
  why="the owner's words of $(recorded date) allow it while $gate is in flight (\"$(recorded words)\")"
  trailer="During-Gate: $gate. The owner said, $(recorded date): \"$(recorded words)\""
fi

if [ "$mode" = check ]; then
  echo "tooling-merge: $branch may merge now: $why."
  exit 0
fi
if ! git merge -q --no-ff "$branch" -m "$message" ${trailer:+-m "$trailer"} >/dev/null 2>&1; then
  git merge --abort >/dev/null 2>&1
  refuse "git could not merge $branch cleanly, and the attempt is undone; nothing is merged. Bring the branch up to the project's commit in its own worktree, have the change reviewed again, and run this again"
fi
echo "tooling-merge: $branch is merged at $(git rev-parse --short HEAD): $why."
[ -z "$gate" ] || echo "tooling-merge: files outside docs/ may have moved under $gate: its red verdict is computed again on the merged tree, and what was verified on the commit before is stale: its demo marks, when set, until /serial-build:demo-brief verifies this code, and a recorded pass of its proofs (run-proofs.sh --plan), which ship-gate.sh then runs again. sh \"$SB_PLUGIN/scripts/next-step.sh\" names the step."
exit 0

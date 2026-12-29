#!/bin/sh
# Whether the active gate may hand off, as far as the red lane goes. A gate with
# no credible red run, or with a red finding that is not fixed, does not ship.
# Open or resolved is computed, never declared.
#
# Reads the "## Red" section of docs/plan.md (see red-record.awk for the rows):
#
#   Red run: <date>, <N> attempts, <F> findings. Source: `<raw output's slug>`.
#     (then, as red-file.sh writes them: "Delta run." or "Partial run.", the lanes
#     skipped, "Cut from `<commit>`." naming the commit the run is a verdict on,
#     "Code moved while it ran: ..." when the project's code differed from that
#     commit at filing, which makes it a partial run, "Elsewhere due." for a run with
#     findings, and its cost)
#
#   - red-<slug>: <what breaks>. Test: `<path>@<git blob>`. Reproduce: `<command>`.
#     (a finding may wrap onto indented lines)
#
#   Attempts that found nothing:
#   - <attack>: <what ran, what happened>
#
#   (a run line marked "Short run." is the one run of a gate in the short lane, briefed on only
#   what the gate added; it stops counting as the last word once the plan leaves that lane)
#
#   Demoted red-<slug>: "<the owner's words>"            (written only by ship-gate.sh --demote)
#   Re-pinned red-<slug>: Test: `<path>@<blob>`. ...     (written only by red-repin.sh)
#
# A run is credible when: N >= 1; it lists its fruitless attempts; those plus its
# findings add up to at least N; it has exactly F findings; and its raw output is
# filed under docs/decisions/sources/<slug>.md. At least one run must declare at
# least as many attempts as the plan's "Tried to break" list has bullets; a run
# marked "Partial run." counts together with the run after it. Once a run names
# the listed attacks it carried out ([T3], as red-brief.sh numbers them), the
# record counts by attack instead: every one must be named by a finding or an
# attempt of the last run, with a partial run before it and the top-up runs
# ("Top-up run.", only the attacks left) after (lib.sh sb_red_uncovered).
# --uncovered prints the attacks not covered yet, for red-brief.sh --top-up.
#
# A finding is resolved only when all hold: its test file exists with the content
# recorded (the latest re-pin's blob, else the finding's: the pin, which holds
# until the gate ships and no longer, see red-pins.sh); and its Reproduce command
# passes, here or in CI (below). Demote and re-pin lines count only when introduced by a commit their
# script made. History is searched for those only since the current docs/plan.md
# was added, so a red slug reused from an earlier gate does not collide. A later
# commit that edits a run's line or a finding's is not caught here: git history
# and the pull request's diff show it.
#
# Taken from CI. Under "proofs": {"source": "ci", "ci_tests": [...]} a finding whose test is as
# recorded is not run again when the CI has just run it: its command only runs that file as the
# suite does (lib.sh, sb_suite_runs) and proofs.local does not name it; the test is committed as
# recorded; no tracked file in the checkout is changed, and no new file lies under the test paths;
# every check on the head commit itself is green; and every proofs.ci_tests entry whose "paths" hold
# the test, at least one, names a job and step that ended in success on that commit (sb_ci_suite).
# Anything short of that, or not known, and the command runs here as always, saying why.
#
# Exit 1 when the record is not credible or any finding is open; 0 otherwise. With
# every finding resolved it also names, as "ELSEWHERE" lines, each kind that
# ship-gate.sh will refuse for want of its Elsewhere line (lib.sh, sb_elsewhere_missing).
#
# The verdict is remembered for the exact tree it was computed on (the commit, the
# plan, and every uncommitted file's content), so asking again on an unchanged tree
# answers at once instead of re-running every reproduce command. --fresh ignores
# what is remembered; ship-gate.sh always passes it, since a remembered verdict is
# a file in the temp folder and the ship must not rest on one. A change outside
# git's view (an ignored dependency folder) needs --fresh to be seen.
# --record checks only that the record is well formed, on the uncommitted plan,
# so a drafted Red run can be fixed before it is committed.
# Usage: red-status.sh [--fresh | --record | --uncovered] [project root, default: the working directory]
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
fresh= record= uncov=
case "${1:-}" in --fresh) fresh=1; shift ;; --record) record=1; fresh=1; shift ;; --uncovered) uncov=1; fresh=1; shift ;; esac
root=${1:-$(sb_project_root)}
cd "$root" || exit 1
SB_ROOT=$(pwd)
# The ledger, by lib.sh: the plan (its top block), where its red record is written, and the view
# the whole plan is read from.
plan=$(sb_plan_file) plan_red=$(sb_red_file) planv=$(sb_plan_view)
TAB=$(printf '\t')

if [ -z "$fresh" ] && [ -f "$plan" ] && git rev-parse -q --verify HEAD >/dev/null 2>&1; then
  SB_ROOT=$(pwd)
  changed=$(sb_changed_files)
  memo="$(sb_state_dir)/red-status-$( { git rev-parse HEAD; cksum < "$planv"; printf '%s\n' "$changed"
    printf '%s\n' "$changed" | sed '/^$/d' | tr '\n' '\0' | xargs -0 cksum 2>/dev/null; } | sb_hash)"
  if [ -f "$memo" ]; then
    echo "red-status: the tree is unchanged since this verdict was computed, so it is not re-run (--fresh re-runs it)."
    tail -n +2 "$memo"
    exit "$(head -n 1 "$memo")"
  fi
  out=$(sh "$0" --fresh "$root"); code=$?
  { printf '%s\n' "$code"; printf '%s\n' "$out"; } > "$memo"
  printf '%s\n' "$out"
  exit "$code"
fi

[ -f "$plan" ] || { echo "red-status: no $plan, so no active gate to check"; exit 1; }
gate=$(sb_active_gate)
records=$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$planv")
rows() { printf '%s\n' "$records" | awk -F '\t' -v k="$1" '$1 == k'; }
# --uncovered: the listed attacks no run has covered yet, "<n><TAB><text>" each, for a top-up run.
if [ -n "$uncov" ]; then printf '%s\n' "$records" | sb_red_uncovered; exit 0; fi

problems=
tried=$(rows TRIED | cut -f 2)
runs=$(rows RUN | grep -c .)
# A run a threshold spared (red-skip.sh, "Red skipped:" lines) counts only while its reason still
# holds, so each is checked again here; one above a later run is spent and not read.
skips=$(rows SKIP | awk -F '\t' -v r="$runs" '$2 == r')
skipcheck() { _sw=$(sh "$SB_SCRIPTS/red-skip.sh" "$1" 2>&1); _sc=$?; _sw=$(printf '%s\n' "$_sw" | sed 's/^red-skip: //; s/^applies: //'); return "$_sc"; }
if [ "$runs" -eq 0 ]; then
  if printf '%s\n' "$skips" | grep -q '	Red skipped: no product change since '; then
    if ! skipcheck no-change; then
      echo "red-status: $gate: its red run was skipped as having no product change, and that no longer holds: $_sw. Run /serial-build:red before handing off."
      exit 1
    fi
    if [ -z "$record" ] && ! sb_plan_at HEAD 2>/dev/null | grep -q '^Red skipped: no product change since '; then
      echo "red-status: $gate: the skip in $plan_red is not committed; it counts once committed (red-skip.sh --write commits it)."
      exit 1
    fi
    echo "red-status: $gate: no red run, and none is due: ${_sw#Red skipped: } Clear to hand off."
    exit 0
  fi
  echo "red-status: $gate has no red run recorded in $plan_red; run /serial-build:red before handing off"
  exit 1
fi
# The record as counted: a clean last run whose skip holds counts as a whole run, even where code
# moving while it ran filed it as a partial run.
counted=$records
if printf '%s\n' "$skips" | grep -q '	Red skipped: the last run, cut from '; then
  if skipcheck clean-run; then
    counted=$(printf '%s\n' "$records" | awk -F '\t' -v r="$runs" 'BEGIN { OFS = "\t" } $1 == "RUN" && $2 == r { sub(/ Partial run\./, "", $9) } { print }')
  else
    problems="${problems}the last run's skip (no further run after a clean one) no longer holds: $_sw
"
  fi
fi
if printf '%s\n' "$skips" | grep -q '	Red skipped: no delta run, ' && ! skipcheck delta; then
  problems="${problems}the delta run after the last run's fixes was skipped, and that no longer holds: $_sw
"
fi
if printf '%s\n' "$skips" | grep -q '	Red skipped: each kind the run cut from ' && ! skipcheck class-fix; then
  problems="${problems}the delta run after the last run's fixes was skipped as a fix across the repository, and that no longer holds: $_sw
"
fi
crows() { printf '%s\n' "$counted" | awk -F '\t' -v k="$1" '$1 == k'; }
most=0 prev=0
while IFS="$TAB" read -r kind r n d src has att found runline; do
  [ "$kind" = RUN ] || continue
  [ "$n" = - ] && n=0
  [ "$src" = - ] && src=
  # A partial run (finished slices only, while the builder waited) never meets
  # the list alone, since it lists what was not yet built as attempts; it and the
  # run after it cover the list together.
  case "$runline" in
    *" Partial run."*) prev=$n ;;
    *) [ "$n" -gt "$most" ] && most=$n
       [ "$prev" -gt 0 ] && [ $((prev + n)) -gt "$most" ] && most=$((prev + n))
       prev=0 ;;
  esac
  [ "$n" -ge 1 ] || problems="${problems}run $r declares no attempts; a red run with nothing tried is not a red run
"
  [ "$has" = 1 ] || problems="${problems}run $r has no \"Attempts that found nothing:\" list
"
  [ $((att + found)) -ge "$n" ] || problems="${problems}run $r declares $n attempts but lists only $att fruitless attempts and $found findings
"
  [ "$d" = "$found" ] || problems="${problems}run $r declares $d findings but lists $found
"
  if [ -z "$src" ]; then
    problems="${problems}run $r names no Source: the red-breaker agent's raw output, filed under the decision sources
"
  elif [ ! -f "docs/decisions/sources/$src.md" ]; then
    problems="${problems}run $r cites Source: \`$src\`, but docs/decisions/sources/$src.md does not exist
"
  fi
done <<EOF
$(crows RUN)
EOF
# A short-lane run attacked only what the gate added. Once the gate has left the short lane
# (next-step.sh promoted it: its diff touched what takes the full loop), that run no longer
# stands for the red lane: a run of the full lane must follow it.
if [ "$(sb_lane < "$plan")" != short ] && rows RUN | tail -n 1 | grep -q ' Short run\.'; then
  problems="${problems}the last red run was a short-lane run, on only the files the gate added, and the gate is no longer in the short lane ($(sb_lane_words < "$plan")); the full red lane has not run on it
"
fi
uncovered=$(printf '%s\n' "$counted" | sb_red_uncovered)
if [ -z "$(rows COVER)" ]; then
  [ "$most" -ge "${tried:-0}" ] || problems="${problems}no run (or partial run with the run after it) declares at least the $tried attempts on the plan's Tried to break list (the most is $most)
"
elif [ -n "$uncovered" ]; then
  problems="${problems}$(printf '%s\n' "$uncovered" | grep -c .) of the $tried attacks on the plan's Tried to break list are named by no finding or attempt ([T<n>]) of the last run, with a partial run before it and top-up runs after: $(printf '%s\n' "$uncovered" | awk -F '\t' '{ printf "%sT%s", (NR > 1 ? ", " : ""), $1 }'); a top-up run (/serial-build:red --top-up) attempts only those
"
fi
[ -n "$(rows ORPHAN)" ] && problems="${problems}a red finding sits above the first \"Red run:\" line
"
if [ -n "$problems" ]; then
  printf 'red-status: the red record for %s is not credible, so it does not hand off:\n%s' "$gate" "$(printf '%s' "$problems" | sed 's/^/  /')"
  echo
  exit 1
fi
if [ -n "$record" ]; then
  echo "red-status: the red record for $gate is well formed; commit it."
  exit 0
fi

# History since the current plan was added: the commits that may have recorded
# its findings, oldest first.
since=
if git rev-parse -q --verify HEAD >/dev/null 2>&1; then
  since=$(sb_plan_added)
fi
# first_commit STRING: the oldest commit since the plan was added whose change
# to the plan adds STRING; empty when none (not yet committed).
first_commit() {
  [ -n "$since" ] || return 0
  git log --reverse --format=%H -S"$1" -- $(sb_plan_paths) 2>/dev/null | while IFS= read -r c; do
    if git merge-base --is-ancestor "$since" "$c" 2>/dev/null; then printf '%s\n' "$c"; break; fi
  done
}
# made_by LINE SUBJECT: the commit that added LINE says SUBJECT. A re-pin commit
# may name several findings ("serial-build: re-pin red-a red-b"); SUBJECT names one.
made_by() {
  _c=$(first_commit "$1")
  [ -n "$_c" ] || return 1
  _s=$(git log -1 --format=%s "$_c")
  [ "$_s" = "$2" ] && return 0
  case "$2" in "serial-build: re-pin "*) ;; *) return 1 ;; esac
  case "$_s" in "serial-build: re-pin "*) ;; *) return 1 ;; esac
  case " ${_s#serial-build: re-pin } " in *" ${2#serial-build: re-pin } "*) return 0 ;; esac
  return 1
}

out=$(mktemp "${TMPDIR:-/tmp}/sb-red.XXXXXX") || exit 1
old=$(mktemp "${TMPDIR:-/tmp}/sb-red-old.XXXXXX") || exit 1
trap 'rm -f "$out" "$old"' EXIT

# The record counts only as committed: an uncommitted edit could say anything.
if [ -n "$since" ]; then
  sb_plan_at HEAD > "$old" || : > "$old"
  if [ "$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$old")" != "$records" ]; then
    echo "red-status: $gate: the red record in $plan_red has uncommitted changes; it counts once committed (the /serial-build:red skill and the scripts that change it commit it)."
    exit 1
  fi
elif git rev-parse -q --verify HEAD >/dev/null 2>&1; then
  echo "red-status: $gate: $plan has never been committed; its red record counts once committed."
  exit 1
fi
# ci_took PATH BLOB COMMAND: the CI ran this finding's test on the head commit (see the top), with
# ci_by, the jobs; else status 1 and ci_why. The CI is asked once, for the first finding that needs it.
psource= ci_asked= ci_rows= ci_no= ci_why=
sb_load_config && psource=$(sb_get "$SB_CFG" proofs.source 2>/dev/null)
ci_took() {
  ci_by= ci_why=
  [ "$(sb_count "$SB_CFG" proofs.ci_tests)" -gt 0 ] || { ci_why="the config has no proofs.ci_tests to say which CI job runs it"; return 1; }
  sb_suite_runs "$3" "$1" || { ci_why="its command is not red.test_command on its own test file"; return 1; }
  ! sb_ci_local "$3" || { ci_why="proofs.local names it"; return 1; }
  [ "$(git rev-parse -q --verify "HEAD:./$1" 2>/dev/null)" = "$2" ] || { ci_why="the test is not committed as recorded"; return 1; }
  _es=$(_k=0; _n=$(sb_count "$SB_CFG" proofs.ci_tests); while [ "$_k" -lt "$_n" ]; do
    [ "$(sb_count "$SB_CFG" "proofs.ci_tests.$_k.paths")" -gt 0 ] && sb_match_any "$1" "$SB_CFG" "proofs.ci_tests.$_k.paths" && echo "$_k"
    _k=$((_k + 1)); done)
  [ -n "$_es" ] || { ci_why="no proofs.ci_tests entry covers it"; return 1; }
  if [ -z "$ci_asked" ]; then
    ci_asked=1
    if ! _st=$(git -C "$(git rev-parse --show-toplevel)" status --porcelain --untracked-files=no 2>/dev/null) || [ -n "$_st" ]; then
      ci_no="tracked files differ from the commit the CI tested"
    elif [ -n "$(sb_changed_files | sb_filter "$SB_CFG" red.test_paths)" ]; then
      ci_no="new files under the test paths are not in the commit the CI tested"
    else
      ci_rows=$(sb_ci_suite "$(git rev-parse HEAD)") || ci_no=${ci_rows:-the CI could not be read}
    fi
  fi
  [ -z "$ci_no" ] || { ci_why=$ci_no; return 1; }
  for _e in $_es; do
    _r=$(printf '%s\n' "$ci_rows" | awk -F '\t' -v e="$_e" '$1 == e { print $2 "\t" $3 }')
    case "$_r" in ran"$TAB"*) ci_by="$ci_by${ci_by:+; }${_r#*"$TAB"}" ;; *) ci_why=${_r#*"$TAB"}; ci_why=${ci_why:-the CI could not be read}; return 1 ;; esac
  done
}
open=0 total=0 demoted=0 from_ci=0
for slug in $(rows FIND | cut -f 3 | awk '!seen[$0]++'); do
  total=$((total + 1))
  demote=$(rows DEMOTE | awk -F '\t' -v s="$slug" '$2 == s { l = $3 } END { print l }')
  if [ -n "$demote" ]; then
    if made_by "$demote" "serial-build: demote $slug"; then
      echo "DEMOTED   $slug: ${demote#*: }"
      demoted=$((demoted + 1))
      continue
    fi
    echo "OPEN      $slug: its Demoted line was not recorded by ship-gate.sh --demote, so it does not count"
    open=$((open + 1))
    continue
  fi
  why=
  last=$(rows FIND | awk -F '\t' -v s="$slug" '$3 == s { t = $4; c = $5 } END { print t "\t" c }')
  test=${last%%"$TAB"*} cmd=${last#*"$TAB"}
  repin=$(rows REPIN | awk -F '\t' -v s="$slug" '$2 == s { t = $3; l = $4 } END { if (l != "") print t "\t" l }')
  if [ -n "$repin" ]; then
    if made_by "${repin#*"$TAB"}" "serial-build: re-pin $slug"; then
      test=${repin%%"$TAB"*}
    else
      why="its Re-pinned line was not recorded by red-repin.sh, so it does not count"
    fi
  fi
  [ "$test" = - ] && test=
  [ "$cmd" = - ] && cmd=
  path=${test%@*} blob=${test##*@}
  if [ -n "$why" ]; then :
  elif [ -z "$test" ] || [ "$path" = "$test" ] || [ -z "$blob" ]; then
    why="no Test: \`path@blob\` recorded, so nothing shows the test is the one the red lane wrote"
  elif [ ! -f "$path" ]; then
    why="its test $path is gone; deleting a red test does not fix the bug"
  elif [ "$(git hash-object "$path" 2>/dev/null)" != "$blob" ]; then
    why="its test $path changed since it was recorded, and it is pinned until the gate ships; fix the code, not the test (a test that must change is re-pinned with red-repin.sh)"
  elif [ -z "$cmd" ]; then
    why="no Reproduce: \`command\`, so nothing can show it fixed"
  fi
  if [ -n "$why" ]; then
    echo "OPEN      $slug: $why"
    open=$((open + 1))
  elif [ "$psource" = ci ] && ci_took "$path" "$blob" "$cmd"; then
    echo "RESOLVED  $slug: taken from CI, not run here: the recorded test passed on $(git rev-parse --short=12 HEAD) ($ci_by)"
    from_ci=$((from_ci + 1))
  elif (sh -c "$cmd") > "$out" 2>&1; then
    echo "RESOLVED  $slug: \`$cmd\` passes on the recorded test$([ "$psource" != ci ] || echo " (run here: $ci_why)")"
  else
    echo "OPEN      $slug: \`$cmd\` still fails:"
    tail -n 5 "$out" | sed 's/^/            /'
    open=$((open + 1))
  fi
done

if [ "$open" -gt 0 ]; then
  echo "red-status: $gate: $open of $total red findings are open. It does not hand off until each is fixed."
  exit 1
fi
sb_elsewhere_missing "$planv" | while IFS="$TAB" read -r kind slugs; do
  echo "ELSEWHERE $kind ($slugs): no commit says where else in the repository this was looked for; the gate does not ship without that line"
done
if [ "$total" -eq 0 ]; then
  echo "red-status: $gate: $runs credible red run(s), no findings. Clear to hand off."
else
  echo "red-status: $gate: $((total - demoted)) of $total red findings resolved, $demoted demoted by the owner$([ "$psource" != ci ] || echo " ($from_ci taken from CI, $((total - demoted - from_ci)) run here)"). Clear to hand off."
fi
exit 0

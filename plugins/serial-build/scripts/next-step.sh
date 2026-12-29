#!/bin/sh
# What is next for this project, and whether the product owner is needed for it,
# read from the ledger so no session has to work it out from prose. The driver
# (advance.sh) asks this before every step; a person or a skill can ask it too.
#
#   next-step.sh [project root]
#     Prints the step as "field: value" lines:
#       gate:  the gate the step is for, or "-"
#       step:  scope | intake | draft | gate | ask | blocked | build | commit |
#              red | red-commit | red-stop | demo-brief |
#              agent-demo | agent-demo-failed | owner-task | demo | approve |
#              proof-missing | unread | accept | stage-demo | tooling-fix | wait |
#              waits | none
#       owner: yes when only the product owner can take the step, else no
#       why:   the state that makes this the step, in one line
#       run:   the command or instruction that takes it
#       ask:   what to ask the owner (only when owner is yes)
#       accepted: for the step accept, the words ship-gate.sh records as accepting
#       owed:  a finished stage whose demo the owner still owes (one line each; it
#              holds no gate, so it rides beside whatever the step is)
#
# Two kinds of gate, by the "Demo by:" line of the plan the owner approved:
#   - "Demo by: owner", or no line: once the red lane is clear the demo brief is
#     refreshed (demo-brief), the demo-runner agent runs its mechanical steps
#     (agent-demo), and the owner runs the rest and says the acceptance sentence
#     (demo). Nothing here changed for these gates.
#   - "Demo by: agent": there is no demo brief to refresh and no demo-runner run.
#     The plan's Proof block carries the live commands, the ones that show the
#     gate working on the running product. Once the red lane is clear and the
#     work committed, the step is accept, with no owner: the gate ships when
#     every command in the Proof block passes, which ship-gate.sh decides (it
#     runs them, or takes run-proofs.sh --plan's pass of them on the same
#     commit). The owner agreed to this by approving the plan, so no standing
#     order is needed for it. A plan of this kind with no command in its Proof
#     block has nothing to be accepted on (proof-missing, the owner's).
#   - "Lane: short": the short lane, for a gate that only adds along lines the
#     project has drawn ("short_lane" in the config). A script decides it, never a
#     session: short-lane.sh, first on the plan's list of files (the line the
#     owner approves), then here on what the gate's commits changed, before the
#     red lane and again before every acceptance. While the diff is short the red
#     lane is one run on what the gate added (run: /serial-build:red --short) and
#     there is no demo, whatever "Demo by:" says: red clear, the step is accept,
#     as above. When the diff is no longer short, this script rewrites the line
#     to "Lane: full (promoted at <commit>: <why>)", commits it alone as
#     "serial-build: lane promoted", and the gate takes the full red lane (the
#     short run no longer clears red-status.sh) and the owner's demo. Nothing
#     writes a gate into the short lane after approval; no line means full.
#
# A standing order ("build until <gate>", which the owner gives the driver with
# advance.sh --until) turns one more owner step into an ownerless one while its
# gate has not shipped: approving a reviewed plan draft that raises no question
# for the owner, or whose every question for the owner carries a recommendation
# and none is marked "Owner only" (step approve; lib.sh sb_plan_questions reads
# them, and advance.sh records each one taken); a draft that says "Demo by:
# agent" only when the order brief the owner confirmed says so for that gate and
# its Proof block holds a command; a draft that says "Lane: short" whenever
# short-lane.sh reads its list of files as short, listed in the brief or not,
# since the owner's approval of the short lane covers the class. Under such an
# order, a gate the brief lists, or one in the short lane,
# is accepted with words naming the order, which is what lets it ship past a
# build's change to the docs that the owner has not read yet (ship-gate.sh lists
# them in the done entry); with no such order that change stops the accept for
# them (unread). Every other owner step still stops: a parked question, a
# blocking open question, a draft that raises one with no recommendation or
# marked "Owner only", a red-lane choice, a failed agent demo, a demo that needs
# the owner's judgement.
#
# The project's setting "autonomy" (lib.sh sb_auto_plans, sb_auto_demos) is the owner's same
# choice made once for every gate, with no order and no brief. "plans": "reviewed" approves a
# reviewed draft by the rule above (step approve). "demos": "agent" lets a draft that says
# "Demo by: agent" be approved for any gate, and accepts such a gate on its proofs with words
# naming the setting, past a build's change to the docs the owner has not read (listed in the
# done entry), as an order does for a gate its brief lists. Every other owner step still stops,
# and a change that stops everything (a hard hold) still does.
#
# A new file that is not committed never needs the owner: it goes to the commit
# step, whose session commits it when it is the gate's work, and the driver
# leaves the rest untracked by rule (advance.sh), after which it no longer counts.
#
# One owner demo per stage. When the last gate of a roadmap stage has shipped
# (ship-gate.sh marks it in the done entry), the owner owes one demo of the
# whole stage on the running product. It holds nothing: a gate in flight goes
# on, so does every step that needs no owner (writing out and drafting the next
# gate, a tooling fix), and so does a standing order, each step carrying an
# "owed:" line. It becomes the step (stage-demo, the owner's) only where the
# owner is needed anyway, at a plan to approve, or where nothing is left to run,
# and only with no standing order: /serial-build:demo-brief writes the stage's
# brief from its shipped gates, the owner runs it and says whether the stage's
# Goal is true, and ship-gate.sh --stage-demo records that as the stage's entry
# in docs/done.md. /serial-build:gate plans the next gate whether or not the
# demo has been run.
#
# Several gates in flight ("lanes" in the config; without it nothing here applies,
# and the next gate is the roadmap's first whatever it depends on). A gate starts
# only when every gate its "Depends on:" paragraph names has shipped (lib.sh
# sb_gate_deps reads the paragraph strictly: its first sentence, parentheses
# dropped). A gate in flight does not count as shipped: its work is not accepted
# and may still change under its own red lane. Until then the step is waits (no
# owner, nothing to run), at the two points where a gate starts: approving its
# plan, and building an approved one. Writing the gate out and drafting its plan
# ahead need nothing built, so they go on.
# Which gate a checkout works on is said with SB_GATE=<gate>: one of the gates in
# flight here, or (a lane, lane.sh) a pending gate with no plan in this checkout
# yet, written out or one line of a Later list, wherever it stands in the roadmap.
# Every step is then that gate's: it is written out, drafted, approved, built,
# attacked and shipped here, and once it has shipped nothing is left to run
# (step none). The commands that plan it name it (/serial-build:gate <gate>).
#     Exit 0: a step that needs no owner. 2: the owner is needed. 3: nothing to
#     run now. 1: this is not a serial-build project.
#
#   next-step.sh owed
#     Prints one line for each finished stage whose demo the owner owes, and
#     nothing when none is; the driver ends its last line with it.
#
#   next-step.sh park "<the question, its options, and what happens on each>"
#     Records a question only the owner can answer as an "Ask first:" line at the
#     top of docs/plan.md and commits it, so an unattended build stops on it
#     instead of guessing. The step then reads "ask" until it is answered.
#
#   next-step.sh answer "<the owner's words, verbatim>"
#     Turns the first "Ask first:" line into an "Answered:" line carrying their
#     words, and commits it as "serial-build: owner answered". Their answer is
#     their act; pass what they said, never a paraphrase.
#
#   next-step.sh mark-brief
#     Records under "## Demo brief" in docs/plan.md that the brief was refreshed
#     on the current commit, after the red lane cleared. The brief counts as
#     fresh until a file outside docs/ changes or appears. /serial-build:demo-brief
#     runs this at the end of its refresh. Refused for a plan that says
#     "Demo by: agent", which has no brief to refresh.
#
#   next-step.sh mark-agent-demo passed|failed
#     Records under "## Agent demo" in docs/plan.md that the demo-runner agent ran
#     the brief's mechanical steps on the current commit, and how that ended. It
#     refuses unless the brief is marked fresh on this code. Like the brief's
#     mark, it counts until a file outside docs/ changes or appears. Refused for
#     a plan that says "Demo by: agent", which the demo-runner does not run.
#
#   next-step.sh drift
#     What changed in the code since the demo was verified: the commits the demo
#     brief was refreshed on and the demo-runner agent ran on, and every file outside
#     docs/ changed since (committed or not). Exit 0: nothing changed, the marks hold.
#     1: something changed, or the demo was never verified on this gate; it says which,
#     so a fix made during the owner's demo is re-verified rather than refused.
#
#   next-step.sh spend <dollars> "<what>" [--per-day]
#   next-step.sh spend --stopped "<what>"
#   next-step.sh spend --list
#     Records third-party spend a session is about to make: money a third party bills, such as
#     infrastructure and services (a Railway service, a database, a hosted service, a domain) and
#     paid APIs. Claude Code sessions are never recorded: on the owner's Claude login they bill
#     nothing. Estimated before it is created, per day when it bills on a schedule;
#     --stopped records that a recurring one was torn down. The driver counts the record against
#     a standing order's budget, a recurring line for every day it runs. It refuses (exit 1) a spend
#     that would pass the budget: the order's when one stands, else standing.spend_usd for one
#     item; then the session parks the question for the owner instead. --list prints the record.
#
# A plan's top block may say "Demo by: agent" (the owner approved, with the plan,
# that the gate needs no judgement of theirs and is accepted on its proofs, with
# no demo) or "Demo by: owner" (the default: the agent runs only the mechanical
# steps, and the owner runs the ones that need their judgement).
#
# Only the plan's top block, before its first "## " section, holds its tasks and
# its parked questions: a checklist or a sentence in the demo brief is neither.
# Run from the project root.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
mode=step
case "${1:-}" in park|answer|mark-brief|mark-agent-demo|spend|drift|owed) mode=$1; shift ;; esac
if [ "$mode" = step ]; then root=${1:-$(sb_project_root)}; else root=$(sb_project_root); fi
cd "$root" || exit 1
SB_ROOT=$(pwd)
# Several gates in flight (the files layout) and no SB_GATE naming one of them: the commands that
# write one gate's plan (park, answer, mark-brief, mark-agent-demo, drift) would name no plan.
# answer takes the one gate whose plan holds a parked question when only one does; otherwise each
# says which gates are in flight and how to name one, rather than that "docs/plan/<gate>.md" has
# no question.
case "$mode" in park|answer|mark-brief|mark-agent-demo|drift)
  if sb_files_layout && { sb_active_gate >/dev/null; [ $? -eq 2 ]; }; then
    _inflight=$(sb_plans)
    _asked=
    [ "$mode" != answer ] || _asked=$(printf '%s\n' "$_inflight" | while IFS= read -r _g; do
      [ -n "$_g" ] || continue
      awk '/^## / { exit } { s = tolower($0); gsub(/^[ \t*]+/, "", s); if (s ~ /^ask first([:*]|$)/) { f = 1; exit } } END { exit !f }' "$(sb_plan_file "$_g")" 2>/dev/null && printf '%s\n' "$_g"
    done)
    if [ -n "$_asked" ] && [ "$(printf '%s\n' "$_asked" | grep -c .)" -eq 1 ]; then
      SB_GATE=$_asked; export SB_GATE
      printf 'next-step: %s is the only gate in flight with a parked question, so the answer is %s'"'"'s\n' "$SB_GATE" "$SB_GATE"
    else
      _which="$(printf '%s\n' "${_asked:-$_inflight}" | sed '/^$/d' | tr '\n' ' ' | sed 's/ $//; s/ /, /g')"
      _how="SB_GATE=<gate> sh \"$SB_PLUGIN/scripts/next-step.sh\" $mode"
      if [ -n "${SB_GATE:-}" ]; then
        printf 'next-step: SB_GATE names %s, which is not in flight here (no %s); the gates in flight are: %s. Name one: %s\n' "$SB_GATE" "$(sb_plan_file "$SB_GATE")" "$_which" "$_how" >&2
      elif [ -n "$_asked" ]; then
        printf 'next-step: several gates in flight have a parked question (%s), so say whose answer this is: %s\n' "$_which" "$_how" >&2
      elif [ "$mode" = answer ]; then
        printf 'next-step: no gate in flight has a parked question (an "Ask first:" line) to answer; the gates in flight are: %s\n' "$_which" >&2
      else
        printf 'next-step: several gates are in flight (%s), so say which one: %s\n' "$_which" "$_how" >&2
      fi
      exit 1
    fi
  fi ;;
esac
# The ledger, by lib.sh: the files written, and the views read (the whole plan, the roadmap, the
# open questions).
plan=$(sb_plan_file) plan_demo=$(sb_demo_file) planv=$(sb_plan_view)
roadmap=$(sb_roadmap_file) roadmapv=$(sb_roadmap_view) openv=$(sb_open_view)
refuse() { printf 'next-step: %s\n' "$1" >&2; exit 1; }
in_git() { git rev-parse -q --verify HEAD >/dev/null 2>&1; }
# commit_plan MESSAGE: commits the plan alone, where there is a history to commit to.
commit_plan() {
  in_git || return 0
  git add -- "$plan" && git commit -q -m "$1" -- "$plan" || refuse "$plan is changed but could not be committed; commit it yourself"
}
# The plan's top block. ASKED is an awk test for a parked question's line, read
# loosely: "Ask first", "ask first:", "**Ask first:**", or indented.
top() { awk '/^## / { exit } { print }' "$plan"; }
ASKED='function asked(s) { s = tolower(s); gsub(/^[ \t*]+/, "", s); return s ~ /^ask first([:*]|$)/ }'

# owed_line STAGE: what the owner owes for a finished stage, in one line.
owed_line() { printf 'the owner'"'"'s demo of the stage %s, whose last gate has shipped (/serial-build:demo-brief stage %s writes its brief; it holds no gate)' "$1" "$1"; }
if [ "$mode" = owed ]; then
  sb_stages_owed | while IFS= read -r _st; do printf 'Owed: %s.\n' "$(owed_line "$_st")"; done
  exit 0
fi
# no_demo WHAT: refuses a demo mark on a plan that says Demo by: agent.
no_demo() {
  [ -f "$plan" ] || return 0
  [ "$(sb_lane < "$plan")" != short ] || refuse "$plan puts the gate in the short lane, so there is no $1: such a gate has no demo and is accepted on its proofs once the red lane is clear (next-step.sh names the step)."
  [ "$(sb_demo_by < "$plan")" = agent ] || return 0
  sb_demos_run && return 0
  refuse "$plan says Demo by: agent, so there is no $1: such a gate is accepted on its proofs once the red lane is clear (next-step.sh names the step). A demo is the owner's call, made by changing that line."
}

if [ "$mode" = drift ]; then
  [ -f "$plan" ] || refuse "no $plan, so no gate in flight"
  in_git || refuse "not a git repository, so there is no commit to compare with"
  b=$(sed -n 's/^Refreshed: red clear at \([0-9a-f]\{7,40\}\)\.$/\1/p' "$planv" | tail -n 1)
  a=$(sed -n 's/^Agent demo ran at \([0-9a-f]\{7,40\}\): .*/\1/p' "$planv" | tail -n 1)
  printf 'brief refreshed at: %s\nagent demo ran at: %s\n' "${b:-never}" "${a:-never}"
  base=${a:-$b}
  if [ -z "$base" ] || ! git cat-file -e "$base^{commit}" 2>/dev/null; then
    echo "drift: unverified (the demo brief was never marked on this gate's code; /serial-build:demo-brief verifies it)"; exit 1
  fi
  changed=$( { git diff --name-only "$base" -- . ':(exclude)docs'; code_changes; } 2>/dev/null | sort -u | sed '/^$/d')
  if [ -z "$changed" ]; then echo "drift: none"; exit 0; fi
  printf 'drift: %s file(s) outside docs/ changed since the demo was verified at %s:\n' "$(printf '%s\n' "$changed" | grep -c .)" "$base"
  printf '%s\n' "$changed" | sed 's/^/  /'
  git diff --stat "$base" -- . ':(exclude)docs' 2>/dev/null | tail -n 1 | sed 's/^ */  (/; s/$/, committed)/'
  exit 1
fi
if [ "$mode" = spend ]; then
  sf=$(sb_spend_file); mkdir -p "${sf%/*}" 2>/dev/null
  TAB=$(printf '\t')
  case "${1:-}" in
    --list)
      [ -s "$sf" ] && awk -F '\t' '{ printf "%s  %-8s $%s  %s\n", $2, $4, $3, $5 }' "$sf" || echo "next-step: nothing recorded."
      printf 'Recorded spend in total: $%s.\n' "$(sb_spend_total)"
      run=$(sb_spend_running); [ -n "$run" ] && printf 'Still billing:\n%s\n' "$run"
      exit 0 ;;
    --stopped)
      [ -n "${2:-}" ] || refuse 'usage: next-step.sh spend --stopped "<what>"'
      what=$(printf '%s' "$2" | tr '\t\n' '  ')
      sb_spend_running | grep -q "^$what (" 2>/dev/null || grep -qF "$TAB$what" "$sf" 2>/dev/null || refuse "nothing recurring is recorded as \"$what\"; --list shows the record"
      printf '%s\t%s\t0\tstopped\t%s\n' "$(date +%s)" "$(sb_today)" "$what" >> "$sf"
      echo "next-step: $what is recorded as torn down; it no longer counts against the budget."
      exit 0 ;;
  esac
  amt=${1:-} what=${2:-} kind=once
  [ "${3:-}" = --per-day ] && kind=per-day
  case "$amt" in ''|*[!0-9.]*|.|*.*.*) refuse 'usage: next-step.sh spend <dollars> "<what>" [--per-day] | --stopped "<what>" | --list' ;; esac
  [ -n "$what" ] || refuse 'usage: next-step.sh spend <dollars> "<what>" [--per-day]: say what it is'
  what=$(printf '%s' "$what" | tr '\t\n' '  ')
  # The budget it must fit: what is left of a standing order's, else the per-task allowance.
  if sb_order_live; then
    of=$(sb_order_file)
    budget=$(sed -n 's/^budget=//p' "$of"); since=$(sed -n 's/^since=//p' "$of")
    used=$(sb_spend_total "${since:-0}" | awk '{ printf "%.2f", $1 + 0 }')
    left=$(awk -v b="$budget" -v u="$used" 'BEGIN { printf "%.2f", b - u }')
    [ -n "$budget" ] || refuse "the standing order has no budget, so no third-party spend is pre-approved; park the question for the owner"
    awk -v a="$amt" -v l="$left" 'BEGIN { exit !(a + 0 <= l + 0) }' \
      || refuse "\$$amt for $what would pass the standing order's budget for third-party spend (\$$used of \$$budget used, \$$left left); park the question for the owner instead of spending"
  else
    cap=; sb_load_config && cap=$(sb_get "$SB_CFG" standing.spend_usd) || cap=
    [ -n "$cap" ] || refuse "no standing.spend_usd in .claude/serial-build.json, so no third-party spend is pre-approved; ask the owner"
    awk -v a="$amt" -v c="$cap" 'BEGIN { exit !(a + 0 <= c + 0) }' \
      || refuse "\$$amt for $what is more than the \$$cap a task may spend without asking; ask the owner"
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "$(sb_today)" "$amt" "$kind" "$what" >> "$sf"
  echo "next-step: recorded \$$amt$([ "$kind" = per-day ] && echo " a day") for $what; it counts against the budget$([ "$kind" = per-day ] && echo " every day until you record --stopped")."
  # The owner hears at once of anything that keeps billing more than a dollar a day.
  if [ "$kind" = per-day ] && awk -v a="$amt" 'BEGIN { exit !(a + 0 > 1) }'; then
    echo "next-step: tell the owner now, not only at the end: $what bills \$$amt a day from today until it is torn down."
  fi
  exit 0
fi

if [ "$mode" = park ]; then
  [ -n "${1:-}" ] || refuse 'usage: next-step.sh park "<the question, its options, and what happens on each>"'
  [ -s "$plan" ] || refuse "no $plan; with no gate in flight a question is an open question, filed through /serial-build:intake"
  Q=$(printf '%s' "$1" | tr '\n' ' ') awk 'NR == 1 { print; print ""; print "Ask first: " ENVIRON["Q"]; next } { print }' "$plan" > "$plan.sb-tmp" && mv "$plan.sb-tmp" "$plan"
  commit_plan "serial-build: ask the owner"
  echo "next-step: the question is parked at the top of $plan; work on this gate waits for the owner's answer."
  exit 0
fi

if [ "$mode" = answer ]; then
  [ -n "${1:-}" ] || refuse 'usage: next-step.sh answer "<the owner'"'"'s words, verbatim>"'
  [ -f "$plan" ] && [ -n "$(top | awk "$ASKED"' asked($0) { print; exit }')" ] || refuse "$plan has no \"Ask first:\" line to answer"
  A=$(printf '%s' "$1" | tr '\n' ' ') awk "$ASKED"'
    /^## / { body = 1 }
    !done && !body && asked($0) { q = $0; sub(/^[ \t*]*[Aa]sk first[*:]*[ \t]*/, "", q); print "Answered: " q " The owner said: \"" ENVIRON["A"] "\""; done = 1; next }
    { print }' "$plan" > "$plan.sb-tmp" && mv "$plan.sb-tmp" "$plan"
  commit_plan "serial-build: owner answered"
  echo "next-step: the owner's answer is recorded in $plan."
  exit 0
fi

# red_clear: the red lane's record lets the gate ship (red-status.sh remembers
# its verdict for an unchanged tree, so asking twice does not re-run it).
# ship-gate.sh has just run the red lane's check itself when it asks, so it skips the re-run.
red_clear() { [ -n "${SB_SHIP_RED_CLEAR:-}" ] || sh "$SB_PLUGIN/scripts/red-status.sh" "$SB_ROOT" >/dev/null 2>&1; }
# Files changed or new outside docs/, which the red lane and the brief have not
# seen. The folder litter a file browser leaves is not the project's work.
code_changes() { sb_changed_files | grep -v -e '^docs/' -e '^\.DS_Store$' -e '/\.DS_Store$'; }
# The red lane's record in a plan on stdin, as one checksum.
red_record() { LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" | grep -v "^TRIED" | sb_hash; }

# fresh PREFIX [SUFFIX]: the commit named on the last "PREFIX <commit>SUFFIX." line of the plan,
# when no file outside docs/ changed since; empty otherwise. SUFFIX is a basic regex.
fresh() {
  _r=$(sed -n "s/^$1 \([0-9a-f]\{7,40\}\)${2:-}\.\$/\1/p" "$planv" | tail -n 1)
  if in_git; then
    [ -n "$_r" ] && git cat-file -e "$_r^{commit}" 2>/dev/null && git diff --quiet "$_r" -- . ':(exclude)docs' 2>/dev/null && [ -z "$(code_changes)" ] || _r=
  else
    grep -q "^$1 no-commit${2:-}\.\$" "$planv" && _r=no-commit
  fi
  printf '%s' "$_r"
}
# mark HEADING LINE-PREFIX LINE: puts LINE under HEADING, replacing any earlier line that starts
# with LINE-PREFIX, with one blank line each side however often it is renewed.
mark() {
  awk -v head="$1" -v pre="$2" -v mark="$3" '
    index($0, pre) == 1 { next }
    held && !NF { next }
    held { print ""; held = 0 }
    { print }
    $0 == head { print ""; print mark; held = 1 }' "$plan_demo" > "$plan_demo.sb-tmp" && mv "$plan_demo.sb-tmp" "$plan_demo"
}

if [ "$mode" = mark-agent-demo ]; then
  case "${1:-}" in passed|failed) ;; *) refuse 'usage: next-step.sh mark-agent-demo passed|failed [--whole]' ;; esac
  whole=; [ "${2:-}" != --whole ] || whole=" (whole demo)"
  no_demo "demo-runner run to mark"
  [ -f "$plan" ] && grep -qx '## Agent demo' "$plan_demo" 2>/dev/null || refuse "$plan_demo has no \"## Agent demo\" section holding the demo-runner's report"
  [ -n "$(fresh 'Refreshed: red clear at')" ] || refuse "the demo brief is not marked fresh on this code; refresh it and run mark-brief first, so the agent ran the brief the owner reads"
  if in_git; then at=$(git rev-parse HEAD); else at=no-commit; fi
  mark "## Agent demo" "Agent demo ran at " "Agent demo ran at $at: $1$whole."
  if [ -n "$whole" ]; then echo "next-step: the agent demo (the whole demo, every step) is marked as $1 at $at."
  else echo "next-step: the agent demo (its mechanical steps) is marked as $1 at $at."; fi
  exit 0
fi

if [ "$mode" = mark-brief ]; then
  no_demo "demo brief to refresh"
  [ -f "$plan" ] && grep -q '^## Demo brief' "$plan_demo" 2>/dev/null || refuse "$plan_demo has no \"## Demo brief\" section to mark"
  red_clear || refuse "the red lane's record is not clear, so the brief the owner reads is not the refreshed one yet (red-status.sh says why)"
  if in_git; then
    [ -z "$(code_changes)" ] || refuse "files outside docs/ are not committed; commit the gate's work, then refresh and mark the brief"
    at=$(git rev-parse HEAD)
  else
    at=no-commit
  fi
  mark "## Demo brief" "Refreshed: red clear at " "Refreshed: red clear at $at."
  echo "next-step: the demo brief is marked as refreshed at $at; next the demo-runner agent runs its mechanical steps."
  exit 0
fi

[ -f .claude/serial-build.json ] || refuse "no .claude/serial-build.json here, so this is not a serial-build project; /serial-build:scope sets one up"
# Several gates in flight (one plan each, in the files layout): which one this checkout works on
# is said, never guessed.
sb_active_gate >/dev/null 2>&1; active=$?
# A lane (lane.sh): where the project builds several gates at once, SB_GATE may name a pending
# gate that has no plan in this checkout yet. This checkout then works on that gate and no other:
# it is written out, drafted, approved and built here, whether or not it is the roadmap's first.
own=
if [ "$active" -ne 0 ] && [ -n "${SB_GATE:-}" ] && sb_lanes_on; then
  case "$SB_GATE" in *[!a-z0-9-]*) refuse "SB_GATE names \"$SB_GATE\", which is no gate's slug (lowercase letters, digits and hyphens)" ;; esac
  own=$SB_GATE
fi
[ "$active" -ne 2 ] || [ -n "$own" ] || refuse "several gates are in flight ($(sb_plans | tr '\n' ' ' | sed 's/ $//')), and nothing says which one this checkout works on: set SB_GATE=<gate> to one of them"
gate=
# say STEP OWNER WHY RUN [ASK]: prints the step and exits with its status.
say() {
  printf 'gate: %s\nstep: %s\nowner: %s\nwhy: %s\nrun: %s\n' "${gate:--}" "$1" "$2" "$3" "$4"
  [ -n "${5:-}" ] && printf 'ask: %s\n' "$5"
  [ -n "${accepted:-}" ] && printf 'accepted: %s\n' "$accepted"
  [ "$1" = stage-demo ] || sb_stages_owed | while IFS= read -r _st; do printf 'owed: %s\n' "$(owed_line "$_st")"; done
  case "$1" in none|wait|waits) exit 3 ;; esac
  [ "$2" = yes ] && exit 2
  exit 0
}
# waits GATE WHAT: where the project builds several gates at once ("lanes" in its config), GATE
# does not start while a gate it depends on has not shipped; WHAT says what is held. Returns
# when nothing holds it.
waits() {
  sb_lanes_on || return 0
  _un=$(sb_gate_unshipped "$1" | tr '\n' ' ' | sed 's/ $//; s/ /, /g')
  [ -n "$_un" ] || return 0
  say waits no "$1 depends on $_un, not shipped yet, and a gate starts only when every gate its \"Depends on:\" names has shipped (one in flight is not accepted, and may still change); $2" \
    "nothing to run for $1 until then: it goes on once $_un has an entry in $(sb_done_file) of this checkout"
}

if [ -f "$plan" ]; then
  gate=$(awk '/^# /{print substr($0, 3); exit}' "$plan")
  asked=$(top | awk "$ASKED"' asked($0) { sub(/^[ \t*]*[Aa]sk first[*:]*[ \t]*/, ""); print; exit }')
  if [ -n "$(top | awk "$ASKED"' asked($0) { print "y"; exit }')" ]; then
    say ask yes "$plan opens with a question only the owner can answer" \
      "sh \"$SB_PLUGIN/scripts/next-step.sh\" answer \"<the owner's words, verbatim>\"" "${asked:-see the Ask first line in $plan}"
  fi
  # A blocking open question the plan names, still open: the build waits on the owner.
  # The list reads "Blocking open questions: <slug, what it is>, <slug, ...> | none", or holds
  # bullets ("- slug: ..."), read to the next blank line (lib.sh sb_blocking_items).
  if [ -f "$openv" ]; then
    still=$(top | sb_blocking_items | awk -F '\t' -v openf="$openv" '
      BEGIN { while ((getline l < openf) > 0) if (l ~ /^## /) open[substr(l, 4)] = 1 }
      $1 == "ITEM" && ($3 in open) && !($3 in seen) { seen[$3] = 1; printf "%s ", $3 }')
    if [ -n "$still" ]; then
      say blocked yes "the plan names blocking open questions that are still open: ${still% }" \
        "answer each through /serial-build:intake, which records the decision and closes the question" \
        "The plan for $gate is blocked on: ${still% }. Each is an open question with a recommendation; what do you decide?"
    fi
  fi
  # A red run the plan schedules among its tasks (a task naming /serial-build:red with tasks after
  # it): when it is the first unticked task, the build session cannot take it, so the red lane
  # runs now, as a partial run on what is built. Once the red record holds more runs than the plan
  # has red tasks ticked, the task is done: it is ticked here, and the build goes on.
  _first=$(sb_unticked < "$plan" | grep -v '^(owner)' | head -n 1)
  _after=$(sb_unticked < "$plan" | grep -v '^(owner)' | sed 1d | grep -v 'serial-build:red' | grep -c .)
  case "$_first" in
    *serial-build:red*)
      if [ "$_after" -gt 0 ]; then
        _runs=$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$planv" | awk -F '\t' '$1 == "RUN"' | grep -c .)
        _done=$(top | SB_TASK_RE=$SB_TASK_RE awk 'BEGIN { re = ENVIRON["SB_TASK_RE"] }
          match($0, re) && substr($0, 1, RLENGTH) ~ /[xX]\]$/ && /serial-build:red/ { n++ } END { print n + 0 }')
        if [ "$_runs" -gt "$_done" ]; then
          SB_TASK_RE=$SB_TASK_RE awk 'BEGIN { re = ENVIRON["SB_TASK_RE"] } /^## / { body = 1 }
            !body && !put && match($0, re) && substr($0, 1, RLENGTH) !~ /[xX]\]$/ && /serial-build:red/ {
              b = substr($0, 1, RLENGTH); sub(/\[[ \t]*\]$/, "[x]", b); $0 = b substr($0, RLENGTH + 1); put = 1 }
            { print }' "$plan" > "$plan.sb-tmp" && mv "$plan.sb-tmp" "$plan"
          commit_plan "serial-build: the plan's red task is done (its run is recorded)"
          printf 'next-step: the plan'"'"'s red task is done, its run recorded, so it is ticked: %s\n' "$_first" >&2
        else
          say red no "the plan's next task is a red run, with $_after task(s) after it: $_first" \
            "/serial-build:red a partial run, as the approved plan schedules it before its remaining tasks (\"$_first\"): brief with red-brief.sh --partial on the tasks ticked so far, and file with red-file.sh --partial"
        fi
      fi ;;
  esac
  # The red task is the red lane's to finish, not the builder's; a task marked (owner) is
  # one only a person can do, so it holds acceptance, not the red lane or the demo brief.
  left=$(sb_unticked < "$plan" | grep -v 'serial-build:red' | grep -c -v '^(owner)')
  [ "$left" -eq 0 ] || waits "$gate" "its plan is approved, and its $left unticked task(s) are built once they have"
  if [ "$left" -gt 0 ]; then
    say build no "$left task(s) in $plan are not ticked" "build: work through the unticked tasks in $plan, ticking each as it is done"
  fi
  if in_git; then
    dirty=$(sb_changed_files | grep -c .)
    if [ "$dirty" -gt 0 ] && ! red_clear; then
      # The red lane's own uncommitted work: its record in the plan, a test under
      # red.test_paths, or the raw output it filed. Anything else is the builder's.
      reds=
      [ "$(red_record < "$planv")" = "$(sb_plan_at HEAD | red_record)" ] || reds=1
      sb_changed_files | grep -q '^docs/decisions/sources/' && reds=1
      cfg=$(sb_flatten < .claude/serial-build.json 2>/dev/null)
      if sb_get "$cfg" 'red.test_paths.#' >/dev/null 2>&1 && sb_changed_files | sb_filter "$cfg" red.test_paths | grep -q .; then reds=1; fi
      if [ -n "$reds" ] && grep -q '^Red run:' "$planv"; then
        say red-commit yes "the red lane recorded a run and $dirty file(s) are not committed; it asks the owner before committing failing tests where they would fail the default branch" \
          "commit the red lane's tests, raw output and plan where the owner says, then /serial-build:red goes on to the fix" \
          "The red lane's findings for $gate are recorded but not committed, and its failing tests will fail the checks until the fixes land. Commit them on this branch, or on a new branch for the gate?"
      fi
      say commit no "every task is ticked but $dirty file(s) are not committed, and the red lane attacks only committed work" "commit the gate's work per the project's commit policy"
    fi
  fi
  # The lane. A plan that says short (short-lane.sh, on the files it said it would touch) is
  # checked here against what the gate's commits really changed: before the red lane, and again
  # every time before the gate is accepted, so after the fixer's commits too. A diff that is no
  # longer short moves the gate to the full lane, written into the plan and committed, and it
  # then takes the full red lane and the demo. Nothing ever moves a gate into the short lane.
  lane=$(top | sb_lane)
  if [ "$lane" = short ] && in_git; then
    verdict=$(sh "$SB_SCRIPTS/short-lane.sh" --diff 2>&1); vc=$?
    if [ "$vc" -ne 0 ]; then
      if [ "$vc" -eq 3 ]; then vwhy=$(printf '%s\n' "$verdict" | sed -n 's/^why: //p' | head -n 1)
      else vwhy="short-lane.sh could not decide: $(printf '%s\n' "$verdict" | head -n 1)"; fi
      NEW="Lane: full (promoted at $(git rev-parse --short HEAD): ${vwhy:-its diff is not short})" awk '
        /^## / { body = 1 }
        !body && !put { t = tolower($0); gsub(/^[ \t*]+/, "", t); if (t ~ /^lane[*]*:/) { print ENVIRON["NEW"]; put = 1; next } }
        { print }' "$plan" > "$plan.sb-tmp" && mv "$plan.sb-tmp" "$plan"
      commit_plan "serial-build: lane promoted"
      lane=full
    fi
  fi
  # Said with the step, so whoever reads it knows why a gate planned as short is not.
  promoted=$(top | sb_lane_line | sed -n 's/^.*(promoted at \(.*\))[[:space:]]*$/\1/p')
  [ -z "$promoted" ] || promoted="; the gate left the short lane at $promoted, so it takes the full red lane and the owner's demo"
  # The red lane's thresholds (red-skip.sh), each off unless the config turns it on: a gate whose
  # commits touch no product code, or whose last run found nothing on product code that has not
  # changed since, needs no red run. The skip is written into the record and committed, and the
  # gate goes on to the step after the red lane; red-status.sh checks the reason again each time.
  if in_git && ! red_clear && _skip=$(sh "$SB_SCRIPTS/red-skip.sh" auto 2>&1); then
    printf '%s\n' "$_skip" >&2
    planv=$(sb_plan_view)
  fi
  if ! red_clear; then
    # A clean last run with product code moved since: only a delta run on what moved.
    _moved=$(sh "$SB_SCRIPTS/red-skip.sh" clean-run 2>/dev/null | sed -n 's/^red-skip: \(the last red run, cut from .*a delta run on what moved is due\).*$/\1/p')
    [ -z "$_moved" ] || [ "$lane" = short ] || say red no "the gate is built, and $_moved$promoted" "/serial-build:red --delta"
    # The red lane's own stopping rule: two fix rounds that still found failures
    # are the owner's choice, never a third round (the count red-file.sh makes).
    deltas=$(awk '/^Red run:/ {
        if ($0 ~ / Top-up run\./) next
        if ($0 ~ / Partial run\./) { n = 0; afterpartial = 1; next }
        if ($0 !~ / Delta run\./) { n = 0; afterpartial = 0; next }
        if ($0 !~ / 0 findings\./ && !afterpartial) n++
        afterpartial = 0 } END { print n + 0 }' "$planv")
    if [ "$deltas" -ge 2 ]; then
      say red-stop yes "two fix rounds on $gate still found failures, and a third would only patch the next neighbour" \
        "/serial-build:red, once the owner has chosen" \
        "Two fix rounds on $gate still found failures. Choose one: a structural change that removes the whole class (a narrower gate, or refusing the class outright), or accepting the risk (each open finding demoted on your words)."
    fi
    if [ "$lane" = short ]; then
      say red no "the gate is built and the red lane's record is not clear; its plan puts it in the short lane, and its diff is still short, so the red lane is one run on what the gate added" "/serial-build:red --short"
    fi
    # A record short only of listed attacks gets a run of only those, and the step says which.
    _rs=$(sh "$SB_PLUGIN/scripts/red-status.sh" "$SB_ROOT" 2>/dev/null | sed -n 's/^  //p')
    _cov=$(printf '%s\n' "$_rs" | grep 'a top-up run (/serial-build:red --top-up) attempts only those' | sed 's/; a top-up run .*//')
    if [ -n "$_cov" ] && [ "$(printf '%s\n' "$_rs" | grep -c .)" -eq 1 ]; then
      say red no "the gate is built, and the red record leaves listed attacks unattempted: $_cov; a top-up run attempts only those, and counts with the run before it" "/serial-build:red --top-up"
    fi
    _cnt=$(printf '%s\n' "$_rs" | grep "attempts on the plan's Tried to break list (the most is" | head -n 1)
    [ -z "$_cnt" ] || say red no "the gate is built and the red lane's record is not clear: $_cnt$promoted" "/serial-build:red"
    say red no "the gate is built and the red lane's record is not clear$promoted" "/serial-build:red"
  fi
  # "Demo by: agent", read loosely ("**Demo by:** agent"): the gate has no demo and is accepted
  # on its proofs; anything else, and the owner demos it.
  demo_by=$(top | sb_demo_by)
  # The short lane has no demo, whatever the plan says of who would have run one.
  [ "$lane" != short ] || demo_by=agent
  # Work outside docs/ that is not committed: the brief cannot be refreshed on
  # it, so it is committed first. Files that are only new go the same way, by
  # rule and without the owner: the commit session commits each that is the
  # gate's work and leaves the rest (a demo's own output, say) where it is, and
  # the driver then records those as left untracked, so they stop counting here.
  if in_git && [ -n "$(code_changes)" ]; then
    new=$(git ls-files --others --exclude-standard -- . ':(exclude)docs' 2>/dev/null | grep -v -e '^\.DS_Store$' -e '/\.DS_Store$' | sb_drop_aside)
    if [ "$(code_changes | grep -c .)" -gt "$(printf '%s\n' "$new" | grep -c .)" ]; then
      say commit no "the red lane is clear, and files outside docs/ changed since and are not committed" "commit the gate's work per the project's commit policy"
    fi
    say commit no "the gate is built and attacked, and new files outside docs/ are not committed: $(printf '%s' "$new" | tr '\n' ' ')" \
      "commit each new file that is the gate's work per the project's commit policy, and leave every other exactly where it is: never delete, move or ignore one (the driver then leaves it untracked by rule and names it to the owner)"
  fi
  acc=$(top | sed -n 's/^Acceptance:[[:space:]]*//p' | head -n 1)
  acc=${acc:-the acceptance sentence in the plan}
  # Under "autonomy.demos": "run" every gate outside the short lane has an agent demo, whatever
  # its Demo by line says: the demo-runner runs the whole brief once before it ships.
  if [ "$demo_by" = agent ] && { [ "$lane" = short ] || ! sb_demos_run; }; then
    # No demo brief and no demo-runner: the Proof block's commands are what shows the gate
    # working, so a plan without one has nothing a script could accept it on.
    if [ -z "$(top | sb_plan_proofs)" ]; then
      [ "$lane" != short ] || say proof-missing yes "the plan puts the gate in the short lane, which has no demo, and its Proof block holds no command, so there is nothing to accept the gate on" \
        "the owner decides, and a session records it in $plan: the commands that show the acceptance sentence on the running product go into the Proof block" \
        "The plan for $gate is in the short lane, which has no demo, but its Proof block has no command, so no script can accept it. Which commands show this is true: $acc"
      say proof-missing yes "the plan says Demo by: agent, and its Proof block holds no command, so there is nothing to accept the gate on" \
        "the owner decides, and a session records it in $plan: the commands that show the acceptance sentence on the running product go into the Proof block, or the Demo by line becomes owner and they run its demo" \
        "The plan for $gate says Demo by: agent, but its Proof block has no command, so no script can accept it. Which commands show this is true, or will you demo it yourself: $acc"
    fi
    owner_left=$(sb_unticked < "$plan" | sed -n 's/^(owner)[[:space:]]*//p')
    if [ -n "$owner_left" ]; then
      say owner-task yes "the gate is built and attacked, and $(printf '%s\n' "$owner_left" | grep -c .) task(s) only the owner can do are not ticked" \
        "the owner does each, then ticks it in $plan (or says the result, and a session records it and ticks it)" \
        "Before $gate can be accepted, these wait on you: $(printf '%s' "$owner_left" | tr '\n' ';' | sed 's/;/; /g')"
    fi
    # The standing order covers the gate when its confirmed brief lists it: then the accepting
    # words name the order, and ship-gate.sh ships past a change to the docs nobody has read.
    # A gate in the short lane is covered without being listed: the owner approved the lane for
    # the class, and a script, not a session, says the gate is in it.
    by_order=
    if sb_order_live && case " $SB_ORDER_AGENT_DEMOS " in *" $gate "*) true ;; *) [ "$lane" = short ] ;; esac; then by_order=1; fi
    nodemo="the plan says Demo by: agent"
    [ "$lane" != short ] || nodemo="the plan puts the gate in the short lane, which has no demo"
    # The project's setting "autonomy.demos": "agent" covers every gate the same way, with no
    # order: the owner settled once that gates ship on their proofs and that they demo a stage.
    by_setting=
    [ -n "$by_order" ] || ! sb_auto_demos || by_setting=1
    hold=$(sb_review_hold)
    if [ -f "$hold" ] && { [ -z "$by_order$by_setting" ] || sb_hold_hard "$hold"; }; then
      say unread yes "the red lane is clear and $nodemo, but a build changed what only the owner decides and nobody has said the owner read it" \
        "the owner reads the change (git diff and git log on docs/); on their word that they read it: sh \"$SB_PLUGIN/scripts/advance.sh\" --reviewed --max-steps 0" \
        "Before $gate ships on its proofs, read what a build changed of what only you decide: $(awk -F '\t' 'NF { printf "%s%s", (n++ ? "; " : ""), $NF }' "$hold")."
    fi
    if in_git; then at=$(git rev-parse HEAD); else at=no-commit; fi
    basis="accepted on its proofs: the red lane's record is clear and every command in the plan's Proof block passed at $at. No demo was run, and the owner did not run it."
    [ "$lane" != short ] || basis="$basis The plan puts the gate in the short lane, and short-lane.sh reads its diff as short at $at."
    if [ -n "$by_order" ]; then
      covered="the order brief the owner confirmed and the plan both say Demo by: agent"
      case " $SB_ORDER_AGENT_DEMOS " in *" $gate "*) ;; *) covered="the plan the owner's order approved puts the gate in the short lane, which the order covers without the brief listing the gate" ;; esac
      accepted="Standing order of $SB_ORDER_DATE ($(printf '%s' "$SB_ORDER_WORDS" | tr -d '"')): $covered, so the gate is $basis"
      say accept no "the red lane is clear and $nodemo, so the gate ships once every command in its Proof block passes; the owner's standing order to build until $SB_ORDER_GATE covers it" \
        "/serial-build:handoff --by-proof"
    fi
    if [ -n "$by_setting" ]; then
      accepted="$SB_AUTO_ACCEPT: the owner settled in the project's config that every gate is accepted on its proofs and that they demo a finished stage, and $nodemo, so the gate is $basis"
      say accept no "the red lane is clear and $nodemo, so the gate ships once every command in its Proof block passes; the project's setting \"autonomy\": {\"demos\": \"agent\"} covers it" \
        "/serial-build:handoff --by-proof"
    fi
    accepted="Demo by: agent, in the plan the owner approved: the gate is $basis"
    [ "$lane" != short ] || accepted="Lane: short, in the plan the owner approved: the gate is $basis"
    say accept no "the red lane is clear and $nodemo, so the gate ships once every command in its Proof block passes" \
      "/serial-build:handoff --by-proof"
  fi
  if [ -z "$(fresh 'Refreshed: red clear at')" ]; then
    say demo-brief no "the red lane is clear and the demo brief has not been refreshed on this code$promoted" "/serial-build:demo-brief"
  fi
  # A run marked "(whole demo)", as a plan has it that was once Demo by: agent with a demo-runner
  # run of every step, counts like any other.
  if [ -z "$(fresh 'Agent demo ran at' ': [a-z]*\( (whole demo)\)\{0,1\}')" ]; then
    sb_demos_run && say agent-demo no "the demo brief is fresh, and under the project's setting \"autonomy\": {\"demos\": \"run\"} the demo-runner agent runs the whole demo (every step, the break step included), which it has not on this code" "/serial-build:demo-brief"
    say agent-demo no "the demo brief is fresh, and the demo-runner agent has not run its mechanical steps on this code" "/serial-build:demo-brief"
  fi
  if grep '^Agent demo ran at ' "$planv" | tail -n 1 | grep -q ': failed'; then
    say agent-demo-failed yes "the demo-runner agent ran the demo brief on this code and a step failed" \
      "read the report under \"## Agent demo\" in $plan_demo: a brief that is wrong is fixed and /serial-build:demo-brief run again; a product that is wrong is a red finding, through /serial-build:red" \
      "A newcomer agent ran the demo and a step failed; its report is under \"## Agent demo\" in $plan_demo. Is the brief wrong, or the product?"
  fi
  owner_left=$(sb_unticked < "$plan" | sed -n 's/^(owner)[[:space:]]*//p')
  # "autonomy.demos": "run": the demo-runner's run of the whole brief stands in for the owner's
  # demo. A run of only the mechanical steps is not enough; a passed whole run accepts the gate.
  if sb_demos_run && [ -z "$owner_left" ]; then
    if ! grep '^Agent demo ran at ' "$planv" | tail -n 1 | grep -q ': passed (whole demo)\.$'; then
      say agent-demo no "the demo brief is fresh, and under the project's setting \"autonomy\": {\"demos\": \"run\"} the demo-runner agent runs the whole demo (every step, the break step included), which it has not on this code" "/serial-build:demo-brief"
    fi
    hold=$(sb_review_hold)
    if [ -f "$hold" ] && sb_hold_hard "$hold"; then
      say unread yes "the agent's whole demo passed, but a build changed what only the owner decides and nobody has said the owner read it" \
        "the owner reads the change (git diff and git log on docs/); on their word that they read it: sh \"$SB_PLUGIN/scripts/advance.sh\" --reviewed --max-steps 0" \
        "Before $gate ships on the agent's demo, read what a build changed of what only you decide: $(awk -F '\t' 'NF { printf "%s%s", (n++ ? "; " : ""), $NF }' "$hold")."
    fi
    if in_git; then at=$(git rev-parse HEAD); else at=no-commit; fi
    accepted="$SB_RUN_ACCEPT: the owner settled in the project's config that the demo-runner agent runs each gate's whole demo in their place, and it passed at $at, every step of the brief, the break step included, with the red lane's record clear, so the gate is accepted on that run. The owner did not run it."
    say accept no "the red lane is clear and the agent's whole demo passed on this code; the project's setting \"autonomy\": {\"demos\": \"run\"} accepts the gate on it, once every command in its Proof block passes" \
      "/serial-build:handoff --by-proof"
  fi
  if [ -n "$owner_left" ]; then
    say owner-task yes "the gate is built, attacked and briefed, and $(printf '%s\n' "$owner_left" | grep -c .) task(s) only the owner can do are not ticked" \
      "the owner does each, then ticks it in $plan (or says the result, and a session records it and ticks it)" \
      "Before $gate can be accepted, these wait on you: $(printf '%s' "$owner_left" | tr '\n' ';' | sed 's/;/; /g')"
  fi
  say demo yes "the gate is built, attacked and briefed, and its mechanical steps passed; only the owner accepts it" \
    "the owner runs the steps left for them in the Demo brief of $plan_demo, break step included; on their acceptance sentence, /serial-build:handoff in that same session ships it" \
    "Run the steps left for you in the Demo brief of $plan_demo (the mechanical ones passed under \"## Agent demo\"), try to break it, and say whether this is true: $acc"
fi

# stage_demo [ALSO]: a finished stage's demo, owed by the owner, as the step. It holds nothing,
# so it is the step only where the owner is needed anyway (a plan to approve; ALSO says so) or
# nothing is left to run, never in place of a step that needs no owner, never with a gate in
# flight, and never while a standing order stands: there it rides on the "owed:" line.
stage_demo() {
  stage=$(sb_stages_owed | head -n 1)
  [ -n "$stage" ] || return 0
  sb_order_live && return 0
  goal=$(awk -v h="## Stage: $stage" '$0 == h { on = 1; next } on && /^## / { exit } on && /^Goal:/ { sub(/^Goal:[ \t]*/, ""); print; exit }' "$roadmapv")
  gate=
  say stage-demo yes "every gate of the stage $stage has shipped, and the owner has not run the stage's demo${1:+; $1}" \
    "/serial-build:demo-brief stage $stage writes the stage's brief from its shipped gates; the owner runs it on the running product, break step included; on their sentence, /serial-build:handoff in that same session records it (ship-gate.sh --stage-demo)" \
    "Every gate of the stage $stage has shipped. Run the stage's demo on the running product (/serial-build:demo-brief stage $stage writes its brief), try to break it, and say whether this is true: ${goal:-the stage does what its gates promised}"
}

[ -f "$roadmap" ] || say scope yes "there is no $roadmap" "/serial-build:scope" "The project has a config but no roadmap; scope it?"
# Gates end where the tooling fixes begin, and a one-line gate is a bullet of a
# stage's "Later:" list: a tooling fix is written as the same kind of bullet.
# The tooling-fixes section is skipped, not taken as the end: a stage may follow it.
# A "Later" heading is read loosely ("Later:", "**Later:**", "Later (in order):").
# Which gate that is, is not only the first in the list: a one-line gate that waits on another gate,
# or on a question, hides those behind it that could start, so the first that is ready is taken and
# what was passed over is said (lib.sh sb_later_pick; status.sh --ready lists them all). A gate held
# by its line or its stage ("idle.held_stages") is never the next one.
# With "roadmap.active" set (lib.sh sb_active_list), one-line gates are the backlog: one is written
# out only when the active list has a free place, the one the list names, and it is written out
# before the next gate is planned, so a ship is always followed by a gate joining. The gate to plan
# is then the first written-out one that waits on no gate.
passed= heldnote=
alist=$(sb_active_list)
if [ -n "$alist" ]; then first=$(printf '%s\n' "$alist" | sb_active_get open)
elif sb_load_config && sb_get "$SB_CFG" idle.held_stages.0 >/dev/null 2>&1; then
  _me=$(git rev-parse --show-prefix 2>/dev/null); _me=${_me%/}
  first=$(sb_ready_rows | awk -F '\t' -v p="${_me:-.}" '$1 == p && $3 == "full" && $4 != "held" { print $2; exit }')
else first=$(awk '/^## Tooling fixes/ { skip = 1; next } /^## / { skip = 0 } !skip && /^### / { print substr($0, 5); exit }' "$roadmapv"); fi
later=
if [ -z "$first" ] && [ -z "$own" ] && [ -z "$alist" ]; then
  later=$(sb_later_pick)
  passed=$(printf '%s' "$later" | awk -F '\t' '{ print $2; exit }'); later=${later%%"$(printf '\t')"*}
  [ -n "$later" ] || [ -z "$(_sb_pending_gates)" ] || heldnote=" that is not held"
fi
# In a lane the gate is the one SB_GATE names, written out or still one line of a Later list.
garg=
if [ -n "$own" ]; then
  gate=$own
  if sb_gate_shipped "$own"; then
    say none no "$own, the gate this checkout works on (SB_GATE), has shipped: it has an entry in $(sb_done_file "$own")" "-"
  fi
  sb_roadmap_gate "$own" || refuse "SB_GATE names $own, which is no gate of $roadmap, written out or as a Later line, and has no entry in the done record"
  garg=" $own"
  if grep -qxF -- "### $own" "$roadmapv"; then first=$own later=; else first= later=$own; fi
fi
if [ -n "$alist" ] && [ -z "$own" ]; then
  join=$(printf '%s\n' "$alist" | sb_active_get write)
  # A gate written out and not committed is settled first, below.
  if [ -n "$join" ] && { [ -z "$first" ] || ! in_git || sb_roadmap_at HEAD "$first" | grep -qx "### $first"; }; then
    gate=${join%%"$(printf '\t')"*} join=${join#*"$(printf '\t')"}
    say intake no "$gate joins the active list from the backlog: $join" \
      "/serial-build:intake Write out the next one-line roadmap gate, $gate, in full, with every section. It joins the active list (\"roadmap.active\") because $join: say so in the commit message."
  fi
elif [ -n "$alist" ] && [ -n "$later" ] && [ "${SB_ADMITTED_GATE:-}" != "$own" ] && [ "$(printf '%s\n' "$alist" | sb_active_get free)" = 0 ] \
    && ! printf '%s\n' "$alist" | awk -F '\t' -v g="$own" '$1 == "write" && $2 == g { f = 1 } END { exit !f }'; then
  say waits no "the active list is full ($(printf '%s\n' "$alist" | sb_active_get active) of $(printf '%s\n' "$alist" | sb_active_get max)), so $own is not written out of the backlog until a gate ships" \
    "nothing to run for $own until then; if the owner asks for this gate now, /serial-build:intake writes it out over the limit"
fi
if [ -n "$first" ]; then
  gate=$first
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1 && in_git; then
    # A plan is drafted from the last commit, so a gate not committed yet cannot be drafted.
    if ! sb_roadmap_at HEAD "$first" | grep -qx "### $first"; then
      say intake yes "the gate $first is in the roadmap but that change is not committed, and a plan is drafted from the last commit" \
        "commit $(sb_roadmap_file "$first") once the owner has approved the change (intake holds a commit for a new glossary entry or a contradiction of what they stated; a gate moved back by ship-gate.sh --regress is committed with the handoff)" \
        "The gate $first is written out in the roadmap, but that change is not committed. Is it right as written, so it can be committed and planned?"
    fi
    sh "$SB_PLUGIN/scripts/plan-draft.sh" status "$first" >/dev/null 2>&1
    case $? in
      0) waits "$first" "the reviewed draft of its plan is saved, and is approved once they have"
         # Under a standing order, a draft is approved without the owner when it raises nothing for
         # them, or when every question it raises carries a recommendation and none is marked
         # "Owner only": each is then taken, and the driver records it (advance.sh). Approved only
         # on positive proof: both question lists present, each saying none or questions that read
         # so, and no "Ask first" line.
         # The project's setting "autonomy.plans": "reviewed" approves by the same rule, with no order.
         cover="the project's setting \"autonomy\": {\"plans\": \"reviewed\"} covers approving it, with no standing order"
         SB_ORDER_AGENT_DEMOS=
         sb_order_live || SB_ORDER_AGENT_DEMOS=
         ! sb_order_live || cover="their standing order to build until $SB_ORDER_GATE covers approving it"
         questions=; { sb_order_live || sb_auto_plans; } && questions=$(sh "$SB_PLUGIN/scripts/plan-draft.sh" take "$first" 2>/dev/null | sb_plan_questions "$openv" "$first")
         if [ -n "$questions" ] && printf '%s\n' "$questions" | awk -F '\t' '
              $1 == "LIST" { have[$2] = 1 } $1 == "ASK" || ($1 == "Q" && $4 != "take") { q = 1 }
              END { exit (q || !have["blocking"] || !have["new"]) }'; then
           take=$(printf '%s\n' "$questions" | awk -F '\t' '$1 == "Q" { printf "%s%s", (n++ ? ", " : ""), $3 }')
           raises="raises no question for the owner"
           [ -z "$take" ] || raises="raises only questions that each carry a recommendation ($take), which are taken and recorded as taken, not answered by the owner"
           # A draft that leaves the demo to an agent is approved only when the order brief the
           # owner confirmed said so for this gate: that confirmation is their per-gate yes.
           draft_demo=$(sh "$SB_PLUGIN/scripts/plan-draft.sh" take "$first" 2>/dev/null | sb_demo_by)
           # A draft that says the gate is in the short lane has no demo either. The order covers
           # it without the brief listing it, but only when short-lane.sh, read on the draft's own
           # list of files, says short too: under an order nobody else checks that line.
           draft_short=
           if [ "$(sh "$SB_PLUGIN/scripts/plan-draft.sh" take "$first" 2>/dev/null | sb_lane)" = short ]; then
             draft_demo=agent
             _df=$(mktemp "${TMPDIR:-/tmp}/sb-draft.XXXXXX") && sh "$SB_PLUGIN/scripts/plan-draft.sh" take "$first" > "$_df" 2>/dev/null
             if sh "$SB_SCRIPTS/short-lane.sh" --plan "$_df" >/dev/null 2>&1; then draft_short=1; fi
             rm -f "$_df"
             [ -n "$draft_short" ] || say gate yes "the draft for $first says Lane: short, and short-lane.sh does not read the files it lists as short, so the line is not the script's" "/serial-build:gate$garg" \
               "The plan for $first says it is in the short lane (one review, one red run, no demo), but short-lane.sh reads its list of files as full. Approve it as a full-lane plan, or have its list corrected?"
           fi
           # Such a gate is accepted on its Proof block alone, so a draft with no command there is the owner's to settle.
           if [ "$draft_demo" = agent ] && [ -z "$(sh "$SB_PLUGIN/scripts/plan-draft.sh" take "$first" 2>/dev/null | sb_plan_proofs)" ]; then
             say gate yes "the draft for $first says Demo by: agent, and its Proof block holds no command, so nothing could accept the gate" "/serial-build:gate$garg" \
               "The plan for $first proposes Demo by: agent with no command in its Proof block, so no script could accept it. Which commands show its acceptance sentence, or should the demo be yours?"
           fi
           [ -z "$draft_short" ] || say approve no "a reviewed draft of the plan for $first $raises and puts the gate in the short lane, as short-lane.sh reads its files; $cover" "/serial-build:gate --by-order$garg"
           # "autonomy.demos": "agent" is the owner's yes to that for every gate of the project.
           if [ "$draft_demo" = agent ] && sb_auto_demos; then
             say approve no "a reviewed draft of the plan for $first $raises and says Demo by: agent, which the project's setting \"autonomy\": {\"demos\": \"agent\"} says of every gate; $cover" "/serial-build:gate --by-order$garg"
           fi
           case "$draft_demo: $SB_ORDER_AGENT_DEMOS " in
             agent:*" $first "*|owner:*|:*) say approve no "a reviewed draft of the plan for $first $raises, and $cover" "/serial-build:gate --by-order$garg" ;;
             agent:*) say gate yes "the draft for $first says Demo by: agent, so it would be accepted on its proofs with no demo, which neither an order brief the owner confirmed nor the project's setting (\"autonomy\": {\"demos\": \"agent\"}) says for this gate" "/serial-build:gate$garg" \
                        "The plan for $first proposes Demo by: agent, so it would be accepted on its proofs, with no demo and without you; $(if sb_order_live; then echo "the brief you confirmed did not list it"; else echo "no brief you confirmed lists it, and the project's config does not say it of every gate"; fi). Approve that, or should it be yours?" ;;
           esac
         fi
         # Why it did not approve itself, when a setting or an order could have: the reader's reasons.
         notself=
         [ -z "$questions" ] || notself=$(printf '%s\n' "$questions" | awk -F '\t' '
           $1 == "LIST" { have[$2] = 1 } $1 == "ASK" { r[++n] = "it has an \"Ask first\" line" }
           $1 == "Q" && $4 != "take" { r[++n] = ($3 == "-" ? "its " $2 " questions" : $3) ": " $5 }
           END { if (!have["blocking"]) r[++n] = "it has no \"Blocking open questions:\" line"
                 if (!have["new"]) r[++n] = "it has no \"New open questions\" list"
                 for (i = 1; i <= n; i++) printf "%s%s", (i > 1 ? "; " : ""), r[i] }')
         stage_demo "the reviewed draft of the plan for $first also waits for their approval (/serial-build:gate), which need not wait for the demo"
         say gate yes "a reviewed draft of the plan for $first is saved; only the owner approves a plan${notself:+ (it did not approve itself: $notself)}" "/serial-build:gate$garg" \
           "Approve the plan for $first: /serial-build:gate shows the reviewed draft." ;;
      2) say wait no "a draft of the plan for $first was started and is not saved: a session is still writing it, or one died before saving" \
           "wait for it; once no session is writing it, keep what it wrote for the next draft step to resume: sh \"$SB_PLUGIN/scripts/plan-draft.sh\" stop $first (or drop it to start over: plan-draft.sh drop $first)" ;;
      4) say draft no "a draft of the plan for $first stopped before it was saved; what it wrote is kept on its draft branch, and is resumed" "/serial-build:gate --draft $first, in the worktree that plan-draft.sh start $first names (it resumes the kept draft)" ;;
      *) say draft no "the next roadmap gate, $first, has no plan and no draft" "/serial-build:gate --draft $first, in the worktree that plan-draft.sh start $first names" ;;
    esac
  fi
  waits "$first" "it is planned once they have"
  stage_demo "the next roadmap gate, $first, also waits to be planned (/serial-build:gate), which need not wait for the demo"
  say gate yes "the next roadmap gate, $first, has no plan; only the owner approves one" "/serial-build:gate$garg" "Plan $first: /serial-build:gate drafts it, has it reviewed, and shows it for approval."
fi
if [ -n "$later" ]; then
  gate=$later
  if [ -n "$own" ]; then
    joins=
    if [ -n "$alist" ]; then
      # Why it joins: as lanes.sh said when it admitted this lane (this clone may count otherwise
      # by now), else as this checkout's list has it.
      if [ "${SB_ADMITTED_GATE:-}" = "$own" ]; then why=${SB_ADMITTED_WHY:-}
      else why=$(printf '%s\n' "$alist" | awk -F '\t' -v g="$own" '$1 == "write" && $2 == g { print $3; exit }'); fi
      [ -z "$why" ] || joins=" It joins the active list (\"roadmap.active\") because $why: say so in the commit message."
      # Two lanes writing two gates out merge only while neither edits the index's lines.
      ! sb_lanes_on || joins="$joins Leave its line in the roadmap's index as it is (only an indented Filed as: line under it moves into the gate's file), so that gates written out in two lanes merge."
    fi
    say intake no "$later, the gate this checkout works on (SB_GATE), is one line of a Later list, and a one-line gate is not plannable" "/serial-build:intake Write out the one-line roadmap gate $later in full, with every section.$joins"
  fi
  say intake no "no roadmap gate is written out; the next one-line gate is $later${passed:+ ($passed)}" "/serial-build:intake Write out the next one-line roadmap gate, $later, in full, with every section."
fi
fixes=$(awk '/^## Tooling fixes/ { on = 1; next } on && /^## / { on = 0 } on && /^- / { n++ } END { print n + 0 }' "$roadmapv")
if [ "$fixes" -gt 0 ]; then
  say tooling-fix no "no gate is active and $fixes tooling fixes are queued" "/serial-build:tooling-fix"
fi
stage_demo
if [ -n "$alist" ]; then
  waiting=$(printf '%s\n' "$alist" | sb_active_get backlog)
  if [ "$waiting" -gt 0 ]; then
    say none no "no gate is written out, and none of the $waiting one-line gate(s) in the backlog can be picked yet (status.sh --ready says what each waits for)" "-"
  fi
  [ -z "$(_sb_pending_gates)" ] || heldnote=" that is not held"
fi
say none no "the roadmap has no pending gate$heldnote" "-"

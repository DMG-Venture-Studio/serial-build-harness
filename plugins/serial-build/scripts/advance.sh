#!/bin/sh
# The driver: runs the loop's unattended steps one after another, each in its own
# headless Claude Code process (so each starts with a fresh context and nobody
# types /clear), and stops as soon as the next step needs the product owner.
# The owner starts it; it never starts itself.
#
#   advance.sh [--dry-run] [--max-steps N] [--reviewed] [--budget USD]
#   advance.sh --until <gate> [--said "<the owner's words>"] [--brief <path>] [--budget USD] [...]
#   advance.sh --order          print the standing order, if any
#   advance.sh --stop-order     withdraw it
#
# --until records the owner's standing order to build until <gate> has shipped,
# and runs. While it stands (it outlives this run, until that gate ships or it is
# withdrawn), two owner steps run without them: approving a reviewed plan draft
# that raises no question for the owner, and accepting a gate whose approved plan
# says "Demo by: agent", when the order brief the owner confirmed (--brief: the file
# /serial-build:advance writes before an order, with each gate's expected output
# and who runs its demo) says so too, once the agent's run of the whole demo passed (the done
# entry says so, and that the owner did not run it). Every other owner step still
# stops it: a question, a red-lane choice, a demo that needs their judgement.
# An order needs a budget: --budget, else "standing.spend_usd" in the config. The
# order's spend, as each session reports it, is kept with the order; the driver
# stops before a step once it has reached the budget, and gives each session only what is
# left of it (claude --max-budget-usd), so no single session can run past it.
#
# A project that keeps its own roadmap layout and its own gate commands names, as
# "driver.next" in .claude/serial-build.json, the command the driver asks in place of
# next-step.sh. It prints the same "field: value" lines (gate, step, why, run, ask) with
# the same exit codes, and answers "gate <slug>" with "status: pending" or "status:
# shipped" (any other answer, or a failure, means no such gate). Under it every step's
# session is given only that step's run line, in the project root; next-step.sh,
# plan-draft.sh and release-check.sh are never called, so the driver approves no plan and
# accepts no gate on its own, standing order or not; every check on what a session
# changed applies to every step, and takes in whatever the command, asked "owner-state",
# reports only the owner decides. The project's files are read only through that command.
#
# Before each step it asks next-step.sh what is next. A step that needs no owner
# (writing out the next gate, drafting its plan, building, committing the build,
# the red lane, the demo brief's refresh, a tooling-fix pass) is run with:
#
#   claude -p "<the step's command>"
#
# It stops, saying why, when: the owner is needed (a plan to approve, a parked
# question, a red-lane choice, the demo); nothing is left to run; the ledger
# calls again for a step that, in this run, ran and moved nothing (no new commit, no task
# ticked), so no fruitless step is paid for twice; a session exits non-zero, or runs past
# SB_STEP_TIMEOUT seconds (default 7200; 0 for none); a draft session ends
# without saving its plan; or --max-steps (default 12) is reached.
#
# A build session is told to park a question only the owner can answer, never
# to guess. That is an instruction, so the driver also checks what a build or
# commit session wrote, against what was on disk when the session started and
# whether or not the session ended well. If it changed the approved plan beyond
# ticking tasks and parking a question (a task, the acceptance, the proof, the
# attack list, a recorded answer), the red lane's record, a decision record, an
# open question, the glossary, the design, or the roadmap, the driver stops for
# the owner and names each one, before the red lane spends anything on the
# result. It then refuses to run anything until it is started with --reviewed,
# which says the owner has read the change. That refusal is recorded beside the
# red lock in the repository's shared .git folder, keyed by the project's
# physical path, so it survives a reboot and is the same whichever path the
# project is reached by; only a real run with --reviewed clears it, never a dry run. A choice the session made only in
# code is not seen by this check; the demo brief lists those for the owner (see
# /serial-build:demo-brief).
#
# Environment:
#   SB_CLAUDE       the path of the Claude Code command (default: claude)
#   SB_CLAUDE_ARGS  extra arguments for every headless run, split on spaces. A
#                   headless run cannot answer a permission prompt, so say here how
#                   they are settled, for example:
#                     --permission-mode acceptEdits --permission-prompts none
#   SB_NOTIFY       "github" to comment the question on the gate's open GitHub issue, or
#                   a command run with sh when the driver stops for the owner,
#                   with SB_GATE, SB_STEP, and SB_ASK in its environment (for
#                   example, one that posts SB_ASK where the owner will see it).
#                   Unset: the stop is only printed.
#
# Exit 0: nothing is left to run, or a plan draft started elsewhere is still
# being written (it says which). 2: stopped for the owner. 1: stopped for any
# other reason (a repeated step, a failed session, an unsaved draft, the limit).
# Run from the project root. --dry-run prints the first step and runs nothing.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
SB_ROOT=$(sb_project_root)
cd "$SB_ROOT" || exit 1
usage() { printf 'advance: usage: advance.sh [--dry-run] [--max-steps N] [--reviewed] [--budget USD] [--until <gate> [--said "<words>"]] | --order | --stop-order\n' >&2; exit 1; }
dry= max=12 reviewed= until= said= budget= show= brief=
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry=1 ;;
    --reviewed) reviewed=1 ;;
    --max-steps) [ $# -ge 2 ] || usage; max=$2; shift ;;
    --until) [ $# -ge 2 ] || usage; until=$2; shift ;;
    --said) [ $# -ge 2 ] || usage; said=$2; shift ;;
    --brief) [ $# -ge 2 ] || usage; brief=$2; shift ;;
    --budget) [ $# -ge 2 ] || usage; budget=$2; shift ;;
    --order|--stop-order) show=$1 ;;
    # The skill's own words, should they reach the script: "until <gate>" is --until; "advise"
    # writes advice and runs nothing, so there is nothing here to do.
    until) [ $# -ge 2 ] || usage; until=$2; shift ;;
    advise) printf 'advance: "advise" is a mode of /serial-build:advance: it writes advice and runs nothing, so this script has nothing to run for it.\n' >&2; exit 1 ;;
    *) usage ;;
  esac
  shift
done
case "$max" in ''|*[!0-9]*) usage ;; esac
case "$budget" in ''|[0-9]*) ;; *) usage ;; esac
case "$budget" in *[!0-9.]*) usage ;; esac
sb_load_config || SB_CFG=
SB_ROOT=$(pwd)
SB_NEXT=$(sb_get "$SB_CFG" driver.next 2>/dev/null) || SB_NEXT=
order=$(sb_order_file)
if [ "$show" = --stop-order ]; then
  if [ -f "$order" ]; then rm -f "$order"; echo "advance: the standing order is withdrawn; every owner step stops the driver again."; else echo "advance: there is no standing order."; fi
  exit 0
fi
if [ "$show" = --order ]; then
  if sb_order_live; then
    m=$(sed -n 's/^spent=//p' "$order"); r=$(sb_spend_total "$(sed -n 's/^since=//p' "$order")" | sed 's/\.\{0,1\}0*$//; s/^$/0/')
    printf 'advance: standing order of %s: build until %s has shipped (%s). Spent under it: $%s of $%s ($%s on Claude sessions, $%s recorded for services and infrastructure).\n' "$SB_ORDER_DATE" "$SB_ORDER_GATE" "$SB_ORDER_WORDS" "$(awk -v a="$m" -v b="$r" 'BEGIN { printf "%.2f", a + b }' | sed 's/0*$//; s/\.$//')" "$(sed -n 's/^budget=//p' "$order")" "$m" "$r"
    run=$(sb_spend_running); [ -n "$run" ] && printf 'Still billing:\n%s\n' "$run"
  else
    echo "advance: there is no standing order."
  fi
  exit 0
fi
[ -n "$budget" ] || budget=$(sb_get "$SB_CFG" standing.spend_usd 2>/dev/null) || budget=
# Every run spends, so every run has a limit: the sessions it starts are capped by it.
if [ -z "$budget" ] && [ -z "$dry" ]; then
  printf 'advance: a run needs a budget: pass --budget <dollars>, or set "standing.spend_usd" in .claude/serial-build.json. Each session it starts may spend only what is left of it.\n' >&2; exit 1
fi
if [ -n "$until" ]; then
  if [ -n "$SB_NEXT" ]; then
    [ "$(sb_next_gate "$until")" = pending ] \
      || { printf 'advance: %s is not a pending gate by the project'"'"'s own reckoning (%s gate %s); name the gate to build until.\n' "$until" "$SB_NEXT" "$until" >&2; exit 1; }
  else
    sb_roadmap_gate "$until" \
      || { printf 'advance: %s is not a gate in docs/roadmap.md, written out or as a Later line; name the gate to build until.\n' "$until" >&2; exit 1; }
  fi
  [ -n "$budget" ] || { printf 'advance: a standing order needs a budget: pass --budget <dollars>, or set "standing.spend_usd" in .claude/serial-build.json.\n' >&2; exit 1; }
  # Giving the same order again (to raise its budget, say) keeps what it has spent.
  # The gates the confirmed brief leaves to an agent's demo: "Demo by: agent" under its "## <gate>".
  demos=
  if [ -n "$brief" ]; then
    [ -f "$brief" ] || { printf 'advance: no order brief at %s.\n' "$brief" >&2; exit 1; }
    demos=$(awk '/^## / { g = substr($0, 4); sub(/[ \t].*/, "", g); next }
      { t = tolower($0); gsub(/^[ \t*]+/, "", t) }
      g != "" && t ~ /^demo by[*]*:[* \t]*agent/ { printf "%s ", g; g = "" }' "$brief" | sed 's/ $//')
  fi
  prev=0 since=$(date +%s)
  if sb_order_live && [ "$SB_ORDER_GATE" = "$until" ]; then
    prev=$(sed -n 's/^spent=//p' "$order"); since=$(sed -n 's/^since=//p' "$order"); since=${since:-0}
  fi
  if [ -n "$dry" ] && [ ! -f "$order" ]; then
    # A dry run shows what the order would do, then leaves no order behind.
    trap 'rm -f "$order"' EXIT
  elif [ -n "$dry" ]; then
    cp "$order" "$order.dry" && trap 'mv "$order.dry" "$order"' EXIT
  fi
  mkdir -p "${order%/*}" 2>/dev/null
  printf 'gate=%s\ndate=%s\nwords=%s\nbudget=%s\nsince=%s\nspent=%s\nbrief=%s\nagent_demos=%s\n' "$until" "$(date +%Y-%m-%d)" "$(printf '%s' "${said:-build until $until}" | tr '\n' ' ')" "$budget" "$since" "${prev:-0}" "$brief" "$demos" > "$order"
  [ -n "$dry" ] || printf 'advance: standing order recorded: build until %s has shipped, within $%s ($%s already spent under it); gates accepted on an agent'"'"'s demo: %s.\n' "$until" "$budget" "${prev:-0}" "${demos:-none (no confirmed brief lists one)}"
fi
# Under a standing order its budget and spend count; otherwise this run's.
spent=0
if sb_order_live; then
  budget=$(sed -n 's/^budget=//p' "$order"); spent=$(sed -n 's/^spent=//p' "$order")
fi
spent=${spent:-0}
# What sessions recorded spending beyond their own model calls, since the order began (or this run).
since=$(date +%s)
[ -f "$order" ] && since=$(sed -n 's/^since=//p' "$order") && since=${since:-0}
total() { awk -v a="$spent" -v b="$(sb_spend_total "$since")" 'BEGIN { printf "%.2f", a + b }' | sed 's/0*$//; s/\.$//'; }
# billing: the end-of-run line naming what still bills, so the owner hears of it afterwards.
# order_shipped: the order's gate has shipped, by docs/done.md or by the project's own command.
order_shipped() {
  if [ -n "$SB_NEXT" ]; then [ "$(sb_next_gate "$SB_ORDER_GATE")" = shipped ]
  else [ -f docs/done.md ] && grep -qx "## $SB_ORDER_GATE" docs/done.md; fi
}
billing() { _b=$(sb_spend_running | tr '\n' ';' | sed 's/;$//; s/;/; /g'); [ -z "$_b" ] || printf ' Still billing: %s.' "$_b"; }
standing=$(sb_standing 2>/dev/null)
claude=${SB_CLAUDE:-claude}
statedir=$(sb_state_dir)
logs="$statedir/advance"
# The refusal to run after an unreviewed change: beside the red lock where there
# is a repository (shared by every worktree, kept across reboots), else in the temp folder.
if _l=$(sb_red_lock); then hold="${_l%/*}/advance-unreviewed-${_l##*/red-lock-}"; else hold="$statedir/advance-unreviewed"; fi
stamp=$(date +%Y%m%d-%H%M%S)
TAB=$(printf '\t')
gate=- step=- log=
field() { printf '%s\n' "$state" | sed -n "s/^$1: //p" | head -n 1; }
# notify: tells the owner, where SB_NOTIFY says how; a failure there never stops the driver.
notify() {
  [ -n "${SB_NOTIFY:-}" ] && [ -z "$dry" ] || return 0
  if [ "$SB_NOTIFY" = github ]; then notify_github "$1"; return 0; fi
  SB_GATE=$gate SB_STEP=$step SB_ASK=$1 sh -c "$SB_NOTIFY" >/dev/null 2>&1 || echo "advance: the SB_NOTIFY command failed; the owner was not told by it."
}
# SB_NOTIFY=github: a comment on the gate's open issue (the one the issue mirror titles
# "<gate>: ..."), so GitHub tells the owner wherever they read it. No issue, no comment.
notify_github() {
  _num=$(gh issue list --state open --search "\"$gate:\" in:title" --json number,title \
    -q ".[] | select(.title | startswith(\"$gate:\")) | .number" 2>/dev/null | head -n 1)
  if [ -z "$_num" ]; then echo "advance: no open GitHub issue titled \"$gate: ...\" to tell the owner on; the stop is only printed."; return 0; fi
  if printf 'The serial-build driver stopped for you at **%s** on `%s`.\n\n%s\n' "$step" "$gate" "$1" | gh issue comment "$_num" --body-file - >/dev/null 2>&1; then
    echo "advance: told the owner on issue #$_num."
  else echo "advance: the comment on issue #$_num failed; the owner was not told by it."; fi
}
# plan_scope: the part of a plan (on stdin) only the owner changes: its top block.
# Ticks (nested ones too), trailing spaces, and parked questions are not changes;
# a recorded answer is, since only next-step.sh answer writes one, on their words.
plan_scope() {
  SB_TASK_RE=$SB_TASK_RE awk 'BEGIN { re = ENVIRON["SB_TASK_RE"] } /^## / { exit }
    { s = tolower($0); gsub(/^[ \t*]+/, "", s); if (s ~ /^ask first([:*]|$)/) next }
    { if (match($0, re)) { box = substr($0, 1, RLENGTH); sub(/\[[ \txX]*\]$/, "[ ]", box); $0 = box substr($0, RLENGTH + 1) }
      sub(/[ \t]+$/, ""); print }' | sed '/^$/d'
}
# owner_state: one "name<TAB>checksum" line per thing only the owner (or, for the
# red record, only the red lane) changes, as it stands on disk now, committed or not.
owner_state() {
  { [ -d docs/decisions ] && find docs/decisions -type f ! -path 'docs/decisions/sources/*' 2>/dev/null
    for _f in docs/open.md docs/glossary.md docs/design.md docs/roadmap.md; do [ -f "$_f" ] && printf '%s\n' "$_f"; done
  } | LC_ALL=C sort | while IFS= read -r _f; do printf '%s\t%s\n' "$_f" "$(sb_sum "$_f")"; done
  if [ -f docs/plan.md ]; then
    printf 'docs/plan.md (a task, the acceptance, the proof, the attack list, or a recorded answer; ticking and parking a question are not changes)\t%s\n' "$(plan_scope < docs/plan.md | sb_hash)"
    printf 'docs/plan.md (the red lane'"'"'s record, which only /serial-build:red writes)\t%s\n' "$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" docs/plan.md | grep -v "^TRIED$TAB" | sb_hash)"
  else
    printf 'docs/plan.md (the plan itself)\tgone\n'
  fi
  # A project with its own step command reports, when asked "owner-state", what else only the
  # owner decides in its own files, one "name<TAB>checksum" line each (a section of a file the
  # plugin cannot read, say); a command that does not answer adds nothing.
  [ -z "$SB_NEXT" ] || sh -c "$SB_NEXT"' "$@"' sb owner-state 2>/dev/null | grep "$TAB"
}
# owner_changes BEFORE AFTER: the names whose line differs, was added, or is gone.
owner_changes() {
  { printf '%s\n' "$1" | sed '/^$/d' | sed "s/^/B$TAB/"; printf '%s\n' "$2" | sed '/^$/d' | sed "s/^/A$TAB/"; } | awk -F '\t' '
    $1 == "B" { b[$2] = $3 } $1 == "A" { a[$2] = $3 }
    END { for (k in b) if (!(k in a) || a[k] != b[k]) print k; for (k in a) if (!(k in b)) print k }' | LC_ALL=C sort -u
}
# progress: the commit checked out and the plan's open tasks, so a step's progress can be told.
progress() { printf '%s %s' "$(git rev-parse -q --verify HEAD 2>/dev/null)" "$([ -f docs/plan.md ] && sb_unticked < docs/plan.md | grep -c .)"; }
# run_step DIR PROMPT: one headless session in DIR; its output goes to a log.
# The session reports its cost when its output is JSON, so the driver asks for that
# unless the owner's arguments already choose a format.
fmt="--output-format json"
case " ${SB_CLAUDE_ARGS:-} " in *" --output-format "*) fmt= ;; esac
run_step() {
  mkdir -p "$logs"
  log="$logs/$stamp-$n-$step.log"
  # Under a budget, the session itself may spend only what is left of it, so one long
  # session cannot run past it between the driver's checks.
  cap=
  case " ${SB_CLAUDE_ARGS:-} " in *" --max-budget-usd "*) ;; *)
    [ -n "$budget" ] && cap="--max-budget-usd $(awk -v b="$budget" -v t="$(total)" 'BEGIN { r = b - t; if (r < 0) r = 0; printf "%.2f", r }')" ;;
  esac
  # shellcheck disable=SC2086
  (cd "$1" && set -f && exec "$claude" ${SB_CLAUDE_ARGS:-} $fmt $cap -p "$2") > "$log" 2>&1 < /dev/null &
  _pid=$!
  # A session that hangs is stopped after SB_STEP_TIMEOUT seconds; stock macOS has no timeout(1).
  _limit=${SB_STEP_TIMEOUT:-7200} _t=0 timed_out=
  if [ "$_limit" -gt 0 ] 2>/dev/null; then
    while kill -0 "$_pid" 2>/dev/null; do
      sleep 1; _t=$((_t + 1))
      if [ "$_t" -ge "$_limit" ]; then timed_out=1; kill -TERM "$_pid" 2>/dev/null; sleep 5; kill -KILL "$_pid" 2>/dev/null; break; fi
    done
  fi
  wait "$_pid"
}
# cost_of LOG: the dollars the session reported, or empty when it reported none.
cost_of() { grep '^{' "$1" 2>/dev/null | tail -n 1 | LC_ALL=C awk -f "$SB_SCRIPTS/json.awk" 2>/dev/null | awk -F '\t' '$1 == "total_cost_usd" { print $2; exit }'; }
# The standing approvals, appended to every session's prompt so each acts on them without asking.
with_standing() {
  if [ -n "$standing" ]; then
    printf '%s\n\nThe owner has approved these in advance; do them without asking, and report what you did:\n%s' "$1" "$standing"
  else
    printf '%s' "$1"
  fi
}

if [ -f "$hold" ]; then
  if [ -n "$reviewed" ]; then
    [ -n "$dry" ] || rm -f "$hold"
  else
    printf 'advance: nothing runs yet: a build session changed what only the owner decides, and nobody has said the owner read it:\n%s\nWhen they have, start the driver again with --reviewed.\n' "$(cat "$hold")"
    notify "A build changed what only you decide, and the driver waits until you have read it: $(tr '\n' ';' < "$hold")"
    exit 2
  fi
fi

n=0 seen='|'
# An order the run starts with, or one whose gate is already gone: the loop's first check
# reports how it ended, so a later run never inherits it silently.
had_order=
[ -f "$order" ] && had_order=1
while :; do
  if [ -n "$had_order" ] && ! sb_order_live; then
    if [ -n "$dry" ]; then
      printf 'advance: the standing order to build until %s has ended (the gate is no longer in the roadmap); a real run reports it and removes it.\n' "$SB_ORDER_GATE"; exit 0
    fi
    if [ ! -f "$order" ]; then
      printf 'advance: the standing order was withdrawn; spent under it: $%s.\n' "$spent"; exit 0
    fi
    rm -f "$order"
    if order_shipped; then
      printf 'advance: the standing order is done: %s has shipped. Spent under it: $%s.%s\n' "$SB_ORDER_GATE" "$(total)" "$(billing)"
      notify "The standing order is done: $SB_ORDER_GATE has shipped, for \$$(total).$(billing)"; exit 0
    fi
    printf 'advance: stopped for the owner: %s left the roadmap without shipping, so the standing order to build until it is over. Spent under it: $%s. Give a new order naming a gate that is in the roadmap.\n' "$SB_ORDER_GATE" "$spent"
    notify "$SB_ORDER_GATE left the roadmap without shipping, so the standing order is over; name the gate to build until now."; exit 2
  fi
  if [ -n "$SB_NEXT" ]; then state=$(sh -c "$SB_NEXT" 2>&1); code=$?
  else state=$(sh "$SB_PLUGIN/scripts/next-step.sh" "$SB_ROOT" 2>&1); code=$?; fi
  gate=$(field gate) step=$(field step) why=$(field why) ask=$(field ask)
  case $code in
    0) ;;
    2) printf 'advance: stopped for the owner at %s (%s): %s\n%s\nHow: %s\n' "$step" "$gate" "$why" "$ask" "$(field run)"
       notify "$ask"; exit 2 ;;
    3) if [ "$step" = wait ]; then
         # A draft this run did not start (the handoff and the red lane start one
         # in the background): nothing to run, and not a failure.
         printf 'advance: nothing to run now: %s\n%s\n' "$why" "$(field run)"; exit 0
       fi
       printf 'advance: nothing to run now: %s\n' "$why"; exit 0 ;;
    *) printf '%s\n' "$state"; exit 1 ;;
  esac
  case "$seen" in *"|$step:$gate|"*)
    printf 'advance: stopped: %s already ran for %s in this run without moving anything (no new commit, no task ticked), and the ledger calls for it again (%s). A step that made no progress is not paid for twice in one run; read the logs in %s\n' "$step" "$gate" "$why" "$logs"
    notify "The $step step for $gate ran and the ledger calls for it again: $why"; exit 1 ;;
  esac
  if [ -n "$budget" ] && [ -z "$dry" ] && awk -v s="$(total)" -v b="$budget" 'BEGIN { exit !(s + 0 >= b + 0) }'; then
    printf 'advance: stopped at the budget: $%s spent of $%s; the next would be %s for %s.%s\n' "$(total)" "$budget" "$step" "$gate" "$(billing)"
    notify "The driver reached its budget (\$$(total) of \$$budget) before $step for $gate.$(billing)"; exit 1
  fi
  if [ "$n" -ge "$max" ]; then
    printf 'advance: stopped at the limit of %s steps; the next would be %s for %s.\n' "$max" "$step" "$gate"; exit 1
  fi
  dir=$SB_ROOT
  case "${SB_NEXT:+own}$step" in
    own*) prompt=$(field run)
      [ -n "$prompt" ] || { printf 'advance: %s named the step %s for %s with no run line, so there is nothing to give its session:\n%s\n' "$SB_NEXT" "$step" "$gate" "$state"; exit 1; } ;;
    build) prompt="Continue the active gate in docs/plan.md: work through its unticked tasks in order, tick each one when it is done, and commit per the project's commit policy. Do not run /serial-build:red or /serial-build:handoff in this session; a separate session attacks the gate, and only the owner's acceptance ships it. Where it helps you get the work right, run a research agent, the adversarial-reviewer agent on your own approach, or a recursive scoping pass on a task that turns out bigger than it looked. If a task needs a decision only the product owner can make, or meets a fork the plan did not foresee, do not guess: run sh \"$SB_PLUGIN/scripts/next-step.sh\" park \"<the question, its options, and what happens on each>\" and stop." ;;
    commit) prompt="Every task of the active gate in docs/plan.md is ticked, but files are not committed, and the red lane attacks only committed work. Commit the gate's work per the project's commit policy. Change nothing else, and do not run /serial-build:red or /serial-build:handoff in this session." ;;
    draft)
      if [ -z "$dry" ]; then
        started=$(sh "$SB_PLUGIN/scripts/plan-draft.sh" start "$gate" 2>&1) || { printf '%s\n' "$started"; exit 1; }
        dir=$(printf '%s\n' "$started" | sed -n 's/^  cd "\(.*\)" && claude .*/\1/p' | head -n 1)
        [ -d "$dir" ] || { printf 'advance: plan-draft.sh start did not name the draft worktree:\n%s\n' "$started"; exit 1; }
      fi
      prompt="/serial-build:gate --draft $gate" ;;
    *) prompt=$(field run) ;;
  esac
  prompt=$(with_standing "$prompt")
  n=$((n + 1))
  if [ -n "$dry" ]; then
    printf 'advance: would run %s for %s (%s):\n  %s %s -p "%s"\n' "$step" "$gate" "$why" "$claude" "${SB_CLAUDE_ARGS:-}" "$prompt"
    exit 0
  fi
  printf 'advance: step %s: %s for %s (%s)\n' "$n" "$step" "$gate" "$why"
  before= top_before= order_before=
  case "${SB_NEXT:+own}$step" in
    # Under the project's own command the step names are its own: every session is checked.
    own*|build|commit) before=$(owner_state) ;;
    # These sessions may write the plan's lower sections, never its top block.
    draft|approve|accept) ;;
    *) top_before=$(owner_state | grep '^docs/plan.md (a task') ;;
  esac
  # No session changes the standing order: only the owner gives, raises or withdraws it.
  [ -f "$order" ] && order_before=$(grep -v '^spent=' "$order" | sb_hash)
  spend_lines=$({ wc -l < "$(sb_spend_file)"; } 2>/dev/null || echo 0)
  progress_before=$(progress)
  run_step "$dir" "$prompt"; rc=$?
  # Anything the session started that keeps billing more than a dollar a day: the owner hears now.
  over=$(tail -n "+$((spend_lines + 1))" "$(sb_spend_file)" 2>/dev/null | awk -F '\t' '$4 == "per-day" && $3 + 0 > 1 { printf "%s%s ($%s/day)", (n++ ? "; " : ""), $5, $3 }')
  if [ -n "$over" ]; then
    printf 'advance: the %s session started something that bills every day: %s.\n' "$step" "$over"
    notify "The $step session for $gate started something that bills every day: $over. It counts against the budget until torn down."
  fi
  cost=$(cost_of "$log")
  if [ -n "$cost" ]; then
    spent=$(awk -v s="$spent" -v c="$cost" 'BEGIN { printf "%.4f", s + c }' | sed 's/0*$//; s/\.$//')
    printf 'advance: that session cost $%s; $%s so far, services and infrastructure included%s.\n' "$cost" "$(total)" "${budget:+, of \$$budget}"
    if [ -f "$order" ]; then
      sed "s/^spent=.*/spent=$spent/" "$order" > "$order.tmp" && mv "$order.tmp" "$order"
    fi
  elif [ -n "$budget" ]; then
    printf 'advance: stopped: the %s session reported no cost, so the budget of $%s cannot be kept. Its output is in %s; if SB_CLAUDE_ARGS chooses an output format, let the driver choose JSON.\n' "$step" "$budget" "$log"
    notify "The driver stopped: the $step session reported no cost, so the budget cannot be kept."; exit 1
  else
    printf 'advance: that session reported no cost.\n'
  fi
  if [ -n "$order_before" ] && [ "$(grep -v '^spent=' "$order" 2>/dev/null | sb_hash)" != "$order_before" ]; then
    printf 'advance: stopped for the owner: the %s session changed the standing order, which only the owner gives. Nothing more runs under it; give it again with --until if it should stand.\n' "$step"
    rm -f "$order"
    notify "The $step session for $gate changed the standing order; it is withdrawn until you give it again."; exit 2
  fi
  if [ -n "$top_before" ]; then
    top_after=$(owner_state | grep '^docs/plan.md (a task')
    [ "$top_after" = "$top_before" ] || before=$top_before
  fi
  if [ -n "$before" ]; then
    decided=$(owner_changes "$before" "$(owner_state)")
    if [ -n "$decided" ]; then
      mkdir -p "${hold%/*}" 2>/dev/null
      printf '%s\n' "$decided" > "$hold"
      printf 'advance: stopped for the owner: the %s session changed what only the owner decides, so nothing more runs until they have read it:\n%s\n' "$step" "$decided"
      [ "$rc" -eq 0 ] || printf 'advance: that session also exited with an error; its output is in %s\n' "$log"
      printf 'See the change with git diff and git status on docs/. When the owner has read it, start the driver again with --reviewed.\n'
      notify "The $step session for $gate changed what only you decide: $(printf '%s' "$decided" | tr '\n' ';')"; exit 2
    fi
  fi
  if [ -n "$timed_out" ]; then
    printf 'advance: stopped: the %s session for %s ran past %s seconds (SB_STEP_TIMEOUT) and was stopped. Its output is in %s\n' "$step" "$gate" "${SB_STEP_TIMEOUT:-7200}" "$log"
    notify "The $step session for $gate ran past its time limit and was stopped."; exit 1
  fi
  if [ "$rc" -ne 0 ]; then
    printf 'advance: stopped: the %s session exited with an error. Its output is in %s\n' "$step" "$log"
    tail -n 5 "$log" 2>/dev/null | sed 's/^/  /'
    notify "The $step step for $gate exited with an error."; exit 1
  fi
  # A gate just shipped: everything accepted so far can be released. The owner decides releases,
  # so this is a proposal they hear about, never a stop and never a tag.
  if [ -z "$SB_NEXT" ] && [ "$step" = accept ] && git rev-parse -q --verify HEAD >/dev/null 2>&1; then
    prevtag=$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || echo none)
    if proposal=$(sh "$SB_PLUGIN/scripts/release-check.sh" "$prevtag" 2>/dev/null); then
      ver=$(printf '%s\n' "$proposal" | sed -n 's/^version: //p')
      gates=$(printf '%s\n' "$proposal" | sed -n 's/^## \([^:]*\).*/\1/p' | tr '\n' ' ' | sed 's/ $//')
      printf 'advance: a release is ready to propose: %s, with %s. Run /serial-build:release to see it and decide.\n' "$ver" "$gates"
      notify "A release is ready to propose: $ver, with $gates. /serial-build:release shows it; nothing is tagged without your yes."
    fi
  fi
  if [ -z "$SB_NEXT" ] && [ "$step" = draft ] && ! sh "$SB_PLUGIN/scripts/plan-draft.sh" status "$gate" >/dev/null 2>&1; then
    printf 'advance: stopped: the draft session for %s ended without saving a plan. Its output is in %s\nDrop the unsaved draft before drafting again: sh "%s/scripts/plan-draft.sh" drop %s\n' "$gate" "$log" "$SB_PLUGIN" "$gate"
    notify "The draft session for $gate ended without saving a plan."; exit 1
  fi
  # A session that moved the work (a new commit, a task ticked) may be followed by another of
  # the same step, as a big build needs; one that moved nothing is not paid for again.
  [ "$(progress)" = "$progress_before" ] && seen="$seen$step:$gate|"
done

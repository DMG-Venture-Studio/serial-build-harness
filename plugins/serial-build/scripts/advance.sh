#!/bin/sh
# The driver: runs the loop's unattended steps one after another, each in its own
# headless Claude Code process (so each starts with a fresh context and nobody
# types /clear), and stops as soon as the next step needs the product owner.
# The owner starts it, or the session that approves a plan does (autostart.sh); a running
# driver never starts a second one.
#
#   advance.sh [--dry-run] [--max-steps N] [--reviewed] [--budget USD]
#   advance.sh --until <gate> [--said "<the owner's words>"] [--brief <path>] [--budget USD] [...]
#   advance.sh --order          print the standing order, if any
#   advance.sh --stop-order     withdraw it
#   advance.sh --taken          print every recommendation taken without the owner's answer
#   advance.sh --left           print the new files left untracked by rule
#
# --until records the owner's standing order to build until <gate> has shipped,
# and runs. While it stands (it outlives this run, until that gate ships or it is
# withdrawn), one owner step runs without them: approving a reviewed plan draft.
# A draft that says "Demo by: agent" is approved only when the order brief the
# owner confirmed (--brief: the file /serial-build:advance writes before an order,
# with each gate's expected output and whether the owner demos it) says so for
# that gate; one that says "Lane: short" (short-lane.sh reads the files it lists
# as only adding what the project's short lane allows) is approved, and later
# accepted, without the brief listing it. A gate whose approved plan says "Demo by: agent" has no demo, and
# needs no order to ship: once the red lane's record is clear it is accepted on
# its proofs (step accept, which runs /serial-build:handoff --by-proof; the done
# entry says so, and that the owner did not run it). What the order adds, for a
# gate its confirmed brief lists, is that the gate ships past a build's change to
# the docs the owner has not read yet (below). Every other owner step still stops
# it: a question, a red-lane choice, a demo that needs their judgement. The one
# demo the owner owes of a finished stage holds no gate: under the order the run
# goes on and its last line names what is owed; a plain run stops for it only
# where it would stop for the owner anyway, or where nothing is left to run.
#
# A draft is approved under the order when it raises no question for the owner, or
# when every question it raises carries a recommendation (lib.sh sb_plan_questions:
# "Recommendation:" in a new open question's bullet, or in the docs/open.md section
# of a blocking one). Each such question is taken on its recommendation, and the
# driver, not the session, records it once the plan is written: a line at the top
# of docs/plan.md, "Taken: <slug>: "<the recommendation>" ...", saying it was taken
# under the standing order of that date and not answered by the owner (a line a
# build may no more change than a recorded answer); the plan's blocking line, when
# a blocking question was taken, rewritten to "none (taken at approval: ...)", so
# the build does not wait on it; a commit of its own; and a line in the record
# --taken prints, kept after the order ends, so the owner finds each one and
# overrules it through /serial-build:intake. A question with no recommendation
# still stops the driver for the owner, and so does one marked "Owner only (<why>)"
# whatever it recommends: the marker for a question no recommendation settles,
# because it spends beyond the budget, destroys something or cannot be undone, or
# touches a floor (a hard rule of the project). The drafter writes the marker and
# the plan's reviewer checks it; this script only reads it.
#
# A project whose config says "autonomy": {"plans": "reviewed"} has that step run without an
# order, for every gate, by the same rule and with the same record ("Taken ... under the
# project's setting"); one that says "autonomy": {"demos": "agent"} has a "Demo by: agent"
# draft approved, and such a gate shipped on its proofs past an unread change to the docs,
# without a brief listing the gate. Both are the owner's choice of 2026-12-17, made in the
# config; next-step.sh says what each covers. The other stops stand.
# Spend means money a third party bills: infrastructure and services a session creates (a
# Railway service, a database, a domain) and paid APIs it calls, each recorded with
# next-step.sh spend before it is created. Claude Code sessions are NOT spend: headless claude
# runs on the owner's Claude login and bills nothing, so the driver never counts, caps or stops
# on them, whatever dollar figure the CLI prints. The budget (--budget, else
# "standing.spend_usd" in the config) is optional and bounds only that recorded spend: the
# driver stops before a step once it is reached. A budget of 0 is the same as none. With no budget, nothing billed is
# pre-approved, so a session that needs it parks the question for the owner.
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
# the red lane, the demo brief's refresh and the demo-runner's run for a gate the
# owner demos, shipping a "Demo by: agent" gate on its proofs, a tooling-fix pass)
# is run with:
#
#   claude -p "<the step's command>"
#
# It stops, saying why, when: the owner is needed (a plan to approve, a parked
# question, a red-lane choice, the demo of a gate or of a finished stage); nothing
# is left to run; the ledger
# calls again for a step that, in this run, ran and moved nothing (no new commit, no task
# ticked), so no fruitless step is paid for twice; a session exits non-zero, or runs past
# SB_STEP_TIMEOUT seconds (default 7200; 0 for none); a draft session ends
# without saving its plan; or the step limit is reached. The limit is --max-steps
# when given. Without it, a plain run stops after 12 steps, and a run under a
# standing order has no limit: the order runs until its gate ships or the owner is
# needed, and the other stops above still bound it.
#
# Plans are pulled forward while the current gate builds (draft-ahead.sh). Before every step,
# and before it stops, the driver starts the plans of the next gates drafting, each in its own
# drafting worktree (plan-draft.sh start) and its own background headless session, as many at
# once as this machine has room for: a core each, two kept for the driver's own step, no more than
# its idle cores under the current load, no more than the fleet's main.safe_to_start when `fleet
# status --json` gives one, and no more than "driver.draft_ahead" when the config sets it (0 is
# off). The gates are the next ones in roadmap order with no plan and no draft (with "lanes" on,
# those whose dependencies will be met soonest). When none is left, it writes the next one-line
# Later gate out ahead the same way, one at a time, since writing a gate out changes the shared
# roadmap; what that session commits is brought into the project between steps. These sessions
# are never steps: they are not counted against --max-steps, and none of them approves anything.
# A draft made ahead is approved as any other (the owner, a standing order, autonomy.plans), with
# one review pass on what changed since it was cut. When the step is for a gate a session started
# ahead is still drafting or writing out, the driver waits for it and asks again.
#
# A new file (untracked, not ignored) never stops the driver; it is handled by rule:
#   - one in the project's inbox ("inbox" in the config) is left alone, and no
#     session is asked about it;
#   - any other goes to the commit step, whose session commits it when it is the
#     gate's work under the project's commit policy;
#   - what that session leaves untracked is left where it is. Nothing is deleted,
#     moved or ignored. The driver records each as left untracked (lib.sh
#     sb_aside_file), after which no script of the plugin counts it as uncommitted
#     work, whatever its content becomes (a tool rewrites its output on every run),
#     so it holds neither the red lane nor the demo brief, and names each in the
#     run's last line. --left prints the record. A left file counts again once git
#     tracks it: the owner, or a session, adds it.
#
# A build session is told to park a question only the owner can answer, never
# to guess. That is an instruction, so the driver also checks what a build or
# commit session wrote, against what was on disk when the session started and
# whether or not the session ended well. If it changed the approved plan beyond
# ticking tasks and parking a question (a task, the acceptance, the proof, the
# attack list, a recorded answer), the red lane's record, a decision record, an
# open question, the glossary, the design, or the roadmap, the driver records a
# hold naming each one, and tells the owner. What the hold stops depends on what
# the change does, not only where it is:
#   - what the approved plan decides (its acceptance sentence, its Demo by line, a
#     recorded answer, changed at all; an attack, a proof, a task or an (owner) task
#     fewer), the red lane's record (what it found), any change to the plan's top
#     block by a session that is not a build or commit, or anything under a project's
#     own step command (whose step names do not say which step ships): everything
#     stops, before the red lane spends anything on the result, and nothing runs
#     until --reviewed;
#   - otherwise (a decision record, an open question, the glossary, the design, the
#     roadmap, or a build adjusting its own plan's means: a task reworded or added, a
#     figure recorded, a proof command replaced, a note): only acceptance waits, as
#     for a task marked (owner). The steps that
#     ship nothing (build, commit, the red lane and its fixer and, for a gate the
#     owner demos, the demo brief and the demo-runner's run) go on while the owner
#     is away, and the driver stops for them at the first step that is not one of
#     those. ship-gate.sh refuses the owner's own acceptance while the hold stands,
#     and a "Demo by: agent" gate, which would otherwise ship on its proofs with no
#     owner, stops for them to read the change (step unread). The one exception is
#     the owner's choice of 2026-12-07: under a standing order whose confirmed brief
#     lists such a gate, it is accepted on its proofs (step accept) and ships, and
#     the done entry lists the held changes under "Unread when accepted" for the
#     owner to read after the ship; that lifts the hold. If the owner's review
#     changes the code, the demo marks or the recorded pass of the proofs go stale
#     and the red verdict is recomputed by the rules that already hold; a change to
#     the docs alone leaves them standing.
# The owner reads first the changes the approved plan did not order: a new decision
# record whose slug the plan's top block names, and open questions removed whole
# from docs/open.md that the plan's top block names, are listed apart as ordered by
# the plan, and so is an existing decision record a task of the approved plan names, filled in
# (lines added, placeholders such as TBD replaced: the measured figure the task asked for). That split only orders the
# reading; both lists hold acceptance. Under "autonomy.hold_review": "agent" a hold made only of
# such task-named records is cleared with no review session (listed in hold-reviews.tsv). With
# "review": {"sized": true} as well, so is a change to the plan's top block that leaves every
# line of its structure as it was (plan_structure: the title, the acceptance, Demo by, each task's
# text, the proof, the attack list, Depends on, Decided, Covers, Lane, and every recorded answer):
# a record line, a figure or a note the build wrote in its own plan, held as "sized". With
# "autonomy": {"hold_new_records": false}, a new decision record that a task of the plan as it
# stood before the step names (by path or slug) is held as "newtask" and cleared the same way: the
# owner approved that task. A new record no task names still holds: a new record can settle a
# rule nobody asked for, which is what the hold is for. (A source under docs/decisions/sources/ is
# never held: it is the verbatim text a record quotes.)
# --reviewed says the owner has read the change. The hold is recorded in the
# repository's shared .git folder (lib.sh sb_review_hold), keyed by
# the project's physical path, so it survives a reboot and is the same whichever
# path the project is reached by; only a real run with --reviewed clears it, never a
# dry run (--reviewed --max-steps 0 clears it and runs nothing). A choice the session made only in
# code is not seen by this check; the demo brief lists those for the owner (see
# /serial-build:demo-brief).
#
# Environment:
#   SB_CLAUDE       the path of the Claude Code command (default: claude)
#   SB_CLAUDE_ARGS  extra arguments for every headless run, split on spaces. A
#                   headless run cannot answer a permission prompt, so say here how
#                   they are settled, for example:
#                     --permission-mode acceptEdits --permission-prompts none
#   SB_STEP_TIMEOUT seconds a session may run (default 7200; 0 for none). Each session's Bash
#                   tool may run a command in the foreground up to an hour, and up to this less
#                   ten minutes when it asks (BASH_DEFAULT_TIMEOUT_MS, BASH_MAX_TIMEOUT_MS; the
#                   owner's own values stand), and a build or commit session is told the limit.
#   Every session it starts has SB_STEP (its step) and SB_GATE (its gate) in its environment,
#   so a project's own write guard can tell the steps apart.
#   SB_DRAFT_AHEAD  the most plans drafted ahead at once, in place of "driver.draft_ahead"; 0 for
#                   none (see draft-ahead.sh, which also reads SB_FLEET).
#   SB_NOTIFY       "github" to comment the question on the gate's open GitHub issue, or
#                   a command run with sh when the driver stops for the owner,
#                   with SB_GATE, SB_STEP, and SB_ASK in its environment (for
#                   example, one that posts SB_ASK where the owner will see it).
#                   Unset: the stop is only printed.
#
# Each session runs with --output-format json: its reply goes into its log as text, and one line
# says what it used (turns, minutes, tokens by model, subagents included), also appended to
# usage.tsv beside the logs. The minutes and seconds there are the step's wall time, by the
# driver's clock. That measures; it is never a cost, and nothing counts or caps it.
# A stop for the owner is written to stops.tsv there too. When the run stops for the owner or with
# nothing left, it prints time-report.sh's one-paragraph summary of the last 7 days (where the
# drivers' time went), at most once a day for this checkout.
# Before the accept step the driver runs run-proofs.sh --plan itself, with no model, and gives
# the session the result; under "proofs": {"source": "ci"} it runs nothing, and the session is told
# that ship-gate.sh takes a green CI run on the pushed head commit instead. The config's "driver" keys, all optional, set each step's model
# ("models"), the only MCP servers its sessions load ("mcp_config"), and the command a build runs
# after each task to test only what it touched ("touched_tests"); see config.md.
#
# Exit 0: nothing is left to run, or a plan draft started elsewhere is still
# being written (it says which). 2: stopped for the owner. 1: stopped for any
# other reason (a repeated step, a failed session, an unsaved draft, the limit).
# Run from the project root. --dry-run prints the first step and runs nothing.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
# The version is written where the run is recorded (each step's log, usage.tsv, stops.tsv), not
# printed at the start, so the run's first line stays the step it took or the stop it made.
plugin_version=$(sb_plugin_version "$SB_PLUGIN"); plugin_version=${plugin_version:-unknown}
SB_ROOT=$(sb_project_root)
cd "$SB_ROOT" || exit 1
# total_since EPOCH: the third-party spend recorded since then, in dollars, trimmed.
total_since() { sb_spend_total "$1" | awk '{ printf "%.2f", $1 + 0 }' | sed 's/0*$//; s/\.$//'; }
usage() { printf 'advance: usage: advance.sh [--dry-run] [--max-steps N] [--reviewed] [--budget USD] [--until <gate> [--said "<words>"]] | --order | --stop-order | --taken | --left\n' >&2; exit 1; }
dry= max= reviewed= until= said= budget= show= brief=
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry=1 ;;
    --reviewed) reviewed=1 ;;
    --max-steps) [ $# -ge 2 ] || usage; max=$2; case "$max" in ''|*[!0-9]*) usage ;; esac; shift ;;
    --until) [ $# -ge 2 ] || usage; until=$2; shift ;;
    --said) [ $# -ge 2 ] || usage; said=$2; shift ;;
    --brief) [ $# -ge 2 ] || usage; brief=$2; shift ;;
    --budget) [ $# -ge 2 ] || usage; budget=$2; shift ;;
    --order|--stop-order|--taken|--left) show=$1 ;;
    # The skill's own words, should they reach the script: "until <gate>" is --until; "advise"
    # writes advice and runs nothing, so there is nothing here to do.
    until) [ $# -ge 2 ] || usage; until=$2; shift ;;
    advise) printf 'advance: "advise" is a mode of /serial-build:advance: it writes advice and runs nothing, so this script has nothing to run for it.\n' >&2; exit 1 ;;
    *) usage ;;
  esac
  shift
done
case "$budget" in ''|[0-9]*) ;; *) usage ;; esac
case "$budget" in *[!0-9.]*) usage ;; esac
sb_load_config || SB_CFG=
SB_ROOT=$(pwd)
SB_NEXT=$(sb_get "$SB_CFG" driver.next 2>/dev/null) || SB_NEXT=
order=$(sb_order_file)
# The recommendations taken at a plan's approval under a standing order, beside the order and
# kept after it ends: <epoch>TAB<YYYY-MM-DD>TAB<gate>TAB<question's slug>TAB<the recommendation>.
taken=${order##*/}; taken="${order%/*}/taken${taken#order}"
# taken_since EPOCH: those lines from EPOCH on, as the owner reads them.
taken_since() { [ -f "$taken" ] && awk -F '\t' -v s="$1" '$1 + 0 >= s + 0 { printf "%s  %s, %s: %s\n", $2, $3, $4, $5 }' "$taken"; }
if [ "$show" = --taken ]; then
  t=$(taken_since 0)
  if [ -n "$t" ]; then printf 'advance: recommendations taken at a plan'"'"'s approval under a standing order, which the owner did not answer (each is a "Taken:" line in that gate'"'"'s plan; overrule one through /serial-build:intake):\n%s\n' "$t"
  else echo "advance: no recommendation was taken without the owner's answer."; fi
  exit 0
fi
if [ "$show" = --left ]; then
  l=$(git -c core.quotePath=false ls-files --others --exclude-standard -- . 2>/dev/null | grep -xF -f "$(sb_aside_file)" 2>/dev/null)
  if [ -n "$l" ]; then printf 'advance: new files left untracked by rule (never deleted or ignored, and not counted as uncommitted work; commit, ignore or delete each when you like):\n%s\n' "$l"
  else echo "advance: no new file is left untracked by rule."; fi
  exit 0
fi
if [ "$show" = --stop-order ]; then
  if [ -f "$order" ]; then rm -f "$order"; echo "advance: the standing order is withdrawn; every owner step stops the driver again."; else echo "advance: there is no standing order."; fi
  exit 0
fi
if [ "$show" = --order ]; then
  if sb_order_live; then
    r=$(sb_spend_total "$(sed -n 's/^since=//p' "$order")" | sed 's/\.\{0,1\}0*$//; s/^$/0/')
    b=$(sed -n 's/^budget=//p' "$order")
    printf 'advance: standing order of %s: build until %s has shipped (%s). Third-party spend recorded under it (services, infrastructure, paid APIs; Claude sessions bill nothing and are not counted): $%s%s.\n' "$SB_ORDER_DATE" "$SB_ORDER_GATE" "$SB_ORDER_WORDS" "$r" "${b:+ of \$$b}"
    run=$(sb_spend_running); [ -n "$run" ] && printf 'Still billing:\n%s\n' "$run"
    t=$(taken_since "$(sed -n 's/^since=//p' "$order")")
    [ -n "$t" ] && printf 'Recommendations taken under it, which the owner did not answer (overrule one through /serial-build:intake):\n%s\n' "$t"
  else
    echo "advance: there is no standing order."
  fi
  exit 0
fi
[ -n "$budget" ] || budget=$(sb_get "$SB_CFG" standing.spend_usd 2>/dev/null) || budget=
# A budget of 0 pre-approves nothing, which is what no budget means: it is not a budget already
# reached, so it never stops a run that has recorded no spend.
budget=$(sb_spend_allowance "$budget")
if [ -n "$until" ]; then
  if [ -n "$SB_NEXT" ]; then
    [ "$(sb_next_gate "$until")" = pending ] \
      || { printf 'advance: %s is not a pending gate by the project'"'"'s own reckoning (%s gate %s); name the gate to build until.\n' "$until" "$SB_NEXT" "$until" >&2; exit 1; }
  else
    sb_roadmap_gate "$until" \
      || { printf 'advance: %s is not a gate in %s, written out or as a Later line; name the gate to build until.\n' "$until" "$(sb_roadmap_file)" >&2; exit 1; }
  fi
  # Giving the same order again (to raise its budget, say) keeps its start, so what was
  # recorded under it still counts.
  # The gates the confirmed brief leaves without a demo, accepted on their proofs: "Demo by: agent"
  # under its "## <gate>".
  demos=
  if [ -n "$brief" ]; then
    [ -f "$brief" ] || { printf 'advance: no order brief at %s.\n' "$brief" >&2; exit 1; }
    demos=$(awk '/^## / { g = substr($0, 4); sub(/[ \t].*/, "", g); next }
      { t = tolower($0); gsub(/^[ \t*]+/, "", t) }
      g != "" && t ~ /^demo by[*]*:[* \t]*agent/ { printf "%s ", g; g = "" }' "$brief" | sed 's/ $//')
  fi
  since=$(date +%s) prev=
  if sb_order_live && [ "$SB_ORDER_GATE" = "$until" ]; then
    since=$(sed -n 's/^since=//p' "$order"); since=${since:-0}; prev=$(total_since "$since")
  fi
  if [ -n "$dry" ] && [ ! -f "$order" ]; then
    # A dry run shows what the order would do, then leaves no order behind.
    trap 'rm -f "$order"' EXIT
  elif [ -n "$dry" ]; then
    cp "$order" "$order.dry" && trap 'mv "$order.dry" "$order"' EXIT
  fi
  mkdir -p "${order%/*}" 2>/dev/null
  printf 'gate=%s\ndate=%s\nwords=%s\nbudget=%s\nsince=%s\nbrief=%s\nagent_demos=%s\n' "$until" "$(sb_today)" "$(printf '%s' "${said:-build until $until}" | tr '\n' ' ')" "$budget" "$since" "$brief" "$demos" > "$order"
  if [ -n "$budget" ]; then _w="third-party spend (services, infrastructure, paid APIs) within \$$budget${prev:+, \$$prev already recorded under it}"
  else _w="no third-party spend pre-approved (no --budget or standing.spend_usd above 0), so anything billed is asked about first"; fi
  [ -n "$dry" ] || printf 'advance: standing order recorded: build until %s has shipped; %s. Claude sessions bill nothing and are never limited by it. Gates the confirmed brief leaves without a demo (Demo by: agent, accepted on their proofs): %s.\n' "$until" "$_w" "${demos:-none (no confirmed brief lists one)}"
fi
# Under a standing order its budget counts; otherwise this run's.
if sb_order_live; then budget=$(sb_spend_allowance "$(sed -n 's/^budget=//p' "$order")"); fi
# The step limit: --max-steps when given; without it, 12 for a plain run and none while a
# standing order stands (this run's or an earlier one's), which runs until its gate ships.
[ -n "$max" ] || { sb_order_live || max=12; }
# The third-party spend sessions recorded (next-step.sh spend), since the order began (or this
# run). Claude sessions are never in it: they bill nothing.
since=${SB_ADVANCE_SINCE:-$(date +%s)}
[ -f "$order" ] && since=$(sed -n 's/^since=//p' "$order") && since=${since:-0}
total() { total_since "$since"; }
# order_shipped: the order's gate has shipped, by the done record or by the project's own command.
order_shipped() {
  if [ -n "$SB_NEXT" ]; then [ "$(sb_next_gate "$SB_ORDER_GATE")" = shipped ]
  else _dv=$(sb_done_view); [ -f "$_dv" ] && grep -qx "## $SB_ORDER_GATE" "$_dv"; fi
}
# billing: the end-of-run line naming what still bills, so the owner hears of it afterwards.
billing() { _b=$(sb_spend_running | tr '\n' ';' | sed 's/;$//; s/;/; /g'); [ -z "$_b" ] || printf ' Still billing: %s.' "$_b"; }
# owed: the end-of-run words naming a finished stage whose demo the owner still owes; it holds no
# gate, so the driver never stops for it under an order, and says it where the run ends.
owed() { [ -z "$SB_NEXT" ] || return 0; _o=$(sh "$SB_PLUGIN/scripts/next-step.sh" owed 2>/dev/null | tr '\n' ' ' | sed 's/ $//'); [ -z "$_o" ] || printf ' %s' "$_o"; }
standing=$(sb_standing 2>/dev/null)
claude=${SB_CLAUDE:-claude}
statedir=$(sb_state_dir)
logs="$statedir/advance"
# The hold after an unreviewed change: one line per change, "planned<TAB>name" when the
# approved plan ordered it, "task<TAB>name" when a task of the approved plan names the decision
# record it edited (task_ordered), "sized<TAB>name" for a change to the plan's top block that keeps
# its structure under review.sized (plan_structure), "newtask<TAB>name" for a new decision record a
# task names under autonomy.hold_new_records false (new_record_tasked), else "unplanned<TAB>name"
# (a bare name, as 0.16.0 wrote it, counts as unplanned).
hold=$(sb_review_hold)
stamp=$(date +%Y%m%d-%H%M%S)
TAB=$(printf '\t')
# n counts the steps this run took; a hold review the run starts with, before its first step, is
# step 0 (its log is named with it).
gate=- step=- log= n=0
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
# plan_structure: of a plan's top block (stdin, as plan_scope prints it), the lines that say what
# the gate is and how it is proved: the title, each task line (ticks already evened out) with the
# lines indented under it (but a "Result" line a build writes under a task, and its own
# indented lines), the acceptance, Demo by, Depends on, Decided, Covers, Lane, Blocking
# open questions, every recorded answer (Answered:, Taken:), the Proof block with its Manual:
# lines, and the Tried to break list. What is left is the gate's record in its own plan (a
# measured figure, a note, a cost line), which review.sized lets a build change with no review.
plan_structure() {
  SB_TASK_RE=$SB_TASK_RE awk 'BEGIN { re = ENVIRON["SB_TASK_RE"] }
    { t = tolower($0); gsub(/^[ \t*]+/, "", t) }
    /^# / { on = ""; print; next }
    match($0, re) { on = "task"; print; next }
    t ~ /^(acceptance|demo by|depends on|decided|covers|lane|blocking open questions|answered|taken)[ \t*]*(\([^)]*\))?[ \t*]*:/ { on = "line"; print; next }
    t ~ /^proof/ { on = "proof"; print; next }
    t ~ /^manual[ \t*]*:/ { on = "proof"; print; next }
    t ~ /^tried to break/ { on = "try"; print; next }
    # A "Result (...)" or "Result:" line a build writes under a task, with the lines indented
    # under it, is the gate'"'"'s record: the task'"'"'s own line and its wrapped words stay structure.
    (on == "task" || on == "result") && /^[ \t]+[Rr]esult[ \t]*[(:]/ { on = "result"; next }
    on == "result" && /^[ \t]+[^ \t]/ { next }
    on == "proof" && /^(    |\t)/ { print; next }
    on == "try" && /^([-*+][ \t]|[ \t])/ { print; next }
    (on == "task" || on == "line") && /^[ \t]+[^ \t]/ { print; next }
    { on = "" }'
}
# plan_sized BEFORE AFTER: under "review": {"sized": true}, the change between two top blocks
# (raw, as plan_top prints them) kept every line of plan_structure: only the gate's own record in
# its plan moved, so the hold it raises needs no review.
plan_sized() {
  _sz=$(sb_flatten < "$SB_ROOT/.claude/serial-build.json" 2>/dev/null) && [ "$(sb_get "$_sz" review.sized 2>/dev/null)" = true ] || return 1
  [ "$(printf '%s\n' "$1" | plan_scope | plan_structure)" = "$(printf '%s\n' "$2" | plan_scope | plan_structure)" ]
}
# owner_state: one "name<TAB>checksum" line per thing only the owner (or, for the
# red record, only the red lane) changes, as it stands on disk now, committed or not.
owner_state() {
  { [ -d docs/decisions ] && find docs/decisions -type f ! -path 'docs/decisions/sources/*' 2>/dev/null
    sb_owner_files
    for _f in docs/glossary.md docs/design.md; do [ -f "$_f" ] && printf '%s\n' "$_f"; done
    sb_auto_hold
  } | LC_ALL=C sort -u | while IFS= read -r _f; do printf '%s\t%s\n' "$_f" "$(sb_sum "$_f")"; done
  if [ -f "$(sb_plan_file)" ]; then
    printf '%s\t%s\n' "$PLAN_TOP" "$(plan_scope < "$(sb_plan_file)" | sb_hash)"
    # A "Red skipped:" line (red-skip.sh, run by next-step.sh with no model) is no change to the
    # record: red-status.sh checks each skip's reason again every time, so it counts only while
    # that reason holds. A run, a finding, a demotion, a re-pin or a voided run still is.
    printf '%s (the red lane'"'"'s record, which only /serial-build:red writes)\t%s\n' "$(sb_red_file)" "$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$(sb_plan_view)" | grep -v -e "^TRIED$TAB" -e "^SKIP$TAB" | sb_hash)"
  else
    printf '%s (the plan itself)\tgone\n' "$(sb_plan_file)"
  fi
  # A project with its own step command reports, when asked "owner-state", what else only the
  # owner decides in its own files, one "name<TAB>checksum" line each (a section of a file the
  # plugin cannot read, say); a command that does not answer adds nothing.
  [ -z "$SB_NEXT" ] || sh -c "$SB_NEXT"' "$@"' sb owner-state 2>/dev/null | grep "$TAB"
}
# held_state: one "name<TAB>checksum" line per file "autonomy.hold" names, as it stands now.
held_state() { sb_auto_hold | while IFS= read -r _f; do printf '%s\t%s\n' "$_f" "$(sb_sum "$_f")"; done; }
# The plan's top block as owner_state names it, and the two names a build's change to it is
# held under: what a build may adjust in its own approved plan (held for acceptance), and what it
# may not (stops everything).
# plan_names sets both from the plan's file as lib.sh names it, before each step.
plan_names() {
  _pf=$(sb_plan_file)
  PLAN_TOP="$_pf (a task, the acceptance, the proof, the attack list, or a recorded answer; ticking and parking a question are not changes)"
  PLAN_SOFT="$_pf, its top block: a task reworded or added, a figure, a note, a proof replaced (the acceptance, Demo by, every attack, proof, task and recorded answer kept)"
}
plan_names
# plan_top: the top block of the plan as it stands, raw.
plan_top() { awk '/^## / { exit } { print }' "$(sb_plan_file)" 2>/dev/null; }
# plan_hard BEFORE AFTER: what a change between two top blocks did that only the owner decides,
# whatever a build meant by it, comma-separated; nothing when it only adjusted the plan's means.
# The acceptance sentence, the Demo by line and a recorded answer (an "Answered:" line, or a
# "Taken:" line the driver wrote at approval) may not change at all; an
# attack may not leave the Tried to break list; the proof commands (with Manual: lines), the
# tasks, and the tasks marked (owner) may not grow fewer.
plan_hard() {
  B=$1 A=$2 SB_TASK_RE=$SB_TASK_RE awk '
    # read TEXT SIDE: one top block into the arrays, keyed by SIDE ("b" before, "a" after). An
    # attack is a bullet of the Tried to break list with its indented continuation lines.
    function keep(side) { if (cur != "") att[side, cur] = 1; cur = "" }
    function read(text, side,   n, i, l, t, r, on) {
      n = split(text, line, "\n"); on = ""; cur = ""
      for (i = 1; i <= n; i++) {
        l = line[i]; sub(/[ \t]+$/, "", l); t = tolower(l); gsub(/^[ \t*]+/, "", t)
        if (l == "") continue
        if (on == "try" && l ~ /^[-*+][ \t]/) { keep(side); cur = l; sub(/^[-*+][ \t]+/, "", cur); continue }
        if (on == "try" && l ~ /^[ \t]/ && cur != "") { sub(/^[ \t]+/, "", l); cur = cur " " l; continue }
        if (on == "proof" && l ~ /^(    |\t)/) { proofs[side]++; continue }
        keep(side); on = ""
        if (l ~ /^Tried to break/) { on = "try"; continue }
        if (l ~ /^Proof/) { on = "proof"; continue }
        if (l ~ /^Manual:/) proofs[side]++
        if (l ~ /^Acceptance:/) acc[side] = acc[side] l "\n"
        if (t ~ /^demo by[*]*:/) demo[side] = demo[side] t "\n"
        if (t ~ /^lane[*]*:/) lane[side] = lane[side] t "\n"
        if (t ~ /^(answered|taken):/) ans[side] = ans[side] l "\n"
        if (match(l, ENVIRON["SB_TASK_RE"])) { tasks[side]++; r = substr(l, RLENGTH + 1); sub(/^[ \t]+/, "", r); if (r ~ /^\(owner\)/) owner[side]++ }
      }
      keep(side)
    }
    BEGIN {
      read(ENVIRON["B"], "b"); read(ENVIRON["A"], "a")
      if (acc["b"] != acc["a"]) why = why ", the acceptance"
      if (demo["b"] != demo["a"]) why = why ", the Demo by line"
      # The lane is approved with the plan. The one change a script makes to it, never a session,
      # is the promotion next-step.sh writes when the diff is no longer short; that asks for more
      # (the full red lane and the demo), so it is not the owner'"'"'s to re-read.
      if (lane["b"] != lane["a"] && lane["a"] !~ /^lane[*]*:[* \t]*full \(promoted at [0-9a-f]+: /) why = why ", the Lane line"
      if (ans["b"] != ans["a"]) why = why ", a recorded answer"
      for (k in att) { split(k, p, SUBSEP); if (p[1] == "b" && !(("a", p[2]) in att)) gone = 1 }
      if (gone) why = why ", an attack removed from Tried to break"
      if (proofs["a"] + 0 < proofs["b"] + 0) why = why ", a proof removed"
      if (tasks["a"] + 0 < tasks["b"] + 0) why = why ", a task removed"
      if (owner["a"] + 0 < owner["b"] + 0) why = why ", an (owner) task made the builder'"'"'s"
      if (why != "") print substr(why, 3)
    }'
}
# owner_changes BEFORE AFTER: the names whose line differs, was added, or is gone.
owner_changes() {
  { printf '%s\n' "$1" | sed '/^$/d' | sed "s/^/B$TAB/"; printf '%s\n' "$2" | sed '/^$/d' | sed "s/^/A$TAB/"; } | awk -F '\t' '
    $1 == "B" { b[$2] = $3 } $1 == "A" { a[$2] = $3 }
    END { for (k in b) if (!(k in a) || a[k] != b[k]) print k; for (k in a) if (!(k in b)) print k }' | LC_ALL=C sort -u
}
# hard_hold: the hold stops every step, not only acceptance: it names what the approved plan
# decides (its acceptance, Demo by, an attack, a proof, a task or a recorded answer) or the red
# lane's record, or the project names its own steps, so which of them ships is unknown.
hard_hold() {
  [ -f "$hold" ] || return 1
  [ -z "$SB_NEXT" ] || return 0
  sb_hold_hard "$hold"
}
# hold_lists: the held changes, those the approved plan did not order first.
hold_lists() {
  awk -F '\t' '{ if (NF > 1 && ($1 == "planned" || $1 == "task" || $1 == "sized" || $1 == "newtask")) p = p $NF "\n"; else u = u $NF "\n" }
    END { if (u != "") printf "Not in the approved plan (read these first):\n%s", u
          if (p != "") printf "Ordered by the approved plan:\n%s", p }' "$hold"
}
# hold_where: for each file the hold names, the commits since the hold's base that changed it
# (short hash and subject, newest first, at most five) and whether it has changes not committed,
# so whoever reads the hold sees which commit made each change without reading the scripts.
hold_where() {
  [ -f "$hold" ] || return 0
  _hb=$(cat "$hold.base" 2>/dev/null); git rev-parse -q --verify "${_hb:-none}^{commit}" >/dev/null 2>&1 || _hb=
  awk -F '\t' '{ p = $NF; sub(/ \(.*$/, "", p); sub(/, .*$/, "", p); if (p != "" && !(p in s)) { s[p] = 1; print p } }' "$hold" | while IFS= read -r _hp; do
    [ -e "$_hp" ] || [ -n "$_hb" ] || continue
    _hc=
    [ -z "$_hb" ] || _hc=$(git log --format='%h %s' -n 5 "$_hb..HEAD" -- "$_hp" 2>/dev/null | awk '{ printf "%s%s", (NR > 1 ? "; " : ""), $0 }')
    _hu=; [ -n "$(git status --porcelain -- "$_hp" 2>/dev/null)" ] && _hu="changes not committed"
    [ -n "$_hc$_hu" ] || continue
    printf '  %s: %s%s%s\n' "$_hp" "${_hc:+made by }$_hc" "${_hc:+${_hu:+; }}" "$_hu"
  done
}
hold_where_text() { _hw=$(hold_where); [ -z "$_hw" ] || printf 'Where each change came from:\n%s\n' "$_hw"; }
# hold_line: the same on one line, for SB_NOTIFY.
hold_line() { hold_lists | tr '\n' ';' | sed 's/:;/: /g; s/;$//; s/;/; /g'; }
# names_slug TEXT SLUG: TEXT names SLUG as a whole word. A slug is lower case, digits and dashes.
names_slug() {
  T=$1 S=$2 awk 'BEGIN { s = ENVIRON["S"]; exit !(s ~ /^[a-z0-9][a-z0-9-]*$/ && ENVIRON["T"] ~ ("(^|[^a-z0-9-])" s "([^a-z0-9-]|$)")) }'
}
# ordered NAME: the approved plan ordered this change of the step that just ran: a decision
# record new in it whose slug (its file name less the date in front) the plan's top block names,
# or the open questions changed only by removing whole questions the plan's top block names (where
# each question is a file of its own, that file removed). Reads
# what the step started from: before (owner_state) and open_before (the open questions).
ordered() {
  _top=$(plan_top); _of=$(sb_open_file)
  case "$1" in
    docs/decisions/*/*) return 1 ;;
    docs/decisions/*.md)
      [ -f "$1" ] || return 1
      printf '%s\n' "$before" | grep -q "^$1$TAB" && return 1
      _s=${1##*/}; _s=$(printf '%s' "${_s%.md}" | sed 's/^[0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}-//')
      names_slug "$_top" "$_s" ;;
    "$_of")
      [ -f "$_of" ] && [ -n "$open_before" ] || return 1
      OB=$open_before T=$_top awk '
        function named(s) { return s ~ /^[a-z0-9][a-z0-9-]*$/ && ENVIRON["T"] ~ ("(^|[^a-z0-9-])" s "([^a-z0-9-]|$)") }
        { a[++na] = $0; if ($0 ~ /^## /) now[substr($0, 4)] = 1 }
        END {
          nb = split(ENVIRON["OB"], b, "\n")
          for (i = 1; i <= nb; i++) if (b[i] ~ /^## /) { s = substr(b[i], 4); if (!(s in now)) { if (!named(s)) exit 1; gone[s] = 1; n++ } }
          if (!n) exit 1
          # What was there less the questions removed must be what is there now, blank lines aside.
          for (i = 1; i <= nb; i++) { if (b[i] ~ /^## /) skip = (substr(b[i], 4) in gone); if (!skip && b[i] ~ /[^ \t]/) x = x b[i] "\n" }
          for (i = 1; i <= na; i++) if (a[i] ~ /[^ \t]/) y = y a[i] "\n"
          exit !(x == y)
        }' "$_of" ;;
    # One file per question: the question's own file, there when the step started and gone now.
    *) _q=$(sb_open_slug "$1") || return 1
      [ ! -e "$1" ] && printf '%s\n' "$before" | grep -q "^$1$TAB" && names_slug "$_top" "$_q" ;;
  esac
}
# task_ordered NAME: a task of the plan as approved (its top block before the step: plan_before)
# names this decision record, which the step filled in: a record (docs/decisions/*.md, not in a
# subfolder) that was there before the step, in the commit the step started from (head_before),
# and is still there, with every line it had then kept as it was, but a line holding a
# placeholder (TBD, TODO, pending, to be measured, <...>), which may be replaced. A rewrite of what
# the record decided is never such an edit: the plan orders a new record, not an edit. A task names it by its path
# or by its slug (its file name less the date in front), as a whole word, on the task's line or
# the lines indented under it. Filling in a figure or a line the plan asked for in a record is
# such an edit; the owner approved it with the plan, so under "autonomy.hold_review" it is
# cleared without a review (agent_review). Without that setting it holds acceptance for the
# owner to read, listed with what the plan ordered.
task_ordered() {
  [ -n "${plan_before:-}" ] && [ -f "$1" ] || return 1
  case "$1" in docs/decisions/*/*) return 1 ;; docs/decisions/*.md) ;; *) return 1 ;; esac
  printf '%s\n' "$before" | grep -q "^$1$TAB" || return 1
  printf '%s\n' "$before" | grep -q "^$1${TAB}gone$" && return 1
  _was=$(git show "$head_before:./$1" 2>/dev/null) || return 1
  # Only added lines and filled placeholders: every line the record had is still there as it was,
  # but one that held a placeholder (TBD, TODO, pending, to be measured, unmeasured, <...>).
  _lost=$(printf '%s\n' "$_was" | awk 'NF { sub(/[ \t]+$/, ""); print }' | while IFS= read -r _h; do
    awk -v h="$_h" '{ sub(/[ \t]+$/, "") } $0 == h { f = 1; exit } END { exit !f }' "$1" && continue
    printf '%s\n' "$_h" | grep -qiE 'TBD|TODO|pending|to be (measured|filled|recorded)|unmeasured|<[^>]+>' || printf '%s\n' "$_h"
  done)
  [ -z "$_lost" ] || return 1
  task_names "$1"
}
# task_names NAME: a task of the plan as approved (plan_before: its task lines and the lines
# indented under them) names the decision record NAME, by its path or by its slug (its file name
# less the date in front), as a whole word.
task_names() {
  [ -n "${plan_before:-}" ] || return 1
  _tasks=$(printf '%s\n' "$plan_before" | SB_TASK_RE=$SB_TASK_RE awk '
    match($0, ENVIRON["SB_TASK_RE"]) { on = 1; print; next }
    on && /^[ \t]+[^ \t]/ && $0 !~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]/ { print; next }
    { on = 0 }')
  [ -n "$_tasks" ] || return 1
  if T=$_tasks P=$1 awk 'BEGIN { t = ENVIRON["T"]; p = ENVIRON["P"]
      while ((i = index(t, p)) > 0) { a = substr(t, i - 1, 1); b = substr(t, i + length(p), 1)
        if ((i == 1 || a !~ /[A-Za-z0-9._\/-]/) && b !~ /[A-Za-z0-9_\/-]/) exit 0
        t = substr(t, i + length(p)) }
      exit 1 }'; then return 0; fi
  _s=${1##*/}; _s=$(printf '%s' "${_s%.md}" | sed 's/^[0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}-//')
  names_slug "$_tasks" "$_s"
}
# new_record_tasked NAME: under "autonomy": {"hold_new_records": false}, NAME is a decision record
# (docs/decisions/*.md, not in a subfolder) that the step added, there now and not before it, and
# a task of the plan as approved names it (task_names). The owner approved the task that orders it;
# a new record no task names still holds, since a record can settle a rule nobody asked for.
new_record_tasked() {
  [ "$(_sb_auto hold_new_records)" = false ] || return 1
  case "$1" in docs/decisions/*/*) return 1 ;; docs/decisions/*.md) ;; *) return 1 ;; esac
  [ -f "$1" ] || return 1
  printf '%s\n' "$before" | grep -q "^$1$TAB" && ! printf '%s\n' "$before" | grep -q "^$1${TAB}gone$" && return 1
  task_names "$1"
}
# progress: the commit checked out, the plan's open tasks, and the new files left untracked by
# rule (a commit session that only left files moved the work: the ledger no longer waits on
# them), so a step's progress can be told.
progress() { printf '%s %s %s' "$(git rev-parse -q --verify HEAD 2>/dev/null)" "$([ -f "$(sb_plan_file)" ] && sb_unticked < "$(sb_plan_file)" | grep -c .)" "$([ -f "$aside" ] && grep -c . "$aside")"; }
# The rule for new files (see the top of this file). new_files: the project's untracked files that
# are not ignored and not already left alone, one per line.
aside=$(sb_aside_file)
left_run=
new_files() { git -c core.quotePath=false ls-files --others --exclude-standard -- . "$SB_NOT_WORKTREES" "$SB_NOT_LOCAL" 2>/dev/null | sb_drop_local | sb_drop_aside; }
# leave LIST: records each file of LIST (one per line) as left untracked. Nothing is deleted,
# moved or ignored.
leave() {
  mkdir -p "${aside%/*}" 2>/dev/null
  printf '%s\n' "$1" >> "$aside"
  left_run="$left_run$1
"
}
# left_summary: the run's last line, when it left any: the owner hears of each file by name.
left_summary() {
  [ -z "$left_run" ] || printf 'advance: new files left untracked in this run, by rule (not the gate'"'"'s work by the commit session'"'"'s reading, or in the inbox; never deleted or ignored, and no longer counted as uncommitted work; commit, ignore or delete each when you like): %s\n' "$(printf '%s' "$left_run" | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//')"
}
# record_taken: after an approval that took recommendations (take_rows, from the draft): writes
# each as a "Taken:" line under the plan's title, rewrites the plan's blocking line when a
# blocking question was taken, commits the plan alone, and adds each to the --taken record.
record_taken() {
  _pf=$(sb_plan_file)
  if sb_order_live; then _under="the standing order of $SB_ORDER_DATE" _short="the standing order" _yours="your standing order"
  else _under="the project's setting autonomy.plans = reviewed, on $(sb_today)" _short="the project's setting autonomy.plans" _yours="the project's setting autonomy.plans"; fi
  _lines=$(printf '%s\n' "$take_rows" | awk -F '\t' -v d="$_under" '{ printf "Taken: %s: \"%s\" Taken on its recommendation under %s; not answered by the owner, who may overrule it through /serial-build:intake.\n", $3, $6, d }')
  _blocking=$(printf '%s\n' "$take_rows" | awk -F '\t' '$2 == "blocking" { printf "%s%s", (n++ ? ", " : ""), $3 }')
  # The whole list is replaced, every line of it (lib.sh sb_blocking_items: wrapped or bulleted).
  _span=$(sb_blocking_items < "$_pf" | awk -F '\t' '$1 == "SPAN" { print $2 " " $3; exit }')
  L=$_lines B=$_blocking awk -v a="${_span% *}" -v b="${_span#* }" '
    BEGIN { n = split(ENVIRON["L"], line, "\n") }
    ENVIRON["B"] != "" && a != "" && FNR == a + 0 { print "Blocking open questions: none (taken at approval: " ENVIRON["B"] ")"; next }
    ENVIRON["B"] != "" && a != "" && FNR > a + 0 && FNR <= b + 0 { next }
    /^## / { body = 1 }
    !put && /^# / { print; for (i = 1; i <= n; i++) if (line[i] != "") { print ""; print line[i] } put = 1; next }
    { print }' "$_pf" > "$_pf.sb-tmp" && mv "$_pf.sb-tmp" "$_pf"
  if git rev-parse -q --verify HEAD >/dev/null 2>&1; then
    git add -- "$_pf" && git commit -q -m "serial-build: recommendations taken at approval of $gate" -- "$_pf" \
      || echo "advance: the Taken lines are written in $_pf but could not be committed; the next commit carries them."
  fi
  mkdir -p "${taken%/*}" 2>/dev/null
  printf '%s\n' "$take_rows" | awk -F '\t' -v e="$(date +%s)" -v d="$(sb_today)" -v g="$gate" '{ printf "%s\t%s\t%s\t%s\t%s\n", e, d, g, $3, $6 }' >> "$taken"
  _names=$(printf '%s\n' "$take_rows" | awk -F '\t' '{ printf "%s%s", (n++ ? ", " : ""), $3 }')
  printf 'advance: the plan for %s was approved under %s with %s recommendation(s) taken that the owner did not answer: %s. Each is a "Taken:" line at the top of %s and in advance.sh --taken; the owner overrules one through /serial-build:intake.\n' "$gate" "$_short" "$(printf '%s\n' "$take_rows" | grep -c .)" "$_names" "$_pf"
  notify "The plan for $gate was approved under $_yours, taking its recommendation on each question you did not answer: $_names. Each is a \"Taken:\" line at the top of $_pf; overrule one through /serial-build:intake."
}
# The flags the driver adds to a step's session, after its prompt. Each gives way to the same flag
# in SB_CLAUDE_ARGS, the owner's own arguments for this run, which then decide it.
# has_arg FLAG: SB_CLAUDE_ARGS already passes FLAG.
has_arg() { case " ${SB_CLAUDE_ARGS:-} " in *" $1 "*|*" $1="*) return 0 ;; esac; return 1; }
# step_model: the model "driver.models" names for this step (by the step's name, else "default");
# nothing when it names none, and the session runs on the CLI's own default, as before.
step_model() {
  has_arg --model && return 0
  sb_get "$SB_CFG" "driver.models.$step" 2>/dev/null || sb_get "$SB_CFG" driver.models.default 2>/dev/null || return 0
}
# step_mcp: the MCP config file "driver.mcp_config" names, absolute, for --strict-mcp-config: the
# session then loads only the servers it lists (not the project's .mcp.json, the plugins' or the
# claude.ai connectors), so it does not carry every other server's tool list in every turn. "" is
# none at all. Unset, or a file that is gone (said once), loads what a session loads by default.
step_mcp() {
  has_arg --mcp-config && return 0
  _m=$(sb_get "$SB_CFG" driver.mcp_config 2>/dev/null) || return 0
  if [ -z "$_m" ]; then printf '%s\n' '{"mcpServers":{}}'; return 0; fi
  case "$_m" in /*) ;; *) _m="$SB_ROOT/$_m" ;; esac
  if [ -f "$_m" ]; then printf '%s\n' "$_m"
  elif [ -z "$mcp_said" ]; then mcp_said=1; printf 'advance: driver.mcp_config names %s, which is not there, so sessions load every MCP server, as without it.\n' "$_m" >&2; fi
}
mcp_said=
# The Bash tool's timeouts in a step's session. At its default of two minutes a test suite moves to
# the background, and the session then spends turn after turn polling it; these let a command run
# in the foreground for up to an hour by default, and up to the step's own limit when it asks,
# less ten minutes to commit. The owner's own values, when set, stand.
step_limit=${SB_STEP_TIMEOUT:-7200}
case "$step_limit" in ''|*[!0-9]*) step_limit=7200 ;; esac
bash_max=7200
[ "$step_limit" -gt 0 ] && bash_max=$((step_limit > 1200 ? step_limit - 600 : step_limit / 2))
bash_default=$((bash_max < 3600 ? bash_max : 3600))
# limit_words: what a build or commit session is told of its time limit, so it commits as it goes.
# (The other steps' prompts are slash commands, where trailing words become the skill's arguments.)
limit_words() {
  [ "$step_limit" -gt 0 ] || return 0
  printf ' This session is stopped after %s minutes; work not committed by then is left for the next session, so commit each task as it is done.' "$((step_limit / 60))"
}
# run_step DIR PROMPT: one headless session in DIR; its output goes to a log. The session is
# never capped or charged against the budget: on the owner's Claude login it bills nothing. What
# it used is recorded (usage_line), never counted against anything.
run_step() {
  mkdir -p "$logs" && : >> "$logs/stops.tsv"
  log="$logs/$stamp-$n-$step.log"
  printf 'advance: serial-build %s, step %s (%s) for %s\n' "$plugin_version" "$n" "$step" "$gate" > "$log"
  _model=$(step_model) _mcp=$(step_mcp)
  # The step's time is taken by this clock: a session resumed by its background work reports only
  # the last stretch of it as its duration.
  _start=$(date +%s)
  # shellcheck disable=SC2086
  # The session knows its step and gate (SB_STEP, SB_GATE), so a project's own write guard can
  # tell a build from an acceptance. claude -p stops a session's background tasks 10 minutes after
  # its last turn unless CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS is 0, and a red session ends its turn
  # while its red-breaker agents run in the background: so the session waits for them, bounded by
  # SB_STEP_TIMEOUT below (a value the caller set is kept).
  (cd "$1" && set -f \
    && SB_STEP=$step SB_GATE=$gate && export SB_STEP SB_GATE \
    && export CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS="${CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS:-0}" \
    && export BASH_DEFAULT_TIMEOUT_MS="${BASH_DEFAULT_TIMEOUT_MS:-$((bash_default * 1000))}" BASH_MAX_TIMEOUT_MS="${BASH_MAX_TIMEOUT_MS:-$((bash_max * 1000))}" \
    && set -- ${SB_CLAUDE_ARGS:-} -p "$2" \
    && { has_arg --output-format || set -- "$@" --output-format json; } \
    && { [ -z "$_model" ] || set -- "$@" --model "$_model"; } \
    && { [ -z "$_mcp" ] || set -- "$@" --strict-mcp-config --mcp-config "$_mcp"; } \
    && exec "$claude" "$@") > "$log.out" 2>> "$log" < /dev/null &
  _pid=$!
  # A session that hangs is stopped after SB_STEP_TIMEOUT seconds; stock macOS has no timeout(1).
  _limit=${SB_STEP_TIMEOUT:-7200} _t=0 timed_out=
  if [ "$_limit" -gt 0 ] 2>/dev/null; then
    while kill -0 "$_pid" 2>/dev/null; do
      sleep 1; _t=$((_t + 1))
      if [ "$_t" -ge "$_limit" ]; then timed_out=1; kill -TERM "$_pid" 2>/dev/null; sleep 5; kill -KILL "$_pid" 2>/dev/null; break; fi
    done
  fi
  wait "$_pid"; _rc=$?
  _wall=$(($(date +%s) - _start))
  usage_line "$_wall"
  return $_rc
}
# usage_line SECONDS: the step took SECONDS of wall time. The session printed its result as JSON
# (--output-format json): its reply goes into the log as text, as before, and one line says what
# the step used: turns, minutes (and the session's own figure, when it is over a minute short of
# them), and tokens by model (uncached input, cache writes, cache reads, output), subagents
# included. That line is printed, added to the log, and appended to usage.tsv beside the logs. It
# measures, for tuning steps and models against the usage limit; it is no cost, and nothing
# counts, caps or stops on it. Output that is not such a result goes into the log as it is. Every
# session leaves at least one row, so its time is not lost: with no result (stopped, killed,
# crashed) or no tokens in it, the model is "-" and the tokens are zero.
usage_line() {
  _turns=0 _rows=
  _last=$(sed -n '$p' "$log.out" 2>/dev/null)
  if [ -n "$_last" ] && _flat=$(printf '%s\n' "$_last" | sb_flatten 2>/dev/null) && [ "$(sb_get "$_flat" type 2>/dev/null)" = result ]; then
    sed '$d' "$log.out" >> "$log"
    { sb_get "$_flat" result; echo; } >> "$log" 2>/dev/null
    _turns=$(sb_get "$_flat" num_turns 2>/dev/null) || _turns=0
    _ms=$(sb_get "$_flat" duration_ms 2>/dev/null) || _ms=
    _own=$(awk -v w="$1" -v ms="$_ms" 'BEGIN { if (ms != "" && w - ms / 1000 > 60) printf " (the session itself reported %d min)", (ms + 30000) / 60000 }')
    # One row per model: <model> <in> <cache write> <cache read> <out>; modelUsage includes
    # subagents, the top-level usage only the main loop, so it is the fallback.
    _rows=$(printf '%s\n' "$_flat" | awk -F '\t' '
      $1 ~ /^modelUsage\./ { k = substr($1, 12); f = k; sub(/.*\./, "", f); m = substr(k, 1, length(k) - length(f) - 1)
        if (!(m in seen)) { seen[m] = 1; at[++n] = m } v[m, f] = $2 + 0 }
      $1 ~ /^usage\.(input_tokens|cache_creation_input_tokens|cache_read_input_tokens|output_tokens)$/ { u[substr($1, 7)] = $2 + 0; hu = 1 }
      END { if (n) for (i = 1; i <= n; i++) { m = at[i]; printf "%s %d %d %d %d\n", m, v[m, "inputTokens"], v[m, "cacheCreationInputTokens"], v[m, "cacheReadInputTokens"], v[m, "outputTokens"] }
            else if (hu) printf "- %d %d %d %d\n", u["input_tokens"], u["cache_creation_input_tokens"], u["cache_read_input_tokens"], u["output_tokens"] }')
    _words=$(printf '%s\n' "$_rows" | awk 'NF == 5 { printf "%s%s %s / %s / %s / %s", (n++ ? "; " : ""), $1, $2, $3, $4, $5 }')
    printf 'advance: the %s session for %s used %s turns over %s min%s; tokens by model (uncached in / cache write / cache read / out): %s. It measures use; nothing counts or caps it.\n' \
      "$step" "$gate" "$_turns" "$(( ($1 + 30) / 60 ))" "$_own" "${_words:-none reported}" | tee -a "$log"
  else
    cat "$log.out" >> "$log" 2>/dev/null
  fi
  printf '%s\n' "${_rows:-- 0 0 0 0}" | awk -v e="$(date +%s)" -v d="$(sb_today)" -v g="$gate" -v s="$step" -v t="$_turns" -v sec="$1" \
    -v pv="$plugin_version" 'NF == 5 { printf "%s\t%s\t%s\t%s\t%s\t%s\t%d\t%s\t%s\t%s\t%s\t%s\n", e, d, g, s, $1, t, sec, $2, $3, $4, $5, pv }' >> "$logs/usage.tsv"
  rm -f "$log.out"
}
# touched_words: the build prompt's sentence on tests, where the project names a command that runs
# only the tests of what changed ("driver.touched_tests"): run it after each task, and the whole
# suite once, when every task is ticked. Without it the prompt says nothing of tests, as before.
touched_words() {
  _tt=$(sb_get "$SB_CFG" driver.touched_tests 2>/dev/null) && [ -n "$_tt" ] || return 0
  printf ' After each task, run only the tests of what it touched, with: %s; and when every task is ticked, run the full suite once before you finish.' "$_tt"
}
# The standing approvals, appended to a session's prompt so it acts on them without asking, where
# the session-start hook does not already list them: a project whose hooks are off ("hooks":
# false), and a draft, whose worktree the hook tells only that it is one. Elsewhere the hook's copy
# is the one, so the list is not carried twice in every turn.
with_standing() {
  if [ -n "$standing" ] && { [ "$step" = draft ] || ! sb_hooks_on; }; then
    printf '%s\n\nThe owner has approved these in advance; do them without asking, and report what you did:\n%s' "$1" "$standing"
  else
    printf '%s' "$1"
  fi
}

# hold_verdict LOG: the hold reviewer's verdict in its log, read tolerantly: a line saying "Hold
# review" then ":" or a dash, then "clear" (or "cleared") or "owner" (or "held", "hold", "stands"),
# in any case, with markdown emphasis, code marks, a bullet or a quote mark around it and
# punctuation after it, anywhere in the reply. Prints "Hold review: clear" when every such line
# clears; "Hold review: owner: <why>" when any line returns it to the owner (a reply that says both
# is not a clearing); nothing when there is no verdict line.
hold_verdict() {
  [ -f "$1" ] || return 0
  LC_ALL=C awk '
    function judge(l,   t, r, w, why) {
      gsub(/[*_`>"]/, "", l); gsub("\342\200\224", "-", l); gsub("\342\200\223", "-", l)
      t = tolower(l)
      if (!match(t, /hold[ \t]+review[ \t]*(:|-+)[ \t]*/)) return
      r = substr(l, RSTART + RLENGTH); w = tolower(r)
      if (w ~ /^clear(ed)?([^a-z]|$)/) { c++; return }
      if (w ~ /^(owner|held|hold|stands)([^a-z]|$)/) { why = r; sub(/^[A-Za-z]+[ \t]*[:-]*[ \t]*/, "", why); sub(/[ \t]+$/, "", why); last = why; o++ }
    }
    # A reply left as one JSON line keeps its line breaks as \n: each part is a line of its own.
    { n = split($0, part, /\\n/); for (i = 1; i <= n; i++) judge(part[i]) }
    END { if (o) printf "Hold review: owner: %s\n", (last == "" ? "(no reason given)" : last); else if (c) print "Hold review: clear" }' "$1"
}
# answer_lines: the recorded answers of a plan's top block (stdin): each "Answered:" or "Taken:"
# line, trailing spaces dropped, as plan_hard reads them.
answer_lines() { awk '{ l = $0; sub(/[ \t]+$/, "", l); t = tolower(l); gsub(/^[ \t*]+/, "", t) } t ~ /^(answered|taken):/ { print l }'; }
# taken_added: the plan's top block changed since the hold began (hold.base) only by adding
# Taken: lines, the plan's own recommendation taken on a question raised during the build, which
# under autonomy.plans = reviewed the agent hold review may weigh. Status 0 when it did; else
# prints why not. Not when: autonomy.plans is not reviewed; the plan changed in anything else
# plan_hard names; an Answered: line was added, changed or removed; a Taken: line that was there
# changed or went; the question an added line answers (its own words, an "Ask first:" line the
# change removed, or the open question its slug names) is marked Owner only; or the line or that
# question names one of autonomy.owner_reasons.
taken_added() {
  [ "$(_sb_auto plans)" = reviewed ] || { echo "autonomy.plans is not reviewed"; return 1; }
  _tb=$(cat "$hold.base" 2>/dev/null); git rev-parse -q --verify "${_tb:-none}^{commit}" >/dev/null 2>&1 || { echo "the commit the hold began at is not known"; return 1; }
  _tp=$(sb_plan_file)
  _tbt=$(git show "$_tb:./$_tp" 2>/dev/null | awk '/^## / { exit } { print }')
  [ -n "$_tbt" ] || { echo "the plan was not there when the hold began"; return 1; }
  _tat=$(plan_top)
  _thw=$(plan_hard "$_tbt" "$_tat")
  [ "$_thw" = "a recorded answer" ] || { echo "the plan's change is not only a recorded answer: $_thw"; return 1; }
  _tnew=$(B=$(printf '%s\n' "$_tbt" | answer_lines) A=$(printf '%s\n' "$_tat" | answer_lines) awk '
    BEGIN { nb = split(ENVIRON["B"], b, "\n"); na = split(ENVIRON["A"], a, "\n")
      for (i = 1; i <= na; i++) if (a[i] != "") ca[a[i]]++
      for (i = 1; i <= nb; i++) if (b[i] != "") { if (ca[b[i]] > 0) ca[b[i]]--; else print "GONE\t" b[i] }
      for (i = 1; i <= na; i++) if (a[i] != "" && ca[a[i]] > 0) { ca[a[i]]--; print "NEW\t" a[i] } }')
  printf '%s\n' "$_tnew" | grep -q '^GONE' && { echo "a recorded answer that was there was changed or removed"; return 1; }
  _tadd=$(printf '%s\n' "$_tnew" | sed -n 's/^NEW	//p')
  [ -n "$_tadd" ] || { echo "no Taken: line was added"; return 1; }
  printf '%s\n' "$_tadd" | awk '{ t = tolower($0); gsub(/^[ \t*]+/, "", t) } t !~ /^taken:/ { f = 1 } END { exit !f }' && { echo "an Answered: line, the owner's own words, was added"; return 1; }
  # The questions the added lines answer: an "Ask first:" line the change removed, and the open
  # question each line's slug names, as it was when the hold began and as it is now.
  _tq=$(B=$_tbt A=$_tat awk 'BEGIN { na = split(ENVIRON["A"], a, "\n"); for (i = 1; i <= na; i++) now[a[i]] = 1
      nb = split(ENVIRON["B"], b, "\n")
      for (i = 1; i <= nb; i++) { t = tolower(b[i]); gsub(/^[ \t*]+/, "", t); if (t ~ /^ask first/ && !(b[i] in now)) print b[i] } }')
  for _ts in $(printf '%s\n' "$_tadd" | sed -n 's/^[ \t*]*[Tt]aken[*]*:[ \t]*\([a-z0-9][a-z0-9-]*\):.*/\1/p'); do
    _tof=$(sb_open_file "$_ts")
    for _tv in "$(git show "$_tb:./$_tof" 2>/dev/null)" "$(cat "$_tof" 2>/dev/null)"; do
      if sb_files_layout; then _tq="$_tq
$_tv"
      else _tq="$_tq
$(printf '%s\n' "$_tv" | awk -v h="## $_ts" '/^## / { on = ($0 == h) } on')"; fi
    done
  done
  _tall=$(printf '%s\n%s\n' "$_tadd" "$_tq" | tr '[:upper:]' '[:lower:]')
  case "$_tall" in *"owner only"*) echo "the question it answers is marked Owner only"; return 1 ;; esac
  _trs=$(_n=$(_sb_auto 'owner_reasons.#') && _i=0 && while [ "$_i" -lt "${_n:-0}" ]; do _sb_auto "owner_reasons.$_i"; _i=$((_i + 1)); done)
  _thit=$(printf '%s\n' "$_trs" | while IFS= read -r _tr; do
    [ -n "$_tr" ] || continue
    _trl=$(printf '%s' "$_tr" | tr '[:upper:]' '[:lower:]')
    case "$_tall" in (*"$_trl"*) printf '%s\n' "$_tr"; break ;; esac
  done)
  [ -z "$_thit" ] || { echo "it names one of the owner's reasons (autonomy.owner_reasons): $_thit"; return 1; }
  return 0
}
# hold_owner_only: the hold is the owner's alone whatever autonomy.hold_review says (status 0, and
# owner_why says why), keyed on what it records and never on how a label is worded; status 1 when
# the reviewer may take it. Run in this shell, never in $(...), so taken_note reaches the brief. The red lane's record; a change to the plan's top block that could not be
# judged (held under PLAN_TOP's own name); a hard change to the plan's top block that holds "a
# recorded answer", unless it only adds Taken: lines the reviewer may weigh (taken_added, which
# sets taken_note for the reviewer's brief).
taken_note= owner_why=
hold_owner_only() {
  taken_note= owner_why=
  _hr="$(sb_red_file) (the red lane's record, which only /serial-build:red writes)"
  if H=$_hr awk -F '\t' '$NF == ENVIRON["H"] { f = 1 } END { exit !f }' "$hold"; then owner_why="it names the red lane's record"; return 0; fi
  if H=$PLAN_TOP awk -F '\t' '$NF == ENVIRON["H"] { f = 1 } END { exit !f }' "$hold"; then owner_why="it names a change to the plan's top block that could not be judged"; return 0; fi
  if P="$(sb_plan_file) (" awk -F '\t' 'index($NF, ENVIRON["P"]) == 1 && $NF ~ /a recorded answer/ { f = 1 } END { exit !f }' "$hold"; then
    if _tw=$(taken_added); then
      taken_note=" This change records answers the plan's top block did not have: each added Taken: line takes the plan's own recommendation on a question raised during the build, which this project lets a reviewed plan do (\"autonomy\": {\"plans\": \"reviewed\"}). Weigh whether each recommendation is the one the approved plan would choose; your usual stops still apply."
      return 1
    fi
    owner_why="it changes a recorded answer ($_tw)"; return 0
  fi
  return 1
}
# agent_review: under "autonomy": {"hold_review": "agent"}, the hold is cleared without the owner
# when a session that runs the adversarial-reviewer agent on the held change ends "Hold review:
# clear" (its verdict Approve as is, or Fold and approve with the fold committed). It ends "Hold
# review: owner: <why>" when the verdict is Fold and review again, or the change spends beyond the
# standing approvals, destroys what cannot be put back, touches a floor or an Owner only
# question, or adds a noun, adapter, surface or external the project does not have; the hold
# then stands for the owner, as without the setting. What the hold records decides what the
# reviewer may take, never how its lines are worded (hold_owner_only): the red lane's record, a
# change to the plan's top block that could not be judged, and a recorded answer stay the
# owner's. The one recorded answer the reviewer weighs, under autonomy.plans = reviewed as well,
# is a change that only adds Taken: lines, each the plan's own recommendation taken on a question
# raised during the build (taken_added): not one on a question marked Owner only, nor one whose
# line or question names an autonomy.owner_reasons entry, and never an owner's Answered: words.
# Such a hold is reviewed, not cleared unread, and the reviewer is told what it is. A hold whose every change is a
# decision record a task of the approved plan names, filled in (task_ordered), or under
# review.sized a change to the plan's own record that keeps its structure (plan_sized), or under
# autonomy.hold_new_records false a new record a task names (new_record_tasked), is cleared with
# no review session. The verdict is read tolerantly (hold_verdict). Status 0 when the hold
# is cleared.
agent_review() {
  [ -f "$hold" ] && [ -z "$dry" ] && [ -z "$SB_NEXT" ] || return 1
  [ "$(_sb_auto hold_review)" = agent ] || return 1
  # Every change held is one a task of the approved plan ordered (task_ordered): the owner approved
  # it with the plan, so no review runs, and the clearing is listed with why.
  if awk -F '\t' 'NF && !(NF > 1 && ($1 == "task" || $1 == "sized" || $1 == "newtask")) { exit 1 }' "$hold"; then
    if awk -F '\t' '$1 == "sized" || $1 == "newtask" { f = 1 } END { exit !f }' "$hold"; then
      _nr="no review: every change held is the gate's own record in its plan, its structure kept (review.sized), a new decision record a task of the approved plan names (autonomy.hold_new_records false), or a decision record a task of the approved plan names, filled in"
    else _nr="no review: every change held is a decision record a task of the approved plan names, filled in"; fi
    mkdir -p "$logs" && printf '%s\t%s\t%s\t%s\n' "$(sb_today)" "${gate:--}" "$(hold_line)" "$_nr" >> "$logs/hold-reviews.tsv"
    printf 'advance: the hold is cleared with %s (listed in %s):\n%s\n' "$_nr" "$logs/hold-reviews.tsv" "$(hold_lists)"
    rm -f "$hold" "$hold.base"
    return 0
  fi
  if hold_owner_only; then
    printf 'advance: the hold is the owner'"'"'s alone (%s), so autonomy.hold_review does not apply.\n' "$owner_why"; hold_where_text; return 1
  fi
  _base=$(cat "$hold.base" 2>/dev/null); git rev-parse -q --verify "${_base:-none}^{commit}" >/dev/null 2>&1 || _base=HEAD
  _paths=$(awk -F '\t' '{ p = $NF; sub(/ \(.*$/, "", p); sub(/, .*$/, "", p); print p }' "$hold" | sort -u | tr '\n' ' ')
  _step=$step _gate=${gate:-} _log=${log:-} _to=${timed_out:-}
  step=hold-review gate=${gate:-$(sb_active_gate 2>/dev/null || echo -)}
  printf 'advance: the hold is put to the adversarial reviewer (autonomy.hold_review = agent):\n%s\n' "$(hold_lists)"
  # The reasons the project keeps rules for that only the owner may loosen ("autonomy.owner_reasons"):
  # many such rules are not floors (a list of what a manifest may not say, a check under tools/).
  _rs=$(_n=$(_sb_auto 'owner_reasons.#') && _i=0 && while [ "$_i" -lt "${_n:-0}" ]; do _sb_auto "owner_reasons.$_i"; _i=$((_i + 1)); done)
  _reasons=
  # "autonomy": {"floor_changes": "agent"}: a change to a floor is the reviewer's to settle, past a
  # scoped exception or a test update that weakens nothing; the owner keeps only owner_reasons.
  _floor="touches a floor (a hard rule of the project) or a question marked Owner only, or adds a noun, adapter, surface or external the project does not have yet, or loosens a rule, check or list that limits what the product may do, say or collect"
  if [ "$(_sb_auto floor_changes)" = agent ]; then
    _floor="touches a question marked Owner only for spend or something destroyed (not one marked for a floor), or adds a noun, adapter, surface or external the project does not have yet$([ -n "$_rs" ] || echo ', or loosens a rule, check or list that limits what the product may do, say or collect'). A change to a floor is yours to settle under this project's \"autonomy\": {\"floor_changes\": \"agent\"}: clear a suppression scoped to named files and rule codes and listed under the project's Exceptions, and an update to shipped tests that weakens no assertion (each assertion kept, or replaced by one that asserts as much of the new contract); return to the owner any other loosening"
  fi
  [ -z "$_rs" ] || _reasons=" Also return it to the owner when the change loosens, weakens, narrows or removes any rule, check, list or test that serves one of the reasons this project names as the owner's alone: $(printf '%s\n' "$_rs" | awk 'NF { printf "%s(%d) %s", (n++ ? "; " : ""), n, $0 }'). Loosening one of these is the owner's call even where the rule is no floor."
  run_step "$SB_ROOT" "Hold review for gate $gate. A driver session changed what only the owner decides, and this project lets an adversarial review clear it instead of the owner (\"autonomy\": {\"hold_review\": \"agent\"}). The changes held:
$(hold_lists)
See them with: git diff $_base -- $_paths (and git diff for what is uncommitted). Run the serial-build adversarial-reviewer agent on that change, as a plan reviewer would, against the approved plan and the project's CLAUDE.md and rules, asking it for its Verdict line. If the verdict is Fold and approve, make the fold and commit it. Then end your reply with exactly one line, the last, written plainly with no markdown around it: 'Hold review: clear' when the verdict is Approve as is, or Fold and approve with the fold committed; or 'Hold review: owner: <why>' when the verdict is Fold and review again, or when the change spends beyond the standing approvals, deletes or overwrites something that cannot be put back, $_floor.$_reasons$taken_note"; _rc=$?
  _said=$(hold_verdict "$log") _rlog=$log
  [ -z "$timed_out" ] || _rc=1
  step=$_step gate=$_gate log=$_log timed_out=$_to
  case "$_rc:$_said" in
    "0:Hold review: clear")
      mkdir -p "$logs" && printf '%s\t%s\t%s\t%s\n' "$(sb_today)" "${gate:--}" "$(hold_line)" "$_rlog" >> "$logs/hold-reviews.tsv"
      rm -f "$hold" "$hold.base"
      printf 'advance: the adversarial reviewer cleared the hold; the owner was not asked (its log: %s; every clearing is listed in %s).\n' "$_rlog" "$logs/hold-reviews.tsv"
      notify "A change to what only you decide was cleared by the adversarial reviewer under autonomy.hold_review, not by you: see $logs/hold-reviews.tsv."
      return 0 ;;
  esac
  printf 'advance: the adversarial reviewer did not clear the hold%s, so it stands for the owner.\n' "$( [ -z "$_said" ] || printf ' (%s)' "$_said")"
  return 1
}
# held: a hold this run honours. A dry run with --reviewed shows what would run once it is
# cleared, and clears nothing.
held=
if [ -f "$hold" ]; then
  if [ -n "$reviewed" ]; then
    [ -n "$dry" ] || rm -f "$hold" "$hold.base"
  elif agent_review; then
    :
  elif hard_hold; then
    printf 'advance: nothing runs yet: a build session changed what only the owner decides, and nobody has said the owner read it:\n%s\nWhen they have, start the driver again with --reviewed.\n' "$(hold_lists)"
    notify "A build changed what only you decide, and the driver waits until you have read it: $(hold_line)"
    exit 2
  else
    held=1
    # The owner was told when the hold began; this run says it again only where it stops.
    printf 'advance: acceptance waits until the owner has read what a build changed of what only they decide; the steps that ship nothing run meanwhile:\n%s\n' "$(hold_lists)"
  fi
fi
# The steps a hold on the docs alone lets run: none of them ships, and each is redone or
# re-pinned by the existing rules if the owner's review changes the code.
# demo-brief and agent-demo are steps of a gate the owner demos. accept, while a hold stands, is
# only ever the standing order accepting a "Demo by: agent" gate its brief lists, on its proofs
# (next-step.sh gives any other such gate the step unread, the owner's): the owner chose to let
# that ship with the held changes listed in its done entry, read after the ship.
held_runs() { case "$1" in build|commit|red|demo-brief|agent-demo|accept) return 0 ;; esac; return 1; }
# held_tail: what a stop for the owner adds while a hold stands.
held_tail() { [ -z "$held" ] || printf '\nBefore anything ships, the owner also reads what a build changed of what only they decide (git diff and git log on docs/), then --reviewed clears the hold:\n%s\n' "$(hold_lists)"; }

# time_note STATUS: at the run's end. A stop for the owner (2) is written to stops.tsv beside the
# logs (epoch, date, gate, step, why), so time-report.sh can say how long it sat before the next
# run. A stop for the owner or with nothing left (0) prints time-report.sh's one-paragraph summary
# of the last 7 days, when one has not been printed for this checkout in the last 24 hours and any
# step was recorded; it is printed before the run's last line (left_summary).
time_note() {
  if [ "$1" = 2 ]; then
    mkdir -p "$logs" && printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "$(sb_today)" "${gate:--}" "${step:--}" \
      "$(printf '%s' "${why:-}" | tr '\t\n' '  ' | cut -c 1-200)" "$plugin_version" >> "$logs/stops.tsv"
  fi
  case $1 in 0|2) ;; *) return 0 ;; esac
  _shown=$(cat "$statedir/time-report-shown" 2>/dev/null); case "$_shown" in ''|*[!0-9]*) _shown=0 ;; esac
  [ $(( $(date +%s) - _shown )) -ge 86400 ] || return 0
  _p=$(sh "$SB_PLUGIN/scripts/time-report.sh" --brief 2>/dev/null) && [ -n "$_p" ] || return 0
  printf 'advance: %s\n' "$_p"; date +%s > "$statedir/time-report-shown"
}
# The driver's marker: its pid in the state folder, so autostart.sh, the check-in and the session
# start know a driver runs here, and a second driver for the same project is refused. A re-exec
# on a newer plugin keeps the pid, and so the marker.
if [ -z "$dry" ]; then
  if _other=$(sb_driver_pid) && [ "$_other" != $$ ]; then
    printf 'advance: a driver already runs for this project (pid %s); a second one would race it for the same steps. Nothing was run.\n' "$_other" >&2
    exit 1
  fi
  mkdir -p "$statedir" && echo $$ > "$statedir/driver.pid"
  trap 'sb_rc=$?; rm -f "$statedir/driver.pid"; time_note "$sb_rc"; left_summary' EXIT
fi
n=0 seen='|'
# The plugin version this run is on. A plugin that auto-updates can gain a newer version in its
# cache while the driver runs for hours, and every step after that would start a session on the new
# version while this script, and what it reads of the ledger, stays on the old one. So before each
# step after the first, the driver looks for a newer installed copy (newer_install) and, when there
# is one, starts itself again on it (exec, between steps, never during one): the steps left under
# --max-steps, this run's budget and the start its spend is counted from carry over, and a
# standing order carries over on disk. A run on a copy outside a plugin cache never looks.
if [ -n "${SB_ADVANCE_FROM:-}" ]; then
  printf 'advance: serial-build updated from %s to %s mid-run; the driver goes on, on %s.\n' "$SB_ADVANCE_FROM" "$plugin_version" "$plugin_version"
  unset SB_ADVANCE_FROM
fi
# newer_install: the folder of a newer copy of this plugin installed beside this one (SB_INSTALLED_PLUGIN
# names it instead, for tests), or nothing.
newer_install() {
  if [ -n "${SB_INSTALLED_PLUGIN:-}" ]; then _ni=$SB_INSTALLED_PLUGIN
  else
    case "${SB_PLUGIN%/*}" in */cache/*) ;; *) return 0 ;; esac
    _ni= _nv=$plugin_version
    for _d in "${SB_PLUGIN%/*}"/*/; do
      _d=${_d%/}; [ -f "$_d/scripts/advance.sh" ] || continue
      _v=$(sb_plugin_version "$_d"); [ -n "$_v" ] && sb_newer "$_v" "$_nv" && _ni=$_d _nv=$_v
    done
  fi
  [ -n "$_ni" ] && [ -f "$_ni/scripts/advance.sh" ] || return 0
  _v=$(sb_plugin_version "$_ni"); [ -n "$_v" ] && sb_newer "$_v" "$plugin_version" && printf '%s\n' "$_ni"
}
# reexec_if_updated: between steps, start this run again on a newer installed copy.
reexec_if_updated() {
  [ -z "$dry" ] && [ "$n" -gt 0 ] || return 0
  _new=$(newer_install); [ -n "$_new" ] || return 0
  _left=
  if [ -n "$max" ]; then
    [ "$max" -gt "$n" ] || return 0
    _left=$((max - n))
  fi
  printf 'advance: serial-build %s is installed (this run is on %s); the driver starts again on it, between steps.\n' "$(sb_plugin_version "$_new")" "$plugin_version"
  trap - EXIT
  SB_ADVANCE_FROM=$plugin_version SB_ADVANCE_SINCE=$since; export SB_ADVANCE_FROM SB_ADVANCE_SINCE
  set --
  [ -z "$_left" ] || set -- --max-steps "$_left"
  # A standing order is on disk and carries its own budget; a plain run passes on its own.
  if ! sb_order_live && [ -n "$budget" ]; then set -- "$@" --budget "$budget"; fi
  exec sh "$_new/scripts/advance.sh" "$@"
}
# An order the run starts with, or one whose gate is already gone: the loop's first check
# reports how it ended, so a later run never inherits it silently.
had_order=
[ -f "$order" ] && had_order=1
while :; do
  reexec_if_updated
  if [ -n "$had_order" ] && ! sb_order_live; then
    if [ -n "$dry" ]; then
      printf 'advance: the standing order to build until %s has ended (the gate is no longer in the roadmap); a real run reports it and removes it.\n' "$SB_ORDER_GATE"; exit 0
    fi
    if [ ! -f "$order" ]; then
      printf 'advance: the standing order was withdrawn; third-party spend recorded under it: $%s.\n' "$(total)"; exit 0
    fi
    rm -f "$order"
    if order_shipped; then
      _tk=$(taken_since "$since" | grep -c .)
      printf 'advance: the standing order is done: %s has shipped. Third-party spend recorded under it: $%s.%s%s%s\n' "$SB_ORDER_GATE" "$(total)" "$(billing)" "$([ "$_tk" -eq 0 ] || printf ' %s recommendation(s) were taken under it without the owner'"'"'s answer; advance.sh --taken lists them.' "$_tk")" "$(owed)"
      notify "The standing order is done: $SB_ORDER_GATE has shipped, with \$$(total) of third-party spend recorded.$(billing)$(owed)"; exit 0
    fi
    printf 'advance: stopped for the owner: %s left the roadmap without shipping, so the standing order to build until it is over. Third-party spend recorded under it: $%s. Give a new order naming a gate that is in the roadmap.\n' "$SB_ORDER_GATE" "$(total)"
    notify "$SB_ORDER_GATE left the roadmap without shipping, so the standing order is over; name the gate to build until now."; exit 2
  fi
  # Plans pulled forward (draft-ahead.sh): what the sessions started ahead in the background have
  # finished is taken in first (a saved draft reported, a gate written out brought into the
  # project), so the ledger is asked about the project as it now stands.
  [ -n "$SB_NEXT" ] || [ -n "$dry" ] || sh "$SB_PLUGIN/scripts/draft-ahead.sh" land
  if [ -n "$SB_NEXT" ]; then state=$(sh -c "$SB_NEXT" 2>&1); code=$?
  else state=$(sh "$SB_PLUGIN/scripts/next-step.sh" "$SB_ROOT" 2>&1); code=$?; fi
  gate=$(field gate) step=$(field step) why=$(field why) ask=$(field ask)
  # Then the plans of the next gates are drafted ahead, as many at once as this machine has room
  # for, whatever this step is and whether or not the driver stops at it: the gate this step is for
  # is left to it, and no gate is written out ahead while this step writes one out.
  if [ -z "$SB_NEXT" ] && [ "$code" -ne 1 ] && [ "${max:-1}" != 0 ]; then
    sh "$SB_PLUGIN/scripts/draft-ahead.sh" launch --except "${gate:--}" $([ "$step" != intake ] || echo --no-intake) ${dry:+--dry-run}
  fi
  # A draft or a write-out this step would wait on, or do again, already runs ahead: wait for it,
  # then ask again.
  if [ -z "$SB_NEXT" ] && [ -z "$dry" ] && { [ "$step" = wait ] || [ "$step" = intake ] || [ "$step" = draft ]; } \
      && sh "$SB_PLUGIN/scripts/draft-ahead.sh" wait "$gate"; then
    continue
  fi
  case $code in
    0) ;;
    2) printf 'advance: stopped for the owner at %s (%s): %s\n%s\nHow: %s\n%s' "$step" "$gate" "$why" "$ask" "$(field run)" "$(held_tail)"
       [ "$step" = stage-demo ] || { _o=$(owed); [ -z "$_o" ] || printf '%sAlso:%s\n' "${held:+$(printf '\n ')}" "$_o"; }
       notify "$ask${held:+ Before it ships, read what a build changed of what only you decide, then clear the hold with --reviewed: $(hold_line)}"; exit 2 ;;
    3) if [ "$step" = wait ]; then
         # A draft this run did not start (the handoff and the red lane start one
         # in the background): nothing to run, and not a failure.
         printf 'advance: nothing to run now: %s\n%s\n' "$why" "$(field run)"; exit 0
       fi
       printf 'advance: nothing to run now: %s\n' "$why"; exit 0 ;;
    *) printf '%s\n' "$state"; exit 1 ;;
  esac
  # The rule for new files, by path: one in the project's inbox is left alone, and no session is
  # asked about it. The ledger is then asked again; no step was run.
  if [ -z "$SB_NEXT" ] && [ "$step" = commit ] && [ -z "$dry" ] && _in=$(sb_inbox) && [ -n "$_in" ]; then
    _l=$(new_files | awk -v p="${_in%/}/" 'index($0, p) == 1')
    if [ -n "$_l" ]; then
      leave "$_l"
      printf 'advance: left untracked by rule, being in the inbox (%s/): %s\n' "${_in%/}" "$(printf '%s' "$_l" | tr '\n' ' ')"
      continue
    fi
  fi
  case "$seen" in *"|$step:$gate|"*)
    printf 'advance: stopped: %s already ran for %s in this run without moving anything (no new commit, no task ticked), and the ledger calls for it again (%s). A step that made no progress is not paid for twice in one run; read the logs in %s\n' "$step" "$gate" "$why" "$logs"
    notify "The $step step for $gate ran and the ledger calls for it again: $why"; exit 1 ;;
  esac
  if [ -n "$held" ] && ! held_runs "${SB_NEXT:+own}$step"; then
    printf 'advance: stopped for the owner: %s for %s (%s) waits until the owner has read what a build changed of what only they decide:\n%s\nSee the change with git diff and git log on docs/. When the owner has read it, start the driver again with --reviewed.\n' "$step" "$gate" "$why" "$(hold_lists)"
    notify "$step for $gate waits until you have read what a build changed of what only you decide: $(hold_line). Then start the driver with --reviewed."; exit 2
  fi
  if [ -n "$budget" ] && [ -z "$dry" ] && awk -v s="$(total)" -v b="$budget" 'BEGIN { exit !(s + 0 >= b + 0) }'; then
    printf 'advance: stopped at the budget: $%s of third-party spend (services, infrastructure, paid APIs) recorded, of $%s; the next would be %s for %s.%s\n' "$(total)" "$budget" "$step" "$gate" "$(billing)"
    notify "The driver reached its budget for third-party spend (\$$(total) recorded of \$$budget) before $step for $gate.$(billing)"; exit 1
  fi
  if [ -n "$max" ] && [ "$n" -ge "$max" ]; then
    printf 'advance: stopped at the limit of %s steps; the next would be %s for %s.\n' "$max" "$step" "$gate"; exit 1
  fi
  dir=$SB_ROOT
  case "${SB_NEXT:+own}$step" in
    own*) prompt=$(field run)
      [ -n "$prompt" ] || { printf 'advance: %s named the step %s for %s with no run line, so there is nothing to give its session:\n%s\n' "$SB_NEXT" "$step" "$gate" "$state"; exit 1; } ;;
    build) prompt="Continue the active gate in $(sb_plan_file): work through its unticked tasks in order, tick each one when it is done, and commit per the project's commit policy.$(touched_words) Do not run /serial-build:red or /serial-build:handoff in this session; a separate session attacks the gate, and it ships only on the owner's acceptance or, where the approved plan says Demo by: agent, on its proofs, in a session of its own. Where it helps you get the work right, run a research agent, the adversarial-reviewer agent on your own approach, or a recursive scoping pass on a task that turns out bigger than it looked. If a task needs a decision only the product owner can make, or meets a fork the plan did not foresee, do not guess: run sh \"$SB_PLUGIN/scripts/next-step.sh\" park \"<the question, its options, and what happens on each>\" and stop." ;;
    commit) prompt="Every task of the active gate in $(sb_plan_file) is ticked, but files are not committed, and the red lane attacks only committed work. Commit the gate's work per the project's commit policy. A new file that is not the gate's work (a tool's or a demo's own output, a scratch file) is not committed: leave it exactly where it is, and never delete, move or ignore it; the driver then leaves it untracked by rule and names it to the owner. Change nothing else, and do not run /serial-build:red or /serial-build:handoff in this session." ;;
    draft)
      if [ -z "$dry" ]; then
        started=$(sh "$SB_PLUGIN/scripts/plan-draft.sh" start "$gate" 2>&1) || { printf '%s\n' "$started"; exit 1; }
        dir=$(printf '%s\n' "$started" | sed -n 's/^  cd "\(.*\)" && claude .*/\1/p' | head -n 1)
        [ -d "$dir" ] || { printf 'advance: plan-draft.sh start did not name the draft worktree:\n%s\n' "$started"; exit 1; }
      fi
      prompt="/serial-build:gate --draft $gate" ;;
    *) prompt=$(field run) ;;
  esac
  # The accept step: the driver runs the proofs itself first, with no model, and the session reads
  # their output instead of waiting turn after turn on a run that may take hours.
  proofs_note=
  if [ -z "$SB_NEXT" ] && [ "$step" = accept ] && [ -z "$dry" ] && [ "$(sb_get "$SB_CFG" proofs.source 2>/dev/null)" = ci ]; then
    # proofs.source ci: nothing runs here; ship-gate.sh takes a green CI run on the pushed head.
    printf 'advance: proofs.source is ci, so no proof runs here before the accept session: ship-gate.sh pushes the branch and takes a green CI run on its head commit as the proof pass\n'
    proofs_note="This project ships on CI (\"proofs\": {\"source\": \"ci\"}): do not run run-proofs.sh for step 1, neither --plan nor the audit of the shipped gates; the pull request's CI run covers them. ship-gate.sh pushes the gate's branch, opens or finds its pull request into the default branch, and takes a green CI run on the exact head commit as the proof pass, so commit everything first."
  elif [ -z "$SB_NEXT" ] && [ "$step" = accept ] && [ -z "$dry" ]; then
    mkdir -p "$logs"
    proofs_log="$logs/$stamp-$((n + 1))-proofs.log"
    printf 'advance: running the proofs for %s before its accept session (run-proofs.sh --plan, no model); output in %s\n' "$gate" "$proofs_log"
    sh "$SB_PLUGIN/scripts/run-proofs.sh" --plan > "$proofs_log" 2>&1; prc=$?
    case $prc in
      0) printf 'advance: every proof passed.\n'
         proofs_note="The driver has already run step 1's proofs, sh \"$SB_PLUGIN/scripts/run-proofs.sh\" --plan, with no model, just before this session, and every one passed; its whole output is in $proofs_log. Quote that output for step 1 and do not run the proofs again: ship-gate.sh takes the pass it recorded while the commit and the tree stay as they are." ;;
      3) printf 'advance: another proof run is live, so the accept session runs the proofs itself, as before.\n' ;;
      *) printf 'advance: a proof failed; the accept session is given the output.\n'
         proofs_note="The driver has already run step 1's proofs, sh \"$SB_PLUGIN/scripts/run-proofs.sh\" --plan, with no model, just before this session, and a proof failed; its whole output is in $proofs_log, and the failures are these:
$(grep -A 21 '^FAIL' "$proofs_log" | head -n 80)
$(grep '^run-proofs: ' "$proofs_log")
Act on that output as step 1 says (a shipped gate that fails is moved back with ship-gate.sh --regress; a proof of the gate in flight that fails means it does not ship) without running the proofs again, unless you change what made one fail." ;;
    esac
  fi
  case "$step" in build|commit) [ -n "$SB_NEXT" ] || prompt="$prompt$(limit_words)" ;; esac
  prompt=$(with_standing "$prompt${proofs_note:+

$proofs_note}")
  n=$((n + 1))
  if [ -n "$dry" ]; then
    printf 'advance: would run %s for %s (%s):\n  %s %s -p "%s"%s%s%s\n' "$step" "$gate" "$why" "$claude" "${SB_CLAUDE_ARGS:-}" "$prompt" \
      "$(has_arg --output-format || printf ' --output-format json')" "$(_m=$(step_model); [ -z "$_m" ] || printf ' --model %s' "$_m")" "$(_m=$(step_mcp 2>/dev/null); [ -z "$_m" ] || printf " --strict-mcp-config --mcp-config '%s'" "$_m")"
    exit 0
  fi
  printf 'advance: step %s: %s for %s (%s)\n' "$n" "$step" "$gate" "$why"
  before= top_before= order_before= open_before= plan_before= held_before= held_only=
  plan_names
  # What "autonomy.hold" names is checked around every step, not only builds and commits: an
  # acceptance, a red fix round or an intake that changes one is held as a build would be.
  held_before=$(held_state)
  case "${SB_NEXT:+own}$step" in
    # Under the project's own command the step names are its own: every session is checked.
    own*|build|commit) before=$(owner_state); open_before=$(cat "$(sb_open_view)" 2>/dev/null); plan_before=$(plan_top) ;;
    # These sessions may write the plan's lower sections, never its top block.
    draft|approve|accept) ;;
    # The top block as it was, so a change to it is judged (plan_hard) rather than held unread.
    *) top_before=$(owner_state | grep -F "$PLAN_TOP"); plan_before=$(plan_top) ;;
  esac
  # No session changes the standing order: only the owner gives, raises or withdraws it.
  [ -f "$order" ] && order_before=$(grep -v '^spent=' "$order" | sb_hash)
  spend_lines=$({ wc -l < "$(sb_spend_file)"; } 2>/dev/null || echo 0)
  progress_before=$(progress)
  head_before=$(git rev-parse -q --verify HEAD 2>/dev/null || echo none)
  # The questions an approval under the order takes on their recommendations, read from the
  # draft before its session drops it.
  take_rows=
  [ -n "$SB_NEXT" ] || [ "$step" != approve ] || take_rows=$(sh "$SB_PLUGIN/scripts/plan-draft.sh" take "$gate" 2>/dev/null | sb_plan_questions "$(sb_open_view)" "$gate" | awk -F '\t' '$1 == "Q" && $4 == "take"')
  run_step "$dir" "$prompt"; rc=$?
  # Anything the session started that keeps billing more than a dollar a day: the owner hears now.
  over=$(tail -n "+$((spend_lines + 1))" "$(sb_spend_file)" 2>/dev/null | awk -F '\t' '$4 == "per-day" && $3 + 0 > 1 { printf "%s%s ($%s/day)", (n++ ? "; " : ""), $5, $3 }')
  if [ -n "$over" ]; then
    printf 'advance: the %s session started something that bills every day: %s.\n' "$step" "$over"
    notify "The $step session for $gate started something that bills every day: $over. It counts against the third-party budget until torn down."
  fi
  [ -n "$budget" ] && printf 'advance: third-party spend recorded so far: $%s of $%s.\n' "$(total)" "$budget"
  if [ -n "$order_before" ] && [ ! -f "$SB_ROOT/.claude/serial-build.json" ]; then
    printf 'advance: stopped for the owner: the %s session left the project without its .claude/serial-build.json: files were deleted, not the order changed. Check the checkout (git status), restore it from origin, then start the driver again.\n' "$step"
    notify "The $step session for $gate deleted the project's files (its serial-build.json is gone). Check and restore the checkout before the driver runs again."; exit 2
  fi
  if [ -n "$order_before" ] && [ ! -f "$order" ]; then
    printf 'advance: stopped for the owner: the standing order'"'"'s file (%s) is gone after the %s session: it was deleted, not changed. Check what else the session removed, then give the order again with --until.\n' "$order" "$step"
    notify "The $step session for $gate removed the standing order's file; check the checkout, then give the order again."; exit 2
  fi
  if [ -n "$order_before" ] && [ "$(grep -v '^spent=' "$order" 2>/dev/null | sb_hash)" != "$order_before" ]; then
    printf 'advance: stopped for the owner: the %s session changed the standing order, which only the owner gives. Nothing more runs under it; give it again with --until if it should stand.\n' "$step"
    rm -f "$order"
    notify "The $step session for $gate changed the standing order; it is withdrawn until you give it again."; exit 2
  fi
  if [ -n "$top_before" ]; then
    top_after=$(owner_state | grep -F "$PLAN_TOP")
    [ "$top_after" = "$top_before" ] || before=$top_before
  fi
  if [ -z "$before" ] && [ -n "$held_before$(held_state)" ] && [ "$held_before" != "$(held_state)" ]; then
    held_only=1 before=$held_before
  fi
  if [ -n "$before" ]; then
    # A step checked only on the plan's top block (top_before) is compared on that line alone: set
    # against the whole of owner_state, every other name (the red lane's record, each decision
    # record) would read as new, and be held, when the step changed none of them.
    if [ -n "$held_only" ]; then decided=$(owner_changes "$before" "$(held_state)")
    elif [ -n "$top_before" ] && [ "$before" = "$top_before" ]; then decided=$(owner_changes "$before" "$(owner_state | grep -F "$PLAN_TOP")")
    else decided=$(owner_changes "$before" "$(owner_state)"); fi
    # A file counts only where the session's own changes touched it (lib.sh sb_own_tracked: its
    # first-parent commits since the step began, a merge counting only for what it changed against
    # every parent, and what is not committed). A file whose only change came in through a merge of
    # another branch (origin/main caught up in a red session, say) was decided in that branch, not
    # here, so it is dropped from the hold. The plan's top block and the red lane's record are
    # judged by their content, as before. A name is a path, or a path and what of it is meant
    # ("docs/roadmap/one.md (Demo and Acceptance)"), and the path is what is judged; a name that
    # is no file stays held.
    if [ -n "$decided" ] && [ "$head_before" != none ] && git rev-parse -q --verify "$head_before^{commit}" >/dev/null 2>&1; then
      _own=$({ sb_own_tracked "$head_before"; sb_changed_files; } | LC_ALL=C sort -u)
      _red_name="$(sb_red_file) (the red lane's record, which only /serial-build:red writes)"
      _merged=$(printf '%s\n' "$decided" | while IFS= read -r _n; do
        [ -n "$_n" ] || continue
        { [ "$_n" = "$PLAN_TOP" ] || [ "$_n" = "$_red_name" ]; } && continue
        _p=$(printf '%s\n' "$_n" | sed 's/ [(].*//')
        [ -n "$_p" ] && { [ -e "$_p" ] || git cat-file -e "$head_before:./$_p" 2>/dev/null; } || continue
        printf '%s\n' "$_own" | grep -qxF -- "$_p" || printf '%s\n' "$_n"
      done)
      if [ -n "$_merged" ]; then
        decided=$(printf '%s\n' "$decided" | grep -vxF -e "$_merged" | sed '/^$/d')
        printf 'advance: not held, since only a merge of another branch changed them in this step: %s\n' "$(printf '%s\n' "$_merged" | awk 'NR <= 5 { printf "%s%s", (NR > 1 ? ", " : ""), $0 } END { if (NR > 5) printf ", and %d more", NR - 5 }')"
      fi
    fi
    if [ -n "$decided" ]; then
      mkdir -p "${hold%/*}" 2>/dev/null
      # Each change is held as one of six kinds: hard (stops everything), unplanned, planned,
      # task (a decision record a task of the approved plan names, filled in; under
      # hold_review it needs no review), or sized (the plan's own record changed, its structure
      # kept, under review.sized), or newtask (a new record a task names, under
      # autonomy.hold_new_records false); under hold_review the last three need no review
      # (both hold only acceptance). A build's or commit's change to the plan's top block is judged
      # by what it did: only what plan_hard names is hard. Added to any hold already standing,
      # where the stronger kind of a change wins.
      plan_after=$(plan_top)
      # Where the held change starts, for a review of it: the commit before this step, unless a
      # hold already stands.
      [ -f "$hold" ] || printf '%s\n' "$head_before" > "$hold.base"
      { [ -f "$hold" ] && cat "$hold"
        printf '%s\n' "$decided" | while IFS= read -r _n; do
          if [ "$_n" = "$PLAN_TOP" ] && [ -n "$plan_before" ] && [ -z "$SB_NEXT" ]; then
            _w=$(plan_hard "$plan_before" "$plan_after")
            if [ -n "$_w" ]; then printf 'hard\t%s (%s)\n' "$(sb_plan_file)" "$_w"
            elif plan_sized "$plan_before" "$plan_after"; then printf 'sized\t%s\n' "$PLAN_SOFT"
            else printf 'unplanned\t%s\n' "$PLAN_SOFT"; fi
          elif sb_auto_held "$_n"; then printf 'hard\t%s (the project'"'"'s "autonomy.hold" names it: only the owner changes it, and nothing runs or ships past a change to it)\n' "$_n"
          elif new_record_tasked "$_n"; then printf 'newtask\t%s\n' "$_n"
          elif ordered "$_n"; then printf 'planned\t%s\n' "$_n"
          elif task_ordered "$_n"; then printf 'task\t%s\n' "$_n"
          else printf 'unplanned\t%s\n' "$_n"; fi
        done
      } | awk -F '\t' 'function rank(k) { return k == "hard" ? 3 : k == "planned" ? 1 : (k == "task" || k == "sized" || k == "newtask") ? 0 : 2 }
          { k = NF > 1 ? $1 : "unplanned" }
          !($NF in kind) { at[++c] = $NF; kind[$NF] = k } rank(k) > rank(kind[$NF]) { kind[$NF] = k }
          END { for (i = 1; i <= c; i++) printf "%s\t%s\n", kind[at[i]], at[i] }' > "$hold.sb-tmp" && mv "$hold.sb-tmp" "$hold"
      held=1
      if agent_review; then held=
      else
        if hard_hold; then
          printf 'advance: stopped for the owner: the %s session changed what only the owner decides, so nothing more runs until they have read it:\n%s\n' "$step" "$(hold_lists)"; hold_where_text
          [ "$rc" -eq 0 ] || printf 'advance: that session also exited with an error; its output is in %s\n' "$log"
          printf 'See the change with git diff and git status on docs/. When the owner has read it, start the driver again with --reviewed.\n'
          notify "The $step session for $gate changed what only you decide, and nothing runs until you have read it: $(hold_line)"; exit 2
        fi
        printf 'advance: held for the owner: the %s session changed what only the owner decides. Nothing ships until they have read it; the steps that ship nothing go on meanwhile:\n%s\n' "$step" "$(hold_lists)"; hold_where_text
        printf 'See the change with git diff and git log on docs/; when the owner has read it, --reviewed clears the hold.\n'
        notify "The $step session for $gate changed what only you decide: $(hold_line). Nothing ships until they have read it and started the driver with --reviewed; the red lane and the steps before acceptance go on meanwhile."
      fi
    fi
  fi
  # A session that could not load the plugin did nothing, whatever its exit status: say that, not
  # what the step it never ran left undone (a clone or a worktree is a folder Claude Code has no
  # project-scope install for).
  if grep -q 'plugin "serial-build" is enabled in project settings but isn'"'"'t installed' "$log" 2>/dev/null; then
    printf 'advance: stopped: the %s session for %s could not load the serial-build plugin: Claude Code says it is enabled in the project'"'"'s settings but not installed for this folder (%s), so the session ran nothing. Give the sessions the plugin with SB_CLAUDE_ARGS="--plugin-dir %s" (lane.sh does), or install it for this folder. Its output is in %s\n' "$step" "$gate" "$dir" "$SB_PLUGIN" "$log"
    notify "The $step session for $gate could not load the serial-build plugin in $dir, so nothing ran."; exit 1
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
  # The rule for new files: what a commit session left untracked is not the gate's work by its
  # reading, so it is left where it is and stops counting; the run's last line names each.
  if [ -z "$SB_NEXT" ] && [ "$step" = commit ]; then
    _l=$(new_files)
    if [ -n "$_l" ]; then
      leave "$_l"
      printf 'advance: left untracked by rule (the commit session did not take them as the gate'"'"'s work): %s\n' "$(printf '%s' "$_l" | tr '\n' ' ')"
    fi
  fi
  if [ -n "$take_rows" ] && { sb_order_live || sb_auto_plans; } && [ "$(sb_active_gate)" = "$gate" ]; then
    record_taken
  fi
  # The order accepted a held gate: ship-gate.sh wrote the held changes into its done entry and
  # lifted the hold, so the owner hears what to read now, after the ship.
  if [ -n "$held" ] && [ "$step" = accept ] && [ ! -f "$hold" ]; then
    held=
    _how="the standing order" _yours="your standing order"; [ -f "$order" ] || { _how="the project's setting autonomy.demos" _yours=$_how; }
    printf 'advance: %s shipped under %s with changes the owner has not read; its done entry lists them under "Unread when accepted".\n' "$gate" "$_how"
    notify "$gate shipped under $_yours with changes you have not read yet; its entry in $(sb_done_file "$gate") lists them under \"Unread when accepted\"."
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
  # What an unsaved draft wrote is kept on its branch (plan-draft.sh stop), never dropped: the next
  # draft step resumes it.
  if [ -z "$SB_NEXT" ] && [ "$step" = draft ] && ! sh "$SB_PLUGIN/scripts/plan-draft.sh" status "$gate" >/dev/null 2>&1; then
    [ -n "$dry" ] || sh "$SB_PLUGIN/scripts/plan-draft.sh" stop "$gate" >/dev/null 2>&1
    printf 'advance: stopped: the draft session for %s ended without saving a plan. Its output is in %s\nWhat it wrote is kept on its draft branch, and the next run resumes it (plan-draft.sh start %s); to start over instead: sh "%s/scripts/plan-draft.sh" drop %s\n' "$gate" "$log" "$gate" "$SB_PLUGIN" "$gate"
    notify "The draft session for $gate ended without saving a plan; what it wrote is kept, and the next run resumes it."; exit 1
  fi
  # A session that moved the work (a new commit, a task ticked) may be followed by another of
  # the same step, as a big build needs; one that moved nothing is not paid for again.
  [ "$(progress)" = "$progress_before" ] && seen="$seen$step:$gate|"
done

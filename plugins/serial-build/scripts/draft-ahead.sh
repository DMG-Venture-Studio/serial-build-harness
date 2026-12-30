#!/bin/sh
# Pulls plans forward: while the current gate builds, the driver drafts the plans of several
# upcoming gates at once, each in its own drafting worktree (plan-draft.sh start) and its own
# background headless session (/serial-build:gate --draft <gate>), and writes the next one-line
# Later gate out ahead, one at a time, when no gate is left to draft. The driver (advance.sh)
# runs it around every step; a person may run it too.
#
#   draft-ahead.sh slots
#     How many drafting sessions this machine can take now, from what it measures, and why:
#       cores:    the cores this Mac has (getconf, sysctl hw.ncpu, nproc)
#       load:     its one-minute load average (sysctl vm.loadavg, /proc/loadavg, uptime)
#       most:     how many run at once at most: a core each, two cores kept for the driver's own
#                 step, and never more than driver.draft_ahead when the config sets it
#       running:  how many sessions this script started are still running
#       headroom: the cores idle now, less the two kept: a new session takes one
#       fleet:    main.safe_to_start from `fleet status --json`, when that field is there: a number
#                 caps what starts, false starts nothing, true caps nothing. The fleet is
#                 optional: no fleet command, a failure, no answer within 5 seconds or no such
#                 field, and it is left out
#       start:    what starts now: the least of most less running, headroom and fleet, at least 0
#   draft-ahead.sh next [--except <gate>]
#     The gates it would take next, one per line: "draft <gate>" for each written-out gate, in
#     roadmap order, that has no plan, no draft (or a draft stopped unsaved, which is resumed:
#     plan-draft.sh status 4), is not shipped and is committed (a draft is cut from the last
#     commit). Where the project builds several gates at once ("lanes"), a gate is drafted only
#     once every gate the first sentence of its "Depends on:" names has shipped (lib.sh
#     sb_gate_unshipped; a gate in flight in another lane does not count, since its work may still
#     change): a plan drafted against work that is not accepted yet is drafted again once it is.
#     Such a gate is left out, and launch names it with what it waits for. When there is none,
#     "intake <gate>" for the next one-line gate of a Later list.
#   draft-ahead.sh launch [--except <gate>] [--no-intake] [--dry-run]
#     Starts what next lists, as many as slots says: a draft for each, and an intake only when no
#     gate is left to draft and no other intake started here is running or waiting to land, since
#     writing a gate out changes the roadmap every checkout shares. --except leaves out the gate
#     the driver's own step is for; --no-intake starts no intake (the driver's own step is one).
#     --dry-run prints what it would start.
#   draft-ahead.sh land
#     For each session started here that has ended: a saved draft is reported; a draft session
#     that ended without saving (a usage limit, a timeout, a crash) has what it wrote kept on its
#     draft branch (plan-draft.sh stop), never dropped, and the next launch resumes it. After
#     SB_AHEAD_TRIES (3) sessions for one gate that each ended unsaved it is not started ahead
#     again; its kept draft is resumed when the gate is next, by the driver's draft step. An
#     intake's commits are brought into the project (cherry-picked)
#     when they change only files under docs/, nothing of those files is uncommitted in the
#     project and they apply cleanly, else the worktree is dropped and the gate is written out
#     when it is next, by the driver's intake step. Uncommitted changes to the same files wait
#     for a later call.
#   draft-ahead.sh wait <gate>
#     Exit 0 once a session started here for GATE (a draft or an intake) has ended, waiting for it
#     up to SB_STEP_TIMEOUT seconds (default 7200; it is stopped then); 1 when none is running.
#   draft-ahead.sh status
#     The sessions started here, and how each stands.
#
# With "roadmap.active" set, a one-line gate is written out only when the active list lets it in
# (lib.sh sb_active_list), and then ahead of the drafts.
#
# A draft made ahead is never approved here: approval stays where it is (the owner, a standing
# order, or "autonomy.plans"), and taking it later costs one review pass on what changed since
# (plan-draft.sh delta). Under lanes, a gate whose "Depends on:" has not shipped is not drafted
# ahead (above); a project that builds one gate at a time drafts ahead in roadmap order, as before.
#
# Off when "driver.draft_ahead" is 0, when SB_DRAFT_AHEAD is 0 (SB_DRAFT_AHEAD=<n> sets the
# ceiling in place of the config), in a lane (SB_GATE set where "lanes" is on: a lane works on one
# gate), and under a project's own step command ("driver.next"). Off, slots and launch print
# nothing and start nothing; what was started before is still landed and waited for, but in a
# lane and under a project's own step command, where nothing is ever started.
# Environment: SB_CLAUDE (default claude) and SB_CLAUDE_ARGS, as advance.sh; SB_FLEET, the fleet
# command (default fleet), and SB_AHEAD_FLEET_WAIT, the seconds it is given (5); SB_AHEAD_CORES and SB_AHEAD_LOAD stand in for the measured cores and
# load (for a test). Each session's output is in its log beside its marker, in the temp folder.
# Exit 0, but for usage errors (1) and wait (above). Run from the project root.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
refuse() { printf 'draft-ahead: %s\n' "$1" >&2; exit 1; }
usage() { refuse "usage: draft-ahead.sh slots | next [--except <gate>] | launch [--except <gate>] [--no-intake] [--dry-run] | land | wait <gate> | status"; }
mode=${1:-}; [ $# -gt 0 ] && shift
except= nointake= dry= wgate=
case "$mode" in
  slots|land|status) [ $# -eq 0 ] || usage ;;
  wait) [ $# -eq 1 ] || usage; wgate=$1; shift ;;
  next|launch)
    while [ $# -gt 0 ]; do
      case "$1" in
        --except) [ $# -ge 2 ] || usage; except=$2; shift ;;
        --no-intake) [ "$mode" = launch ] || usage; nointake=1 ;;
        --dry-run) [ "$mode" = launch ] || usage; dry=1 ;;
        *) usage ;;
      esac
      shift
    done ;;
  *) usage ;;
esac
# off: nothing to do here; wait then says none is running.
off() { if [ "$mode" = wait ]; then exit 1; fi; exit 0; }
sb_load_config || off
cd "$SB_ROOT" || exit 1
SB_ROOT=$(pwd -P)
git rev-parse -q --verify HEAD >/dev/null 2>&1 || off
[ -z "$(sb_get "$SB_CFG" driver.next 2>/dev/null)" ] || off
# A lane works on one gate; drafting the others there would draft them once per lane.
if [ -n "${SB_GATE:-}" ] && sb_lanes_on; then off; fi
ahead="$(sb_state_dir)/ahead"
mkdir -p "$ahead" || exit 1
prefix=$(git rev-parse --show-prefix)
claude=${SB_CLAUDE:-claude}

# ceiling: the most at once the owner allows, or nothing for no ceiling (auto). 0 is off.
ceiling() {
  if [ -n "${SB_DRAFT_AHEAD+x}" ]; then _c=$SB_DRAFT_AHEAD
  else _c=$(sb_get "$SB_CFG" driver.draft_ahead 2>/dev/null) || _c=; fi
  case "$_c" in ''|auto) echo ;; *[!0-9]*) echo 0 ;; *) echo "$_c" ;; esac
}
cap=$(ceiling)
# Off starts nothing; what was started before is still landed, waited for and listed.
case "$mode" in launch|slots) [ "$cap" != 0 ] || off ;; esac

cores() {
  _n=${SB_AHEAD_CORES:-}
  [ -n "$_n" ] || _n=$(getconf _NPROCESSORS_ONLN 2>/dev/null) || _n=
  case "$_n" in ''|*[!0-9]*) _n=$(sysctl -n hw.ncpu 2>/dev/null) || _n= ;; esac
  case "$_n" in ''|*[!0-9]*) _n=$(nproc 2>/dev/null) || _n= ;; esac
  case "$_n" in ''|*[!0-9]*|0) _n=1 ;; esac
  echo "$_n"
}
load() {
  _l=${SB_AHEAD_LOAD:-}
  [ -n "$_l" ] || _l=$(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{ print $1 }') || _l=
  [ -n "$_l" ] || _l=$(awk '{ print $1 }' /proc/loadavg 2>/dev/null) || _l=
  [ -n "$_l" ] || _l=$(uptime 2>/dev/null | sed -n 's/.*load averages*: *\([0-9.,]*\).*/\1/p' | tr ',' '.' | sed 's/\.$//') || _l=
  case "$_l" in ''|*[!0-9.]*) _l=0 ;; esac
  echo "$_l"
}
# fleet_cap: main.safe_to_start from the fleet's own status, as a number, "none" for no cap, or
# nothing when the fleet says nothing about it. Never waits more than 5 seconds. Never name it
# fleet: with SB_FLEET unset, "$_f" would call the function itself, and each call starts another
# in the background without end (0.43.1). "command" runs the program, never a function.
fleet_cap() {
  _f=${SB_FLEET:-fleet}
  command -v "$_f" >/dev/null 2>&1 || return 0
  _o="$ahead/fleet.$$"
  (command "$_f" status --json --no-refresh > "$_o" 2>/dev/null) > /dev/null 2>&1 < /dev/null &
  _p=$! _t=0
  while kill -0 "$_p" 2>/dev/null && [ "$_t" -lt "${SB_AHEAD_FLEET_WAIT:-5}" ]; do sleep 1; _t=$((_t + 1)); done
  if kill -0 "$_p" 2>/dev/null; then kill "$_p" 2>/dev/null; rm -f "$_o"; return 0; fi
  wait "$_p" 2>/dev/null || { rm -f "$_o"; return 0; }
  _v=$(sb_flatten < "$_o" 2>/dev/null) && { _v2=$(sb_get "$_v" main_mac.safe 2>/dev/null) || _v2=$(sb_get "$_v" main.safe_to_start 2>/dev/null); } && _v=$_v2 || _v=
  rm -f "$_o"
  case "$_v" in
    true) echo none ;;
    false) echo 0 ;;
    ''|*[!0-9.]*|.*) ;;
    *) echo "${_v%%.*}" ;;
  esac
}
# markers KIND: the sessions of KIND started here, by gate, one per line.
markers() { for _m in "$ahead/$1"-*; do [ -f "$_m" ] || continue; case "$_m" in *.log|*.base|*.failed|*.tries) continue ;; esac; printf '%s\n' "${_m##*/$1-}"; done; }
# live KIND GATE: the session is still running. Its pid is checked, and where ps can tell, that it
# is still this session: the command it runs, or, for the moment before it starts, this script.
live() {
  [ -f "$ahead/$1-$2" ] && read -r _lp _ln < "$ahead/$1-$2" || return 1
  case "$_lp" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$_lp" 2>/dev/null || return 1
  _la=$(ps -p "$_lp" -o args= 2>/dev/null) && [ -n "$_la" ] || return 0
  case "$_la" in *"$_ln"*|*draft-ahead.sh*) return 0 ;; esac
  return 1
}
running() {
  _r=0
  for _k in draft intake; do
    for _g in $(markers "$_k"); do live "$_k" "$_g" && _r=$((_r + 1)); done
  done
  echo "$_r"
}

# slots: the lines "slots" prints; the last is "start: <n>".
slots() {
  _cores=$(cores) _load=$(load) _run=$(running) _fl=$(fleet_cap)
  _most=$((_cores - 2)); [ "$_most" -ge 0 ] || _most=0
  _why="a core each, two kept for the driver's own step"
  if [ -n "$cap" ] && [ "$cap" -lt "$_most" ]; then _most=$cap; _why="driver.draft_ahead"; fi
  _head=$(awk -v c="$_cores" -v l="$_load" 'BEGIN { h = int(c - l - 2); if (h < 0) h = 0; print h }')
  _start=$((_most - _run)); [ "$_start" -le "$_head" ] || _start=$_head
  if [ -n "$_fl" ] && [ "$_fl" != none ] && [ "$_fl" -lt "$_start" ]; then _start=$_fl; fi
  [ "$_start" -ge 0 ] || _start=0
  printf 'cores: %s\nload: %s\nmost: %s (%s)\nrunning: %s\nheadroom: %s\nfleet: %s\nstart: %s\n' \
    "$_cores" "$_load" "$_most" "$_why" "$_run" "$_head" "${_fl:-not known}" "$_start"
}

rv=$(sb_in_root "$(sb_roadmap_view)")
# written: the written-out gates, in roadmap order; later: the one-line ones, in the
# order to take them, those that wait on something last (lib.sh sb_later_order).
written() { [ -f "$rv" ] && awk '/^## Tooling fixes/ { s = 1; next } /^## / { s = 0 } !s && /^### / { print substr($0, 5) }' "$rv"; }
later() { sb_later_order | cut -f 1; }
# rank GATE DEPTH: how far GATE is from starting: 0 when every gate it depends on has shipped,
# else one more than the farthest of those; a gate not written out yet is one away.
rank() (
  [ "$2" -lt 20 ] || { echo 0; exit; }
  grep -qxF -- "### $1" "$rv" 2>/dev/null || { echo 1; exit; }
  m=-1
  for u in $(sb_gate_unshipped "$1"); do r=$(rank "$u" $(($2 + 1))); [ "$r" -le "$m" ] || m=$r; done
  echo $((m + 1))
)
plans=$(sb_plans)
drafts() {
  _i=0
  written | while IFS= read -r _g; do
    _i=$((_i + 1))
    [ -n "$_g" ] && [ "$_g" != "$except" ] || continue
    printf '%s\n' "$plans" | grep -qxF -- "$_g" && continue
    [ -f "$ahead/draft-$_g.failed" ] && continue
    sb_gate_shipped "$_g" && continue
    sb_roadmap_at HEAD "$_g" | grep -qx "### $_g" || continue
    sh "$SB_SCRIPTS/plan-draft.sh" status "$_g" >/dev/null 2>&1
    case $? in 1|4) ;; *) continue ;; esac
    if sb_lanes_on; then
      [ -z "$(sb_gate_unshipped "$_g")" ] || continue
      printf '%s %s %s\n' "$(rank "$_g" 0)" "$_i" "$_g"
    else printf '0 %s %s\n' "$_i" "$_g"; fi
  done | sort -n -k1,1 -k2,2 | awk '{ print $3 }'
}
# waiting: under lanes, the written-out gates left out of drafts for what they depend on, as
# "<gate>TAB<the unshipped gates, comma-separated>".
waiting() {
  sb_lanes_on || return 0
  written | while IFS= read -r _g; do
    [ -n "$_g" ] && [ "$_g" != "$except" ] || continue
    printf '%s\n' "$plans" | grep -qxF -- "$_g" && continue
    sb_gate_shipped "$_g" && continue
    _u=$(sb_gate_unshipped "$_g" | tr '\n' ' ' | sed 's/ $//; s/ /, /g')
    [ -z "$_u" ] || printf '%s\t%s\n' "$_g" "$_u"
  done
}
# intake_busy: an intake started here is running, or has ended and not landed yet.
intake_busy() { [ -n "$(markers intake)" ]; }
# candidates: the one-line gates to write out, best first. With "roadmap.active" set, only those
# the active list lets in now.
candidates() {
  if [ -n "$alist" ]; then printf '%s\n' "$alist" | awk -F '\t' '$1 == "write" { print $2 }'
  else later; fi
}
next_intake() {
  candidates | while IFS= read -r _g; do
    [ -n "$_g" ] && [ "$_g" != "$except" ] || continue
    sb_gate_shipped "$_g" && continue
    [ -f "$ahead/intake-$_g.failed" ] && continue
    printf '%s\n' "$_g"; break
  done
}

# spawn KIND GATE DIR PROMPT: one headless session in DIR, in the background, left running when
# this script ends; its marker holds its pid and the command's name, which live reads.
spawn() {
  _log="$ahead/$1-$2.log"
  _model=$(sb_get "$SB_CFG" "driver.models.$1" 2>/dev/null) || _model=$(sb_get "$SB_CFG" driver.models.default 2>/dev/null) || _model=
  case " ${SB_CLAUDE_ARGS:-} " in *" --model "*|*" --model="*) _model= ;; esac
  _mcp=
  if _m=$(sb_get "$SB_CFG" driver.mcp_config 2>/dev/null); then
    case " ${SB_CLAUDE_ARGS:-} " in *" --mcp-config "*) ;; *)
      if [ -z "$_m" ]; then _mcp='{"mcpServers":{}}'
      else case "$_m" in /*) ;; *) _m="$SB_ROOT/$_m" ;; esac; [ ! -f "$_m" ] || _mcp=$_m; fi ;;
    esac
  fi
  # shellcheck disable=SC2086
  # A hangup is ignored, and stays ignored across exec, so the session outlives the driver's
  # terminal (nohup cannot detach everywhere macOS runs it).
  # Its reviewer agents may run in the background: the session waits for them (claude -p stops
  # them 10 minutes after its last turn otherwise), bounded by SB_STEP_TIMEOUT as below.
  (trap '' HUP; cd "$3" && set -f && SB_STEP=$1 SB_GATE=$2 && export SB_STEP SB_GATE \
    && export CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS="${CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS:-0}" \
    && set -- ${SB_CLAUDE_ARGS:-} -p "$4" \
    && { [ -z "$_model" ] || set -- "$@" --model "$_model"; } \
    && { [ -z "$_mcp" ] || set -- "$@" --strict-mcp-config --mcp-config "$_mcp"; } \
    && exec "$claude" "$@") > "$_log" 2>&1 < /dev/null &
  printf '%s %s\n' "$!" "${claude##*/}" > "$ahead/$1-$2"
}
standing_words() {
  _st=$(sb_standing 2>/dev/null)
  [ -z "$_st" ] || printf '\n\nThe owner has approved these in advance; do them without asking, and report what you did:\n%s' "$_st"
}
start_draft() {
  _out=$(sh "$SB_SCRIPTS/plan-draft.sh" start "$1" 2>&1) || { printf 'draft-ahead: could not start the draft of %s: %s\n' "$1" "$_out"; return 1; }
  _dir=$(printf '%s\n' "$_out" | sed -n 's/^  cd "\(.*\)" && claude .*/\1/p' | head -n 1)
  [ -d "$_dir" ] || { printf 'draft-ahead: plan-draft.sh start did not name the draft worktree of %s:\n%s\n' "$1" "$_out"; return 1; }
  # A draft stopped unsaved is resumed: its session goes on from what the last one kept.
  _how="drafting the plan of"
  case "$_out" in "plan-draft: resuming "*) _how="resuming the kept, unsaved draft of the plan of" ;; esac
  spawn draft "$1" "$_dir" "/serial-build:gate --draft $1$(standing_words)"
  printf 'draft-ahead: %s %s ahead, in the background, in %s (log: %s)\n' "$_how" "$1" "$_dir" "$ahead/draft-$1.log"
}
intake_branch() { sb_branch "intake-$1"; }
intake_wt() { printf '%s/intake-%s\n' "$(sb_state_dir)" "$1"; }
drop_intake() {
  _wt=$(intake_wt "$1"); _b=$(intake_branch "$1")
  [ ! -d "$_wt" ] || git worktree remove --force "$_wt" 2>/dev/null
  git worktree prune 2>/dev/null
  ! git show-ref -q --verify "refs/heads/$_b" || git branch -D -q "$_b" 2>/dev/null
  rm -f "$ahead/intake-$1" "$ahead/intake-$1.base"
}
start_intake() {
  _b=$(intake_branch "$1") _wt=$(intake_wt "$1")
  git worktree prune 2>/dev/null
  if git show-ref -q --verify "refs/heads/$_b" || [ -e "$_wt" ]; then drop_intake "$1"; fi
  git worktree add -q -b "$_b" "$_wt" HEAD 2>/dev/null || { printf 'draft-ahead: could not cut the worktree to write %s out in\n' "$1"; return 1; }
  git rev-parse HEAD > "$ahead/intake-$1.base"
  _there="$_wt/${prefix%/}"; _there=${_there%/}
  sb_seed_checkout "$(git rev-parse --show-toplevel)" "$_wt" "$_there"
  _why=$(printf '%s\n' "$alist" | awk -F '\t' -v g="$1" '$1 == "write" && $2 == g { print $3; exit }')
  [ -z "$_why" ] || _why=" It joins the active list (\"roadmap.active\") because $_why: say so in the commit message."
  spawn intake "$1" "$_there" "/serial-build:intake Write out the next one-line roadmap gate, $1, in full, with every section.$_why This checkout is a worktree cut from the project to write it out ahead, on the branch $_b: commit here, on that branch, and push nothing; the driver brings the commit into the project.$(standing_words)"
  printf 'draft-ahead: writing out the one-line gate %s ahead, in the background, in %s (log: %s)\n' "$1" "$_there" "$ahead/intake-$1.log"
}

# The active list, where "roadmap.active" is set: a gate then joins as soon as there is a place,
# ahead of the drafts, not only once no gate is left to draft.
alist=
case "$mode" in next|launch|land) alist=$(sb_active_list) ;; esac
# write_ahead: starts, or under --dry-run names, the next write-out; status 1 when there is none.
write_ahead() {
  intake_busy && return 1
  i=$(next_intake) && [ -n "$i" ] || return 1
  if [ -n "$dry" ]; then printf 'draft-ahead: would write out the one-line gate %s ahead, in the background\n' "$i"
  else start_intake "$i"; fi
}
case "$mode" in
  slots) slots ;;
  next)
    d=$(drafts)
    i=; { [ -z "$alist" ] && [ -n "$d" ]; } || i=$(next_intake)
    [ -z "$i" ] || printf 'intake %s\n' "$i"
    [ -z "$d" ] || printf '%s\n' "$d" | sed 's/^/draft /' ;;
  launch)
    s=$(slots); n=$(printf '%s\n' "$s" | sed -n 's/^start: //p')
    d=$(drafts)
    started=
    # Under lanes, what is not drafted for what it depends on is said once per gate and reason.
    waiting | while IFS="$(printf '\t')" read -r g u; do
      [ "$(cat "$ahead/waits-$g" 2>/dev/null)" = "$u" ] && continue
      [ -n "$dry" ] || printf '%s\n' "$u" > "$ahead/waits-$g"
      printf 'draft-ahead: %s is not drafted ahead: it depends on %s, not shipped yet\n' "$g" "$u"
    done
    if [ -n "$alist" ]; then
      # A full list is said once, not at every launch.
      full=$(printf '%s\n' "$alist" | awk -F '\t' '{ v[$1] = $2 } END { if (v["free"] + 0 == 0 && v["backlog"] && !("write" in v)) printf "%d of %d", v["active"], v["max"] }')
      if [ -z "$full" ]; then rm -f "$ahead/full"
      elif [ "$(cat "$ahead/full" 2>/dev/null)" != "$full" ]; then
        [ -n "$dry" ] || printf '%s\n' "$full" > "$ahead/full"
        printf 'draft-ahead: the active list is full (%s), so no gate is written out of the backlog until one ships\n' "$full"
      fi
      if [ -z "$nointake" ] && [ "$n" -gt 0 ] && write_ahead; then n=$((n - 1)); fi
    fi
    for g in $d; do
      [ "$n" -gt 0 ] || break
      if [ -n "$dry" ]; then started="$started $g"; n=$((n - 1)); continue; fi
      start_draft "$g" && n=$((n - 1)) && started="$started $g"
    done
    if [ -z "$alist" ] && [ -z "$d" ] && [ -z "$nointake" ] && [ "$n" -gt 0 ]; then write_ahead || :; fi
    if [ -n "$dry" ] && [ -n "$started" ]; then
      printf 'draft-ahead: would draft ahead, in the background:%s (%s at once now: %s cores, load %s)\n' \
        "$(printf '%s' "$started" | sed 's/ /, /g; s/^,//')" "$(printf '%s\n' "$s" | sed -n 's/^start: //p')" \
        "$(printf '%s\n' "$s" | sed -n 's/^cores: //p')" "$(printf '%s\n' "$s" | sed -n 's/^load: //p')"
    fi ;;
  land)
    for g in $(markers draft); do
      live draft "$g" && continue
      rm -f "$ahead/draft-$g"
      sh "$SB_SCRIPTS/plan-draft.sh" status "$g" >/dev/null 2>&1
      case $? in
        0) rm -f "$ahead/draft-$g.tries"
           printf 'draft-ahead: the plan of %s, drafted ahead, is saved; it is taken, with one review pass on what changed since, when %s is next.\n' "$g" "$g" ;;
        2) sh "$SB_SCRIPTS/plan-draft.sh" stop "$g" >/dev/null 2>&1
           t=$(cat "$ahead/draft-$g.tries" 2>/dev/null); case "$t" in ''|*[!0-9]*) t=0 ;; esac; t=$((t + 1))
           most=${SB_AHEAD_TRIES:-3}; case "$most" in ''|*[!0-9]*) most=3 ;; esac
           if [ "$t" -ge "$most" ]; then
             rm -f "$ahead/draft-$g.tries"; : > "$ahead/draft-$g.failed"
             printf 'draft-ahead: the session drafting %s ahead ended without saving a plan, as %s in a row have; what it wrote is kept on its draft branch, and %s is not drafted ahead again: the kept draft is resumed when it is next (log: %s).\n' "$g" "$t" "$g" "$ahead/draft-$g.log"
           else
             printf '%s\n' "$t" > "$ahead/draft-$g.tries"
             printf 'draft-ahead: the session drafting %s ahead ended without saving a plan; what it wrote is kept on its draft branch, and the next launch resumes it (log: %s).\n' "$g" "$ahead/draft-$g.log"
           fi ;;
      esac
    done
    for g in $(markers intake); do
      live intake "$g" && continue
      b=$(intake_branch "$g"); base=$(cat "$ahead/intake-$g.base" 2>/dev/null)
      fail() { drop_intake "$g"; : > "$ahead/intake-$g.failed"; printf 'draft-ahead: %s is written out when it is next, by the driver'"'"'s intake step: %s (log: %s).\n' "$g" "$1" "$ahead/intake-$g.log"; }
      if [ -z "$base" ] || ! git show-ref -q --verify "refs/heads/$b"; then fail "the worktree it was being written out in is gone"; continue; fi
      if [ -z "$(git rev-list "$base..$b" 2>/dev/null)" ]; then
        fail "the session writing it out ahead ended with no commit (intake waits for the owner before committing a new glossary entry or a contradiction of what they stated)"; continue
      fi
      files=$(git diff --name-only "$base" "$b")
      out=$(printf '%s\n' "$files" | grep -v "^${prefix}docs/")
      if [ -n "$out" ]; then fail "the session writing it out ahead changed files outside docs/ ($(printf '%s' "$out" | tr '\n' ' ' | sed 's/ $//')), which intake never does"; continue; fi
      top=$(git rev-parse --show-toplevel)
      dirty=$(cd "$top" && { git diff --name-only HEAD -- $files; git ls-files --others --exclude-standard -- $files; } 2>/dev/null | sort -u)
      if [ -n "$dirty" ] || ! git diff --cached --quiet 2>/dev/null; then
        printf 'draft-ahead: %s is written out ahead, and comes into the project once nothing of what it changed is uncommitted there%s.\n' "$g" "$( [ -z "$dirty" ] || printf ' (%s)' "$(printf '%s' "$dirty" | tr '\n' ' ' | sed 's/ $//')")"
        continue
      fi
      # The list may have filled while it was written: then it is not brought in, and is written
      # out again when its turn comes.
      if [ -n "$alist" ] && ! printf '%s\n' "$alist" | awk -F '\t' -v g="$g" '$1 == "write" && $2 == g { f = 1 } END { exit !f }'; then
        drop_intake "$g"
        printf 'draft-ahead: %s was written out ahead and is not brought in: the active list has no place for it now.\n' "$g"
        continue
      fi
      if (cd "$top" && git cherry-pick "$base..$b") >/dev/null 2>&1; then
        drop_intake "$g"
        printf 'draft-ahead: %s, written out ahead, is now in the project: %s.\n' "$g" "$(git log -1 --format='%h %s')"
      else
        (cd "$top" && git cherry-pick --abort) >/dev/null 2>&1
        fail "what was written out ahead does not apply to the project's ledger as it is now"
      fi
    done ;;
  wait)
    for k in draft intake; do
      live "$k" "$wgate" || continue
      limit=${SB_STEP_TIMEOUT:-7200}; case "$limit" in ''|*[!0-9]*) limit=7200 ;; esac
      pid=; [ ! -f "$ahead/$k-$wgate" ] || read -r pid _n < "$ahead/$k-$wgate"
      printf 'draft-ahead: waiting for the session started ahead to %s %s (log: %s)\n' "$([ "$k" = draft ] && echo "draft the plan of" || echo "write out")" "$wgate" "$ahead/$k-$wgate.log"
      t=0
      while live "$k" "$wgate"; do
        if [ "$limit" -gt 0 ] && [ "$t" -ge "$limit" ]; then
          kill -TERM "$pid" 2>/dev/null; sleep 5; kill -KILL "$pid" 2>/dev/null
          printf 'draft-ahead: it ran past %s seconds (SB_STEP_TIMEOUT) and was stopped.\n' "$limit"; break
        fi
        sleep 1; t=$((t + 1))
      done
      exit 0
    done
    # A draft that ended between the driver's land and this call is not yet landed: say so, so
    # the driver lands it and asks again, rather than stopping on a draft it thinks is unsaved.
    # (Land always settles a draft marker, saved or dropped, so this cannot repeat.)
    if [ -f "$ahead/draft-$wgate" ]; then
      printf 'draft-ahead: waiting for the session started ahead to draft the plan of %s (log: %s): it has ended, and is taken in now\n' "$wgate" "$ahead/draft-$wgate.log"
      exit 0
    fi
    exit 1 ;;
  status)
    any=
    for k in draft intake; do
      for g in $(markers "$k"); do
        any=1
        if live "$k" "$g"; then st=running; else st="ended, not yet landed"; fi
        printf '%s %s: %s (log: %s)\n' "$k" "$g" "$st" "$ahead/$k-$g.log"
      done
    done
    [ -n "$any" ] || echo "draft-ahead: no session started ahead is running." ;;
esac
exit 0

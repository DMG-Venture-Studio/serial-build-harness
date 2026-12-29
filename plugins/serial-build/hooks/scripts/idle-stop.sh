#!/bin/sh
# Stop: the coordinating session may not end a turn on idle hands without knowing it. When nothing
# is running and a gate is ready, the turn is held once and the session shown what status.sh --ready
# --all prints, so "nothing is being built" is only ever said with the list in front of it.
# Opt-in: "idle": {"stop": true} in the config of any project the session works above or in.
#
# It acts only in a session that runs the check-in: one with a scheduled prompt that names it
# (Claude Code's "session_crons"), or whose transcript shows the command given by hand.
# "idle.check_in" is the command's name (check-in). So never in a session that only builds a gate,
# in a driver's or a lane's (SB_STEP or SB_GATE is set), or in a subagent (agent_id).
# Running counts what sb_ready_rows sees (a lane, a driver, a worktree named for the gate and
# changed lately) and this session's own background agents ("background_tasks"), whatever they are
# working on. A background shell command does not count: it may be a watcher and may be a build, and
# nothing here can tell, so a turn whose only work is such a command is held once too.
# Never while stop_hook_active is set, and never twice in SB_IDLE_QUIET minutes (20) on the same
# list, so it cannot loop and a short exchange with the owner is not held at every reply.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/../.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
[ -z "${SB_STEP:-}${SB_GATE:-}" ] || { cat > /dev/null; exit 0; }
input=$(sb_flatten 2>/dev/null)
[ "$(sb_get "$input" stop_hook_active)" != true ] || exit 0
[ -z "$(sb_get "$input" agent_id)" ] || exit 0

# The first project that asks for this.
on=$(sb_session_projects | while IFS= read -r r; do
  sb_load_at "$r" && sb_hooks_on && [ "$(sb_get "$SB_CFG" idle.stop)" = true ] || continue
  c=$(sb_get "$SB_CFG" idle.check_in) || c=check-in
  printf '%s\t%s\n' "$r" "$c"; break
done)
[ -n "$on" ] || exit 0
root=${on%%"$(printf '\t')"*} name=${on#*"$(printf '\t')"}

# This session's own agents at work.
! printf '%s\n' "$input" | awk -F '\t' '$1 ~ /^background_tasks\.[0-9]+\.type$/ { print $2 }' |
  grep -qxE 'subagent|teammate|workflow|cloud session' || exit 0

# The session that runs the check-in. The name is compared as text, never as a pattern.
runs_it() {
  printf '%s\n' "$input" | awk -F '\t' -v c="$name" '$1 ~ /^session_crons\.[0-9]+\.prompt$/ && index($2, c) { f = 1 } END { exit !f }' && return 0
  t=$(sb_get "$input" transcript_path) && [ -f "$t" ] || return 1
  grep -qF -e "<command-name>/$name<" -e "<command-name>/serial-build:$name<" "$t" 2>/dev/null
}
runs_it || exit 0

SB_ROOT=$root
rows=$(sb_ready_rows run)
printf '%s\n' "$rows" | awk -F '\t' '$4 == "running" { r = 1 } $4 == "ready" { y = 1 } END { exit !(y && !r) }' || exit 0
# A driver between gates (nothing in flight yet) is work too.
sb_session_projects | { while IFS= read -r r; do
  (sb_load_at "$r" && sb_driver_pid >/dev/null) && exit 0; done; exit 1; } && exit 0

session=$(sb_get "$input" session_id) || session=unknown
case "$session" in */*) session=unknown ;; esac
seen="$(sb_state_dir)/idle-$session"
hash=$(printf '%s' "$rows" | sb_hash)
[ "$(cat "$seen" 2>/dev/null)" != "$hash" ] || [ -z "$(find "$seen" -mmin "-${SB_IDLE_QUIET:-20}" 2>/dev/null)" ] || exit 0
printf '%s\n' "$hash" > "$seen"
{
  printf 'serial-build: nothing is running, and work is ready: %s.\n' "$(printf '%s\n' "$rows" | sb_ready_head)"
  printf '%s\n' "$rows" | sb_ready_list
  (cd "$root" && sb_active_line)
  echo 'Start what is ready (a one-line gate: have an agent write it out and plan it), or, where there is a reason not to, tell the owner that nothing is running together with what each gate waits for. One choice of theirs that is open holds only the gates that name it.'
} >&2
exit 2

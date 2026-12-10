#!/bin/sh
# PostToolUse on Edit|Write|MultiEdit: runs each "checks.on_edit" rule whose
# paths match the edited file (lint, format check, a generator's drift check), so
# a violation is reported in the session that wrote it rather than in review.
# The rule's command runs with sh from the project root, with SB_FILE set to the
# edited path. Any failure: exit 2 with the output's tail on stderr, which the
# session reads and acts on. The project is the one the edited file is in, so a
# session started at a monorepo's root runs each project's rules on its files.
# No project: exit 0, silent.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/../.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"

input=$(sb_read_input "tool_input.file_path tool_input.notebook_path")
path=$(sb_get "$input" tool_input.file_path) || path=$(sb_get "$input" tool_input.notebook_path) || exit 0
[ -n "$path" ] || exit 0
{ sb_load_at "$(sb_hook_root "$path")" && sb_hooks_on; } || exit 0
rel=$(sb_rel "$path")
case "$rel" in /*|.claude/worktrees/*) exit 0 ;; esac
# A red-breaker agent's clone: its tests meet these rules when red-import.sh brings them home.
sb_red_clone "$path" >/dev/null && exit 0

# An edit to the code after the demo was verified (the brief marked, the agent's run recorded)
# leaves those marks behind the code. Say so once per mark, as it happens, so a fix made during
# the owner's demo is expected to be re-verified at handoff rather than found refused there.
notice=
case "$rel" in docs/*) ;; *)
  demof=$(sb_in_root "$(sb_demo_file)")
  if [ -f "$demof" ] && at=$(sed -n 's/^Refreshed: red clear at \([0-9a-f]\{7,40\}\)\.$/\1/p' "$demof" | tail -n 1) && [ -n "$at" ]; then
    seen="$(sb_state_dir)/drift-noticed-$at"
    if [ ! -f "$seen" ]; then
      mkdir -p "$(sb_state_dir)" 2>/dev/null && : > "$seen" 2>/dev/null
      notice="serial-build: $rel changed after the demo was verified (brief refreshed at $at). Before shipping, /serial-build:handoff re-verifies the change: the red lane on what changed where its record is stale, then the demo brief and the demo-runner agent's run; the owner's acceptance sentence still stands unless a check fails. next-step.sh drift lists what changed."
    fi
  fi ;;
esac
say_notice() { [ -n "$notice" ] && printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"%s"}}\n' "$notice"; return 0; }

n=$(sb_count "$SB_CFG" checks.on_edit)
[ "$n" -gt 0 ] || { say_notice; exit 0; }
out=$(mktemp "${TMPDIR:-/tmp}/sb-edit.XXXXXX") || exit 0
trap 'rm -f "$out"' EXIT
status=0
i=0
while [ "$i" -lt "$n" ]; do
  rule="checks.on_edit.$i"
  i=$((i + 1))
  run=$(sb_get "$SB_CFG" "$rule.run") || continue
  sb_match_any "$rel" "$SB_CFG" "$rule.paths" || continue
  name=$(sb_get "$SB_CFG" "$rule.name") || name=$run
  if ! SB_FILE=$rel sb_run_rule "$run" "$out"; then
    printf '%s failed after the edit to %s (command: %s):\n%s\n' "$name" "$rel" "$run" "$(tail -n 40 "$out")" >&2
    status=2
  fi
done
[ "$status" -eq 0 ] && say_notice
exit $status

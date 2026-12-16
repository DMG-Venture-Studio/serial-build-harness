#!/bin/sh
# PostToolUse on Edit|Write|MultiEdit|NotebookEdit: records, per session, each file of a project
# the session's edit tools wrote (lib.sh, sb_touched_file), so the end-of-turn check can tell this
# session's changes from another's in the same checkout (a driver's build, say) and keep a session
# working only on failures it caused. Only for a project with "checks.on_stop" rules; elsewhere,
# and outside every project, exit 0 silently.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/../.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
input=$(sb_read_input "session_id tool_input.file_path tool_input.notebook_path")
session=$(sb_get "$input" session_id 2>/dev/null) || exit 0
case "$session" in ''|*/*) exit 0 ;; esac
for key in tool_input.file_path tool_input.notebook_path; do
  p=$(sb_get "$input" "$key" 2>/dev/null) && [ -n "$p" ] || continue
  case "$p" in /*) ;; *) p="$(pwd)/$p" ;; esac
  r=$(sb_root_of "$p") || continue
  (
    sb_load_at "$r" && sb_hooks_on || exit 0
    [ "$(sb_count "$SB_CFG" checks.on_stop)" -gt 0 ] || exit 0
    rel=$(sb_rel_project "$p")
    case "$rel" in /*) exit 0 ;; esac
    f=$(sb_touched_file "$session")
    grep -qxF -- "$rel" "$f" 2>/dev/null || printf '%s\n' "$rel" >> "$f"
  )
done
exit 0

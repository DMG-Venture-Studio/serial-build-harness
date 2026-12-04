#!/bin/sh
# PostToolUse on Read|Edit|Write|MultiEdit|Bash|Glob|Grep: when a tool names a
# path in a project's inbox (the folder other sessions drop files into, named by
# "inbox" in .claude/serial-build.json), leave a per-session marker so the stop
# hook checks this session left the inbox empty.
# Which project: the one a named file or folder is in, and the one the command's
# working folder is in (or the session started in). For a session started above
# every project (a monorepo's root) with its working folder there too, every project
# below it whose inbox the tool names by its path from there (apps/x/claude_outputs).
# No project or no inbox: exit 0.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/../.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"

input=$(sb_read_input "session_id cwd tool_input.file_path tool_input.command tool_input.path tool_input.notebook_path tool_input.pattern")
named=
for key in tool_input.file_path tool_input.command tool_input.path tool_input.notebook_path tool_input.pattern; do
  named="$named $(sb_get "$input" "$key")"
done
session=$(sb_get "$input" session_id) || session=unknown
cwd=$(sb_get "$input" cwd) || cwd=$(pwd)

# mark ROOT [PREFIX]: marks ROOT's inbox when the tool names it (as PREFIX<inbox>, PREFIX
# defaulting to nothing, so any mention of the inbox's name counts).
mark() {
  sb_load_at "$1" && sb_hooks_on || return 0
  _in=$(sb_inbox) && [ -n "$_in" ] || return 0
  case "$named" in *"${2:-}$_in"*) ;; *) return 0 ;; esac
  _m="$(sb_state_dir)/inbox-$session"
  [ -f "$_m" ] || : > "$_m"
  # The stop hook finds the projects to check here, whichever folder the session started in.
  _s=$(sb_session_file "$session"); mkdir -p "${_s%/*}" 2>/dev/null
  grep -qxF "$SB_ROOT" "$_s" 2>/dev/null || printf '%s\n' "$SB_ROOT" >> "$_s"
}

roots=
for key in tool_input.file_path tool_input.path tool_input.notebook_path; do
  p=$(sb_get "$input" "$key") && [ -n "$p" ] && r=$(sb_root_of "$p") && roots="$roots$r
"
done
r=$(sb_hook_root "$cwd") && roots="$roots$r
"
if [ -n "$roots" ]; then
  printf '%s' "$roots" | LC_ALL=C sort -u | while IFS= read -r r; do mark "$r"; done
else
  sb_projects "${CLAUDE_PROJECT_DIR:-$cwd}" | while IFS= read -r r; do
    case "$r" in "${cwd%/}"/*) mark "$r" "${r#"${cwd%/}"/}/" ;; esac
    mark "$r" "$r/"
  done
fi
exit 0

#!/bin/sh
# Stop: a session that touched the inbox must leave it empty, each item moved to
# its home or deleted, so the inbox never becomes a second, unreviewed docs tree.
# Exit 2 with the remaining items on stderr, at most once per distinct listing
# (its checksum lives in the session marker), and never while stop_hook_active
# is set, so the block cannot loop. Checks the project the session started in and
# every project whose inbox it touched (inbox-touch.sh lists them), so a session
# started at a monorepo's root is held to each one. No project, no inbox, or
# untouched: exit 0.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/../.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"

input=$(sb_read_input "session_id stop_hook_active")
[ "$(sb_get "$input" stop_hook_active)" = true ] && exit 0
session=$(sb_get "$input" session_id) || session=unknown
touched=$(sb_session_file "$session")

# check ROOT: prints ROOT's remaining items and exits 1 when they block; 0 otherwise.
check() {
  { sb_load_at "$1" && sb_hooks_on; } || return 0
  inbox=$(sb_inbox) || return 0
  [ -n "$inbox" ] || return 0
  marker="$(sb_state_dir)/inbox-$session"
  [ -f "$marker" ] || return 0
  items=$(sb_inbox_items "$inbox")
  if [ -z "$items" ]; then
    rm -f "$marker"
    return 0
  fi
  hash=$(printf '%s' "$items" | sb_hash)
  [ "$(cat "$marker")" = "$hash" ] && return 0
  printf '%s\n' "$hash" > "$marker"
  where=$inbox; [ "$(sb_label "$SB_ROOT")" = serial-build: ] || where="$SB_ROOT/$inbox"
  printf '%s/ still holds items this session touched; move each to its home or delete it before stopping:\n%s\n' "$where" "$items" >&2
  return 1
}

{ sb_find_root "${CLAUDE_PROJECT_DIR:-$(pwd)}"; cat "$touched" 2>/dev/null; } | awk 'NF && !seen[$0]++' | {
  status=0
  while IFS= read -r r; do check "$r" || status=2; done
  exit $status
}

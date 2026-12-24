#!/bin/sh
# Stop: runs each "checks.on_stop" rule (usually a test suite) when files under
# its paths have uncommitted changes (and, for a rule with "unpushed": true, when
# commits not yet on the remote's default branch changed them), so a session cannot
# end its turn on red tests it caused. Another session may be mid-task in the same
# checkout (a driver's build, say), so a failure keeps this one working only when
# it made at least one of the failing changes (lib.sh, sb_mine: its edit tools wrote
# the file, or the file changed since it started and no other session's edit tools
# wrote it); a failure on others' changes alone is reported, and the turn may end.
# The result is remembered by a checksum of the changed files: an
# unchanged tree never re-runs, whether it last passed or failed. A failure blocks
# (exit 2, keeping the session working, with the failure on stderr) only the first
# time that exact tree fails; ending the turn again on the same tree is allowed,
# because re-running a suite that holds a committed red-lane test would otherwise
# block every turn. Never blocks while stop_hook_active is set, so it cannot loop.
# The failure is kept for the session-start hook, so the next session is told.
# While a driver runs for the project (advance.sh's marker names a live pid) and this
# session is not one of its steps (no SB_STEP), only the files this session's own edit
# tools wrote count: the driver's build or red-fix step has the tree half-finished, and
# running the suite on it at every turn end of the session that watches the driver finds
# nothing the step's own stop check and the gate's proofs would not, while it competes
# with the driver for the machine. With none of its own, the rule is skipped and no stamp
# is written; with some, the rule runs, remembered by those files alone, and a failure
# names only them.
# While a proof run holds the proof marker (run-proofs.sh, ship-gate.sh), it
# runs nothing: a proof may have the tree half-changed on purpose until it ends.
# Paths are relative to the project, which may be a subfolder of a larger
# repository. Needs git to see what changed; without it, does nothing.
# A session started above every project (a monorepo's root) runs this for each
# project below it, each on its own changed files, its messages tagged with the
# project's folder. No project: exit 0, silent.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/../.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
input=$(sb_read_input "stop_hook_active session_id")
[ "$(sb_get "$input" stop_hook_active)" = true ] && exit 0
session=$(sb_get "$input" session_id 2>/dev/null) || session=

# one ROOT: the checks for the project at ROOT, in a subshell of its own (its own
# traps and exit). Exit 2 when a check failed for the first time on this tree.
one() (
  { sb_load_at "$1" && sb_hooks_on; } || exit 0
  n=$(sb_count "$SB_CFG" checks.on_stop)
  [ "$n" -gt 0 ] || exit 0
  command -v git >/dev/null 2>&1 || exit 0
  git -C "$SB_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0

  pid=$(sb_proof_running); proofs=$?
  if [ "$proofs" -eq 0 ]; then
    printf 'serial-build: proofs are running (pid %s) and may have the tree half-changed on purpose, so the stop checks wait for a turn end after they finish.\n' "$pid"
    exit 0
  fi

  # A driver mid-step in this checkout, seen from a session that is not one of its steps.
  dpid=
  [ -z "${SB_STEP:-}" ] && dpid=$(sb_driver_pid) || dpid=
  touched=$(sb_touched_file "${session:-none}")

  changed=$(sb_changed_files)
  # Commits not yet pushed count only for a rule that asks for them (issue 74).
  unpushed= head=
  if printf '%s\n' "$SB_CFG" | awk -F '\t' '$1 ~ /^checks\.on_stop\.[0-9]+\.unpushed$/ && $2 == "true" { f = 1 } END { exit !f }'; then
    unpushed=$(sb_unpushed_files); head=$(git -C "$SB_ROOT" rev-parse -q --verify HEAD 2>/dev/null)
  fi
  [ -n "$changed$unpushed" ] || exit 0

  state=$(sb_state_dir)
  out=$(mktemp "${TMPDIR:-/tmp}/sb-stop.XXXXXX") || exit 0
  # Held while the rules run, so another script can tell the suite is still running.
  suite=$(sb_suite_marker)
  printf '%s stop-checks.sh\n' "$$" > "$suite"
  trap 'rm -f "$out" "$suite"' EXIT
  trap 'exit 1' INT TERM HUP
  status=0
  i=0
  while [ "$i" -lt "$n" ]; do
    rule="checks.on_stop.$i"
    stamp="$state/stop-$i"
    i=$((i + 1))
    run=$(sb_get "$SB_CFG" "$rule.run") || continue
    name=$(sb_get "$SB_CFG" "$rule.name") || name=$run
    files=$changed at=
    if [ -n "$unpushed" ] && [ "$(sb_get "$SB_CFG" "$rule.unpushed")" = true ]; then
      files=$(printf '%s\n%s\n' "$changed" "$unpushed" | sed '/^$/d' | LC_ALL=C sort -u); at=$head
    fi
    matched=$(printf '%s\n' "$files" | sb_filter "$SB_CFG" "$rule.paths")
    [ -n "$matched" ] || continue
    if [ -n "$dpid" ]; then
      own=
      [ -n "$session" ] && [ -f "$touched" ] && own=$(printf '%s\n' "$matched" | while IFS= read -r f; do
        [ -n "$f" ] && grep -qxF -- "$f" "$touched" && printf '%s\n' "$f"; done)
      if [ -z "$own" ]; then
        printf '%s not run: a driver runs for this project (pid %s) and its step has these changes half-finished; this session'"'"'s edit tools wrote none of them, so the step'"'"'s own check and the gate'"'"'s proofs cover them.\n' "$name" "$dpid"
        continue
      fi
      matched=$own
    fi
    # The commit is part of what was checked when unpushed commits are: a new one checks again.
    fingerprint=$( { printf '%s\n%s\n%s\n' "$run" "$at" "$matched"
      printf '%s\n' "$matched" | (cd "$SB_ROOT" && tr '\n' '\0' | xargs -0 cksum 2>/dev/null); } | sb_hash)
    last=$(cat "$stamp" 2>/dev/null)
    if [ "$last" = "$fingerprint:pass" ]; then continue; fi
    if [ "$last" = "$fingerprint:fail" ]; then
      printf '%s still fails on these unchanged files; it already said why, so this turn may end.\n' "$name"
      continue
    fi
    if sb_run_rule "$run" "$out"; then
      printf '%s\n' "$fingerprint:pass" > "$stamp"
      rm -f "$stamp.why"
      printf '%s passed on the uncommitted changes%s.\n' "$name" "${at:+ and the commits not yet pushed}"
    else
      printf '%s\n' "$fingerprint:fail" > "$stamp"
      { printf '%s failed at the last turn end (command: %s):\n' "$name" "$run"; tail -n 10 "$out"; } > "$stamp.why"
      if [ -n "$dpid" ]; then mine=$matched; else mine=$(printf '%s\n' "$matched" | sb_mine "$session"); fi
      if [ -z "$mine" ]; then
        # Not this session's changes: it is told, and its turn may end.
        printf '%s failed (command: %s), but on changes this session did not make: another session in this checkout (a driver'"'"'s build, say) may be mid-task. This turn may end; leave that work to its session. The changes: %s\n%s\n' "$name" "$run" "$(printf '%s' "$matched" | tr '\n' ' ')" "$(tail -n 20 "$out")"
        continue
      fi
      printf '%s failed on the changes (command: %s):\n%s\n' "$name" "$run" "$(tail -n 40 "$out")" >&2
      printf 'This session changed %s. Another session may be mid-task in this checkout too (a driver'"'"'s build, say): fix what this session changed, and leave another session'"'"'s work to it.\n' "$(printf '%s' "$mine" | tr '\n' ' ' | sed 's/ $//')" >&2
      [ "$proofs" -eq 2 ] && printf 'A proof run (pid %s) died without finishing, so this may be a temporary change it left in the tree, not yours; see git status.\n' "$pid" >&2
      status=2
    fi
  done
  exit $status
)

roots=$(sb_session_projects)
[ -n "$roots" ] || exit 0
tmp=$(mktemp -d "${TMPDIR:-/tmp}/sb-stops.XXXXXX") || exit 0
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' INT TERM HUP
printf '%s\n' "$roots" > "$tmp/roots"
worst=0
while IFS= read -r r; do
  one "$r" < /dev/null > "$tmp/out" 2> "$tmp/err"; c=$?
  [ "$c" -gt "$worst" ] && worst=$c
  # A project below the session's folder is named before its messages.
  label=$(sb_label "$r")
  emit() { if [ "$label" = serial-build: ]; then cat "$1"; else echo "$label"; sed 's|^serial-build: ||' "$1"; fi; }
  [ -s "$tmp/out" ] && emit "$tmp/out"
  [ -s "$tmp/err" ] && emit "$tmp/err" >&2
done < "$tmp/roots"
exit $worst

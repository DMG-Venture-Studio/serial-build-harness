#!/bin/sh
# Start the driver unattended, detached, for the project of the working folder: what the session
# that approves a plan runs, so the owner never has to type /serial-build:advance or say "auto
# mode". It starts nothing when:
#   - the project's config says "driver": {"autostart": false};
#   - a driver already runs for this project (the marker advance.sh keeps in the state folder);
#   - advance.sh --dry-run says the next step needs the owner, or that nothing is to run (it
#     prints why).
# While `fleet status --can-start` says this Mac is too loaded to start another driver, it waits,
# checking every SB_AUTOSTART_POLL seconds (default 60) for up to SB_AUTOSTART_WAIT seconds (default
# 1800), then gives up and says so. A fleet that is missing or cannot be read never blocks a start.
# The driver's output goes to <state>/advance/driver-<date>-<time>.log, which it prints. The
# arguments are passed to advance.sh as they are (--max-steps, --budget, --until ...).
#
# Usage: autostart.sh [advance.sh arguments]   (from the project root)
#   then, in the session that started it: /loop 30m /serial-build:check-in
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
sb_load_config || { echo "autostart: no usable .claude/serial-build.json here, so nothing to drive" >&2; exit 1; }
case "$(sb_get "$SB_CFG" driver.autostart 2>/dev/null)" in
  false) echo "autostart: off (\"driver\": {\"autostart\": false}); start the driver with /serial-build:advance"; exit 0 ;;
esac
if pid=$(sb_driver_pid); then
  echo "autostart: a driver already runs for this project (pid $pid); nothing started. Schedule the check-in if this session has none: /loop 30m /serial-build:check-in"
  exit 0
fi
dry=$(sh "$SB_PLUGIN/scripts/advance.sh" --dry-run "$@" 2>&1); dcode=$?
if [ "$dcode" -ne 0 ]; then
  printf 'autostart: nothing started; the driver would stop at once:\n%s\n' "$dry"
  exit 0
fi
case "$dry" in *"advance: nothing to run now"*)
  printf 'autostart: nothing started; there is nothing to run:\n%s\n' "$dry"; exit 0 ;;
esac
fleet=${SB_FLEET:-fleet}
waited=0 wait_max=${SB_AUTOSTART_WAIT:-1800} poll=${SB_AUTOSTART_POLL:-60}
if command -v "$fleet" >/dev/null 2>&1; then
  while :; do
    line=$("$fleet" status --can-start 2>&1); fc=$?
    [ "$fc" -eq 1 ] || break
    if [ "$waited" -ge "$wait_max" ]; then
      printf 'autostart: nothing started; this Mac stayed too loaded for %ss (%s). The check-in starts it once there is room.\n' "$waited" "$line"
      exit 0
    fi
    [ "$waited" -gt 0 ] || printf 'autostart: waiting for room on this Mac: %s\n' "$line"
    sleep "$poll"; waited=$((waited + poll))
  done
fi
[ -n "${SB_CLAUDE_ARGS:-}" ] || echo "autostart: note: SB_CLAUDE_ARGS is not set, so headless steps get no permission arguments and stop at a prompt they cannot answer; the usual choice is --permission-mode acceptEdits --permission-prompts none"
dir="$(sb_state_dir)/advance"; mkdir -p "$dir"
log="$dir/driver-$(date +%Y%m%d-%H%M%S).log"
nohup sh "$SB_PLUGIN/scripts/advance.sh" "$@" > "$log" 2>&1 < /dev/null &
pid=$!
printf 'autostart: driver started (pid %s), log %s\n' "$pid" "$log"
echo "autostart: now schedule the check-in in this session: /loop 30m /serial-build:check-in"

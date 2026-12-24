#!/bin/sh
# Unattended by default (0.40.0): autostart.sh starts the driver detached once this Mac has room,
# the driver keeps a marker so a second one is refused, the session start asks for the check-in
# again while a driver runs, and the check-in skill and the skills that start a driver say so.
# Usage: sh tests/unattended.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
echo "== running with: $SHELL_UNDER_TEST"

own="$WORK/own"; mkdir -p "$own/.claude" "$own/tools" && (cd "$own" && git init -q)
printf '{"version":1,"owner":{"name":"Ada"},"driver":{"next":"sh tools/next.sh"}}\n' > "$own/.claude/serial-build.json"
cat > "$own/tools/next.sh" <<'NEXT'
[ "${1:-}" = owner-state ] && exit 0
n=$(cat tools/state)
[ "$n" -lt 2 ] || { printf 'gate: -\nstep: none\nwhy: nothing is pending\n'; exit 3; }
printf 'gate: g1\nstep: build\nwhy: step %s\nrun: /own-build g1\n' "$n"; exit 0
NEXT
echo 0 > "$own/tools/state"; commit "$own" scope >/dev/null
cat > "$WORK/fakeclaude" <<'FC'
#!/bin/sh
n=$(cat tools/state); echo $((n + 1)) > tools/state; git add -A && git commit -qm "step $n"
printf '{"type":"result","total_cost_usd":0}\n'
FC
chmod +x "$WORK/fakeclaude"
# A fleet that says this Mac is loaded for the first FAKE_BUSY calls, then has room.
cat > "$WORK/fakefleet" <<'FF'
#!/bin/sh
c=$(cat "$FAKE_FLEET_N" 2>/dev/null); c=${c:-0}; echo $((c + 1)) > "$FAKE_FLEET_N"
if [ "$c" -lt "${FAKE_BUSY:-0}" ]; then echo "this Mac: load 30 on 8 cores: safe to start another local driver or stack: no"; exit 1; fi
echo "this Mac: load 1 on 8 cores: safe to start another local driver or stack: yes"; exit 0
FF
chmod +x "$WORK/fakefleet"
export FAKE_FLEET_N="$WORK/fleet.n" SB_CLAUDE="$WORK/fakeclaude" SB_FLEET="$WORK/fakefleet" SB_AUTOSTART_POLL=1
export FAKE_BUSY=0 SB_CLAUDE_ARGS=x
statedir=
# wait_driver: until the detached driver has run both steps and its marker is gone, at most 60 seconds.
wait_driver() { _w=0; while { [ "$(cat "$own/tools/state")" != 2 ] || [ -f "$statedir/driver.pid" ]; } && [ "$_w" -lt 60 ]; do sleep 1; _w=$((_w + 1)); done; }

echo "-- autostart waits for room on this Mac, then starts the driver detached"
: > "$FAKE_FLEET_N"; FAKE_BUSY=2; script "$own" autostart.sh
expect "it waits while the fleet says this Mac is too loaded, then starts" 0 "waiting for room on this Mac: this Mac: load 30"
check "it says the driver started, its log, and to schedule the check-in" 'printf "%s" "$out" | grep -q "^autostart: driver started (pid [0-9]*), log " && printf "%s" "$out" | grep -q "/loop 30m /serial-build:check-in"' "$out"
check "(it asked the fleet three times: two loaded, one with room)" '[ "$(cat "$FAKE_FLEET_N")" = 3 ]' "$(cat "$FAKE_FLEET_N")"
log=$(printf '%s\n' "$out" | sed -n 's/^autostart: driver started (pid [0-9]*), log //p')
statedir=${log%/advance/*}
wait_driver
check "the detached driver ran every step to the end and left no marker" '[ "$(cat "$own/tools/state")" = 2 ] && [ ! -f "$statedir/driver.pid" ] && [ -s "$log" ]' "$(cat "$own/tools/state") $(cat "$log" 2>/dev/null)"

echo "-- autostart starts nothing when there is nothing to start"
FAKE_BUSY=0
script "$own" autostart.sh
check "nothing pending: nothing started, and the dry run's words say why" 'printf "%s" "$out" | grep -q "^autostart: nothing started; there is nothing to run" && printf "%s" "$out" | grep -q "nothing is pending" && ! printf "%s" "$out" | grep -q "driver started"' "$out"
echo 0 > "$own/tools/state"; commit "$own" again >/dev/null
: > "$FAKE_FLEET_N"; FAKE_BUSY=99; export SB_AUTOSTART_WAIT=2; script "$own" autostart.sh; FAKE_BUSY=0; unset SB_AUTOSTART_WAIT
check "a Mac that stays loaded: it gives up after its wait and starts nothing" 'printf "%s" "$out" | grep -q "stayed too loaded for 2s" && [ ! -f "$statedir/driver.pid" ] && [ "$(cat "$own/tools/state")" = 0 ]' "$out"
sleep 30 & sleeper=$!
echo "$sleeper" > "$statedir/driver.pid"
script "$own" autostart.sh
expect "a driver already running: nothing started" 0 "a driver already runs for this project (pid $sleeper); nothing started"
(cd "$own" && "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 1) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "and advance.sh refuses a second driver for the same project" '[ "$code" -eq 1 ] && printf "%s" "$out" | grep -q "a driver already runs for this project (pid $sleeper)" && [ "$(cat "$own/tools/state")" = 0 ]' "$code $out"
out=$(cd "$own" && printf '{"session_id":"s1"}' | "$SHELL_UNDER_TEST" "$H/session-start.sh" 2>&1)
check "a session that starts while a driver runs is told to schedule the check-in again" 'printf "%s" "$out" | grep -q "a driver runs for this project (pid $sleeper.*/loop 30m /serial-build:check-in"' "$out"
kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null
out=$(cd "$own" && printf '{"session_id":"s1"}' | "$SHELL_UNDER_TEST" "$H/session-start.sh" 2>&1)
check "a stale marker (its process gone) counts as no driver" '! printf "%s" "$out" | grep -q "a driver runs for this project"' "$out"
sed 's/"driver":{/"driver":{"autostart":false,/' "$own/.claude/serial-build.json" > "$WORK/c" && cp "$WORK/c" "$own/.claude/serial-build.json"; commit "$own" off >/dev/null
script "$own" autostart.sh
expect "driver.autostart false: off, and it names the manual start" 0 "autostart: off"
script "$own" check-config.sh
check "check-config describes the setting" 'printf "%s" "$out" | grep -q "driver: not started by itself"' "$out"
sed 's/"autostart":false/"autostart":"maybe"/' "$own/.claude/serial-build.json" > "$WORK/c" && cp "$WORK/c" "$own/.claude/serial-build.json"
script "$own" check-config.sh
check "and refuses a value that is not true or false" 'printf "%s" "$out" | grep -q "\"driver.autostart\" is true or false"' "$out"

echo "-- the skills start it, and the check-in is the net"
check "the gate skill starts the driver with autostart.sh and schedules the check-in once a plan is approved" 'grep -q "scripts/autostart.sh" "$P/skills/gate/SKILL.md" && grep -q "/loop 30m /serial-build:check-in" "$P/skills/gate/SKILL.md"'
check "the advance skill is the model's to start, unattended being the default" '! grep -q "^disable-model-invocation" "$P/skills/advance/SKILL.md" && grep -q "Unattended is the default" "$P/skills/advance/SKILL.md" && grep -q "scripts/autostart.sh" "$P/skills/advance/SKILL.md"'
ci="$P/skills/check-in/SKILL.md"
check "the check-in skill exists, cuts waste before it reports, and replies in five lines" '[ -f "$ci" ] && grep -q "^name: check-in" "$ci" && grep -q "Waste first, before reporting anything" "$ci" && grep -q "at most five lines" "$ci"'
check "it restarts a driver stopped for an environment reason through autostart.sh, and cuts process without asking, floors included" 'grep -q "An environment reason" "$ci" && grep -q "scripts/autostart.sh" "$ci" && grep -q "loosens a floor too" "$ci"'
check "a project's stricter rule on cuts that loosen a floor wins over the check-in's own" 'grep -q "A project.s own rule that is stricter wins" "$ci"'
check "new projects are scoped to run unattended" 'grep -q "\"demos\": \"run\"" "$P/skills/scope/SKILL.md"'

finish

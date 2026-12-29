#!/bin/sh
# Lanes on fleet workers ("lanes": {"runner": "fleet"}): lane-remote.sh sends the plugin and a
# short script through `fleet exec --remote-only`; the worker clones origin, runs the lane, and
# keeps a lane that stops on origin as serial-build/lane-<gate>, to go on from next time. lanes.sh
# sizes such lanes from the fleet's workers, not this Mac. The fleet and the lane are stand-ins:
# the fake fleet runs the command in a copy of the folder sent, as a worker would.
# Usage: sh tests/lane-remote.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
echo "== running with: $SHELL_UNDER_TEST"

mkdir -p "$WORK/bin" "$WORK/slots"
# The fake fleet: "exec ... -- cmd" copies the folder it is run from to a slot of its own and runs
# cmd there (logging its arguments); "status --json" prints $FLEET_STATUS. FLEET_FAIL=1 makes exec
# fail as fleet does when no worker fits.
cat > "$WORK/bin/fleet" <<'EOF'
#!/bin/sh
case "$1" in
  status) printf '%s\n' "${FLEET_STATUS:-}"; exit 0 ;;
  exec) shift
    printf '%s\n' "$*" >> "$FLEET_LOG"
    if [ -n "${FLEET_FAIL:-}" ]; then echo "fleet: FLEET-ERROR 120 no-fit: no worker fits" >&2; exit 120; fi
    while [ $# -gt 0 ] && [ "$1" != -- ]; do shift; done; shift
    slot=$(mktemp -d "$SLOTS/s.XXXXXX") || exit 1
    cp -R . "$slot/w" && cd "$slot/w" && "$@" ;;
esac
EOF
chmod +x "$WORK/bin/fleet"
export SB_FLEET="$WORK/bin/fleet" FLEET_LOG="$WORK/fleet.log" SLOTS="$WORK/slots"

# The fake lane, run on the "worker" in the clone of origin: it finds the gate's lane clone where
# lane.sh puts it (cloning it when absent), logs whether an earlier stopped run's commit is
# there, and then, as $LANE_END says: "ship" commits and pushes to main (exit 0), "stop" commits
# and stops for the owner (exit 2).
cat > "$WORK/fakelane" <<'EOF'
g=$1
where=$(sh "$PLUGIN/scripts/lane.sh" --where "$g") || exit 1
[ -d "$where/.git" ] || git clone -q "$(git remote get-url origin)" "$where" || exit 1
cd "$where" || exit 1
echo "on-worker ${SB_ON_WORKER:-unset}" >> "$LANE_LOG"
if [ -f "work-$g.txt" ]; then echo "resumed $g" >> "$LANE_LOG"; else echo "fresh $g" >> "$LANE_LOG"; fi
echo "step" >> "work-$g.txt"; git add -A && git -c user.name=t -c user.email=t@t commit -qm "lane work on $g"
case "$LANE_END" in
  ship) mkdir -p docs/done && cp "$ENTRY" docs/done/g1.md && rm -f docs/roadmap/g1.md && git add -A && git -c user.name=t -c user.email=t@t commit -qm "g1 shipped" && git push -q origin HEAD:main && echo "lane $g: shipped, and origin has it" && exit 0 ;;
  stop) exit 2 ;;
esac
exit 1
EOF
export SB_REMOTE_LANE_CMD="sh $WORK/fakelane" PLUGIN="$P" LANE_LOG="$WORK/lane.log"
CFG='{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes":{"runner":"fleet","fleet":{"cpus":6,"docker":true,"secrets":["RAILWAY_TOKEN","OTHER_KEY"]}},"red":{"test_paths":["tests/**"]}}'
entry() {
  _t=$(printf '## %s\n\nDate: 2026-10-01\n\nStage: one\n\nSummary: it shipped.\n\nAccepted: "Yes."\nAccepted by: Ada\n' "$1")
  printf '%s\n<!-- ship-gate %s -->\n' "$_t" "$(printf '%s\n' "$_t" | cksum | awk '{print $1 "-" $2}')"
}
# project DIR: a project in the files layout with one gate, g1, written out and ready, pushed to
# an origin (DIR.git).
project() {
  mkdir -p "$1/.claude" "$1/docs/roadmap" "$1/docs/done" "$1/docs/plan" "$1/docs/decisions/sources" "$1/docs/tech" && (cd "$1" && git init -q -b main)
  printf '%s\n' "$CFG" > "$1/.claude/serial-build.json"
  for f in design glossary tech/architecture; do printf '# %s\n\nPlain prose.\n' "${f##*/}" > "$1/docs/$f.md"; done
  printf '# Done\n' > "$1/docs/done.md"; printf '# Open questions\n' > "$1/docs/open.md"
  printf '# Roadmap\n\n## Stage: one\n\nGoal: a greeting.\n\nLater:\n- g1: a greeting.\n' > "$1/docs/roadmap.md"
  printf '# g1\n\nBuilds: a greeting.\n\nDemo: run it. Break it: give it nothing.\n\nDepends on: none.\n\nDecided: nothing yet.\n\nDecide by proof: nothing.\n\nOpen: none.\n\nQA: the test suite.\n\nTried to break:\n- nothing given\n\nAcceptance: Ada can say g1 works.\n' > "$1/docs/roadmap/g1.md"
  commit "$1" scope
  git init -q --bare -b main "$1.git"; (cd "$1" && git remote add origin "$1.git" && git push -q -u origin main) >/dev/null 2>&1
}
entry g1 > "$WORK/entry-g1"; export ENTRY="$WORK/entry-g1"

echo "-- lane-remote.sh: the lane runs on a worker, from a clone of origin"
p="$WORK/p"; project "$p"; : > "$LANE_LOG"; : > "$FLEET_LOG"
LANE_END=stop script "$p" lane-remote.sh g1 -- --budget 5
check "it is sent with fleet exec --remote-only, the config's threads, Docker and each secret it names" '[ "$code" = 2 ] && grep -q -- "-q --remote-only --cpus 6 --docker --secret RAILWAY_TOKEN --secret OTHER_KEY -- sh run.sh" "$FLEET_LOG"' "$out $(cat "$FLEET_LOG")"
check "the lane is marked as on a worker, so its proofs run there and not through proofs.runner" 'grep -qx "on-worker 1" "$LANE_LOG"' "$(cat "$LANE_LOG")"
check "a lane that stops keeps its commits on origin as serial-build/lane-g1" 'git -C "$p.git" rev-parse -q --verify refs/heads/serial-build/lane-g1 >/dev/null && printf "%s" "$out" | grep -q "kept there as serial-build/lane-g1" && grep -qx "fresh g1" "$LANE_LOG"' "$out"
check "nothing of the lane is left in the worker's slot" '[ -z "$(find "$SLOTS" -name "sbl.*" 2>/dev/null)" ]' "$(find "$SLOTS" -maxdepth 3 2>/dev/null)"
check "origin's main is untouched" '[ "$(git -C "$p.git" rev-parse main)" = "$(git -C "$p" rev-parse HEAD)" ]' ""
# fleet sends no environment: what lanes.sh told the lane has to be in the script it sends.
printf 'echo "admitted ${SB_ADMITTED_GATE:-none}: ${SB_ADMITTED_WHY:-}" >> "$LANE_LOG"\nexit 2\n' > "$WORK/admitlane"
cat > "$WORK/bin/no-env" <<'EOF'
#!/bin/sh
unset SB_ADMITTED_GATE SB_ADMITTED_WHY; exec "$WORK_FLEET" "$@"
EOF
chmod +x "$WORK/bin/no-env"; export WORK_FLEET="$WORK/bin/fleet"
(cd "$p" && SB_FLEET="$WORK/bin/no-env" SB_REMOTE_LANE_CMD="sh $WORK/admitlane" SB_ADMITTED_GATE=g1 SB_ADMITTED_WHY="one's 'turn'" "$SHELL_UNDER_TEST" "$S/lane-remote.sh" g1) > "$WORK/out" 2>&1; out=$(cat "$WORK/out")
check "a lane the scheduler admitted to the active list is told so on the worker, with why" 'grep -qx "admitted g1: one.s .turn." "$LANE_LOG"' "$out $(cat "$LANE_LOG")"
: > "$LANE_LOG"
LANE_END=ship script "$p" lane-remote.sh g1
check "the next remote run of the gate goes on from that branch, and once it ships the branch is deleted" '[ "$code" = 0 ] && grep -qx "resumed g1" "$LANE_LOG" && printf "%s" "$out" | grep -q "goes on from serial-build/lane-g1" && ! git -C "$p.git" rev-parse -q --verify refs/heads/serial-build/lane-g1 >/dev/null && [ "$(git -C "$p.git" show main:work-g1.txt | grep -c step)" = 2 ]' "$out $(cat "$LANE_LOG")"
export FLEET_FAIL=1; script "$p" lane-remote.sh g1; unset FLEET_FAIL
check "when no worker can take it, the lane ends 4 (to be started again) and says so, with fleet's own line" '[ "$code" = 4 ] && printf "%s" "$out" | grep -q "no worker ran the lane of g1" && printf "%s" "$out" | grep -q "FLEET-ERROR 120"' "$out"
rm -f "$WORK/trace"; export FLEET_FAIL=1 GIT_TRACE="$WORK/trace"; script "$p" lane-remote.sh g1; unset FLEET_FAIL GIT_TRACE
check "the folder sent has no git maintenance running in it, which would move files as fleet copies them" 'grep -q "commit -qm .lane g1" "$WORK/trace" && ! grep -q "maintenance run" "$WORK/trace"' "$(grep -n 'commit\|maintenance' "$WORK/trace")"
(cd "$p" && SB_FLEET="$WORK/no-such-fleet" "$SHELL_UNDER_TEST" "$S/lane-remote.sh" g1) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "with no fleet command, it refuses" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "no fleet command here"' "$out"

echo "-- lane-remote.sh: a lane built here is handed over through origin, not started again"
h="$WORK/h"; project "$h"; : > "$LANE_LOG"
hw=$(cd "$h" && "$SHELL_UNDER_TEST" "$S/lane.sh" --where g1); git clone -q "$h.git" "$hw"
(cd "$hw" && echo "step" > work-g1.txt && git add -A && git -c user.name=t -c user.email=t@t commit -qm "built here")
echo dirty >> "$hw/work-g1.txt"
LANE_END=stop script "$h" lane-remote.sh g1
check "a lane built here with uncommitted work is refused, and nothing is sent" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "holds uncommitted work beside its 1 commit" && ! grep -q "fresh g1\|resumed g1" "$LANE_LOG"' "$out"
(cd "$hw" && git checkout -q -- work-g1.txt)
LANE_END=stop script "$h" lane-remote.sh g1
check "its commits are pushed as serial-build/lane-g1, and the worker goes on from them" 'printf "%s" "$out" | grep -q "the lane of g1 built here holds 1 commit(s) not on origin; pushed as serial-build/lane-g1" && grep -qx "resumed g1" "$LANE_LOG"' "$out $(cat "$LANE_LOG")"

echo "-- lanes.sh: a fleet project's lanes are sized from the workers"
W1='{"name":"i9a","online":true,"lanes_free":12,"ram_free_gb":50,"tools":["claude","docker","git"]}'
q="$WORK/q"; project "$q"
export FLEET_STATUS="{\"workers\":[$W1]}"
script "$q" lanes.sh --dry-run
check "a dry run says the gate would start on a fleet worker, and which has room" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "would start g1 on a fleet worker, if one has room then (a fleet worker has room: i9a (12 lanes, 50 GB free))"' "$out"
export FLEET_STATUS='{"workers":[{"name":"i9a","online":false,"lanes_free":0,"ram_free_gb":0,"tools":[]},{"name":"i9b","online":true,"lanes_free":3,"ram_free_gb":4,"tools":["claude"]},{"name":"i9c","online":true,"lanes_free":3,"ram_free_gb":40,"tools":["git"]}]}'
script "$q" lanes.sh --dry-run
check "no room: offline, too little memory for a lane, no Claude Code, each named" 'printf "%s" "$out" | grep -q "no fleet worker has room: i9a offline; i9b has 4 GB free, under 8; i9c has no Claude Code"' "$out"
export FLEET_STATUS="{\"workers\":[$W1]}"
: > "$LANE_LOG"; : > "$FLEET_LOG"
LANE_END=ship SB_LANES="$WORK/qlanes" script "$q" lanes.sh
check "a run starts the lane on the fleet, and it ships" 'grep -q -- "--remote-only" "$FLEET_LOG" && printf "%s" "$out" | grep -q "g1 runs on the fleet" && printf "%s" "$out" | grep -q "g1: shipped" && git -C "$q.git" cat-file -e main:work-g1.txt' "$out $(cat "$FLEET_LOG")"

echo "-- check-config"
script "$q" check-config.sh
check "the config check names the fleet runner" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "lanes.runner: fleet"' "$out"
printf '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes":{"runner":"cloud","fleet":{"cpus":0,"secrets":["bad-name"]}},"red":{"test_paths":["tests/**"]}}\n' > "$WORK/bad.json"
script "$q" check-config.sh "$WORK/bad.json"
check "an unknown runner, and a fleet key out of range, are errors" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "\"lanes.runner\" is \"cloud\"" && printf "%s" "$out" | grep -q "\"lanes.fleet.cpus\" is \"0\"" && printf "%s" "$out" | grep -q "\"lanes.fleet.secrets\" names \"bad-name\""' "$out"

finish

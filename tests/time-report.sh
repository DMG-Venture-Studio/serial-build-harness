#!/bin/sh
# time-report.sh: where the drivers' time went, read from every usage.tsv the driver wrote for a
# project (the main checkout's and each lane's), and the one-paragraph summary advance.sh prints
# when it stops, at most once a day.
# Usage: sh tests/time-report.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
echo "== running with: $SHELL_UNDER_TEST"

# logs_of PATH: the driver's logs folder for a checkout at PATH, as advance.sh names it.
logs_of() { printf '%s/serial-build-%s/%s/advance\n' "$TMPDIR" "$(id -u)" "$(printf '%s' "$1" | cksum | awk '{print $1}')"; }
# row EPOCH GATE STEP MODEL TURNS SECONDS IN CACHE-WRITE CACHE-READ OUT: one usage.tsv row.
row() { printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$SB_TODAY" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" "${10}"; }
now=$(date +%s) today=$SB_TODAY

# A project with a main checkout and one lane, each with its own logs.
p="$WORK/proj"
mkdir -p "$p/.claude" "$p/docs/plan" && (cd "$p" && git init -q)
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}\n' > "$p/.claude/serial-build.json"
export SB_LANES="$WORK/lanes"
lane="$SB_LANES/gate-b"
mkdir -p "$lane/docs/plan"
script "$p" time-report.sh
expect "with no step recorded, the report says so in one friendly line and exits 0" 0 "No driver step was recorded in the last 7 day(s)"
check "(and names the lane it looked in)" 'printf "%s" "$out" | grep -q "and 1 lane(s)"' "$out"
script "$p" time-report.sh --brief
check "--brief with no step recorded prints nothing" '[ "$code" -eq 0 ] && [ -z "$out" ]' "$out"
script "$p" time-report.sh --json
check "--json with no step recorded is still well-formed, with zero steps" '[ "$code" -eq 0 ] && printf "%s" "$out" > "$WORK/j0" && LC_ALL=C awk -f "$S/json.awk" < "$WORK/j0" >/dev/null && [ "$(jget "$WORK/j0" total.steps)" = 0 ]' "$out"

m=$(logs_of "$p") l=$(logs_of "$lane")
mkdir -p "$m" "$l"
# Main: a build of gate-a (two models, one step: an hour), a red run (20 min); and ten days ago,
# a half-hour build, the period before. Lane: a 90-minute build of gate-b, a 5-minute commit.
{
  row $((now - 3600)) gate-a build opus 10 3600 100 2000 900000 500
  row $((now - 3600)) gate-a build haiku 2 3600 10 20 3000 50
  row $((now - 7000)) gate-a red opus 5 1200 100 100 100000 100
  row $((now - 10 * 86400)) gate-a build opus 3 1800 1 1 1 1
} > "$m/usage.tsv"
{
  row $((now - 5000)) gate-b build opus 10 5400 100 2000 1900000 500
  row $((now - 2000)) gate-b commit opus 1 300 1 1 1 1
} > "$l/usage.tsv"
printf '%s\t%s\tgate-a\tapprove\tA plan waits.\n' $((now - 20000)) "$today" > "$m/stops.tsv"
printf '%s\t%s\tgate-b\tdemo\tThe demo is yours.\n' $((now - 1000)) "$today" > "$l/stops.tsv"
printf '# gate-b\n\n## Red\n\nRed run: %s, 3 attempts, 1 findings. Source: `red-b`. Cut from `abc1234`. Cost: 26 min, 1.4M tokens.\n\nRed run: 2000-01-01, 1 attempts, 0 findings. Source: `old`. Cost: 5 min.\n' "$today" > "$lane/docs/plan/gate-b.md"
# The same run line, as the plan filed as a decision source holds it: counted once.
mkdir -p "$p/docs/decisions/sources"; grep '^Red run: ' "$lane/docs/plan/gate-b.md" > "$p/docs/decisions/sources/plan-gate-b.md"

script "$p" time-report.sh
expect "the report reads the main checkout's logs and the lane's" 0 "the main checkout and 1 lane(s)"
check "totals: 2.9 h over 4 steps (a step's two model rows counted once), 26 turns, 2.9M tokens" 'printf "%s" "$out" | grep -q "Driver time: 2.9 h over 4 step(s) and 26 turns, 2.9M tokens"' "$out"
check "steps ranked largest first, each with its share: building, then the red lane, then committing" '[ "$(printf "%s\n" "$out" | sed -n "/^By kind of step/,/^Gates/p" | sed -n "2,4p" | awk "{ print \$1 }" | tr "\n" " ")" = "building red committing " ] && printf "%s" "$out" | grep -q "building  *2.5 h   86%  2 step(s)"' "$out"
check "per gate, longest first, the lane's marked" 'printf "%s\n" "$out" | sed -n "/^Gates that took longest/{n;p;}" | grep -q "gate-b  *1.6 h  2 step(s), in a lane" && printf "%s" "$out" | grep -q "gate-a  *1.3 h  2 step(s)$"' "$out"
check "the period before: 30 min over 1 step, so up 483%" 'printf "%s" "$out" | grep -q "The 7 days before: 30 min over 1 step(s), so up 483%."' "$out"
check "stops for the owner, how long each sat before the next run, and the one still waiting" 'printf "%s" "$out" | grep -q "Stops for you: 2 (approve a plan 1, your demo 1); they waited 3.6 h in all, each until a driver next ran there (or until now), the longest 3.3 h (gate-a, approve a plan); 1 still waiting, 17 min so far."' "$out"
check "red runs dated in the period, each once, with their recorded cost and the driver's red steps" 'printf "%s" "$out" | grep -q "Red lane: 1 run(s) dated in the period in the plans, costing 26 min and 1.4M tokens by their own records (1 of 1 give a cost); the driver.s red steps took 20 min"' "$out"
check "it ends with the biggest cost and what would cut it most" 'printf "%s\n" "$out" | tail -n 2 | head -n 1 | grep -q "^Biggest cost: waiting for you, 3.6 h in all" && printf "%s\n" "$out" | tail -n 1 | grep -q "^What would cut it most: .*standing order (advance.sh --until <gate>)"' "$out"
check "it fits a busy owner: at most 20 lines" '[ "$(printf "%s\n" "$out" | grep -c .)" -le 20 ]' "$out"

script "$p" time-report.sh --json
printf '%s' "$out" > "$WORK/j1"
check "--json is well-formed" '[ "$code" -eq 0 ] && LC_ALL=C awk -f "$S/json.awk" < "$WORK/j1" >/dev/null' "$out"
check "(with the same figures: totals, ranking, gates, the period before, stops, red)" '[ "$(jget "$WORK/j1" total.seconds)" = 10500 ] && [ "$(jget "$WORK/j1" by_step.0.step)" = building ] && [ "$(jget "$WORK/j1" by_step.0.share)" = 86 ] && [ "$(jget "$WORK/j1" by_gate.0.gate)" = gate-b ] && [ "$(jget "$WORK/j1" by_gate.0.lane)" = true ] && [ "$(jget "$WORK/j1" previous.seconds)" = 1800 ] && [ "$(jget "$WORK/j1" stops.count)" = 2 ] && [ "$(jget "$WORK/j1" stops.still_waiting)" = 1 ] && [ "$(jget "$WORK/j1" red.runs)" = 1 ] && [ "$(jget "$WORK/j1" red.cost_minutes)" = 26 ]' "$out"

script "$p" time-report.sh --days 30
check "--days widens the period: the old build counts, and nothing is before it" '[ "$code" -eq 0 ] && printf "%s" "$out" | grep -q "over 5 step(s)" && printf "%s" "$out" | grep -q "The 30 days before: nothing recorded"' "$out"
script "$p" time-report.sh --days x
expect "a --days that is no number is refused" 1 "usage"

# Without stops written down (an older driver), the report says it cannot tell.
mv "$m/stops.tsv" "$WORK/m-stops"; mv "$l/stops.tsv" "$WORK/l-stops"
script "$p" time-report.sh
check "with no stop record, the report says stops are not known, and why, and ranks the steps instead" 'printf "%s" "$out" | grep -q "Stops for you: not known here. Drivers older than this report did not write their stops down" && printf "%s" "$out" | grep -q "^Biggest cost: building, 2.5 h (86% of driver time over 2 step(s))" && printf "%s" "$out" | grep -q "driver.touched_tests"' "$out"
mv "$WORK/m-stops" "$m/stops.tsv"; mv "$WORK/l-stops" "$l/stops.tsv"

unset SB_LANES
echo "-- advance.sh: the summary comes to the owner when the driver stops, once a day"
# A project whose gate has a plan draft being written: the driver has nothing to run (exit 0).
ns_project() {
  mkdir -p "$1/.claude" "$1/docs/decisions/sources" "$1/src" "$1/tests"
  (cd "$1" && git init -q)
  printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}\n' > "$1/.claude/serial-build.json"
  printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\n### first-gate\n\nBuilds: a greeting.\n' > "$1/docs/roadmap.md"
  echo 'x = 1' > "$1/src/app.py"
  printf 'exit 0\n' > "$1/tests/check.sh"
  commit "$1" scope
}
a="$WORK/adv"; ns_project "$a"
am=$(logs_of "$a"); mkdir -p "$am"
row $((now - 600)) first-gate build opus 4 1800 10 10 5000 10 > "$am/usage.tsv"
shown="${am%/advance}/time-report-shown"
script "$a" plan-draft.sh start first-gate
script "$a" advance.sh --dry-run
check "a dry run prints no summary" '! printf "%s" "$out" | grep -q "Where the drivers" && [ ! -f "$shown" ]' "$out"
script "$a" advance.sh
expect "with nothing left to run, the driver prints the week's summary" 0 "advance: Where the drivers' time went in the last 7 days: 30 min over 1 step(s), 5k tokens, with nothing recorded the 7 days before. Most went to building (100%); the longest gate was first-gate (30 min). Biggest cost: building"
check "(after the stop's own words, and it remembers when)" 'printf "%s\n" "$out" | head -n 1 | grep -q "^advance: nothing to run now" && [ -s "$shown" ]' "$out"
printf '# first-gate\n\nAcceptance: Ada can say it greets her.\n' > "$WORK/draft.md"
script "$a" plan-draft.sh save first-gate "$WORK/draft.md"
script "$a" advance.sh
expect "stopped for the owner within the day: the driver stops as before" 2 "stopped for the owner"
check "(and prints no second summary that day)" '! printf "%s" "$out" | grep -q "Where the drivers"' "$out"
check "the stop is written to stops.tsv beside the logs, with its gate and step" 'awk -F "\t" "\$3 == \"first-gate\" && \$4 == \"gate\"" "$am/stops.tsv" | grep -q .' "$(cat "$am/stops.tsv" 2>&1)"
echo $((now - 90000)) > "$shown"
script "$a" advance.sh
expect "a day later, a stop for the owner prints the summary again" 2 "They stopped for you 1 time(s)"
check "(the same stop, the driver started again with nothing done between, counts once)" '[ "$(grep -c . "$am/stops.tsv")" -eq 2 ]' "$(cat "$am/stops.tsv")"

# A step the driver runs, with a stand-in for Claude Code that reports its use as JSON, as
# claude -p --output-format json prints it (tests/run.sh's fake, cut to what this needs).
cat > "$WORK/fakeclaude" <<'EOF'
#!/bin/sh
rm -f "$CLOCK_BACK"
printf '%s\n' "$FAKE_JSON"
EOF
# The driver times the step by its own clock: here 40 minutes back until the session runs.
mkdir -p "$WORK/clockbin"
cat > "$WORK/clockbin/date" <<'EOF'
#!/bin/sh
[ "$*" = +%s ] && [ -f "${CLOCK_BACK:-}" ] && { echo $(($(/bin/date +%s) - 2400)); exit 0; }
exec /bin/date "$@"
EOF
chmod +x "$WORK/fakeclaude" "$WORK/clockbin/date"
e="$WORK/end"; ns_project "$e"
cat > "$e/docs/plan.md" <<'EOF'
# first-gate

Acceptance: Ada runs it and can say it greets her by name.

- [ ] Refuse an empty name.

Proof (the commands done will re-run):

    sh tests/check.sh

Tried to break (the red lane attempts at least these):
- an empty name

Blocking open questions: none
EOF
commit "$e" "Plan: first-gate"
FJ='{"type":"result","result":"Did a little.","num_turns":7,"duration_ms":2400000,"usage":{"input_tokens":3},"modelUsage":{"claude-opus-5-5":{"inputTokens":3,"outputTokens":40,"cacheReadInputTokens":9000,"cacheCreationInputTokens":500}}}'
: > "$WORK/clock-back"
(cd "$e" && PATH="$WORK/clockbin:$PATH" CLOCK_BACK="$WORK/clock-back" FAKE_JSON=$FJ SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 1) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "a driver stopped at its step limit (exit 1) runs its step" 1 "the build session for first-gate used 7 turns over 40 min"
check "(and prints no summary: it stopped for neither the owner nor an empty roadmap)" '! printf "%s" "$out" | grep -q "Where the drivers"' "$out"
script "$e" time-report.sh
check "the step it ran is in the report; its stops are known (none), its record started" 'printf "%s" "$out" | grep -q "Driver time: 40 min over 1 step(s) and 7 turns" && printf "%s" "$out" | grep -q "^  building  *40 min  100%  1 step(s)" && printf "%s" "$out" | grep -q "Stops for you: none in the period."' "$out"

finish

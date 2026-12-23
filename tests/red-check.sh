#!/bin/sh
# red.check_command (0.39.0): red-file.sh runs the project's static checks on each finding's test
# file before pinning it, and refuses with nothing recorded when one fails; the brief tells the
# breaker to run them first, and check-config.sh reads the field.
# Usage: sh tests/red-check.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
echo "== running with: $SHELL_UNDER_TEST"
today=$SB_TODAY

# The "static check" passes a file unless it holds the word UNTYPED.
cfg='{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"],"test_command":"sh {file}","check_command":"! grep -n UNTYPED {file}"}}'
project() {
  rm -rf "$1"; mkdir -p "$1/.claude" "$1/docs" "$1/src" "$1/tests"
  (cd "$1" && git init -q)
  printf '%s\n' "$2" > "$1/.claude/serial-build.json"
  printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\n### rc-gate\n\nBuilds: a greeting.\n' > "$1/docs/roadmap.md"
  echo 'hello' > "$1/src/core.txt"
  printf 'exit 0\n' > "$1/tests/check.sh"
  commit "$1" scope
  printf '# rc-gate\n\nAcceptance: Ada can say it greets her.\n\nProof:\n\n    sh tests/check.sh\n\nTried to break (the red lane attempts at least these):\n- an empty name\n' > "$1/docs/plan.md"
  commit "$1" "Plan: rc-gate"
}
report() {
  cat > "$WORK/report.md" <<'R'
## Findings
- red-empty-name: an empty name crashes instead of being refused.
  Test: tests/red_rc.sh. Reproduce: `sh tests/red_rc.sh`.
  Seen: exit 1.

## Attempts that found nothing
- [T1] an empty name: see the finding.

## Files written
- tests/red_rc.sh
R
}

echo "-- the brief and check-config name the check"
p="$WORK/rc"; project "$p" "$cfg"
script "$p" check-config.sh
check "check-config says each red test is checked before it is pinned" 'printf "%s" "$out" | grep -q "each red test is checked with \`! grep -n UNTYPED {file}\` before it is pinned"' "$out"
script "$p" red-guard.sh snapshot
script "$p" red-brief.sh --out "$WORK/rcb"
check "the brief tells the breaker to run the static checks on each test before reporting" 'grep -q "run the project.s static checks on each test file you wrote" "$WORK/rcb/brief.md" && grep -q "! grep -n UNTYPED {file}" "$WORK/rcb/brief.md"' "$(sed -n '/## Tests/,/## Context/p' "$WORK/rcb/brief.md")"

echo "-- a test that fails the check is refused before it is pinned"
cut_clone "$p" a wa
printf '# UNTYPED\ngrep -q never src/core.txt\n' > "$wa/tests/red_rc.sh"
report
script "$p" red-file.sh --output "$WORK/report.md"
expect "red-file refuses a finding whose test fails red.check_command" 1 "fail the project's static checks (red.check_command), so nothing was recorded and nothing pinned"
check "it names the file, the command and what the check said, and recorded nothing" 'printf "%s" "$out" | grep -q "tests/red_rc.sh (\`! grep -n UNTYPED tests/red_rc.sh\`)" && printf "%s" "$out" | grep -q "1:# UNTYPED" && ! grep -q "^## Red" "$p/docs/plan.md" && [ -f "$p/tests/red_rc.sh" ]' "$out"
sed 's/UNTYPED/typed/' "$p/tests/red_rc.sh" > "$WORK/t" && cp "$WORK/t" "$p/tests/red_rc.sh"
script "$p" red-file.sh --output "$WORK/report.md"
expect "once fixed, filing again records the finding, pinned at the fixed blob" 0 "1 findings. Source: \`red-rc-gate-$today\`"
check "the pin is the fixed test's blob" 'grep -q "Test: \`tests/red_rc.sh@$(git -C "$p" hash-object tests/red_rc.sh)\`" "$p/docs/plan.md"' "$(cat "$p/docs/plan.md")"

echo "-- without red.check_command, nothing changes"
q="$WORK/rn"; project "$q" '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"],"test_command":"sh {file}"}}'
script "$q" red-guard.sh snapshot
cut_clone "$q" a wq
printf '# UNTYPED\ngrep -q never src/core.txt\n' > "$wq/tests/red_rc.sh"
report
script "$q" red-file.sh --output "$WORK/report.md"
expect "a project with no check pins the test as written" 0 "1 findings"
script "$q" red-brief.sh --out "$WORK/rnb" 2>/dev/null
check "and its brief says nothing of static checks" '! grep -q "static checks" "$WORK/rnb/brief.md" 2>/dev/null' 

echo "-- check-config warns on a check with no {file}"
r="$WORK/rw"; project "$r" '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"],"check_command":"make lint"}}'
script "$r" check-config.sh
check "check-config warns that the check would run on the whole project" 'printf "%s" "$out" | grep -q "\"red.check_command\" has no {file}"' "$out"

finish

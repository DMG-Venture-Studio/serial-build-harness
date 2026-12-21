#!/bin/sh
# The score: a project may name a command that measures its running product, and ship-gate.sh
# then runs it at every ship, writes the number into the done entry, and refuses a ship that
# would record a lower number than the last one unless the owner's own words allow it. With no
# command configured, nothing of this happens.
#
# Usage: sh tests/score.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"

echo "== the score in the done entry, running with: $SHELL_UNDER_TEST"

# The project's score command: prints what $WORK/score holds, and notes the gate it was run for.
cat > "$WORK/score.sh" <<EOF
#!/bin/sh
echo "\${SB_SCORE_GATE:-}" >> "$WORK/score.gates"
echo "scoring 100 places..."
[ -f "$WORK/score.fail" ] && { echo "the read service did not answer" >&2; exit 4; }
[ -f "$WORK/score.skip" ] && { echo "railway ssh is not allowed on this Mac"; exit 77; }
cat "$WORK/score"
EOF
gate_body() {
  printf 'Builds: %s.\n\nDemo: run it. Break it: give it nothing.\n\nDepends on: none.\n\nDecided: nothing yet.\n\nDecide by proof: nothing.\n\nOpen: none.\n\nQA: the test suite.\n\nTried to break:\n- an empty name\n\nAcceptance: Ada can say it works.\n' "$1"
}
# project DIR CONFIG: a project whose roadmap writes out the gates g1 to g7.
project() {
  mkdir -p "$1/.claude" "$1/docs/decisions/sources" "$1/docs/tech" "$1/src" "$1/tests"
  (cd "$1" && git init -q)
  printf '%s\n' "$2" > "$1/.claude/serial-build.json"
  for f in design glossary tech/architecture; do printf '# %s\n\nPlain prose.\n' "${f##*/}" > "$1/docs/$f.md"; done
  printf '# Done\n' > "$1/docs/done.md"; printf '# Open questions\n' > "$1/docs/open.md"
  { printf '# Roadmap\n\n## Stage: one\n\nGoal: places are answered.\n'
    for g in g1 g2 g3 g4 g5 g6 g7; do printf '\n### %s\n\n' "$g"; gate_body "the part $g"; done; } > "$1/docs/roadmap.md"
  echo 'x = 1' > "$1/src/app.py"; printf 'exit 0\n' > "$1/tests/check.sh"
  for g in g1 g2 g3 g4 g5 g6 g7; do echo "# Source: red-breaker output, verbatim" > "$1/docs/decisions/sources/red-$g-2026-10-02.md"; done
  commit "$1" scope
}
SCORED="{\"version\":1,\"owner\":{\"name\":\"Ada\"},\"red\":{\"test_paths\":[\"tests/**\"]},\"score\":{\"command\":\"sh $WORK/score.sh\"}}"
PLAIN='{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}'
# ready DIR GATE: GATE planned, built and attacked, so that it waits only to be accepted on its proofs.
ready() {
  _p=$(cd "$1" && SB_PLUGIN="$P" sh -c '. "$SB_PLUGIN/scripts/lib.sh"; SB_ROOT=$(pwd); sb_files_layout && echo files')
  if [ -n "$_p" ]; then mkdir -p "$1/docs/plan"; _plan="$1/docs/plan/$2.md" _red="$1/docs/plan/$2.red.md"; else _plan="$1/docs/plan.md" _red="$1/docs/plan.md"; fi
  printf '# %s\n\nAcceptance: Ada runs it and can say it works.\n\nDemo by: agent (exact output, nothing judged by feel)\n\n- [x] Build it.\n- [ ] Run /serial-build:red on this gate, from a fresh session and never the builder'"'"'s.\n\nProof (the commands done will re-run):\n\n    sh tests/check.sh\n\nTried to break (the red lane attempts at least these):\n- an empty name\n\nBlocking open questions: none\n' "$2" > "$_plan"
  commit "$1" "Plan: $2"
  { [ "$_red" = "$_plan" ] && echo; printf '## Red\n\nRed run: 2026-10-02, 1 attempts, 0 findings. Source: `red-%s-2026-10-02`.\n\nAttempts that found nothing:\n- an empty name: refused, naming the field\n' "$2"; } >> "$_red"
  commit "$1" "Red: $2, 0 findings"
}
accw() { (cd "$1" && "$SHELL_UNDER_TEST" "$S/next-step.sh" 2>/dev/null) | sed -n 's/^accepted: //p'; }
# ship DIR GATE [more arguments]: ships GATE on the words next-step.sh gives; commits when it shipped.
ship() {
  _d=$1 _g=$2; shift 2
  _a=$(accw "$_d")
  script "$_d" ship-gate.sh "$_g" --accepted "$_a" "$@"
  [ "$code" -ne 0 ] || commit "$_d" "Handoff: $_g" >/dev/null 2>&1
}
entry() { awk -v h="## $2" '$0 == h { on = 1 } on && /^<!-- ship-gate/ { exit } on' "$1"; }
clean() { [ -z "$(git -C "$1" status --porcelain)" ]; }
scores() { echo "$1" > "$WORK/score"; }

echo "-- with no score command configured, nothing happens"
np="$WORK/np"; project "$np" "$PLAIN"
ready "$np" g1; : > "$WORK/score.gates"; scores 50
ship "$np" g1
expect "(a gate ships as it always did)" 0 "g1 moved to docs/done.md"
check "no command ran, the output says nothing of a score, and the entry has no Score line" '[ ! -s "$WORK/score.gates" ] && ! printf "%s" "$out" | grep -qi "score" && ! grep -q "^Score" "$np/docs/done.md"' "$out"
ready "$np" g2
ship "$np" g2 --lower-score "Ship it lower."
expect "words allowing a lower score are refused where nothing is scored, since they would be recorded of nothing" 1 "this project scores nothing"
check "(and nothing was written)" 'clean "$np" && [ -f "$np/docs/plan.md" ]'

echo "-- the score is measured at the ship and written into the done entry"
p="$WORK/p"; project "$p" "$SCORED"
script "$p" check-config.sh
expect "check-config says the project scores each ship, and how" 0 "score: every ship runs \`sh $WORK/score.sh\` and records the number it prints in the done entry"
ready "$p" g1; : > "$WORK/score.gates"; scores "80 of 100 places answered clean"
ship "$p" g1
expect "the first scored ship records its score" 0 "score: 80 of 100 places answered clean; the first recorded"
check "the entry carries it on a Score line, after the summary" '[ "$(entry "$p/docs/done.md" g1 | grep "^Score")" = "Score: 80 of 100 places answered clean (the first recorded)" ] && entry "$p/docs/done.md" g1 | awk "/^Summary:/ { s = NR } /^Score:/ { exit !(s && NR > s) }"' "$(entry "$p/docs/done.md" g1)"
check "the command ran once, from the project, told which gate it scored, and after every proof had passed" '[ "$(cat "$WORK/score.gates")" = g1 ] && printf "%s\n" "$out" | awk "/^proof pass/ { p = NR } /^score: / { s = NR } END { exit !(p && s > p) }"' "$(cat "$WORK/score.gates"); printf '%s' "$out")"
script "$p" check-canon.sh
expect "the entry is as ship-gate.sh wrote it: the canon check passes" 0 "PASS  every done entry is as ship-gate.sh wrote it"
script "$p" gate-items.sh
check "(and gate-items.sh reads the gate as shipped, its title still its summary, the Score line in its body)" 'printf "%s\n" "$out" | grep "\"key\":\"gate:g1\"" | grep "\"state\":\"shipped\"" | grep "\"title\":\"g1: the part g1\.\"" | grep -q "Score: 80 of 100 places answered clean (the first recorded)"' "$(printf '%s\n' "$out" | grep 'gate:g1')"

echo "-- the score only improves"
ready "$p" g2; scores "80 of 100 places answered clean"
ship "$p" g2
expect "an equal score ships: it is not lower" 0 "score: 80 of 100 places answered clean; the last recorded was 80, when g1 shipped"
check "and the entry says what it was compared with" 'entry "$p/docs/done.md" g2 | grep -qx "Score: 80 of 100 places answered clean (the last recorded was 80, when g1 shipped)"'
ready "$p" g3; scores "79.5 of 100 places answered clean"; : > "$WORK/score.gates"
was=$(git -C "$p" rev-parse HEAD)
ship "$p" g3
expect "a lower score is refused, naming both numbers and the gate the last one came from" 1 "g3 would record a score of 79.5, lower than the 80 recorded when g2 shipped, and the score only improves"
check "the refusal says only the owner can allow it, and how" 'printf "%s" "$out" | grep -q -- "--lower-score \"<the owner.s words, verbatim>\""' "$out"
check "nothing was written: no entry, the plan and the roadmap gate still there, no commit, a clean tree" '! grep -q "^## g3" "$p/docs/done.md" && [ -f "$p/docs/plan.md" ] && grep -qx "### g3" "$p/docs/roadmap.md" && [ "$(git -C "$p" rev-parse HEAD)" = "$was" ] && clean "$p"' "$(git -C "$p" status --porcelain)"
check "(the command ran, since the score is measured, not assumed)" '[ "$(cat "$WORK/score.gates")" = g3 ]'
script "$p" ship-gate.sh g3 --accepted "$(accw "$p")" --lower-score
expect "the flag needs the owner's words" 1 "usage: ship-gate.sh <gate-slug> --accepted"
script "$p" ship-gate.sh g3 --accepted "$(accw "$p")" --lower "Ship it."
expect "and nothing else is taken in its place" 1 "usage: ship-gate.sh <gate-slug> --accepted"
ship "$p" g3 --lower-score 'Ship it: the twenty new places are "harder" ones.'
expect "with the owner's words, the lower score ships" 0 "score: 79.5 of 100 places answered clean; lower than the 80 recorded when g2 shipped, which the owner's words allow for this ship"
check "and the entry quotes them beside both numbers" 'entry "$p/docs/done.md" g3 | grep -qx "Score: 79.5 of 100 places answered clean (lower than the 80 recorded when g2 shipped; allowed by the owner: \"Ship it: the twenty new places are harder ones.\")"' "$(entry "$p/docs/done.md" g3 | grep '^Score')"
ready "$p" g4; scores "79.4"
ship "$p" g4
expect "the next ship is held to the score last recorded, the lowered one, not to the best ever" 1 "lower than the 79.5 recorded when g3 shipped"
scores "99.9"
ship "$p" g4 --lower-score "Lower is fine this once."
expect "a higher score ships" 0 "score: 99.9; the last recorded was 79.5, when g3 shipped"
check "words given for a lower score that was not lower are said to be unused, and are not recorded" 'printf "%s" "$out" | grep -q "it is not lower, so the owner.s words allowing a lower one were not needed and are not recorded" && [ "$(entry "$p/docs/done.md" g4 | grep "^Score")" = "Score: 99.9 (the last recorded was 79.5, when g3 shipped)" ]' "$(entry "$p/docs/done.md" g4 | grep '^Score')"
ready "$p" g5; scores "100"
ship "$p" g5
expect "scores are compared as numbers: 100 is not lower than 99.9" 0 "score: 100; the last recorded was 99.9, when g4 shipped"

echo "-- a score command that fails or prints no number ships nothing"
ready "$p" g6; : > "$WORK/score.fail"
ship "$p" g6
expect "a failing command refuses the ship, showing what it printed" 1 "the score command fails, so g6 does not ship"
check "(its error output is shown, and nothing was written)" 'printf "%s" "$out" | grep -q "the read service did not answer" && [ -f "$p/docs/plan.md" ] && ! grep -q "^## g6" "$p/docs/done.md" && clean "$p"' "$out"
ship "$p" g6 --lower-score "Ship it anyway."
expect "the owner's words for a lower score do not get past a command that fails" 1 "the score command fails"
rm -f "$WORK/score.fail"
for bad in "n/a" "about 90" "" "90%" "1e3" ".5"; do
  scores "$bad"
  ship "$p" g6
  expect "a last line that does not open with a number is no score: \"$bad\"" 1 "the score command printed no score, so g6 does not ship"
done
scores "-3.25 below the floor"
ship "$p" g6
expect "a negative number is a score, and a lower one" 1 "g6 would record a score of -3.25, lower than the 100 recorded when g5 shipped"
scores "100.0 of 100"
ship "$p" g6
expect "(and the gate ships once the command gives one that is not lower)" 0 "score: 100.0 of 100; the last recorded was 100, when g5 shipped"
script "$p" check-canon.sh
expect "every entry written along the way passes the canon check" 0 "PASS  every done entry is as ship-gate.sh wrote it"

echo "-- a project that stops scoring is held to nothing"
printf '%s\n' "$PLAIN" > "$p/.claude/serial-build.json"; commit "$p" "the score command removed"
ready "$p" g7; scores "1"; : > "$WORK/score.gates"
ship "$p" g7
check "with the command gone, the ship neither runs it, nor compares, nor writes a Score line" '[ "$code" = 0 ] && [ ! -s "$WORK/score.gates" ] && ! entry "$p/docs/done.md" g7 | grep -q "^Score"' "$out"

echo "-- a score command that exits 77 was not run here: the ship goes on, and nothing compares with it"
nr="$WORK/nr"; project "$nr" "$SCORED"
ready "$nr" g1; scores "80 of 100"; ship "$nr" g1
ready "$nr" g2; : > "$WORK/score.skip"
ship "$nr" g2 --lower-score "Lower is fine."
expect "exit 77 ships the gate, saying the score was not run and why" 0 "score: not run: railway ssh is not allowed on this Mac"
check "the entry records it on a Score: line of its own" 'entry "$nr/docs/done.md" g2 | grep -qx "Score: not run (railway ssh is not allowed on this Mac)"' "$(entry "$nr/docs/done.md" g2 | grep '^Score')"
check "words for a lower score are said to be unused, and not recorded" 'printf "%s" "$out" | grep -q "it was not run, so there is no lower score to allow" && ! grep -q "Lower is fine" "$nr/docs/done.md"' "$out"
rm -f "$WORK/score.skip"
ready "$nr" g3; scores "79 of 100"; ship "$nr" g3
expect "the next scored ship is held to the newest number, passing over the not-run line" 1 "g3 would record a score of 79, lower than the 80 recorded when g1 shipped"
scores "81 of 100"; ship "$nr" g3
expect "(and ships on a score that is not lower than it)" 0 "score: 81 of 100; the last recorded was 80, when g1 shipped"
script "$nr" check-canon.sh
expect "an entry with a not-run score passes the canon check" 0 "PASS  every done entry is as ship-gate.sh wrote it"
ready "$nr" g4; : > "$WORK/score.fail"; ship "$nr" g4
expect "any other failing exit still refuses the ship" 1 "the score command fails, so g4 does not ship"
rm -f "$WORK/score.fail"

echo "-- the files layout: the last score is read from the entries' own files"
fl="$WORK/fl"; project "$fl" "$SCORED"
ready "$fl" g1; scores "70 of 100"; ship "$fl" g1
ready "$fl" g2; scores "75 of 100"; ship "$fl" g2
script "$fl" ledger-migrate.sh
expect "(a project with two scored ships moves to one file per gate)" 0 "in one commit"
ready "$fl" g3; scores "74 of 100"
ship "$fl" g3
expect "a lower score is refused against the newest entry's, by the order the entries shipped in" 1 "g3 would record a score of 74, lower than the 75 recorded when g2 shipped"
check "(nothing was written)" '[ ! -e "$fl/docs/done/g3.md" ] && [ -f "$fl/docs/plan/g3.md" ] && clean "$fl"' "$(git -C "$fl" status --porcelain)"
scores "76 of 100"
ship "$fl" g3
check "a higher one ships into the gate's own file, Score line and all" '[ "$code" = 0 ] && grep -qx "Score: 76 of 100 (the last recorded was 75, when g2 shipped)" "$fl/docs/done/g3.md"' "$out"
script "$fl" check-canon.sh
expect "and the canon check passes" 0 "PASS  every done entry is as ship-gate.sh wrote it"

echo "-- check-config on the score key"
cfg() { printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"score":%s}\n' "$1" > "$np/.claude/serial-build.json"; script "$np" check-config.sh; }
cfg '{"comand":"sh score.sh"}'
expect "a score with no command, a mistyped key say, is an error, not a silent nothing" 1 '"score" has no "command"'
check "(and the mistyped key is named)" 'printf "%s" "$out" | grep -q "\"score\" has an unknown key \"comand\" (command)"'
cfg '{"command":"  "}'
expect "so is a blank one" 1 '"score" has no "command"'
cfg '{"command":"sh score.sh","lower_is_better":true}'
expect "an unknown key is named" 1 '"score" has an unknown key "lower_is_better" (command)'
printf '%s\n' "$PLAIN" > "$np/.claude/serial-build.json"; script "$np" check-config.sh
check "a project with no score key is told nothing about scores" '[ "$code" = 0 ] && ! printf "%s" "$out" | grep -q "score:"' "$out"

finish

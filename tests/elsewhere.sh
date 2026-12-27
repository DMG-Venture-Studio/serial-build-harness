#!/bin/sh
# Elsewhere (0.42.0): once a kind of red finding is fixed, a commit says where else in the
# repository the same fault was looked for, and ship-gate.sh refuses the gate without that line.
# Usage: sh tests/elsewhere.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
echo "== running with: $SHELL_UNDER_TEST"

# project DIR: a gate whose red run, filed by red-file.sh, found two cases of one kind and one of
# another, not committed yet.
project() {
  mkdir -p "$1/.claude" "$1/docs" "$1/src" "$1/tests"
  (cd "$1" && git init -q)
  printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"],"test_command":"sh {file}"}}\n' > "$1/.claude/serial-build.json"
  printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\n### el-gate\n\nBuilds: a greeting.\n' > "$1/docs/roadmap.md"
  echo 'hello' > "$1/src/core.txt"
  printf 'exit 0\n' > "$1/tests/check.sh"
  commit "$1" scope
  printf '# el-gate\n\nAcceptance: Ada can say it greets her.\n\nProof:\n\n    sh tests/check.sh\n\nTried to break (the red lane attempts at least these):\n- an empty name\n' > "$1/docs/plan.md"
  commit "$1" "Plan: el-gate"
  script "$1" red-guard.sh snapshot
  cut_clone "$1" a wa
  for t in a b c; do printf 'grep -q fixed src/core.txt\n' > "$wa/tests/red_$t.sh"; done
  printf '## Findings\n- red-a: a kept greeting outlives a new name.\n  Kind: a stored answer outlives its rule.\n  Test: tests/red_a.sh. Reproduce: `sh tests/red_a.sh`.\n- red-b: a kept farewell outlives a new name.\n  Kind: a stored answer outlives its rule.\n  Test: tests/red_b.sh. Reproduce: `sh tests/red_b.sh`.\n- red-c: a cut-off file is read as whole.\n  Kind: a half-written file is read.\n  Test: tests/red_c.sh. Reproduce: `sh tests/red_c.sh`.\n\n## Attempts that found nothing\n- [T1] an empty name: refused.\n' > "$WORK/report.md"
  script "$1" red-file.sh --output "$WORK/report.md" --cost "5 min, 0.1M tokens"
}
# fixed DIR: the record committed, both kinds fixed by a commit that says nothing of elsewhere,
# and the gate at the owner's demo.
fixed() { commit "$1" "Red: el-gate, 3 findings"; echo fixed >> "$1/src/core.txt"; commit "$1" "Fix: both kinds"; to_demo "$1"; }
ship() { script "$1" ship-gate.sh el-gate --accepted "It greets me."; }
say() { git -C "$1" commit -q --allow-empty -m "Where else" -m "$2"; }

echo "-- a run with findings says the line is due, and the ship is refused without it"
p="$WORK/el"; project "$p"
expect "the run is filed" 0 "3 findings"
check "its run line says so, and the cost still reads" 'grep -q "^Red run: .* Elsewhere due\. Cost: 5 min, 0.1M tokens\.$" "$p/docs/plan.md"' "$(grep "^Red run" "$p/docs/plan.md")"
fixed "$p"
script "$p" red-status.sh
expect "red-status is clear, and names each kind that still lacks the line" 0 "ELSEWHERE a stored answer outlives its rule (red-a, red-b)"
ship "$p"
expect "ship-gate refuses, naming the kind and its findings" 1 "a stored answer outlives its rule (red-a, red-b)"
check "every kind, and what to write" 'printf "%s" "$out" | grep -q "^  a half-written file is read (red-c)$" && printf "%s" "$out" | grep -q "Elsewhere (red-a, red-b): <what was searched>"' "$out"
check "nothing was written" '[ -f "$p/docs/plan.md" ] && ! grep -q "^## el-gate" "$p/docs/done.md" 2>/dev/null'

echo "-- an empty line does not count; one finding of a kind speaks for the kind"
say "$p" "Elsewhere (red-a, red-b):
Co-Authored-By: Ada <ada@example.com>"
ship "$p"
expect "a line with nothing after it but a trailer is no line" 1 "a stored answer outlives its rule (red-a, red-b)"
say "$p" "Elsewhere (red-b): every place that keeps an answer, in both projects;
other/src/keep.txt:3 keeps a farewell with no name beside it."
ship "$p"
expect "the kind with no line is still refused" 1 "a half-written file is read (red-c)"
check "and the one with a line, wrapped, is not" '! printf "%s" "$out" | grep -q "a stored answer outlives"' "$out"
say "$p" "Elsewhere (red-c): every reader of a file; nothing."
script "$p" red-status.sh --fresh
check "the lines leave the red record clear, with nothing more to name" '[ "$code" -eq 0 ] && ! printf "%s" "$out" | grep -q ELSEWHERE' "$out"
ship "$p"
expect "with a line for each kind, \"nothing\" among them, the gate ships, its demo still standing" 0 "moved to docs/done.md"

echo "-- a demoted finding owes no line"
d="$WORK/ed"; project "$d"; commit "$d" "Red: el-gate, 3 findings"
script "$d" ship-gate.sh --demote red-c --owner-said "That is how it should be."
echo fixed >> "$d/src/core.txt"; commit "$d" "Fix: the kept answer"; to_demo "$d"
say "$d" "Elsewhere (red-a): every place that keeps an answer; nothing."
ship "$d"
expect "the gate ships with a line for the kind fixed only" 0 "moved to docs/done.md"

echo "-- a run filed before 0.42.0, and a run with no findings, owe no line"
o="$WORK/eo"; project "$o"
sed 's/ Elsewhere due\.//' "$o/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$o/docs/plan.md"
fixed "$o"; ship "$o"
expect "a gate whose findings were filed before ships as it did" 0 "moved to docs/done.md"
n="$WORK/en"; project "$n"
git -C "$n" checkout -q -- docs && git -C "$n" clean -qfd -- docs tests
script "$n" red-guard.sh snapshot
printf '## Findings\n- none\n\n## Attempts that found nothing\n- [T1] an empty name: refused.\n' > "$WORK/none.md"
script "$n" red-file.sh --output "$WORK/none.md"
check "a run with no findings does not say the line is due" 'grep -q "^Red run: .* 0 findings" "$n/docs/plan.md" && ! grep -q "Elsewhere due" "$n/docs/plan.md"' "$out"
commit "$n" "Red: el-gate, 0 findings"; to_demo "$n"; ship "$n"
expect "and its gate ships" 0 "moved to docs/done.md"

echo "-- the mark taken off a committed run is caught"
c="$WORK/ec"; project "$c"; fixed "$c"
sed 's/ Elsewhere due\.//' "$c/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$c/docs/plan.md"; commit "$c" "quietly"
ship "$c"
expect "the run line cannot be edited to owe nothing" 1 "changed after it was first committed"

echo "-- the fixer is told to look, and what lies outside goes to intake"
check "red-fixer searches the whole repository, fixes only inside the gate, and reports the rest for intake" 'grep -q "where else in the whole repository" "$P/agents/red-fixer.md" && grep -q "^## For intake" "$P/agents/red-fixer.md" && grep -q "^   .Elsewhere (red-<slug>, red-<slug>): " "$P/agents/red-fixer.md"' ""
finish

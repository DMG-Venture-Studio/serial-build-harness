#!/bin/sh
# Which shipped proofs a gate's handoff re-runs ("proofs": {"rerun": "affected"}), a proof that
# exits 77 ("not run"), and check-config on both.
# Usage: sh tests/proofs-affected.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
echo "== running with: $SHELL_UNDER_TEST"
export SB_FLEET="$WORK/no-fleet"
printf '#!/bin/sh\nexit 1\n' > "$SB_FLEET"; chmod +x "$SB_FLEET"

# Each proof says it ran, in $RAN (outside the project, so the tree is not changed).
export RAN="$WORK/ran.log"
# cfg DIR PROOFS: the config, with "proofs": PROOFS (JSON) when given.
cfg() {
  _pp=; [ -z "${2:-}" ] || _pp=",\"proofs\":$2"
  printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}%s}\n' "$_pp" > "$1/.claude/serial-build.json"
}
# project DIR: four shipped gates, their proofs each a check of a test file that logs its name:
#   billing-gate: a Python test importing the billing package (src/billing/)
#   web-gate: a TypeScript test with a relative import into web/src/
#   suite-gate: the whole suite (names no file, so it can never be judged), and a shell script
#   legacy-gate: a shell script, with a Covers: line naming src/legacy/
# and a plan in flight (new-gate), committed, with a proof of its own.
project() {
  rm -rf "$1"; mkdir -p "$1/.claude" "$1/docs" "$1/src/billing" "$1/src/maps" "$1/src/legacy" "$1/web/src/api" "$1/tests"
  (cd "$1" && git init -q)
  cfg "$1" '{"rerun":"affected"}'
  echo 'def charge(): return 1' > "$1/src/billing/charge.py"
  echo 'def tile(): return 1' > "$1/src/maps/tile.py"
  echo 'echo legacy' > "$1/src/legacy/run.sh"
  echo 'export const get = () => 1' > "$1/web/src/api/get.ts"
  echo 'export const other = 1' > "$1/web/src/other.ts"
  printf 'import os\nfrom billing.charge import charge\n' > "$1/tests/test_billing.py"
  printf "import { get } from '../web/src/api/get'\n" > "$1/tests/web.test.ts"
  printf 'echo suite\n' > "$1/tests/legacy.sh"
  printf 'echo plan\n' > "$1/tests/plan.sh"
  cat > "$1/docs/done.md" <<'EOF'
# Done

## billing-gate

Date: 2026-12-01

Proof:

    grep -q charge tests/test_billing.py && echo billing >> "$RAN"

Accepted: "ok"

## web-gate

Date: 2026-12-02

Proof:

    grep -q get tests/web.test.ts && echo web >> "$RAN"

Accepted: "ok"

## suite-gate

Date: 2026-12-03

Proof:

    echo suite >> "$RAN"
    sh tests/legacy.sh > /dev/null && echo script >> "$RAN"

Accepted: "ok"

## legacy-gate

Date: 2026-12-04

Proof:

    sh tests/legacy.sh > /dev/null && echo legacy >> "$RAN"

Covers: src/legacy/

Accepted: "ok"
EOF
  commit "$1" "shipped"
  printf '# new-gate\n\nAcceptance: Ada runs it.\n\nDemo by: agent (a command)\n\n- [x] Do it.\n\nProof (the commands done will re-run):\n\n    sh tests/plan.sh > /dev/null && echo plan >> "$RAN"\n\nBlocking open questions: none\n' > "$1/docs/plan.md"
  commit "$1" "plan new-gate"
}
ran() { sort "$RAN" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }

echo "-- rerun affected: a gate that changes the maps package re-runs none of the judged proofs"
p="$WORK/maps"; project "$p"
echo 'def tile(): return 2' > "$p/src/maps/tile.py"; commit "$p" "maps"
: > "$RAN"; script "$p" run-proofs.sh --plan
expect "the run passes" 0 "not affected, not re-run: billing-gate: grep -q charge tests/test_billing.py"
check "billing and web were not re-run; the suite, the script and the plan's own proof were" '[ "$(ran)" = "plan script suite" ]' "$(ran) / $out"
check "the run says how many were left out, and why the suite ran" 'printf "%s" "$out" | grep -q "proofs.rerun is affected: .*new-gate changed what it exercises (.* file(s) changed since .*); 3 proof command(s) are not" && printf "%s" "$out" | grep -q "^pass: suite-gate: echo suite"' "$out"
check "the legacy proof, judged by its Covers: line, was not re-run" 'printf "%s" "$out" | grep -q "^not affected, not re-run: legacy-gate: "' "$out"
check "a pass of the plan is recorded" 'printf "%s" "$out" | grep -q "every proof of new-gate passed at"' "$out"

echo "-- rerun affected: a Python import's package, a relative TypeScript import, a Covers: line"
p="$WORK/billing"; project "$p"
echo 'def charge(): return 2' > "$p/src/billing/charge.py"; commit "$p" "billing"
: > "$RAN"; script "$p" run-proofs.sh --plan
check "a change in the package the test imports re-runs it" '[ "$code" = 0 ] && [ "$(ran)" = "billing plan script suite" ]' "$(ran) / $out"
p="$WORK/web"; project "$p"
# A new file beside the imported module, uncommitted: the import's folder counts, as what it imports may.
echo 'export const list = 2' > "$p/web/src/api/list.ts"
: > "$RAN"; script "$p" run-proofs.sh
check "an uncommitted change in the folder a relative import resolves into re-runs it (and the audit without --plan judges too)" '[ "$code" = 0 ] && [ "$(ran)" = "script suite web" ]' "$(ran) / $out"
p="$WORK/legacy"; project "$p"
echo 'echo legacy 2' > "$p/src/legacy/new.sh"; commit "$p" "legacy, a new file"
: > "$RAN"; script "$p" run-proofs.sh --plan
check "a file the gate adds under a Covers: folder re-runs that proof" '[ "$code" = 0 ] && [ "$(ran)" = "legacy plan script suite" ]' "$(ran) / $out"

echo "-- rerun affected: what a merge brought in is not the gate's"
p="$WORK/merge"; project "$p"
(cd "$p" && git checkout -q -b other HEAD~1 && echo 'def charge(): return 9' > src/billing/charge.py && git commit -qam "other gate" && git checkout -q - && git merge -q --no-edit other) > /dev/null 2>&1
: > "$RAN"; script "$p" run-proofs.sh --plan
check "a merge of another gate's billing change does not re-run billing's proof" '[ "$code" = 0 ] && [ "$(ran)" = "plan script suite" ]' "$(ran) / $out"

echo "-- rerun affected: a dependency change re-runs every proof"
p="$WORK/deps"; project "$p"
echo '{}' > "$p/package.json"; commit "$p" "a dependency"
: > "$RAN"; script "$p" run-proofs.sh --plan
expect "it says why every proof runs" 0 "new-gate changed package.json, which every proof may depend on: every shipped proof is re-run"
check "every proof ran" '[ "$(ran)" = "billing legacy plan script suite web" ]' "$(ran)"

echo "-- rerun affected: no gate in flight, or a plan never committed, runs them all"
p="$WORK/none"; project "$p"; (cd "$p" && git rm -q docs/plan.md && git commit -qm "shipped")
: > "$RAN"; script "$p" run-proofs.sh
expect "with no plan, every shipped proof is re-run, saying why" 0 "proofs.rerun is affected, but no gate is in flight"
check "every shipped proof ran" '[ "$(ran)" = "billing legacy script suite web" ]' "$(ran)"
p="$WORK/uncommitted"; project "$p"; (cd "$p" && git reset -q --soft HEAD~1 && git reset -q)
: > "$RAN"; script "$p" run-proofs.sh --plan
expect "a plan never committed: every shipped proof is re-run" 0 "has never been committed, so there is no commit the gate started from"

echo "-- rerun affected: a shipped proof that fails over the gate's own change names it as the cause"
p="$WORK/blame"; project "$p"
echo 'def charge(): return 2' > "$p/src/billing/charge.py"; printf 'import billing\nfail\n' > "$p/tests/test_billing.py"; commit "$p" "billing, broken"
(cd "$p" && sed 's/grep -q charge/grep -q nothing-here/' docs/done.md > docs/done.t && mv docs/done.t docs/done.md && git commit -qam "a failing proof")
: > "$RAN"; script "$p" run-proofs.sh --plan
expect "the failure is pinned on the gate in flight's change" 1 "billing-gate fails its proof, and new-gate changed what it exercises: src/billing/charge.py, tests/test_billing.py, so that change is the likely cause: fix it in new-gate"

echo "-- rerun all (the default): every proof, as before"
p="$WORK/all"; project "$p"; cfg "$p"; commit "$p" "no rerun key"
echo 'def tile(): return 2' > "$p/src/maps/tile.py"; commit "$p" "maps"
: > "$RAN"; script "$p" run-proofs.sh --plan
check "every proof ran, and nothing is said of rerun" '[ "$code" = 0 ] && [ "$(ran)" = "billing legacy plan script suite web" ] && ! printf "%s" "$out" | grep -q "rerun\|not affected"' "$(ran) / $out"

echo "-- exit 77: a proof skipped is not run, never a pass"
p="$WORK/skip"; project "$p"; cfg "$p"; commit "$p" "no rerun key"
printf '# new-gate\n\nAcceptance: Ada runs it.\n\nDemo by: agent (a command)\n\n- [x] Do it.\n\nProof (the commands done will re-run):\n\n    echo skipped here; exit 77\n\nBlocking open questions: none\n' > "$p/docs/plan.md"
(cd "$p" && sed 's/echo suite >> "$RAN"/echo suite >> "$RAN"; exit 77/' docs/done.md > docs/done.t && mv docs/done.t docs/done.md)
commit "$p" "skipping proofs"
script "$p" run-proofs.sh --plan
expect "a shipped proof that exits 77 is reported not run, and the run does not fail" 0 "not run: suite-gate: echo suite >> \"\$RAN\"; exit 77 (exit 77"
check "it is not printed as a pass, nor moved back" '! printf "%s" "$out" | grep -q "^pass: suite-gate: echo suite" && ! printf "%s" "$out" | grep -q "ship-gate.sh --regress suite-gate" && printf "%s" "$out" | grep -q "a proof of suite-gate was not run (exit 77, skipped)"' "$out"
check "a plan proof not run records no pass" 'printf "%s" "$out" | grep -q "a proof of new-gate was not run (exit 77, skipped), so no pass is recorded" && [ ! -f "$p/.git/serial-build/proofs-passed" ] && ! printf "%s" "$out" | grep -q "every proof of new-gate passed"' "$out"
printf '#!/bin/sh\nexit 77\n' > "$WORK/skip-runner"; chmod +x "$WORK/skip-runner"
cfg "$p" "{\"runner\":\"$WORK/skip-runner\",\"jobs\":2}"; commit "$p" "a runner that skips"
script "$p" run-proofs.sh
expect "a runner that skips (exit 77) gives not run, several at once too" 0 "not run: billing-gate: "
check "no proof is printed as a pass" '! printf "%s" "$out" | grep -q "^pass: "' "$out"

echo "-- check-config: proofs.rerun, and the runner line under macOS's sh"
p="$WORK/cc"; project "$p"
script "$p" check-config.sh
expect "rerun affected is explained" 0 "proofs.rerun: affected"
cfg "$p" '{"rerun":"some"}'
script "$p" check-config.sh
expect "an unknown value is refused" 1 "\"proofs.rerun\" is \"some\""
cfg "$p" '{"runner":"fleet exec -q --"}'
script "$p" check-config.sh
check "a fleet runner is named whole, with no syntax error (a case in \$(...) that bash 3.2 misreads)" 'printf "%s" "$out" | grep -qF "proofs.runner: each proof command runs as: fleet exec -q -- sh -c '"'"'<the proof>'"'"', on a mac-fleet worker, against this tree as it is" && ! printf "%s" "$out" | grep -q "syntax error"' "$out"

echo "-- ship-gate: the plan's Covers: line goes into the done entry"
p="$WORK/ship"
mkdir -p "$p/.claude" "$p/docs/decisions/sources" "$p/src" "$p/tests"
(cd "$p" && git init -q)
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"],"thresholds":{"no_product_change":true}}}\n' > "$p/.claude/serial-build.json"
printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\n### thin-gate\n\nBuilds: a greeting.\n' > "$p/docs/roadmap.md"
printf 'exit 0\n' > "$p/tests/check.sh"
commit "$p" scope
printf '# thin-gate\n\nAcceptance: Ada runs it and can say it greets her.\n\nDemo by: agent (a command)\n\n- [x] Print it.\n\nProof (the commands done will re-run):\n\n    sh tests/check.sh\n\nCovers: src/greet/** tests/greet/\n\nTried to break (the red lane attempts at least these):\n- an empty name\n\nBlocking open questions: none\n' > "$p/docs/plan.md"
commit "$p" "Plan: thin-gate"
echo '# notes' > "$p/docs/notes.md"; commit "$p" "docs only"
script "$p" next-step.sh; acc=$(printf '%s\n' "$out" | sed -n 's/^accepted: //p')
script "$p" ship-gate.sh thin-gate --accepted "$acc"
expect "the gate ships" 0
check "its done entry carries the Covers: line, after its Proof block" 'awk "/^Proof:/ { p = 1 } p && /^Covers: src\/greet\/\*\* tests\/greet\/\$/ { f = 1 } END { exit !f }" "$p/docs/done.md"' "$(cat "$p/docs/done.md")"

finish

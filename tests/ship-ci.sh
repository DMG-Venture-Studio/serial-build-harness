#!/bin/sh
# Shipping on CI: with "proofs": {"source": "ci"}, ship-gate.sh runs no proof here. It pushes the
# gate's branch, opens or finds its pull request into the default branch, and takes a green CI run
# on the exact head commit as the proof pass; a failed or cancelled check, no check at all, an open
# pull request into another base, a dirty tree, the default branch or a detached HEAD refuse the
# ship. gh is a fake here (SB_GH), answering from files in $WORK.
#
# Usage: sh tests/ship-ci.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"

echo "== shipping on CI, running with: $SHELL_UNDER_TEST"

# The fake gh: "pr view" answers $WORK/gh.pr (or fails, as gh does for a branch with none), "pr
# create" records its arguments and prints a URL, and "api" answers the commit's check runs and
# statuses from $WORK/gh.runs and $WORK/gh.status, noting the commit it was asked about.
cat > "$WORK/gh" <<EOF
#!/bin/sh
case "\$1 \$2" in
  "pr view") [ -f "$WORK/gh.pr" ] && cat "$WORK/gh.pr" || { echo "no pull requests found for branch" >&2; exit 1; } ;;
  "pr create") printf '%s\n' "\$*" > "$WORK/gh.create"; echo "https://github.com/o/r/pull/7" ;;
  "api "*) case "\$2" in
      */check-runs*) _s=\$(printf '%s\n' "\$2" | sed 's|.*/commits/||; s|/.*||'); printf '%s\n' "\$_s" > "$WORK/gh.sha"
        if [ -f "$WORK/gh.runs.\$_s" ]; then cat "$WORK/gh.runs.\$_s"; elif [ -f "$WORK/gh.runs" ]; then cat "$WORK/gh.runs"; else echo '{"total_count":0,"check_runs":[]}'; fi ;;
      */actions/jobs/*) _j=\${2##*/}; [ -f "$WORK/gh.job.\$_j" ] && cat "$WORK/gh.job.\$_j" || exit 1 ;;
      */status) if [ -f "$WORK/gh.status" ]; then cat "$WORK/gh.status"; else echo '{"state":"pending","statuses":[]}'; fi ;;
      *) exit 1 ;;
    esac ;;
  *) exit 1 ;;
esac
EOF
# SB_GH names a command, run as one word: a wrapper script stands in.
printf '#!/bin/sh\nexec sh "%s/gh" "$@"\n' "$WORK" > "$WORK/fakegh"; chmod +x "$WORK/fakegh"
SB_GH="$WORK/fakegh"; export SB_GH

runs() { # runs <status> <conclusion> [<status> <conclusion>]...: the head commit's check runs
  _j= _i=0
  while [ $# -ge 2 ]; do
    _j="$_j${_j:+,}{\"name\":\"check $_i\",\"status\":\"$1\",\"conclusion\":$([ "$2" = null ] && echo null || echo "\"$2\""),\"html_url\":\"https://ci.example/run/$_i\"}"
    _i=$((_i + 1)); shift 2
  done
  printf '{"total_count":%s,"check_runs":[%s]}\n' "$_i" "$_j" > "$WORK/gh.runs"
}
gate_body() {
  printf 'Builds: %s.\n\nDemo: run it. Break it: give it nothing.\n\nDepends on: none.\n\nDecided: nothing yet.\n\nDecide by proof: nothing.\n\nOpen: none.\n\nQA: the test suite.\n\nTried to break:\n- an empty name\n\nAcceptance: Ada can say it works.\n' "$1"
}
CI='{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"proofs":{"source":"ci","local":["live"]}}'
# project DIR CONFIG: a project with an origin (a bare repository whose HEAD is main), on the
# branch "gate", whose roadmap writes out the gates g1 to g7.
project() {
  mkdir -p "$1/.claude" "$1/docs/decisions/sources" "$1/docs/tech" "$1/src" "$1/tests"
  (cd "$1" && git init -q && git checkout -q -b main)
  printf '%s\n' "$2" > "$1/.claude/serial-build.json"
  for f in design glossary tech/architecture; do printf '# %s\n\nPlain prose.\n' "${f##*/}" > "$1/docs/$f.md"; done
  printf '# Done\n' > "$1/docs/done.md"; printf '# Open questions\n' > "$1/docs/open.md"
  { printf '# Roadmap\n\n## Stage: one\n\nGoal: places are answered.\n'
    for g in g1 g2 g3 g4 g5 g6 g7; do printf '\n### %s\n\n' "$g"; gate_body "the part $g"; done; } > "$1/docs/roadmap.md"
  echo 'x = 1' > "$1/src/app.py"; printf 'echo ran >> "%s/ran"\nexit 0\n' "$WORK" > "$1/tests/check.sh"
  for g in g1 g2 g3 g4 g5 g6 g7; do echo "# Source: red-breaker output, verbatim" > "$1/docs/decisions/sources/red-$g-2026-10-02.md"; done
  commit "$1" scope
  git init -q --bare "$1.origin"
  (cd "$1" && git remote add origin "$1.origin" && git push -q origin main && git remote set-head origin main && git checkout -q -b gate)
}
# ready DIR GATE [PROOF]: GATE planned, built and attacked, so that it waits only to be accepted
# on its proofs; its Proof block runs tests/check.sh and PROOF, when given.
ready() {
  printf '# %s\n\nAcceptance: Ada runs it and can say it works.\n\nDemo by: agent (exact output, nothing judged by feel)\n\n- [x] Build it.\n- [ ] Run /serial-build:red on this gate, from a fresh session and never the builder'"'"'s.\n\nProof (the commands done will re-run):\n\n    sh tests/check.sh\n%s\nTried to break (the red lane attempts at least these):\n- an empty name\n\nBlocking open questions: none\n' "$2" "${3:+    $3
}" > "$1/docs/plan.md"
  commit "$1" "Plan: $2"
  printf '\n## Red\n\nRed run: 2026-10-02, 1 attempts, 0 findings. Source: `red-%s-2026-10-02`.\n\nAttempts that found nothing:\n- an empty name: refused, naming the field\n' "$2" >> "$1/docs/plan.md"
  commit "$1" "Red: $2, 0 findings"
}
accw() { (cd "$1" && "$SHELL_UNDER_TEST" "$S/next-step.sh" 2>/dev/null) | sed -n 's/^accepted: //p'; }
ship() {
  _d=$1 _g=$2; shift 2
  _a=$(accw "$_d")
  script "$_d" ship-gate.sh "$_g" --accepted "$_a" "$@"
  [ "$code" -ne 0 ] || commit "$_d" "Handoff: $_g" >/dev/null 2>&1
}
entry() { awk -v h="## $2" '$0 == h { on = 1 } on && /^<!-- ship-gate/ { exit } on' "$1"; }
clean() { [ -z "$(git -C "$1" status --porcelain)" ]; }
reset_gh() { rm -f "$WORK/gh.job".* "$WORK/gh.pr" "$WORK/gh.create" "$WORK/gh.runs" "$WORK/gh.runs".* "$WORK/gh.status" "$WORK/gh.sha" "$WORK/ran"; }
# runs_at SHA <status> <conclusion>...: the check runs of commit SHA alone.
runs_at() { _at=$1; shift; runs "$@"; mv "$WORK/gh.runs" "$WORK/gh.runs.$_at"; }

p="$WORK/p"; project "$p" "$CI"

echo "-- check-config says what proofs.source ci does"
script "$p" check-config.sh
expect "check-config explains shipping on CI" 0 "proofs.source: ci, so no proof runs here before a gate ships"
printf '%s\n' '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"proofs":{"source":"cloud"}}' > "$WORK/bad.json"
script "$p" check-config.sh "$WORK/bad.json"
expect "a source other than local or ci is refused" 1 '"proofs.source" is "cloud": "local"'

echo "-- a green CI run on the pushed head commit ships the gate"
reset_gh; ready "$p" g1; runs completed success completed skipped
head=$(git -C "$p" rev-parse HEAD)
ship "$p" g1
expect "the gate ships on the CI run, with no proof run here" 0 "ci: pass: check 0"
check "no proof ran on this machine" '[ ! -f "$WORK/ran" ]' "$out"
check "the branch was pushed, and the checks read were the head commit's" '[ "$(git -C "$p.origin" rev-parse gate)" = "$head" ] && [ "$(cat "$WORK/gh.sha")" = "$head" ]' "$(cat "$WORK/gh.sha" 2>/dev/null)"
check "its pull request was opened into the default branch, named explicitly" 'grep -q -- "--head gate --base main" "$WORK/gh.create"' "$(cat "$WORK/gh.create" 2>/dev/null)"
check "the done entry records the CI run" 'entry "$p/docs/done.md" g1 | grep -qx "CI: green on $(git -C "$p" rev-parse --short=12 "$head"), 2 check(s): https://ci.example/run/0; pull request https://github.com/o/r/pull/7"' "$(entry "$p/docs/done.md" g1)"
check "the entry still lists the proof commands" 'entry "$p/docs/done.md" g1 | grep -qx "    sh tests/check.sh"'
script "$p" check-canon.sh
expect "the entry passes the canon check" 0 "PASS  every done entry is as ship-gate.sh wrote it"

echo "-- an open pull request into the default branch is used, and a proof proofs.local names reads not run"
reset_gh; ready "$p" g2 "sh tests/live-check.sh"; runs completed success
printf '{"url":"https://github.com/o/r/pull/8","baseRefName":"main","state":"OPEN"}\n' > "$WORK/gh.pr"
ship "$p" g2
expect "the gate ships on the open pull request's CI run" 0 "its pull request into main is https://github.com/o/r/pull/8"
check "no pull request was opened" '[ ! -f "$WORK/gh.create" ]'
check "the live proof reads not run, in the output and the entry" 'printf "%s" "$out" | grep -q "not run: sh tests/live-check.sh (proofs.source is ci, and the CI does not run it" && entry "$p/docs/done.md" g2 | grep -q "^CI: green on .*pull request https://github.com/o/r/pull/8; not run (proofs.local, which the CI does not run): .sh tests/live-check.sh.$"' "$(entry "$p/docs/done.md" g2 | grep '^CI')"

echo "-- an open pull request into another base is refused, naming it"
reset_gh; ready "$p" g3
printf '{"url":"https://github.com/o/r/pull/9","baseRefName":"develop","state":"OPEN"}\n' > "$WORK/gh.pr"; runs completed success
was=$(git -C "$p" rev-parse HEAD)
ship "$p" g3
expect "a pull request into another base is refused" 1 "the open pull request for gate (https://github.com/o/r/pull/9) is into develop, not main, the default branch"
check "(it says how to change the base, and nothing was written)" 'printf "%s" "$out" | grep -q "gh pr edit gate --base main" && ! grep -q "^## g3" "$p/docs/done.md" && [ -f "$p/docs/plan.md" ] && [ "$(git -C "$p" rev-parse HEAD)" = "$was" ] && clean "$p"' "$out"

echo "-- a failed or cancelled check is a proof failing"
reset_gh; runs completed success completed failure
ship "$p" g3
expect "a failed check refuses the ship" 1 "the CI run on"
check "(the failing check is named, it is not a regression, and nothing was written)" 'printf "%s" "$out" | grep -q "ci: FAIL: check 1 (https://ci.example/run/1)" && printf "%s" "$out" | grep -q "This is not a regression" && ! grep -q "^## g3" "$p/docs/done.md" && clean "$p"' "$out"
reset_gh; runs completed cancelled
ship "$p" g3
expect "a cancelled check refuses the ship" 1 "failed (above"
reset_gh; printf '{"state":"failure","statuses":[{"state":"error","context":"ci/legacy","target_url":"https://ci.example/s"}]}\n' > "$WORK/gh.status"; runs completed success
ship "$p" g3
expect "a failed commit status refuses the ship too" 1 "ci: FAIL: ci/legacy"

echo "-- a run that does not finish, or no check at all, refuses after the wait"
reset_gh; runs completed success in_progress null
SB_CI_WAIT=1 SB_CI_POLL=1; export SB_CI_WAIT SB_CI_POLL
ship "$p" g3
expect "checks still pending at the end of the wait refuse the ship" 1 "had not finished after 1 seconds (1 check(s) still pending"
reset_gh
ship "$p" g3
expect "no check at all says the CI may not run on pull requests into the default branch" 1 "the CI may not run on pull requests into main"
unset SB_CI_WAIT SB_CI_POLL

echo "-- what CI cannot test is refused before anything is pushed"
reset_gh; runs completed success
words=$(accw "$p"); echo 'x = 2' > "$p/src/app.py"
script "$p" ship-gate.sh g3 --accepted "$words"
expect "a tracked change not committed is refused" 1 "these tracked files differ from the last commit, which is what the CI tests: src/app.py"
git -C "$p" checkout -q -- src/app.py
git -C "$p" checkout -q main && git -C "$p" merge -q --ff-only gate
ship "$p" g3
expect "the default branch is refused" 1 "main is the default branch"
git -C "$p" checkout -q --detach
ship "$p" g3
expect "a detached HEAD is refused" 1 "HEAD is detached"
git -C "$p" checkout -q gate
ship "$p" g3
expect "(and the gate ships from its branch once CI is green)" 0 "ci: pass: check 0"

echo "-- --retire-proof and --replace-proof read \"passes now\" from the CI run on the default branch"
reset_gh; rm -f "$WORK/other-ran" "$WORK/live-ran"; runs completed success
printf 'echo ran >> "%s/other-ran"\nexit 0\n' "$WORK" > "$p/tests/other.sh"
printf 'echo ran >> "%s/live-ran"\nexit 0\n' "$WORK" > "$p/tests/live-check.sh"
printf '# Retire proofs\n\nDate: 2026-12-21\n\n## Decided\n\nRuns tests/check.sh, tests/other.sh and tests/live-check.sh no more at each ship; the weekly CI run covers them.\n\n## Rejected\n\nKeeping them.\n\n## Reopens if\n\nThe weekly run stops.\n' > "$p/docs/decisions/2026-12-21-retire-ci.md"
commit "$p" "Decision: retire-ci"
ready "$p" g4 "sh tests/other.sh"; ship "$p" g4
expect "(g4 ships with two proofs)" 0 "ci: pass: check 0"
mainsha=$(git -C "$p" rev-parse origin/main)
reset_gh; rm -f "$WORK/other-ran"; runs completed success completed failure
script "$p" ship-gate.sh --retire-proof g4 "sh tests/other.sh" --decision retire-ci --owner-said "Retire it."
expect "a failing CI run on the default branch refuses the retirement" 1 "the CI run on origin/main at"
check "(it says a failing proof is never retired, read the default branch's head, ran nothing, and changed nothing)" 'printf "%s" "$out" | grep -q "a failing proof is never retired" && [ "$(cat "$WORK/gh.sha")" = "$mainsha" ] && [ ! -f "$WORK/other-ran" ] && entry "$p/docs/done.md" g4 | grep -qx "    sh tests/other.sh" && clean "$p"' "$out"
reset_gh; rm -f "$WORK/other-ran"; runs completed success
script "$p" ship-gate.sh --retire-proof g4 "sh tests/other.sh" --decision retire-ci --owner-said "Retire it."
expect "a green CI run on the default branch's head retires the proof" 0 "Passed in CI on origin/main at $(git -C "$p" rev-parse --short=12 "$mainsha"), 1 check(s): https://ci.example/run/0"
check "the command was not run here, and the entry records the CI pass" '[ ! -f "$WORK/other-ran" ] && entry "$p/docs/done.md" g4 | grep -q "^Retired: .sh tests/other.sh. from the proof. Passed in CI on origin/main at $(git -C "$p" rev-parse --short=12 "$mainsha"), 1 check(s): https://ci.example/run/0. See .retire-ci.." && ! entry "$p/docs/done.md" g4 | grep -qx "    sh tests/other.sh"' "$(entry "$p/docs/done.md" g4)"
reset_gh; rm -f "$WORK/live-ran"; runs completed failure
script "$p" ship-gate.sh --retire-proof g2 "sh tests/live-check.sh" --decision retire-ci --owner-said "Retire the live one."
expect "a command proofs.local names still runs here, whatever the CI says" 0 "passes here (proofs.local, which the CI does not run): sh tests/live-check.sh"
check "(it ran, and the CI was not asked)" '[ -f "$WORK/live-ran" ] && [ ! -f "$WORK/gh.sha" ]' "$out"
reset_gh; rm -f "$WORK/ran"; runs completed success
printf 'echo ran >> "%s/ran"\nexit 0\n' "$WORK" > "$p/tests/check2.sh"; commit "$p" "check2"
printf '# Replace a proof\n\nDate: 2026-12-21\n\n## Decided\n\ntests/check2.sh replaces tests/check.sh.\n\n## Rejected\n\nKeeping both.\n\n## Reopens if\n\nThey differ.\n' > "$p/docs/decisions/2026-12-21-replace-ci.md"; commit "$p" "Decision: replace-ci"
script "$p" ship-gate.sh --replace-proof g1 --old "sh tests/check.sh" --new "sh tests/check2.sh" --decision replace-ci --owner-said "Swap it."
expect "a green CI run replaces a proof, running neither command here" 0 "Passed in CI on origin/main"
check "(neither ran, and the entry records the CI pass)" '[ ! -f "$WORK/ran" ] && entry "$p/docs/done.md" g1 | grep -q "^Replaced: .sh tests/check.sh. in the proof with .sh tests/check2.sh.. Passed in CI on origin/main at "' "$(entry "$p/docs/done.md" g1)"
script "$p" check-canon.sh
expect "the rewritten entries pass the canon check" 0 "PASS  every done entry is as ship-gate.sh wrote it"

echo "-- without proofs.source the proofs run here, as always"
lp="$WORK/lp"; project "$lp" '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}'
reset_gh; ready "$lp" g1; runs completed failure
ship "$lp" g1
expect "the local default runs the proof here and never asks the CI" 0 "proof passes: sh tests/check.sh"
check "(the proof ran, nothing was pushed, and the entry has no CI line)" '[ -f "$WORK/ran" ] && [ ! -f "$WORK/gh.sha" ] && ! git -C "$lp.origin" rev-parse -q --verify gate >/dev/null && ! entry "$lp/docs/done.md" g1 | grep -q "^CI:"' "$out"

echo "-- proofs.docs_only: a head that changed only docs since a green run takes that run (ci-tested.sh)"
DOCS='{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"proofs":{"source":"ci","local":["live"],"docs_only":["docs/**"]}}'
dp="$WORK/dp"; project "$dp" "$DOCS"
script "$dp" check-config.sh
expect "check-config explains the key" 0 "proofs.docs_only: a head that changed only files matching \"docs/**\""
ct() { (cd "$1" && SB_CI_WAIT=0 SB_CI_POLL=0 "$SHELL_UNDER_TEST" "$S/ci-tested.sh" "${2:-HEAD}") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); }
reset_gh
echo 'x = 2' > "$dp/src/app.py"; commit "$dp" "code"; tested=$(git -C "$dp" rev-parse HEAD)
runs_at "$tested" completed success completed skipped
ready "$dp" g1; runs in_progress null
ct "$dp"
expect "docs changed alone since a green run that really ran: the head takes it" 0 "takes the green CI run on $(git -C "$dp" rev-parse --short=12 "$tested")"
check "(it passes over commits whose run is still pending, and gives the done entry's words)" 'printf "%s" "$out" | grep -q "^ciline: green on $(git -C "$dp" rev-parse --short=12 "$tested"), 2 check(s): https://ci.example/run/0; docs only since, shipped at $(git -C "$dp" rev-parse --short=12 HEAD)$"' "$out"
head=$(git -C "$dp" rev-parse HEAD)
ship "$dp" g1
expect "ship-gate takes it, with no wait for the head's own run" 0 "ci-tested: $(git -C "$dp" rev-parse --short=12 "$head") takes the green CI run"
check "the done entry names the commit tested and the one shipped" 'entry "$dp/docs/done.md" g1 | grep -qx "CI: green on $(git -C "$dp" rev-parse --short=12 "$tested"), 2 check(s): https://ci.example/run/0; docs only since, shipped at $(git -C "$dp" rev-parse --short=12 "$head"); pull request https://github.com/o/r/pull/7"' "$(entry "$dp/docs/done.md" g1 | grep '^CI')"
script "$dp" check-canon.sh
expect "(the entry passes the canon check)" 0 "PASS  every done entry is as ship-gate.sh wrote it"
ct "$dp"
expect "the done entry pushed after the ship is docs too, so a merge step can ask the same question" 0 "takes the green CI run on $(git -C "$dp" rev-parse --short=12 "$tested")"
echo 'x = 3' > "$dp/src/app.py"; commit "$dp" "code under docs"; echo more >> "$dp/docs/design.md"; commit "$dp" "docs on top"
ct "$dp"
expect "a code change under a later docs commit is never missed" 1 "src/app.py changed since"
git -C "$dp" reset -q --hard HEAD~2
runs completed failure
ct "$dp"
expect "a check that failed on the head itself refuses" 1 "a check on $(git -C "$dp" rev-parse --short=12 HEAD) itself failed: check 0 (failure)"
runs in_progress null; runs_at "$tested" completed skipped
ct "$dp"
expect "a green run where every check was skipped is not a run that tested the code (the search goes on, to the code change)" 1 "src/app.py changed since"
runs_at "$tested" completed failure
ct "$dp"
expect "a failed run on the earlier commit ends the search" 1 "the CI run on $(git -C "$dp" rev-parse --short=12 "$tested") failed (check 0)"
runs_at "$tested" completed cancelled
ct "$dp"
expect "(a cancelled one is passed over, and the search goes on to the code change)" 1 "src/app.py changed since"
runs_at "$tested" completed success
sed 's/"docs_only":\["docs\/\*\*"\]/&,"head_checks":["check 0"]/' "$dp/.claude/serial-build.json" > "$WORK/hc.json" && cp "$WORK/hc.json" "$dp/.claude/serial-build.json"
ct "$dp" HEAD
expect "a check proofs.head_checks names is waited for on the head itself" 1 "the check check 0 had not passed on"
runs completed success
ct "$dp" HEAD
expect "(and once it passes there, the head takes the earlier run)" 0 "check 0 passed on $(git -C "$dp" rev-parse --short=12 HEAD) itself"
# 0.45.1: a head with no check at all and no open pull request for its branch is not waited for.
rm -f "$WORK/gh.runs" "$WORK/gh.pr"
(cd "$dp" && SB_CI_WAIT=600 SB_CI_POLL=1 SB_CI_START=0 "$SHELL_UNDER_TEST" "$S/ci-tested.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "no check on the head and no open pull request for its branch: it says so at once, not after the hour" 1 "no check has started on $(git -C "$dp" rev-parse --short=12 HEAD) after 0s, and its branch gate has no open pull request"
printf '{"url":"https://github.com/o/r/pull/8","baseRefName":"main","state":"OPEN"}\n' > "$WORK/gh.pr"
ct "$dp"
expect "with its pull request open, the check is waited for as before" 1 "the check check 0 had not passed on"
(cd "$dp" && SB_CI_WAIT=600 SB_CI_POLL=1 "$SHELL_UNDER_TEST" "$S/ci-tested.sh" --now HEAD) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "--now reads once and never waits" 1 "the check check 0 had not passed on $(git -C "$dp" rev-parse --short=12 HEAD) after 0s"
runs completed success
(cd "$dp" && "$SHELL_UNDER_TEST" "$S/ci-tested.sh" --now) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "(--now with the check passed takes the earlier run)" 0 "check 0 passed on"
rm -f "$WORK/gh.pr"
git -C "$dp" checkout -q -- .claude/serial-build.json
ct "$p"
expect "with no proofs.docs_only, it says no and changes nothing" 1 "sets no \"proofs.docs_only\""

echo "-- proofs.ci_tests: a red finding whose test the CI ran on this commit is not run again at the ship"
RCI='{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"],"test_command":"sh {file}"},"proofs":{"source":"ci","local":["live"],"ci_tests":[{"paths":["tests/red_*"],"workflow":"suite","job":"tests","step":"Run the tests"}]}}'
rp="$WORK/rp"; project "$rp" "$RCI"
script "$rp" check-config.sh
expect "check-config explains the key" 0 "proofs.ci_tests: a red finding whose recorded test one of these 1 job(s) ran"
printf '%s\n' "$RCI" | sed 's/"job":"tests",//' > "$WORK/bad.json"
script "$rp" check-config.sh "$WORK/bad.json"
expect "an entry with no job is refused" 1 'proofs.ci_tests[0] has no "job"'
# red_runs [job conclusion] [step conclusion] [workflow]: the head's checks, a scan and the job
# "tests" (job 5), and what the Actions API says of that job.
red_runs() {
  printf '{"total_count":2,"check_runs":[{"name":"scan","status":"completed","conclusion":"success","details_url":"https://ci.example/actions/runs/1/job/4"},{"name":"tests","status":"completed","conclusion":"%s","details_url":"https://ci.example/actions/runs/1/job/5"}]}\n' "${1:-success}" > "$WORK/gh.runs.$rhead"
  printf '{"id":5,"name":"tests","workflow_name":"%s","head_sha":"%s","status":"completed","conclusion":"%s","steps":[{"name":"Set up job","conclusion":"success"},{"name":"Run the tests","conclusion":"%s"}]}\n' "${3:-suite}" "$rhead" "${1:-success}" "${2:-${1:-success}}" > "$WORK/gh.job.5"
}
# red_gate GATE: GATE ready to ship, with one fixed finding, red-GATE, whose test notes that it ran.
red_gate() {
  ready "$rp" "$1"
  printf 'echo ran >> "%s/red-ran"\nexit 0\n' "$WORK" > "$rp/tests/red_$1.sh"
  _p=$(cat "$rp/docs/plan.md"); _b=$(git -C "$rp" hash-object "$rp/tests/red_$1.sh")
  printf '%s\n' "$_p" | sed "s/1 attempts, 0 findings/2 attempts, 1 findings/; s|^Attempts that found nothing:|- red-$1: it breaks. Test: \`tests/red_$1.sh@$_b\`. Reproduce: \`sh tests/red_$1.sh\`.\n\n&|" | awk '{ gsub(/\\n/, "\n") } 1' > "$rp/docs/plan.md"
  commit "$rp" "Red: $1, 1 finding"; rhead=$(git -C "$rp" rev-parse HEAD)
}
# status_run WHAT WHY: red-status clears the record having run the test here, and says WHY.
status_run() {
  rm -f "$WORK/red-ran"; script "$rp" red-status.sh --fresh
  expect "$1" 0 "(run here: $2"
  check "(the test ran)" '[ -f "$WORK/red-ran" ]' "$out"
}
reset_gh; red_gate g1; red_runs; rm -f "$WORK/red-ran"
script "$rp" red-status.sh --fresh
expect "the CI ran the test on the head commit: the finding is taken from it" 0 "RESOLVED  red-g1: taken from CI, not run here: the recorded test passed on $(git -C "$rp" rev-parse --short=12 HEAD) (suite, tests: https://ci.example/actions/runs/1/job/5)"
check "(the test did not run here, and the count says so)" '[ ! -f "$WORK/red-ran" ] && printf "%s" "$out" | grep -q "(1 taken from CI, 0 run here)"' "$out"
red_runs skipped
status_run "a green CI whose test job was skipped does not count" 'nothing shows the CI ran "Run the tests"'
red_runs success skipped
status_run "nor a job that passed with its test step skipped" 'nothing shows the CI ran "Run the tests"'
red_runs success success other
status_run "nor a job of the same name in another workflow" 'nothing shows the CI ran "Run the tests"'
red_runs; sed "s/$rhead/$(git -C "$rp" rev-parse HEAD~1)/" "$WORK/gh.job.5" > "$WORK/j" && cp "$WORK/j" "$WORK/gh.job.5"
status_run "nor a job that ran another commit" 'nothing shows the CI ran "Run the tests"'
rm -f "$WORK/gh.job.5"
status_run "nor a job that cannot be read" 'nothing shows the CI ran "Run the tests"'
red_runs; sed 's/"conclusion":"success"/"conclusion":"failure"/' "$WORK/gh.runs.$rhead" > "$WORK/j" && cp "$WORK/j" "$WORK/gh.runs.$rhead"
status_run "a check that failed on the commit" "the CI is not green on this commit: scan (failure)"
echo '{"check_runs": [' > "$WORK/gh.runs.$rhead"
status_run "an answer that is no JSON" ""
red_runs; mv "$WORK/fakegh" "$WORK/fakegh.off"
status_run "a CI that cannot be read" "the CI's checks could not be read"
mv "$WORK/fakegh.off" "$WORK/fakegh"
echo 'x = 2' > "$rp/src/app.py"
status_run "a tracked file changed and not committed" "tracked files differ from the commit the CI tested"
git -C "$rp" checkout -q -- src/app.py
echo 'exit 0' > "$rp/tests/helper.sh"
status_run "a new helper beside the test" "new files under the test paths"
rm -f "$rp/tests/helper.sh"
cp "$rp/.claude/serial-build.json" "$WORK/rci.json"
sed 's|"paths":\["tests/red_\*"\]|"paths":["tests/unit/**"]|' "$WORK/rci.json" > "$rp/.claude/serial-build.json"
status_run "a test in a folder no entry says the CI runs" "no proofs.ci_tests entry covers it"
sed 's|,"ci_tests":\[.*\]||' "$WORK/rci.json" > "$rp/.claude/serial-build.json"
status_run "a config that does not say which job runs the tests" "the config has no proofs.ci_tests"
cp "$WORK/rci.json" "$rp/.claude/serial-build.json"
echo '# weaker' >> "$rp/tests/red_g1.sh"; commit "$rp" "weaken the test"; rhead=$(git -C "$rp" rev-parse HEAD); red_runs
script "$rp" red-status.sh --fresh
expect "a test changed since it was recorded stays open, whatever the CI says" 1 "OPEN      red-g1: its test tests/red_g1.sh changed since it was recorded"
git -C "$rp" reset -q --hard HEAD~1; echo 'x = 3' > "$rp/src/app.py"; commit "$rp" "code after the green run"
status_run "a CI green on the commit before, not on this one" "no CI check on this commit"
rhead=$(git -C "$rp" rev-parse HEAD); red_runs; rm -f "$WORK/red-ran"
ship "$rp" g1
expect "ship-gate ships on it" 0 "red-g1: taken from CI, not run here"
check "(the finding's test never ran on this machine)" '[ ! -f "$WORK/red-ran" ] && [ ! -f "$WORK/ran" ]' "$out"

finish

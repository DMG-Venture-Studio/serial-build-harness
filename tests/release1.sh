#!/bin/sh
# Release 1 of the throughput and token work (handoff of 2026-12-15): what does not need the
# driver's fake sessions. A proof listed under several gates runs once; plan drafts' worktrees get
# the files .worktreeinclude names; a standing approval that lasts until a gate ships ends when it
# ships; the end-of-turn check keeps a session working only on failures it caused, and may count
# unpushed commits; the plan reviewer gets one bundled pack.
#
# Usage: sh tests/release1.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"

echo "== Release 1, running with: $SHELL_UNDER_TEST"

PLAIN='{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}'
# project DIR [CONFIG]: a committed project with one source file and a passing check.
project() {
  mkdir -p "$1/.claude" "$1/docs/decisions" "$1/src" "$1/tests"
  (cd "$1" && git init -q)
  printf '%s\n' "${2:-$PLAIN}" > "$1/.claude/serial-build.json"
  printf '# Roadmap\n\n## Stage: one\n\n### g1\n\nBuilds: a greeting.\n\n### g2\n\nBuilds: a farewell.\n' > "$1/docs/roadmap.md"
  printf '# Open questions\n' > "$1/docs/open.md"
  echo 'x = 1' > "$1/src/a.py"; echo 'y = 1' > "$1/src/b.py"
  printf 'exit 0\n' > "$1/tests/check.sh"
  commit "$1" scope
}

echo "-- run-proofs: a command several gates list runs once (item 2)"
pr="$WORK/pr"; project "$pr"
printf 'echo run >> "%s/ran"; exit 0\n' "$WORK" > "$pr/tests/suite.sh"
printf '# Done\n\n## g0\n\nProof:\n\n    sh tests/suite.sh\n    sh tests/check.sh\n\n## g00\n\nProof:\n\n    sh tests/suite.sh\n' > "$pr/docs/done.md"
commit "$pr" "two shipped gates"
script "$pr" run-proofs.sh
expect "every proof passes" 0 "pass: g00: sh tests/suite.sh (ran once for g0, not run again)"
check "(the shared command ran once)" '[ "$(grep -c . "$WORK/ran")" -eq 1 ]' "$out"
printf 'exit 1\n' > "$pr/tests/suite.sh"; commit "$pr" "the suite fails"
script "$pr" run-proofs.sh
expect "a shared command that fails fails every gate that lists it" 1 "FAIL: g00: sh tests/suite.sh (ran once for g0, not run again"
check "(each is named to move back)" 'printf "%s" "$out" | grep -q "g0 fails its proof" && printf "%s" "$out" | grep -q "g00 fails its proof"' "$out"

echo "-- plan-draft: the draft's worktree gets the files .worktreeinclude names (P3)"
pd="$WORK/pd"; project "$pd"
printf '.testmondata\n' > "$pd/.gitignore"; printf '.testmondata\n' > "$pd/.worktreeinclude"; commit "$pd" "ignore the test cache"
echo cache > "$pd/.testmondata"
script "$pd" plan-draft.sh start g1
expect "the draft starts" 0 "Launch the draft session there"
wt=$(printf '%s\n' "$out" | sed -n 's/^plan-draft: the draft of g1 will be written in \(.*\), on the branch .*/\1/p')
check "(its worktree holds the test cache, copied)" '[ "$(cat "$wt/.testmondata" 2>/dev/null)" = cache ] && [ ! -L "$wt/.testmondata" ]' "$wt: $(ls -a "$wt" 2>&1)"
script "$pd" plan-draft.sh drop g1

echo "-- standing approvals: one that lasts until a gate ships ends when it ships (item 6)"
sa="$WORK/sa"
project "$sa" '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"standing":{"approvals":["merge tooling fixes until `g1` ships","push and merge once the tests pass"]}}'
hook "$sa" session-start.sh '{"session_id":"s1","source":"startup"}'
check "before g1 ships, both are listed" 'printf "%s" "$out" | grep -q "^- merge tooling fixes until .g1. ships$" && printf "%s" "$out" | grep -q "^- push and merge once"' "$out"
printf '# Done\n\n## g1\n\nProof:\n\n    sh tests/check.sh\n' > "$sa/docs/done.md"; commit "$sa" "g1 shipped"
hook "$sa" session-start.sh '{"session_id":"s1","source":"startup"}'
check "once it has, that one is no longer said, and the other still is" '! printf "%s" "$out" | grep -q "merge tooling fixes" && printf "%s" "$out" | grep -q "^- push and merge once"' "$out"

echo "-- the end-of-turn check keeps a session working only on failures it caused (P4b)"
CHECKED='{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"checks":{"on_stop":[{"name":"tests","paths":["src/**"],"run":"sh tests/check.sh"}]}}'
sc="$WORK/sc"; project "$sc" "$CHECKED"
printf 'echo "1 test failed"; exit 1\n' > "$sc/tests/check.sh"; commit "$sc" "the tests fail on any change"
hook "$sc" session-start.sh '{"session_id":"mine","source":"startup"}'
hook "$sc" session-start.sh '{"session_id":"theirs","source":"startup"}'
# The other session writes src/a.py with its edit tools.
echo 'x = 2' >> "$sc/src/a.py"
hook "$sc" touch-record.sh "{\"session_id\":\"theirs\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$sc/src/a.py\"}}"; silent "the touch is recorded silently"
hook "$sc" stop-checks.sh '{"session_id":"mine","stop_hook_active":false}'
expect "a failure on another session's change alone does not keep this one working" 0 "on changes this session did not make"
hook "$sc" stop-checks.sh '{"session_id":"theirs","stop_hook_active":false}'
expect "(that tree's failure was said once; the same tree does not run again)" 0 "still fails on these unchanged files"
echo 'y = 2' >> "$sc/src/b.py"
hook "$sc" touch-record.sh "{\"session_id\":\"mine\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$sc/src/b.py\"}}"
hook "$sc" stop-checks.sh '{"session_id":"mine","stop_hook_active":false}'
expect "a failure on a change this session's edit tools made keeps it working, naming that change" 2 "This session changed src/b.py."
check "(and says another session may be mid-task)" 'printf "%s" "$err" | grep -q "leave another session.s work to it"' "$err"
git -C "$sc" checkout -q -- src/b.py
echo 'y = 3' >> "$sc/src/b.py"
hook "$sc" session-start.sh '{"session_id":"shell","source":"startup"}'
touch -t 202001010000 "$sc/src/b.py"
echo 'z = 1' > "$sc/src/c.py"
hook "$sc" stop-checks.sh '{"session_id":"shell","stop_hook_active":false}'
expect "a file changed since the session started, by no other session's edit tools, is its own (a command it ran)" 2 "This session changed src/c.py."
check "(the files changed before it started are not)" '! printf "%s" "$err" | grep -q "changed src/b.py\|src/a.py src/c.py"' "$err"
hook "$sc" stop-checks.sh '{"session_id":"nomarker","stop_hook_active":false}'
check "a session with no record of its start is held to every change, as before" '[ "$code" -eq 0 ] || [ "$code" -eq 2 ]' "$code"
rm -f "$sc/src/c.py"; git -C "$sc" checkout -q -- src

echo "-- while a driver runs, a session that is not its step checks only what its edit tools wrote"
dr="$WORK/dr"; project "$dr" "$CHECKED"
printf 'echo "red test meant to fail"; exit 1\n' > "$dr/tests/check.sh"; commit "$dr" "the tests fail on any change"
hook "$dr" session-start.sh '{"session_id":"watch","source":"startup"}'
echo 'x = 2' >> "$dr/src/a.py"
hook "$dr" touch-record.sh "{\"session_id\":\"watch\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$dr/docs/open.md\"}}"
sd=$(dirname "$(find "${TMPDIR:-/tmp}/serial-build-$(id -u)" -name touched-watch 2>/dev/null | head -n 1)")
sleep 600 & dpid=$!
echo "$dpid" > "$sd/driver.pid"
hook "$dr" stop-checks.sh '{"session_id":"watch","stop_hook_active":false}'
expect "the driver's half-finished change alone is not run, and the turn may end" 0 "not run: a driver runs for this project (pid $dpid)"
check "(the suite did not run, and no stamp was written)" '! printf "%s" "$out" | grep -q "red test meant" && [ ! -f "$sd/stop-0" ]' "$out $(ls "$sd")"
SB_STEP=build; export SB_STEP
hook "$dr" stop-checks.sh '{"session_id":"step","stop_hook_active":false}'
unset SB_STEP
check "a driver step's own session still runs the check" 'printf "%s%s" "$out" "$err" | grep -q "red test meant"' "$out $err"
rm -f "$sd/stop-0" "$sd/stop-0.why"
echo 'y = 2' >> "$dr/src/b.py"
hook "$dr" touch-record.sh "{\"session_id\":\"watch\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$dr/src/b.py\"}}"
hook "$dr" stop-checks.sh '{"session_id":"watch","stop_hook_active":false}'
expect "a change its own edit tools made is still checked, and names only that file" 2 "This session changed src/b.py."
check "(not the driver's file)" '! printf "%s" "$err" | grep -q "src/a.py"' "$err"
echo 'x = 3' >> "$dr/src/a.py"
hook "$dr" stop-checks.sh '{"session_id":"watch","stop_hook_active":false}'
expect "(the driver changing its own files again does not run the suite again)" 0 "still fails on these unchanged files"
kill "$dpid" 2>/dev/null; wait "$dpid" 2>/dev/null
rm -f "$sd/stop-0"
hook "$dr" stop-checks.sh '{"session_id":"watch","stop_hook_active":false}'
check "once the driver is gone, every change is checked as before" 'printf "%s%s" "$out" "$err" | grep -q "red test meant"' "$out $err"

echo "-- \"unpushed\": true counts commits not yet on the remote (issue 74)"
up="$WORK/up"; project "$up" "$(printf '%s' "$CHECKED" | sed 's/"run":"sh tests\/check.sh"/&,"unpushed":true/')"
git init -q --bare "$WORK/up.git"; git -C "$up" remote add origin "$WORK/up.git"; git -C "$up" push -q origin HEAD:main 2>/dev/null; git -C "$up" fetch -q origin
hook "$up" stop-checks.sh '{"session_id":"u1","stop_hook_active":false}'; silent "nothing unpushed and nothing uncommitted: nothing runs"
echo 'x = 2' >> "$up/src/a.py"; commit "$up" "committed, not pushed"
hook "$up" stop-checks.sh '{"session_id":"u1","stop_hook_active":false}'
expect "a turn whose work is committed is still checked before the push" 0 "passed on the uncommitted changes and the commits not yet pushed"
printf 'echo "red"; exit 1\n' > "$up/tests/check.sh"; commit "$up" "the tests now fail"
hook "$up" stop-checks.sh '{"session_id":"u1","stop_hook_active":false}'
expect "a new commit checks again, and a failure there keeps the session working" 2 "red"
git -C "$up" push -q origin HEAD:main 2>/dev/null; git -C "$up" fetch -q origin
hook "$up" stop-checks.sh '{"session_id":"u1","stop_hook_active":false}'; silent "once pushed, nothing is left to check"
nu="$WORK/nu"; project "$nu" "$CHECKED"
git init -q --bare "$WORK/nu.git"; git -C "$nu" remote add origin "$WORK/nu.git"; git -C "$nu" push -q origin HEAD:main 2>/dev/null; git -C "$nu" fetch -q origin
echo 'x = 2' >> "$nu/src/a.py"; commit "$nu" "committed, not pushed"
hook "$nu" stop-checks.sh '{"session_id":"u1","stop_hook_active":false}'; silent "without the key, a committed turn starts no check, as before"

echo "-- review-pack: the plan reviewer reads one bundled file (item 3)"
rp="$WORK/rp"; project "$rp"
printf 'Date: 2026-10-01\n\n## Decided\n\n- Greetings are plain.\n' > "$rp/docs/decisions/2026-10-01-plain-greetings.md"
printf 'Date: 2026-10-01\n\n## Decided\n\n- Unrelated.\n' > "$rp/docs/decisions/2026-10-01-other-thing.md"
printf '# Open questions\n\n## guest-name\n\nIs an empty name a guest?\n\n## far-away\n\nNot this gate.\n' > "$rp/docs/open.md"
printf '# Project rules\n\nNo floors broken.\n' > "$rp/CLAUDE.md"
commit "$rp" "records"
printf '# g1\n\nAcceptance: Ada is greeted.\n\nPer plain-greetings; open: guest-name.\n\n- [ ] Edit `src/a.py` and `src/gone.py`.\n' > "$WORK/draft.md"
script "$rp" review-pack.sh "$WORK/draft.md" --out "$WORK/packs/g1.md"
expect "the pack is written outside the project" 0 "wrote the review pack for g1"
pk="$WORK/packs/g1.md"
check "(it holds the draft, the gate's section, the record and question it names, CLAUDE.md and the named file)" 'grep -q "^Acceptance: Ada is greeted.$" "$pk" && grep -q "^Builds: a greeting.$" "$pk" && grep -q "Greetings are plain" "$pk" && grep -q "Is an empty name a guest" "$pk" && grep -q "No floors broken" "$pk" && grep -q "^### src/a.py$" "$pk"' "$(cat "$pk")"
check "(and nothing it does not name)" '! grep -q "Unrelated\|Not this gate\|a farewell\|^### src/gone.py" "$pk"' "$(cat "$pk")"
script "$rp" review-pack.sh "$WORK/draft.md" --out "$rp/pack.md"
expect "it refuses to write into the project" 1 "outside the project"
printf 'Date: 2026-12-21\nSupersedes: `plain-greetings`\n\n## Decided\n\n- Greetings name the place.\n' > "$rp/docs/decisions/2026-12-21-place-greetings.md"
script "$rp" review-pack.sh "$WORK/draft.md" --out "$WORK/packs/g1b.md"
check "a record the draft names comes with the newer record that supersedes it (intake.records supersede)" 'grep -q "Greetings are plain" "$WORK/packs/g1b.md" && grep -q "^Superseded by .place-greetings.:" "$WORK/packs/g1b.md" && grep -q "Greetings name the place" "$WORK/packs/g1b.md"' "$(cat "$WORK/packs/g1b.md")"

finish

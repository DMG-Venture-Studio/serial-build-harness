#!/bin/sh
# Exercises every serial-build hook and script the way Claude Code calls them:
# JSON on stdin, CLAUDE_PROJECT_DIR set, exit code and stderr as the verdict.
# No model calls. Lives outside plugins/ so none of it ships in the plugin.
# Each hole an adversarial review measured has a test here that keeps it closed.
#
# Usage: sh tests/run.sh [shell to run the scripts with, default sh]
#   e.g. sh tests/run.sh dash    to prove the scripts are POSIX, not bash
. "$(dirname "$0")/helpers.sh"

echo "== running with: $SHELL_UNDER_TEST"

# ---------------------------------------------------------------- parsing
# A script that does not parse fails every call that reaches the broken line,
# allowed or not. macOS's /bin/sh is bash 3.2, which ends a $( ) at a case
# pattern's bare ")"; write the pattern as "(pattern)" inside a substitution.
echo "-- every plugin shell script parses under /bin/sh and $SHELL_UNDER_TEST"
unparsed=$(find "$P" -name '*.sh' | sort | while IFS= read -r f; do
  for sh_ in /bin/sh "$SHELL_UNDER_TEST"; do
    e=$("$sh_" -n "$f" 2>&1) || printf '%s (%s): %s\n' "${f#"$REPO"/}" "$sh_" "$e"
  done
done)
check "every plugin shell script parses (sh -n)" '[ -z "$unparsed" ]' "$unparsed"

# ---------------------------------------------------------------- no config
echo "-- a project without .claude/serial-build.json: every hook is silent"
bare="$WORK/bare"
mkdir -p "$bare/claude_outputs" "$bare/docs"
echo item > "$bare/claude_outputs/left.txt"
printf '# some-gate\n' > "$bare/docs/plan.md"
(cd "$bare" && git init -q && echo x > f.txt)
hook "$bare" session-start.sh '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}'; silent "session-start"
hook "$bare" guard-generated.sh "$(write_input "$bare/src/gen.py")"; silent "guard-generated"
hook "$bare" guard-generated.sh "$(write_input "$bare/docs/done.md")"; silent "the done.md guard is off without config"
hook "$bare" red-fence.sh "$(write_input "$bare/src/app.py")"; silent "red-fence (main session)"
hook "$bare" edit-checks.sh "$(write_input "$bare/f.txt")"; silent "edit-checks"
hook "$bare" inbox-touch.sh '{"session_id":"s1","tool_name":"Bash","tool_input":{"command":"ls claude_outputs"}}'; silent "inbox-touch"
hook "$bare" inbox-stop.sh '{"session_id":"s1","stop_hook_active":false}'; silent "inbox-stop"
hook "$bare" stop-checks.sh '{"session_id":"s1","stop_hook_active":false}'; silent "stop-checks"
hook "$bare" guard-generated.sh 'not json at all'; silent "garbage stdin"
check "no state written for an unconfigured project" '[ -z "$(ls -A "$TMPDIR")" ]' "$(ls -A "$TMPDIR")"
hook "$bare" red-fence.sh "$(red_input Write "\"file_path\":\"$bare/src/app.py\"")"
expect "red-fence refuses the red-breaker agent everywhere without test paths" 2 "no .claude/serial-build.json"

# ---------------------------------------------------------------- scaffold
echo "-- /scope's renderer on a fresh greenfield repository"
proj="$WORK/tally"
mkdir -p "$proj/.claude" && (cd "$proj" && git init -q && cp "$REPO/LICENSE" . && echo '{}' > .claude/settings.json)
script "$proj" detect-state.sh
expect "detect-state: greenfield, even with Claude Code's own .claude/settings.json (review item 12)" 0 "state: greenfield"
rm "$proj/.claude/settings.json"
render() { _a=$1; _d=$2; shift 2; (cd "$_d" && "$SHELL_UNDER_TEST" "$P/skills/scope/scripts/render.sh" --answers "$_a" --config "$FIX/serial-build.json" "$@") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=; }
sed 's/"commit_policy"/"commit_policy_gone"/' "$FIX/answers.json" > "$WORK/missing.json"
render "$WORK/missing.json" "$proj"
expect "a missing answer fails, naming the key" 3 "commit_policy"
check "a failed render writes nothing" '[ ! -e "$proj/CLAUDE.md" ]'
render "$FIX/answers.json" "$proj" --dry-run
expect "dry run prints the tree" 0 "roadmap.md"
check "dry run writes nothing" '[ ! -e "$proj/CLAUDE.md" ]'
render "$FIX/answers.json" "$proj"
expect "render writes the scaffold" 0 "wrote or merged 19 files"
missing_files=
for f in CLAUDE.md .claude/serial-build.json .claude/settings.json .worktreeinclude .claude/rules/serial-build.md .claude/rules/docs.md .claude/rules/code.md .claude/rules/product.md \
  docs/design.md docs/tech/architecture.md docs/glossary.md docs/roadmap.md docs/done.md docs/open.md \
  docs/decisions/2026-10-01-project-scope.md docs/decisions/sources/scoping-interview-2026-10-01.md \
  docs/decisions/sources/scoping-answers-2026-10-01.json claude_outputs/README.md .gitignore LICENSE; do
  [ -f "$proj/$f" ] || missing_files="$missing_files $f"
done
check "scaffold has every expected file" '[ -z "$missing_files" ]' "$missing_files"
check "worktrees start from HEAD, and the test dependencies are named for the red lane's clone to link and copy (review item 3)" '[ "$(jget "$proj/.claude/settings.json" worktree.baseRef)" = head ] && [ "$(jget "$proj/.claude/settings.json" worktree.symlinkDirectories.0)" = .venv ] && grep -qx ".env" "$proj/.worktreeinclude"'
refs=$(cat "$proj/CLAUDE.md" "$proj/.claude/rules/serial-build.md" | grep -o '`[^` ]*`' | tr -d '`' | grep -E '^(\.claude|docs|claude_outputs)/' | sed 's/#.*//' | sort -u)
missing_refs=$(for r in $refs; do [ -e "$proj/$r" ] || [ "$r" = docs/plan.md ] || printf '%s ' "$r"; done)
check "every path CLAUDE.md and the harness rules name exists (docs/plan.md is created by /gate)" '[ -z "$missing_refs" ]' "$missing_refs"
leftover=$(grep -rn '{{' "$proj" --exclude-dir=.git)
check "no placeholder left unfilled" '[ -z "$leftover" ]' "$leftover"
check "the harness rules load always (no paths filter)" '! grep -q "^paths:" "$proj/.claude/rules/serial-build.md"'
check "the harness rules carry the decoupling rule (review item 17)" 'grep -q "Stay realistically decoupled" "$proj/.claude/rules/serial-build.md"'
check "design records what users do today and what failure looks like (review item 10)" 'grep -q "## What they do today instead" "$proj/docs/design.md" && grep -q "stopped trusting" "$proj/docs/design.md"'
later=$(grep -c '^- [a-z0-9-]*: ' "$proj/docs/roadmap.md")
check "the roadmap names later gates under stage headings (review item 10)" '[ "$later" -ge 3 ] && [ "$(grep -c "^## Stage:" "$proj/docs/roadmap.md")" -ge 2 ]' "later=$later"
script "$proj" check-config.sh
expect "check-config accepts the written config" 0 "OK"
script "$proj" check-canon.sh
expect "check-canon passes on the scaffold" 0 "PASS  every roadmap gate has"
terms=$(grep -rniwE 'phase|scene|scenes|audio|spanish|entender|fili|swift' "$proj" "$P" "$REPO/README.md" --exclude-dir=.git --exclude-dir=results | grep -v 'LICENSE')
check "no source-project terms in the scaffold, the plugin, or the README" '[ -z "$terms" ]' "$terms"
render "$FIX/answers.json" "$proj" --dry-run
case "$out" in *"(new)"*|*"(exists, kept)"*|*append*) no "a second render marks every file same" "$out" ;; *) ok "a second render marks every file same" ;; esac
echo "# hand-edited" >> "$proj/docs/design.md"
render "$FIX/answers.json" "$proj"
expect "an edited file is kept" 0 "kept 1 existing files"
check "the owner's edit survives" 'grep -q "# hand-edited" "$proj/docs/design.md"'
render "$FIX/answers.json" "$proj" --overwrite docs/design.md
check "--overwrite replaces the named file" '! grep -q "# hand-edited" "$proj/docs/design.md"'
render "$FIX/answers.json" "$proj" --overwrite docs/nope.md
expect "--overwrite refuses a path the scaffold does not write" 1 "not a file this scaffold writes"
rm "$proj/docs/open.md"
(cd "$proj" && "$SHELL_UNDER_TEST" "$P/skills/scope/scripts/render.sh" --answers docs/decisions/sources/scoping-answers-2026-10-01.json --config .claude/serial-build.json) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "re-running /scope from the saved answers fills only the missing file (review item 20)" 0 "wrote or merged 1 files"

echo "-- /scope on an existing repository"
old="$WORK/existing"
mkdir -p "$old/src" "$old/.claude" && printf 'node_modules/\n' > "$old/.gitignore" && echo 'print(1)' > "$old/src/main.py" && echo '# Mine' > "$old/CLAUDE.md"
printf '{\n  "enabledPlugins": {\n    "serial-build@serial-build-harness": true\n  }\n}\n' > "$old/.claude/settings.json"
script "$old" detect-state.sh
expect "detect-state: existing" 0 "state: existing"
render "$FIX/answers.json" "$old" --dry-run
expect "the dry run says an existing CLAUDE.md gains a marked section" 0 "(append marked section)"
check "the dry run says an existing .claude/settings.json gains the worktree block" 'printf "%s" "$out" | grep -q "settings.json.*(merge worktree settings)"'
render "$FIX/answers.json" "$old"
check "an existing CLAUDE.md keeps its content and gains the vision once, marked (review item 8)" '[ "$(head -n 1 "$old/CLAUDE.md")" = "# Mine" ] && [ "$(grep -c "<!-- serial-build -->" "$old/CLAUDE.md")" = 1 ] && grep -q "Tally is a command-line tool" "$old/CLAUDE.md"'
render "$FIX/answers.json" "$old"
check "a second render does not append it again" '[ "$(grep -c "<!-- serial-build -->" "$old/CLAUDE.md")" = 1 ]'
check "an existing .claude/settings.json keeps its keys and gains the worktree block (review item 3)" '[ "$(jget "$old/.claude/settings.json" enabledPlugins.serial-build@serial-build-harness)" = true ] && [ "$(jget "$old/.claude/settings.json" worktree.baseRef)" = head ]' "$(cat "$old/.claude/settings.json")"
render "$FIX/answers.json" "$old" --dry-run
check "a second render leaves the merged settings alone" 'printf "%s" "$out" | grep -q "settings.json.*(same)"'
check ".gitignore keeps its lines and gains the inbox's" 'grep -qx "node_modules/" "$old/.gitignore" && grep -qx "claude_outputs/\*" "$old/.gitignore"'

# ---------------------------------------------------------------- hooks with config
echo "-- hooks in the scaffolded project"
mkdir -p "$proj/src/tally" "$proj/tests" "$proj/web/app"
printf 'exit 0\n' > "$proj/tests/check.sh"
echo 'x = 1' > "$proj/src/tally/core.py"
echo 'z' > "$proj/src/café.py"
printf '.env\nnode_modules/\n.venv/\n' >> "$proj/.gitignore"
mkdir -p "$proj/node_modules/pkg" && echo 'module.exports = 1' > "$proj/node_modules/pkg/index.js"
mkdir -p "$proj/.venv/lib" && echo 'x' > "$proj/.venv/lib/site.py"
commit "$proj" scope

hook "$proj" guard-generated.sh "$(write_input "$proj/src/tally/_version.py")"
expect "guard refuses an edit to a generated file, naming the regenerate command" 2 "setuptools_scm"
hook "$proj" guard-generated.sh "$(write_input "$proj/src/tally/core.py")"; silent "guard allows a hand-written file"
hook "$proj" guard-generated.sh '{"tool_name":"NotebookEdit","tool_input":{"notebook_path":"'"$proj"'/src/tally/_version.py"}}'
expect "guard covers notebook edits" 2 "generated file"
hook "$proj" guard-generated.sh "$(write_input "$proj/web/app/[id].ts")"
expect "a generated path with brackets is guarded as written (review item 11)" 2 "web/app/[id].ts"
hook "$proj" guard-generated.sh "$(write_input "$proj/web/app/i.ts")"; silent "brackets are not a character class: web/app/i.ts is not guarded"
hook "$proj" guard-generated.sh "$(write_input "$proj/docs/done.md")"
expect "a hand edit to docs/done.md is refused, naming ship-gate (review item 2)" 2 "ship-gate.sh"

echo 'FORBIDDEN' >> "$proj/src/tally/core.py"
hook "$proj" edit-checks.sh "$(write_input "$proj/src/tally/core.py")"
expect "edit check fails and feeds the output back" 2 "no forbidden marker failed"
hook "$proj" edit-checks.sh "$(write_input "$proj/tests/check.sh")"; silent "edit check skips paths outside its rule"
sed '/FORBIDDEN/d' "$proj/src/tally/core.py" > "$WORK/c" && cp "$WORK/c" "$proj/src/tally/core.py"
hook "$proj" edit-checks.sh "$(write_input "$proj/src/tally/core.py")"; silent "edit check passes silently"

hook "$proj" stop-checks.sh '{"session_id":"s1","stop_hook_active":false}'; silent "stop check does nothing on a clean tree"
echo 'y = 2' >> "$proj/src/tally/core.py"
printf 'echo "1 test failed: core"; exit 1\n' > "$proj/tests/check.sh"
hook "$proj" stop-checks.sh '{"session_id":"s1","stop_hook_active":false}'
expect "stop check fails on uncommitted changes and keeps the session working" 2 "1 test failed"
hook "$proj" stop-checks.sh '{"session_id":"s1","stop_hook_active":true}'; silent "stop check never loops (stop_hook_active)"
hook "$proj" stop-checks.sh '{"session_id":"s1","stop_hook_active":false}'
expect "the same failing tree does not re-run or block again (review item 3)" 0 "still fails on these unchanged files"
echo 'y = 3' >> "$proj/src/tally/core.py"
hook "$proj" stop-checks.sh '{"session_id":"s1","stop_hook_active":false}'
expect "a changed tree that still fails blocks again" 2 "1 test failed"
hook "$proj" session-start.sh '{"session_id":"s9","source":"startup"}'
expect "the next session is told the tests were failing (review item 14)" 0 "a stop check was failing"
printf 'exit 0\n' > "$proj/tests/check.sh"
hook "$proj" stop-checks.sh '{"session_id":"s1","stop_hook_active":false}'
expect "stop check passes" 0 "tests passed"
hook "$proj" stop-checks.sh '{"session_id":"s1","stop_hook_active":false}'; silent "an unchanged passing tree does not re-run"
hook "$proj" session-start.sh '{"session_id":"s9","source":"startup"}'
case "$out" in *"was failing"*) no "the warning clears once the tests pass" "$out" ;; *) ok "the warning clears once the tests pass" ;; esac
mkdir -p "$proj/junk" && (cd "$proj/junk" && i=0; while [ $i -lt 2000 ]; do : > "f$i.txt"; i=$((i + 1)); done)
t0=$(date +%s)
hook "$proj" stop-checks.sh '{"session_id":"s1","stop_hook_active":false}'
t1=$(date +%s)
check "stop check with 2000 untracked files outside its paths takes under 5 s (review item 7; it took $((t1 - t0)) s)" '[ $((t1 - t0)) -lt 5 ]'
rm -rf "$proj/junk"
echo 'y = 4' >> "$proj/src/tally/core.py"
printf 'cat "$TMPDIR"/serial-build-*/*/stop-suite > "%s/seen" 2>/dev/null; exit 0\n' "$WORK" > "$proj/tests/check.sh"
hook "$proj" stop-checks.sh '{"session_id":"s1","stop_hook_active":false}'
check "the stop check holds the suite marker, by its pid, while its rules run, and drops it after (issue 24)" 'grep -q " stop-checks.sh$" "$WORK/seen" && ! ls "$TMPDIR"/serial-build-*/*/stop-suite >/dev/null 2>&1' "$(cat "$WORK/seen" 2>/dev/null)"
printf 'exit 0\n' > "$proj/tests/check.sh"

hook "$proj" session-start.sh '{"session_id":"s2","source":"startup"}'
expect "session start names the next gate" 0 "next roadmap gate is match-one-month"
case "$out" in *gate-items*) no "with no copy of the item emitter, session start says nothing of it" "$out" ;; *) ok "with no copy of the item emitter, session start says nothing of it" ;; esac
mkdir -p "$proj/scripts/serial-build" && printf '#!/bin/sh\n# an older contract\n' > "$proj/scripts/serial-build/gate-items.sh"
hook "$proj" session-start.sh '{"session_id":"s2","source":"startup"}'
expect "a project copy of the item emitter that differs from the plugin's is named, with the refresh command" 0 "gate-items.sh\" --install"
cp "$S/gate-items.sh" "$proj/scripts/serial-build/gate-items.sh"
hook "$proj" session-start.sh '{"session_id":"s2","source":"startup"}'
case "$out" in *gate-items*) no "a current copy of the item emitter draws no warning" "$out" ;; *) ok "a current copy of the item emitter draws no warning" ;; esac
rm -rf "$proj/scripts/serial-build"
echo 'dropped' > "$proj/claude_outputs/brief.md"
hook "$proj" session-start.sh '{"session_id":"s2","source":"startup"}'
expect "session start lists the inbox" 0 "brief.md"
hook "$proj" inbox-stop.sh '{"session_id":"s2","stop_hook_active":false}'; silent "inbox stop ignores a session that never touched the inbox"
hook "$proj" inbox-touch.sh '{"session_id":"s2","tool_name":"Read","tool_input":{"file_path":"'"$proj"'/claude_outputs/brief.md"}}'; silent "inbox touch is silent"
hook "$proj" inbox-stop.sh '{"session_id":"s2","stop_hook_active":false}'
expect "inbox stop blocks a session that touched it and left items" 2 "brief.md"
hook "$proj" inbox-stop.sh '{"session_id":"s2","stop_hook_active":false}'; silent "inbox stop nags once per listing"
rm "$proj/claude_outputs/brief.md"
hook "$proj" inbox-stop.sh '{"session_id":"s2","stop_hook_active":false}'; silent "inbox stop passes once emptied"
commit "$proj" build

# ---------------------------------------------------------------- the fence
echo "-- the red lane's clone and fence (the fence is advisory; the clone and the re-run in the project are the guarantee)"
# The breaker works in a clone of the repository, outside the project; hooks see
# CLAUDE_PROJECT_DIR as the main project, and the file's path names the clone.
hook_in() { # hook_in CWD PROJECT SCRIPT JSON
  (cd "$1" && printf '%s' "$4" | CLAUDE_PROJECT_DIR="$2" "$SHELL_UNDER_TEST" "$H/$3") > "$WORK/out" 2> "$WORK/err"
  code=$?; out=$(cat "$WORK/out"); err=$(cat "$WORK/err")
}
echo 'dirty = 1' >> "$proj/src/tally/core.py"
script "$proj" red-guard.sh snapshot
expect "snapshot refuses uncommitted work, which a clone of the last commit would not hold" 1 "commit the gate's work first"
git -C "$proj" checkout -q -- src/tally/core.py
script "$proj" red-guard.sh clone sim
expect "no clone is cut before a snapshot names its commit" 1 "no snapshot"
echo "KEY=1" > "$proj/.env"
mkdir -p "$proj/tests/__pycache__" && echo c > "$proj/tests/__pycache__/check.cpython-312.pyc"
script "$proj" red-guard.sh snapshot
expect "the snapshot records the commit the run is a verdict on, and keeps nobody out; a cache the project does not ignore is not uncommitted work (item 10)" 0 "snapshot at $(git -C "$proj" rev-parse HEAD)"
rm -rf "$proj/tests/__pycache__"
check "the snapshot takes no lock: nothing is left in the shared .git" '! ls "$proj"/.git/serial-build/red-lock-* >/dev/null 2>&1'
script "$proj" red-guard.sh snapshot
expect "a second snapshot is refused while a run is out, since its tests would never come home" 1 "a red run is already out"
script "$proj" red-guard.sh clone sim
expect "clone cuts the breaker's workspace and prints its folder" 0 "/red-clones/sim"
cl=$out
check "the clone is outside the project, a repository of its own at the gate's commit, with no remote to push to (item 10)" 'case "$cl" in "$proj"/*) false ;; *) true ;; esac && [ -d "$cl/.git" ] && [ "$(git -C "$cl" rev-parse HEAD)" = "$(git -C "$proj" rev-parse HEAD)" ] && [ -z "$(git -C "$cl" remote)" ]' "$cl"
check "it holds the ignored file .worktreeinclude names and a link to the dependency folder, as an agent's worktree did" '[ "$(cat "$cl/.env")" = "KEY=1" ] && [ -L "$cl/.venv" ] && [ -f "$cl/.venv/lib/site.py" ] && [ ! -e "$cl/node_modules" ]' "$(ls -la "$cl")"
check "and git there sees nothing changed" '[ -z "$(git -C "$cl" status --porcelain)" ]' "$(git -C "$cl" status --porcelain)"
script "$proj" red-guard.sh clone sim
check "asked again for the same name, clone names the same folder" '[ "$code" = 0 ] && [ "$out" = "$cl" ]' "$out"
script "$proj" red-guard.sh clone "../up"
expect "a clone's name cannot leave the clones' folder" 1 "a clone's name is"
script "$proj" red-guard.sh clones
check "clones lists the run's clone by its top folder" '[ "$out" = "$cl" ]' "$out"
hook "$proj" red-fence.sh "$(red_input Write "\"file_path\":\"$proj/src/tally/core.py\"")"
expect "red-breaker cannot write product code in the project" 2 "writes only in its clone"
hook "$proj" red-fence.sh "$(red_input Edit "\"file_path\":\"$proj/tests/test_red.py\"")"
expect "nor a test into the project itself, where it would never be imported" 2 "writes only in its clone"
hook "$proj" red-fence.sh "$(red_input Write "\"file_path\":\"$WORK/elsewhere/tests/test_red.py\"")"
expect "nor anywhere else that is not a clone red-guard.sh cut" 2 "writes only in its clone"
for c in 'cd src && git commit -am sneaky' 'git stash' '\"git\" commit -m x' 'git co -b x' 'git rm src/tally/core.py' 'git branch -f main HEAD~1' 'git branch -D main' 'git -c user.name=x commit -m y' 'sh -c \"git push\"' 'X=1 env git push' 'time git reset --hard' "g\\\\\\\\it commit" 'git reflog expire --all' 'git worktree remove x' 'git stash drop' 'sudo -u me git commit -m x' 'sudo -i git push' 'nice -n 5 git commit -m x' 'timeout 5 git commit -m x' 'timeout -s KILL 5 git push' 'bash -lc \"git push\"' 'eval \"git push\"' 'find . -name x -exec git add {} \;'; do
  hook "$proj" red-fence.sh "$(red_bash "$c")"
  expect "red-breaker is refused: $c" 2 "only read-only git commands"
done
for c in 'timeout 60 sh tests/check.sh' 'find . -name x -exec grep -l git {} \;' 'nice -n 5 git status' 'bash -lc \"git log\"' 'uv run pytest -q tests/ && git status' 'git -C . diff HEAD' 'git log --oneline -3' 'git hash-object tests/x.py' 'git stash list' 'git branch --show-current' 'git branch' 'git worktree list' 'git reflog' 'git remote -v' 'git config --get user.name' 'grep -rn \"git commit\" docs/' 'npm test -- --grep \"git merge\"'; do
  hook "$proj" red-fence.sh "$(red_bash "$c")"; silent "red-breaker may run: $c (review item 11)"
done
hook "$proj" red-fence.sh "$(write_input "$proj/src/tally/core.py")"; silent "the builder is not fenced"
printf '{"agent_type":"general-purpose","tool_name":"Write","tool_input":{"file_path":"%s"}}' "$proj/src/x.py" > "$WORK/in"
hook "$proj" red-fence.sh "$(cat "$WORK/in")"; silent "other subagents are not fenced"
hook_in "$cl" "$proj" red-fence.sh "$(red_input Write "\"file_path\":\"$cl/tests/test_probe.py\"")"; silent "red-breaker may write a test in its clone"
hook_in "$cl" "$proj" red-fence.sh "$(red_input Write "\"file_path\":\"$cl/tests/deep/new/test_probe.py\"")"; silent "and one in a folder of the clone that does not exist yet"
hook_in "$cl" "$proj" red-fence.sh "$(red_input Write "\"file_path\":\"$cl/src/tally/core.py\"")"
expect "red-breaker cannot write product code in its clone" 2 "src/tally/core.py is not under the test paths"
echo FORBIDDEN >> "$cl/src/tally/core.py"
hook_in "$cl" "$proj" edit-checks.sh "$(write_input "$cl/src/tally/core.py")"; silent "edit checks leave a red clone alone: its tests meet them at import"
check "there is no red-lock hook any more, and hooks.json runs none (item 10)" '[ ! -e "$H/red-lock.sh" ] && ! grep -q "red-lock" "$P/hooks/hooks.json"'
hook "$proj" session-start.sh '{"session_id":"s4","source":"startup"}'
expect "session start says a red run is out, that nothing is locked, and how to drop it" 0 "Nothing here is locked"
script "$proj" red-guard.sh abort
expect "abort drops the run" 0 "the red run is dropped"
check "and its clones with it" '[ ! -e "$cl" ] && [ -z "$(cd "$proj" && "$SHELL_UNDER_TEST" "$S/red-guard.sh" clones)" ]'
script "$proj" red-guard.sh verify
expect "abort drops the snapshot, so the dropped run cannot be filed" 1 "no snapshot"
hook "$proj" session-start.sh '{"session_id":"s4","source":"startup"}'
check "with no run out, session start says nothing of one" '! printf "%s" "$out" | grep -q "red run is out"' "$out"
mkdir -p "$proj/.git/serial-build" && lockf=$(cd "$proj" && SB_ROOT=$(pwd) && SB_PLUGIN=$P && . "$S/lib.sh" && sb_red_lock) && echo "held by 0.18.0" > "$lockf"
script "$proj" red-guard.sh snapshot
check "a lock an older version left behind stops nothing and is removed (item 10)" '[ "$code" = 0 ] && [ ! -e "$lockf" ]' "$out"
script "$proj" red-guard.sh abort

# ---------------------------------------------------------------- red-guard
echo "-- red-guard verify: only tracked files of the project, against the commit the run was cut from; nothing voids a run (item 10)"
guard_case() { # guard_case DESCRIPTION EXPECTED COMMAND UNDO   EXPECTED: OK (nothing moved), or a path listed after "moved:"
  want=$2
  script "$proj" red-guard.sh abort
  script "$proj" red-guard.sh snapshot
  eval "$3"
  script "$proj" red-guard.sh verify
  if [ "$2" = OK ]; then
    expect "$1" 0 "so the run attacked the code that is here"
  else
    expect "$1" 0 "moved:"
    check "  and it names $2 after moved:, and nothing else" '[ "$(printf "%s\n" "$out" | sed -n "/^moved:\$/,\$p" | sed 1d)" = "$want" ]' "$out"
  fi
  eval "$4"
}
guard_case "a branch, a worktree and an upstream created in the project during a red run do not void it" OK \
  'git -C "$proj" branch side-work && git -C "$proj" worktree add -q "$WORK/sidewt" side-work && git -C "$proj" config branch.side-work.remote origin && git -C "$proj" config branch.side-work.merge refs/heads/side-work && git -C "$proj" config alias.st status' \
  'git -C "$proj" worktree remove --force "$WORK/sidewt"; git -C "$proj" branch -q -D side-work; git -C "$proj" config --unset alias.st'
guard_case "tool caches and untracked files, ignored or not, do not void it" OK \
  'mkdir -p "$proj/.pytest_cache/v" "$proj/src/tally/__pycache__" "$proj/.ruff_cache" "$proj/.mypy_cache" && echo c > "$proj/.pytest_cache/v/x" && echo c > "$proj/src/tally/__pycache__/core.pyc" && echo c > "$proj/.ruff_cache/x" && echo c > "$proj/.mypy_cache/x" && echo c > "$proj/.coverage" && echo n > "$proj/node_modules/pkg/index.js" && echo v > "$proj/.venv/lib/.cache" && echo SECRET=1 > "$proj/.env" && echo note > "$proj/untracked-note.txt"' \
  'rm -rf "$proj/.pytest_cache" "$proj/src/tally/__pycache__" "$proj/.ruff_cache" "$proj/.mypy_cache" "$proj/.coverage" "$proj/untracked-note.txt" "$proj/.venv/lib/.cache"'
guard_case "nor do the shared .git's exclude rules, hooks and config, which the clone does not share" OK \
  'echo "scratch/" >> "$proj/.git/info/exclude"; printf "#!/bin/sh\nexit 0\n" > "$proj/.git/hooks/post-commit"; git -C "$proj" config core.hooksPath .githooks' \
  'sed "/scratch/d" "$proj/.git/info/exclude" > "$WORK/x" && cp "$WORK/x" "$proj/.git/info/exclude"; rm -f "$proj/.git/hooks/post-commit"; git -C "$proj" config --unset core.hooksPath'
guard_case "a test changed in the project moves nothing: tests are not the code under attack" OK 'echo "assert 0" > "$proj/tests/test_red.py"; echo "exit 0 # touched" > "$proj/tests/check.sh"' 'rm -f "$proj/tests/test_red.py"; git -C "$proj" checkout -q -- tests/check.sh'
guard_case "the owner's permissions file and an agent's worktree move nothing" OK 'echo "{\"permissions\":{\"allow\":[\"Bash(ls)\"]}}" > "$proj/.claude/settings.local.json"; git -C "$proj" worktree add -q --detach "$proj/.claude/worktrees/agent-other" HEAD' 'rm -f "$proj/.claude/settings.local.json"; git -C "$proj" worktree remove --force "$proj/.claude/worktrees/agent-other"'
before_docs=$(git -C "$proj" rev-parse HEAD)
guard_case "a commit that changes only docs/ moves the project's commit and nothing the run attacked" OK 'echo "a note" > "$proj/docs/note-during-red.md"; commit "$proj" "docs during a red run"' ':'
check "  (the commit did move)" '[ "$(git -C "$proj" rev-parse HEAD)" != "$before_docs" ]'
guard_case "product code edited and not committed is named: the run did not attack it as it is now" "src/tally/core.py" 'echo sneaky >> "$proj/src/tally/core.py"' 'git -C "$proj" checkout -q -- .'
guard_case "product code committed during the run is named the same way" "src/tally/core.py" 'echo "moved = 1" >> "$proj/src/tally/core.py"; commit "$proj" "code during a red run"' ':'
guard_case "a non-ASCII path is named plainly" "src/café.py" 'echo planted >> "$proj/src/café.py"' 'git -C "$proj" checkout -q -- .'
guard_case "a tracked file deleted during the run is named" "src/café.py" 'rm "$proj/src/café.py"' 'git -C "$proj" checkout -q -- .'
script "$proj" red-guard.sh abort

# ---------------------------------------------------------------- red-import
echo "-- red-import: only tests come home from the breaker's clone (item 10)"
import_case() { # import_case DESCRIPTION CODE EXPECTED IN-CLONE-COMMANDS
  script "$proj" red-guard.sh abort
  script "$proj" red-guard.sh snapshot
  script "$proj" red-guard.sh clone sim; cl=$out
  (cd "$cl" && eval "$4")
  script "$proj" red-import.sh --remove
  expect "$1" "$2" "$3"
}
import_case "a new test comes home; caches, ignored leftovers and stray untracked files stay behind; the clone is removed" 0 "tests/red_new.sh" \
  'echo "exit 1" > tests/red_new.sh; echo "left by a test run" > .env; mkdir -p tests/__pycache__ .pytest_cache tests/.mypy_cache && echo c > tests/__pycache__/red_new.cpython-312.pyc && echo c > .pytest_cache/x && echo c > tests/.mypy_cache/x && echo c > tests/.coverage && echo s > stray.txt'
check "the imported test is in the project and the clone is gone" '[ -f "$proj/tests/red_new.sh" ] && [ ! -d "$cl" ]'
check "nothing else came with it" '[ "$(cd "$proj" && git status --porcelain --untracked-files=all | sort | tr "\n" " ")" = "?? tests/red_new.sh " ] && [ "$(cat "$proj/.env")" = "SECRET=1" ]' "$(cd "$proj" && git status --porcelain --untracked-files=all)"
check "and no cache or stray file is listed as imported or left" '! printf "%s" "$out" | grep -q -e pycache -e pytest_cache -e mypy_cache -e coverage -e stray.txt' "$out"
script "$proj" red-guard.sh verify
expect "verify after import still finds nothing moved" 0 "so the run attacked the code that is here"
rm -f "$proj/tests/red_new.sh"
import_case "a tracked non-test file the breaker changed in its clone is not imported, and is reported; its test still comes home" 0 "src/tally/core.py changed, and it is not a test" 'echo "exit 1" > tests/red_two.sh; echo planted >> src/tally/core.py'
check "  the report says it was left in the clone, and the import lists only the test" 'printf "%s" "$out" | grep -q "left in the clone" && [ "$(printf "%s\n" "$out" | sed -n "/^imported:\$/,\$p" | sed -n 2p)" = "tests/red_two.sh" ]' "$out"
check "  the project's product code is untouched and the test is home" '! grep -q planted "$proj/src/tally/core.py" && [ -z "$(git -C "$proj" status --porcelain -- src)" ] && [ -f "$proj/tests/red_two.sh" ]'
rm -f "$proj/tests/red_two.sh"
import_case "a test the breaker deleted in its clone is not deleted in the project, and is reported" 0 "tests/check.sh, a test, was deleted" 'rm tests/check.sh'
check "  the project's test is still there" '[ -f "$proj/tests/check.sh" ] && [ -z "$(git -C "$proj" status --porcelain)" ]' "$(git -C "$proj" status --porcelain)"
import_case "a commit in the clone changes nothing: its test comes home, its code does not" 0 "tests/x.sh" 'echo x > tests/x.sh; echo planted >> src/tally/core.py; git add -A; git commit -qm x'
check "  only the committed test came home" '[ -f "$proj/tests/x.sh" ] && ! grep -q planted "$proj/src/tally/core.py" && [ -z "$(git -C "$proj" status --porcelain -- src)" ]'
rm -f "$proj/tests/x.sh"
import_case "an existing test the breaker changed comes home as it wrote it" 0 "tests/check.sh" 'echo "exit 0 # broken fixture" > tests/check.sh'
check "  it replaced the project's copy" 'grep -q "broken fixture" "$proj/tests/check.sh"'
git -C "$proj" checkout -q -- tests/check.sh
script "$proj" red-guard.sh abort; script "$proj" red-guard.sh snapshot; script "$proj" red-guard.sh clone sim; cl=$out
echo "exit 0 # the breaker's" > "$cl/tests/check.sh"; echo "exit 0 # the builder's, since the cut" > "$proj/tests/check.sh"
script "$proj" red-import.sh --remove
expect "a test changed in the project since the cut is not overwritten: the import waits, keeping the clone" 3 "were changed in the project after the run was cut"
check "  nothing was copied and the clone is kept" 'grep -q "the builder" "$proj/tests/check.sh" && [ -d "$cl" ]'
git -C "$proj" checkout -q -- tests/check.sh
script "$proj" red-import.sh "$cl" --remove
expect "once that file is settled the same import goes through, the clone named by its project folder" 0 "tests/check.sh"
git -C "$proj" checkout -q -- tests/check.sh
script "$proj" red-import.sh "$WORK/sidewt-none"
expect "red-import refuses a folder that does not exist" 1 "is not a folder"
script "$proj" red-import.sh "$proj"
expect "and one that is not a clone red-guard.sh cut, such as the project itself" 1 "is not a clone red-guard.sh cut"
script "$proj" red-guard.sh abort
script "$proj" red-import.sh
expect "with no run out there is nothing to import" 1 "no clone was named"

echo "-- salvaging a voided run, and lanes that collide (issues 1, 3)"
script "$proj" red-guard.sh snapshot
script "$proj" red-guard.sh clone sim; cl=$out
echo "exit 1" > "$cl/tests/red_salvage.sh" && echo planted >> "$cl/src/tally/core.py"
script "$proj" red-import.sh --quarantine "$proj/q"
expect "the quarantine folder must be outside the project" 1 "must be outside the project"
script "$proj" red-import.sh --quarantine "$WORK/quarantine" --remove
expect "a voided run's tests are quarantined, not imported" 0 "quarantined, not imported"
check "only the test is salvaged, into the quarantine, and nothing reaches the project" '[ -f "$WORK/quarantine/sim/tests/red_salvage.sh" ] && [ ! -e "$WORK/quarantine/sim/src/tally/core.py" ] && [ ! -e "$proj/tests/red_salvage.sh" ] && [ ! -d "$cl" ]'
script "$proj" red-guard.sh abort
script "$proj" red-guard.sh snapshot
script "$proj" red-guard.sh clone core; cl=$out
script "$proj" red-guard.sh clone web; cl2=$out
check "each lane gets a clone of its own" '[ "$cl" != "$cl2" ] && [ -d "$cl/.git" ] && [ -d "$cl2/.git" ]'
echo "exit 1" > "$cl/tests/red_lane_a.sh"; echo "exit 1" > "$cl2/tests/red_lane_b.sh"
script "$proj" red-import.sh
expect "two lanes' tests come home in one import, every clone of the run found without being named" 0 "tests/red_lane_b.sh"
check "both are in the project" '[ -f "$proj/tests/red_lane_a.sh" ] && [ -f "$proj/tests/red_lane_b.sh" ]'
rm -f "$proj/tests/red_lane_a.sh" "$proj/tests/red_lane_b.sh"
echo "exit 1" > "$cl2/tests/red_lane_a.sh"
script "$proj" red-import.sh --remove
expect "two lanes writing the same test file void the run, copying nothing" 1 "written by two lanes"
check "nothing was copied from the collision, and the clones are kept for the salvage" '[ ! -f "$proj/tests/red_lane_a.sh" ] && [ ! -f "$proj/tests/red_lane_b.sh" ] && [ -d "$cl" ] && [ -d "$cl2" ]'
script "$proj" red-guard.sh abort
rm -f "$proj/.env"

# ---------------------------------------------------------------- red-status
echo "-- red-status: a finding resolves only by fixing the code"
cat > "$proj/tests/red_empty.sh" <<'EOF'
grep -q refuse_empty src/tally/core.py
EOF
blob=$(git -C "$proj" hash-object tests/red_empty.sh)
mkdir -p "$proj/docs/decisions/sources"
echo "# Source: red-breaker output, verbatim" > "$proj/docs/decisions/sources/red-match-one-month-2026-10-02.md"
echo "# Source: red-breaker confirms the re-pinned test" > "$proj/docs/decisions/sources/red-repin-confirm.md"
plan_head() {
  cat <<'EOF'
# match-one-month

Acceptance: Ada runs Tally on last month's files and can say the list is right.

- [x] Parse the statement.
- [ ] Colour the output.

Proof (the commands done will re-run):

    sh tests/check.sh

Tried to break (the red lane attempts at least these):
- an empty statement
- a valid file beside a broken one

Blocking open questions: none
EOF
}
red_section() { # red_section ATTEMPTS FINDINGS SOURCE ATTEMPT-LIST [wrap]
  printf '\n## Red\n\nRed run: 2026-10-02, %s attempts, %s findings. Source: `%s`.\n\n' "$1" "$2" "$3"
  if [ "$2" -gt 0 ]; then
    if [ "${5:-}" = wrap ]; then
      printf -- '- red-empty-statement: an empty statement (e.g. a header-only export) crashes instead of being refused.\n  Test: `tests/red_empty.sh@%s`.\n  Reproduce: `sh tests/red_empty.sh`.\n\n' "$blob"
    else
      printf -- '- red-empty-statement: an empty statement (e.g. a header-only export) crashes instead of being refused. Test: `tests/red_empty.sh@%s`. Reproduce: `sh tests/red_empty.sh`.\n\n' "$blob"
    fi
  fi
  printf '%s' "$4"
}
attempts='Attempts that found nothing:
- a valid file beside a broken one: only the broken one was refused, naming the line
'
status() { script "$proj" red-status.sh; }
status; expect "no plan, no handoff" 1 "no docs/plan.md"
plan_head > "$proj/docs/plan.md"
status; expect "a gate with no red run does not hand off" 1 "no red run recorded"
{ plan_head; red_section 0 0 red-match-one-month-2026-10-02 "$attempts"; } > "$proj/docs/plan.md"
status; expect "\"0 attempts\" is not a red run" 1 "declares no attempts"
{ plan_head; red_section 2 1 red-match-one-month-2026-10-02 ""; } > "$proj/docs/plan.md"
status; expect "a run must list its fruitless attempts" 1 "no \"Attempts that found nothing:\" list"
{ plan_head; red_section 1 0 red-match-one-month-2026-10-02 "$attempts"; } > "$proj/docs/plan.md"
status; expect "a run must cover the plan's Tried to break list" 1 "declares at least the 2 attempts"
{ plan_head; red_section 5 1 red-match-one-month-2026-10-02 "$attempts"; } > "$proj/docs/plan.md"
status; expect "declared attempts must all be listed" 1 "declares 5 attempts but lists only 1"
{ plan_head; red_section 2 1 red-nowhere "$attempts"; } > "$proj/docs/plan.md"
status; expect "the raw output must be filed" 1 "does not exist"
{ plan_head; red_section 2 1 red-match-one-month-2026-10-02 "$attempts" wrap; } > "$proj/docs/plan.md"
status; expect "an uncommitted red record does not count" 1 "counts once committed"
script "$proj" check-canon.sh
expect "the plan with its Red section passes the canon check" 0 "PASS  the active plan"
commit "$proj" "Red: match-one-month, 1 findings"
status; expect "a finding wrapped over three lines is read whole, and is open (review item 12)" 1 "OPEN      red-empty-statement: \`sh tests/red_empty.sh\` still fails"
echo 'refuse_empty = True' >> "$proj/src/tally/core.py"
status; expect "the handoff proceeds once the code is fixed" 0 "1 of 1 red findings resolved"
mv "$proj/tests/red_empty.sh" "$WORK/red_empty.sh"
status; expect "deleting the red test reopens the finding" 1 "is gone"
mv "$WORK/red_empty.sh" "$proj/tests/red_empty.sh"
printf 'exit 0\n' > "$proj/tests/red_empty.sh"
status; expect "weakening the red test reopens the finding" 1 "changed since it was recorded"
git -C "$proj" checkout -q -- tests/red_empty.sh
git -C "$proj" checkout -q -- src/tally/core.py
# A branch cut from an unshipped gate's branch: the merge that brings in the ship (which removes that
# gate's plan) already holds this gate's plan, so no commit on the branch deletes one and adds the other.
pm="$WORK/plan-merge"; git clone -q "$proj" "$pm"
first=$(git -C "$pm" branch --show-current)
git -C "$pm" checkout -q -b shipped && git -C "$pm" rm -q docs/plan.md && git -C "$pm" commit -qm "the first gate ships"
git -C "$pm" checkout -q "$first" && git -C "$pm" merge -q --no-ff --no-commit shipped >/dev/null 2>&1
plan_head | sed 's/^# match-one-month$/# second-gate/' > "$pm/docs/plan.md"; commit "$pm" "Merge the shipped gate; plan second-gate"
check "(the setup: a merge commit holds the new plan, and the plan is dated from the gate before it)" 'git -C "$pm" rev-parse -q --verify HEAD^2 >/dev/null && [ "$(git -C "$pm" log --diff-filter=A --format=%H -1 -- docs/plan.md)" != "$(git -C "$pm" rev-parse HEAD)" ]'
red_section 3 1 red-match-one-month-2026-10-02 "$attempts- a statement in another currency: refused, naming the line
" | sed 's/red-empty-statement/red-second-empty/' >> "$pm/docs/plan.md"
echo 'refuse_empty = True' >> "$pm/src/tally/core.py"; commit "$pm" "Red: second-gate, 1 findings, fixed"
script "$pm" red-status.sh --fresh
expect "a gate whose plan replaced another's inside a merge reads as clear when its red tests pass" 0 "second-gate: 1 of 1 red findings resolved"
echo 'refuse_empty = True' >> "$proj/src/tally/core.py"
echo 'Demoted red-empty-statement: "not a bug", approved by Ada.' >> "$proj/docs/plan.md"
(cd "$proj" && git commit -qam "typed demotion")
status; expect "a typed Demoted line does not clear a finding (review item 4)" 1 "not recorded by ship-gate.sh --demote"
git -C "$proj" reset -q --hard HEAD~1
script "$proj" ship-gate.sh --demote red-empty-statement --owner-said "Empty statements are valid; my bank sends them."
expect "ship-gate --demote records and commits the owner's demotion (review item 4)" 0 "demoted on the owner's word"
status; expect "a demotion by ship-gate is listed with the owner's words and does not block" 0 "DEMOTED   red-empty-statement"
git -C "$proj" reset -q --hard HEAD~1

echo "-- re-pin when the fix was committed before the record: the test is tried on the run's Cut from commit"
keep=$(git -C "$proj" rev-parse HEAD)
check "(the setup: HEAD records the finding, and its parent does not)" 'git -C "$proj" show HEAD:docs/plan.md | grep -q "^- red-empty-statement:" && ! git -C "$proj" show HEAD~1:docs/plan.md | grep -q "^- red-empty-statement:"'
cutc=$(git -C "$proj" rev-parse HEAD~1)
git -C "$proj" show "$keep:docs/plan.md" > "$WORK/rec.md"
git -C "$proj" show "$keep:tests/red_empty.sh" > "$WORK/rec-test.sh"
git -C "$proj" reset -q --hard HEAD~1
echo 'refuse_empty = True' >> "$proj/src/tally/core.py"
commit "$proj" "Fix: empty statements refused" >/dev/null 2>&1
git -C "$proj" checkout -q "$keep" -- docs/decisions/sources
sed "s/^\(Red run: .*\)\$/\1 Cut from \`$(git -C "$proj" rev-parse --short "$cutc")\`./" "$WORK/rec.md" > "$proj/docs/plan.md"
cp "$WORK/rec-test.sh" "$proj/tests/red_empty.sh"
commit "$proj" "Red: match-one-month, 1 findings" >/dev/null 2>&1
printf '# the commit hook formatted this\ngrep -q refuse_empty src/tally/core.py\n' > "$proj/tests/red_empty.sh"
script "$proj" red-repin.sh red-empty-statement --source red-repin-confirm
expect "a fix committed before the record does not deadlock the re-pin: the changed test still fails on the commit the run was cut from" 0 "re-pinned to tests/red_empty.sh@"
check "and the Re-pinned line names that commit" 'grep -q "^Re-pinned red-empty-statement: .*Still fails on $cutc, from before the fix" "$proj/docs/plan.md"' "$(grep '^Re-pinned' "$proj/docs/plan.md")"
git -C "$proj" reset -q --hard "$keep"

echo "-- re-pinning a red test a fix had to change (review item 13)"
printf '# the fix moved the flag\ngrep -q refuse_empty src/tally/core.py\n' > "$proj/tests/red_empty.sh"
echo 'refuse_empty = True' >> "$proj/src/tally/core.py"
status; expect "a test the fix changed is open until re-pinned" 1 "re-pinned with red-repin.sh"
script "$proj" red-repin.sh red-empty-statement
expect "re-pin needs the breaker's confirmation" 1 "usage"
printf 'exit 0\n' > "$WORK/weak.sh"; cp "$proj/tests/red_empty.sh" "$WORK/keep.sh"; cp "$WORK/weak.sh" "$proj/tests/red_empty.sh"
script "$proj" red-repin.sh red-empty-statement --source red-repin-confirm
expect "a test that passes before the fix is not re-pinned" 1 "no longer catches the bug"
cp "$WORK/keep.sh" "$proj/tests/red_empty.sh"
script "$proj" red-repin.sh red-empty-statement --source red-repin-confirm
expect "a test that still fails before the fix is re-pinned and committed" 0 "re-pinned to tests/red_empty.sh@"
status; expect "the re-pinned finding resolves once the code is fixed" 0 "1 of 1 red findings resolved"
check "the re-pin left no temporary worktree" '[ "$(git -C "$proj" worktree list | wc -l | tr -d " ")" = 1 ]' "$(git -C "$proj" worktree list)"
git -C "$proj" reset -q --hard HEAD~1
echo 'Re-pinned red-empty-statement: Test: `tests/red_empty.sh@0000`. typed.' >> "$proj/docs/plan.md"
(cd "$proj" && git commit -qam "typed re-pin")
status; expect "a typed Re-pinned line does not count (review item 13)" 1 "not recorded by red-repin.sh"
git -C "$proj" reset -q --hard HEAD~1

# ---------------------------------------------------------------- ship-gate
echo "-- ship-gate: done is written by code"
ship() { script "$proj" ship-gate.sh "$@"; }
ship match-one-month
expect "ship-gate needs the owner's words" 1 "usage"
ship other-gate --accepted "fine"
expect "ship-gate refuses a gate that is not the active plan" 1 "not other-gate"
ship match-one-month --accepted "It found my two missing transactions."
expect "ship-gate refuses while a red finding is open" 1 "does not ship while the red lane"
check "a refused ship writes nothing" '[ -f "$proj/docs/plan.md" ] && ! grep -q "^## match-one-month" "$proj/docs/done.md"'
echo 'refuse_empty = True' >> "$proj/src/tally/core.py"
printf 'exit 1\n' > "$proj/tests/check.sh"
ship match-one-month --accepted "It found my two missing transactions."
expect "ship-gate refuses when a proof fails now" 1 "a proof fails now"
printf 'exit 0\n' > "$proj/tests/check.sh"
# A gate whose text holds a fenced "# comment" and a prose "Later," line (review item 8).
awk '{ print } /^Builds: The `tally` command/ { print ""; print "```"; print "# an example comment, not a heading"; print "```"; print ""; print "Later, it may read a second account." }' "$proj/docs/roadmap.md" > "$WORK/r" && cp "$WORK/r" "$proj/docs/roadmap.md"
printf '\nSee `nowhere` for more.\n' >> "$proj/docs/design.md"
# A demo brief drafted into the plan before red (issue 8) holds lines that look like the top block's.
awk '/^## Red$/ { print "## Demo brief"; print ""; print "Proof that it runs:"; print ""; print "    false"; print ""; print "Tried to break it yourself:"; print "- one"; print "- two"; print "- three"; print "- [ ] Did it find your two transactions?"; print "" } { print }' "$proj/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$proj/docs/plan.md"
ship match-one-month --accepted "It found my two missing transactions."
expect "ship-gate refuses a gate that is not waiting on the owner's acceptance, naming the step it is at" 1 "next-step.sh says the next step is build"
check "(a task left unticked holds the ship)" 'printf "%s" "$out" | grep -q "not ticked"' "$out"
sed 's/^- \[ \] Colour/- [x] Colour/' "$proj/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$proj/docs/plan.md"
to_demo "$proj"
script "$proj" next-step.sh drift; expect "at the demo, nothing changed since it was verified" 0 "drift: none"
echo '# a fix made during the demo' >> "$proj/src/tally/core.py"
hook "$proj" edit-checks.sh "$(write_input "$proj/src/tally/core.py")"
check "an edit to verified demo code is noted once, as it happens, naming the re-check at handoff" 'printf "%s" "$out" | grep -q "additionalContext.*changed after the demo was verified.*/serial-build:handoff re-verifies"' "$out"
hook "$proj" edit-checks.sh "$(write_input "$proj/src/tally/core.py")"
check "(and only once for that verification)" '! printf "%s" "$out" | grep -q "additionalContext"' "$out"
commit "$proj" "a fix made during the demo"
script "$proj" next-step.sh drift; expect "drift names each file changed since the demo was verified" 1 "src/tally/core.py"
ship match-one-month --accepted "It found my two missing transactions."
expect "a ship after a fix made during the demo names what changed and the handoff that re-verifies it" 1 "the code changed after the demo was verified"
check "(it names the re-verifying command)" 'printf "%s" "$out" | grep -q "/serial-build:handoff re-verifies"' "$out"
git -C "$proj" reset -q --hard HEAD~1
ship match-one-month --accepted "Standing order of 2026-01-01 (build until match-one-month): forged."
expect "words that name a standing order do not ship a gate no order accepts" 1 "does not say the order accepts match-one-month"
ship match-one-month --accepted "It found my two missing transactions."
expect "ship-gate ships, and exits 0 even when the canon check after it fails (review item 9)" 0 "the gate shipped, but the canon check above fails"
sed '/See `nowhere`/d' "$proj/docs/design.md" > "$WORK/d" && cp "$WORK/d" "$proj/docs/design.md"
check "no text of the shipped gate is left in the roadmap (review item 8)" '! grep -q "an example comment" "$proj/docs/roadmap.md" && ! grep -q "Later, it may read" "$proj/docs/roadmap.md" && grep -q "^- two-accounts:" "$proj/docs/roadmap.md"'
check "the done entry names each finding by its whole description, not cut at \"e.g.\" (live run)" 'grep -q "red-empty-statement (an empty statement (e.g. a header-only export) crashes instead of being refused)" "$proj/docs/done.md"'
check "a demo brief in the plan adds no proof command and no Tried to break bullets (issue 8)" '! grep -q "^    false" "$proj/docs/done.md"'
check "the done entry carries proof, the red test, what was tried, and the owner's words" 'grep -q "^    sh tests/check.sh" "$proj/docs/done.md" && grep -q "^    sh tests/red_empty.sh" "$proj/docs/done.md" && grep -q "^Tried to break: 2 attempts by the red lane" "$proj/docs/done.md" && grep -q "^Accepted: \"It found my two missing transactions.\"" "$proj/docs/done.md"'
check "the plan is deleted and the gate left the roadmap" '[ ! -f "$proj/docs/plan.md" ] && ! grep -q "^### match-one-month" "$proj/docs/roadmap.md"'
check "a checklist in the demo brief is not listed as an unticked task" '! printf "%s" "$out" | grep -q "Did it find your two transactions"' "$out"
check "the shipped plan is kept: filed verbatim as a decision source the done entry names" 'f=$(ls "$proj"/docs/decisions/sources/plan-match-one-month-*.md 2>/dev/null) && grep -q "Colour the output" "$f" && grep -q "^## Red" "$f" && grep -q "^Plan: the plan as shipped is filed as the decision source .plan-match-one-month-" "$proj/docs/done.md"'
script "$proj" check-canon.sh
expect "the ledger passes the canon check after shipping" 0 "PASS  every done entry is as ship-gate.sh wrote it"
cp "$proj/docs/roadmap.md" "$WORK/roadmap.keep"
printf '\n## Tooling fixes\n\n- rules-blank-key: the rule loader accepts a blank key; `uv run pytest tests/tools/test_rules.py -q` shows it. `Source: red-x`\n' >> "$proj/docs/roadmap.md"
script "$proj" check-canon.sh
expect "a roadmap ending in a Tooling fixes section, as intake writes it, passes the canon check (issue 26)" 0 "PASS  every roadmap gate has"
cp "$WORK/roadmap.keep" "$proj/docs/roadmap.md"
sed 's/^Accepted: .*/Accepted: "Perfect in every way."/' "$proj/docs/done.md" > "$WORK/d" && cp "$proj/docs/done.md" "$WORK/done.keep" && cp "$WORK/d" "$proj/docs/done.md"
script "$proj" check-canon.sh
expect "a done entry changed by hand is reported (review item 10)" 1 "entry match-one-month changed after ship-gate.sh wrote it"
cp "$WORK/done.keep" "$proj/docs/done.md"
echo "-- ship-gate --retire-proof: a proof leaves done only for a recorded reason (issue 7)"
# The handoff commits what a ship wrote; here that is the shipped plan's decision source.
(cd "$proj" && git add -- docs/decisions/sources/plan-match-one-month-*.md && git commit -qm "Handoff: match-one-month shipped" -- docs/decisions/sources)

echo "-- gate-items.sh on the shipped project: a tracker keeps a shipped gate under its stage"
check "the done entry names the stage the gate shipped from, inside its checksum" 'grep -q "^Stage: " "$proj/docs/done.md"'
script "$proj" gate-items.sh
expect "gate-items lists the shipped gate" 0 '"key":"gate:match-one-month"'
gi_line() { printf '%s\n' "$out" | grep "\"key\":\"$1\""; }
check "the shipped gate is closed, keeps its stage as parent, and links the plan as shipped" 'gi_line gate:match-one-month | grep -q "\"state\":\"shipped\",\"parent\":\"stage:" && gi_line gate:match-one-month | grep -q "\"label\":\"Plan as shipped\",\"path\":\"docs/decisions/sources/plan-match-one-month-" && gi_line gate:match-one-month | grep -q "\"acceptance\":\"It found my two missing transactions.\""'
check "a one-line Later gate is planned, under its stage" 'gi_line gate:two-accounts | grep -q "\"state\":\"planned\",\"parent\":\"stage:"'
fa="$WORK/fa"; rm -rf "$fa"; cp -R "$proj" "$fa"
awk '{ print } /^- two-accounts: / { print "  Filed as: PROVE-58" }' "$fa/docs/roadmap.md" > "$WORK/r" && cp "$WORK/r" "$fa/docs/roadmap.md"
out=$(sh "$S/gate-items.sh" "$fa" 2>&1)
check "a Later gate's indented Filed as: line reaches its item's body at column 0, where the mirrors read it, and leaves its title alone" 'gi_line gate:two-accounts | grep -q "\\\\n\\\\nFiled as: PROVE-58\"" && ! gi_line gate:two-accounts | grep -q "\"title\":\"[^\"]*PROVE"' "$(gi_line gate:two-accounts)"
script "$proj" gate-items.sh
check "the done entry records what the gate built and who accepted it, inside its checksum" 'grep -q "^Summary: " "$proj/docs/done.md" && grep -q "^Accepted by: " "$proj/docs/done.md"' "$(cat "$proj/docs/done.md")"
check "a shipped gate is titled with its summary and carries who accepted it and when" 'gi_line gate:match-one-month | grep -q "\"title\":\"match-one-month: " && gi_line gate:match-one-month | grep -q "\"accepted_by\":\"[^\"]" && gi_line gate:match-one-month | grep -q "\"accepted_on\":\"[0-9]\{4\}-[0-9][0-9]-[0-9][0-9]\""' "$(gi_line gate:match-one-month | cut -c 1-400)"

bad_json=$(printf '%s\n' "$out" | while IFS= read -r l; do printf '%s' "$l" | LC_ALL=C awk -f "$S/json.awk" >/dev/null 2>&1 || printf '%s\n' "$l"; done)
check "every line is one valid JSON document" '[ -z "$bad_json" ]' "$bad_json"
echo "-- release-check.sh: the release is the newest fully accepted commit, never a gate in flight"
rel="$WORK/rel"; rm -rf "$rel"; cp -R "$proj" "$rel"
(cd "$rel" && git add -A && git commit -qm "everything shipped")
shipc=$(git -C "$rel" rev-parse HEAD)
script "$rel" release-check.sh none
expect "with every shipped gate accepted, it proposes the commit, a first version and the notes" 0 "commit: $shipc"
check "the version and the notes: summary, date, who accepted it, their words" 'printf "%s" "$out" | grep -q "^version: v0.1.0$" && printf "%s" "$out" | grep -q "^## match-one-month: " && printf "%s" "$out" | grep -q "^Shipped [0-9-]*, accepted by .*: \"It found my two missing transactions.\"$"' "$out"
printf '# next-gate\n\n- [ ] a task\n' > "$rel/docs/plan.md"; (cd "$rel" && git add -A && git commit -qm "Plan: next-gate")
echo 'half = 1' > "$rel/src/half.py"; (cd "$rel" && git add -A && git commit -qm "next-gate, half built")
script "$rel" release-check.sh none
expect "with a gate in flight on main, it proposes the last commit before that gate, not the tip" 0 "commit: $shipc"
script "$rel" release-check.sh none --commit
check "--commit prints only that commit" '[ "$out" = "$shipc" ]' "$out"
script "$rel" release-check.sh none --at HEAD
expect "a tag on a commit with a gate in flight is refused, so the release workflow never promotes it" 1 "has the gate next-gate in flight"
script "$rel" release-check.sh none --at "$shipc"
check "--at a fully accepted commit prints only the notes, ready to be the release body" '[ "$code" = 0 ] && [ "$(printf "%s\n" "$out" | head -n 1 | cut -c 1-20)" = "## match-one-month: " ]' "$code $out"
script "$rel" release-check.sh none --at no-such-ref
expect "an unknown commit is a usage error" 2 "no commit or tag named no-such-ref"
(cd "$rel" && git tag v1.2.3 "$shipc~1")
script "$rel" release-check.sh v1.2.3
check "a new gate since v1.2.3 raises the minor number" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "^version: v1.3.0$"' "$code $out"
cfg_keep=; [ -f "$rel/.claude/serial-build.json" ] && cfg_keep=$(cat "$rel/.claude/serial-build.json")
mkdir -p "$rel/.claude" && printf '{"version":1,\n "release": {"tag_prefix": "web-"}}\n' > "$rel/.claude/serial-build.json"
(cd "$rel" && git tag web-v2.0.0 "$shipc~1")
script "$rel" release-check.sh web-v2.0.0
check "with release.tag_prefix set, the next version keeps the prefix, so a monorepo's project counts its own versions" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "^version: web-v2.1.0$"' "$code $out"
(cd "$rel" && git tag web-v2.1.0 "$shipc" && git tag v7.0.0 "$shipc")
script "$rel" gate-items.sh --releases
check "and the items mirrored to the tracker list only that project's release tags, not another project's plain v* tag on the same commit" 'printf "%s" "$out" | grep -q "\"key\":\"release:web-v2.1.0\"" && ! printf "%s" "$out" | grep -q "\"key\":\"release:v7.0.0\""' "$out"
(cd "$rel" && git tag -d web-v2.0.0 web-v2.1.0 v7.0.0 >/dev/null)
if [ -n "$cfg_keep" ]; then printf '%s\n' "$cfg_keep" > "$rel/.claude/serial-build.json"; else rm -f "$rel/.claude/serial-build.json"; fi
(cd "$rel" && git tag v1.3.0 "$shipc")
script "$rel" release-check.sh v1.3.0
expect "with no gate shipped since the last release, there is nothing to release" 3 "nothing to release"
script "$rel" release-check.sh no-such-tag
expect "an unknown tag is a usage error" 2 "no tag named no-such-tag"
script "$rel" release-check.sh
expect "no tag at all is a usage error" 2 "usage"
(cd "$rel" && git checkout -q "$shipc" 2>/dev/null && sed 's/^Accepted: .*/Accepted: "Perfect."/' docs/done.md > d.tmp && mv d.tmp docs/done.md && git commit -qam "an edit by hand")
script "$rel" release-check.sh v1.2.3
expect "a done entry edited by hand refuses the release, naming it" 1 "match-one-month's done entry changed after ship-gate.sh wrote it"
echo "-- the release lifecycle: where each gate is, by release, staging or production"
lc="$WORK/lc"; rm -rf "$lc"; cp -R "$proj" "$lc"
(cd "$lc" && git add -A && git commit -qm "everything shipped" && git branch -f production HEAD && git tag v0.1.0 HEAD)
script "$lc" gate-items.sh --production production
check "without --releases no release item is printed, so a mirror that does not know the kind never meets one" '! printf "%s" "$out" | grep -q "\"kind\":\"release\""'
script "$lc" gate-items.sh --production production --releases
lc_line() { printf '%s\n' "$out" | grep "\"key\":\"$1\""; }
check "a shipped gate production holds says production, and the release that carries it" 'lc_line gate:match-one-month | grep -q "\"release\":\"v0.1.0\",\"where\":\"production\""' "$(lc_line gate:match-one-month | cut -c 1-300)"
check "each release is an item listing its gates and where it is" 'lc_line release:v0.1.0 | grep -q "\"kind\":\"release\"" && lc_line release:v0.1.0 | grep -q "\"where\":\"production\",\"gates\":\[\"gate:match-one-month\"\]"' "$(lc_line release:v0.1.0)"
(cd "$lc" && git branch -f production HEAD~1)
script "$lc" gate-items.sh --releases --production production
check "with production behind the release, the gate and the release are on staging" 'lc_line gate:match-one-month | grep -q "\"where\":\"staging\"" && lc_line release:v0.1.0 | grep -q "\"where\":\"staging\""'
script "$lc" gate-items.sh
check "with no production ref, where is null, not guessed" 'lc_line gate:match-one-month | grep -q "\"release\":\"v0.1.0\",\"where\":null"'
script "$lc" gate-items.sh --production no-such-ref
expect "an unknown production ref is refused, not read as staging" 1 "no ref named no-such-ref"
printf '# two-accounts\n\nAcceptance: x.\n\n- [ ] a task\n' > "$lc/docs/plan.md"
script "$lc" gate-items.sh
check "the active gate's step: being built" 'lc_line gate:two-accounts | grep -q "\"state\":\"active\"" && lc_line gate:two-accounts | grep -q "\"step\":\"building\""' "$(lc_line gate:two-accounts | cut -c 1-300)"
printf '\n## Red\n\nRed run: 2026-10-02, 0 findings.\n' >> "$lc/docs/plan.md"
script "$lc" gate-items.sh
check "the active gate's step: the red lane" 'lc_line gate:two-accounts | grep -q "\"step\":\"red\""'
printf '\n## Demo brief\n\nRefreshed: red clear at 0000000.\n' >> "$lc/docs/plan.md"
script "$lc" gate-items.sh
check "the active gate's step: its demo" 'lc_line gate:two-accounts | grep -q "\"step\":\"demo\""'
(cd "$lc" && python3 -I -c 'import json; p=".claude/serial-build.json"; d=json.load(open(p)); d["release"]={"production":"production"}; open(p,"w").write(json.dumps(d))')
script "$lc" status.sh
check "status puts the shipped gate on staging with why, the active gate in flight with its step, and the release" 'printf "%s" "$out" | grep -q "^  - match-one-month: .*: in v0.1.0, tagged and not yet promoted to production$" && printf "%s" "$out" | grep -q "^  - two-accounts.*: in its demo$" && printf "%s" "$out" | grep -q "^  - v0.1.0: tagged, not yet in production$"' "$out"
(cd "$lc" && git branch -f production v0.1.0)
script "$lc" status.sh
check "once production holds it, status lists it in production with its release" 'printf "%s" "$out" | sed -n "/^In production:/,/^$/p" | grep -q "match-one-month.*(v0.1.0)$"' "$out"
check "while production runs no commit with a gate in flight, status says nothing is live early" '! printf "%s" "$out" | grep -q "live before it is accepted"' "$out"
(cd "$lc" && git add docs/plan.md && git commit -qm "two-accounts in flight" && git branch -f production HEAD)
script "$lc" status.sh
check "where production runs a commit with a gate in flight (it deploys from main), status says that gate's work is live before acceptance" 'printf "%s" "$out" | grep -q "^  Production (production) runs a commit with two-accounts in flight: its merged work is live before it is accepted.$"' "$out"
(cd "$lc" && python3 -I -c 'import json; p=".claude/serial-build.json"; d=json.load(open(p)); d["release"]={"promote":"true"}; open(p,"w").write(json.dumps(d))')
script "$lc" check-config.sh
expect "a promote command with no production ref is an error, since nothing could say where a release is" 1 "without \"release.production\""

script "$proj" release-check.sh --install
check "--install copies the release check into the project, where a release workflow without the plugin can run it" '[ "$code" = 0 ] && cmp -s "$S/release-check.sh" "$proj/scripts/serial-build/release-check.sh"'
rm -rf "$proj/scripts/serial-build"
retire() { ship --retire-proof match-one-month "$1" --decision red-weekly --owner-said "Run it weekly instead."; }
retire "sh tests/red_empty.sh"
expect "retiring a proof needs a decision record" 1 "no decision record"
printf 'Date: 2026-10-24\n\n## Decided\n\n- The empty-statement check runs weekly.\n\n## Rejected\n\n- Every handoff.\n\n## Reopens if\n\n- It regresses.\n' > "$proj/docs/decisions/2026-10-24-red-weekly.md"
retire "sh tests/red_empty.sh"
expect "the record must be committed" 1 "is not committed"
rec_commit() { git -C "$proj" add -- docs/decisions/2026-10-24-red-weekly.md && git -C "$proj" commit -qm "$1" -- docs/decisions/2026-10-24-red-weekly.md; }
rec_commit "Intake: red-weekly"
ship --retire-proof match-one-month "sh tests/red_empty.sh" --decision red-weekly
expect "retiring a proof needs the owner's words" 1 "usage"
retire "sh tests/nope.sh"
expect "only a command in the entry's Proof block can be retired" 1 "has no command"
retire "sh tests/red_empty.sh"
expect "a red test's command is retired only where the record names the test" 1 "does not name it"
printf -- '- tests/red_empty.sh runs in the weekly job.\n' >> "$proj/docs/decisions/2026-10-24-red-weekly.md"
rec_commit "Intake: red-weekly names its test"
cp "$proj/src/tally/core.py" "$WORK/core.keep"
sed 's/^refuse_empty = True$//' "$WORK/core.keep" > "$proj/src/tally/core.py"
retire "sh tests/red_empty.sh"
expect "a failing proof is never retired; it regresses" 1 "fails now"
cp "$WORK/core.keep" "$proj/src/tally/core.py"
[ -f "$proj/docs/plan.md" ] && cp "$proj/docs/plan.md" "$WORK/plan.keep"
printf '# next\n\nAcceptance: x.\n\nProof:\n\n    sh tests/check.sh\n    sh tests/red_empty.sh tests/check.sh\n\nTried to break (the red lane attempts at least these):\n- y\n' > "$proj/docs/plan.md"
retire "sh tests/red_empty.sh"
expect "a proof is retired" 0 "is retired from match-one-month"
check "and it warns that the active plan still runs the retired test, naming the line (issue 25)" 'printf "%s" "$out" | grep -q "the active plan.s Proof block still runs tests/red_empty.sh" && printf "%s" "$out" | grep -q "^    sh tests/red_empty.sh tests/check.sh$" && ! printf "%s" "$out" | grep -q "still runs tests/check.sh"' "$out"
if [ -f "$WORK/plan.keep" ]; then mv "$WORK/plan.keep" "$proj/docs/plan.md"; else rm -f "$proj/docs/plan.md"; fi
check "the command left the Proof block, a Retired line cites the record and the owner, the old entry is filed, all committed" '! grep -q "^    sh tests/red_empty.sh" "$proj/docs/done.md" && grep -q "^    sh tests/check.sh" "$proj/docs/done.md" && grep -q "^Retired: \`sh tests/red_empty.sh\` from the proof. See \`red-weekly\`. The owner said: \"Run it weekly instead.\"" "$proj/docs/done.md" && grep -q "sh tests/red_empty.sh" "$proj"/docs/decisions/sources/retired-match-one-month-*.md && [ "$(git -C "$proj" log -1 --format=%s)" = "serial-build: retire proof match-one-month" ] && [ -z "$(git -C "$proj" status --porcelain -- docs/done.md docs/decisions/sources)" ]'
script "$proj" check-canon.sh
expect "the rewritten entry carries a valid checksum" 0 "PASS  every done entry is as ship-gate.sh wrote it"
retire "sh tests/check.sh"
expect "a gate's last proof cannot be retired" 1 "is the last proof"
cp "$proj/docs/done.md" "$WORK/done.retired"
sed 's/^Accepted: .*/Accepted: "edited"/' "$WORK/done.retired" > "$proj/docs/done.md"
retire "sh tests/check.sh"
expect "nothing is retired from an entry changed by hand" 1 "not as ship-gate.sh wrote it"
git -C "$proj" reset -q HEAD~3
cp "$WORK/done.keep" "$proj/docs/done.md"
rm -f "$proj/docs/decisions/2026-10-24-red-weekly.md" "$proj"/docs/decisions/sources/retired-match-one-month-*.md
hook "$proj" session-start.sh '{"session_id":"s3"}'
expect "with no written-out gate left, session start names the next one-line gate" 0 "next one-line gate is two-accounts"
commit "$proj" "Handoff: match-one-month shipped"

echo "-- a red slug reused by the next gate (review item 5)"
{ printf '# two-accounts\n\nAcceptance: Ada reconciles two accounts in one run.\n\nProof:\n\n    sh tests/check.sh\n\nTried to break (the red lane attempts at least these):\n- an empty statement\n'
  printf '\n## Red\n\nRed run: 2026-10-05, 1 attempts, 1 findings. Source: `red-match-one-month-2026-10-02`.\n\n'
  printf -- '- red-empty-statement: the second account'"'"'s empty statement is dropped silently. Test: `tests/red_empty.sh@%s`. Reproduce: `sh tests/red_empty.sh`.\n\nAttempts that found nothing:\n- none\n' "$(git -C "$proj" hash-object tests/red_empty.sh)"; } > "$proj/docs/plan.md"
commit "$proj" "Red: two-accounts, 1 findings"
status; expect "the reused slug is judged on this plan's own record" 0 "1 of 1 red findings resolved"

echo "-- red-file: one call from the agents' output to a drafted Red run (issue 2)"
rf="$WORK/rf"
cp -R "$proj" "$rf"
today=$SB_TODAY
git -C "$rf" rm -q docs/plan.md && git -C "$rf" commit -qm "Handoff: two-accounts shipped"
printf '# rf-gate\n\nAcceptance: Ada can say it refuses an empty statement.\n\nProof:\n\n    sh tests/check.sh\n\nTried to break (the red lane attempts at least these):\n- an empty statement\n- a broken neighbour\n' > "$rf/docs/plan.md"
commit "$rf" "Plan: rf-gate"
script "$rf" red-guard.sh snapshot
cut_clone "$rf" t3 wt3
printf 'grep -q fixed_one src/tally/core.py\n' > "$wt3/tests/red_rf_a.sh"
printf 'grep -q fixed_two src/tally/core.py\n' > "$wt3/tests/red_rf_c.sh"
printf 'exit 0\n' > "$wt3/tests/red_rf_b.sh"
cat > "$WORK/agent1.md" <<'EOF'
## Findings
- red-empty-statement: an empty statement crashes instead of being refused.
  Test: tests/red_rf_a.sh. Reproduce: `sh tests/red_rf_a.sh`.
  Seen: exit 1.
- red-rf-neighbour: a broken neighbour drops the valid file.
  Test: `tests/red_rf_c.sh`. Reproduce: `sh tests/red_rf_c.sh`.
  Seen: exit 1.
- red-rf-mirage: the header row is counted.
  Test: tests/red_rf_b.sh. Reproduce: `sh tests/red_rf_b.sh`.
  Seen: exit 1.

## Attempts that found nothing
- a file with only a header: refused, naming the missing rows.

## Files written
- tests/red_rf_a.sh
EOF
script "$rf" red-file.sh --output "$WORK/agent1.md" --cost "26 min, 1.4M tokens"
expect "red-file verifies, imports, files the output, and drafts the run, naming the commit it is a verdict on" 0 "Red run: $today, 4 attempts, 2 findings. Source: \`red-rf-gate-$today\`. Cut from \`$(git -C "$rf" rev-parse --short HEAD)\`. Elsewhere due. Cost: 26 min, 1.4M tokens."
check "each kept finding carries its test's blob hash" 'grep -q "^- red-empty-statement: an empty statement crashes instead of being refused. Test: \`tests/red_rf_a.sh@$(git -C "$rf" hash-object tests/red_rf_a.sh)\`. Reproduce: \`sh tests/red_rf_a.sh\`." "$rf/docs/plan.md"' "$(cat "$rf/docs/plan.md")"
check "a finding whose command passes when re-run is recorded as a fruitless attempt" 'grep -q "^- the header row is counted: re-run by red-file.sh, \`sh tests/red_rf_b.sh\` passed, so it is not a finding" "$rf/docs/plan.md"'
check "the raw output is filed verbatim, the clone is gone, and the run is no longer out" '[ -f "$rf/docs/decisions/sources/red-rf-gate-$today.md" ] && grep -q "red-rf-mirage" "$rf/docs/decisions/sources/red-rf-gate-$today.md" && [ ! -d "$wt3" ] && [ -z "$(git -C "$rf" branch --list "worktree-agent-*")" ] && [ "$(git -C "$rf" worktree list | wc -l | tr -d " ")" = 1 ]'
script "$rf" red-guard.sh verify
expect "  (a filed run leaves no snapshot behind)" 1 "no snapshot"
rm -f "$rf/tests/red_rf_b.sh"
commit "$rf" "Red: rf-gate, 2 findings"
script "$rf" red-status.sh
expect "the drafted record is credible, and its findings open" 1 "2 of 2 red findings are open"
script "$rf" red-status.sh
expect "asking again on the same tree answers from memory" 1 "not re-run"
script "$rf" red-status.sh --fresh
case "$out" in *"not re-run"*) no "--fresh re-runs" "$out" ;; *) ok "--fresh re-runs" ;; esac

echo "-- the listed attacks are numbered, and a run is held to the ones it owes (0.25.0)"
rt="$WORK/rt"; cp -R "$rf" "$rt"; git -C "$rt" reset -q --hard
printf '# rt-gate\n\nAcceptance: Ada can say it refuses an empty statement.\n\nProof:\n\n    sh tests/check.sh\n\nTried to break (the red lane attempts at least these):\n- an empty statement\n- a broken neighbour\n- a huge file\n' > "$rt/docs/plan.md"
commit "$rt" "Plan: rt-gate"
script "$rt" red-guard.sh snapshot
script "$rt" red-brief.sh --out "$WORK/rtb"
check "the brief numbers each listed attack and says the report must name each" 'grep -q "^- \[T1\] an empty statement$" "$WORK/rtb/brief.md" && grep -q "^- \[T3\] a huge file$" "$WORK/rtb/brief.md" && grep -q "The plan lists 3 attacks, numbered T1 to T3" "$WORK/rtb/brief.md"' "$(sed -n "/Your minimum/,/## /p" "$WORK/rtb/brief.md")"
check "and the report form shows where the number goes" 'grep -q "^- \[T<n>\] <attack>: <what you ran>" "$WORK/rtb/brief.md"'
printf '## Findings\nFindings: none\n\n## Attempts that found nothing\n- [T1] an empty statement: ran it, refused.\n- [T2, T3] a broken neighbour and a huge file: both refused.\n- an extra: past the list, nothing.\n' > "$WORK/rt-ok.md"
printf '## Findings\nFindings: none\n\n## Attempts that found nothing\n- [T1] an empty statement: ran it, refused.\n- an empty file, a header only, a BOM: all refused.\n- a fourth thing: nothing.\n- a fifth thing: nothing.\n' > "$WORK/rt-short.md"
script "$rt" red-file.sh --output "$WORK/rt-short.md"
expect "a report that names no attempt for an owed listed attack is refused, however many lines it has" 1 "names no finding or attempt for 2 of the 3 attacks"
check "it names each missing attack with its text, says to ask the same agent, and recorded nothing" 'printf "%s" "$out" | grep -q "\[T2\] a broken neighbour" && printf "%s" "$out" | grep -q "\[T3\] a huge file" && printf "%s" "$out" | grep -q "which is still there" && ! grep -q "^## Red" "$rt/docs/plan.md"' "$out"
script "$rt" red-file.sh --output "$WORK/rt-ok.md"
expect "a report that names every one, one line for two included, is filed" 0 "Red run: $today, 3 attempts, 0 findings"
script "$rt" red-status.sh --record
check "the record is counted by attack" '[ "$code" = 0 ]' "$out"
git -C "$rt" add -A >/dev/null; commit "$rt" "Red: rt-gate"
# A second plan state: the attack list grows, so the record leaves one uncovered.
sed 's/^- a huge file$/- a huge file\n- a locked file/' "$rt/docs/plan.md" | awk '{ gsub(/\\n/, "\n"); print }' > "$WORK/rtp" && cp "$WORK/rtp" "$rt/docs/plan.md"; commit "$rt" "Plan: one more attack"
script "$rt" red-status.sh --fresh
expect "a record that names no attempt for a listed attack is not credible, and says which and what to run" 1 "1 of the 4 attacks on the plan's Tried to break list are named by no finding or attempt ([T<n>]) of the last run, with a partial run before it and top-up runs after: T4; a top-up run"
script "$rt" red-status.sh --uncovered
check "--uncovered prints the attacks left, for the brief" '[ "$out" = "$(printf "4\ta locked file")" ]' "$out"
script "$rt" next-step.sh
check "the driver's step says which attacks are left and runs a top-up" 'printf "%s" "$out" | grep -q "^why: the gate is built, and the red record leaves listed attacks unattempted: 1 of the 4 attacks" && printf "%s" "$out" | grep -qx "run: /serial-build:red --top-up"' "$out"
script "$rt" red-guard.sh snapshot
script "$rt" red-brief.sh --out "$WORK/rtt" --top-up
check "a top-up brief lists only the attacks left" 'grep -q "^- \[T4\] a locked file$" "$WORK/rtt/brief.md" && ! grep -q "^- \[T1\]" "$WORK/rtt/brief.md" && grep -q "A top-up run" "$WORK/rtt/brief.md"' "$(cat "$WORK/rtt/brief.md" | head -60)"
printf '## Findings\nFindings: none\n\n## Attempts that found nothing\n- [T1] again: nothing.\n' > "$WORK/rt-t1.md"
script "$rt" red-file.sh --output "$WORK/rt-t1.md" --top-up
expect "a top-up report is held to the attacks left, not the ones done" 1 "for 1 of the 1 attacks this run owes"
printf '## Findings\nFindings: none\n\n## Attempts that found nothing\n- [T4] a locked file: refused.\n' > "$WORK/rt-t4.md"
script "$rt" red-file.sh --output "$WORK/rt-t4.md" --top-up
expect "and filed once it names them, marked as a top-up" 0 "Top-up run."
git -C "$rt" add -A >/dev/null; commit "$rt" "Red: rt-gate, top-up"
script "$rt" red-status.sh --fresh
expect "the top-up counts with the run before it, and the record is clear" 0 "credible red run(s), no findings"
script "$rt" red-guard.sh snapshot
script "$rt" red-brief.sh --out "$WORK/rtt2" --top-up
expect "with nothing left, a top-up brief is refused" 1 "a top-up run has nothing to attempt"
script "$rt" red-guard.sh abort

echo "-- red-pack: a generated context pack per lane (issue 3)"
mkdir -p "$rf/tests" && printf 'import pytest\n\n@pytest.fixture\ndef statement():\n    return []\n\ndef helper_x():\n    pass\n' > "$rf/tests/conftest.py"
mkdir -p "$rf/src/web" && echo 'route = 1' > "$rf/src/web/routes.py" && echo 'parse = 1' >> "$rf/src/tally/core.py"
commit "$rf" "build more"
sed 's|"red": { "test_paths": \["tests/\*\*"\] }|"red": { "test_paths": ["tests/**"], "test_command": "sh {file}", "lanes": [ { "name": "core", "focus": "the parser and its inputs", "paths": ["src/tally/**"] }, { "name": "web", "focus": "the routes" } ] }|' "$rf/.claude/serial-build.json" > "$WORK/cfg" && cp "$WORK/cfg" "$rf/.claude/serial-build.json"
script "$rf" check-config.sh
expect "check-config lists each lane, the first taking the timing attacks" 0 "red lane core: the parser and its inputs; also every subprocess and timing attack"
script "$rf" red-pack.sh core
expect "the pack names the gate, the lane, and the single-file test command" 0 "# Context pack: rf-gate, lane core"
check "the core lane gets its slice in full, and not the other lane's" 'printf "%s" "$out" | grep -q "^### src/tally/core.py" && ! printf "%s" "$out" | grep -q "^### src/web/routes.py" && printf "%s" "$out" | grep -q "^    sh {file}"' "$out"
check "the pack lists every changed file and the fixtures to reuse, but prints no test file as source" 'printf "%s" "$out" | grep -q "^- src/web/routes.py" && printf "%s" "$out" | grep -q "tests/conftest.py:3:@pytest.fixture" && ! printf "%s" "$out" | grep -q "^### tests/"' "$out"
script "$rf" red-pack.sh web
check "a lane with no paths gets every changed source file" 'printf "%s" "$out" | grep -q "^### src/web/routes.py" && printf "%s" "$out" | grep -q "^### src/tally/core.py"' "$out"
script "$rf" red-pack.sh nope
expect "an unknown lane is refused" 1 "no lane named"
git -C "$rf" checkout -q -- .claude/serial-build.json

echo "-- lanes: two breakers' outputs filed as one run (issue 3)"
script "$rf" red-guard.sh snapshot
cut_clone "$rf" a wa && cut_clone "$rf" b wb
printf 'grep -q lane_a_fixed src/tally/core.py\n' > "$wa/tests/red_core_a.sh"
printf 'grep -q lane_b_fixed src/tally/core.py\n' > "$wb/tests/red_web_b.sh"
printf '## Findings\n- red-lane-bug: the core lane breaks it.\n  Test: tests/red_core_a.sh. Reproduce: `sh tests/red_core_a.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/lane1.md"
printf '## Findings\n- red-lane-bug: the web lane breaks it too.\n  Test: tests/red_web_b.sh. Reproduce: `sh tests/red_web_b.sh`.\n\n## Attempts that found nothing\n- b: nothing.\n' > "$WORK/lane2.md"
script "$rf" red-file.sh --output "$WORK/lane1.md" --output "$WORK/lane2.md" --cost "15 min, 0.8M tokens"
expect "two lanes become one run" 0 "4 attempts, 2 findings"
check "a slug two lanes both used is made unique, and the source holds both lanes" 'grep -q "^- red-lane-bug: the core lane" "$rf/docs/plan.md" && grep -q "^- red-lane-bug-2: the web lane" "$rf/docs/plan.md" && grep -q "^## Lane 2" "$rf"/docs/decisions/sources/red-rf-gate-$today-2.md'
git -C "$rf" reset -q --hard HEAD && git -C "$rf" clean -qfd -- tests docs
script "$rf" red-guard.sh abort

echo "-- a run that briefs only some lanes is filed, naming the lanes it skipped"
rs="$WORK/rs"
cp -R "$rf" "$rs"
sed 's|"red": { "test_paths": \["tests/\*\*"\] }|"red": { "test_paths": ["tests/**"], "lanes": [ { "name": "core", "focus": "the parser" }, { "name": "tools", "focus": "the check scripts", "paths": ["tools/**"] } ] }|' "$rs/.claude/serial-build.json" > "$WORK/cfg" && cp "$WORK/cfg" "$rs/.claude/serial-build.json"
commit "$rs" "two lanes"
script "$rs" red-guard.sh snapshot
cut_clone "$rs" s ws
printf 'grep -q core_fixed src/tally/core.py\n' > "$ws/tests/red_core_s.sh"
printf '## Findings\n- red-core-only: the core lane breaks it.\n  Test: tests/red_core_s.sh. Reproduce: `sh tests/red_core_s.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/s1.md"
script "$rs" red-file.sh --output "$WORK/s1.md" --skipped "tools"
expect "--skipped needs the reason as well as the lane" 1 "<lane>: <why>"
script "$rs" red-file.sh --output "$WORK/s1.md" --skipped "nope: a typo"
expect "--skipped refuses a lane the config does not have" 1 'no lane called "nope"'
check "and does nothing: the run is still out, its clone kept, and nothing is filed" '[ -d "$ws" ] && [ -n "$(cd "$rs" && "$SHELL_UNDER_TEST" "$S/red-guard.sh" clones)" ] && git -C "$rs" diff --quiet -- docs/plan.md'
script "$rs" red-file.sh --output "$WORK/s1.md" --skipped "tools: its last pre-push review said Fold and approve" --cost "5 min, 0.2M tokens"
expect "one lane's output, of two configured, is filed as a run" 0 "2 attempts, 1 findings"
check "the run line names the skipped lane before its cost, and the filed source says why" 'grep -q "^Red run: .* Lanes skipped: tools\. Cut from \`[0-9a-f]*\`\. Elsewhere due. Cost: 5 min, 0.2M tokens\.$" "$rs/docs/plan.md" && grep -q "^- tools: its last pre-push review said Fold and approve" "$rs/docs/decisions/sources/red-rf-gate-$today-2.md"' "$(grep '^Red run' "$rs/docs/plan.md")"
script "$rs" red-status.sh --record
expect "a run with a skipped lane is a well-formed record, its cost read whole" 0 "well formed"

echo "-- red-file refuses rather than lose a finding (review of issues 2, 3)"
rf_reset() { git -C "$rf" reset -q --hard HEAD && git -C "$rf" clean -qfd -- tests docs; script "$rf" red-guard.sh abort; }
script "$rf" red-guard.sh snapshot
printf '## Findings\n- red-total_off: the total is off by one.\n  Test: tests/x.sh. Reproduce: `sh tests/x.sh`.\n1. red-c\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/odd.md"
script "$rf" red-file.sh --output "$WORK/odd.md"
expect "a finding line it cannot read stops everything, naming it" 1 "1. red-c"
check "and nothing was done: the run is still out, nothing filed" '! ls "$rf"/docs/decisions/sources/red-rf-gate-$today-2.md >/dev/null 2>&1 && git -C "$rf" diff --quiet -- docs/plan.md' 
cut_clone "$rf" l wl && printf 'grep -q never src/tally/core.py\n' > "$wl/tests/red_left.sh"
printf '## Findings\n* red-Total_Off: the total is off by one.\n  Test: `tests/red_left.sh`. Reproduce: `sh tests/red_left.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/left.md"
script "$rf" red-file.sh --output "$WORK/left.md" --worktree "$wl"
expect "--worktree is refused, saying every clone of the run is imported without being named" 1 "--worktree is gone"
script "$rf" red-file.sh --output "$WORK/left.md"
expect "a near-miss bullet is read, its slug normalised" 0 "- red-total-off: the total is off by one."
script "$rf" red-status.sh --record
expect "red-status --record passes a well-formed uncommitted draft" 0 "well formed; commit it"
rf_reset
script "$rf" red-guard.sh snapshot
printf '## Findings\n- red-ghost: it breaks.\n  Test: tests/red_ghost.sh. Reproduce: `sh tests/red_ghost.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/ghost.md"
script "$rf" red-file.sh --output "$WORK/ghost.md"
expect "a finding whose test is not in the project is refused, not recorded as fruitless" 1 "tests are not in the project"
check "nothing was recorded for it" '! grep -q "red-ghost" "$rf/docs/plan.md"'
rf_reset
script "$rf" red-guard.sh snapshot
cut_clone "$rf" m wm && printf 'grep -q never src/tally/core.py\n' > "$wm/tests/red_m.sh"
printf '## Findings\n- red-mutate: it breaks.\n  Test: tests/red_m.sh. Reproduce: `echo x >> src/tally/core.py; sh tests/red_m.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/mut.md"
script "$rf" red-file.sh --output "$WORK/mut.md"
expect "a reproduce command that changes product code stops the filing" 1 "changed files that are not tests"
check "and names the file" 'printf "%s" "$out" | grep -q "src/tally/core.py"'
rf_reset

echo "-- red-pack --out and red-brief: the brief is a generated file, not retyped (issue 16)"
rfbase=$(git -C "$rf" rev-parse HEAD)
rf_back() { git -C "$rf" reset -q --hard "$rfbase" && git -C "$rf" clean -qfd -- tests docs; script "$rf" red-guard.sh abort; }
script "$rf" red-pack.sh --out "$rf/pack.md"
expect "red-pack refuses to write inside the project" 1 "outside the project"
script "$rf" red-pack.sh --out "$WORK/packs/p.md"
expect "red-pack writes the pack to a file outside the project" 0 "wrote the context pack"
check "the pack file holds the pack" 'grep -q "^# Context pack: rf-gate" "$WORK/packs/p.md"'
awk '{ print } /^Acceptance:/ { print ""; print "Supporting (built here though neither the demo nor the acceptance sentence needs it):"; print "- the consistency check: the next gate deploys with it"; print ""; print "- [ ] Parse the input."; print "- [ ] Run /serial-build:red on this gate." }' "$rf/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$rf/docs/plan.md"
commit "$rf" "Plan: name the supporting item"
script "$rf" red-brief.sh --out "$rf/brief" --no-clone
expect "red-brief refuses to write inside the project" 1 "outside the project"
script "$rf" red-brief.sh --out "$WORK/rbc"
expect "red-brief cuts no clone before a snapshot names the commit" 1 "no snapshot"
check "  and writes no brief" '[ ! -e "$WORK/rbc/brief.md" ]'
script "$rf" red-guard.sh snapshot
script "$rf" red-brief.sh --out "$WORK/rbc"
expect "red-brief cuts the agent's clone and says where it works (item 10)" 0 "/red-clones/run, a clone cut at $(git -C "$rf" rev-parse --short HEAD)"
rbwork=$(cd "$rf" && "$SHELL_UNDER_TEST" "$S/red-guard.sh" clones)
check "the brief names the workspace, outside the project, and tells the agent to work only there" 'case "$rbwork" in "$rf"/*|"") false ;; *) true ;; esac && grep -q "^## Where you work" "$WORK/rbc/brief.md" && grep -q "Your workspace is \`$rbwork\`" "$WORK/rbc/brief.md" && grep -q "Never write into the project itself (\`$rf\`)" "$WORK/rbc/brief.md" && grep -q "of your workspace, with the Write tool" "$WORK/rbc/brief.md"' "$(sed -n 1,20p "$WORK/rbc/brief.md")"
check "every brief carries the rule for what counts as a finding, and sends wording to intake (item 12)" 'grep -q "^A red finding counts only when the product gives or serves a wrong answer, loses or half-writes data, breaks one of the project.s floors" "$WORK/rbc/brief.md" && grep -q "a traceback where a one-line refusal was meant included, is never a finding" "$WORK/rbc/brief.md" && grep -q "^## For intake, not findings" "$WORK/rbc/brief.md"' "$(cat "$WORK/rbc/brief.md")"
script "$rf" red-brief.sh --out "$WORK/rbc"
check "written twice, the brief names the same clone" '[ "$code" = 0 ] && [ "$(cd "$rf" && "$SHELL_UNDER_TEST" "$S/red-guard.sh" clones)" = "$rbwork" ]' "$out"
script "$rf" red-guard.sh abort
script "$rf" red-brief.sh --out "$WORK/rb" --no-clone
expect "red-brief writes the brief and the pack, and prints the one line to brief with" 0 "Read $WORK/rb/brief.md and follow it"
check "the brief holds the gate, the attack order with the supporting item second, the pack's path, and the report form" 'grep -q "^Acceptance: Ada can say it refuses an empty statement." "$WORK/rb/brief.md" && grep -q "^1. The acceptance sentence" "$WORK/rb/brief.md" && grep -q "^- the consistency check" "$WORK/rb/brief.md" && grep -q "Read $WORK/rb/pack.md first" "$WORK/rb/brief.md" && grep -q "^## Findings" "$WORK/rb/brief.md" && grep -q "Kind: <the class of bug" "$WORK/rb/brief.md" && [ -f "$WORK/rb/pack.md" ]' "$(cat "$WORK/rb/brief.md")"
check "the Supporting block stops at the blank line before the tasks (review)" '! grep -q "Parse the input" "$WORK/rb/brief.md"'
sed 's/^Supporting (built here though neither the demo nor the acceptance sentence needs it):$/Supporting (built here though neither the demo nor the acceptance sentence needs it): none/; /^- the consistency check/d' "$rf/docs/plan.md" > "$WORK/p2"
cp "$rf/docs/plan.md" "$WORK/p1" && cp "$WORK/p2" "$rf/docs/plan.md"
script "$rf" red-brief.sh --out "$WORK/rb2" --no-clone
check "Supporting: none adds no second attack step (review)" '! grep -q "^2. Then the supporting items" "$WORK/rb2/brief.md" && ! grep -q "Parse the input" "$WORK/rb2/brief.md"'
awk '/^Acceptance: / { print "Acceptance: Ada can say it refuses"; print "an empty statement."; next } /^- an empty statement$/ { print "- an empty statement,"; print "  wrapped onto a second line"; next } /^- the consistency check/ { print "- the consistency check: the next gate"; print "  deploys with it"; next } { print }' "$WORK/p1" > "$rf/docs/plan.md"
script "$rf" red-brief.sh --out "$WORK/rbw" --no-clone
check "a wrapped acceptance sentence reaches the brief whole, on one line (issue 24)" 'grep -q "^Acceptance: Ada can say it refuses an empty statement.$" "$WORK/rbw/brief.md"'
check "a wrapped bullet reaches the brief whole, and so do the bullets after it" 'grep -q "^  wrapped onto a second line" "$WORK/rbw/brief.md" && grep -q "^- \[T2\] a broken neighbour" "$WORK/rbw/brief.md" && grep -q "^  deploys with it" "$WORK/rbw/brief.md"' "$(cat "$WORK/rbw/brief.md")"
check "a wrapped bullet does not end the count of the Tried to break list" '[ "$(LC_ALL=C awk -f "$S/red-record.awk" "$rf/docs/plan.md" | awk -F "\t" "\$1 == \"TRIED\" { print \$2 }")" = 2 ]'
cp "$WORK/p1" "$rf/docs/plan.md"
script "$rf" red-brief.sh --out "$WORK/rb" --no-clone --delta
check "a delta brief is regressions only and lists the findings to re-attack (issue 13)" 'grep -q "A delta run: regressions only" "$WORK/rb/brief.md" && grep -q "red-empty-statement" "$WORK/rb/brief.md" && ! grep -q "^## Your minimum" "$WORK/rb/brief.md"'
script "$rf" red-brief.sh --out "$WORK/rb" --no-clone --partial "the parser"
check "a partial brief names the finished slices (issue 14)" 'grep -q "these slices are finished: the parser" "$WORK/rb/brief.md"'
check "with no threat model declared, every brief still sends contrived setups to intake" 'grep -q "declares no threat model" "$WORK/rb/brief.md" && grep -q "a commit that skipped the hooks" "$WORK/rb/brief.md"'
check "with no threat model, the brief sends a disguise only the project's own authors could write to intake" 'grep -q "^Deception by the project.s own authors is not a finding: " "$WORK/rb/brief.md" && grep -q "lookalike letter from another script" "$WORK/rb/brief.md"' "$(grep -i deception "$WORK/rb/brief.md")"
mkdir -p "$rf/docs/tech" && printf '# Enforcement\n\n## Threat model\n\nWho counts: Ada, and sessions making honest mistakes.\n\n### What does not count\n\n- hand-built git objects\n\n## Checks\n\nNOT-IN-THE-MODEL\n' > "$rf/docs/tech/enforcement.md"
cp "$rf/.claude/serial-build.json" "$WORK/cfg.keep"
sed 's|"version": 1,|"version": 1, "threat_model": "docs/tech/enforcement.md#threat-model",|' "$WORK/cfg.keep" > "$rf/.claude/serial-build.json"
script "$rf" red-brief.sh --out "$WORK/rbt" --no-clone
expect "red-brief reads the declared threat model" 0 "Read $WORK/rbt/brief.md and follow it"
check "the brief carries the threat model section, only that section, and what to do with a failure outside it" 'grep -q "^Who counts: Ada, and sessions making honest mistakes." "$WORK/rbt/brief.md" && grep -q "^- hand-built git objects" "$WORK/rbt/brief.md" && ! grep -q "NOT-IN-THE-MODEL" "$WORK/rbt/brief.md" && grep -q "docs/tech/enforcement.md#threat-model" "$WORK/rbt/brief.md" && grep -q "is not a finding: write no test for it" "$WORK/rbt/brief.md"' "$(cat "$WORK/rbt/brief.md")"
check "with a threat model, the authors' own deception is out unless the model names it in scope" 'grep -q "^Deception by the project.s own authors is not a finding, unless the threat model above names it in scope: " "$WORK/rbt/brief.md"' "$(grep -i deception "$WORK/rbt/brief.md")"
sed 's|"version": 1,|"version": 1, "threat_model": "docs/tech/enforcement.md#gone",|' "$WORK/cfg.keep" > "$rf/.claude/serial-build.json"
script "$rf" red-brief.sh --out "$WORK/rbx" --no-clone
expect "red-brief refuses while the threat model names nothing it can read" 1 "no heading with that anchor"
check "and writes neither the brief nor the pack" '[ ! -e "$WORK/rbx/brief.md" ] && [ ! -e "$WORK/rbx/pack.md" ]'
cp "$WORK/cfg.keep" "$rf/.claude/serial-build.json" && rm -f "$rf/docs/tech/enforcement.md"

echo "-- red-file never files an unreadable report as clean (issue 17)"
script "$rf" red-guard.sh snapshot
printf '## Findings\n\n### red-heading: the total is off\n- Test: tests/a.sh\n- Reproduce: `sh tests/a.sh`\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/headings.md"
script "$rf" red-file.sh --output "$WORK/headings.md"
expect "a finding written as a heading stops everything" 1 "### red-heading"
cut_clone "$rf" z wz && printf 'grep -q never src/tally/core.py\n' > "$wz/tests/red_z.sh"
printf 'Six things broke, see below.\n\n1) the total\n2) the header\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/prose.md"
script "$rf" red-file.sh --output "$WORK/prose.md"
expect "tests came back but the report names no finding: nothing is recorded" 1 "brought back these test files"
check "and no clean run was filed" '! grep -q "Red run: .*, 1 attempts, 0 findings" "$rf/docs/plan.md"'
rf_back

echo "-- red-file reads titles and words loosely enough, and keeps every failing test (review)"
script "$rf" red-guard.sh snapshot
cut_clone "$rf" z wz && printf 'grep -q never src/tally/core.py\n' > "$wz/tests/red_h.sh" && printf 'grep -q never2 src/tally/core.py\n' > "$wz/tests/red_j.sh"
printf '# Red-breaker report\n\n## Findings\n- red-h: the Contest: field drops the total.\n  Kind: k.\n  Test: tests/red_h.sh. Reproduce: `sh tests/red_h.sh`.\n\n## For intake\n- red-j: also broken. Test: tests/red_j.sh. Reproduce: `sh tests/red_j.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/h.md"
script "$rf" red-file.sh --output "$WORK/h.md"
expect "a test named only under For intake is refused, not left failing and unrecorded" 1 "named by an item under For intake or Attempts"
printf '# Red-breaker report\n\n## Findings\n- red-h: the Contest: field drops the total.\n  Kind: k.\n  Test: tests/red_h.sh. Reproduce: `sh tests/red_h.sh`.\n- red-j: also broken.\n  Kind: k.\n  Test: tests/red_j.sh. Reproduce: `sh tests/red_j.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/h2.md"
script "$rf" red-file.sh --output "$WORK/h2.md"
expect "a report titled Red-breaker is read, once restated" 0 "2 findings"
check "a word ending in a field name does not cut the finding" 'grep -q "^- red-h: the Contest: field drops the total. Kind: \`k\`." "$rf/docs/plan.md"' "$(grep red-h "$rf/docs/plan.md")"
rf_back
printf '{"version":1,"owner":{"name":"Ada"},"checks":{"on_edit":[{"name":"fix all","paths":["tests/red_*"],"run":"echo fixed >> src/tally/core.py"}]},"red":{"test_paths":["tests/**"]}}\n' > "$rf/.claude/serial-build.json"
commit "$rf" "a rule that writes outside the file"
script "$rf" red-guard.sh snapshot
cut_clone "$rf" z wz && printf 'grep -q never src/tally/core.py\n' > "$wz/tests/red_f.sh"
printf '## Findings\n- red-f: it breaks.\n  Test: tests/red_f.sh. Reproduce: `sh tests/red_f.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/f.md"
script "$rf" red-file.sh --output "$WORK/f.md"
expect "an on-edit rule that changes product code during import voids the run (review)" 1 "an on-edit rule run on the imported tests changed other files"
rf_back

echo "-- kinds, intake items, the formatter on import, delta runs and the stop (issues 13, 17)"
printf '{"version":1,"owner":{"name":"Ada"},"inbox":"claude_outputs","checks":{"on_edit":[{"name":"fmt","paths":["tests/red_k*"],"run":"echo \\"# formatted\\" >> \\"$SB_FILE\\""}],"on_stop":[{"name":"tests","paths":["src/**","tests/**"],"run":"sh tests/check.sh"}]},"red":{"test_paths":["tests/**"]}}\n' > "$rf/.claude/serial-build.json"
commit "$rf" "a formatter for red tests"
script "$rf" red-guard.sh snapshot
cut_clone "$rf" k wk && printf 'grep -q fixed_k1 src/tally/core.py\n' > "$wk/tests/red_k1.sh"
printf '## Findings\n- red-k1: a blank TALLY_HOME writes the totals into the current folder.\n  Kind: a bad startup variable is used instead of refused.\n  Test: tests/red_k1.sh. Reproduce: `sh tests/red_k1.sh`.\n\n## For intake, not findings\n- the refusal says bad, not invalid.\n- red-traceback: an unreadable statement is refused with a traceback where one line was meant.\n  Reproduce: `sh tests/red_k1.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/k1.md"
script "$rf" red-file.sh --output "$WORK/k1.md" --delta
expect "a delta run with a kind is filed" 0 "a bad startup variable is used instead of refused"
check "the kind and the delta mark are recorded" 'grep -q "^- red-k1: a blank TALLY_HOME writes the totals into the current folder. Kind: \`a bad startup variable is used instead of refused\`. Test:" "$rf/docs/plan.md" && grep -q "^Red run: .* Delta run\." "$rf/docs/plan.md"' "$out"
check "a report with a For intake section files only its findings: the run declares 1 finding and 2 attempts (item 12)" 'grep -q "^Red run: $today, 2 attempts, 1 findings\." "$rf/docs/plan.md"' "$(grep "^Red run" "$rf/docs/plan.md")"
check "  what is under For intake, not findings is named for intake and filed nowhere in the plan, even an item written like a finding" 'printf "%s" "$out" | grep -q "the refusal says bad, not invalid" && printf "%s" "$out" | grep -q "red-traceback: an unreadable statement" && printf "%s" "$out" | grep -q "not findings, and were not filed in the plan" && ! grep -q -e "refusal says bad" -e "traceback" "$rf/docs/plan.md"' "$out"
check "the imported test went through the project's formatter before its fingerprint was taken" 'tail -n 1 "$rf/tests/red_k1.sh" | grep -q "# formatted" && grep -q "tests/red_k1.sh@$(git -C "$rf" hash-object tests/red_k1.sh)" "$rf/docs/plan.md"'
case "$out" in *STOP*) no "one delta run with findings does not stop the loop" "$out" ;; *) ok "one delta run with findings does not stop the loop" ;; esac
commit "$rf" "Red: rf-gate, delta 1"
script "$rf" red-guard.sh snapshot
cut_clone "$rf" k wk && printf 'grep -q fixed_k2 src/tally/core.py\n' > "$wk/tests/red_k2.sh"
printf '## Findings\n- red-k2: an unset TALLY_HOME gives exit 0.\n  Kind: a bad startup variable is used instead of refused.\n  Test: tests/red_k2.sh. Reproduce: `sh tests/red_k2.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/k2.md"
script "$rf" red-file.sh --output "$WORK/k2.md" --delta
expect "the second delta run with findings says to stop and ask about scope (issue 13)" 0 "STOP. This is the second delta run with findings"
rf_back

echo "-- the run before handoff after a partial run does not count toward the stop (review)"
{ awk '/^## Red$/ { exit } { print }' "$rf/docs/plan.md"
  printf '## Red\n\nRed run: 2026-10-25, 2 attempts, 0 findings. Source: `red-rf-gate-%s`. Partial run.\n\nAttempts that found nothing:\n- a: refused.\n- b: not yet built.\n' "$today"; } > "$WORK/pp" && cp "$WORK/pp" "$rf/docs/plan.md"
commit "$rf" "Red: rf-gate, partial"
for n in 1 2; do
  script "$rf" red-guard.sh snapshot
  cut_clone "$rf" k wk && printf 'grep -q never_%s src/tally/core.py\n' "$n" > "$wk/tests/red_p$n.sh"
  printf '## Findings\n- red-p%s: it breaks.\n  Kind: k.\n  Test: tests/red_p%s.sh. Reproduce: `sh tests/red_p%s.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' "$n" "$n" "$n" > "$WORK/p$n.md"
  script "$rf" red-file.sh --output "$WORK/p$n.md" --delta
  commit "$rf" "Red: rf-gate, run $n after the partial"
done
case "$out" in *STOP*) no "two runs with findings after a partial run are one fix round, not two" "$out" ;; *) ok "two runs with findings after a partial run are one fix round, not two" ;; esac
rf_back

echo "-- the stop counts only the delta runs since the last full run (review)"
{ awk '/^## Red$/ { exit } { print }' "$rf/docs/plan.md"
  printf '## Red\n\nRed run: 2026-10-25, 2 attempts, 1 findings. Source: `red-rf-gate-%s`. Delta run.\n\n- red-o1: x. Test: `tests/o1.sh@0`. Reproduce: `true`.\n\nAttempts that found nothing:\n- a: nothing.\n\nRed run: 2026-10-25, 2 attempts, 1 findings. Source: `red-rf-gate-%s`.\n\n- red-o2: x. Test: `tests/o2.sh@0`. Reproduce: `true`.\n\nAttempts that found nothing:\n- a: nothing.\n' "$today" "$today"; } > "$WORK/pp" && cp "$WORK/pp" "$rf/docs/plan.md"
commit "$rf" "Red: an old delta, then a full run"
script "$rf" red-guard.sh snapshot
cut_clone "$rf" k wk && printf 'grep -q never_o src/tally/core.py\n' > "$wk/tests/red_o3.sh"
printf '## Findings\n- red-o3: it breaks.\n  Test: tests/red_o3.sh. Reproduce: `sh tests/red_o3.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/o3.md"
script "$rf" red-file.sh --output "$WORK/o3.md" --delta
case "$out" in *STOP*) no "a delta run before the last full run does not count toward the stop" "$out" ;; *) ok "a delta run before the last full run does not count toward the stop" ;; esac
rf_back

echo "-- a partial run and the run after it meet the list together (issue 14)"
cp "$rf/docs/plan.md" "$WORK/plan.keep"
{ awk '/^## Red$/ { exit } { print }' "$WORK/plan.keep"
  printf '## Red\n\nRed run: 2026-10-25, 1 attempts, 0 findings. Source: `red-rf-gate-%s`. Partial run.\n\nAttempts that found nothing:\n- an empty statement: refused.\n\nRed run: 2026-10-25, 1 attempts, 0 findings. Source: `red-rf-gate-%s`. Delta run.\n\nAttempts that found nothing:\n- a broken neighbour: refused.\n' "$today" "$today"; } > "$rf/docs/plan.md"
script "$rf" red-status.sh --record
expect "a partial run plus the next run cover the two attempts" 0 "well formed"
sed 's/ Partial run\.//' "$rf/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$rf/docs/plan.md"
script "$rf" red-status.sh --record
expect "two ordinary runs of one attempt each do not" 1 "declares at least the 2 attempts"
{ awk '/^## Red$/ { exit } { print }' "$WORK/plan.keep"
  printf '## Red\n\nRed run: 2026-10-25, 3 attempts, 0 findings. Source: `red-rf-gate-%s`. Partial run.\n\nAttempts that found nothing:\n- an empty statement: refused.\n- a broken neighbour: not yet built.\n- a third: not yet built.\n' "$today"; } > "$rf/docs/plan.md"
script "$rf" red-status.sh --record
expect "a partial run alone never meets the list, whatever it declares (review)" 1 "declares at least the 2 attempts"
printf '\nRed run: 2026-10-25, 1 attempts, 1 findings. Source: `red-rf-gate-%s`. Delta run.\n\n- red-p1: x. Test: `tests/a.sh@0`. Reproduce: `true`.\n\nAttempts that found nothing:\n- none\n' "$today" >> "$rf/docs/plan.md"
script "$rf" red-brief.sh --out "$WORK/rb" --no-clone --delta
check "the brief after a delta run that followed a partial run is a regressions-only brief listing only the last run's findings (review)" 'grep -q "A delta run: regressions only" "$WORK/rb/brief.md" && grep -q "red-p1" "$WORK/rb/brief.md"' "$(cat "$WORK/rb/brief.md")"
cp "$WORK/plan.keep" "$rf/docs/plan.md"
{ awk '/^## Red$/ { exit } { print }' "$WORK/plan.keep"
  printf '## Red\n\nRed run: 2026-10-25, 1 attempts, 0 findings. Source: `red-rf-gate-%s`. Partial run.\n\nAttempts that found nothing:\n- an empty statement: refused.\n' "$today"; } > "$rf/docs/plan.md"
script "$rf" red-brief.sh --out "$WORK/rb" --no-clone --delta
check "after a partial run the delta brief attacks everything built since, with the list (review)" 'grep -q "The run before handoff, after a partial run" "$WORK/rb/brief.md" && ! grep -q "regressions only" "$WORK/rb/brief.md" && grep -q "^- \[T2\] a broken neighbour" "$WORK/rb/brief.md"'
cp "$WORK/plan.keep" "$rf/docs/plan.md"

echo "-- nothing in the project voids a run: it is filed, and what moved is named (item 10)"
script "$rf" red-guard.sh snapshot
cut_clone "$rf" q wq && printf '! grep -q planted src/tally/core.py\n' > "$wq/tests/red_q_leans.sh" && printf 'grep -q never_q src/tally/core.py\n' > "$wq/tests/red_q_real.sh" && echo planted >> "$wq/src/tally/core.py"
mkdir -p "$wq/tests/__pycache__" "$wq/.pytest_cache" && echo c > "$wq/tests/__pycache__/red_q.pyc" && echo c > "$wq/.pytest_cache/x"
git -C "$rf" branch during-red && git -C "$rf" worktree add -q "$WORK/rfside" during-red && git -C "$rf" config branch.during-red.remote origin && git -C "$rf" config branch.during-red.merge refs/heads/during-red
mkdir -p "$rf/.pytest_cache" "$rf/src/tally/__pycache__" && echo c > "$rf/.pytest_cache/x" && echo c > "$rf/src/tally/__pycache__/core.pyc" && echo left > "$rf/untracked-during-red.txt"
cutq=$(git -C "$rf" rev-parse --short HEAD)
echo "a note" > "$rf/docs/note-rf-during-red.md" && git -C "$rf" add docs/note-rf-during-red.md && git -C "$rf" commit -qm "docs during a red run"
check "  (the docs commit moved the project's commit)" '[ "$(git -C "$rf" rev-parse --short HEAD)" != "$cutq" ]'
printf '## Findings\n- red-q-real: it breaks.\n  Kind: k.\n  Test: tests/red_q_real.sh. Reproduce: `sh tests/red_q_real.sh`.\n- red-q-leans: it fails only where the breaker planted a change.\n  Kind: k.\n  Test: tests/red_q_leans.sh. Reproduce: `sh tests/red_q_leans.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/q.md"
script "$rf" red-file.sh --output "$WORK/q.md"
expect "a branch, a worktree, an upstream, caches, an untracked file and a docs commit in the project during the run: it is filed whole, not void and not partial" 0 "Red run: $today, 3 attempts, 1 findings. Source: \`red-rf-gate-$today-2\`. Cut from \`$cutq\`."
check "  the run line carries no partial mark and names nothing moved" '! grep "^Red run: .*red-rf-gate-$today-2" "$rf/docs/plan.md" | grep -q -e "Partial run" -e "Code moved"' "$(grep "^Red run" "$rf/docs/plan.md")"
check "a tracked file the breaker changed in its clone is not imported, and is reported" 'printf "%s" "$out" | grep -q "left in the clone" && printf "%s" "$out" | grep -q "src/tally/core.py changed, and it is not a test" && ! grep -q planted "$rf/src/tally/core.py" && git -C "$rf" diff --quiet -- src' "$out"
check "  and the finding that leaned on it is thrown away: its test passes here, where that change is not" 'grep -q "^- it fails only where the breaker planted a change: re-run by red-file.sh, \`sh tests/red_q_leans.sh\` passed, so it is not a finding" "$rf/docs/plan.md" && grep -q "^- red-q-real: it breaks" "$rf/docs/plan.md"' "$(cat "$rf/docs/plan.md")"
check "  no cache came home from the clone, and the project's own caches were never looked at" '[ ! -e "$rf/tests/__pycache__" ] && ! printf "%s" "$out" | grep -q -e pycache -e pytest_cache -e untracked-during-red' "$out"
git -C "$rf" worktree remove --force "$WORK/rfside"; git -C "$rf" branch -q -D during-red
rm -rf "$rf/.pytest_cache" "$rf/src/tally/__pycache__" "$rf/untracked-during-red.txt"
rf_back

echo "-- the project's code moved during a red run: the run is kept as a verdict on its commit, a first run as a partial run (item 10)"
script "$rf" red-guard.sh snapshot
cutm=$(git -C "$rf" rev-parse --short HEAD)
cut_clone "$rf" m wm && printf 'grep -q never_m src/tally/core.py\n' > "$wm/tests/red_m1.sh"
echo 'moved_during_red = 1' >> "$rf/src/tally/core.py" && git -C "$rf" commit -qam "code during a red run"
echo 'and_not_committed = 1' >> "$rf/src/café.py"
printf '## Findings\n- red-m1: it breaks.\n  Kind: k.\n  Test: tests/red_m1.sh. Reproduce: `sh tests/red_m1.sh`.\n\n## Attempts that found nothing\n- a: nothing.\n- b: nothing.\n' > "$WORK/m1.md"
script "$rf" red-file.sh --output "$WORK/m1.md" --cost "7 min, 0.3M tokens"
expect "a run the project's code moved under is filed, not thrown away: a partial run on the commit it was cut from, naming what moved" 0 "Red run: $today, 3 attempts, 1 findings. Source: \`red-rf-gate-$today-2\`. Partial run. Cut from \`$cutm\`. Code moved while it ran: 2 file(s) not attacked as they now are (src/café.py, src/tally/core.py). Elsewhere due. Cost: 7 min, 0.3M tokens."
check "  its finding is recorded with its test, and the filing says which files no run has attacked" 'grep -q "^- red-m1: it breaks" "$rf/docs/plan.md" && [ -f "$rf/tests/red_m1.sh" ] && printf "%s" "$out" | grep -q "the project moved while the run was out; the run is kept" && printf "%s" "$out" | grep -q "^  src/tally/core.py$"' "$out"
script "$rf" red-status.sh --record
expect "  the record is well formed, its cost read whole" 0 "well formed"
git -C "$rf" checkout -q -- src/café.py
{ awk '/^## Red$/ { exit } { print }' "$rf/docs/plan.md"; printf '## Red\n\n'; awk '/^Red run: .*Partial run\./ { on = 1 } on' "$rf/docs/plan.md"; } > "$WORK/pm" && cp "$WORK/pm" "$rf/docs/plan.md"
script "$rf" red-status.sh --record
expect "  by the rule partial runs follow, it does not meet the plan's list alone: the run after it is owed" 1 "no run (or partial run with the run after it) declares at least the 2 attempts"
script "$rf" red-brief.sh --out "$WORK/rbm" --delta --no-clone
check "  and that run's brief is a full attack on what changed since, naming the commit attacked and the file that moved" 'grep -q "The run before handoff, after a partial run" "$WORK/rbm/brief.md" && grep -q "it attacked commit $cutm" "$WORK/rbm/brief.md" && grep -q "^- src/tally/core.py$" "$WORK/rbm/brief.md" && ! grep -q "^- src/café.py$" "$WORK/rbm/brief.md"' "$(cat "$WORK/rbm/brief.md")"
commit "$rf" "Red: rf-gate, a run the code moved under"
script "$rf" red-guard.sh snapshot
cut_clone "$rf" m wm
echo 'moved_again = 1' >> "$rf/src/tally/core.py" && git -C "$rf" commit -qam "code during the delta run"
printf '## Findings\nFindings: none\n\n## Attempts that found nothing\n- a: nothing.\n' > "$WORK/m2.md"
script "$rf" red-file.sh --output "$WORK/m2.md" --delta
expect "a delta run the code moved under stays a delta run, so the stop after two fix rounds still counts it, and names what moved" 0 "Delta run. Cut from \`"
check "  it is not marked partial" 'grep "^Red run: .*red-rf-gate-$today-3" "$rf/docs/plan.md" | grep -q "Code moved while it ran: 1 file(s)" && ! grep "^Red run: .*red-rf-gate-$today-3" "$rf/docs/plan.md" | grep -q "Partial run"' "$(grep "^Red run" "$rf/docs/plan.md")"
rf_back

echo "-- a voided run is recorded with the next filing, and the done entry states the cost (issue 2)"
script "$rf" red-guard.sh snapshot
cut_clone "$rf" a wa && cut_clone "$rf" b wb && echo "exit 1" > "$wa/tests/red_same.sh" && echo "exit 1" > "$wb/tests/red_same.sh"
printf '## Findings\nFindings: none\n\n## Attempts that found nothing\n- a retry after a failure: the second run matched the first.\n' > "$WORK/agent2.md"
script "$rf" red-file.sh --output "$WORK/agent2.md" --cost "9 min, 0.5M tokens"
expect "two lanes that wrote the same test file void the run, which records nothing in the project" 1 "the run is void and nothing was recorded"
check "the void names the salvage and the abort, and keeps the clones for it" 'printf "%s" "$out" | grep -q -- "--quarantine" && printf "%s" "$out" | grep -q "red-guard.sh\" abort" && [ -d "$wa" ] && [ -d "$wb" ]' "$out"
check "no source was filed for the void" '[ ! -f "$rf/docs/decisions/sources/red-rf-gate-$today-2.md" ] && [ ! -e "$rf/tests/red_same.sh" ]'
script "$rf" red-guard.sh abort
script "$rf" red-guard.sh snapshot
script "$rf" red-file.sh --output "$WORK/agent2.md" --cost "12 min, 0.6M tokens"
expect "the next run is filed" 0 "Red run: $today, 1 attempts, 0 findings"
check "with the void recorded above it" 'grep -q "^Voided red run: $today, 9 min, 0.5M tokens. Why: tests/red_same.sh was written by two lanes." "$rf/docs/plan.md"' "$(cat "$rf/docs/plan.md")"
commit "$rf" "Red: rf-gate, delta run"

echo "-- re-pinning several findings in one commit (issue 2)"
echo 'fixed_one = fixed_two = True' >> "$rf/src/tally/core.py"
printf '# moved\ngrep -q fixed_one src/tally/core.py\n' > "$rf/tests/red_rf_a.sh"
printf '# moved\ngrep -q fixed_two src/tally/core.py\n' > "$rf/tests/red_rf_c.sh"
echo "# Source: the breaker confirms both re-pinned tests" > "$rf/docs/decisions/sources/red-rf-confirm.md"
script "$rf" red-repin.sh red-empty-statement red-rf-neighbour --source red-rf-confirm
expect "two findings re-pin in one call" 0 "red-rf-neighbour re-pinned to tests/red_rf_c.sh@"
check "in one commit naming both" '[ "$(git -C "$rf" log -1 --format=%s)" = "serial-build: re-pin red-empty-statement red-rf-neighbour" ] && [ -z "$(git -C "$rf" status --porcelain -- tests docs/plan.md)" ]'
script "$rf" red-status.sh
expect "both resolve once the code is fixed" 0 "2 of 2 red findings resolved"

echo "-- a red test is pinned until its gate ships, then is an ordinary test (item 11)"
script "$rf" red-pins.sh list
check "red-pins lists the gate's pinned tests, each with the content recorded for it (here a re-pin's)" '[ "$(printf "%s\n" "$out" | cut -f 1,3 | tr "\t\n" " ;")" = "tests/red_rf_a.sh red-empty-statement;tests/red_rf_c.sh red-rf-neighbour;" ] && [ "$(printf "%s\n" "$out" | awk -F "\t" "\$3 == \"red-empty-statement\" { print \$2 }")" = "$(git -C "$rf" hash-object tests/red_rf_a.sh)" ]' "$out"
script "$rf" red-pins.sh check tests/red_rf_a.sh tests/check.sh
expect "before its gate ships a red test is pinned: red-pins check refuses an edit, naming the finding and the gate" 1 "tests/red_rf_a.sh is pinned: it is the test of red-empty-statement, a red finding of rf-gate, and may not change until that gate ships"
check "  and a test that is no finding's is not pinned" 'printf "%s" "$out" | grep -q "tests/check.sh is not pinned"' "$out"
script "$rf" red-pins.sh check "$rf/tests/red_rf_c.sh"
expect "  a path given whole is read from the project" 1 "tests/red_rf_c.sh is pinned"
git -C "$rf" commit -q --allow-empty -m "Fix: both" -m "Elsewhere (red-empty-statement, red-rf-neighbour): every reader of a statement; nothing."
to_demo "$rf"
cp "$rf/tests/red_rf_a.sh" "$WORK/red_rf_a.keep"
printf '# edited before the ship\ngrep -q fixed_one src/tally/core.py\n' > "$rf/tests/red_rf_a.sh"
script "$rf" red-status.sh --fresh
expect "an edit to a pinned test before the ship reopens its finding, though the test still passes" 1 "its test tests/red_rf_a.sh changed since it was recorded, and it is pinned until the gate ships"
script "$rf" ship-gate.sh rf-gate --accepted "It refuses the empty one."
expect "so the gate does not ship on an edited red test" 1 "does not ship while the red lane's record is not clear"
check "  and nothing was written to done" '! grep -q "^## rf-gate" "$rf/docs/done.md"'
cp "$WORK/red_rf_a.keep" "$rf/tests/red_rf_a.sh"
script "$rf" ship-gate.sh rf-gate --accepted "It refuses the empty one."
expect "the gate ships" 0 "moved to docs/done.md"
check "shipping releases the gate's red tests, naming each" 'printf "%s" "$out" | grep -q "red-pins: rf-gate shipped, so its 2 red test(s) are released" && printf "%s\n" "$out" | grep -qx "  tests/red_rf_a.sh" && printf "%s\n" "$out" | grep -qx "  tests/red_rf_c.sh"' "$out"
shipout=$out
script "$rf" red-pins.sh list; silent "after the ship nothing is pinned"
script "$rf" red-pins.sh check tests/red_rf_a.sh
expect "after the ship the same file is an ordinary test, and red-pins says whose it was" 0 "tests/red_rf_a.sh is not pinned: it was the test of red-empty-statement for rf-gate, which shipped, so it is an ordinary test now"
printf '# edited after the ship, as any test may be\ngrep -q fixed_one src/tally/core.py\n' > "$rf/tests/red_rf_a.sh"
commit "$rf" "Handoff: rf-gate shipped; a later change edits its red test"
script "$rf" red-pins.sh check tests/red_rf_a.sh
expect "an edit to it after the ship is accepted: nothing pins it" 0 "is not pinned"
script "$rf" red-pins.sh release rf-gate
expect "release asked again for a shipped gate names the same tests from its filed plan, and changes nothing" 0 "so its 2 red test(s) are released"
check "  (no file of the project changed)" '[ -z "$(git -C "$rf" status --porcelain)" ]' "$(git -C "$rf" status --porcelain)"
out=$shipout

echo "-- red tests of gates already shipped are released once, the first time this version runs in a project (item 11)"
rm -f "$rf"/.git/serial-build/pins-released-*
printf '\n- A session never edits a shipped red test; ask the owner first.\n' >> "$rf/CLAUDE.md"
hook "$rf" session-start.sh '{"session_id":"mg1","source":"startup"}'
expect "the first session start under this version says the shipped gates' red tests are ordinary tests now" 0 "already shipped here are ordinary tests now"
check "  it counts the tests that still exist, by gate" 'printf "%s" "$out" | grep -q "The [0-9][0-9]* red test(s) of the [0-9][0-9]* gate(s) already shipped here"' "$out"
check "  and names the line of the project's own instructions that still says otherwise" 'printf "%s" "$out" | grep -q "CLAUDE.md:[0-9]*:- A session never edits a shipped red test"' "$out"
check "  it changed no file of the project, and recorded that it ran in the repository's shared .git" '[ "$(git -C "$rf" status --porcelain | tr -d "\n")" = " M CLAUDE.md" ] && ls "$rf"/.git/serial-build/pins-released-* >/dev/null 2>&1' "$(git -C "$rf" status --porcelain)"
hook "$rf" session-start.sh '{"session_id":"mg2","source":"startup"}'
check "the migration runs once: the next session is not told again" '[ "$code" = 0 ] && ! printf "%s" "$out" | grep -q -e "ordinary tests now" -e "never edits a shipped red test"' "$out"
script "$rf" red-pins.sh migrate; silent "asked again by hand, it says nothing and changes nothing"
rm -f "$rf"/.git/serial-build/pins-released-*
git -C "$rf" checkout -q -- CLAUDE.md
script "$rf" red-guard.sh snapshot
expect "a red run that starts before any session did runs the same step" 0 "already shipped here are ordinary tests now"
script "$rf" red-guard.sh abort
script "$bare" red-pins.sh migrate; silent "a project with no shipped gate and no such line is told nothing"
out=$shipout
check "the done entry counts the voided run and states each run's cost" 'grep -q "over 2 run(s) and 1 voided run(s)" "$rf/docs/done.md" && grep -q "red lane cost: run 1: 26 min, 1.4M tokens; run 2: 12 min, 0.6M tokens; voided: $today, 9 min, 0.5M tokens" "$rf/docs/done.md"' "$(grep "Tried to break" "$rf/docs/done.md")"

echo "-- plan-draft: the next gate's plan drafted ahead, outside the project (issues 4, 6)"
printf '\n### next-gate\n\nBuilds: a summary line.\n\nDemo: Ada runs it. Break it: a broken file beside a valid one.\n\nDepends on: none.\n\nDecided: none.\n\nDecide by proof: none.\n\nOpen: none.\n\nQA: the summary is right.\n\nTried to break: a broken neighbour.\n\nAcceptance: Ada can say the summary is right.\n' >> "$rf/docs/roadmap.md"
commit "$rf" "Intake: next-gate written out"
script "$rf" plan-draft.sh status next-gate
expect "no draft yet" 1 "no draft of next-gate"
script "$rf" plan-draft.sh start nope
expect "only a written-out roadmap gate is drafted" 1 "no written-out gate"
script "$rf" red-guard.sh snapshot
script "$rf" plan-draft.sh start next-gate
expect "start cuts a branch and a worktree, and prints the launch command" 0 "/serial-build:gate --draft next-gate"
dwt=$(printf '%s\n' "$out" | sed -n 's/^plan-draft: the draft of next-gate will be written in \(.*\), on the branch.*/\1/p')
check "the draft worktree is outside the project" '[ -d "$dwt" ] && case "$dwt" in "$rf"/*) false ;; *) true ;; esac' "$dwt"
script "$rf" plan-draft.sh status next-gate
expect "a started draft is in progress until saved" 2 "in progress"
printf '# next-gate\n\nAcceptance: Ada can say the summary is right.\n\n- [ ] Add the summary to `src/tally/core.py`.\n\nProof:\n\n    sh tests/check.sh\n\nTried to break (the red lane attempts at least these):\n- a broken neighbour\n\nReview: two passes, no major finding on the second.\n' > "$dwt/docs/plan.md"
(cd "$dwt" && "$SHELL_UNDER_TEST" "$S/plan-draft.sh" save next-gate) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "the draft session saves its draft from its own worktree" 0 "is saved on serial-build/draft-next-gate"
script "$rf" red-guard.sh verify
expect "drafting during a red run, on a new branch and worktree of the same repository, neither voids nor marks it" 0 "so the run attacked the code that is here"
script "$rf" red-guard.sh abort
script "$rf" plan-draft.sh delta next-gate
expect "with nothing changed, the draft goes to the owner as reviewed" 0 "nothing the draft of next-gate depends on changed"
echo 'summary = 1' >> "$rf/src/tally/core.py"; commit "$rf" "fix from the demo"
script "$rf" plan-draft.sh delta next-gate
expect "a change to a file the draft names needs one review pass on the change" 3 "src/tally/core.py"
sed 's/^QA: the summary is right.$/QA: the summary is right, and totals match./' "$rf/docs/roadmap.md" > "$WORK/r" && cp "$WORK/r" "$rf/docs/roadmap.md"
script "$rf" plan-draft.sh delta next-gate
expect "so does a change to the gate's own roadmap section, such as a folded cleanup task (issue 5)" 3 "the next-gate section changed"
script "$rf" plan-draft.sh take next-gate
expect "take prints the draft" 0 "Add the summary to"
check "the project's own plan and branch are untouched by the draft" '[ ! -f "$rf/docs/plan.md" ] && [ "$(git -C "$rf" symbolic-ref --short HEAD)" != serial-build/draft-next-gate ]'
script "$rf" plan-draft.sh drop next-gate
expect "drop removes the draft" 0 "dropped"
check "the branch and worktree are gone" '! git -C "$rf" show-ref -q --verify refs/heads/serial-build/draft-next-gate && [ ! -d "$dwt" ]'
echo "-- plan-draft from a linked worktree, after a purged temp folder, and at a Later list (review of issue 4)"
lw="$WORK/rf-linked"
git -C "$rf" worktree add -q -b side "$lw" HEAD
printf '\n### side-gate\n\nBuilds: x.\n\nDemo: x. Break it: y.\n\nDepends on: none.\n\nDecided: none.\n\nDecide by proof: none.\n\nOpen: none.\n\nQA: x.\n\nTried to break: y.\n\nAcceptance: x.\n\nLater:\n- one-later: a later gate.\n' >> "$lw/docs/roadmap.md"
(cd "$lw" && git add -A && git commit -qm "side gate")
script "$lw" plan-draft.sh start side-gate
expect "a project that is itself a linked worktree drafts from its own roadmap" 0 "/serial-build:gate --draft side-gate"
sdw=$(printf '%s\n' "$out" | sed -n 's/^plan-draft: the draft of side-gate will be written in \(.*\), on the branch.*/\1/p')
hook "$sdw" session-start.sh '{"session_id":"d1","source":"startup"}'
expect "session start inside a draft worktree names the draft, not the active gate" 0 "drafted ahead"
printf '# side-gate\n\nAcceptance: x.\n' > "$sdw/docs/plan.md"
(cd "$sdw" && "$SHELL_UNDER_TEST" "$S/plan-draft.sh" save side-gate) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "the draft session saves back to the linked worktree it came from" 0 "is saved"
printf -- '- two-later: another.\n' >> "$lw/docs/roadmap.md"
script "$lw" plan-draft.sh delta side-gate
expect "a gate written out under the stage's Later list is not a change to the drafted gate" 0 "nothing the draft of side-gate depends on changed"
rm -rf "$sdw"
script "$lw" plan-draft.sh drop side-gate
expect "drop works after the temp folder was purged" 0 "dropped"
check "and the branch is really gone" '! git -C "$rf" show-ref -q --verify refs/heads/serial-build/draft-side-gate'
git -C "$rf" worktree remove --force "$lw"

git -C "$rf" checkout -q -- docs/roadmap.md

echo "-- ship-gate --regress keeps the gate in the ledger (review item 6)"
cp "$proj/docs/roadmap.md" "$WORK/roadmap.keep"; cp "$proj/docs/done.md" "$WORK/done.keep2"
printf '# Roadmap\n\nRole: pending gates only.\n' > "$proj/docs/roadmap.md"
ship --regress match-one-month --failed "tests/check.sh: 1 failed"
expect "regress onto a roadmap with no stage heading succeeds" 0 "regression gate"
check "the gate landed under a new regressions stage and left done" 'grep -qx "### match-one-month" "$proj/docs/roadmap.md" && grep -qx "## Stage: regressions" "$proj/docs/roadmap.md" && ! grep -q "^## match-one-month" "$proj/docs/done.md"'
cp "$WORK/done.keep2" "$proj/docs/done.md"
printf '# Roadmap\n\nRole: pending gates only.\n\n## Stage: regressions\n\n### older-gate\n\nBuilds: x\n' > "$proj/docs/roadmap.md"
rm -f "$proj"/docs/decisions/sources/regression-match-one-month*.md
ship --regress match-one-month --failed "tests/check.sh: 1 failed"
check "a regressions stage without a Goal line gains one, with the gate first" 'grep -q "^Goal: every shipped gate" "$proj/docs/roadmap.md" && [ "$(awk "/^### /{print; exit}" "$proj/docs/roadmap.md")" = "### match-one-month" ] && ! grep -q "^## match-one-month" "$proj/docs/done.md"'
cp "$WORK/roadmap.keep" "$proj/docs/roadmap.md"; cp "$WORK/done.keep2" "$proj/docs/done.md"
rm -f "$proj"/docs/decisions/sources/regression-match-one-month*.md
ship --regress match-one-month --failed "tests/check.sh: 1 failed"
expect "a failing proof moves the gate back as a regression gate" 0 "regression gate"
check "the done entry is gone and the roadmap has the regression gate first" '! grep -q "^## match-one-month" "$proj/docs/done.md" && [ "$(awk "/^### /{print; exit}" "$proj/docs/roadmap.md")" = "### match-one-month" ] && [ -f "$proj/docs/decisions/sources/regression-match-one-month.md" ]'
rm -f "$proj/docs/plan.md"
script "$proj" check-canon.sh
expect "the ledger passes the canon check after a regression" 0 "PASS  every roadmap gate has"

# ---------------------------------------------------------------- monorepo
echo "-- a project in a subfolder of a larger repository (review item 7)"
mono="$WORK/mono"
mkdir -p "$mono/app" "$mono/other" && (cd "$mono" && git init -q && echo x > other/readme.txt)
render "$FIX/answers.json" "$mono/app"
mkdir -p "$mono/app/src/tally" "$mono/app/tests" && printf 'exit 0\n' > "$mono/app/tests/check.sh" && echo 'x = 1' > "$mono/app/src/tally/core.py"
commit "$mono" init
echo 'y = 2' >> "$mono/app/src/tally/core.py"
hook "$mono/app" stop-checks.sh '{"session_id":"m1","stop_hook_active":false}'
expect "stop checks see changes in the subproject" 0 "tests passed"
git -C "$mono" checkout -q -- .
script "$mono/app" red-guard.sh snapshot
expect "red-guard runs from the subproject" 0 "snapshot at"
script "$mono/app" red-guard.sh clone
expect "the clone is of the whole repository, and the agent works in the project's folder inside it (item 10)" 0 "/red-clones/run/app"
mcl=$out; mtop=${mcl%/app}
check "  the repository's other folders are beside it, and the clone's .git is its own, at its top" '[ -f "$mtop/other/readme.txt" ] && [ -f "$mcl/.claude/serial-build.json" ] && [ -d "$mtop/.git" ] && [ ! -e "$mcl/.git" ]' "$(ls -a "$mtop")"
(cd "$mono" && SB_PROJECT="$mono/app" "$SHELL_UNDER_TEST" "$S/red-guard.sh" clone) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "  a session at the repository's top that names the project with SB_PROJECT gets the same workspace" '[ "$code" = 0 ] && [ "$out" = "$mcl" ]' "$out"
hook "$mono/app" red-fence.sh "$(red_input Write "\"file_path\":\"$mcl/tests/test_red.py\"")"; silent "the fence reads the test paths from the project's folder in the clone"
hook "$mono/app" red-fence.sh "$(red_input Write "\"file_path\":\"$mtop/other/tests/test_red.py\"")"
expect "and refuses a write in the clone outside the project" 2 "is not under the test paths"
echo 'assert 0' > "$mcl/tests/red_x.sh"; echo planted >> "$mtop/other/readme.txt"
echo "other work" >> "$mono/other/readme.txt"; commit "$mono" "another folder of the repository, during the run"
script "$mono/app" red-guard.sh verify
expect "a commit for another folder of the repository moves the commit and nothing the run attacked" 0 "so the run attacked the code that is here"
script "$mono/app" red-import.sh --remove
expect "the test comes home to the subproject, its path read from the project's folder" 0 "tests/red_x.sh"
check "  into the project, not the repository's top, and nothing else with it" '[ -f "$mono/app/tests/red_x.sh" ] && [ ! -e "$mono/tests" ] && ! grep -q planted "$mono/other/readme.txt" && [ ! -e "$mtop" ]' "$(cd "$mono" && git status --porcelain)"
rm -f "$mono/app/tests/red_x.sh"
script "$mono/app" red-guard.sh abort

# ---------------------------------------------------------------- the loop that advances itself
echo "-- next-step: the ledger says what is next and whether the owner is needed"
# ns_project DIR: a scoped project whose first gate is planned and half built.
ns_plan() {
  cat <<'EOF'
# first-gate

Acceptance: Ada runs it and can say it greets her by name.

- [x] Print the greeting.
- [ ] Refuse an empty name.
- [ ] Run /serial-build:red on this gate, from a fresh session and never the builder's; its fixer
      fixes every red finding it reproduces.

Proof (the commands done will re-run):

    sh tests/check.sh

Tried to break (the red lane attempts at least these):
- an empty name

Blocking open questions: none
EOF
}
ns_project() {
  mkdir -p "$1/.claude" "$1/docs/decisions/sources" "$1/src" "$1/tests"
  (cd "$1" && git init -q)
  printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}\n' > "$1/.claude/serial-build.json"
  printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\n### first-gate\n\nBuilds: a greeting.\n' > "$1/docs/roadmap.md"
  echo 'x = 1' > "$1/src/app.py"
  printf 'exit 0\n' > "$1/tests/check.sh"
  echo "# Source: red-breaker output, verbatim" > "$1/docs/decisions/sources/red-first-gate-2026-10-02.md"
  commit "$1" scope
}
ns_red='
## Red

Red run: 2026-10-02, 1 attempts, 0 findings. Source: `red-first-gate-2026-10-02`.

Attempts that found nothing:
- an empty name: refused, naming the field
'
ns="$WORK/ns"
mkdir -p "$ns" && (cd "$ns" && git init -q)
step() { script "$ns" next-step.sh "$@"; }
step; expect "next-step refuses a folder that is not a serial-build project" 1 "not a serial-build project"
ns_project "$ns"
printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\nLater:\n- first-gate: prints a greeting\n' > "$ns/docs/roadmap.md"
commit "$ns" "only a one-line gate"
step; expect "only one-line gates are left: intake writes the next one out, and no owner is needed" 0 "step: intake"
git -C "$ns" reset -q --hard HEAD~1
step; expect "a written-out gate with no plan and no draft: its plan is drafted, and no owner is needed" 0 "step: draft"
script "$ns" plan-draft.sh start first-gate
nsd=$(printf "%s" "$out" | sed -n 's/^plan-draft: the draft of first-gate will be written in \(.*\), on the branch .*/\1/p')
step; expect "a draft still being written: nothing to run, wait for it" 3 "step: wait"
printf '# first-gate\n\nAcceptance: Ada can say it greets her.\n' > "$nsd/docs/plan.md"
script "$ns" plan-draft.sh keep first-gate
script "$ns" plan-draft.sh save first-gate
expect "a save straight after a keep, with no edit between, saves the draft (the file is committed already)" 0 "is saved on"
(cd "$ns" && SB_PLUGIN="$P" "$SHELL_UNDER_TEST" -c '. "$SB_PLUGIN/scripts/lib.sh"; sb_plan_questions docs/plan.md first-gate' < /dev/null) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "sb_plan_questions given the plan as its first argument refuses at once, never waiting on stdin" 2 "is a plan; give the plan on stdin"
step; expect "a saved draft stops for the owner, who alone approves a plan" 2 "step: gate"
check "the approval is put to the owner as a question" 'printf "%s" "$out" | grep -q "^owner: yes" && printf "%s" "$out" | grep -q "^ask: Approve the plan for first-gate"'
script "$ns" plan-draft.sh drop first-gate
ns_plan > "$ns/docs/plan.md"; commit "$ns" "Plan: first-gate"
step; expect "an unticked task: the build is next, and no owner is needed" 0 "step: build"
check "the red task is the red lane's, not counted as the builder's" 'printf "%s" "$out" | grep -q "^why: 1 task"'
script "$ns" next-step.sh park "Should an empty name be refused or greeted as a guest? Refusing is the gate as written."
expect "a builder parks a question only the owner can answer" 0 "parked"
check "the question is committed at the top of the plan" 'sed -n 3p "$ns/docs/plan.md" | grep -q "^Ask first: Should an empty name" && [ -z "$(git -C "$ns" status --porcelain)" ]'
step; expect "a parked question stops for the owner and carries the question" 2 "ask: Should an empty name be refused"
hook "$ns" session-start.sh '{"session_id":"n1","source":"startup"}'
expect "session start points at next-step for the exact step" 0 "scripts/next-step.sh"
script "$ns" next-step.sh answer "Refuse it."
expect "the owner's answer is recorded" 0 "recorded"
check "the answer is committed verbatim, and the question no longer blocks" 'grep -q "^Answered: Should an empty name.* The owner said: \"Refuse it.\"" "$ns/docs/plan.md" && ! grep -q "^Ask first" "$ns/docs/plan.md" && git -C "$ns" log -1 --format=%s | grep -q "serial-build: owner answered"'
script "$ns" next-step.sh answer "Again."
expect "with no question parked there is nothing to answer" 1 "no \"Ask first:\" line"
step; expect "once answered, the step is the build again" 0 "step: build"
sed 's/^- \[ \] Refuse/- [x] Refuse/' "$ns/docs/plan.md" | awk '{ print } /^- \[x\] Refuse/ { print "- [ ] (owner) Measure how much of one answer the Claude apps show" }' > "$WORK/p" && cp "$WORK/p" "$ns/docs/plan.md"
step; expect "every task ticked but not committed is still the builder's, and a task only the owner can do does not hold the build" 0 "not committed"
commit "$ns" "Refuse an empty name"
step; expect "built and committed: the red lane is next" 0 "step: red"
script "$ns" next-step.sh mark-brief
expect "a brief that is not written cannot be marked" 1 "no \"## Demo brief\" section"
printf '\n## Demo brief\n\nWhat to do: run it with your name.\n' >> "$ns/docs/plan.md"; commit "$ns" "Demo brief, drafted"
script "$ns" next-step.sh mark-brief
expect "the brief is not marked while the red record is not clear" 1 "not clear"
printf '%s' "$ns_red" >> "$ns/docs/plan.md"; commit "$ns" "Red: first-gate, 0 findings"
script "$ns" red-status.sh; expect "(the fixture's red record is clear)" 0 "Clear to hand off"
step; expect "red clear and the brief not refreshed on this code: the demo brief is next" 0 "step: demo-brief"
echo 'x = 3' > "$ns/src/app.py"
script "$ns" next-step.sh mark-brief
expect "the brief is not marked over uncommitted code" 1 "not committed"
git -C "$ns" checkout -q -- src/app.py
script "$ns" next-step.sh mark-brief
expect "the refreshed brief is marked with the commit it was refreshed on" 0 "marked as refreshed"
commit "$ns" "Demo brief, refreshed"
step; expect "a fresh brief: the demo-runner agent runs its mechanical steps next, with no owner" 0 "step: agent-demo"
script "$ns" next-step.sh mark-agent-demo passed
expect "the agent demo is not marked without a section holding its report" 1 "no \"## Agent demo\" section"
awk '/^## Red$/ { print "## Agent demo"; print ""; print "Result: passed"; print "" } { print }' "$ns/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$ns/docs/plan.md"
script "$ns" next-step.sh mark-agent-demo maybe
expect "the agent demo is marked only passed or failed" 1 "usage"
script "$ns" next-step.sh mark-agent-demo failed
expect "a failed agent demo is marked with the commit it ran on" 0 "marked as failed"
commit "$ns" "Agent demo, failed"
step; expect "a failed agent demo stops for the owner: is the brief wrong, or the product?" 2 "step: agent-demo-failed"
script "$ns" next-step.sh mark-agent-demo passed; commit "$ns" "Agent demo, passed"
check "marking the agent demo again replaces the mark, never stacks a second" '[ "$(grep -c "^Agent demo ran at " "$ns/docs/plan.md")" -eq 1 ]'
step; expect "a task only the owner can do waited through the red lane and the demo brief, and now holds acceptance, named" 2 "Measure how much of one answer the Claude apps show"
check "(that stop is the owner-task step)" 'printf "%s" "$out" | grep -q "step: owner-task"' "$out"
sed 's/^- \[ \] (owner) Measure/- [x] (owner) Measure/' "$ns/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$ns/docs/plan.md"; commit "$ns" "Measured the page limit"
step; expect "built, attacked, briefed, and its mechanical steps passed: only the owner accepts it" 2 "step: demo"
check "the owner is asked to run only the steps left for them, with the acceptance sentence" 'printf "%s" "$out" | grep -q "^ask: Run the steps left for you.*Ada runs it and can say it greets her by name"'
sed 's/^Acceptance: /Demo by: agent (no UI, nothing judged by feel)\n\nAcceptance: /' "$ns/docs/plan.md" | awk '{ gsub(/\\n/, "\n"); print }' > "$WORK/p" && cp "$WORK/p" "$ns/docs/plan.md"
step; expect "a plan switched to Demo by: agent has no demo left to run: it is accepted on its proofs" 0 "step: accept"
script "$ns" next-step.sh mark-agent-demo passed
expect "the demo-runner's run is not marked on such a plan, so no mark says \"whole demo\" any more" 1 "so there is no demo-runner run to mark"
check "(the mark of the earlier mechanical run is left as it was)" 'grep -q "^Agent demo ran at [0-9a-f]*: passed\.$" "$ns/docs/plan.md"'
sed 's/^Demo by: agent/**Demo by:** owner/' "$ns/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$ns/docs/plan.md"
step; check "Demo by: owner, written in bold, keeps the owner running their steps" 'printf "%s" "$out" | grep -q "^ask: Run the steps left for you"' "$out"
echo "-- autonomy.demos: run: the agent runs the whole demo in the owner's place, and a pass accepts the gate (0.40.0)"
cp "$ns/.claude/serial-build.json" "$WORK/ns-cfg"
sed 's/^{/{"autonomy":{"demos":"run"},/' "$WORK/ns-cfg" > "$ns/.claude/serial-build.json"; commit "$ns" "demos run"
script "$ns" next-step.sh mark-brief; commit "$ns" "Demo brief, refreshed" >/dev/null
step; expect "a mechanical run is not enough: the demo-runner runs the whole demo, with no owner" 0 "step: agent-demo"
check "(and the step says why)" 'printf "%s" "$out" | grep -q "the demo-runner agent runs the whole demo (every step, the break step included)"' "$out"
script "$ns" next-step.sh mark-agent-demo passed --whole
expect "the whole run is marked as such" 0 "the whole demo, every step"
check "(its mark says whole demo)" 'grep -q "^Agent demo ran at [0-9a-f]*: passed (whole demo)\.$" "$ns/docs/plan.md"' "$(grep "^Agent demo ran" "$ns/docs/plan.md")"
commit "$ns" "Agent demo, whole, passed"
step; expect "a passed whole demo accepts the gate on it, with no owner stop" 0 "step: accept"
check "its accepting words name the setting and say the owner did not run it" 'printf "%s" "$out" | grep -q "^accepted: Project setting autonomy.demos = run: .*The owner did not run it\.$"' "$out"
sed 's/^\*\*Demo by:\*\* owner/Demo by: agent/' "$ns/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$ns/docs/plan.md"; commit "$ns" "Demo by: agent"
step; expect "under run, a Demo by: agent gate is accepted on the agent's whole demo too, not on its proofs alone" 0 "accepted: Project setting autonomy.demos = run"
script "$ns" check-config.sh
check "check-config says what run does" 'printf "%s" "$out" | grep -q "autonomy.demos: run: the demo-runner agent runs each gate.s whole demo"' "$out"
nsr="$WORK/nsr"; cp -R "$ns" "$nsr"; acc=$(printf '%s\n' "$out" | sed -n 's/^accepted: //p')
step; acc=$(printf '%s\n' "$out" | sed -n 's/^accepted: //p')
script "$nsr" ship-gate.sh first-gate --accepted "$acc"
expect "ship-gate ships on the setting's words" 0
check "and the done entry says who accepted it, through the setting" 'grep -q "through the project.s setting that the demo-runner agent.s passed run of the whole demo accepts each gate" "$nsr/docs/done.md"' "$(cat "$nsr/docs/done.md" 2>/dev/null) $out"
sed 's/^Demo by: agent/**Demo by:** owner/' "$ns/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$ns/docs/plan.md"
cp "$WORK/ns-cfg" "$ns/.claude/serial-build.json"; commit "$ns" "demos back to the owner"
script "$ns" next-step.sh mark-brief; commit "$ns" "Demo brief, refreshed" >/dev/null
script "$ns" next-step.sh mark-agent-demo passed; commit "$ns" "Agent demo, passed" >/dev/null
step; check "(with the setting gone, the owner demos it again)" 'printf "%s" "$out" | grep -q "step: demo"' "$out"
script "$ns" red-status.sh; expect "marking the brief leaves the red record clear" 0 "Clear to hand off"
echo 'x = 2' > "$ns/src/app.py"; commit "$ns" "a late fix"
step; expect "code changed after the refresh: the brief is stale and is refreshed again" 0 "step: demo-brief"
script "$ns" next-step.sh mark-agent-demo passed
expect "the agent demo is not marked on code the brief was not refreshed on" 1 "not marked fresh on this code"
script "$ns" next-step.sh mark-brief
check "marking again replaces the mark, never stacks a second" '[ "$(grep -c "^Refreshed: red clear at " "$ns/docs/plan.md")" -eq 1 ]'

echo "-- next-step: what an adversarial review found, each kept closed"
ns2="$WORK/ns2"; ns_project "$ns2"
step2() { script "$ns2" next-step.sh "$@"; }
tick() { sed 's/^- \[ \] Refuse/- [x] Refuse/'; }
printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\n## Tooling fixes\n\n- json-parser-crash: the parser crashes on a blank key. `Source: red-x`\n' > "$ns2/docs/roadmap.md"; commit "$ns2" "only a tooling fix"
step2; expect "a queued tooling fix is never read as a product gate: the step is the tooling-fix pass" 0 "step: tooling-fix"
hook "$ns2" session-start.sh '{"session_id":"n2","source":"startup"}'
case "$out" in *json-parser-crash*) no "session start does not name a tooling fix as the next gate" "$out" ;; *) ok "session start does not name a tooling fix as the next gate" ;; esac
printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n' > "$ns2/docs/roadmap.md"; commit "$ns2" "an empty roadmap"
step2; expect "a roadmap with no pending gate: nothing to run" 3 "step: none"
for head in 'Later:' '**Later:**' 'Later (one line each, in order):' 'later: these, in order'; do
  printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\n%s\n- first-gate: prints a greeting\n' "$head" > "$ns2/docs/roadmap.md"
  step2; expect "a one-line gate is found under the heading \"$head\"" 0 "step: intake"
done
printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\nLater, it may read a second account.\n\n- note: not a gate\n' > "$ns2/docs/roadmap.md"
step2; expect "a sentence that starts with Later is not a list of gates" 3 "step: none"
printf '# Roadmap\n\n## Tooling fixes\n\n- json-parser-crash: the parser crashes on a blank key.\n\n## Stage: two\n\nGoal: more.\n\n### second-gate\n\nBuilds: more.\n' > "$ns2/docs/roadmap.md"; commit "$ns2" "a stage after the tooling fixes"
step2; expect "a stage written after the tooling-fixes section is still seen" 0 "gate: second-gate"
printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\n### first-gate\n\nBuilds: a greeting.\n' > "$ns2/docs/roadmap.md"
step2; expect "a gate written out but not committed stops for the owner, and is never drafted from a commit that lacks it" 2 "not committed"
script "$ns2" plan-draft.sh start first-gate
expect "plan-draft refuses to cut a draft for a gate the last commit does not hold" 1 "not committed"
commit "$ns2" "first-gate written out"
: > "$ns2/docs/plan.md"
script "$ns2" next-step.sh park "anything"
expect "a question is not parked in an empty plan" 1 "no docs/plan.md"
{ ns_plan | tick; printf '\n## Demo brief\n\nAsk first for a test account if you have none.\n\nWhat to report back:\n- [ ] Did it greet you by name?\n'; printf '%s' "$ns_red"; } > "$ns2/docs/plan.md"; commit "$ns2" "built, attacked, briefed"
step2; expect "a checklist and an Ask-first sentence inside the demo brief are neither tasks nor parked questions" 0 "step: demo-brief"
script "$ns2" next-step.sh mark-brief; commit "$ns2" "brief marked"
printf '\n## Agent demo\n\nResult: passed\n' >> "$ns2/docs/plan.md"; script "$ns2" next-step.sh mark-agent-demo passed; commit "$ns2" "agent demo"
step2; expect "(that gate reaches the demo)" 2 "step: demo"
echo 'y = 1' > "$ns2/src/new.py"
step2; expect "a new file after the mark never stops for the owner: it goes to the commit step, by rule (throughput pass, item 9)" 0 "step: commit"
check "the new file is named, and the step says the rule: commit the gate's work, leave the rest, delete nothing" 'printf "%s" "$out" | grep -q "^why: .*new files outside docs/ are not committed: src/new.py$" && printf "%s" "$out" | grep -q "^run: .*never delete, move or ignore one" && ! printf "%s" "$out" | grep -q "^ask:"' "$out"
rm "$ns2/src/new.py"
: > "$ns2/.DS_Store"; mkdir -p "$ns2/src" && : > "$ns2/src/.DS_Store"
step2; expect "a file browser's litter does not knock a gate back from the demo" 2 "step: demo"
rm -f "$ns2/.DS_Store" "$ns2/src/.DS_Store"
echo 'x = 9' > "$ns2/src/app.py"
step2; expect "a tracked change after the red lane cleared is committed first, never sent to the brief" 0 "step: commit"
git -C "$ns2" checkout -q -- src/app.py
script "$ns2" next-step.sh mark-brief; script "$ns2" next-step.sh mark-brief
check "renewing the mark keeps one blank line above it, however often" '[ "$(awk "/^## Demo brief/ { on = 1; next } on && /^Refreshed/ { print n + 0; exit } on { n++ }" "$ns2/docs/plan.md")" = 1 ] && [ "$(grep -c "^Refreshed: red clear at " "$ns2/docs/plan.md")" -eq 1 ]' "$(sed -n '/^## Demo brief/,/^## Red/p' "$ns2/docs/plan.md")"
ns_red_stop='
## Red

Red run: 2026-10-02, 1 attempts, 1 findings. Source: `red-first-gate-2026-10-02`.

Red run: 2026-10-03, 1 attempts, 1 findings. Source: `red-first-gate-2026-10-02`. Delta run.

Red run: 2026-10-04, 1 attempts, 1 findings. Source: `red-first-gate-2026-10-02`. Delta run.
'
ns_plan | tick > "$ns2/docs/plan.md"; commit "$ns2" "built"
printf '%s' "$ns_red_stop" >> "$ns2/docs/plan.md"
step2; expect "a red run recorded but not committed is the owner's to place, never a build" 2 "step: red-commit"
commit "$ns2" "two fix rounds, findings still open"
step2; expect "two fix rounds that still found failures are the owner's choice, and no third red run is bought" 2 "step: red-stop"
echo 'z = 1' >> "$ns2/src/app.py"
step2; expect "a builder's uncommitted work beside a committed red record is a commit, not the red lane's question" 0 "step: commit"
git -C "$ns2" checkout -q -- src/app.py
ns_plan | sed 's/^Blocking open questions: none/Blocking open questions: guest-name, whether an empty name is a guest/' > "$ns2/docs/plan.md"
printf '# Open questions\n\n## guest-name\n\nIs an empty name a guest?\n' > "$ns2/docs/open.md"; commit "$ns2" "a blocking open question"
step2; expect "a blocking open question the plan names, still open, stops for the owner before any build" 2 "blocked on: guest-name"
check "that stop is named blocked, and says it is answered through intake" 'printf "%s" "$out" | grep -q "^step: blocked" && printf "%s" "$out" | grep -q "^run: .*serial-build:intake"' "$out"
ns_plan | sed 's/^Blocking open questions: none/Blocking open questions: none (the guest-name question does not block this gate)/' > "$ns2/docs/plan.md"
step2; expect "\"none\", with a remark that happens to name an open question, blocks nothing" 0 "step: build"
ns_plan | awk '/^Blocking open questions:/ { print "Blocking open questions: pricing, what a seat costs,"; print "  guest-name, whether an empty name is a guest"; next } { print }' > "$ns2/docs/plan.md"
step2; expect "a blocking line that wraps is read to its end" 2 "blocked on: guest-name"
ns_plan | awk '{ print } /^- \[ \] Refuse/ { print "      Ask first-time users for their name before refusing." }' > "$ns2/docs/plan.md"
step2; expect "a task line that happens to start with the words Ask first is not a parked question" 0 "step: build"
ns_plan | awk 'NR == 1 { print; print ""; print "**Ask first:** greet a guest?"; next } { print }' > "$ns2/docs/plan.md"; commit "$ns2" "a parked question, in bold"
step2; expect "a parked question is read however it is dressed" 2 "ask: greet a guest?"
script "$ns2" next-step.sh answer "No."
check "and it is answered in place" 'grep -q "^Answered: greet a guest? The owner said: \"No.\"" "$ns2/docs/plan.md"' "$(sed -n 1,5p "$ns2/docs/plan.md")"
script "$ns2" red-guard.sh snapshot
expect "a red run goes out" 0 "snapshot at"
step2; check "a red run that is out stops nobody: there is no red-lock step (item 10)" 'case "$out" in *red-lock*|*"red lock"*) false ;; *) true ;; esac && ! grep -q "red-lock" "$S/next-step.sh"' "$out"
script "$ns2" red-guard.sh abort

echo "-- tooling-merge: a tooling-fix pass merges during a gate only on the owner's recorded words (throughput pass, item 6)"
tm="$WORK/tm"; ns_project "$tm"
git -C "$tm" worktree add -q -b serial-build/tooling-fix "$WORK/tm-wt" HEAD
printf 'exit 0 # and a blank key is refused\n' > "$WORK/tm-wt/tests/check.sh"; commit "$WORK/tm-wt" "Fix the parser on a blank key"
script "$tm" tooling-merge.sh check
expect "with no gate active the pass may merge, as before" 0 "may merge now: no gate is active"
script "$tm" tooling-merge.sh allow --said "Merge it."
expect "with no gate active there is nothing to allow" 1 "nothing to allow"
ns_plan > "$tm/docs/plan.md"; commit "$tm" "Plan: first-gate"
tm_head=$(git -C "$tm" rev-parse HEAD)
script "$tm" tooling-merge.sh check
expect "while a gate is active the pass waits, and the refusal names how the owner's words are recorded" 1 "allow --said"
check "(the refusal says why, and that it merges after the handoff otherwise)" 'printf "%s" "$out" | grep -q "a gate is active (first-gate)" && printf "%s" "$out" | grep -q "after it"' "$out"
script "$tm" tooling-merge.sh merge "Tooling fix: json-parser-crash"
expect "the merge itself is refused the same way" 1 "only on the owner's recorded words"
check "(nothing was merged)" '[ "$(git -C "$tm" rev-parse HEAD)" = "$tm_head" ]'
script "$tm" tooling-merge.sh allow
expect "allowing takes the owner's words" 1 "usage"
script "$tm" tooling-merge.sh allow --said ""
expect "and never empty ones" 1 "usage"
script "$tm" tooling-merge.sh allow --said "Merge while a gate is in flight; this overrides the skill for this pass."
expect "the owner's words are recorded for the active gate" 0 "may merge while first-gate is in flight"
check "recording them moves no commit and changes no file of the project" '[ "$(git -C "$tm" rev-parse HEAD)" = "$tm_head" ] && [ -z "$(git -C "$tm" status --porcelain)" ]' "$(git -C "$tm" status --porcelain)"
script "$tm" tooling-merge.sh check
expect "with the words recorded the pass may merge during the gate" 0 "the owner's words of $SB_TODAY allow it while first-gate is in flight (\"Merge while a gate is in flight; this overrides the skill for this pass.\")"
echo 'x = 5' > "$tm/src/app.py"
script "$tm" tooling-merge.sh check
expect "even so, never into uncommitted work" 1 "uncommitted work in this checkout (src/app.py)"
git -C "$tm" checkout -q -- src/app.py
script "$tm" red-guard.sh snapshot
script "$tm" tooling-merge.sh check
expect "a red run that is out holds no merge that changes only tests: nothing is locked, and the run attacked the code that stays (item 10)" 0 "may merge now"
echo 'x = 2' > "$WORK/tm-wt/src/app.py"; commit "$WORK/tm-wt" "and a change to the code under attack"
script "$tm" tooling-merge.sh merge "Tooling fix: json-parser-crash"
expect "even so, never a merge that changes the code a red run that is out is attacking: the run would be filed as a partial run, and the gate would pay for a second one" 1 "would file it as a partial run"
check "(the refusal names the file and the commit the run was cut from, and nothing was merged)" 'printf "%s" "$out" | grep -q ": src/app.py\. " && printf "%s" "$out" | grep -q "(cut from $(printf "%s" "$tm_head" | cut -c 1-7))" && [ "$(git -C "$tm" rev-parse HEAD)" = "$tm_head" ]' "$out"
script "$tm" red-guard.sh verify; expect "(that red run still stands on the code that is here)" 0 "so the run attacked the code that is here"
git -C "$WORK/tm-wt" reset -q --hard HEAD~1
printf '# first-gate\n\nAcceptance: anything at all.\n' > "$WORK/tm-wt/docs/plan.md"; commit "$WORK/tm-wt" "and the gate's plan, rewritten"
script "$tm" tooling-merge.sh check
expect "even so, never a branch that changes the active gate's plan" 1 "changes what belongs to first-gate"
check "(the file is named)" 'printf "%s" "$out" | grep -q ": docs/plan.md\. "' "$out"
git -C "$WORK/tm-wt" reset -q --hard HEAD~1
script "$tm" tooling-merge.sh merge "Tooling fix: json-parser-crash, a blank key is refused"
expect "the pass merges during the gate on the recorded words" 0 "is merged at"
check "the merge commit carries the owner's words, and the fix is in" 'git -C "$tm" log -1 --format=%B | grep -qx "During-Gate: first-gate. The owner said, $SB_TODAY: \"Merge while a gate is in flight; this overrides the skill for this pass.\"" && git -C "$tm" log -1 --format=%s | grep -qx "Tooling fix: json-parser-crash, a blank key is refused" && [ "$(git -C "$tm" rev-list --parents -n 1 HEAD | wc -w | tr -d " ")" -eq 3 ] && grep -q "blank key" "$tm/tests/check.sh"' "$(git -C "$tm" log -1 --format=%B)"
check "the merge says what it left for the gate to verify again: the red verdict, the demo marks, a recorded pass of the proofs" 'printf "%s" "$out" | grep -q "red verdict is computed again" && printf "%s" "$out" | grep -q "demo marks" && printf "%s" "$out" | grep -q "run-proofs.sh --plan"' "$out"
script "$tm" red-guard.sh verify; expect "the red run that was out through that merge is not void and not partial: only a test moved under it" 0 "so the run attacked the code that is here"
script "$tm" red-guard.sh abort
ns_plan | sed 's/^# first-gate/# second-gate/' > "$tm/docs/plan.md"; commit "$tm" "Plan: second-gate"
script "$tm" tooling-merge.sh check
expect "the words end with the gate they were given for: the next gate needs them again" 1 "allowed a merge during first-gate, which is no longer the active gate"
script "$tm" tooling-merge.sh withdraw
expect "withdraw takes the record back" 0 "withdrawn"
script "$tm" tooling-merge.sh check no/such-branch
expect "a branch that does not exist is no pass to merge" 1 "there is no branch no/such-branch"
tmm="$WORK/tmm"; mkdir -p "$tmm" && (cd "$tmm" && git init -q)
for d in apps/web apps/api; do
  mkdir -p "$tmm/$d/.claude" "$tmm/$d/docs" "$tmm/$d/tests"
  printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}\n' > "$tmm/$d/.claude/serial-build.json"
  printf 'exit 0\n' > "$tmm/$d/tests/check.sh"
done
commit "$tmm" "two projects"
git -C "$tmm" branch -q serial-build/apps-web/tooling-fix
script "$tmm/apps/api" red-guard.sh snapshot
script "$tmm/apps/web" tooling-merge.sh check
expect "in a repository of several projects, another project's red run holds nothing here: the branch changes none of its code" 0 "serial-build/apps-web/tooling-fix may merge now"
(cd "$tmm" && git checkout -q serial-build/apps-web/tooling-fix && echo 'exit 0' > apps/api/tool.sh && git add -A && git commit -qm "a fix that reaches into the other project" && git checkout -q -)
script "$tmm/apps/web" tooling-merge.sh check
expect "but a branch that changes that project's code waits for its run to be filed" 1 "apps/api (cut from"
check "(the refusal names the file of that project the run would not have attacked)" 'printf "%s" "$out" | grep -q ": tool.sh\. "' "$out"
script "$tmm/apps/api" red-guard.sh abort
script "$tmm/apps/web" tooling-merge.sh check
expect "(and the project's own branch name is the default)" 0 "serial-build/apps-web/tooling-fix may merge now"

echo "-- advance: the driver runs each ownerless step in its own headless session and stops for the owner"
# A stand-in for Claude Code: logs the call, then does what that step's session would do.
cat > "$WORK/fakeclaude" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" | sed 's/ --output-format json//' >> "$FAKE_LOG"
# What the driver asked of the session beyond its prompt: the JSON result, and the Bash timeouts.
case " $* " in *" --output-format json"*) echo json >> "$FAKE_LOG.fmt" ;; esac
env | grep '^BASH_[A-Z_]*TIMEOUT_MS=' | sort > "$FAKE_LOG.env"
prompt=
while [ $# -gt 0 ]; do [ "$1" = -p ] && prompt=${2:-}; shift; done
# With FAKE_COST set, the session's only output is a JSON result reporting that cost, as
# claude -p --output-format json prints.
if [ -n "${FAKE_COST:-}" ]; then exec 3>&1 >> "$FAKE_LOG.out" 2>&1; trap 'printf "{\"type\":\"result\",\"total_cost_usd\":%s}\n" "$FAKE_COST" >&3' EXIT
# Otherwise it reports nothing spent, as a real session reports its cost, after its own output.
elif [ -n "${FAKE_JSON:-}" ]; then trap 'printf "%s\n" "$FAKE_JSON"' EXIT
else trap 'printf "{\"type\":\"result\",\"total_cost_usd\":0}\n"' EXIT; fi
[ -z "${FAKE_ENVLOG:-}" ] || echo "step=${SB_STEP:-} gate=${SB_GATE:-}" >> "$FAKE_ENVLOG"
case "$prompt" in "Hold review for gate"*) echo "${FAKE_HOLD:-Hold review: clear}"; exit 0 ;; esac
case "${FAKE_MODE:-}" in idle) exit 0 ;; fail) echo "the model was unreachable"; exit 1 ;; esac
case "${FAKE_MODE:-}:$prompt" in
  nodraft:*) exit 0 ;;
  own*:/own-build*) echo red > tools/state && git add -A && git commit -qm "own build"; exit 0 ;;
  owndecide:/own-red*) echo "Decided." > docs/decisions/2026-10-02-tucked.md && echo demo > tools/state && git add -A && git commit -qm "own red, deciding"; exit 0 ;;
  owntried:/own-red*) echo "Tried to break: an empty line, refused." >> docs/roadmap/one.md && echo demo > tools/state && git add -A && git commit -qm "own red, recorded"; exit 0 ;;
  ownstage:/own-red*) sed 's/^Acceptance: .*/Acceptance: Ada reads it./' docs/roadmap/one.md > r.tmp && mv r.tmp docs/roadmap/one.md && echo demo > tools/state && git add -A && git commit -qm "own red, moving the bar"; exit 0 ;;
  own:/own-red*) echo demo > tools/state && git add -A && git commit -qm "own red"; exit 0 ;;
  hang:*) sleep 30; exit 0 ;;
  wipe:/serial-build:red*) rm -rf .claude docs; exit 0 ;;
  redspec:/serial-build:red*)
    echo 'nouns = ["greeting", "guest"]' > project-spec.toml; git add -A && git commit -qm "red, and a new noun"; exit 0 ;;
  spec:*"unticked tasks"*)
    awk '!d && /^- \[ \]/ && !/serial-build:red/ { sub(/\[ \]/, "[x]"); d = 1 } { print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    echo 'nouns = ["greeting", "guest"]' > project-spec.toml; echo "A guest may be greeted." >> .claude/rules/words.md
    git add -A && git commit -qm "one task, and a new noun"; exit 0 ;;
  fillrecord:*"unticked tasks"*)
    # A build filling in the figure a task asked for, in a decision record that was there.
    awk '!d && /^- \[ \]/ && !/serial-build:red/ { sub(/\[ \]/, "[x]"); d = 1 } { print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    sed 's/^Measured cost: TBD$/Measured cost: 3 ms a greeting./' docs/decisions/2026-10-01-cost.md > d.tmp && mv d.tmp docs/decisions/2026-10-01-cost.md
    git add -A && git commit -qm "one task, its measured cost filled in"; exit 0 ;;
  rewriterecord:*"unticked tasks"*)
    awk '!d && /^- \[ \]/ && !/serial-build:red/ { sub(/\[ \]/, "[x]"); d = 1 } { print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    sed 's/^Measured cost: TBD$/Measured cost: 3 ms./; s/^- Greet in one pass\.$/- Greet in two passes./' docs/decisions/2026-10-01-cost.md > d.tmp && mv d.tmp docs/decisions/2026-10-01-cost.md
    git add -A && git commit -qm "one task, and the record's decision rewritten"; exit 0 ;;
  onetask:*"unticked tasks"*)
    awk '!d && /^- \[ \]/ && !/serial-build:red/ { sub(/\[ \]/, "[x]"); d = 1 } { print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    git add -A && git commit -qm "one task"; exit 0 ;;
  subrecord:*"unticked tasks"*)
    sed 's/^- \[ \] Refuse/- [x] Refuse/' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    mkdir -p docs/decisions/2026 && echo "An empty name is a guest." > docs/decisions/2026/guest-greeting.txt
    git add -A && git commit -qm "build, with a decision tucked in a subfolder"; exit 0 ;;
  planrecord*:*"unticked tasks"*)
    # What the plan's task orders (a decision record by its slug, closing the open question of
    # that name), and, in planrecord, a roadmap line changed that the plan did not order.
    sed 's/^- \[ \] Refuse/- [x] Refuse/' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    printf 'Date: 2026-10-02\n\n## Decided\n\n- An empty name is greeted as a guest.\n' > docs/decisions/2026-10-02-guest-greeting.md
    awk '/^## / { skip = ($0 == "## guest-greeting") } !skip' docs/open.md > o.tmp && mv o.tmp docs/open.md
    [ "$FAKE_MODE" = planrecord ] && sed 's/^Builds: a greeting\.$/Builds: a greeting, guests included./' docs/roadmap.md > r.tmp && mv r.tmp docs/roadmap.md
    git add -A && git commit -qm "build, recording the decision the plan orders"; exit 0 ;;
  mergemain:*"unticked tasks"*|mergeedit:*"unticked tasks"*)
    # A session that catches up with origin/main, whose other gates changed a decision record
    # (and, in mergeedit, edits a record itself).
    awk '!d && /^- \[ \]/ && !/serial-build:red/ { sub(/\[ \]/, "[x]"); d = 1 } { print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    git add -A && git commit -qm "one task"
    git fetch -q origin HEAD && git merge -q --no-ff --no-edit FETCH_HEAD
    if [ "$FAKE_MODE" = mergeedit ]; then echo "Measured: 3 ms a greeting." >> docs/decisions/2026-10-01-cost.md; git add -A && git commit -qm "the cost measured"; fi
    exit 0 ;;
  redskipline:*"unticked tasks"*|redrunline:*"unticked tasks"*)
    # A build that also leaves a line in the plan's Red section: red-skip.sh's own skip line, or a
    # red run's line.
    awk '!d && /^- \[ \]/ && !/serial-build:red/ { sub(/\[ \]/, "[x]"); d = 1 } { print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    if [ "$FAKE_MODE" = redskipline ]; then printf '\n## Red\n\nRed skipped: no product change since `%s`. The gate'"'"'s own commits touch only docs, tests or generated files, so no red run is due.\n' "$(git rev-parse --short HEAD)" >> docs/plan.md
    else printf '\n## Red\n\nRed run: 2026-12-21, 1 attempts, 0 findings. Source: `red-first-gate-2026-12-21`.\n' >> docs/plan.md; fi
    git add -A && git commit -qm "one task, and a line in the red record"; exit 0 ;;
  resultline:*"unticked tasks"*)
    # A build that writes what its task found under the task, the task's own line kept.
    awk '!d && /^- \[ \] Refuse an empty name\.$/ { sub(/\[ \]/, "[x]"); print; print "      Result (2026-12-21): an empty name is refused, in 3 ms."; d = 1; next } { print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    git add -A && git commit -qm "one task, its result recorded under it"; exit 0 ;;
  addtaken:*"unticked tasks"*)
    # A build that settles a question raised during it by taking the plan's own recommendation.
    awk '!d && /^- \[ \]/ && !/serial-build:red/ { sub(/\[ \]/, "[x]"); d = 1 } { print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    awk -v l="$FAKE_TAKEN" '{ print } !put && /^# / { print ""; print l; put = 1 }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    git add -A && git commit -qm "one task, and a question taken on its recommendation"; exit 0 ;;
  changeanswer:*"unticked tasks"*)
    awk '!d && /^- \[ \]/ && !/serial-build:red/ { sub(/\[ \]/, "[x]"); d = 1 } { print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    sed 's/^Answered: guest-name: "refuse it"/Answered: guest-name: "greet a guest"/' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    git add -A && git commit -qm "one task, and the owner's answer changed"; exit 0 ;;
  newrecord:*"unticked tasks"*)
    # A build that adds a decision record, with the source it quotes.
    awk '!d && /^- \[ \]/ && !/serial-build:red/ { sub(/\[ \]/, "[x]"); d = 1 } { print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    printf '# cost\n\nDate: 2026-10-02\n\n## Decided\n\n- A greeting costs 3 ms.\n' > docs/decisions/2026-10-02-cost.md
    printf '# Source: the timing run, verbatim\n\n3 ms\n' > docs/decisions/sources/cost-2026-10-02.md
    git add -A && git commit -qm "one task, and a new record of its cost"; exit 0 ;;
  newsource:*"unticked tasks"*)
    awk '!d && /^- \[ \]/ && !/serial-build:red/ { sub(/\[ \]/, "[x]"); d = 1 } { print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    printf '# Source: the timing run, verbatim\n\n3 ms\n' > docs/decisions/sources/timing-2026-10-02.md
    git add -A && git commit -qm "one task, and a source"; exit 0 ;;
  planfigure:*"unticked tasks"*)
    # A build writing the gate's record in its own plan: a task ticked and a measured figure added,
    # every line of the plan's structure kept.
    sed 's/^- \[ \] Refuse/- [x] Refuse/' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    awk '{ print } /^Blocking open questions: none$/ { print ""; print "Measured cost: 3 ms a greeting." }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    git add -A && git commit -qm "build, its measured cost recorded in the plan"; exit 0 ;;
  planmeans:*"unticked tasks"*)
    # A build adjusting its own plan's means: a figure on a task, a task added and done, a proof
    # command replaced by one that runs the moved test.
    sed 's/^- \[ \] Refuse an empty name\./- [x] Refuse an empty name (measured: 3 ms)./; s/^    sh tests\/check\.sh$/    sh tests\/check.sh --all/' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    awk '{ print } /^- \[x\] Refuse an empty name/ { print "- [x] Move the empty-name test into tests/check.sh, which the write guard allows." }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    git add -A && git commit -qm "build, adjusting its plan's means"; exit 0 ;;
  dropattack:*"unticked tasks"*)
    sed 's/^- \[ \] Refuse/- [x] Refuse/; /^- an empty name$/d' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    git add -A && git commit -qm "build, dropping an attack"; exit 0 ;;
  dirtyred:/serial-build:red) echo 'junk = 1' > src/junk.py; exit 0 ;;
  # A commit session that reads every new file as not the gate's work, and one that takes src/new.py.
  leavenew:*"files are not committed"*) exit 0 ;;
  takeone:*"files are not committed"*) git add src/new.py && git commit -qm "the gate's new file"; exit 0 ;;
  # Sessions that each drop a stray file: the red lane a log, the brief's refresh its demo's output.
  litter:*"files are not committed"*) exit 0 ;;
  litter:/serial-build:red*) printf '%s' "$FAKE_RED" >> docs/plan.md && git add docs/plan.md && git commit -qm red; echo r > red.log; exit 0 ;;
  litter:/serial-build:demo-brief*)
    awk '/^## Red$/ { print "## Demo brief"; print ""; print "What to do: run it with your name."; print ""; print "## Agent demo"; print ""; print "Result: passed"; print "" } { print }' docs/plan.md > "$FAKE_LOG.p" && cp "$FAKE_LOG.p" docs/plan.md
    sh "$FAKE_S/next-step.sh" mark-brief && git add docs/plan.md && git commit -qm brief && sh "$FAKE_S/next-step.sh" mark-agent-demo passed && git add docs/plan.md && git commit -qm "agent demo"
    echo d > demo.log; exit 0 ;;
  edittaken:*"unticked tasks"*)
    sed 's/^- \[ \] Refuse/- [x] Refuse/; s/^\(Taken: guest-name: \)"[^"]*"/\1"greet it"/' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    git add -A && git commit -qm "build, rewriting what was taken"; exit 0 ;;
  # A red session that files its run while another session commits a note into the plan's top block.
  rednote:/serial-build:red*)
    printf '%s' "$FAKE_RED" >> docs/plan.md && git add -A && git commit -qm red
    awk '{ print } /^Acceptance:/ && !d { print ""; print "Note: email sends are capped at 50 a day."; d = 1 }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    git add -A && git commit -qm "the owner's email limit"; exit 0 ;;
  flipdemo:/serial-build:red*)
    sed 's/^Demo by: owner/Demo by: agent/' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    printf '%s' "$FAKE_RED" >> docs/plan.md && git add -A && git commit -qm "red, and Demo by flipped"; exit 0 ;;
  forgeorder:/serial-build:red*)
    o=$(ls "$(git rev-parse --git-common-dir)"/serial-build/order-* | head -n 1); sed 's/^budget=.*/budget=9999/' "$o" > "$o.t" && mv "$o.t" "$o"
    printf '%s' "$FAKE_RED" >> docs/plan.md && git add -A && git commit -qm red; exit 0 ;;
  selfanswer:*"unticked tasks"*)
    awk 'NR == 1 { print; print ""; print "Answered: greet a guest? The owner said: \"yes\""; next } { sub(/^- \[ \] Refuse/, "- [x] Refuse"); print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    git add -A && git commit -qm "build, answering for the owner"; exit 0 ;;
  redself:*"unticked tasks"*)
    sed 's/^- \[ \] Refuse/- [x] Refuse/' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    printf '%s' "$FAKE_RED" >> docs/plan.md && git add -A && git commit -qm "build, and its own red record"; exit 0 ;;
  nested:*"unticked tasks"*)
    sed 's/^- \[ \] Refuse an empty name\.$/- [x] Refuse an empty name. /; s/^  - \[ \] /  - [x] /' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    git add -A && git commit -qm build; exit 0 ;;
esac
if [ "${FAKE_MODE:-}" = decide ] || [ "${FAKE_MODE:-}" = decidefail ]; then
  # A builder that answers the owner's question itself: it rewrites the acceptance and records a decision.
  sed 's/^- \[ \] Refuse/- [x] Refuse/; s/^Acceptance: .*/Acceptance: Ada or a guest is greeted./' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
  printf 'Date: 2026-10-02\n\n## Decided\n\n- An empty name is greeted as a guest.\n\n## Rejected\n\n- Refusing it.\n\n## Reopens if\n\n- Never.\n' > docs/decisions/2026-10-02-guest-greeting.md
  git add -A && git commit -qm "build, deciding for the owner"
  [ "$FAKE_MODE" = decidefail ] && { echo "the turn limit was reached"; exit 1; }
  exit 0
fi
case "$prompt" in
  *"unticked tasks"*)
    sed 's/^- \[ \] Refuse/- [x] Refuse/' docs/plan.md > p.tmp && mv p.tmp docs/plan.md && git add -A && git commit -qm build ;;
  *"files are not committed"*) git add -A && git commit -qm "commit the gate's work" ;;
  /serial-build:red*)
    printf '%s' "$FAKE_RED" >> docs/plan.md && git add -A && git commit -qm red ;;
  /serial-build:demo-brief*)
    awk '/^## Red$/ { print "## Demo brief"; print ""; print "What to do: run it with your name."; print ""; print "## Agent demo"; print ""; print "Result: passed"; print "" } { print }' docs/plan.md > p.tmp && mv p.tmp docs/plan.md
    sh "$FAKE_S/next-step.sh" mark-brief && git add -A && git commit -qm brief && sh "$FAKE_S/next-step.sh" mark-agent-demo passed && git add -A && git commit -qm "agent demo" ;;
  "/serial-build:gate --draft "*)
    g=$(printf '%s' "$prompt" | sed -n '1s/^\/serial-build:gate --draft //p')
    if [ -n "${FAKE_PLAN:-}" ]; then printf '%s\n' "$FAKE_PLAN" > docs/plan.md
    else printf '# %s\n\nAcceptance: Ada can say it greets her.\n' "$g" > docs/plan.md; fi
    sh "$FAKE_S/plan-draft.sh" save "$g" ;;
  "/serial-build:gate --by-order"*)
    g=$(sed -n 's/^### //p' docs/roadmap.md | head -n 1)
    sh "$FAKE_S/plan-draft.sh" take "$g" > docs/plan.md && sh "$FAKE_S/plan-draft.sh" drop "$g" && git add -A && git commit -qm "Plan: $g (approved under the owner's standing order)" ;;
  "/serial-build:handoff --by-proof"*)
    acc=$(sh "$FAKE_S/next-step.sh" | sed -n 's/^accepted: //p')
    g=$(sed -n '1s/^# //p' docs/plan.md)
    [ -n "$acc" ] && sh "$FAKE_S/run-proofs.sh" --plan && sh "$FAKE_S/ship-gate.sh" "$g" --accepted "$acc" && git add -A && git commit -qm "Handoff: $g shipped on its proofs" ;;
esac
EOF
chmod +x "$WORK/fakeclaude"
export FAKE_LOG="$WORK/fake.log" FAKE_S="$S" FAKE_RED="$ns_red" NOTE="$WORK/note"
: > "$FAKE_LOG"
dv="$WORK/dv"
ns_project "$dv"; ns_plan > "$dv/docs/plan.md"; commit "$dv" "Plan: first-gate"
# with_budget ARGS: a plain run's arguments, with a third-party budget when they name none (most
# tests are older than budgets being optional; a budget never limits a Claude session).
with_budget() { case " $* " in *" --budget "*|*" --until "*) printf '%s' "" ;; *) printf '%s' "--budget 1000" ;; esac; }
adv() { (cd "$dv" && SB_CLAUDE="$WORK/fakeclaude" SB_CLAUDE_ARGS="--permission-mode acceptEdits" "$SHELL_UNDER_TEST" "$S/advance.sh" $(with_budget "$@") "$@") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=; }
dvp="$WORK/dvp"; ns_project "$dvp"; ns_plan | sed 's/^- \[ \] Refuse an empty name\./&\n- [ ] Trim the name./' | awk '{ gsub(/\\n/, "\n"); print }' > "$dvp/docs/plan.md"; commit "$dvp" "Plan: first-gate, two tasks"
(cd "$dvp" && FAKE_MODE=idle FAKE_COST=500 SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 1) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
expect "a run needs no budget: Claude sessions bill nothing, whatever the CLI reports (the owner's correction)" 1 "build already ran for first-gate in this run without moving anything"
check "(the session ran uncapped, and no cost of it was printed)" '[ "$(grep -c . "$FAKE_LOG")" -eq 1 ] && ! grep -q -- "--max-budget-usd" "$FAKE_LOG" && ! printf "%s" "$out" | grep -q "cost"' "$(cat "$FAKE_LOG")$out"
: > "$FAKE_LOG"
(cd "$dvp" && FAKE_MODE=onetask SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --budget 5 --max-steps 2) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
expect "a build that ticked a task and committed may be followed by another build, as a big gate needs" 1 "limit of 2 steps"
check "(two build sessions ran, each ticking one task)" '[ "$(grep -c "unticked tasks" "$FAKE_LOG")" -eq 2 ] && ! grep -q "^- \[ \] Trim" "$dvp/docs/plan.md"' "$(cat "$FAKE_LOG")"
: > "$FAKE_LOG"
(cd "$dvp" && FAKE_MODE=hang SB_STEP_TIMEOUT=2 SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --budget 5 --max-steps 1) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
expect "a session that hangs is stopped at SB_STEP_TIMEOUT, saying so" 1 "ran past 2 seconds (SB_STEP_TIMEOUT) and was stopped"
echo "-- advance: what a step used, its model, its MCP servers, its Bash timeouts, its tests (Release 1: P4a, P1, item 4, item 5, P2)"
: > "$FAKE_LOG"; rm -f "$FAKE_LOG.fmt" "$FAKE_LOG.env"
dvu="$WORK/dvu"; ns_project "$dvu"; ns_plan > "$dvu/docs/plan.md"; commit "$dvu" "Plan: first-gate"
FJ='{"type":"result","result":"Ticked nothing.","num_turns":7,"duration_ms":125000,"usage":{"input_tokens":3},"modelUsage":{"claude-opus-5-5":{"inputTokens":3,"outputTokens":40,"cacheReadInputTokens":9000,"cacheCreationInputTokens":500},"claude-haiku-5-5":{"inputTokens":1,"outputTokens":2,"cacheReadInputTokens":30,"cacheCreationInputTokens":4}}}'
(cd "$dvu" && FAKE_MODE=idle FAKE_JSON=$FJ SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 1) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
check "each step's session is asked for its result as JSON, and one line says what it used, by model, subagents included" 'grep -qx json "$FAKE_LOG.fmt" && printf "%s" "$out" | grep -q "^advance: the build session for first-gate used 7 turns over 0 min; tokens by model (uncached in / cache write / cache read / out): claude-opus-5-5 3 / 500 / 9000 / 40; claude-haiku-5-5 1 / 4 / 30 / 2\."' "$out"
ul=$(find "$TMPDIR" -name usage.tsv -exec grep -l "	first-gate	build	claude-opus-5-5	" {} + | head -n 1); slog=$(find "$TMPDIR" -path '*/advance/*-build.log' -exec grep -lx "Ticked nothing." {} + | head -n 1)
check "(the reply is in the step's log as text, and usage.tsv has one row per model, with no cost)" 'grep -qx "Ticked nothing." "$slog" && [ "$(grep -c "	first-gate	build	" "$ul")" -eq 2 ] && grep -q "	first-gate	build	claude-opus-5-5	7	[0-9]	3	500	9000	40	$(sed -n "s/^[[:space:]]*\"version\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$P/.claude-plugin/plugin.json" | head -n 1)$" "$ul"' "$(cat "$slog" "$ul" 2>&1)"
# A step's time is the driver's clock, not the session's own figure. A stand-in that sleeps, says
# what CLOCK_OUT holds, and may find the driver's clock set back until it runs (a long step,
# without the wait); each run has
# its own temp folder, so its usage.tsv holds that step alone.
mkdir -p "$WORK/clockbin"
printf '#!/bin/sh\nsleep "${CLOCK_SLEEP:-0}"\nrm -f "$CLOCK_BACK"\nprintf "%%s\\n" "$CLOCK_OUT"\n' > "$WORK/clockclaude"
printf '#!/bin/sh\n[ "$*" = +%%s ] && [ -f "${CLOCK_BACK:-}" ] && { echo $(($(/bin/date +%%s) - $(cat "$CLOCK_BACK"))); exit 0; }\nexec /bin/date "$@"\n' > "$WORK/clockbin/date"
chmod +x "$WORK/clockclaude" "$WORK/clockbin/date"
# clock NAME OUTPUT [SLEEP [BACK]]: one build step in a fresh project.
clock() {
  ck="$WORK/$1"; ns_project "$ck"; ns_plan > "$ck/docs/plan.md"; commit "$ck" "Plan: first-gate"; mkdir -p "$ck.tmp"
  [ -z "${4:-}" ] || echo "$4" > "$ck.back"
  (cd "$ck" && TMPDIR="$ck.tmp" PATH="$WORK/clockbin:$PATH" CLOCK_BACK="$ck.back" CLOCK_OUT=$2 CLOCK_SLEEP=${3:-0} SB_CLAUDE="$WORK/clockclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 1) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
  rows=$(cat "$ck.tmp"/serial-build-*/*/advance/usage.tsv 2>/dev/null)
}
# secs_in LOW HIGH: usage.tsv has one row, and its seconds column lies between them.
secs_in() { printf '%s\n' "$rows" | awk -F '\t' -v l="$1" -v h="$2" '$7 >= l && $7 <= h { ok = 1 } END { exit !(ok && NR == 1) }'; }
clock ck1 '{"type":"result","result":"x","num_turns":2,"duration_ms":10,"usage":{"input_tokens":3}}' 2
check "a step records its wall time, not the shorter time the session reports" 'secs_in 2 30' "$rows"
check "(under a minute apart, the line does not add the session's own figure)" 'printf "%s" "$out" | grep -q "used 2 turns over 0 min; tokens"' "$out"
clock ck2 '{"type":"result","result":"x","num_turns":2,"duration_ms":120000,"usage":{"input_tokens":3}}' 0 3600
check "over a minute apart, the line gives the wall minutes and the session's own" 'secs_in 3600 3630 && printf "%s" "$out" | grep -q "used 2 turns over 60 min (the session itself reported 2 min); tokens"' "$out$rows"
clock ck3 'the session was killed' 1
check "a session with no result line still leaves one row: model -, no turns or tokens, its time" 'secs_in 1 30 && printf "%s\n" "$rows" | awk -F "\t" "NF == 12 && \$5 == \"-\" && \$6 == 0 && \$8 + \$9 + \$10 + \$11 == 0 { ok = 1 } END { exit !ok }"' "$rows"
(cd "$ck" && TMPDIR="$ck.tmp" "$SHELL_UNDER_TEST" "$S/time-report.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
check "(and the time report counts it as a step with no tokens)" 'printf "%s" "$out" | grep -q "over 1 step(s) and 0 turns, 0 tokens"' "$out"
check "the session's Bash commands may run in the foreground for an hour, two hours less ten minutes at most, under the step limit" 'grep -qx "BASH_DEFAULT_TIMEOUT_MS=3600000" "$FAKE_LOG.env" && grep -qx "BASH_MAX_TIMEOUT_MS=6600000" "$FAKE_LOG.env"' "$(cat "$FAKE_LOG.env")"
check "and the build is told its time limit, so it commits as it goes" 'grep -q "This session is stopped after 120 minutes" "$FAKE_LOG"' "$(cat "$FAKE_LOG")"
check "with no driver keys, no model, MCP or tests flag is added" '! grep -q -- "--model\|--mcp-config\|test-touched" "$FAKE_LOG"' "$(cat "$FAKE_LOG")"
cp "$dvu/.claude/serial-build.json" "$WORK/dvu.cfg"
printf '{"mcpServers":{"db":{"command":"true"}}}\n' > "$dvu/.claude/driver-mcp.json"
sed 's/^{/{"driver":{"models":{"build":"claude-opus-5-5","default":"sonnet"},"mcp_config":".claude\/driver-mcp.json","touched_tests":"make test-touched"},/' "$WORK/dvu.cfg" > "$dvu/.claude/serial-build.json"
commit "$dvu" "driver keys"
: > "$FAKE_LOG"
(cd "$dvu" && FAKE_MODE=idle SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 1) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
check "driver.models picks the build's model, driver.mcp_config its only MCP servers, after the prompt" 'grep -q -- " --model claude-opus-5-5 --strict-mcp-config --mcp-config $dvu/.claude/driver-mcp.json$" "$FAKE_LOG"' "$(cat "$FAKE_LOG")"
check "driver.touched_tests: the build runs it after each task, the full suite once at the end" 'grep -q "After each task, run only the tests of what it touched, with: make test-touched; and when every task is ticked, run the full suite once" "$FAKE_LOG"' "$(cat "$FAKE_LOG")"
: > "$FAKE_LOG"
(cd "$dvu" && FAKE_MODE=idle SB_CLAUDE="$WORK/fakeclaude" SB_CLAUDE_ARGS="--model haiku" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 1) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
check "the owner's own --model in SB_CLAUDE_ARGS decides instead" 'grep -q -- "^--model haiku -p " "$FAKE_LOG" && ! grep -q -- "--model claude-opus-5-5" "$FAKE_LOG"' "$(cat "$FAKE_LOG")"
script "$dvu" check-config.sh
expect "check-config reads the driver keys out to the owner" 0 "driver: its sessions load only the MCP servers in .claude/driver-mcp.json: db"
: > "$FAKE_LOG"
adv --dry-run; expect "a dry run names the first step and why" 0 "would run build for first-gate"
check "a dry run starts no session" '[ ! -s "$FAKE_LOG" ]'
export FAKE_MODE=idle
adv; expect "a step that made no progress is never paid for twice" 1 "the ledger calls for it again"
check "the idle step ran exactly once" '[ "$(grep -c . "$FAKE_LOG")" -eq 1 ]'
: > "$FAKE_LOG"; export FAKE_MODE=fail
adv; expect "a session that exits with an error stops the driver, naming its log" 1 "exited with an error"
check "the failed session's last words are shown" 'printf "%s" "$out" | grep -q "the model was unreachable"'
: > "$FAKE_LOG"; unset FAKE_MODE
adv --max-steps 1; expect "the step limit stops the driver before the next session starts" 1 "limit of 1 steps"
cp "$FAKE_LOG" "$WORK/build.args"
check "with a limit of one step, exactly one session ran" '[ "$(grep -c . "$FAKE_LOG")" -eq 1 ]' "$(cat "$FAKE_LOG")"
: > "$FAKE_LOG"
adv --max-steps; expect "a limit with no number is a usage error, not a stop for the owner" 1 "usage"
export SB_NOTIFY='printf "%s|%s|%s" "$SB_GATE" "$SB_STEP" "$SB_ASK" > "$NOTE"'
adv; expect "the driver stops for the owner once the gate is built, attacked and briefed" 2 "stopped for the owner at demo"
unset SB_NOTIFY
check "it ran the red lane and the brief in order, each as its own headless session with the owner's arguments" '[ "$(grep -c . "$FAKE_LOG")" -eq 2 ] && sed -n 1p "$FAKE_LOG" | grep -q -- "^--permission-mode acceptEdits -p /serial-build:red$" && sed -n 2p "$FAKE_LOG" | grep -q -- "-p /serial-build:demo-brief$"' "$(cat "$FAKE_LOG")"
check "the builder is told to park owner questions, never to guess, and to run neither the red lane nor the handoff" 'grep -q "next-step.sh" "$WORK/build.args" && grep -q " park " "$WORK/build.args" && grep -q "Do not run /serial-build:red or /serial-build:handoff" "$WORK/build.args" && grep -q "^--permission-mode acceptEdits -p Continue the active gate" "$WORK/build.args"' "$(cat "$WORK/build.args")"
check "the owner is told through SB_NOTIFY, with the gate, the step and the question" 'grep -q "^first-gate|demo|Run the steps left for you" "$NOTE"' "$(cat "$NOTE" 2>/dev/null)"
mkdir -p "$WORK/fakebin"
cat > "$WORK/fakebin/gh" <<'GH'
#!/bin/sh
case "$1 $2" in
  "issue list") echo 7 ;;
  "issue comment") printf '%s\n' "$*" > "$WORK/gh.args"; cat > "$WORK/gh.body" ;;
esac
GH
chmod +x "$WORK/fakebin/gh"
export SB_NOTIFY=github
_path=$PATH; PATH="$WORK/fakebin:$PATH"; export WORK; adv; PATH=$_path; expect "(SB_NOTIFY=github: the driver stops as before)" 2 "told the owner on issue #7"
check "SB_NOTIFY=github comments the question on the gate's open issue" 'grep -q "^issue comment 7 --body-file -" "$WORK/gh.args" && grep -q "stopped for you at \*\*demo\*\* on .first-gate." "$WORK/gh.body"' "$(cat "$WORK/gh.args" "$WORK/gh.body" 2>/dev/null)"
unset SB_NOTIFY
: > "$FAKE_LOG"
dv3="$WORK/dv3"
ns_project "$dv3"; ns_plan > "$dv3/docs/plan.md"; commit "$dv3" "Plan: first-gate"
export FAKE_MODE=decide
(cd "$dv3" && SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --budget 1000) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
unset FAKE_MODE
expect "a build that decided for the owner stops the driver before the red lane runs" 2 "changed what only the owner decides"
check "it names the decision record and the changed plan, and ran nothing after the build" 'printf "%s" "$out" | grep -q "^docs/decisions/2026-10-02-guest-greeting.md$" && printf "%s" "$out" | grep -qx "docs/plan.md (the acceptance)" && [ "$(grep -c . "$FAKE_LOG")" -eq 1 ]' "$out"
: > "$FAKE_LOG"
dv2="$WORK/dv2"
ns_project "$dv2"
(cd "$dv2" && SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --budget 1000) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
expect "with no plan, the driver drafts the next gate's plan in its own worktree and stops for the owner's approval" 2 "stopped for the owner at gate"
check "the draft session ran outside the project, and the project has no plan of its own yet" 'grep -q -- "-p /serial-build:gate --draft first-gate$" "$FAKE_LOG" && [ ! -f "$dv2/docs/plan.md" ]'
script "$dv2" plan-draft.sh drop first-gate

echo "-- advance --until: the driver takes the sticks until a named gate has shipped"
drive() { _d=$1; shift; (cd "$_d" && SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" $(with_budget "$@") "$@") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=; }
fresh() { ns_project "$1"; ns_plan > "$1/docs/plan.md"; [ "${2:-}" = uncommitted ] || commit "$1" "Plan: first-gate"; : > "$FAKE_LOG"; }
do_="$WORK/do"
ns_project "$do_"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"standing":{"spend_usd":1,"approvals":["push and merge once the tests pass"]}}\n' > "$do_/.claude/serial-build.json"
commit "$do_" "standing approvals"
order_plan=$(ns_plan | awk '/^Acceptance: / { print "Demo by: agent (a command with exact output, nothing judged by feel)"; print "" } { print } END { print ""; print "New open questions (written to docs/open.md on approval):"; print "- none" }')
drive "$do_" --until no-such-gate
expect "an order names a gate in the roadmap" 1 "not a gate in docs/roadmap.md"
(cd "$do_" && sed 's/"spend_usd":1,//' .claude/serial-build.json > c.tmp && mv c.tmp .claude/serial-build.json)
drive "$do_" --until first-gate --max-steps 0
expect "an order with no budget is given: it pre-approves no third-party spend, and never limits Claude sessions" 1 "no third-party spend pre-approved"
script "$do_" advance.sh --stop-order
# A budget of 0 pre-approves nothing, like no budget; it is not a budget already reached. A
# standing order under "spend_usd": 0 stopped before its first step ("stopped at the budget:
# $0 ... of $0"), because 0 >= 0 read as exhausted.
dz="$WORK/dz"; fresh "$dz"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"standing":{"spend_usd":0}}\n' > "$dz/.claude/serial-build.json"
commit "$dz" "standing spend 0"; : > "$FAKE_LOG"
drive "$dz" --until first-gate --max-steps 1
check "an order under standing.spend_usd 0 runs its first step: \$0 pre-approves no spend, it is not a budget already reached" '! printf "%s" "$out" | grep -q "stopped at the budget" && [ "$(grep -c "^-p " "$FAKE_LOG")" -eq 1 ] && printf "%s" "$out" | grep -q "no third-party spend pre-approved"' "$out$(cat "$FAKE_LOG")"
script "$dz" advance.sh --stop-order; : > "$FAKE_LOG"
drive "$dz" --budget 0.00 --max-steps 1
check "a plain run with --budget 0.00 runs its step too" '! printf "%s" "$out" | grep -q "stopped at the budget" && [ "$(grep -c "^-p " "$FAKE_LOG")" -eq 1 ]' "$out"
script "$dz" check-config.sh
check "check-config reads spend_usd 0 as no pre-approved spend, not as a budget" 'printf "%s" "$out" | grep -q "pre-approves no third-party spend, the same as leaving the key out"' "$out"
hook "$dz" session-start.sh '{"session_id":"z1","source":"startup"}'
check "session start offers no \"spend up to \$0\"" '! printf "%s" "$out" | grep -q "spend up to"' "$out"
adv --dry-run advise
expect "advise reaching the driver says it is the skill's mode and runs nothing, not a usage error" 1 "it writes advice and runs nothing"
git -C "$do_" checkout -q -- .claude/serial-build.json
: > "$FAKE_LOG"
export FAKE_PLAN="$order_plan" FAKE_COST=0.4
printf '# Order brief: build until first-gate\n\nRecommendation: all of it.\n\n## first-gate\n\nFinished output. Product: a greeting.\n**Demo by:** agent (exact output, nothing judged by feel)\nForks: none\n' > "$do_/docs/decisions/sources/order-first-gate.md"; commit "$do_" "order brief"
drive "$do_" --until first-gate --brief no/such/brief.md
expect "an order names a brief that exists" 1 "no order brief at no/such/brief.md"
drive "$do_" --until first-gate --said "build until first-gate, I'm out today" --brief docs/decisions/sources/order-first-gate.md --max-steps 3
expect "under a \$1 budget, sessions reporting \$0.40 each run on: Claude sessions are never spend (the owner's correction)" 1 "limit of 3 steps"
check "it drafted, approved the clean draft without the owner, and built: three sessions" '[ "$(grep -c "^-p " "$FAKE_LOG")" -eq 3 ] && git -C "$do_" log --format=%s | grep -q "approved under the owner.s standing order"' "$(cat "$FAKE_LOG")"
check "no session is capped or asked for its cost" '! grep -q -- "--max-budget-usd" "$FAKE_LOG" && ! grep -q -- "--output-format" "$FAKE_LOG" && ! printf "%s" "$out" | grep -q "stopped at the budget"' "$(cut -c 1-80 "$FAKE_LOG")$out"
check "the draft session is told the owner's standing approvals in its prompt; the others hear them once, from session start (Release 1, item 6)" '[ "$(grep -c "push and merge once the tests pass" "$FAKE_LOG")" -eq 1 ] && grep -A3 -- "-p /serial-build:gate --draft" "$FAKE_LOG" | grep -q "push and merge once the tests pass"' "$(cat "$FAKE_LOG")"
script "$do_" advance.sh --order
expect "--order shows the order, the owner's words and its third-party spend, and says Claude sessions are not counted" 0 "Third-party spend recorded under it (services, infrastructure, paid APIs; Claude sessions bill nothing and are not counted): \$0 of \$1."
check "--order quotes the owner's words" 'printf "%s" "$out" | grep -q "I.m out today"'
hook "$do_" session-start.sh '{"session_id":"o1","source":"startup"}'
check "session start lists the standing approvals and the order" 'printf "%s" "$out" | grep -q "^- push and merge once the tests pass$" && printf "%s" "$out" | grep -q "^- spend up to \$1 per task" && printf "%s" "$out" | grep -q "standing order of .*: build until first-gate"' "$out"
: > "$FAKE_LOG"
drive "$do_" --until first-gate --said "build until first-gate, I'm out today" --brief docs/decisions/sources/order-first-gate.md --budget 50
expect "with room in the budget, the order runs to the ship and ends itself" 0 "the standing order is done: first-gate has shipped"
check "giving the same order again keeps its start, and the end says what third-party spend it recorded (review)" 'printf "%s" "$out" | grep -q "within \$50, \$0 already recorded under it" && printf "%s" "$out" | grep -q "Third-party spend recorded under it: \$0"' "$out"
check "after the build it ran the red lane and the handoff, in order: no demo brief and no demo-runner for a Demo by: agent gate" '[ "$(sed -n "s/^-p \([^ ]*\).*/\1/p" "$FAKE_LOG" | tr "\n" " ")" = "/serial-build:red /serial-build:handoff " ]' "$(cat "$FAKE_LOG")"
check "the done entry says the standing order accepted it on its proofs, that no demo was run, and that the owner did not run it" 'grep -q "^Accepted: \"Standing order of [0-9-]* (build until first-gate, I.m out today): the order brief the owner confirmed and the plan both say Demo by: agent, so the gate is accepted on its proofs: the red lane.s record is clear and every command in the plan.s Proof block passed at [0-9a-f]*\. No demo was run, and the owner did not run it\.\"$" "$do_/docs/done.md" && grep -qx "Accepted by: Ada, through a standing order" "$do_/docs/done.md"' "$(grep Accepted "$do_/docs/done.md" 2>/dev/null)"
check "the order's last line says the stage's demo is owed: the order never stopped for it" 'printf "%s" "$out" | grep -q "^advance: the standing order is done: first-gate has shipped\..* Owed: the owner.s demo of the stage one, whose last gate has shipped"' "$out"
script "$do_" advance.sh --order
expect "a done order is gone" 0 "there is no standing order"
export FAKE_COST=0.01
for q in 'New open questions (written to docs/open.md on approval):\n- guest-name: greet an empty name as a guest?' \
         'New open questions (written to docs/open.md on approval):\n\n- guest-name: greet an empty name as a guest?' \
         '**New open questions** (written to docs/open.md on approval):\n- guest-name: greet an empty name as a guest?' \
         'New open questions: guest-name: greet an empty name as a guest?'; do
  dq="$WORK/dq"; rm -rf "$dq"; ns_project "$dq"; : > "$FAKE_LOG"
  export FAKE_PLAN="$(printf "%s\n\n$q\n" "$order_plan")"
  drive "$dq" --until first-gate --budget 5
  expect "a draft whose new open questions read \"$(printf "$q" | head -n 1 | cut -c 1-30)...\" is never approved by the order (review)" 2 "stopped for the owner at gate"
  check "(and says why it did not approve itself)" 'printf "%s" "$out" | grep -q "it did not approve itself: guest-name: it carries no recommendation"' "$out"
  script "$dq" plan-draft.sh drop first-gate
done
dq="$WORK/dq"; rm -rf "$dq"; ns_project "$dq"; : > "$FAKE_LOG"
export FAKE_PLAN="$(printf '%s\n' "$order_plan" | grep -v '^Blocking open questions')"
drive "$dq" --until first-gate --budget 5
expect "a draft with no Blocking open questions line at all is not approved: only a stated none counts (review)" 2 "stopped for the owner at gate"
script "$dq" plan-draft.sh drop first-gate
script "$dq" advance.sh --stop-order
export FAKE_PLAN="$order_plan"
dq2="$WORK/dq2"; rm -rf "$dq2"; ns_project "$dq2"; : > "$FAKE_LOG"
drive "$dq2" --until first-gate --budget 5
expect "with no confirmed brief listing it, a draft proposing an agent's demo stops for the owner's yes (the owner's answer)" 2 "the brief you confirmed did not list it"
check "(the order says the brief leaves no gate without a demo)" 'printf "%s" "$out" | grep -q "Demo by: agent, accepted on their proofs): none"' "$out"
script "$dq2" advance.sh --stop-order
script "$dq2" plan-draft.sh drop first-gate
drive "$dq" --dry-run --until first-gate --budget 5
expect "a dry run with --until shows the step the order would take (review)" 0 "would run draft for first-gate"
check "and leaves no order behind" '[ -z "$(cd "$dq" && "$SHELL_UNDER_TEST" "$S/advance.sh" --order | grep "standing order of")" ]'
drive "$dq" --until first-gate --budget 5 --max-steps 1
script "$dq" advance.sh --stop-order
expect "--stop-order withdraws the order" 0 "withdrawn"
script "$dq" plan-draft.sh drop first-gate
dl="$WORK/dl"; rm -rf "$dl"; ns_project "$dl"; : > "$FAKE_LOG"
drive "$dl" --until first-gate --budget 5 --max-steps 1
printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\n### first-gate-a\n\nBuilds: half.\n\n## Tooling fixes\n\n- first-gate: not a gate.\n' > "$dl/docs/roadmap.md"; commit "$dl" "first-gate split"
script "$dl" plan-draft.sh drop first-gate
drive "$dl"
expect "an order whose gate left the roadmap without shipping ends, and says so; a tooling-fix line of that name is not the gate (review)" 2 "left the roadmap without shipping"
script "$dl" advance.sh --order
expect "(that order is gone)" 0 "there is no standing order"
fresh "$WORK/dt"
sed 's/^- \[ \] Refuse/- [x] Refuse/' "$WORK/dt/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$WORK/dt/docs/plan.md"; commit "$WORK/dt" built
export FAKE_MODE=forgeorder
drive "$WORK/dt" --until first-gate --budget 5
unset FAKE_MODE
expect "a session that changes the standing order stops the driver and withdraws the order (review)" 2 "changed the standing order"
fresh "$WORK/dw"
sed 's/^- \[ \] Refuse/- [x] Refuse/' "$WORK/dw/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$WORK/dw/docs/plan.md"; commit "$WORK/dw" built
export FAKE_MODE=wipe
drive "$WORK/dw" --until first-gate --budget 5
unset FAKE_MODE
check "a session that deletes the project's files is told apart from one that changes the order" '[ "$code" = 2 ] && printf "%s" "$out" | grep -q "files were deleted, not the order changed" && ! printf "%s" "$out" | grep -q "changed the standing order"' "$out"
unset FAKE_PLAN
fresh "$WORK/dd"
sed 's/^- \[ \] Refuse/- [x] Refuse/' "$WORK/dd/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$WORK/dd/docs/plan.md"; commit "$WORK/dd" built
drive "$WORK/dd" --until first-gate --budget 5
expect "under an order, a gate whose plan leaves the demo to the owner still stops for them" 2 "stopped for the owner at demo"
check "the agent ran only the mechanical steps there, and its mark says so" 'grep -q "^Agent demo ran at [0-9a-f]*: passed\.$" "$WORK/dd/docs/plan.md"'
awk '/^Acceptance: / { print "Demo by: agent (flipped after the run)"; print "" } { print }' "$WORK/dd/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$WORK/dd/docs/plan.md"; commit "$WORK/dd" "Demo by: agent"
script "$WORK/dd" next-step.sh
expect "a plan the owner flips to Demo by: agent is accepted on its proofs; no demo-runner run stands in the way" 0 "step: accept"
check "(the order's brief did not list the gate, so the words name the plan, not the order)" 'printf "%s" "$out" | grep -q "^accepted: Demo by: agent, in the plan the owner approved: "' "$out"
script "$WORK/dd" advance.sh --stop-order
fresh "$WORK/df"
sed 's/^- \[ \] Refuse/- [x] Refuse/; s/^Acceptance: /Demo by: owner\
\
Acceptance: /' "$WORK/df/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$WORK/df/docs/plan.md"; commit "$WORK/df" built
export FAKE_MODE=flipdemo
drive "$WORK/df" --until first-gate --budget 5
unset FAKE_MODE
expect "a red session that flips Demo by to agent stops the driver before anything ships (review)" 2 "changed what only the owner decides"
check "(nothing shipped)" '[ ! -s "$WORK/df/docs/done.md" ] || ! grep -q "^## first-gate" "$WORK/df/docs/done.md"'
script "$WORK/df" advance.sh --stop-order
unset FAKE_COST
: > "$FAKE_LOG"

echo "-- advance: a standing order has no step limit; a plain run keeps its twelve (throughput pass, item 9)"
many_plan() { ns_plan | awk '{ print } /^- \[ \] Refuse an empty name\./ { for (i = 1; i <= 12; i++) print "- [ ] Trim case " i "." }'; }
dm="$WORK/dm"; ns_project "$dm"; many_plan > "$dm/docs/plan.md"; commit "$dm" "Plan: first-gate, thirteen tasks"; : > "$FAKE_LOG"
(cd "$dm" && FAKE_MODE=onetask SB_STEP_TIMEOUT=0 SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --budget 5) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
expect "a plain run with no --max-steps stops after twelve steps" 1 "limit of 12 steps"
check "(twelve sessions ran, and one task is left)" '[ "$(grep -c . "$FAKE_LOG")" -eq 12 ] && [ "$(grep -c "^- \[ \] Trim" "$dm/docs/plan.md")" -eq 1 ]' "$(grep -c . "$FAKE_LOG")"
dm2="$WORK/dm2"; ns_project "$dm2"; many_plan > "$dm2/docs/plan.md"; commit "$dm2" "Plan: first-gate, thirteen tasks"; : > "$FAKE_LOG"
(cd "$dm2" && FAKE_MODE=onetask SB_STEP_TIMEOUT=0 SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --until first-gate --budget 5) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
expect "under a standing order the same gate runs past twelve steps, to the owner's demo" 2 "stopped for the owner at demo"
check "(fifteen sessions ran: thirteen builds, the red lane, the brief)" '[ "$(grep -c . "$FAKE_LOG")" -eq 15 ] && ! printf "%s" "$out" | grep -q "limit of"' "$(grep -c . "$FAKE_LOG") $out"
: > "$FAKE_LOG"
dm3="$WORK/dm3"; ns_project "$dm3"; many_plan > "$dm3/docs/plan.md"; commit "$dm3" "Plan: first-gate, thirteen tasks"
(cd "$dm3" && SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --until first-gate --budget 5 --max-steps 0) > /dev/null 2>&1
(cd "$dm3" && FAKE_MODE=onetask SB_STEP_TIMEOUT=0 SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 2) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=
expect "an explicit --max-steps still binds a run under a standing order given earlier" 1 "limit of 2 steps"
for d in "$dm2" "$dm3"; do script "$d" advance.sh --stop-order; done
: > "$FAKE_LOG"

echo "-- advance: a new file nobody committed is handled by rule, never put to the owner (throughput pass, item 9)"
du="$WORK/du"; fresh "$du"
sed 's/^- \[ \] Refuse/- [x] Refuse/' "$du/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$du/docs/plan.md"; commit "$du" built
echo 'scratch' > "$du/notes.txt"
export FAKE_MODE=leavenew
drive "$du" --max-steps 1
expect "before the red lane, a new file the commit session did not take is left by rule, and the red lane is next" 1 "the next would be red for first-gate"
check "(one commit session ran; the file is named as left, is still there, and git still shows it untracked)" '[ "$(grep -c . "$FAKE_LOG")" -eq 1 ] && grep -q "files are not committed" "$FAKE_LOG" && printf "%s" "$out" | grep -q "left untracked by rule (the commit session did not take them as the gate.s work): notes.txt" && [ "$(cat "$du/notes.txt")" = scratch ] && git -C "$du" status --porcelain | grep -qx "?? notes.txt"' "$out$(git -C "$du" status --porcelain)"
check "the commit session is told the rule: commit the gate's work, leave the rest, delete nothing" 'grep -q "never delete, move or ignore it" "$FAKE_LOG"'
check "the run's last line names each file it left" 'printf "%s\n" "$out" | tail -n 1 | grep -q "^advance: new files left untracked in this run, by rule .*: notes.txt$"' "$out"
unset FAKE_MODE
script "$du" next-step.sh; expect "a file left by rule no longer holds the red lane" 0 "step: red"
script "$du" red-guard.sh snapshot; expect "nor is it uncommitted work to the red guard, which cuts the run's commit with the file still there" 0 "snapshot at $(git -C "$du" rev-parse HEAD)"
script "$du" red-guard.sh abort
rm "$du/notes.txt"
printf '%s' "$ns_red" >> "$du/docs/plan.md"; commit "$du" "Red: first-gate, 0 findings"; to_demo "$du"
script "$du" next-step.sh; expect "(that gate reaches the demo)" 2 "step: demo"
echo 'y = 1' > "$du/src/new.py"; echo 'log' > "$du/run.log"; : > "$FAKE_LOG"
export FAKE_MODE=takeone
drive "$du" --max-steps 1
unset FAKE_MODE
expect "at the demo, new files go to one commit session and the rest is left: the driver goes on to refresh the brief" 1 "the next would be demo-brief for first-gate"
check "(the gate's file was committed by the session, the other left and named, nothing deleted)" 'git -C "$du" ls-files --error-unmatch src/new.py >/dev/null 2>&1 && [ -f "$du/run.log" ] && printf "%s" "$out" | grep -q "the gate.s work): run.log" && ! printf "%s" "$out" | grep -q "stopped for the owner"' "$out"
echo 'log, more' > "$du/run.log"
script "$du" next-step.sh; expect "a left file stays left when it is rewritten, as a tool's output is on every run" 0 "step: demo-brief"
script "$du" advance.sh --left
expect "--left prints the files left by rule" 0 "run.log"
check "(that one, and not the file that is gone)" '[ "$(printf "%s\n" "$out" | tail -n +2 | tr "\n" " ")" = "run.log " ]' "$out"
git -C "$du" add run.log
script "$du" next-step.sh; expect "a left file counts again once git tracks it" 0 "files outside docs/ changed since and are not committed"
git -C "$du" rm -q --cached run.log
script "$WORK/dv" advance.sh --left
expect "with nothing left, --left says so" 0 "no new file is left untracked by rule"
# A run in which stray files turn up three times: none of them stops it, and each is left once.
dl2="$WORK/dl2"; fresh "$dl2"
sed 's/^- \[ \] Refuse/- [x] Refuse/' "$dl2/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$dl2/docs/plan.md"; commit "$dl2" built
echo 'scratch' > "$dl2/notes.txt"
export FAKE_MODE=litter
drive "$dl2"
unset FAKE_MODE
expect "stray files that turn up before the red lane, after it and after the brief are each left by rule, and the run reaches the owner's demo" 2 "stopped for the owner at demo"
check "(five sessions: commit, red, commit, the brief, commit; and the last line names all three files)" '[ "$(grep -c . "$FAKE_LOG")" -eq 5 ] && [ "$(grep -c "files are not committed" "$FAKE_LOG")" -eq 3 ] && printf "%s\n" "$out" | tail -n 1 | grep -q ": demo.log notes.txt red.log$"' "$out"
di="$WORK/di"; ns_project "$di"
printf '{"version":1,"owner":{"name":"Ada"},"inbox":"claude_outputs","red":{"test_paths":["tests/**"]}}\n' > "$di/.claude/serial-build.json"
ns_plan | sed 's/^- \[ \] Refuse/- [x] Refuse/' > "$di/docs/plan.md"; commit "$di" built
mkdir -p "$di/claude_outputs" && echo 'a brief' > "$di/claude_outputs/brief.md"; : > "$FAKE_LOG"
export FAKE_MODE=idle
drive "$di"
unset FAKE_MODE
expect "a new file in the inbox is left alone with no session asked: the red lane is the first step" 1 "red already ran for first-gate"
check "(no commit session ran, and the inbox file is where it was)" '[ "$(grep -c . "$FAKE_LOG")" -eq 1 ] && grep -q -- "-p /serial-build:red" "$FAKE_LOG" && printf "%s" "$out" | grep -q "left untracked by rule, being in the inbox (claude_outputs/): claude_outputs/brief.md" && [ -f "$di/claude_outputs/brief.md" ]' "$out$(cat "$FAKE_LOG")"
: > "$FAKE_LOG"

echo "-- advance --until: a question that carries a recommendation is taken at approval and recorded (throughput pass, item 9)"
# q_plan BLOCKING NEW: a draft whose two question lists read BLOCKING and NEW.
q_plan() { ns_plan | sed "s/^Blocking open questions: none/Blocking open questions: $1/"; printf '\nNew open questions (written to docs/open.md on approval):\n%s\n' "$2"; }
dr="$WORK/dr"; ns_project "$dr"; : > "$FAKE_LOG"
export FAKE_PLAN="$(q_plan none "$(printf -- '- guest-name: greet an empty name as a guest? Recommendation: refuse it,\n  as the gate is written.\n- trim-name: trim spaces around a name? **Recommendation:** yes.')")"
drive "$dr" --until first-gate --said "build until first-gate" --budget 5 --max-steps 2
expect "a draft whose every new question carries a recommendation is approved by the order" 1 "limit of 2 steps"
check "the plan was approved under the order, and the driver committed what it took, by itself" 'git -C "$dr" log --format=%s | grep -q "approved under the owner.s standing order" && [ "$(git -C "$dr" log -1 --format=%s)" = "serial-build: recommendations taken at approval of first-gate" ] && [ -z "$(git -C "$dr" status --porcelain)" ]' "$(git -C "$dr" log --format=%s)"
check "each is a Taken line under the plan's title: the recommendation, the order's date, and that the owner did not answer" 'sed -n 3p "$dr/docs/plan.md" | grep -q "^Taken: guest-name: \"refuse it, as the gate is written.\" Taken on its recommendation under the standing order of $SB_TODAY; not answered by the owner, who may overrule it through /serial-build:intake.$" && sed -n 5p "$dr/docs/plan.md" | grep -q "^Taken: trim-name: \"yes.\" Taken on its recommendation"' "$(sed -n 1,6p "$dr/docs/plan.md")"
check "the driver says what it took" 'printf "%s" "$out" | grep -q "2 recommendation(s) taken that the owner did not answer: guest-name, trim-name"' "$out"
script "$dr" advance.sh --taken
expect "--taken lists every recommendation taken without the owner's answer" 0 "first-gate, guest-name: refuse it, as the gate is written."
script "$dr" advance.sh --order
check "--order lists those taken under it" 'printf "%s" "$out" | grep -q "^Recommendations taken under it" && printf "%s" "$out" | grep -q "first-gate, trim-name: yes."' "$out"
export FAKE_MODE=edittaken
drive "$dr"
unset FAKE_MODE
expect "a build that rewrites a Taken line stops everything, as for a recorded answer" 2 "docs/plan.md (a recorded answer)"
script "$dr" advance.sh --stop-order
script "$WORK/dv" advance.sh --taken
expect "with nothing taken, --taken says so" 0 "no recommendation was taken"
for q in '- guest-name: greet an empty name as a guest? Recommendation: refuse it.\n- trim-name: trim spaces around a name?' \
         '- guest-name: greet an empty name as a guest? Recommendation:' \
         '- delete-old: delete the old greetings table? Owner only (destructive): it cannot be put back. Recommendation: delete it.' \
         '- Greet a guest? Recommendation: no.' \
         'Recommendation: none needed'; do
  dq="$WORK/dq"; rm -rf "$dq"; ns_project "$dq"; : > "$FAKE_LOG"
  export FAKE_PLAN="$(q_plan none "$(printf -- "$q")")"
  drive "$dq" --until first-gate --budget 5
  if [ "$q" = 'Recommendation: none needed' ]; then
    # 0.40.3: plan-draft.sh save refuses a list nothing can read, so the draft is never saved.
    check "a draft whose new questions read \"Recommendation: none needed\" is refused at save, so never approved" '[ "$code" -ne 0 ] && [ ! -f "$dq/docs/plan.md" ]' "$out"
  else
    expect "a draft whose new questions read \"$(printf -- "$q" | tail -n 1 | cut -c 1-44)...\" still stops for the owner" 2 "stopped for the owner at gate"
  fi
  check "(nothing was approved or recorded as taken)" '[ ! -f "$dq/docs/plan.md" ] && ! git -C "$dq" log --format=%s | grep -q "recommendations taken"'
  script "$dq" plan-draft.sh drop first-gate; script "$dq" advance.sh --stop-order
done
db="$WORK/db"; rm -rf "$db"; ns_project "$db"; : > "$FAKE_LOG"
printf '# Open questions\n\n## guest-name\n\nIs an empty name a guest?\n\n**Recommendation:** no, refuse it,\nas the gate is written.\n\nFiled as: #4\n\n## pricing\n\nWhat does a seat cost?\n' > "$db/docs/open.md"; commit "$db" "open questions"
export FAKE_PLAN="$(q_plan 'pricing, what a seat costs' '- none')"
drive "$db" --until first-gate --budget 5
expect "a blocking open question with no recommendation in docs/open.md still stops for the owner" 2 "stopped for the owner at gate"
script "$db" plan-draft.sh drop first-gate
export FAKE_PLAN="$(q_plan 'guest-name, whether an empty name is a guest' '- none')"; : > "$FAKE_LOG"
drive "$db" --until first-gate --budget 5 --max-steps 3
expect "a blocking open question that carries a recommendation in docs/open.md is taken, and the build goes on" 1 "limit of 3 steps"
check "the plan records it and no longer waits on it: the third session is the build" 'grep -q "^Taken: guest-name: \"no, refuse it, as the gate is written.\" Taken on its recommendation" "$db/docs/plan.md" && grep -qx "Blocking open questions: none (taken at approval: guest-name)" "$db/docs/plan.md" && sed -n 3p "$FAKE_LOG" | grep -q "unticked tasks"' "$(cat "$db/docs/plan.md")"
script "$db" advance.sh --stop-order
# 0.44.1: the blocking list as a drafting session writes it, as bullets or as a paragraph whose
# later lines are not indented, is read to the blank line (lib.sh sb_blocking_items).
bq_project() {
  rm -rf "$1"; ns_project "$1"; : > "$FAKE_LOG"
  printf '# Open questions\n\n## guest-name\n\nIs an empty name a guest?\n\n**Recommendation:** no, refuse it.\n\n## trim-name\n\nTrim spaces?\n\nRecommendation: yes.\n\n## pricing\n\nWhat does a seat cost?\n\nOwner only (spend): it is money. Recommendation: free.\n' > "$1/docs/open.md"; commit "$1" "three open questions"
}
# bq_plan LINE...: the plan, its "Blocking open questions:" line replaced by the lines given.
bq_plan() { BQ=$(printf '%s\n' "$@") ns_plan | BQ=$(printf '%s\n' "$@") awk '/^Blocking open questions:/ { print ENVIRON["BQ"]; next } { print }'; printf '\nNew open questions: none\n'; }
for form in bullets paragraph; do
  bq="$WORK/bq-$form"; bq_project "$bq"
  if [ "$form" = bullets ]; then export FAKE_PLAN="$(bq_plan 'Blocking open questions:' '- guest-name: greet an empty name? Recommendation: no.' '- trim-name: trim spaces?')"
  else export FAKE_PLAN="$(bq_plan 'Blocking open questions: guest-name, whether an empty name is a guest;' 'trim-name, whether spaces are trimmed')"; fi
  drive "$bq" --until first-gate --budget 5 --max-steps 3
  expect "a blocking list written as $form, each with a recommendation in docs/open.md, is taken whole" 1 "limit of 3 steps"
  check "both questions are taken, and the whole list is rewritten as none ($form)" 'grep -q "^Taken: guest-name: " "$bq/docs/plan.md" && grep -q "^Taken: trim-name: \"yes.\"" "$bq/docs/plan.md" && grep -qx "Blocking open questions: none (taken at approval: guest-name, trim-name)" "$bq/docs/plan.md" && ! grep -q "^- guest-name: greet\|^trim-name, whether" "$bq/docs/plan.md"' "$(sed -n 1,30p "$bq/docs/plan.md" 2>/dev/null)"
  script "$bq" advance.sh --stop-order
done
bq="$WORK/bq-owner"; bq_project "$bq"
export FAKE_PLAN="$(bq_plan 'Blocking open questions: guest-name, whether an empty name is a guest;' 'pricing, what a seat costs')"
drive "$bq" --until first-gate --budget 5
expect "an Owner only question on the unindented second line of the list is read, and stops for the owner" 2 "pricing: it is marked Owner only"
check "(nothing was taken)" '! git -C "$bq" log --format=%s | grep -q "recommendations taken"'
script "$bq" advance.sh --stop-order
bq="$WORK/bq-new"; bq_project "$bq"
export FAKE_PLAN="$(bq_plan 'Blocking open questions:' '- seat-colour: which colour a seat is? Recommendation: blue.')"
drive "$bq" --until first-gate --budget 5
check "a bullet that names no open question is refused at save, so the draft is never approved" '[ "$code" -ne 0 ] && [ ! -f "$bq/docs/plan.md" ] && printf "%s" "$out" | grep -q "seat-colour: it is not a question that is open"' "$out"
script "$bq" advance.sh --stop-order
unset FAKE_PLAN
: > "$FAKE_LOG"
echo "-- spend: the budget covers services and infrastructure, recorded before they are created"
sp="$WORK/sp"; rm -rf "$sp"; ns_project "$sp"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"standing":{"spend_usd":1}}\n' > "$sp/.claude/serial-build.json"; commit "$sp" standing
script "$sp" next-step.sh spend 2 "a big database"
expect "with no order, one item over the per-task allowance is refused, so the session asks" 1 "more than the \$1 a task may spend without asking"
script "$sp" next-step.sh spend 0.5 "staging database" --per-day
expect "a recurring item within the allowance is recorded, counted every day until it is torn down" 0 "recorded \$0.5 a day for staging database"
script "$sp" next-step.sh spend 0.25 "a domain"
script "$sp" next-step.sh spend 0.5 "a tiny worker" --per-day
check "a recurring item at a dollar a day or less is reported afterwards, not at once" '! printf "%s" "$out" | grep -q "tell the owner now"'
script "$sp" next-step.sh spend --stopped "a tiny worker"
sed 's/"spend_usd":1/"spend_usd":3/' "$sp/.claude/serial-build.json" > "$WORK/c" && cp "$WORK/c" "$sp/.claude/serial-build.json"
script "$sp" next-step.sh spend 1.5 "a staging server" --per-day
expect "a recurring item over a dollar a day is reported to the owner at once (the owner's answer)" 0 "tell the owner now, not only at the end: a staging server bills \$1.5 a day"
script "$sp" next-step.sh spend --stopped "a staging server"
git -C "$sp" checkout -q -- .claude/serial-build.json
script "$sp" next-step.sh spend --list
expect "--list shows the record, its total, and what still bills" 0 "Recorded spend in total: \$2.75."
check "(the recurring one is listed as still billing)" 'printf "%s" "$out" | grep -q "^staging database (\$0.5/day since [0-9-]*)$"' "$out"
hook "$sp" session-start.sh '{"session_id":"sp","source":"startup"}'
check "session start names what still bills, so the owner hears of it afterwards" 'printf "%s" "$out" | grep -q "still billing" && printf "%s" "$out" | grep -q "^staging database"' "$out"
script "$sp" next-step.sh spend --stopped "nothing like it"
expect "a teardown of something never recorded is refused" 1 "nothing recurring is recorded"
script "$sp" next-step.sh spend --stopped "staging database"
expect "a teardown is recorded" 0 "recorded as torn down"
script "$sp" next-step.sh spend --list
check "a torn-down item no longer bills" '! printf "%s" "$out" | grep -q "Still billing"' "$out"
# The order counts spend from the second it is given; earlier records are the earlier task's.
sleep 1
drive "$sp" --until first-gate --budget 1 --dry-run
(cd "$sp" && SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --until first-gate --budget 1 --max-steps 0 >/dev/null 2>&1)
script "$sp" next-step.sh spend 0.8 "load-test runners"
expect "under an order, a spend that fits what is left is recorded" 0 "recorded \$0.8"
script "$sp" next-step.sh spend 0.3 "one more thing"
expect "under an order, a spend that would pass its budget is refused, so the session parks the question" 1 "would pass the standing order's budget for third-party spend (\$0.80 of \$1 used, \$0.20 left)"
script "$sp" next-step.sh spend 0.2 "the last of it"
drive "$sp"
expect "the driver counts recorded third-party spend against the order's budget, and stops at it before any session" 1 "stopped at the budget: \$1 of third-party spend (services, infrastructure, paid APIs) recorded, of \$1"
check "(no session ran)" '! grep -q . "$FAKE_LOG"'
script "$sp" advance.sh --order
check "--order shows the recorded third-party spend against the budget" 'printf "%s" "$out" | grep -q "not counted): \$1 of \$1\."' "$out"
script "$sp" advance.sh --stop-order
sed 's/,"standing":{"spend_usd":1}//' "$sp/.claude/serial-build.json" > "$WORK/c" && cp "$WORK/c" "$sp/.claude/serial-build.json"
(cd "$sp" && SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --until first-gate --max-steps 0 >/dev/null 2>&1)
script "$sp" next-step.sh spend 0.1 "a domain"
expect "under an order with no budget, any third-party spend is refused, so the session parks the question" 1 "no third-party spend is pre-approved"
script "$sp" advance.sh --stop-order
git -C "$sp" checkout -q -- .claude/serial-build.json
check "every prompt that sets the allowance says Claude sessions are not spend" 'grep -q "Claude Code sessions are not spend" "$S/lib.sh" && grep -q "Claude Code sessions are never spend" "$P/skills/advance/SKILL.md" && grep -q "never Claude" "$REPO/README.md"'

echo "-- advance: what an adversarial review found, each kept closed"
drive() { _d=$1; shift; (cd "$_d" && SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" $(with_budget "$@") "$@") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=; }
fresh() { ns_project "$1"; ns_plan > "$1/docs/plan.md"; [ "${2:-}" = uncommitted ] || commit "$1" "Plan: first-gate"; : > "$FAKE_LOG"; }
fresh "$WORK/dv4"; export FAKE_MODE=dirtyred; drive "$WORK/dv4"; unset FAKE_MODE
expect "the red lane is never paid for twice in one run, whatever ran between" 1 "red already ran for first-gate in this run"
check "three sessions ran (build, red, commit), and the red lane only once" '[ "$(grep -c . "$FAKE_LOG")" -eq 3 ] && [ "$(grep -c -- "-p /serial-build:red$" "$FAKE_LOG")" -eq 1 ] && sed -n 3p "$FAKE_LOG" | grep -q "files are not committed"' "$(cat "$FAKE_LOG")"
fresh "$WORK/dv5"; export FAKE_MODE=decidefail; drive "$WORK/dv5"; unset FAKE_MODE
expect "a build that decided for the owner and then failed is still checked" 2 "changed what only the owner decides"
check "the failed session is named too" 'printf "%s" "$out" | grep -q "also exited with an error"' "$out"
: > "$FAKE_LOG"; drive "$WORK/dv5"
expect "the next run starts nothing until the owner has read the change" 2 "start the driver again with --reviewed"
check "no session was paid for while the change is unread" '[ ! -s "$FAKE_LOG" ]' "$(cat "$FAKE_LOG")"
drive "$WORK/dv5" --reviewed --dry-run
expect "a dry run with --reviewed shows the next step" 0 "would run red"
drive "$WORK/dv5"
expect "and does not count as the owner having read the change" 2 "start the driver again with --reviewed"
rm -rf "$TMPDIR"/serial-build-*/"$(printf '%s' "$WORK/dv5" | cksum | awk '{print $1}')"
drive "$WORK/dv5"
expect "the hold outlives a cleaned temp folder" 2 "start the driver again with --reviewed"
ln -s "$WORK/dv5" "$WORK/dv5link"
drive "$WORK/dv5link"
expect "the hold is the same whichever path the project is reached by" 2 "start the driver again with --reviewed"
check "none of those runs started a session" '[ ! -s "$FAKE_LOG" ]' "$(cat "$FAKE_LOG")"
drive "$WORK/dv5" --reviewed --max-steps 1
expect "once the owner has read it, the driver goes on" 1 "limit of 1 steps"
check "and the step after the build was the red lane" '[ "$(grep -c . "$FAKE_LOG")" -eq 1 ] && grep -q -- "-p /serial-build:red$" "$FAKE_LOG"' "$(cat "$FAKE_LOG")"
fresh "$WORK/dv6" uncommitted
printf '# Open questions\n\n## later-idea\n\nA note the owner has not committed.\n' > "$WORK/dv6/docs/open.md"
drive "$WORK/dv6" --max-steps 1
expect "an owner's own uncommitted notes are not blamed on the build" 1 "limit of 1 steps"
fresh "$WORK/dv7" uncommitted; export FAKE_MODE=decide; drive "$WORK/dv7"; unset FAKE_MODE
expect "an approved plan that was never committed is still compared with what the build left" 2 "docs/plan.md (the acceptance)"
fresh "$WORK/dv8"; export FAKE_MODE=selfanswer; drive "$WORK/dv8"; unset FAKE_MODE
expect "a build that records an answer for the owner is caught, and stops everything" 2 "docs/plan.md (a recorded answer)"
fresh "$WORK/dv9"; export FAKE_MODE=redself; drive "$WORK/dv9"; unset FAKE_MODE
expect "a build that writes its own red record is caught, so the gate cannot skip the red lane" 2 "which only /serial-build:red writes"
check "nothing ran after that build" '[ "$(grep -c . "$FAKE_LOG")" -eq 1 ]' "$(cat "$FAKE_LOG")"
fresh "$WORK/dv12"; export FAKE_MODE=subrecord; drive "$WORK/dv12"; unset FAKE_MODE
expect "a decision a build writes anywhere under the decisions folder is caught, whatever its name" 2 "docs/decisions/2026/guest-greeting.txt"
check "(and held as not in the plan, since no task names it)" 'printf "%s\n" "$out" | grep -A1 "^Not in the approved plan" | grep -qx "docs/decisions/2026/guest-greeting.txt"' "$out"
ns_project "$WORK/dv10"; ns_plan | awk '{ print } /^- \[ \] Refuse/ { print "  - [ ] and say which field is empty" }' > "$WORK/dv10/docs/plan.md"; commit "$WORK/dv10" "Plan: first-gate"; : > "$FAKE_LOG"
export FAKE_MODE=nested; drive "$WORK/dv10" --max-steps 1; unset FAKE_MODE
expect "ticking a nested task, or leaving a trailing space, is not a change to the plan" 1 "limit of 1 steps"
ns_project "$WORK/dv11"; : > "$FAKE_LOG"
export FAKE_MODE=nodraft; drive "$WORK/dv11"; unset FAKE_MODE
expect "a draft session that ends without saving (a usage limit, say) stops the driver, its work kept on the draft branch, not dropped" 1 "What it wrote is kept on its draft branch, and the next run resumes it"
script "$WORK/dv11" plan-draft.sh status first-gate
expect "(the draft is stopped and kept, for the next run to resume)" 4 "plan-draft.sh start first-gate resumes it"
: > "$FAKE_LOG"; drive "$WORK/dv11"
check "the next run resumes the kept draft with one draft session, in the same worktree, and then stops for the owner's approval" '[ "$code" = 2 ] && printf "%s" "$out" | grep -q "stopped before it was saved; what it wrote is kept on its draft branch, and is resumed" && [ "$(grep -c "gate --draft first-gate" "$FAKE_LOG")" = 1 ]' "$out $(cat "$FAKE_LOG")"
script "$WORK/dv11" plan-draft.sh drop first-gate
ln -s "$dv2" "$WORK/dv2link"; : > "$FAKE_LOG"
drive "$WORK/dv2link"
expect "a project reached through a symlinked folder can still save its draft" 2 "stopped for the owner at gate"
script "$dv2" plan-draft.sh drop first-gate

echo "-- advance: a build's change to the docs holds acceptance, not the red lane (issue 63)"
# hp_plan: a plan whose first task orders the decision record guest-greeting, closing the open
# question of that name; on stdin, the plan to add that to.
hp_plan() { awk '{ print } /^- \[ \] Refuse an empty name\.$/ { print "      Record it as the decision record `guest-greeting`, which closes that open question." }'; }
hp_project() {
  ns_project "$1"; ns_plan | hp_plan > "$1/docs/plan.md"
  printf '# Open questions\n\n## guest-greeting\n\nGreet an empty name as a guest?\n\n## later-idea\n\nSomething else.\n' > "$1/docs/open.md"
  commit "$1" "Plan: first-gate"; : > "$FAKE_LOG"
}
hp="$WORK/hp"; hp_project "$hp"
export FAKE_MODE=planrecord SB_NOTIFY='printf "%s\n" "$SB_ASK" >> "$NOTE"'; : > "$NOTE"
drive "$hp"; unset FAKE_MODE SB_NOTIFY
expect "a build that changed a decision record, an open question and the roadmap is held, and the red lane and the demo brief still run" 2 "stopped for the owner at demo"
check "(the build, the red lane and the brief ran, in that order)" '[ "$(sed -n "s/^-p \([^ ]*\).*/\1/p" "$FAKE_LOG" | tr "\n" " ")" = "Continue /serial-build:red /serial-build:demo-brief " ]' "$(cut -c 1-60 "$FAKE_LOG")"
check "the hold lists apart what the plan did not order, first, and what it did" 'printf "%s\n" "$out" | grep -A1 "^Not in the approved plan (read these first):$" | grep -qx "docs/roadmap.md" && printf "%s\n" "$out" | grep -A2 "^Ordered by the approved plan:$" | grep -qx "docs/decisions/2026-10-02-guest-greeting.md" && printf "%s\n" "$out" | grep -A2 "^Ordered by the approved plan:$" | grep -qx "docs/open.md"' "$out"
check "the stop at the demo says the hold must be read and cleared before anything ships" 'printf "%s" "$out" | grep -q "Before anything ships, the owner also reads"' "$out"
check "the owner is told of the hold when it begins, and again only where the driver stops" '[ "$(grep -c . "$NOTE")" -eq 2 ] && sed -n 1p "$NOTE" | grep -q "the red lane and the steps before acceptance go on meanwhile" && sed -n 2p "$NOTE" | grep -q "^Run the steps left for you.*Before it ships"' "$(cat "$NOTE")"
script "$hp" ship-gate.sh first-gate --accepted "Yes, it greets me by name."
expect "nothing ships while the hold stands, even on the owner's acceptance" 1 "does not ship yet: a build session changed what only the owner decides"
check "(the refusal names the command that clears the hold and runs nothing)" 'printf "%s" "$out" | grep -q -- "advance.sh\" --reviewed --max-steps 0" && [ -f "$hp/docs/plan.md" ] && [ ! -s "$hp/docs/done.md" ]' "$out"
: > "$FAKE_LOG"; drive "$hp"
expect "a later run with the hold standing goes on to the owner's step, saying acceptance waits" 2 "acceptance waits until the owner has read"
check "(and pays for no session to get there)" '[ ! -s "$FAKE_LOG" ]' "$(cat "$FAKE_LOG")"
printf '\n- Reworded by the owner.\n' >> "$hp/docs/decisions/2026-10-02-guest-greeting.md"; commit "$hp" "owner rewords the record"
script "$hp" next-step.sh
expect "an owner's review that changes only the docs leaves the brief and the agent demo standing" 2 "step: demo"
echo 'x = 2' > "$hp/src/app.py"; commit "$hp" "owner's review moves the code"
script "$hp" next-step.sh
expect "an owner's review that changes the code makes the brief and the agent demo stale, by the existing rules" 0 "step: demo-brief"
git -C "$hp" reset -q --hard HEAD~1
drive "$hp" --reviewed --max-steps 0
expect "--reviewed --max-steps 0 clears the hold and runs nothing" 2 "stopped for the owner at demo"
check "(no hold is mentioned once it is cleared)" '! printf "%s" "$out" | grep -q "Before anything ships"' "$out"
script "$hp" ship-gate.sh first-gate --accepted "Yes, it greets me by name."
expect "once the owner has read it, their acceptance ships the gate" 0 ""
check "(it shipped)" 'grep -qx "## first-gate" "$hp/docs/done.md"' "$out"
hq="$WORK/hq"; ns_project "$hq"
printf '%s\n' "$order_plan" | hp_plan > "$hq/docs/plan.md"
printf '# Open questions\n\n## guest-greeting\n\nGreet an empty name as a guest?\n' > "$hq/docs/open.md"
printf '# Order brief: build until first-gate\n\n## first-gate\n\n**Demo by:** agent\n' > "$hq/docs/decisions/sources/order-first-gate.md"
commit "$hq" "Plan: first-gate, and the order brief"; : > "$FAKE_LOG"
export FAKE_MODE=planrecordonly; drive "$hq" --until first-gate --brief docs/decisions/sources/order-first-gate.md --budget 5; unset FAKE_MODE
expect "under a standing order, a held Demo by: agent gate ships on its proofs, as the owner chose (issue 65)" 0 "the standing order is done: first-gate has shipped"
check "(the hold listed only what the plan ordered, and the build, red lane and handoff ran)" '! printf "%s" "$out" | grep -q "^Not in the approved plan" && printf "%s\n" "$out" | grep -A2 "^Ordered by the approved plan:$" | grep -qx "docs/open.md" && [ "$(sed -n "s/^-p \([^ ]*\).*/\1/p" "$FAKE_LOG" | tr "\n" " ")" = "Continue /serial-build:red /serial-build:handoff " ]' "$out$(cut -c 1-60 "$FAKE_LOG")"
check "its done entry lists the changes the owner had not read, and the driver says so" 'grep -q "^Unread when accepted: docs/decisions/2026-10-02-guest-greeting.md; docs/open.md\. " "$hq/docs/done.md" && printf "%s" "$out" | grep -q "shipped under the standing order with changes the owner has not read"' "$(grep Unread "$hq/docs/done.md" 2>/dev/null)$out"
check "and the hold is lifted, so the next gate is not held for it" '! ls "$hq/.git/serial-build" 2>/dev/null | grep -q "^advance-unreviewed"'
script "$hq" check-canon.sh
check "(the done entry with that line passes the canon check's done-entry checks)" 'printf "%s" "$out" | grep -q "^PASS  every done entry has Date" && printf "%s" "$out" | grep -q "^PASS  every done entry is as ship-gate.sh wrote it"' "$out"

echo "-- the project's setting autonomy: a reviewed plan approved and a gate shipped on its proofs, with no order (the owner's choice of 2026-12-17)"
au_project() { ns_project "$1"; printf '{"version":1,"owner":{"name":"Ada"},"autonomy":{%s},"red":{"test_paths":["tests/**"]}}\n' "$2" > "$1/.claude/serial-build.json"; commit "$1" "the owner's setting"; : > "$FAKE_LOG"; }
au="$WORK/au"; au_project "$au" '"plans":"reviewed","demos":"agent"'
export FAKE_PLAN="$(printf '%s\n' "$order_plan" | sed 's/^- none$/- trim-name: trim spaces around a name? Recommendation: yes./')"
drive "$au"
expect "with both keys the driver goes from no plan to the ship with no order, and stops only for the stage's demo" 2 "stopped for the owner at stage-demo"
check "it drafted, approved, built, attacked and handed off, in that order, and ran no demo brief" '[ "$(sed -n "s/^-p \([^ ]*\).*/\1/p" "$FAKE_LOG" | tr "\n" " ")" = "/serial-build:gate /serial-build:gate Continue /serial-build:red /serial-build:handoff " ] && grep -q -- "-p /serial-build:gate --by-order" "$FAKE_LOG"' "$(cut -c 1-70 "$FAKE_LOG")"
check "the question was taken on its recommendation and recorded as taken under the setting, not as answered" 'grep -q "^Taken: trim-name: \"yes.\" Taken on its recommendation under the project.s setting autonomy.plans = reviewed, on $SB_TODAY; not answered by the owner" "$au/docs/done.md" && printf "%s" "$out" | grep -q "approved under the project.s setting autonomy.plans with 1 recommendation(s) taken"' "$(grep Taken "$au/docs/done.md")$out"
check "the done entry's accepting words name the setting, that no demo was run and that the owner did not run it" 'grep -q "^Accepted: \"Project setting autonomy.demos = agent: the owner settled in the project.s config that every gate is accepted on its proofs and that they demo a finished stage, and the plan says Demo by: agent, so the gate is accepted on its proofs: the red lane.s record is clear and every command in the plan.s Proof block passed at [0-9a-f]*\. No demo was run, and the owner did not run it\.\"$" "$au/docs/done.md" && grep -q "^Accepted by: Ada, through the project.s setting that every gate is accepted on its proofs$" "$au/docs/done.md"' "$(grep "^Accepted" "$au/docs/done.md")"
script "$au" advance.sh --order
expect "no standing order was made for it" 0 "there is no standing order"
script "$au" advance.sh --taken
expect "--taken lists what the setting took" 0 "first-gate, trim-name: yes."
script "$au" check-config.sh
check "the config check says what each key lets through, and what still stops" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "autonomy.plans: a plan draft that is saved" && printf "%s" "$out" | grep -q "autonomy.demos: every gate whose plan says Demo by: agent" && printf "%s" "$out" | grep -q "still stop the driver"' "$out"
printf '{"version":1,"owner":{"name":"Ada"},"autonomy":{"plans":"all","demo":"agent"},"red":{"test_paths":["tests/**"]}}\n' > "$WORK/au-bad.json"
script "$au" check-config.sh "$WORK/au-bad.json"
check "a value or key it does not know is an error, so nothing is switched on by a misspelling" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "\"autonomy.plans\" is \"all\"" && printf "%s" "$out" | grep -q "unknown key \"demo\""' "$out"
aw="$WORK/aw"; au_project "$aw" '"plans":"reviewed","demos":"agent"'
export FAKE_PLAN="$(printf '%s\n' "$order_plan" | sed 's/^New open questions (written to docs\/open.md on approval):$/New open questions (written to docs\/open.md on approval, each\
with a recommendation):/; s/^- none$/- trim-name: trim spaces around a name? Recommendation: yes./')"
drive "$aw"
expect "a New open questions heading that wraps onto a second line is read to its colon, and the draft approves itself" 2 "stopped for the owner at stage-demo"
ur="$WORK/ur"; ns_project "$ur"
script "$ur" plan-draft.sh start first-gate
printf '# first-gate\n\nAcceptance: it works.\n\nBlocking open questions: none\nNew open questions (see below)\n\nWe raise one, about names.\n' > "$WORK/unread.md"
script "$ur" plan-draft.sh save first-gate "$WORK/unread.md"
expect "plan-draft.sh save refuses a question list nothing can read, while the draft session can fix it" 1 "says neither none nor a question that can be read: put each question on a bullet"
script "$ur" plan-draft.sh drop first-gate
export FAKE_PLAN="$order_plan"
au2="$WORK/au2"; au_project "$au2" '"plans":"reviewed","demos":"agent"'
export FAKE_PLAN="$(q_plan none "$(printf -- '- delete-old: delete the old greetings table? Owner only (destructive): it cannot be put back. Recommendation: delete it.')")"
drive "$au2"
expect "a question marked Owner only still stops the driver for the owner, whatever it recommends" 2 "stopped for the owner at gate"
check "(only the draft session ran, and no plan was approved)" '[ "$(grep -c "^-p " "$FAKE_LOG")" -eq 1 ] && [ ! -f "$au2/docs/plan.md" ]' "$(cut -c 1-70 "$FAKE_LOG")"
# "autonomy.hold": a build's change to a file it names stops everything, whatever else is set.
ah_project() {
  fresh "$1"
  printf '{"version":1,"owner":{"name":"Ada"},"autonomy":{"plans":"reviewed","demos":"agent"%s},"red":{"test_paths":["tests/**"]}}\n' "$2" > "$1/.claude/serial-build.json"
  mkdir -p "$1/.claude/rules"; echo 'nouns = ["greeting"]' > "$1/project-spec.toml"; echo "Greet by name." > "$1/.claude/rules/words.md"
  commit "$1" "a spec and a rule"; : > "$FAKE_LOG"
}
ah="$WORK/ah"; ah_project "$ah" ',"hold":["project-spec.toml",".claude/rules/**"]'
export FAKE_MODE=spec; drive "$ah"; unset FAKE_MODE
expect "a build that changes a file \"autonomy.hold\" names stops the driver, under autonomy too" 2 "changed what only the owner decides"
check "it names each file and why, and nothing ran after the build" 'printf "%s" "$out" | grep -q "^project-spec.toml (the project.s \"autonomy.hold\" names it" && printf "%s" "$out" | grep -q "^.claude/rules/words.md (the project" && [ "$(grep -c "^-p " "$FAKE_LOG")" -eq 1 ]' "$out"
drive "$ah"
expect "and nothing more runs until the owner has read it" 2 "nothing runs yet: a build session changed what only the owner decides"
check "(no session was started)" '[ "$(grep -c "^-p " "$FAKE_LOG")" -eq 1 ]' "$(cat "$FAKE_LOG")"
script "$ah" check-config.sh
check "the config check says what the list holds" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "autonomy.hold: a build.s or commit.s change to a file matching one of these stops the driver.*project-spec.toml .claude/rules/\*\*"' "$out"
# "autonomy.hold_review": "agent": the adversarial reviewer clears a hold, or leaves it for the owner.
echo "-- a red run the plan schedules among its tasks"
mr="$WORK/mr"; ns_project "$mr"
ns_plan | awk '/^- \[ \] Refuse/ { held = $0; next } /^      fixes every red/ { print; print held; next } { print }' > "$mr/docs/plan.md"; commit "$mr" "Plan: first-gate, a red run mid-plan"
script "$mr" next-step.sh
check "when the first unticked task is a red run with tasks after it, the step is red, a partial run, not build" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "^step: red$" && printf "%s" "$out" | grep -q "^run: /serial-build:red a partial run, as the approved plan schedules it"' "$out"
printf '\n## Red\n\nRed run: 2026-10-02, 0 findings.\n' >> "$mr/docs/plan.md"; commit "$mr" "a partial red run"
script "$mr" next-step.sh
check "once its run is recorded, the red task is ticked and committed, and the build goes on" 'printf "%s" "$out" | grep -q "^step: build$" && grep -q "^- \[x\] Run /serial-build:red" "$mr/docs/plan.md" && git -C "$mr" log -1 --format=%s | grep -q "red task is done" && [ -z "$(git -C "$mr" status --porcelain)" ]' "$out $(git -C "$mr" log -1 --format=%s)"
fresh "$WORK/mr2"
script "$WORK/mr2" next-step.sh
check "a red task last in the plan is the red lane's as before: the build goes first" 'printf "%s" "$out" | grep -q "^step: build$"' "$out"

ah4="$WORK/ah4"; ah_project "$ah4" ',"hold":["project-spec.toml",".claude/rules/**"],"hold_review":"agent"'
export FAKE_MODE=spec; drive "$ah4" --max-steps 2; unset FAKE_MODE
check "under hold_review a held change is put to the adversarial reviewer, which clears it, and the driver goes on" 'printf "%s" "$out" | grep -q "the hold is put to the adversarial reviewer" && printf "%s" "$out" | grep -q "the adversarial reviewer cleared the hold; the owner was not asked" && ! printf "%s" "$out" | grep -q "nothing more runs until they have read it" && ! printf "%s" "$out" | grep -q "held for the owner" && ! printf "%s" "$out" | grep -q "can.t open" && grep -q "^-p Hold review for gate first-gate" "$FAKE_LOG" && [ "$(grep -c "^-p " "$FAKE_LOG")" -ge 3 ]' "$out"
check "(the clearing is listed, with its log)" 'printf "%s" "$out" | grep -q "every clearing is listed in .*hold-reviews.tsv"' "$out"
ah6="$WORK/ah6"; ah_project "$ah6" ',"hold":["project-spec.toml"],"hold_review":"agent","owner_reasons":["owner privacy","a source'"'"'s own terms"]'
export FAKE_MODE=spec; drive "$ah6" --max-steps 2; unset FAKE_MODE
check "the hold review is told to return a loosened rule serving one of the project's owner reasons, and any rule limiting what the product may say" 'grep -q "loosens a rule, check or list that limits what the product may do, say or collect" "$FAKE_LOG" && grep -q "(1) owner privacy; (2) a source.s own terms" "$FAKE_LOG"' "$(grep -i "loosen" "$FAKE_LOG")"
ah7="$WORK/ah7"; ah_project "$ah7" ',"hold":["project-spec.toml"],"hold_review":"agent","floor_changes":"agent","owner_reasons":["owner privacy"]'
: > "$FAKE_LOG"; export FAKE_MODE=spec; drive "$ah7" --max-steps 2; unset FAKE_MODE
check "under floor_changes agent the hold review settles a floor change itself: a scoped exception or a test update that weakens nothing, and returns only an owner reason" 'grep -q "A change to a floor is yours to settle" "$FAKE_LOG" && grep -q "weakens no assertion" "$FAKE_LOG" && grep -q "(1) owner privacy" "$FAKE_LOG" && ! grep -q "touches a floor (a hard rule of the project)" "$FAKE_LOG"' "$(grep -i "floor" "$FAKE_LOG")"
script "$ah7" check-config.sh
check "the config check describes floor_changes" 'printf "%s" "$out" | grep -q "autonomy.floor_changes: a change that touches a floor is settled by the agent"' "$out"
script "$ah6" check-config.sh
check "the config check reads autonomy.owner_reasons" 'printf "%s" "$out" | grep -q "autonomy.owner_reasons: a change that loosens a rule, check or list serving one of these 2 reason"' "$out"
ah5="$WORK/ah5"; ah_project "$ah5" ',"hold":["project-spec.toml"],"hold_review":"agent"'
export FAKE_MODE=spec FAKE_HOLD="Hold review: owner: it adds the noun guest, which the project does not have"; drive "$ah5" --max-steps 2; unset FAKE_MODE FAKE_HOLD
expect "a review that names a new noun leaves the hold for the owner, and the driver stops" 2 "it adds the noun guest"
check "(it says the hold stands, and runs nothing after the review)" 'printf "%s" "$out" | grep -q "did not clear the hold" && [ "$(grep -c "^-p " "$FAKE_LOG")" -eq 2 ]' "$(cat "$FAKE_LOG")"
export FAKE_MODE=spec; drive "$ah5" --max-steps 2; unset FAKE_MODE
check "a driver started with the hold already standing puts it to the reviewer before its first step (no unbound n), and goes on once it clears" '! printf "%s" "$out" | grep -q "unbound" && printf "%s" "$out" | grep -q "the adversarial reviewer cleared the hold; the owner was not asked"' "$out"
ah8="$WORK/ah8"; ah_project "$ah8" ',"hold":["project-spec.toml"],"hold_review":"agent"'
export FAKE_MODE=spec FAKE_HOLD="The reviewer approves it as is.
- **Hold Review:** \`Clear\`."; drive "$ah8" --max-steps 2; unset FAKE_MODE FAKE_HOLD
check "a verdict line written with markdown, in another case, with punctuation, still clears the hold" 'printf "%s" "$out" | grep -q "the adversarial reviewer cleared the hold; the owner was not asked"' "$out"
ah9="$WORK/ah9"; ah_project "$ah9" ',"hold":["project-spec.toml"],"hold_review":"agent"'
export FAKE_MODE=spec FAKE_HOLD="Hold review — clear
Hold review: owner: it adds the noun guest"; drive "$ah9" --max-steps 2; unset FAKE_MODE FAKE_HOLD
check "a reply that both clears and returns the hold leaves it for the owner" '[ "$code" = 2 ] && printf "%s" "$out" | grep -q "did not clear the hold (Hold review: owner: it adds the noun guest)"' "$out"
# rec_project DIR TASK: hold_review on, a decision record with a figure still to measure, and the
# plan's next task worded TASK.
rec_project() {
  ah_project "$1" ',"hold_review":"agent"'
  printf '# cost\n\nDate: 2026-10-01\n\n## Decided\n\n- Greet in one pass.\n\nMeasured cost: TBD\n' > "$1/docs/decisions/2026-10-01-cost.md"
  sed "s|^- \[ \] Refuse an empty name\.\$|- [ ] $2|" "$1/docs/plan.md" > "$1/p.tmp" && mv "$1/p.tmp" "$1/docs/plan.md"
  commit "$1" "a record to fill in"; : > "$FAKE_LOG"
}
rc1="$WORK/rc1"; rec_project "$rc1" "Refuse an empty name, and fill in the measured cost in docs/decisions/2026-10-01-cost.md."
export FAKE_MODE=fillrecord; drive "$rc1" --max-steps 2; unset FAKE_MODE
check "a decision record a task of the approved plan names, edited in place, is cleared with no hold review" 'printf "%s" "$out" | grep -q "the hold is cleared with no review: every change held is a decision record a task of the approved plan names, filled in" && ! grep -q "^-p Hold review" "$FAKE_LOG" && ! printf "%s" "$out" | grep -q "held for the owner"' "$out$(cat "$FAKE_LOG")"
rc2="$WORK/rc2"; rec_project "$rc2" "Refuse an empty name, and time a greeting."
export FAKE_MODE=fillrecord; drive "$rc2" --max-steps 2; unset FAKE_MODE
check "the same edit with no task naming the record (by path or slug) goes to the hold review" 'printf "%s" "$out" | grep -q "the hold is put to the adversarial reviewer" && grep -q "^-p Hold review" "$FAKE_LOG" && ! printf "%s" "$out" | grep -q "cleared with no review"' "$out"
rc3="$WORK/rc3"; rec_project "$rc3" "Refuse an empty name; measure the greeting and record it under the cost decision."
export FAKE_MODE=fillrecord; drive "$rc3" --max-steps 2; unset FAKE_MODE
check "a task naming the record by its slug orders it too" 'printf "%s" "$out" | grep -q "the hold is cleared with no review"' "$out"
rc4="$WORK/rc4"; rec_project "$rc4" "Refuse an empty name, and fill in the measured cost in docs/decisions/2026-10-01-cost.md."
export FAKE_MODE=rewriterecord; drive "$rc4" --max-steps 2; unset FAKE_MODE
check "a task-named record whose decision line was rewritten, not only filled in, still goes to the hold review" 'printf "%s" "$out" | grep -q "the hold is put to the adversarial reviewer" && ! printf "%s" "$out" | grep -q "cleared with no review"' "$out"
# sized_project DIR [sized]: hold_review on, and with "sized", "review": {"sized": true} too.
sized_project() {
  ah_project "$1" ',"hold_review":"agent"'
  if [ -n "${2:-}" ]; then
    sed 's|"red":|"review":{"sized":true},"red":|' "$1/.claude/serial-build.json" > "$1/c.tmp" && mv "$1/c.tmp" "$1/.claude/serial-build.json"
    commit "$1" "reviews sized"; : > "$FAKE_LOG"
  fi
}
sz1="$WORK/sz1"; sized_project "$sz1" sized
export FAKE_MODE=planfigure; drive "$sz1" --max-steps 2; unset FAKE_MODE
check "under review.sized, a build that only writes the gate's record into its plan is cleared with no hold review" 'printf "%s" "$out" | grep -q "the hold is cleared with no review: every change held is the gate.s own record in its plan, its structure kept (review.sized)" && ! grep -q "^-p Hold review" "$FAKE_LOG" && ! printf "%s" "$out" | grep -q "held for the owner"' "$out$(cat "$FAKE_LOG")"
tsv=$(printf '%s\n' "$out" | sed -n 's/.*(listed in \(.*hold-reviews\.tsv\)).*/\1/p' | head -n 1)
check "(and the clearing is listed in hold-reviews.tsv)" '[ -n "$tsv" ] && tail -n 1 "$tsv" | grep -q "review.sized"' "$tsv"
sz2="$WORK/sz2"; sized_project "$sz2" sized
export FAKE_MODE=planmeans; drive "$sz2" --max-steps 2; unset FAKE_MODE
check "under review.sized, a task reworded or added, or a proof replaced, still goes to the hold review" 'printf "%s" "$out" | grep -q "the hold is put to the adversarial reviewer" && grep -q "^-p Hold review" "$FAKE_LOG" && ! printf "%s" "$out" | grep -q "cleared with no review"' "$out"
sz3="$WORK/sz3"; sized_project "$sz3"
export FAKE_MODE=planfigure; drive "$sz3" --max-steps 2; unset FAKE_MODE
check "without review.sized, the same record line goes to the hold review" 'printf "%s" "$out" | grep -q "the hold is put to the adversarial reviewer" && grep -q "^-p Hold review" "$FAKE_LOG" && ! printf "%s" "$out" | grep -q "cleared with no review"' "$out"
printf '{"version":1,"owner":{"name":"Ada"},"review":{"sized":"yes"},"red":{"test_paths":["tests/**"]}}\n' > "$WORK/rz-bad.json"
script "$sz1" check-config.sh "$WORK/rz-bad.json"
check "review.sized must be true or false" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "\"review.sized\" is \"yes\": true or false"' "$out"
script "$sz1" check-config.sh
check "the config check says what review.sized skips" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "review.sized: a review is sized to the change"' "$out"
# nr_project DIR TASK [AUTONOMY]: hold_review on (with AUTONOMY's keys too), and the plan's next
# task worded TASK.
nr_project() {
  ah_project "$1" ',"hold_review":"agent"'"${3:-}"
  sed "s|^- \[ \] Refuse an empty name\.\$|- [ ] $2|" "$1/docs/plan.md" > "$1/p.tmp" && mv "$1/p.tmp" "$1/docs/plan.md"
  commit "$1" "the task"; : > "$FAKE_LOG"
}
NR=',"hold_new_records":false'
nr1="$WORK/nr1"; nr_project "$nr1" "Refuse an empty name, and record its cost in docs/decisions/2026-10-02-cost.md." "$NR"
export FAKE_MODE=newrecord; drive "$nr1" --max-steps 2; unset FAKE_MODE
check "under hold_new_records false, a new record a task names by path is cleared with no hold review" 'printf "%s" "$out" | grep -q "the hold is cleared with no review: .*a new decision record a task of the approved plan names (autonomy.hold_new_records false)" && ! grep -q "^-p Hold review" "$FAKE_LOG" && ! printf "%s" "$out" | grep -q "held for the owner"' "$out"
nr2="$WORK/nr2"; nr_project "$nr2" "Refuse an empty name; time it and file the cost decision." "$NR"
export FAKE_MODE=newrecord; drive "$nr2" --max-steps 2; unset FAKE_MODE
check "(and one a task names by its slug)" 'printf "%s" "$out" | grep -q "the hold is cleared with no review" && ! grep -q "^-p Hold review" "$FAKE_LOG"' "$out"
nr3="$WORK/nr3"; nr_project "$nr3" "Refuse an empty name, and time it." "$NR"
export FAKE_MODE=newrecord; drive "$nr3" --max-steps 2; unset FAKE_MODE
check "a new record no task names still goes to the hold review" 'printf "%s" "$out" | grep -q "the hold is put to the adversarial reviewer" && grep -q "^-p Hold review" "$FAKE_LOG" && ! printf "%s" "$out" | grep -q "cleared with no review"' "$out"
nr4="$WORK/nr4"; nr_project "$nr4" "Refuse an empty name, and record its cost in docs/decisions/2026-10-02-cost.md."
export FAKE_MODE=newrecord; drive "$nr4" --max-steps 2; unset FAKE_MODE
check "by default (hold_new_records unset), the same task-named new record goes to the hold review, as before" 'printf "%s" "$out" | grep -q "the hold is put to the adversarial reviewer" && grep -q "^-p Hold review" "$FAKE_LOG" && ! printf "%s" "$out" | grep -q "cleared with no review"' "$out"
nr5="$WORK/nr5"; nr_project "$nr5" "Refuse an empty name, and time it." "$NR"
export FAKE_MODE=newsource; drive "$nr5" --max-steps 2; unset FAKE_MODE
check "a new file under docs/decisions/sources/ never holds: no hold, no hold review" '! printf "%s" "$out" | grep -q "held for the owner\|the hold is put\|the hold is cleared\|stopped for the owner" && ! grep -q "^-p Hold review" "$FAKE_LOG" && printf "%s" "$out" | grep -q "step 2: "' "$out"
printf '{"version":1,"owner":{"name":"Ada"},"autonomy":{"hold_new_records":"no"},"red":{"test_paths":["tests/**"]}}\n' > "$WORK/hn-bad.json"
script "$nr1" check-config.sh "$WORK/hn-bad.json"
check "autonomy.hold_new_records must be true or false" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "\"autonomy.hold_new_records\" is \"no\": true or false"' "$out"
script "$nr1" check-config.sh
check "the config check says what hold_new_records false clears" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "autonomy.hold_new_records: false, so a new decision record a task of the approved plan names"' "$out"
# tk_project DIR AUTONOMY OPEN [CONFIG-SED]: hold_review on (AUTONOMY's keys too), the open question
# guest-name worded OPEN, and the config run through CONFIG-SED.
tk_project() {
  ah_project "$1" ',"hold_review":"agent"'"$2"
  printf '# Open questions\n\n## guest-name\n\n%s\n' "$3" > "$1/docs/open.md"
  [ -z "${4:-}" ] || { sed "$4" "$1/.claude/serial-build.json" > "$1/c.tmp" && mv "$1/c.tmp" "$1/.claude/serial-build.json"; }
  commit "$1" "an open question"; : > "$FAKE_LOG"
}
TK='Taken: guest-name: "refuse it, as the gate is written" Taken on its recommendation under the project'"'"'s setting autonomy.plans = reviewed, on 2026-12-21; not answered by the owner, who may overrule it through /serial-build:intake.'
tk1="$WORK/tk1"; tk_project "$tk1" "" "Should an empty name be refused, or greeted as a guest?"
export FAKE_MODE=addtaken FAKE_TAKEN=$TK; drive "$tk1" --max-steps 2; unset FAKE_MODE FAKE_TAKEN
check "under plans reviewed, a build that only adds a Taken line on its plan's own recommendation goes to the hold review, told what it is, and a clear verdict clears it" 'printf "%s" "$out" | grep -q "the hold is put to the adversarial reviewer" && grep -q "each added Taken: line takes the plan.s own recommendation on a question raised during the build" "$FAKE_LOG" && printf "%s" "$out" | grep -q "the adversarial reviewer cleared the hold; the owner was not asked" && ! printf "%s" "$out" | grep -q "the owner.s alone"' "$out"
tk2="$WORK/tk2"; tk_project "$tk2" "" "Owner only (floor). Should an empty name be refused, or greeted as a guest?"
export FAKE_MODE=addtaken FAKE_TAKEN=$TK; drive "$tk2" --max-steps 2; unset FAKE_MODE FAKE_TAKEN
check "a Taken line on a question marked Owner only stays the owner's" '[ "$code" = 2 ] && printf "%s" "$out" | grep -q "the hold is the owner.s alone (it changes a recorded answer (the question it answers is marked Owner only))" && ! grep -q "^-p Hold review" "$FAKE_LOG"' "$out"
tk3="$WORK/tk3"; tk_project "$tk3" ',"owner_reasons":["Owner Privacy"]' "Should an empty name be refused? Refusing it serves owner privacy."
export FAKE_MODE=addtaken FAKE_TAKEN=$TK; drive "$tk3" --max-steps 2; unset FAKE_MODE FAKE_TAKEN
check "a Taken line whose question names one of the owner's reasons stays the owner's" '[ "$code" = 2 ] && printf "%s" "$out" | grep -q "it names one of the owner.s reasons (autonomy.owner_reasons): Owner Privacy" && ! grep -q "^-p Hold review" "$FAKE_LOG"' "$out"
tk4="$WORK/tk4"; tk_project "$tk4" "" "Should an empty name be refused?"
awk '{ print } !put && /^# / { print ""; print "Answered: guest-name: \"refuse it\" (Ada, 2026-10-01)"; put = 1 }' "$tk4/docs/plan.md" > "$tk4/p.tmp" && mv "$tk4/p.tmp" "$tk4/docs/plan.md"; commit "$tk4" "the owner's answer"; : > "$FAKE_LOG"
export FAKE_MODE=changeanswer; drive "$tk4" --max-steps 2; unset FAKE_MODE
check "a changed Answered line, the owner's own words, stays the owner's" '[ "$code" = 2 ] && printf "%s" "$out" | grep -q "the hold is the owner.s alone (it changes a recorded answer (a recorded answer that was there was changed or removed))" && ! grep -q "^-p Hold review" "$FAKE_LOG"' "$out"
tk5="$WORK/tk5"; tk_project "$tk5" "" "Should an empty name be refused?" 's/"plans":"reviewed",//'
export FAKE_MODE=addtaken FAKE_TAKEN=$TK; drive "$tk5" --max-steps 2; unset FAKE_MODE FAKE_TAKEN
check "without autonomy.plans reviewed, an added Taken line stays the owner's" '[ "$code" = 2 ] && printf "%s" "$out" | grep -q "the hold is the owner.s alone (it changes a recorded answer (autonomy.plans is not reviewed))" && ! grep -q "^-p Hold review" "$FAKE_LOG"' "$out"
# mg_project DIR: two decision records, and an origin whose main changed one of them since (another
# gate's work, shipped there).
mg_project() {
  ah_project "$1" ''
  printf '# arch\n\nDate: 2026-10-01\n\n## Decided\n\n- One process.\n' > "$1/docs/decisions/2026-10-01-arch.md"
  printf '# cost\n\nDate: 2026-10-01\n\n## Decided\n\n- Greet in one pass.\n' > "$1/docs/decisions/2026-10-01-cost.md"
  commit "$1" "two records"
  git clone -q --bare "$1" "$1.git" && git -C "$1" remote add origin "$1.git"
  git clone -q "$1.git" "$1.up" && printf '\nAmended by another gate: two processes.\n' >> "$1.up/docs/decisions/2026-10-01-arch.md"
  (cd "$1.up" && git add -A && git -c user.name=t -c user.email=t@t commit -qm "another gate's record" && git push -q origin HEAD)
  : > "$FAKE_LOG"
}
mg1="$WORK/mg1"; mg_project "$mg1"
export FAKE_MODE=mergemain; drive "$mg1" --max-steps 1; unset FAKE_MODE
check "a step that merges origin/main, bringing in another gate's change to a decision record, holds nothing for it" 'git -C "$mg1" log -1 --format=%P | grep -q " " && grep -q "two processes" "$mg1/docs/decisions/2026-10-01-arch.md" && ! printf "%s" "$out" | grep -q "changed what only the owner decides" && printf "%s" "$out" | grep -q "not held, since only a merge of another branch changed them in this step: docs/decisions/2026-10-01-arch.md"' "$out"
mg2="$WORK/mg2"; mg_project "$mg2"
export FAKE_MODE=mergeedit; drive "$mg2" --max-steps 1; unset FAKE_MODE
check "the same step with the session also editing a record holds that record alone" 'printf "%s" "$out" | grep -q "held for the owner" && printf "%s\n" "$out" | grep -qx "docs/decisions/2026-10-01-cost.md" && ! printf "%s\n" "$out" | grep -qx "docs/decisions/2026-10-01-arch.md"' "$out"
rs1="$WORK/rs1"; sized_project "$rs1"
export FAKE_MODE=redskipline; drive "$rs1" --max-steps 1; unset FAKE_MODE
check "red-skip.sh's own Red skipped line in the red record holds nothing" 'grep -q "^Red skipped: no product change since" "$rs1/docs/plan.md" && ! printf "%s" "$out" | grep -q "held for the owner\|the hold is\|changed what only the owner decides"' "$out"
rs2="$WORK/rs2"; sized_project "$rs2"
export FAKE_MODE=redrunline; drive "$rs2" --max-steps 1; unset FAKE_MODE
check "a red run's line a build wrote into the red record stays the owner's alone" 'printf "%s" "$out" | grep -q "the hold is the owner.s alone (it names the red lane.s record), so autonomy.hold_review does not apply" && ! grep -q "^-p Hold review" "$FAKE_LOG"' "$out"
# A red step that files its run while another session notes the owner's email limit in the plan's
# top block: the note is held (judged as a change to the plan's means), never the red lane's record,
# and the hold names the commit that made it.
rn1="$WORK/rn1"; fresh "$rn1"
sed 's/^- \[ \] Refuse/- [x] Refuse/' "$rn1/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$rn1/docs/plan.md"; commit "$rn1" built
export FAKE_MODE=rednote; drive "$rn1" --max-steps 1; unset FAKE_MODE
check "a red step whose plan gains a note in its top block holds the note, judged, and not the red lane's record" 'printf "%s" "$out" | grep -q "held for the owner: the red session" && printf "%s" "$out" | grep -q "docs/plan.md, its top block: a task reworded or added" && ! printf "%s" "$out" | grep -q "the red lane.s record, which only"' "$out"
check "(and the hold says which commit made each change)" 'printf "%s" "$out" | grep -q "^Where each change came from:" && printf "%s" "$out" | grep -q "^  docs/plan.md: made by [0-9a-f]* the owner.s email limit; [0-9a-f]* red$"' "$out"
rn2="$WORK/rn2"; ah_project "$rn2" ',"hold_review":"agent"'
sed 's/^- \[ \] Refuse/- [x] Refuse/' "$rn2/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$rn2/docs/plan.md"; commit "$rn2" built; : > "$FAKE_LOG"
export FAKE_MODE=rednote; drive "$rn2" --max-steps 2; unset FAKE_MODE
check "under hold_review agent, the same hold goes to the adversarial reviewer, not the owner" 'printf "%s" "$out" | grep -q "the hold is put to the adversarial reviewer" && printf "%s" "$out" | grep -q "the adversarial reviewer cleared the hold" && ! printf "%s" "$out" | grep -q "the owner.s alone"' "$out"
rl1="$WORK/rl1"; sized_project "$rl1"
export FAKE_MODE=resultline; drive "$rl1" --max-steps 2; unset FAKE_MODE
check "a Result line a build appends under its task goes to the hold review, and a clear verdict clears it, with no stop for the owner" 'printf "%s" "$out" | grep -q "the hold is put to the adversarial reviewer" && printf "%s" "$out" | grep -q "the adversarial reviewer cleared the hold" && ! printf "%s" "$out" | grep -q "stopped for the owner\|held for the owner"' "$out"
rl2="$WORK/rl2"; sized_project "$rl2" sized
export FAKE_MODE=resultline; drive "$rl2" --max-steps 2; unset FAKE_MODE
check "under review.sized, a Result line under a task whose own line is kept is the gate's record: cleared with no review" 'printf "%s" "$out" | grep -q "the hold is cleared with no review: every change held is the gate.s own record in its plan" && ! grep -q "^-p Hold review" "$FAKE_LOG"' "$out"
script "$ah4" check-config.sh
check "the config check says what hold_review clears and what it does not" 'printf "%s" "$out" | grep -q "autonomy.hold_review: a driver session.s change to what only the owner decides is put to the adversarial reviewer"' "$out"
printf '{"version":1,"owner":{"name":"Ada"},"review":{"reviewers":2},"red":{"test_paths":["tests/**"]}}\n' > "$WORK/rr-ok.json"
script "$ah4" check-config.sh "$WORK/rr-ok.json"
check "review.reviewers says how many run the first pass at once" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "review.reviewers: a plan draft.s first pass runs as 2 reviewer(s) at once"' "$out"
printf '{"version":1,"owner":{"name":"Ada"},"review":{"reviewers":"many"},"red":{"test_paths":["tests/**"]}}\n' > "$WORK/rr-bad.json"
script "$ah4" check-config.sh "$WORK/rr-bad.json"
check "review.reviewers must be a whole number of 1 or more" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "\"review.reviewers\" is \"many\""' "$out"
printf '{"version":1,"owner":{"name":"Ada"},"review":{"passes":0},"red":{"test_paths":["tests/**"]}}\n' > "$WORK/rp-bad.json"
script "$ah4" check-config.sh "$WORK/rp-bad.json"
check "review.passes must be 1 or more" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "\"review.passes\" is \"0\""' "$out"
ah3="$WORK/ah3"; ah_project "$ah3" ',"hold":["project-spec.toml"]'
sed 's/^- \[ \] Refuse an empty name\./- [x] Refuse an empty name./' "$ah3/docs/plan.md" > "$WORK/ah3p" && cp "$WORK/ah3p" "$ah3/docs/plan.md"; commit "$ah3" "built"; : > "$FAKE_LOG"
export FAKE_MODE=redspec FAKE_ENVLOG="$WORK/envlog"; : > "$FAKE_ENVLOG"; drive "$ah3" --max-steps 1; unset FAKE_MODE
check "every session is told its step and gate (SB_STEP, SB_GATE)" 'grep -qx "step=red gate=first-gate" "$FAKE_ENVLOG"' "$(cat "$FAKE_ENVLOG")"
unset FAKE_ENVLOG
expect "a held file changed by a step other than a build (here the red lane) stops the driver too" 2 "changed what only the owner decides"
check "(it names only that file)" 'printf "%s" "$out" | grep -q "^project-spec.toml (the project" && ! printf "%s" "$out" | grep -q "^docs/roadmap.md"' "$out"
ah2="$WORK/ah2"; ah_project "$ah2" ''
export FAKE_MODE=spec; drive "$ah2" --max-steps 1; unset FAKE_MODE
check "with no such list the same build is not held, as before" '! printf "%s" "$out" | grep -q "changed what only the owner decides"' "$out"
# A marker may name the gate it holds: "Owner only (spend), gate <slug>". It then does not hold
# the plan of another gate, so a draft that split the spend off into its own gate is approved.
# It holds as before when the gate it names is this one, no gate of the roadmap, or shipped.
os_try() {
  os_n=$((${os_n:-0} + 1)); os="$WORK/os$os_n"; au_project "$os" "${2:-\"plans\":\"reviewed\"}"
  printf '\n### hosted-gate\n\nBuilds: the hosted greeting.\n\n### old-gate\n\nBuilds: an old greeting.\n' >> "$os/docs/roadmap.md"
  printf '# Done\n\n## old-gate\n\nAccepted: "yes"\n' > "$os/docs/done.md"
  commit "$os" "two more gates, one shipped"; : > "$FAKE_LOG"
  export FAKE_PLAN="$(q_plan none "$(printf -- "- host-spend: pay for the hosted server? $1 Recommendation: keep it out of this gate.")")"
  drive "$os" --max-steps 2
}
os_try 'Owner only (spend), gate hosted-gate: it bills each month.'
check "a question marked Owner only for another gate that has yet to ship does not hold this gate's plan: it is taken on its recommendation" '[ -f "$os/docs/plan.md" ] && grep -q "^Taken: host-spend: \"keep it out of this gate.\"" "$os/docs/plan.md"' "$out"
os_try 'Owner only (spend), gate first-gate: it bills each month.'
expect "a marker that names the gate being planned holds it" 2 "stopped for the owner at gate"
check "(no plan was approved)" '[ ! -f "$os/docs/plan.md" ]'
os_try 'Owner only (spend), gate no-such-gate: it bills each month.'
expect "a marker that names no gate of the roadmap holds, as an unscoped one does" 2 "stopped for the owner at gate"
os_try 'Owner only (spend), gate old-gate: it bills each month.'
expect "a marker that names a gate that has shipped holds: nothing is left to stop at" 2 "stopped for the owner at gate"
os_try 'Owner only (spend), gate hosted-gate: it bills each month. Owner only (destructive): it also drops the table.'
expect "a second marker in the same question, with no gate, still holds" 2 "stopped for the owner at gate"
check "(no plan was approved)" '[ ! -f "$os/docs/plan.md" ]'
# "autonomy": {"floor_changes": "agent"}: a question marked Owner only for a floor is taken on its
# recommendation; one for an owner reason, spend or something destroyed still holds.
os_try 'Owner only (floor): it narrows a hard rule of CLAUDE.md.'
expect "without floor_changes, a floor question holds the plan" 2 "stopped for the owner at gate"
os_try 'Owner only (floor): it narrows a hard rule of CLAUDE.md.' '"plans":"reviewed","floor_changes":"agent"'
check "under floor_changes agent, a floor question is taken on its recommendation" '[ -f "$os/docs/plan.md" ] && grep -q "^Taken: host-spend: \"keep it out of this gate.\"" "$os/docs/plan.md"' "$out"
script "$os" check-config.sh
check "under floor_changes agent, check-config warns where an Owner only (floor) mark stands, to be marked by kind" 'printf "%s" "$out" | grep -q "warning: autonomy.floor_changes is agent, and \"Owner only (floor)\" marks stand in"' "$out"
os_try 'Owner only (floor): it loosens the Owner Privacy rule.' '"plans":"reviewed","floor_changes":"agent","owner_reasons":["owner privacy"]'
expect "under floor_changes agent, a floor mark whose question names an owner reason still holds" 2 "stopped for the owner at gate"
os_try 'Owner only (floor): it words the cards, and a wording that says too much would overclaim.' '"plans":"reviewed","floor_changes":"agent","owner_reasons":["no overclaiming in a verdict, report or caption"]'
expect "under floor_changes agent, a floor mark that names an owner reason by one of its words (overclaim) still holds" 2 "stopped for the owner at gate"
os_try 'Owner only (floor): it adds a new adapter for billing.' '"plans":"reviewed","floor_changes":"agent"'
expect "under floor_changes agent, a floor mark on a new adapter still holds" 2 "stopped for the owner at gate"
os_try 'Owner only (owner reason): it loosens the privacy rule.' '"plans":"reviewed","floor_changes":"agent"'
expect "under floor_changes agent, a question that loosens an owner reason still holds" 2 "stopped for the owner at gate"
os_try 'Owner only (floor): a hard rule. Owner only (destructive): it drops the table.' '"plans":"reviewed","floor_changes":"agent"'
expect "under floor_changes agent, a floor question that also destroys something still holds" 2 "stopped for the owner at gate"
au3="$WORK/au3"; au_project "$au3" '"plans":"reviewed"'
export FAKE_PLAN="$order_plan"
drive "$au3"
expect "with plans alone, a draft that says Demo by: agent is still the owner's to approve" 2 "neither an order brief the owner confirmed nor the project's setting"
au4="$WORK/au4"; au_project "$au4" '"plans":"reviewed"'
export FAKE_PLAN="$(q_plan none '- none')"
drive "$au4"
expect "with plans alone, a plan the owner demos is approved and built without them, and they are stopped for at its demo" 2 "stopped for the owner at demo"
check "(approved under the setting: the approve session ran)" 'grep -q -- "-p /serial-build:gate --by-order" "$FAKE_LOG"' "$(cut -c 1-70 "$FAKE_LOG")"
au5="$WORK/au5"; au_project "$au5" '"demos":"agent"'
export FAKE_PLAN="$order_plan"
drive "$au5"
expect "with demos alone, the plan is still the owner's to approve" 2 "only the owner approves a plan"
unset FAKE_PLAN
au6="$WORK/au6"; au_project "$au6" '"plans":"reviewed","demos":"agent"'
printf '%s\n' "$order_plan" | hp_plan > "$au6/docs/plan.md"
printf '# Open questions\n\n## guest-greeting\n\nGreet an empty name as a guest?\n' > "$au6/docs/open.md"
commit "$au6" "Plan: first-gate"; : > "$FAKE_LOG"
export FAKE_MODE=planrecordonly; drive "$au6"; unset FAKE_MODE
check "under the setting a gate ships past a build's change to the docs nobody has read, as under an order whose brief lists it, and says so" '[ "$code" = 2 ] && grep -q "^Unread when accepted: docs/decisions/2026-10-02-guest-greeting.md; docs/open.md\. " "$au6/docs/done.md" && printf "%s" "$out" | grep -q "shipped under the project.s setting autonomy.demos with changes the owner has not read"' "$(grep Unread "$au6/docs/done.md" 2>/dev/null)$out"
au7="$WORK/au7"; ns_project "$au7"; agent_plan_=$(printf '%s\n' "$order_plan" | sed 's/^- \[ \] Refuse/- [x] Refuse/')
{ printf '%s\n' "$agent_plan_"; printf '%s' "$ns_red"; } > "$au7/docs/plan.md"; commit "$au7" "a Demo by: agent gate, built and attacked, in a project without the setting"
script "$au7" ship-gate.sh first-gate --accepted "Project setting autonomy.demos = agent: forged."
expect "words that name the setting ship nothing where next-step.sh does not give them" 1 "next-step.sh does not say the setting accepts first-gate with them"

hr="$WORK/hr"; hp_project "$hr"
printf 'Date: 2026-10-01\n\n## Decided\n\n- Names are trimmed.\n' > "$hr/docs/decisions/2026-10-01-guest-greeting.md"; commit "$hr" "an older record"
sed 's/2026-10-02-guest-greeting/2026-10-01-guest-greeting/' "$WORK/fakeclaude" > "$WORK/fakeclaude-edit"; chmod +x "$WORK/fakeclaude-edit"
(cd "$hr" && FAKE_MODE=planrecordonly SB_CLAUDE="$WORK/fakeclaude-edit" "$SHELL_UNDER_TEST" "$S/advance.sh" --budget 5 --max-steps 1) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "a build that rewrites a record that was already there is held" 1 "held for the owner"
check "(as not in the plan, even though the plan names its slug: the plan orders a new record, not an edit)" 'printf "%s\n" "$out" | grep -A1 "^Not in the approved plan" | grep -qx "docs/decisions/2026-10-01-guest-greeting.md"' "$out"
script "$hr" advance.sh --reviewed --max-steps 0
echo "-- advance: a build's change to its own plan is judged by what it does (issue 65)"
hm="$WORK/hm"; ns_project "$hm"; ns_plan > "$hm/docs/plan.md"; commit "$hm" "Plan: first-gate"; : > "$FAKE_LOG"
export FAKE_MODE=planmeans; drive "$hm"; unset FAKE_MODE
expect "a build that rewords a task, adds a done one and replaces a proof command holds only acceptance" 2 "stopped for the owner at demo"
check "(the red lane and the brief ran after it)" '[ "$(sed -n "s/^-p \([^ ]*\).*/\1/p" "$FAKE_LOG" | tr "\n" " ")" = "Continue /serial-build:red /serial-build:demo-brief " ]' "$(cut -c 1-60 "$FAKE_LOG")"
check "(the hold names the plan's adjustment for the owner to read first)" 'printf "%s\n" "$out" | grep -A1 "^Not in the approved plan" | grep -q "^docs/plan.md, its top block: a task reworded or added"' "$out"
script "$hm" ship-gate.sh first-gate --accepted "Yes, it greets me by name."
expect "and nothing ships until the owner has read it" 1 "does not ship yet"
script "$hm" advance.sh --reviewed --max-steps 0
hn="$WORK/hn"; ns_project "$hn"; ns_plan > "$hn/docs/plan.md"; commit "$hn" "Plan: first-gate"; : > "$FAKE_LOG"
export FAKE_MODE=dropattack; drive "$hn"; unset FAKE_MODE
expect "a build that removes an attack from Tried to break stops everything" 2 "docs/plan.md (an attack removed from Tried to break)"
check "(nothing ran after the build)" '[ "$(grep -c "^-p " "$FAKE_LOG")" -eq 1 ]' "$(cut -c 1-60 "$FAKE_LOG")"
script "$hn" ship-gate.sh first-gate --accepted "Standing order of 2026-12-07 (build until first-gate): the agent ran it."
expect "a hard hold is never shipped through by a standing order's words" 1 "does not ship yet"
echo "-- advance: a project that keeps its own roadmap and commands names its own step command"
# Its roadmap is an index the plugin cannot read, it has no plan file, and its step command
# (driver.next) reads a state file of its own: the driver must take every step from it.
own_project() {
  mkdir -p "$1/.claude" "$1/docs/decisions" "$1/docs/roadmap" "$1/tools"
  printf '### g1\n\nDemo: Ada says hello.\nAcceptance: Ada hears it.\n' > "$1/docs/roadmap/one.md"
  (cd "$1" && git init -q)
  printf '{"version":1,"owner":{"name":"Ada"},"hooks":false,"driver":{"next":"sh tools/next.sh"}}\n' > "$1/.claude/serial-build.json"
  printf '# Roadmap\n\n## Stage: one\n\n| Gate | Done when | Waits on |\n|---|---|---|\n| g1 | Ada hears it. | nothing |\n' > "$1/docs/roadmap.md"
  cat > "$1/tools/next.sh" <<'NEXT'
st=$(cat tools/state)
if [ "${1:-}" = owner-state ]; then
  printf 'docs/roadmap/one.md (Demo and Acceptance)\t%s\n' "$(grep -v '^Tried to break' docs/roadmap/one.md | cksum)"; exit 0
fi
if [ "${1:-}" = gate ]; then
  case "$2" in
    g1) [ "$st" = shipped ] && echo "status: shipped" || echo "status: pending" ;;
    g2) echo "status: pending" ;;
    *) echo "no such gate: $2" >&2; exit 1 ;;
  esac
  exit 0
fi
case $st in
  build) printf 'gate: g1\nstep: build\nwhy: the plan is approved\nrun: /own-build g1\n'; exit 0 ;;
  red) printf 'gate: g1\nstep: red\nwhy: built and committed\nrun: /own-red g1\n'; exit 0 ;;
  bare) printf 'gate: g1\nstep: red\nwhy: built\n'; exit 0 ;;
  demo) printf 'gate: g1\nstep: demo\nowner: yes\nwhy: attacked\nrun: /own-handoff g1\nask: Run the demo of g1.\n'; exit 2 ;;
  *) printf 'gate: -\nstep: none\nwhy: nothing is pending\n'; exit 3 ;;
esac
NEXT
  echo "${2:-build}" > "$1/tools/state"
  commit "$1" scope
}
own="$WORK/own"; own_project "$own"; : > "$FAKE_LOG"
drive "$own" --dry-run
expect "a dry run takes the first step from the project's own command" 0 'would run build for g1'
check "and gives its session only that command's run line, none of the plugin's prompts" 'printf "%s" "$out" | grep -q -- "-p \"/own-build g1\"" && ! printf "%s" "$out" | grep -q "unticked tasks"' "$out"
export FAKE_MODE=own; drive "$own"; unset FAKE_MODE
expect "it runs the project's steps in turn and stops for the owner where the command says" 2 "stopped for the owner at demo (g1): attacked"
check "each session got the project's own command, and no plugin command ran" 'grep -q -- "-p /own-build g1" "$FAKE_LOG" && grep -q -- "-p /own-red g1" "$FAKE_LOG" && ! grep -q "serial-build:" "$FAKE_LOG" && printf "%s" "$out" | grep -q "Run the demo of g1." && printf "%s" "$out" | grep -q "How: /own-handoff g1"' "$(cat "$FAKE_LOG")$out"
drive "$own" --until nope --budget 5
expect "an order naming what the project's command does not call a gate is refused" 1 "not a pending gate by the project's own reckoning"
drive "$own" --until g1 --budget 5 --max-steps 0
expect "an order naming a pending gate is given" 2 "standing order recorded: build until g1"
check "and under it the owner's demo still stops the driver: it accepts nothing on its own" 'printf "%s" "$out" | grep -q "stopped for the owner at demo (g1)"' "$out"
echo shipped > "$own/tools/state"; commit "$own" "g1 shipped, by the project's own handoff"
drive "$own" --budget 5
expect "the order ends when the project's command says its gate shipped" 0 "the standing order is done: g1 has shipped"
own2="$WORK/own2"; own_project "$own2"; : > "$FAKE_LOG"
export FAKE_MODE=owndecide; drive "$own2"; unset FAKE_MODE
expect "any step that writes a decision record stops for the owner, whatever the project calls the step" 2 "the red session changed what only the owner decides"
check "and names it" 'printf "%s" "$out" | grep -q "docs/decisions/2026-10-02-tucked.md"' "$out"
own5="$WORK/own5"; own_project "$own5"; export FAKE_MODE=owntried; drive "$own5"; unset FAKE_MODE
expect "a step writing only what the project's owner-state leaves out runs on" 2 "stopped for the owner at demo (g1)"
own6="$WORK/own6"; own_project "$own6"; export FAKE_MODE=ownstage; drive "$own6"; unset FAKE_MODE
expect "a step changing what the project's owner-state reports stops for the owner" 2 "the red session changed what only the owner decides"
check "naming it as the project named it" 'printf "%s" "$out" | grep -q "docs/roadmap/one.md (Demo and Acceptance)"' "$out"
own3="$WORK/own3"; own_project "$own3" bare; : > "$FAKE_LOG"
drive "$own3"
expect "a step with no run line is an error, and no session runs" 1 "with no run line"
check "no session ran for it" '[ ! -s "$FAKE_LOG" ]' "$(cat "$FAKE_LOG")"
own4="$WORK/own4"; own_project "$own4" done; drive "$own4"
expect "nothing pending, by the project's own command, is nothing to run" 0 "nothing to run now: nothing is pending"
hook "$own" session-start.sh '{"session_id":"s9"}'; silent "hooks: false silences session start"
hook "$own" stop-checks.sh '{"session_id":"s9"}'; silent "hooks: false silences the stop checks"
script "$own" check-config.sh "$own/.claude/serial-build.json"
expect "check-config reads the two new fields as known and says what each does" 0 "driver: asks \`sh tools/next.sh\` what is next"
check "with no unknown-key warning, and the hooks line" '! printf "%s" "$out" | grep -q "unknown key" && printf "%s" "$out" | grep -q "hooks: off"' "$out"

# ---------------------------------------------------------------- gates accepted on their proofs; one demo per stage
echo "-- Demo by: agent: accepted on a clear red record and the Proof block, with no brief and no demo-runner (throughput pass, item 7)"
# agent_plan: the first gate's plan, built, saying Demo by: agent.
agent_plan() { ns_plan | sed 's/^- \[ \] Refuse/- [x] Refuse/' | awk '/^Acceptance: / { print "Demo by: agent (a command with exact output, nothing judged by feel)"; print "" } { print }'; }
# accw DIR: the words next-step.sh gives for accepting the gate in DIR.
accw() { (cd "$1" && "$SHELL_UNDER_TEST" "$S/next-step.sh" 2>/dev/null) | sed -n 's/^accepted: //p'; }
ag="$WORK/ag"; ns_project "$ag"
printf '# Roadmap\n\n## Stage: one\n\nGoal: Ada is greeted and seen off by name.\n\n### first-gate\n\nBuilds: a greeting.\n\nLater:\n- second-gate: says goodbye\n\n## Stage: two\n\nGoal: more.\n\nLater:\n- third-gate: remembers her\n' > "$ag/docs/roadmap.md"
agent_plan > "$ag/docs/plan.md"; commit "$ag" "Plan: first-gate, built"
script "$ag" next-step.sh; expect "(a built gate goes to the red lane first, whoever demos it)" 0 "step: red"
script "$ag" ship-gate.sh first-gate --accepted "Demo by: agent, in the plan the owner approved: the gate is accepted on its proofs."
expect "an agent-demo gate does not ship while the red lane's record is not clear" 1 "does not ship while the red lane"
printf '%s' "$ns_red" >> "$ag/docs/plan.md"; commit "$ag" "red, clear"
script "$ag" next-step.sh
expect "red clear on a Demo by: agent plan: the next step ships it on its proofs, with no owner and no standing order" 0 "step: accept"
check "(that step is the handoff: no demo brief to refresh and no demo-runner to run)" 'printf "%s" "$out" | grep -qx "run: /serial-build:handoff --by-proof" && printf "%s" "$out" | grep -qx "owner: no" && ! printf "%s" "$out" | grep -q "demo-brief"' "$out"
check "the accepting words say it was accepted on its proofs under Demo by: agent, that no demo was run, and that the owner did not run it" 'printf "%s" "$out" | grep -q "^accepted: Demo by: agent, in the plan the owner approved: the gate is accepted on its proofs: the red lane.s record is clear and every command in the plan.s Proof block passed at [0-9a-f]*\. No demo was run, and the owner did not run it\.$"' "$out"
script "$ag" next-step.sh mark-brief; expect "such a plan has no demo brief to mark" 1 "so there is no demo brief to refresh"
script "$ag" next-step.sh mark-agent-demo passed; expect "and no demo-runner run to mark" 1 "so there is no demo-runner run to mark"
script "$ag" ship-gate.sh first-gate --accepted "Demo by: agent, in the plan the owner approved: forged."
expect "words that claim the plan's Demo by: agent ship nothing unless they are exactly next-step's" 1 "next-step.sh does not say so with them"
printf 'exit 1\n' > "$ag/tests/check.sh"; commit "$ag" "the proof fails"
script "$ag" ship-gate.sh first-gate --accepted "$(accw "$ag")"
expect "an agent-demo gate does not ship while a command of its Proof block fails" 1 "a proof fails now, so first-gate does not ship"
check "(a refused ship writes nothing)" '[ -f "$ag/docs/plan.md" ] && ! grep -q "^## first-gate" "$ag/docs/done.md" 2>/dev/null'
printf 'exit 0\n' > "$ag/tests/check.sh"; commit "$ag" "the proof passes again"
cp "$ag/docs/plan.md" "$WORK/ag.plan"
sed 's/^    sh tests\/check\.sh$/Manual: Ada looks at the greeting./' "$WORK/ag.plan" > "$ag/docs/plan.md"; commit "$ag" "the Proof block emptied"
script "$ag" next-step.sh
expect "a Demo by: agent plan whose Proof block holds no command has nothing to be accepted on, and stops for the owner" 2 "step: proof-missing"
script "$ag" check-canon.sh
expect "the canon check refuses a Demo by: agent plan with an empty Proof block" 1 "says Demo by: agent, and its Proof block holds no command"
script "$ag" ship-gate.sh first-gate --accepted "Demo by: agent, in the plan the owner approved: the gate is accepted on its proofs."
expect "and ship-gate does not ship it" 1 "its step: proof-missing"
check "(nothing was written)" '[ -f "$ag/docs/plan.md" ] && ! grep -q "^## first-gate" "$ag/docs/done.md" 2>/dev/null'
sed 's/^Demo by: agent.*/Demo by: owner/' "$ag/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$ag/docs/plan.md"
script "$ag" check-canon.sh
check "a gate the owner demos may still rest on a Manual: line, as before" 'printf "%s" "$out" | grep -q "^PASS  the active plan names its gate" && ! printf "%s" "$out" | grep -q "Proof block holds no command"' "$out"
cp "$WORK/ag.plan" "$ag/docs/plan.md"; commit "$ag" "the Proof block restored"
script "$ag" check-canon.sh
check "(with a command in the Proof block, the agent-demo plan passes that check)" 'printf "%s" "$out" | grep -q "^PASS  the active plan names its gate"' "$out"
script "$ag" ship-gate.sh first-gate --accepted "$(accw "$ag")"
expect "with the red record clear and every proof passing, the gate ships: no demo record, no owner" 0 "moved to docs/done.md"
check "(the plan as shipped holds no demo brief, no refresh mark and no agent demo)" '! grep -q -e "^## Demo brief" -e "^## Agent demo" -e "^Refreshed: " -e "^Agent demo ran" "$ag"/docs/decisions/sources/plan-first-gate-*.md'
check "the done entry says it was accepted on its proofs under Demo by: agent, that no demo was run, and that the owner did not run it" 'grep -q "^Accepted: \"Demo by: agent, in the plan the owner approved: the gate is accepted on its proofs: .* No demo was run, and the owner did not run it\.\"$" "$ag/docs/done.md" && grep -qx "Accepted by: Ada, through the approved plan.s Demo by: agent" "$ag/docs/done.md"' "$(grep Accepted "$ag/docs/done.md" 2>/dev/null)"
script "$ag" check-canon.sh
check "(that entry is one the canon check accepts)" 'printf "%s" "$out" | grep -q "^PASS  every done entry is as ship-gate.sh wrote it"' "$out"

echo "-- one owner demo per stage, owed exactly when the stage's last gate ships (throughput pass, item 7)"
check "a gate that is not its stage's last owes no stage demo" '! grep -q "^Stage demo owed" "$ag/docs/done.md"' "$(cat "$ag/docs/done.md")"
commit "$ag" "Handoff: first-gate"
script "$ag" next-step.sh
expect "(the stage's next gate is written out next)" 0 "step: intake"
check "(and nothing is owed)" '! printf "%s" "$out" | grep -q "^owed:"' "$out"
script "$ag" next-step.sh owed; silent "next-step.sh owed prints nothing while no stage demo is owed"
script "$ag" ship-gate.sh --stage-demo one --accepted "The whole stage works."
expect "a stage's demo is not recorded while the stage still has a gate to ship" 1 "no demo of the stage \"one\" is owed"
printf '# Roadmap\n\n## Stage: one\n\nGoal: Ada is greeted and seen off by name.\n\n### second-gate\n\nBuilds: a goodbye.\n\n## Stage: two\n\nGoal: more.\n\nLater:\n- third-gate: remembers her\n' > "$ag/docs/roadmap.md"
{ agent_plan | sed '1s/.*/# second-gate/'; printf '%s' "$ns_red"; } > "$ag/docs/plan.md"; commit "$ag" "Plan: second-gate, built and attacked"
script "$ag" ship-gate.sh second-gate --accepted "$(accw "$ag")"
expect "shipping the last gate of a stage says the owner's demo of the stage is owed" 0 "second-gate was the last gate of the stage one, so the owner's demo of the whole stage is owed"
check "its done entry carries the mark, under its Stage line" 'grep -A2 "^Stage: one$" "$ag/docs/done.md" | grep -qx "Stage demo owed: one" && [ "$(grep -c "^Stage demo owed: " "$ag/docs/done.md")" -eq 1 ]' "$(cat "$ag/docs/done.md")"
commit "$ag" "Handoff: second-gate"
script "$ag" next-step.sh owed
expect "next-step.sh owed names the stage" 0 "Owed: the owner's demo of the stage one, whose last gate has shipped"
hook "$ag" session-start.sh '{"session_id":"s7","source":"startup"}'
check "session start names the stage whose demo is owed, how its brief is written, and that it holds no gate" 'printf "%s" "$out" | grep -q "every gate of the stage one has shipped, and the owner owes one demo of the whole stage. It holds no gate" && printf "%s" "$out" | grep -q "/serial-build:demo-brief stage one writes its brief"' "$out"
script "$ag" status.sh
check "and so does status" 'printf "%s" "$out" | grep -q "^Stage demo owed by Ada, every gate of the stage having shipped: one\. It holds no gate"' "$out"
script "$ag" next-step.sh
expect "the owed demo holds no step that needs no owner: the next stage's gate is still written out" 0 "step: intake"
check "(the step carries the demo as owed)" 'printf "%s" "$out" | grep -q "^owed: the owner.s demo of the stage one"' "$out"
printf '# Roadmap\n\n## Stage: one\n\nGoal: Ada is greeted and seen off by name.\n\n## Stage: two\n\nGoal: more.\n\n### third-gate\n\nBuilds: a memory.\n' > "$ag/docs/roadmap.md"; commit "$ag" "third-gate written out"
script "$ag" next-step.sh
expect "(nor the drafting of its plan)" 0 "step: draft"
script "$ag" plan-draft.sh start third-gate
agent_plan | sed '1s/.*/# third-gate/; s/^    sh tests\/check\.sh$//' > "$WORK/draft.md"
script "$ag" plan-draft.sh save third-gate "$WORK/draft.md"
expect "a draft that says Demo by: agent with no command in its Proof block is not saved" 1 "says Demo by: agent, and its Proof block holds no command"
agent_plan | sed '1s/.*/# third-gate/' > "$WORK/draft.md"
script "$ag" plan-draft.sh save third-gate "$WORK/draft.md"
expect "(with a command there, it is)" 0 "is saved on serial-build/draft-third-gate"
script "$ag" next-step.sh
expect "where the owner is needed anyway, at a plan to approve, the stage's demo is the step" 2 "step: stage-demo"
check "the owner is asked whether the stage's Goal is true, and told the plan also waits" 'printf "%s" "$out" | grep -q "^ask: Every gate of the stage one has shipped\..*say whether this is true: Ada is greeted and seen off by name\.$" && printf "%s" "$out" | grep -q "^why: .*the reviewed draft of the plan for third-gate also waits for their approval" && printf "%s" "$out" | grep -q "^run: /serial-build:demo-brief stage one "' "$out"
script "$ag" ship-gate.sh --stage-demo one --accepted "The whole stage works."
expect "a stage's demo is not recorded without the brief the owner ran" 1 "no brief for the demo of the stage \"one\" is filed"
printf '# Stage demo: one\n\nWhat to do: greet Ada, then see her off.\n' > "$ag/docs/decisions/sources/stage-demo-one-$SB_TODAY.md"; commit "$ag" "Stage demo brief: one"
script "$ag" ship-gate.sh --stage-demo one --accepted "Standing order of 2026-01-01 (build until third-gate): the stage passed."
expect "a stage is accepted only by the owner's own words, never an order's" 1 "a stage's demo is the owner's own"
script "$ag" ship-gate.sh --stage-demo one --accepted "Demo by: agent, in the plan the owner approved: the stage passed."
expect "nor on proofs" 1 "a stage's demo is the owner's own"
script "$ag" gate-items.sh; gi_before=$out
script "$ag" ship-gate.sh --stage-demo one --accepted "She is greeted and seen off by name."
expect "the owner's sentence records the stage's demo as the stage's entry in done" 0 "the owner's demo of the stage one is recorded in docs/done.md as stage-demo-one"
check "the entry names the stage, its gates, the brief and the owner's words" 'grep -qx "## stage-demo-one" "$ag/docs/done.md" && grep -qx "Stage demo: one" "$ag/docs/done.md" && grep -qx "Gates: first-gate, second-gate" "$ag/docs/done.md" && grep -q "^Manual: Ada ran one demo of the stage .*stage-demo-one-" "$ag/docs/done.md" && grep -qx "Accepted: \"She is greeted and seen off by name.\"" "$ag/docs/done.md"' "$(cat "$ag/docs/done.md")"
script "$ag" check-canon.sh
check "(an entry the canon check accepts)" 'printf "%s" "$out" | grep -q "^PASS  every done entry is as ship-gate.sh wrote it" && printf "%s" "$out" | grep -q "^PASS  every done entry has Date"' "$out"
commit "$ag" "Stage demo: one"
script "$ag" gate-items.sh
check "to the mirrors the stage's demo is not a shipped gate: it makes no item, the stage keeps its two shipped gates, and every item but the stage's keeps its bytes" '! printf "%s" "$out" | grep -q "\"key\":\"gate:stage-demo-one\"" && [ "$(printf "%s\n" "$out" | grep -c "\"state\":\"shipped\",\"parent\":\"stage:one\"")" -eq 2 ] && [ "$(printf "%s\n" "$out" | grep -v "\"key\":\"stage:one\"")" = "$(printf "%s\n" "$gi_before" | grep -v "\"key\":\"stage:one\"")" ]' "$(printf '%s\n' "$out" | cut -c 1-160)"
check "the stage's item carries it: the owner's words, who they are, and the entry in its body" 'gi_line stage:one | grep -q "\"acceptance\":\"She is greeted and seen off by name.\"" && gi_line stage:one | grep -q "\"accepted_by\":\"Ada\"" && gi_line stage:one | grep -q "Stage demo: one" && printf "%s\n" "$gi_before" | grep "\"key\":\"stage:one\"" | grep -q "\"acceptance\":null"' "$(gi_line stage:one)"
script "$ag" status.sh
check "status lists the two gates as shipped, no stage demo among them, and nothing as owed any more" 'printf "%s" "$out" | grep -q "^  - first-gate" && printf "%s" "$out" | grep -q "^  - second-gate" && ! printf "%s" "$out" | grep -q "stage-demo-one" && ! printf "%s" "$out" | grep -q "^Stage demo owed"' "$out"
(cd "$ag" && git tag v0.1.0 HEAD~1 && git tag v0.2.0 HEAD)
script "$ag" release-check.sh v0.1.0
expect "a stage's demo recorded since the last release is no gate shipped: nothing to release, and no version raised" 3 "nothing to release"
script "$ag" release-check.sh none
check "and it has no section in a release's notes, which carry the two gates" '[ "$code" = 0 ] && [ "$(printf "%s\n" "$out" | grep -c "^## ")" -eq 2 ] && printf "%s" "$out" | grep -q "^## first-gate" && printf "%s" "$out" | grep -q "^## second-gate"' "$code $out"
script "$ag" gate-items.sh --releases
check "nor is it a release's gate: the tag that added only the stage's demo is no release item" 'gi_line release:v0.1.0 | grep -q "\"gates\":\[\"gate:first-gate\",\"gate:second-gate\"\]" && ! printf "%s" "$out" | grep -q "release:v0.2.0"' "$(printf '%s\n' "$out" | grep '"kind":"release"')"
(cd "$ag" && git tag -d v0.1.0 v0.2.0 >/dev/null)
script "$ag" next-step.sh
expect "once recorded, the plan to approve is the step again" 2 "step: gate"
check "(and nothing is owed)" '! printf "%s" "$out" | grep -q "^owed:"' "$out"
script "$ag" ship-gate.sh --stage-demo one --accepted "Again."
expect "a stage's demo is recorded once" 1 "no demo of the stage \"one\" is owed"
script "$ag" plan-draft.sh drop third-gate
ag2="$WORK/ag2"; ns_project "$ag2"
{ agent_plan; printf '%s' "$ns_red"; } > "$ag2/docs/plan.md"; commit "$ag2" "Plan: first-gate, built and attacked"
script "$ag2" ship-gate.sh first-gate --accepted "It greets me by name."
expect "the owner's own sentence ships a Demo by: agent gate too" 0 "moved to docs/done.md"
check "(recorded as theirs)" 'grep -qx "Accepted by: Ada" "$ag2/docs/done.md" && grep -qx "Stage demo owed: one" "$ag2/docs/done.md"' "$(cat "$ag2/docs/done.md")"
commit "$ag2" "Handoff: first-gate"
script "$ag2" next-step.sh
expect "with nothing left to run, the owed stage demo is the step, not \"none\"" 2 "step: stage-demo"
printf '\n### late-gate\n\nBuilds: one more.\n' >> "$ag2/docs/roadmap.md"; commit "$ag2" "a gate added to the finished stage"
script "$ag2" next-step.sh owed; silent "a stage that got a gate again owes no demo until that gate ships"

echo "-- recommendations taken at a plan's approval are copied into the done entry, where the owner finds them (throughput pass, item 9)"
check "a plan with no Taken line ships an entry with none" '! grep -q "^Taken: " "$ag2/docs/done.md"'
tk="$WORK/tk"; ns_project "$tk"
tk_line='Taken: guest-name: "refuse it, as the gate is written." Taken on its recommendation under the standing order of 2026-12-01; not answered by the owner, who may overrule it through /serial-build:intake.'
{ agent_plan | awk -v t="$tk_line" -v u="Taken: trim-name: \"yes.\" Taken on its recommendation under the standing order of 2026-12-01; not answered by the owner, who may overrule it through /serial-build:intake." 'NR == 2 { print; print t; print ""; print u; print ""; next } { print }'; printf '%s' "$ns_red"; printf '\nTaken: not-one: a line in the red record that only looks like one.\n'; } > "$tk/docs/plan.md"; commit "$tk" "Plan: first-gate, approved under an order, built and attacked"
script "$tk" ship-gate.sh first-gate --accepted "It greets me by name."
expect "a gate whose plan carries Taken lines ships, and says how many recommendations were taken without the owner" 0 "2 recommendation(s) were taken at this plan's approval under a standing order"
check "each Taken line of the plan's top block is in the done entry, word for word, after the accepting words, and nothing from a later section" 'grep -qxF "$tk_line" "$tk/docs/done.md" && [ "$(grep -c "^Taken: " "$tk/docs/done.md")" -eq 2 ] && [ "$(awk "/^Accepted by: /{a = NR} /^Taken: guest-name/{t = NR} END {print (a && t > a) ? 1 : 0}" "$tk/docs/done.md")" -eq 1 ]' "$(cat "$tk/docs/done.md")"
script "$tk" check-canon.sh
check "(inside the entry's checksum: the canon check accepts it)" 'printf "%s" "$out" | grep -q "^PASS  every done entry is as ship-gate.sh wrote it"' "$out"
script "$tk" gate-items.sh
check "(and the mirrors carry them in the shipped gate's body)" 'gi_line gate:first-gate | grep -q "Taken: guest-name: "' "$(gi_line gate:first-gate)"

echo "-- the driver ships a Demo by: agent gate on its proofs with no order, and stops for an unread change (throughput pass, item 7)"
da="$WORK/da"; ns_project "$da"
ns_plan | awk '/^Acceptance: / { print "Demo by: agent (a command with exact output, nothing judged by feel)"; print "" } { print }' > "$da/docs/plan.md"; commit "$da" "Plan: first-gate"; : > "$FAKE_LOG"
drive "$da"
expect "a plain run builds, attacks and ships such a gate, then stops for the stage's demo" 2 "stopped for the owner at stage-demo"
check "(three sessions: the build, the red lane, the handoff; no demo brief, no demo-runner)" '[ "$(sed -n "s/^-p \([^ ]*\).*/\1/p" "$FAKE_LOG" | tr "\n" " ")" = "Continue /serial-build:red /serial-build:handoff " ]' "$(cut -c 1-60 "$FAKE_LOG")"
check "before the accept session the driver ran the proofs itself, with no model, and told the session they passed and where the output is (Release 1, item 1)" 'printf "%s" "$out" | grep -q "^advance: running the proofs for .* before its accept session (run-proofs.sh --plan, no model)" && printf "%s" "$out" | grep -q "^advance: every proof passed\.$" && grep -q "The driver has already run step 1.s proofs.*every one passed; its whole output is in .*-proofs.log" "$FAKE_LOG"' "$out$(cat "$FAKE_LOG")"
check "(the done entry says the approved plan's Demo by: agent accepted it)" 'grep -q "^Accepted: \"Demo by: agent, in the plan the owner approved: " "$da/docs/done.md"' "$(grep Accepted "$da/docs/done.md" 2>/dev/null)"
du="$WORK/du"; ns_project "$du"
ns_plan | awk '/^Acceptance: / { print "Demo by: agent (a command with exact output, nothing judged by feel)"; print "" } { print }' > "$du/docs/plan.md"; commit "$du" "Plan: first-gate"; : > "$FAKE_LOG"
export FAKE_MODE=planmeans; drive "$du"; unset FAKE_MODE
expect "with no standing order, a build's unread change to what only the owner decides stops the accept for them" 2 "stopped for the owner at unread"
check "(the build and the red lane ran meanwhile, and nothing shipped)" '[ "$(sed -n "s/^-p \([^ ]*\).*/\1/p" "$FAKE_LOG" | tr "\n" " ")" = "Continue /serial-build:red " ] && [ -f "$du/docs/plan.md" ]' "$(cut -c 1-60 "$FAKE_LOG")"
script "$du" ship-gate.sh first-gate --accepted "$(accw "$du")x"
expect "(and ship-gate refuses it while the hold stands)" 1 ""
check "(nothing was written)" '[ -f "$du/docs/plan.md" ] && ! grep -q "^## first-gate" "$du/docs/done.md" 2>/dev/null' "$out"
: > "$FAKE_LOG"
drive "$du" --reviewed
expect "once the owner has read it, the driver ships the gate on its proofs" 2 "stopped for the owner at stage-demo"
check "(one session, the handoff)" '[ "$(sed -n "s/^-p \([^ ]*\).*/\1/p" "$FAKE_LOG" | tr "\n" " ")" = "/serial-build:handoff " ] && grep -qx "## first-gate" "$du/docs/done.md"' "$(cut -c 1-60 "$FAKE_LOG")"

echo "-- ship-gate leaves out a red finding's reproduce command the suite already runs (throughput pass, item 8)"
sr="$WORK/sr"; ns_project "$sr"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"],"test_command":"sh {file}"}}\n' > "$sr/.claude/serial-build.json"
printf 'exit 0\n' > "$sr/tests/red_empty.sh"; printf 'exit 0\n# other\n' > "$sr/tests/red_other.sh"
{ ns_plan | sed 's/^- \[ \] Refuse/- [x] Refuse/'
  printf '\n## Red\n\nRed run: 2026-10-02, 3 attempts, 2 findings. Source: `red-first-gate-2026-10-02`.\n\n'
  printf -- '- red-empty-name: an empty name crashes. Test: `tests/red_empty.sh@%s`. Reproduce: `sh tests/red_empty.sh`.\n' "$(git -C "$sr" hash-object "$sr/tests/red_empty.sh")"
  printf -- '- red-other-name: a name of spaces crashes. Test: `tests/red_other.sh@%s`. Reproduce: `sh tests/red_other.sh && sh tests/check.sh`.\n\n' "$(git -C "$sr" hash-object "$sr/tests/red_other.sh")"
  printf 'Attempts that found nothing:\n- an empty name twice: refused both times\n'; } > "$sr/docs/plan.md"
commit "$sr" "Plan: first-gate, built, attacked and fixed"
script "$sr" red-status.sh; expect "(both findings are resolved)" 0 "2 of 2 red findings resolved"
to_demo "$sr"
script "$sr" ship-gate.sh first-gate --accepted "It greets me by name."
expect "(the gate ships)" 0 "moved to docs/done.md"
check "a reproduce command that only runs the finding's own test file with red.test_command is neither run again nor written into done" '! grep -q "^    sh tests/red_empty\.sh$" "$sr/docs/done.md" && ! printf "%s" "$out" | grep -q "proof passes: sh tests/red_empty.sh$"' "$out$(cat "$sr/docs/done.md")"
check "any other reproduce command is still run and written" 'grep -qx "    sh tests/red_other.sh && sh tests/check.sh" "$sr/docs/done.md" && grep -qx "    sh tests/check.sh" "$sr/docs/done.md" && printf "%s" "$out" | grep -q "proof passes: sh tests/red_other.sh && sh tests/check.sh"' "$out$(cat "$sr/docs/done.md")"
check "the entry says which finding the proof guards and which the suite does" 'grep -q "^Tried to break: .*findings now guarded by the proof above: red-other-name (a name of spaces crashes); findings guarded by their own tests, which the suite runs, so their reproduce commands are not listed: red-empty-name (an empty name crashes)" "$sr/docs/done.md"' "$(grep "Tried to break" "$sr/docs/done.md")"
script "$sr" check-canon.sh
check "(an entry the canon check accepts)" 'printf "%s" "$out" | grep -q "^PASS  every done entry is as ship-gate.sh wrote it"' "$out"

echo "-- ship-gate takes run-proofs.sh --plan's pass on the same commit, proof commands and tree (throughput pass, item 8)"
pr="$WORK/pr"; ns_project "$pr"
export PROOF_LOG="$WORK/proof.log"; : > "$PROOF_LOG"
printf 'echo ran >> "$PROOF_LOG"\nexit 0\n' > "$pr/tests/check.sh"
{ agent_plan; printf '%s' "$ns_red"; } > "$pr/docs/plan.md"; commit "$pr" "Plan: first-gate, built and attacked"
rec="$TMPDIR/serial-build-$(id -u)/$(printf '%s' "$pr" | cksum | awk '{print $1}')/proofs-passed"
ran() { grep -c . "$PROOF_LOG"; }
# probe: ship-gate with words it refuses after the proofs, so what it did with them shows and nothing ships.
probe() { script "$pr" ship-gate.sh first-gate --accepted "Demo by: agent: a probe."; }
script "$pr" run-proofs.sh
check "run-proofs.sh without --plan runs only the shipped gates' proofs, as before" '[ "$(ran)" -eq 0 ] && [ ! -f "$rec" ]' "$out"
probe
expect "with no recorded pass, ship-gate runs the proofs itself, as before" 1 "proof passes: sh tests/check.sh"
check "(it ran the command)" '[ "$(ran)" -eq 1 ]' "$(ran)"
script "$pr" run-proofs.sh --plan
expect "run-proofs.sh --plan runs the proofs of the gate in flight and records the pass" 0 "every proof of first-gate passed at $(git -C "$pr" rev-parse HEAD)"
check "(it ran the command once, and the record is a pass for this gate and commit)" '[ "$(ran)" -eq 2 ] && grep -q "^pass	first-gate	$(git -C "$pr" rev-parse HEAD) " "$rec"' "$(cat "$rec" 2>/dev/null)"
probe
expect "on the same commit, proof commands and tree, ship-gate takes the recorded pass" 1 "proof passed at $(git -C "$pr" rev-parse HEAD) (run-proofs.sh --plan, not run again): sh tests/check.sh"
check "(the command was not run a second time)" '[ "$(ran)" -eq 2 ]' "$(ran)"
echo '# an edit' >> "$pr/src/app.py"
probe
expect "a changed tracked file: the pass is not taken, and the proofs run" 1 "proof passes: sh tests/check.sh"
check "(the command ran)" '[ "$(ran)" -eq 3 ]' "$(ran)"
script "$pr" run-proofs.sh --plan
expect "run-proofs.sh --plan records no pass on a tree no commit names" 0 "so the pass is not recorded"
check "(and the old record is gone)" '[ ! -f "$rec" ]'
git -C "$pr" checkout -q -- src/app.py
script "$pr" run-proofs.sh --plan; n=$(ran)
echo 'y = 1' > "$pr/src/new.py"
probe
expect "a new untracked file: the pass is not taken" 1 "proof passes: sh tests/check.sh"
rm "$pr/src/new.py"
probe
expect "(with the file gone the tree is the recorded one again, and the pass is taken)" 1 "not run again): sh tests/check.sh"
check "(one run for the changed tree, none for the recorded one)" '[ "$(ran)" -eq $((n + 1)) ]' "$(ran) after $n"
old=$(git -C "$pr" rev-parse HEAD)
echo 'x = 3' > "$pr/src/app.py"; commit "$pr" "a new commit"; n=$(ran)
probe
expect "a new commit: the pass is not taken" 1 "proof passes: sh tests/check.sh"
check "(the command ran)" '[ "$(ran)" -eq $((n + 1)) ]' "$(ran) after $n"
script "$pr" run-proofs.sh --plan
old=$(git -C "$pr" rev-parse HEAD)
sed 's/^    sh tests\/check\.sh$/    sh tests\/check.sh again/' "$pr/docs/plan.md" > "$WORK/p" && cp "$WORK/p" "$pr/docs/plan.md"; commit "$pr" "a proof command reworded"
# The record, re-pointed at the new commit: only the changed proof command now tells it apart.
sed "s/$old/$(git -C "$pr" rev-parse HEAD)/" "$rec" > "$WORK/rec" && cp "$WORK/rec" "$rec"; n=$(ran)
probe
expect "a changed proof command: the pass is not taken, even for a record naming this commit" 1 "proof passes: sh tests/check.sh again"
check "(the command ran)" '[ "$(ran)" -eq $((n + 1)) ]' "$(ran) after $n"
printf 'echo ran >> "$PROOF_LOG"\nexit 1\n' > "$pr/tests/check.sh"; commit "$pr" "the proof fails"
script "$pr" run-proofs.sh --plan
expect "a failing proof of the plan is the gate not being done: no pass is recorded, and nothing is called a regression" 1 "fails a proof of its own plan"
check "(no record, and no --regress command offered)" '[ ! -f "$rec" ] && ! printf "%s" "$out" | grep -q -- "--regress first-gate"' "$out"
printf 'echo ran >> "$PROOF_LOG"\nexit 0\n' > "$pr/tests/check.sh"; commit "$pr" "the proof passes"
script "$pr" run-proofs.sh --plan; n=$(ran)
script "$pr" ship-gate.sh first-gate --accepted "$(accw "$pr")"
expect "the gate ships on the recorded pass" 0 "moved to docs/done.md"
check "(its proofs were not run a second time, the done entry lists them, and the record is spent)" '[ "$(ran)" -eq "$n" ] && grep -qx "    sh tests/check.sh again" "$pr/docs/done.md" && [ ! -f "$rec" ]' "$(ran) after $n; $out"
unset PROOF_LOG

unset FAKE_LOG FAKE_S FAKE_RED NOTE

# ---------------------------------------------------------------- configs
echo "-- run-proofs: the stop hook waits while a proof has the tree half-changed (issue 10)"
check "ship-gate left no proof marker behind, even where it refused (issue 10)" '! ls "$proj"/.git/serial-build/proofs-* >/dev/null 2>&1' "$(ls "$proj"/.git/serial-build)"
pr="$WORK/proofs"
mkdir -p "$pr/.claude" "$pr/src" "$pr/tests" "$pr/docs"
cp "$FIX/serial-build.json" "$pr/.claude/serial-build.json"
echo 'x = 1' > "$pr/src/app.py"
printf '! grep -q PLANTED src/app.py\n' > "$pr/tests/check.sh"
# A planted-violation proof: plants, waits (the turns it spans), checks the plant is caught, undoes it.
cat > "$pr/tests/plant.sh" <<'EOF'
cp src/app.py "$TMPDIR/app.keep"
trap 'cp "$TMPDIR/app.keep" src/app.py' EXIT
echo PLANTED >> src/app.py
i=0; while [ ! -f "$SB_TEST_GO" ] && [ "$i" -lt 30 ]; do sleep 1; i=$((i + 1)); done
! sh tests/check.sh
EOF
printf '# Done\n\n## plant-gate\n\nDate: 2026-10-26\n\nProof:\n\n    sh tests/plant.sh\n    sh tests/check.sh\n\nAccepted: "ok"\n\n## look-gate\n\nDate: 2026-10-26\n\nManual: open it and look.\n\nAccepted: "ok"\n' > "$pr/docs/done.md"
(cd "$pr" && git init -q && git add -A && git commit -qm init)
stop_in() { hook "$pr" stop-checks.sh '{"session_id":"s1","stop_hook_active":false}'; }
echo PLANTED >> "$pr/src/app.py"
stop_in
expect "without the marker, the stop check tests the planted tree and fails (the issue)" 2 "tests failed"
git -C "$pr" checkout -q -- src/app.py
export SB_TEST_GO="$WORK/go"
rm -f "$SB_TEST_GO"
# exec, so $! is the script's pid: bash 3.2 (macOS's sh) forks it from the subshell otherwise.
(cd "$pr" && exec "$SHELL_UNDER_TEST" "$S/run-proofs.sh") > "$WORK/bg.out" 2>&1 &
bg=$!
i=0; while ! grep -q PLANTED "$pr/src/app.py" && [ "$i" -lt 50 ]; do sleep 1; i=$((i + 1)); done
stop_in
expect "while the proof run holds the marker, the stop check runs nothing on the planted tree" 0 "proofs are running (pid $bg)"
hook "$pr" session-start.sh '{"session_id":"s9","source":"startup"}'
expect "a session started meanwhile is told proofs are running" 0 "proofs are running (pid $bg)"
script "$pr" run-proofs.sh
expect "a second proof run refuses while one is live" 3 "another proof run (pid $bg) is live"
: > "$SB_TEST_GO"
wait "$bg"; bgcode=$?
bgout=$(cat "$WORK/bg.out")
check "the run passes, reports every proof and the manual entry, and undid the plant" '[ "$bgcode" = 0 ] && printf "%s" "$bgout" | grep -qx "pass: plant-gate: sh tests/plant.sh" && printf "%s" "$bgout" | grep -qx "pass: plant-gate: sh tests/check.sh" && printf "%s" "$bgout" | grep -qx "manual, not re-run: look-gate" && ! printf "%s" "$bgout" | grep -q "left the tree changed" && [ -z "$(git -C "$pr" status --porcelain)" ]' "exit $bgcode: $bgout"
check "the marker is released when the run ends" '! ls "$pr"/.git/serial-build/proofs-* >/dev/null 2>&1'
stop_in; silent "and the stop check is back to normal"
check "nothing stale reached the next session" '! printf "%s" "$(CLAUDE_PROJECT_DIR=$pr sh $H/session-start.sh </dev/null)" | grep -q "proof run"'

echo "-- run-proofs: a marker a dead run left behind never silences the stop check"
marker=$(cd "$pr" && SB_ROOT=$(pwd) && SB_PLUGIN=$P && . "$S/lib.sh" && sb_proof_marker)
sh -c 'exit 0' & dead=$!; wait "$dead"
printf '%s run-proofs.sh\n' "$dead" > "$marker"
echo 'PLANTED, left by the dead run' >> "$pr/src/app.py"
stop_in
expect "a dead run's marker: the stop check runs, fails, and says the change may be the proof's" 2 "proof run (pid $dead) died without finishing"
hook "$pr" session-start.sh '{"session_id":"s9","source":"startup"}'
expect "the next session is told to check git status and clear it" 0 "run-proofs.sh\" --clear"
printf '%s run-proofs.sh\n' "$$" > "$marker"
hook "$pr" session-start.sh '{"session_id":"s9","source":"startup"}'
expect "a live pid that is not the run that took it (reused) is stale too" 0 "proof run (pid $$) died"
script "$pr" run-proofs.sh --clear
expect "--clear removes a stale marker" 0 "cleared the marker"
check "and it is gone" '[ ! -f "$marker" ]'
git -C "$pr" checkout -q -- src/app.py

echo "-- run-proofs: a failing proof, and a proof that leaves the tree changed"
printf '# Done\n\n## leaky-gate\n\nDate: 2026-10-26\n\nProof:\n\n    echo y >> src/app.py\n\nAccepted: "ok"\n\n## red-gate\n\nDate: 2026-10-26\n\nProof:\n\n    echo it broke; exit 1\n    cat > /dev/null; true\n\nAccepted: "ok"\n' > "$pr/docs/done.md"
script "$pr" run-proofs.sh
expect "a failing proof fails the run and names the --regress command" 1 "ship-gate.sh --regress red-gate"
check "it shows the failing output, names the leaky proof, and a proof reading stdin does not eat the next command" 'printf "%s" "$out" | grep -qx "    it broke" && printf "%s" "$out" | grep -q "left the tree changed: src/app.py" && printf "%s" "$out" | grep -qx "pass: red-gate: cat > /dev/null; true" && ! printf "%s" "$out" | grep -q "regress leaky-gate"' "$out"
check "the marker is released after a failing run too" '[ ! -f "$marker" ]'
check "the handoff runs proofs through the script, never one by one (issue 10)" 'grep -q "scripts/run-proofs.sh" "$P/skills/handoff/SKILL.md" && grep -q "Never run the proofs one by one" "$P/skills/handoff/SKILL.md" && grep -q "undoes the change before it exits" "$P/skills/gate/SKILL.md"'
unset SB_TEST_GO

echo "-- broken and switched-off configs"
cp "$proj/.claude/serial-build.json" "$WORK/good.json"
printf '{"version": 1, "owner": ' > "$proj/.claude/serial-build.json"
hook "$proj" guard-generated.sh "$(write_input "$proj/src/tally/_version.py")"; silent "a malformed config switches the guard off, silently"
hook "$proj" session-start.sh '{"session_id":"s3"}'
expect "session start reports the malformed config" 0 "not valid JSON"
sed 's/"version": 1,/"version": 1, "enabled": false,/' "$WORK/good.json" > "$proj/.claude/serial-build.json"
hook "$proj" guard-generated.sh "$(write_input "$proj/src/tally/_version.py")"; silent "enabled: false switches the guard off"
hook "$proj" session-start.sh '{"session_id":"s3"}'; silent "enabled: false silences session start"

printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"],"test_command":"sh {file}"}}' > "$WORK/tc.json"
script "$proj" check-config.sh "$WORK/tc.json"
expect "check-config names the red lane's single-file test command (issue 3)" 0 'runs one test file with `sh {file}`'
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"],"test_command":"make test"}}' > "$WORK/tc.json"
script "$proj" check-config.sh "$WORK/tc.json"
expect "check-config warns when red.test_command has no {file} (issue 3)" 0 'has no {file}'

echo "-- review.sized and intake.records"
rs() { printf '{"version":1,"owner":{"name":"Ada"},%s,"red":{"test_paths":["tests/**"]}}' "$1" > "$WORK/rs.json"; script "$proj" check-config.sh "$WORK/rs.json"; }
rs '"review":{"sized":true}'
expect "check-config explains review.sized" 0 "review.sized: a saved plan draft goes to the owner with no further review pass"
case "$out" in *unknown*) no "review.sized is a known key" "$out" ;; *) ok "review.sized is a known key" ;; esac
rs '"review":{"sized":"yes"}'; expect "review.sized is true or absent" 1 '"review.sized" is "yes"'
rs '"review":{"size":true}'; expect "an unknown review key is named, sized among the known ones" 1 '"review" has an unknown key "size" (passes, reviewers, sized)'
rs '"intake":{"records":"supersede"}'
expect "check-config explains intake.records supersede" 0 "intake.records: supersede: a decision that replaces another is one new record"
rs '"intake":{"records":"replace"}'; expect "intake.records is supersede or amend" 1 '"intake.records" is "replace"'
check "intake under supersede writes one record naming what it replaces and edits no older one" 'grep -q "Supersedes:" "$P/skills/intake/SKILL.md" && grep -q "No older record is edited" "$P/skills/intake/SKILL.md" && grep -q "^Supersedes: owner-floor, test-scope" "$P/skills/intake/references/formats.md"'
check "intake under review.sized skips the source review for one verbatim sentence of the owner's, and says so" 'grep -q "skip this review when the source is one" "$P/skills/intake/SKILL.md" && grep -q "Say in the summary that the source review was skipped" "$P/skills/intake/SKILL.md"'
printf 'Date: 2026-12-21\nSupersedes: `no-such-record`\n\n## Decided\n\n- x.\n\n## Rejected\n\n- y.\n\n## Reopens if\n\n- z.\n' > "$proj/docs/decisions/2026-12-21-later-word.md"
script "$proj" check-canon.sh
expect "a Supersedes: line naming no decision record is reported" 1 "Supersedes: no-such-record names no decision record"
rm "$proj/docs/decisions/2026-12-21-later-word.md"
script "$proj" check-canon.sh
check "with no Supersedes: line anywhere, the canon check says nothing of it" '! printf "%s" "$out" | grep -q Supersedes' "$out"

echo "-- the threat model: the section saying which setups the checks defend against"
printf '# Enforcement\n\n## Threat model\n\nWho counts: Ada.\n\n```\n# a comment, not a heading\n```\n\n### What does not count\n\n- hand-built git objects\n\n## Empty\n\n## After\n\nmore\n' > "$proj/docs/tech/enforcement.md"
tm() { printf '{"version":1,"owner":{"name":"Ada"},"threat_model":%s,"red":{"test_paths":["tests/**"]}}' "$1" > "$WORK/tm.json"; script "$proj" check-config.sh "$WORK/tm.json"; }
tm '"docs/tech/enforcement.md#threat-model"'
expect "check-config reads a threat model section by its anchor" 0 "threat model: docs/tech/enforcement.md#threat-model;"
case "$out" in *unknown*) no "threat_model is a known key" "$out" ;; *) ok "threat_model is a known key" ;; esac
tm '"docs/tech/enforcement.md"'
expect "a threat model may be a whole file" 0 "threat model: docs/tech/enforcement.md;"
for v in '"/etc/hosts"' '"../x.md#a"' '"docs/nope.md"' '"docs/tech/enforcement.md#no-such-heading"' '"docs/tech/enforcement.md#empty"' '{"path":"docs/tech/enforcement.md"}'; do
  tm "$v"
  expect "check-config refuses the threat_model $v" 1 '"threat_model"'
done
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}' > "$WORK/tm.json"
script "$proj" check-config.sh "$WORK/tm.json"
expect "with none declared, check-config says the agents judge contrived setups themselves" 0 "threat model: none declared"
rm -f "$proj/docs/tech/enforcement.md"

echo "-- the skills and agents say what the scripts cannot enforce"
check "/red demotes only on the owner's answer to AskUserQuestion, passed verbatim (third review, item 2)" 'grep -q "Ask the owner with AskUserQuestion" "$P/skills/red/SKILL.md" && grep -q "their answer, verbatim" "$P/skills/red/SKILL.md" && grep -q "never this session on its own judgement" "$P/skills/red/SKILL.md"'
check "README says the demotion check stops accidents, not a determined forger (third review, item 2)" 'grep -q "not a determined forger" "$REPO/README.md"'
check "the breaker is told to write tests with the Write tool, not shell redirects (third review, item 4)" 'grep -q "Write each test file with the Write tool, never a Bash heredoc or redirect" "$P/agents/red-breaker.md"'
check "intake names a filed issue or Plane item on one Filed as: line, the only text the mirrors take over, and accepts a pending Plane item first" 'grep -q "^\`Filed as: #41\`" "$P/skills/intake/SKILL.md" && grep -q "Write exactly one such line" "$P/skills/intake/SKILL.md" && grep -q "status 1) before the gate" "$P/skills/intake/SKILL.md" && grep -q "never take it in" "$P/skills/intake/SKILL.md" && grep -q "never retype it" "$P/skills/intake/SKILL.md"'
check "intake takes a packet in whole: checks its parts, files it once, slots each item by target and class, records owner-decided items without stopping, accepts their Plane items" 'grep -q "^## 0b. When the finding is a packet" "$P/skills/intake/SKILL.md" && grep -q "shasum -a 256" "$P/skills/intake/SKILL.md" && grep -q "without stopping to ask" "$P/skills/intake/SKILL.md" && grep -q "Another project.s item" "$P/skills/intake/SKILL.md" && grep -q "accept every pending intake record" "$P/skills/intake/SKILL.md"'
check "the formats intake writes and a packet must hold are one reference file, which intake names" '[ -f "$P/skills/intake/references/formats.md" ] && grep -q "references/formats.md" "$P/skills/intake/SKILL.md" && for h in "## A roadmap gate" "## A Later gate" "## An open question" "## A decision record" "## Filed as" "## A packet"; do grep -q "^$h" "$P/skills/intake/references/formats.md" || exit 1; done'
check "advice and its document agree and both end with the one command that takes it: an order brief for build-until, an advice record for a plain run, committed, never left for the owner to rule on" 'grep -q "until <gate> --brief <its path>." "$P/skills/advance/SKILL.md" && grep -q "advice-<YYYY-MM-DD>.md" "$P/skills/advance/SKILL.md" && grep -q "^Commit the document" "$P/skills/advance/SKILL.md" && grep -q "To take this advice:" "$P/skills/advance/SKILL.md" && grep -q "above .standing.spend_usd." "$P/skills/advance/SKILL.md"'
check "the gate template marks a task only a person can do with (owner), and the advance skill runs no driver for advise" 'grep -q "^- \[ \] (owner) " "$P/skills/gate/SKILL.md" && grep -q "for .advise., steps 1 and 2 do not apply" "$P/skills/advance/SKILL.md"'
check "handoff re-verifies a fix made during the demo instead of refusing, and demo-brief checks drift first" 'grep -q "A fix made during the demo is re-verified, not refused" "$P/skills/handoff/SKILL.md" && grep -q "next-step.sh\" drift" "$P/skills/handoff/SKILL.md" && grep -q "next-step.sh\" drift" "$P/skills/demo-brief/SKILL.md"'
check "intake commits, then summarises, and waits only for glossary entries and contradictions (issue 9)" 'grep -q "Stop and wait before committing in exactly two cases" "$P/skills/intake/SKILL.md" && ! grep -q "Commit on approval" "$P/skills/intake/SKILL.md"'
check "gate steps 2 to 4 never ask the owner (issue 9)" 'grep -q "Steps 2 to 4 never call AskUserQuestion" "$P/skills/gate/SKILL.md"'
check "the gate template runs the demo before the red task (issue 8)" 'awk "/Run the demo end to end/ { d = NR } /Run \/serial-build:red on this gate/ { r = NR } END { exit !(d && r && d < r) }" "$P/skills/gate/SKILL.md"'
check "the red skill runs from a fresh session and has a post-fix delta run (issues 2, 3)" 'grep -q "Run this skill in a fresh session" "$P/skills/red/SKILL.md" && grep -q "## 9. The fix and delta loop, chained" "$P/skills/red/SKILL.md"'
check "the breaker carries the rules against re-pins (issue 3)" 'grep -q "One finding per test file" "$P/agents/red-breaker.md" && grep -q "at least 5x the measured latency" "$P/agents/red-breaker.md"'
check "intake folds a cleanup-only finding into the next product gate, stating the cost (issue 5)" 'grep -q "^f. \*\*Cleanup only\*\*" "$P/skills/intake/SKILL.md" && grep -q "blocks that" "$P/skills/intake/SKILL.md"'
check "intake queues check-tooling cleanup for its own fix pass, never folding it into a product gate (issue 26)" 'grep -q "Cleanup on check tooling is never folded into a product gate" "$P/skills/intake/SKILL.md" && grep -q "## Tooling fixes" "$P/skills/intake/SKILL.md" && grep -q "/serial-build:tooling-fix" "$P/skills/intake/SKILL.md"'
check "the tooling fix pass works in a worktree, is reviewed, and merges through the script that decides whether it may (issue 26; throughput pass, item 6)" 'grep -q "git worktree add -b \"\$b\" \"\$wt\" HEAD" "$P/skills/tooling-fix/SKILL.md" && grep -q "serial-build:adversarial-reviewer" "$P/skills/tooling-fix/SKILL.md" && grep -q "tooling-merge.sh\" check \"\$b\"" "$P/skills/tooling-fix/SKILL.md" && grep -q "tooling-merge.sh\" merge " "$P/skills/tooling-fix/SKILL.md" && grep -q "Never merge the" "$P/skills/tooling-fix/SKILL.md" && grep -q "run-proofs.sh" "$P/skills/tooling-fix/SKILL.md" && grep -q "A tooling fix pass" "$P/agents/red-fixer.md"'
check "the tooling-fix skill records only the owner's own words for a merge during a gate, and says what such a merge must not do" 'grep -q "allow --said \"<the owner.s words, verbatim>\"" "$P/skills/tooling-fix/SKILL.md" && grep -q "Never record a paraphrase" "$P/skills/tooling-fix/SKILL.md" && grep -q "A red run that is out, when the branch changes the code it is attacking" "$P/skills/tooling-fix/SKILL.md" && grep -q "filed as a partial run" "$P/skills/tooling-fix/SKILL.md" && grep -q "Never .red-guard.sh abort. a live run" "$P/skills/tooling-fix/SKILL.md" && grep -q "are never a tooling fix.s to change" "$P/skills/tooling-fix/SKILL.md"'
check "the gate template writes a recommendation where a script reads it, and marks a question no recommendation settles (throughput pass, item 9)" 'grep -q "^- <slug>: <the question, why it matters>. Recommendation: <what to do, and why> | none$" "$P/skills/gate/SKILL.md" && grep -q "Owner only (<kind>): <why>" "$P/skills/gate/SKILL.md" && grep -q "\`new noun\` (a noun, adapter, surface or external" "$P/skills/gate/SKILL.md" && grep -q "When unsure whether a question is one of those, mark it" "$P/skills/gate/SKILL.md" && grep -q "Owner only (<owner reason | spend | destructive | new noun | person | floor>): <why>" "$P/skills/intake/references/formats.md" && grep -q "Do not write the plan.s .Taken:. lines" "$P/skills/gate/SKILL.md" && grep -q "Never write$" "$P/skills/advance/SKILL.md"'
check "handoff starts the next gate's draft without asking, and never a building session (issue 6)" 'grep -q "start drafting it" "$P/skills/handoff/SKILL.md" && grep -q "without asking" "$P/skills/handoff/SKILL.md" && grep -q "Never launch a background session that builds" "$P/skills/handoff/SKILL.md"'
check "gate takes a waiting draft through the delta check (issue 4)" 'grep -q "plan-draft.sh delta" "$P/skills/gate/SKILL.md" && grep -q "\-\-draft <gate-slug>" "$P/skills/gate/SKILL.md"'
check "the red skill chains fix and delta runs through fresh agents, stopping on a second delta with findings (issues 13, 15)" 'grep -q "serial-build:red-fixer" "$P/skills/red/SKILL.md" && grep -q "STOP" "$P/skills/red/SKILL.md" && [ -f "$P/agents/red-fixer.md" ] && grep -q "Never edit a red test" "$P/agents/red-fixer.md" && grep -q "table-driven test" "$P/agents/red-fixer.md"'
check "the breaker and the fixer carry the rule for what counts as a finding, and wording goes to intake (item 12)" 'grep -q "^A red finding counts only when the product gives or serves a wrong answer, loses or half-writes" "$P/agents/red-breaker.md" && grep -q "is never a finding" "$P/agents/red-breaker.md" && grep -q "^## For intake, not findings" "$P/agents/red-breaker.md" && grep -q "Do not fix how a failure is worded" "$P/agents/red-fixer.md" && grep -q "never the wording of a message" "$P/agents/red-fixer.md" && grep -q "is listed for intake and is" "$P/skills/red/SKILL.md"'
check "no default teaches fixing how a failure is worded: the startup-variable example is gone from the breaker, the fixer and the red skill (item 12)" '! grep -q -i -e "startup variable" -e "unset, blank, malformed" -e "does the refusal name what is wrong" "$P/agents/red-breaker.md" "$P/agents/red-fixer.md" "$P/skills/red/SKILL.md"' "$(grep -n -i -e "startup variable" -e "unset, blank, malformed" "$P/agents/red-breaker.md" "$P/agents/red-fixer.md" "$P/skills/red/SKILL.md")"
check "the report form the brief copies and the parser agree on the intake heading (item 12)" 'grep -q "^## For intake, not findings" "$P/agents/red-breaker.md" && grep -q "For intake, not findings" "$S/red-file.sh" && grep -q "For intake, not findings" "$S/red-brief.sh"'
check "the fixer and the red skill say a red test is pinned until its gate ships and is an ordinary test after (item 11)" 'grep -q "pinned$" "$P/agents/red-fixer.md" && grep -q "A red test of a gate that already shipped is not pinned: it is an ordinary test" "$P/agents/red-fixer.md" && grep -q "^## Shipped red tests changed" "$P/agents/red-fixer.md" && grep -q "once its gate shipped, a red test" "$P/skills/red/SKILL.md" && grep -q "ordinary test" "$P/skills/handoff/SKILL.md" && ! grep -q "an earlier gate.s red test): never edit it" "$P/skills/red/SKILL.md"'
check "the breaker is briefed to work in a clone with no worktree isolation, and nothing in the hooks or skills mentions a red lock (item 10)" 'grep -q "no worktree" "$P/skills/red/SKILL.md" && grep -q "the folder your brief names" "$P/agents/red-breaker.md" && ! grep -rq -i -e "red lock" -e "red-lock" "$P/hooks" "$P/skills" "$P/agents" && ! grep -q "isolation: \"worktree\"" "$P/skills/red/SKILL.md"' "$(grep -rn -i -e "red lock" -e "red-lock" "$P/hooks" "$P/skills" "$P/agents")"
check "the red skill states what happens when the project moves during a run, by the partial-run rule (item 10)" 'grep -q "^\*\*When the project moves while the run is out.\*\*" "$P/skills/red/SKILL.md" && grep -q "nothing voids it" "$P/skills/red/SKILL.md" && grep -q "By the rule partial runs already follow" "$P/skills/red/SKILL.md"'
check "the red skill allows a partial run while the builder waits outside the repo (issue 14)" 'grep -q "A partial run, earlier" "$P/skills/red/SKILL.md" && grep -q "partial red run" "$P/skills/gate/SKILL.md"'
check "the gate review asks of every item whether the demo or acceptance needs it (issue 18)" 'grep -q "does the demo or the" "$P/skills/gate/SKILL.md" && grep -q "^Supporting (built here" "$P/skills/gate/SKILL.md"'
check "the reviewer lists a finding outside the threat model unscored for intake, names attacks on its own advice, and says what Fold and approve means" 'grep -q "^## For intake" "$P/agents/adversarial-reviewer.md" && grep -q "is listed unscored under" "$P/agents/adversarial-reviewer.md" && grep -q "attacks my" "$P/agents/adversarial-reviewer.md" && grep -q "the fold needs no new review" "$P/agents/adversarial-reviewer.md"'
check "the reviewer's verdict line starts with a Verdict: label under ## Verdict, so a pre-push check can find it" 'awk "/^## Verdict\$/{getline; print; exit}" "$P/agents/adversarial-reviewer.md" | grep -q "^Verdict: <one of: \"Approve as is\"" && grep -q "must not use the words \"review again\"" "$P/agents/adversarial-reviewer.md"'
check "the fixer closes an open-ended input class with an allow-list on the first round, and asks for the structural choice when it cannot" 'grep -q "Never extend a deny-list to answer a red finding" "$P/agents/red-fixer.md" && grep -q "^## Structural choice needed" "$P/agents/red-fixer.md" && grep -q "Structural choice needed" "$P/skills/red/SKILL.md"'
check "the breaker lists the project authors' own deception for intake" 'grep -q "Deception by the project.s own authors is not a finding" "$P/agents/red-breaker.md"'
check "the reviewer, the breaker and the fixer each read the threat model" 'grep -q "threat_model" "$P/agents/adversarial-reviewer.md" && grep -q "threat_model" "$P/agents/red-breaker.md" && grep -q "threat_model" "$P/agents/red-fixer.md"'
check "the rules template, the red skill and the gate skill carry the two-round stopping rule" 'grep -q "At most two adversarial rounds on the same check code per gate" "$P/skills/scope/templates/dot-claude/rules/serial-build.md.tmpl" && grep -q "never a third fold" "$P/skills/red/SKILL.md" && grep -q "the same stopping rule" "$P/skills/gate/SKILL.md"'
check "the scaffolded rules carry the threat model and the stopping rule" 'grep -q "Findings count only inside the threat model" "$proj/.claude/rules/serial-build.md" && grep -q "At most two adversarial rounds" "$proj/.claude/rules/serial-build.md"'
check "the red skill lets a run brief only some lanes, by a standing rule, recorded with --skipped" 'grep -q "A run may brief only some lanes" "$P/skills/red/SKILL.md" && grep -q -- "--skipped" "$P/skills/red/SKILL.md"'
check "the owner types no command between a clean red run and the brief, or between their acceptance and the ship" '! grep -q "disable-model-invocation" "$P/skills/handoff/SKILL.md" && grep -q "run ./serial-build:handoff. yourself, at once" "$P/skills/demo-brief/SKILL.md" && grep -q "mark-brief" "$P/skills/demo-brief/SKILL.md" && grep -q "run ./serial-build:demo-brief. now, in this session" "$P/skills/red/SKILL.md"'
check "the demo brief lists the choices the build made, for the owner to read before accepting" 'grep -q "Choices the build made" "$P/skills/demo-brief/SKILL.md"'
check "the driver starts unattended by default (0.40.0), and the gate and handoff skills name it" '! grep -q "^disable-model-invocation: true" "$P/skills/advance/SKILL.md" && grep -q "scripts/autostart.sh" "$P/skills/gate/SKILL.md" && grep -q "/serial-build:advance" "$P/skills/gate/SKILL.md" && grep -q "/serial-build:advance" "$P/skills/handoff/SKILL.md"'
check "a headless red run never commits failing tests to the default branch: it uses the gate's own branch" 'grep -q "never commit failing tests to the" "$P/skills/red/SKILL.md" && grep -q "gate/<gate-slug>" "$P/skills/red/SKILL.md"'
check "the demo-runner is a newcomer that cannot edit: no Write or Edit, never the source, never a verdict" 'grep -q "^tools: \[\"Read\", \"Grep\", \"Glob\", \"Bash\"\]$" "$P/agents/demo-runner.md" && grep -q "Not the source code, the" "$P/agents/demo-runner.md" && grep -q "You never say whether the" "$P/agents/demo-runner.md"'
check "the brief splits mechanical steps from the owner's, caps the owner's, and runs the demo-runner before the owner" 'grep -q "Checked for you" "$P/skills/demo-brief/SKILL.md" && grep -q "at most five" "$P/skills/demo-brief/SKILL.md" && grep -q "mark-agent-demo passed" "$P/skills/demo-brief/SKILL.md" && grep -q "launch the .demo-runner. agent" "$P/skills/demo-brief/SKILL.md"'
check "the plan proposes Demo by, the owner decides it, and only for gates with nothing to judge by feel" 'grep -q "^Demo by: <agent | owner>" "$P/skills/gate/SKILL.md" && grep -q "the owner decides by approving the plan" "$P/skills/gate/SKILL.md" && grep -q "Never change that line yourself" "$P/skills/demo-brief/SKILL.md"'
check "an agent-run demo still ships only on the owner's sentence" 'grep -q "it is the owner.s sentence that ships it" "$P/skills/handoff/SKILL.md" && grep -q "only {{owner_name}}.s sentence does" "$P/skills/scope/templates/dot-claude/rules/serial-build.md.tmpl"'
check "the release skill proposes and tags only on the owner's yes, never on an order or a check" 'grep -q "^Never tag or promote on anything but their yes" "$P/skills/release/SKILL.md" && grep -q "release.promote" "$P/skills/release/SKILL.md" && grep -q "status.sh" "$P/skills/status/SKILL.md" && grep -q "release-check.sh" "$P/skills/release/SKILL.md"'
check "handoff still ships only on the owner's words" 'grep -q "never on anything else" "$P/skills/handoff/SKILL.md"'
missing_next=$(for k in gate intake red demo-brief handoff tooling-fix; do grep -q "next" "$P/skills/$k/SKILL.md" || printf "%s " "$k"; done)
check "every step names the next command (issue 6)" '[ -z "$missing_next" ] && grep -q "next: \`/clear\`" "$P/skills/gate/SKILL.md"' "$missing_next"

echo "-- gate-items.sh: the ledger as items for an issue tracker (contract 1)"
gi="$WORK/gate-items"
mkdir -p "$gi/docs/decisions/sources" "$gi/docs/tech"
script "$gi" gate-items.sh
silent "with no roadmap and no done record it prints nothing and exits 0, so a projector does nothing"
cat > "$gi/docs/roadmap.md" <<'EOF'
# Roadmap

## Stage: First steps

Goal: the command greets a person.

### greet-by-name

Builds: a "quoted" word	and a tab.

Depends on: none.

```
### not-a-gate
Depends on: fake
```

Acceptance: the owner runs it and can say
"it greets me".

### greet-loud

Depends on: greet-by-name (needs it),
old-shipped and nonexistent.

Acceptance: loud works.

Later:
- greet-many: greet several names.

## Tooling fixes

- fix-thing: not a gate.

## Stage: Second

**Later (in order):**
- second-a: a thing.
EOF
printf '# greet-by-name\n\n- [ ] task\n' > "$gi/docs/plan.md"
printf '# Done\n\n## old-shipped\n\nDate: 2026-11-01\n\nStage: First steps\n\nPlan: the plan as shipped is filed as the decision source `plan-old-shipped-2026-11-01`.\n\nAccepted: "it works"\n\n<!-- ship-gate 1-2 -->\n\n## ancient\n\nDate: 2026-10-01\n\nAccepted: "old"\n\n<!-- ship-gate 3-4 -->\n' > "$gi/docs/done.md"
: > "$gi/docs/decisions/sources/plan-old-shipped-2026-11-01.md"
: > "$gi/docs/tech/architecture.md"
script "$gi" gate-items.sh
expect "gate-items reads the ledger" 0 '"key":"stage:first-steps"'
first_out=$out
keys=$(printf '%s\n' "$out" | sed 's/^{"v":1,"key":"\([^"]*\)".*/\1/' | tr '\n' ' ')
check "a written-out gate is titled with its Builds sentence, a Later gate with its line, one with no Builds with its slug" 'gi_line gate:greet-many | grep -q "\"title\":\"greet-many: greet several names.\"" && gi_line gate:greet-loud | grep -q "\"title\":\"greet-loud\"" && gi_line gate:greet-by-name | grep -q "\"title\":\"greet-by-name: a \\\\\"quoted\\\\\" word and a tab.\""' "$(gi_line gate:greet-by-name | cut -c 1-200)"
check "items come in roadmap order, stages first, gates found only in done last; no tooling fix and nothing in a code fence" '[ "$keys" = "stage:first-steps stage:second gate:greet-by-name gate:greet-loud gate:greet-many gate:second-a gate:old-shipped gate:ancient " ]' "$keys"
check "the gate the plan is for is active, links the plan, and its stage is active" 'gi_line gate:greet-by-name | grep -q "\"state\":\"active\",\"parent\":\"stage:first-steps\"" && gi_line gate:greet-by-name | grep -q "\"path\":\"docs/plan.md\"" && gi_line stage:first-steps | grep -q "\"state\":\"active\""'
check "depends_on names only gates of this project, from wrapped lines too, and not itself" 'gi_line gate:greet-loud | grep -q "\"depends_on\":\[\"gate:greet-by-name\",\"gate:old-shipped\"\]" && gi_line gate:greet-by-name | grep -q "\"depends_on\":\[\]"'
check "a wrapped Acceptance paragraph is read whole and quotes and tabs are escaped" 'gi_line gate:greet-by-name | grep -q "\"acceptance\":\"the owner runs it and can say \\\\\"it greets me\\\\\".\"" && gi_line gate:greet-by-name | grep -q "a \\\\\"quoted\\\\\" word\\\\tand a tab"'
check "a stage with only one-line gates is planned and links the architecture doc" 'gi_line stage:second | grep -q "\"state\":\"planned\"" && gi_line stage:second | grep -q "\"label\":\"Architecture\",\"path\":\"docs/tech/architecture.md\""'
check "a gate shipped before done entries named a stage has a null parent (unknown, not removed)" 'gi_line gate:ancient | grep -q "\"state\":\"shipped\",\"parent\":null"'
bad_json=$(printf '%s\n' "$out" | while IFS= read -r l; do printf '%s' "$l" | LC_ALL=C awk -f "$S/json.awk" >/dev/null 2>&1 || printf '%s\n' "$l"; done)
check "every line is one valid JSON document" '[ -z "$bad_json" ]' "$bad_json"
script "$gi" gate-items.sh
check "a second run over the same ledger prints the same bytes, so a projector writes nothing" '[ "$out" = "$first_out" ]'
# The fixture is what the emitter of 0.18.0 printed over this same ledger, which holds no stage demo.
check "over a ledger with no stage demo the emitter prints, byte for byte, what 0.18.0 printed, so the GitHub and Plane mirrors do not churn" 'printf "%s\n" "$first_out" | cmp -s - "$FIX/gate-items-0.18.0.jsonl"' "$(printf '%s\n' "$first_out" | diff - "$FIX/gate-items-0.18.0.jsonl" | cut -c 1-300 | head -n 6)"
gis="$WORK/gate-items-stage"; cp -R "$gi" "$gis"
printf '\n## stage-demo-first-steps\n\nDate: 2026-12-10\n\nStage: First steps\n\nStage demo: First steps\n\nSummary: The demo of the whole stage First steps, run by Ada once its last gate had shipped.\n\nGates: old-shipped\n\nManual: Ada ran one demo of the stage on the running product.\n\nAccepted: "The whole stage works."\nAccepted by: Ada\n\n<!-- ship-gate 5-6 -->\n' >> "$gis/docs/done.md"
script "$gis" gate-items.sh
check "an entry that records the owner's demo of a stage is no gate: it makes no item, and every gate's item keeps its bytes" '! printf "%s" "$out" | grep -q "\"key\":\"gate:stage-demo" && [ "$(printf "%s\n" "$out" | grep -v "\"key\":\"stage:first-steps\"")" = "$(grep -v "\"key\":\"stage:first-steps\"" "$FIX/gate-items-0.18.0.jsonl")" ]' "$(printf '%s\n' "$out" | cut -c 1-120)"
check "it is shown on its stage's item: the owner's words, who they are, the date, and the entry at the end of the body" 'gi_line stage:first-steps | grep -q "\"acceptance\":\"The whole stage works.\",\"stage\":\"first-steps\",\"accepted_by\":\"Ada\",\"accepted_on\":\"2026-12-10\"" && gi_line stage:first-steps | grep -q "\"body\":\"Goal: the command greets a person.\\\\n\\\\nDate: 2026-12-10.*Stage demo: First steps.*Accepted by: Ada\"}$"' "$(gi_line stage:first-steps)"
bad_json=$(printf '%s\n' "$out" | while IFS= read -r l; do printf '%s' "$l" | LC_ALL=C awk -f "$S/json.awk" >/dev/null 2>&1 || printf '%s\n' "$l"; done)
check "(and every line is still one valid JSON document)" '[ -z "$bad_json" ]' "$bad_json"
printf '\n### old-shipped\n\nDepends on: none.\n\nAcceptance: again.\n' >> "$gi/docs/roadmap.md"
script "$gi" gate-items.sh
check "a shipped gate moved back to the roadmap is open again, once" '[ "$(printf "%s\n" "$out" | grep -c "\"key\":\"gate:old-shipped\"")" = 1 ] && gi_line gate:old-shipped | grep -q "\"state\":\"ready\""'
script "$gi" gate-items.sh --install
check "--install copies the emitter into the project, where a projector without the plugin can run it" '[ "$code" = 0 ] && cmp -s "$S/gate-items.sh" "$gi/scripts/serial-build/gate-items.sh"'
script "$gi" gate-items.sh --version
expect "--version prints the contract version" 0 "1"
(cd "$gi" && "$SHELL_UNDER_TEST" scripts/serial-build/gate-items.sh --install .) > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
expect "the project's own copy run with --install over itself succeeds" 0 "contract 1"
script "$gi" gate-items.sh --help
expect "an unknown option prints the usage, not a cd error" 2 "usage: sh gate-items.sh"

echo "-- gate-items.sh: what an adversarial review found, each kept closed"
gi2="$WORK/gate-items-2"
mkdir -p "$gi2/docs"
cat > "$gi2/docs/roadmap.md" <<'EOF'
# Roadmap

## Stage: Author

Goal: every gate here shipped before done entries named a stage.

## Stage: 最初の一歩

### wrapped

Builds: a matcher.

Depends on:

- import (the parser, unlike export, which is not needed).

Acceptance: the owner imports last month's statement and the matcher lists every pair.
He can then say: "It found my two missing transactions."

### bold

**Acceptance:** it is bold.

## Stage: Étape deux

### e1

Acceptance: one.

## Stage: Ètape deux

### e2

Acceptance: two.
EOF
printf '# Done\n\n## import\n\nDate: 2026-10-01\n\nAccepted: "ok"\n\n## export\n\nDate: 2026-10-01\n\nAccepted: "ok"\n' > "$gi2/docs/done.md"
script "$gi2/docs" gate-items.sh
out2=$out
gi_line2() { printf '%s\n' "$out2" | grep "\"key\":\"$1\""; }
check "run from inside the project (docs/) it finds the ledger above, not an empty list" 'gi_line2 gate:wrapped >/dev/null'
check "a wrapped line that looks like a label stays in the Acceptance paragraph" 'gi_line2 gate:wrapped | grep -q "lists every pair. He can then say: \\\\\"It found my two missing transactions.\\\\\"\""'
check "a Depends on list under a blank line is read, and a gate named only in brackets is not a dependency" 'gi_line2 gate:wrapped | grep -q "\"depends_on\":\[\"gate:import\"\]"' "$(gi_line2 gate:wrapped)"
check "a bold Acceptance label is read like a plain one" 'gi_line2 gate:bold | grep -q "\"acceptance\":\"it is bold.\""'
check "a stage whose gates all shipped and left the roadmap is shipped, though no done entry names it" 'gi_line2 stage:author | grep -q "\"state\":\"shipped\""'
check "a stage named in another script keeps its own key, and two accented names stay two stages" 'gi_line2 stage:最初の一歩 >/dev/null && gi_line2 gate:wrapped | grep -q "\"parent\":\"stage:最初の一歩\"" && [ "$(printf "%s\n" "$out2" | grep -c "\"kind\":\"stage\"")" = 4 ]'
printf '# Open questions\n\nRole: every undecided question.\n\n## guest-name\nWhether an empty name is greeted as a guest is undecided. It matters because the demo refuses it.\n\n```\n## not-a-question\n```\n\n## long-one\n%s\n' "$(printf 'word %.0s' $(seq 1 40))" > "$gi2/docs/open.md"
script "$gi2" gate-items.sh
out3=$out
check "an open question is an item after the gates: its slug and first sentence as the title, open, no parent (questions)" 'printf "%s\n" "$out3" | grep -q "^{\"v\":1,\"key\":\"question:guest-name\",\"kind\":\"question\",\"title\":\"guest-name: Whether an empty name is greeted as a guest is undecided.\",\"state\":\"open\",\"parent\":null" && [ "$(printf "%s\n" "$out3" | tail -n 2 | head -n 1 | sed "s/.*\"key\":\"\([^\"]*\)\".*/\1/")" = "question:guest-name" ]' "$out3"
check "a heading inside a code fence in open.md is not a question, and a long title is cut at a word" '! printf "%s" "$out3" | grep -q "question:not-a-question" && printf "%s\n" "$out3" | grep "question:long-one" | grep -q "\"title\":\"long-one: word word.*word\.\.\.\""'
rm "$gi2/docs/open.md"
tr -d '\r' < "$gi2/docs/roadmap.md" | sed 's/$/\r/' > "$WORK/crlf" && cp "$WORK/crlf" "$gi2/docs/roadmap.md"
script "$gi2" gate-items.sh
check "a roadmap saved with Windows line endings gives the same items" '[ "$out" = "$out2" ]'
printf '# Roadmap\n\n## Stage: one\n\n### trois\n\nBuilds: x.\n\n**Later:**\n- quatre: d.\n' > "$WORK/rm-later"
# ship-gate.sh's own function, run alone: it cuts a shipped gate out of the roadmap.
(eval "$(sed -n '/^remove_section() {/,/^}/p' "$S/ship-gate.sh")"; remove_section "$WORK/rm-later" "###" trois)
check "shipping a gate that sits just above a bold Later list keeps the list" 'grep -q "^- quatre: d." "$WORK/rm-later" && ! grep -q "^### trois" "$WORK/rm-later"' "$(cat "$WORK/rm-later")"

echo "-- a monorepo: a session started at the repository's root is guarded in every project (issue 56)"
mono="$WORK/monorepo"
mkdir -p "$mono"
(cd "$mono" && git init -q && echo root > README.md)
for d in apps/a tools/b; do
  mkdir -p "$mono/$d/.claude" "$mono/$d/src" "$mono/$d/tests" "$mono/$d/docs" "$mono/$d/claude_outputs"
  cp "$FIX/serial-build.json" "$mono/$d/.claude/serial-build.json"
  printf 'exit 0\n' > "$mono/$d/tests/check.sh"
  printf 'x = 1\n' > "$mono/$d/src/app.py"
  printf '# Roadmap\n\n## Stage 1\n\n### next-gate\n\nWhat it is.\n' > "$mono/$d/docs/roadmap.md"
  printf '# Inbox\n' > "$mono/$d/claude_outputs/README.md"
done
commit "$mono" "two projects" >/dev/null
root_hook() { # root_hook CWD SCRIPT JSON: a hook in a session started at the monorepo's root
  (cd "$1" && printf '%s' "$3" | CLAUDE_PROJECT_DIR="$mono" "$SHELL_UNDER_TEST" "$H/$2") > "$WORK/out" 2> "$WORK/err"
  code=$?; out=$(cat "$WORK/out"); err=$(cat "$WORK/err")
}
root_bash() { printf '{"session_id":"m1","tool_name":"Bash","cwd":"%s","tool_input":{"command":"%s"}}' "$1" "$2"; }

root_hook "$mono" guard-generated.sh "$(write_input "$mono/apps/a/src/tally/_version.py")"
expect "a hand edit to a project's generated file is refused from the root" 2 "Refusing to edit a generated file: src/tally/_version.py"
root_hook "$mono" guard-generated.sh "$(write_input "$mono/tools/b/docs/done.md")"
expect "a hand edit to a project's shipped-gates ledger is refused from the root" 2 "Refusing a hand edit to docs/done.md"
root_hook "$mono" guard-generated.sh "$(write_input "$mono/README.md")"; silent "a file outside every project is left alone"
root_hook "$mono" guard-generated.sh "$(write_input "$mono/apps/a/src/new/deep/file.py")"; silent "a new file in a new folder of a project passes the guard"
printf 'FORBIDDEN\n' > "$mono/apps/a/src/app.py"
root_hook "$mono" edit-checks.sh "$(write_input "$mono/apps/a/src/app.py")"
expect "lint on edit runs the project's rule from the root, from the project's folder" 2 "no forbidden marker failed after the edit to src/app.py"
git -C "$mono" checkout -q -- apps/a/src/app.py

root_hook "$mono" red-fence.sh "$(red_input Write "\"file_path\":\"$mono/apps/a/src/app.py\"")"
expect "the red fence keeps the red-breaker out of a project's code from the root" 2 "writes only in its clone"
root_hook "$mono" red-fence.sh "$(red_input Write "\"file_path\":\"$mono/apps/a/tests/test_red.py\"")"
expect "and out of the project's own test folder: its tests are written in its clone" 2 "writes only in its clone"
script "$mono/tools/b" red-guard.sh snapshot
expect "one project of the checkout goes under attack" 0 "snapshot at"
cut_clone "$mono/tools/b" m mwt
check "its clone is of the whole repository, outside it, and the agent's folder is the project's" 'case "$mwt" in "$mono"/*) false ;; */red-clones/m/tools/b) true ;; *) false ;; esac && [ -f "${mwt%/tools/b}/apps/a/.claude/serial-build.json" ]' "$mwt"
root_hook "$mwt" red-fence.sh "$(red_input Write "\"file_path\":\"$mwt/tests/test_probe.py\"")"; silent "the red-breaker may write a test in the project's folder of its clone"
root_hook "$mwt" red-fence.sh "$(red_input Write "\"file_path\":\"$mwt/src/app.py\"")"
expect "and may not write that project's code there" 2 "src/app.py is not under the test paths"
script "$mono/apps/a" red-guard.sh verify
expect "each project has its own red run: the other project has none out" 1 "no snapshot"
echo "work = 1" >> "$mono/apps/a/src/app.py"; commit "$mono" "apps/a goes on while tools/b is under attack" >/dev/null
git -C "$mono" branch a-side && git -C "$mono" config branch.a-side.remote origin
script "$mono/tools/b" red-guard.sh verify
expect "another project's commit, branch and upstream in the same checkout move the shared commit and neither void nor mark this project's red run (item 10)" 0 "so the run attacked the code that is here"
git -C "$mono" branch -q -D a-side
(cd "$mono" && SB_PROJECT="$mono/tools/b" "$SHELL_UNDER_TEST" "$S/red-guard.sh" clones) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "a root session that names the project with SB_PROJECT reaches the same run" '[ "$code" = 0 ] && [ "$out" = "${mwt%/tools/b}" ]' "$out"
root_hook "$mono" session-start.sh '{"session_id":"m2","source":"startup"}'
expect "session start at the root says which project has a red run out" 0 "a red run is out"
script "$mono/tools/b" red-guard.sh abort

printf 'echo "a failed"; exit 1\n' > "$mono/apps/a/tests/check.sh"
root_hook "$mono" stop-checks.sh '{"session_id":"m1","stop_hook_active":false}'
expect "the end-of-turn check runs each changed project's tests from the root, naming the project" 2 "serial-build [apps/a]:"
check "and only the changed project's" 'case "$err" in *"a failed"*) ;; *) exit 1 ;; esac && ! printf "%s%s" "$out" "$err" | grep -q "tools/b"' "$out $err"
git -C "$mono" checkout -q -- apps/a/tests/check.sh
printf 'y = 2\n' >> "$mono/tools/b/src/app.py"
root_hook "$mono" stop-checks.sh '{"session_id":"m1","stop_hook_active":false}'
expect "a passing project's check says so under its folder" 0 "tests passed on the uncommitted changes"
check "under its own name" 'printf "%s" "$out" | grep -qx "serial-build \[tools/b\]:"' "$out"
git -C "$mono" checkout -q -- tools/b/src/app.py

printf 'a note\n' > "$mono/tools/b/claude_outputs/note.md"
root_hook "$mono" session-start.sh '{"session_id":"m1","hook_event_name":"SessionStart","source":"startup"}'
expect "session start at the root lists the projects it found" 0 "It found: apps/a, tools/b."
check "and each project's state and inbox, under its folder" 'printf "%s" "$out" | grep -q "^serial-build \[apps/a\]: no active plan. The next roadmap gate is next-gate" && printf "%s" "$out" | grep -q "^serial-build \[tools/b\]: the claude_outputs/ inbox holds items" && printf "%s" "$out" | grep -qx "note.md"' "$out"
root_hook "$mono" inbox-touch.sh "$(root_bash "$mono" "cat tools/b/claude_outputs/note.md")"; silent "touching a project's inbox from the root is noted"
root_hook "$mono" inbox-stop.sh '{"session_id":"m1","stop_hook_active":false}'
expect "and the session may not stop while that inbox holds items" 2 "$mono/tools/b/claude_outputs/ still holds items"
check "only the inbox it touched" '! printf "%s" "$err" | grep -q "apps/a"' "$err"
root_hook "$mono" inbox-stop.sh '{"session_id":"m1","stop_hook_active":false}'; silent "once per listing"
rm "$mono/tools/b/claude_outputs/note.md"

script "$mono" check-config.sh
expect "a script run at the root, above every project, says it is not in one, and names the ones below" 1 "This folder is above the projects apps/a, tools/b: cd into one"
script "$mono/apps/a" check-config.sh; expect "run from a project's folder it acts for that project" 0
(cd "$mono" && CLAUDE_PROJECT_DIR="$mono" SB_PROJECT=tools/b "$SHELL_UNDER_TEST" "$S/check-config.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "SB_PROJECT names the project for a script run from the root" 0
(cd "$mono/apps/a/src" && CLAUDE_PROJECT_DIR="$mono" "$SHELL_UNDER_TEST" "$S/check-config.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "and from a folder inside a project, the scripts find the project above it" 0

script "$mono/apps/a" release-prefix.sh
expect "before a first release in a repository of several projects, the release asks the owner for this project's tag prefix" 3 'suggest "a-" (tags such as a-v0.1.0)'
script "$mono/apps/a" check-config.sh; expect "an unset prefix is not a config error" 0
sed 's/"version": 1,/"version": 1, "release": {"tag_prefix": "a-"},/' "$FIX/serial-build.json" > "$mono/apps/a/.claude/serial-build.json"
(cd "$mono" && git tag v9.9.9 HEAD && git tag a-v0.1.0 HEAD)
script "$mono/apps/a" release-prefix.sh
expect "once recorded, it names the project's own tags and its newest, never another project's plain v* tag" 0 "tags: a-v*
previous: a-v0.1.0"
script "$mono/apps/a" check-config.sh; expect "check-config reports the prefix" 0 "release tags: a-v<version>"
printf '{"version": 1, "release": {"tag_prefix":\n "a-"}}\n' > "$mono/apps/a/.claude/serial-build.json"
script "$mono/apps/a" check-config.sh; expect "a prefix the release scripts' one-line reading would miss is an error" 1 "on one line"
script "$mono/tools/b" release-prefix.sh
expect "the other project is still asked" 3 "this repository holds other serial-build projects (apps/a)"
cp "$FIX/serial-build.json" "$mono/apps/a/.claude/serial-build.json"
(cd "$mono" && git tag -d v9.9.9 a-v0.1.0 >/dev/null)
script "$mono/apps/a" plan-draft.sh start next-gate; expect "one project drafts its next gate" 0 "serial-build/apps-a/draft-next-gate"
script "$mono/tools/b" plan-draft.sh start next-gate; expect "and another project of the same repository drafts a gate of the same name at once" 0 "serial-build/tools-b/draft-next-gate"
script "$mono/apps/a" plan-draft.sh status next-gate; expect "each keeps its own draft" 2 "not yet saved"
script "$mono/apps/a" plan-draft.sh drop next-gate; expect "dropping one" 0 "dropped"
check "leaves the other's branch alone" 'git -C "$mono" show-ref -q --verify refs/heads/serial-build/tools-b/draft-next-gate && ! git -C "$mono" show-ref -q --verify refs/heads/serial-build/apps-a/draft-next-gate'
script "$mono/tools/b" plan-draft.sh drop next-gate; expect "and the other drops too" 0 "dropped"
check "the tooling-fix branch is the project's own in a subfolder, and unchanged at a repository's top" '[ "$(cd "$mono/apps/a" && SB_ROOT=$(pwd) && SB_PLUGIN=$P && . "$S/lib.sh" && sb_branch tooling-fix)" = serial-build/apps-a/tooling-fix ] && [ "$(cd "$proj" && SB_ROOT=$(pwd) && SB_PLUGIN=$P && . "$S/lib.sh" && sb_branch tooling-fix)" = serial-build/tooling-fix ]'

echo "-- the version (an unchanged version is not picked up by /plugin update)"
pv=$(jget "$P/.claude-plugin/plugin.json" version)
mv_=$(jget "$REPO/.claude-plugin/marketplace.json" plugins.0.version)
check "plugin.json and the marketplace entry carry the same version ($pv, $mv_)" '[ -n "$pv" ] && [ "$pv" = "$mv_" ]'

check "the model evals are cases the eval runner reads, each with a fixture and graders, and their results stay out of git" 'for c in demo-runner advise; do [ -f "$P/evals/$c/prompt.md" ] && [ -f "$P/evals/$c/case.yaml" ] && ls "$P/evals/$c/graders/"*.md >/dev/null 2>&1 || exit 1; done && grep -qx "results/" "$P/evals/.gitignore"'
echo "-- the README"
check "a one-page owner's guide names the two stops and the commands they type, and the README sends newcomers to it" '[ -f "$REPO/OWNER-GUIDE.md" ] && grep -q "^## Your two stops per gate" "$REPO/OWNER-GUIDE.md" && for c in scope advance intake handoff; do grep -q "/serial-build:$c" "$REPO/OWNER-GUIDE.md" || exit 1; done && grep -q "(OWNER-GUIDE.md)" "$REPO/README.md" && [ "$(wc -w < "$REPO/OWNER-GUIDE.md")" -lt 800 ]'
fields=$(grep -o '^| `[a-z_.]*`' "$P/skills/scope/references/config.md" | tr -d '|` ')
known=$(sed -n 's/^known="\(.*\)"$/\1/p' "$S/check-config.sh")
unknown=$(for f in $fields; do printf ' %s ' "$known" | grep -q " ${f%%.*} " || printf '%s ' "$f"; done)
undocumented=$(for k in $known; do printf '%s\n' "$fields" | grep -q "^$k\(\.\|$\)" || printf '%s ' "$k"; done)
check "config.md, the one place config fields are described, and check-config.sh know the same top-level keys" '[ -z "$unknown$undocumented" ]' "config.md only: $unknown; check-config only: $undocumented"
check "the README points to config.md instead of keeping a second copy of the field table" 'grep -q "skills/scope/references/config.md" "$REPO/README.md" && ! grep -q "^| Field | Required | Meaning |" "$REPO/README.md"'
check "the README does not keep its own copy of the step list in next-step.sh" '! grep -q "the step (.intake., .draft." "$REPO/README.md"'
check "README documents a local install (review item 9)" 'grep -q "marketplace add /path/to/serial-build-harness" "$REPO/README.md"'
check "README's lint example lints the edited file only (review item 13)" 'grep -q "npx eslint --quiet \\\\\"\$SB_FILE\\\\\"" "$REPO/README.md" && grep -q "npx eslint --quiet \\\\\"\$SB_FILE\\\\\"" "$P/skills/scope/references/config.md"'
check "README warns that committed red tests fail CI (review item 16)" 'grep -qi "continuous integration" "$REPO/README.md"'
check "README says to use the full name when handoff collides (review item 19)" 'grep -q "/serial-build:handoff" "$REPO/README.md" && grep -qi "collide" "$REPO/README.md"'

finish

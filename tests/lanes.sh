#!/bin/sh
# Several gates in flight, second part: the lane and the scheduler. A lane (lane.sh) is one gate
# in a clone of origin, with the driver working on that gate and no other; the scheduler
# (lanes.sh) starts one for every gate origin's ledger says is ready. These tests cover the step
# next-step.sh names for the gate SB_GATE names (not the roadmap's first), what lane.sh refuses,
# makes, sets up, merges and runs, how it ends, and what the scheduler starts, in which order,
# and what it does with each way a lane ends, for one project and for every project of a
# repository. No model calls: the Claude command and, for the scheduler, the lane are stand-ins.
#
# Usage: sh tests/lanes.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"

echo "== lanes and their scheduler, running with: $SHELL_UNDER_TEST"

field() { printf '%s\n' "$out" | sed -n "s/^$1: //p" | head -n 1; }
entry() {
  _t=$(printf '## %s\n\nDate: 2026-10-01\n\nStage: one\n\nSummary: it shipped.\n\nAccepted: "Yes."\nAccepted by: Ada\n' "$1")
  printf '%s\n<!-- ship-gate %s -->\n' "$_t" "$(printf '%s\n' "$_t" | cksum | awk '{print $1 "-" $2}')"
}
gate_file() {
  printf '# %s\n\nBuilds: the thing %s is.\n\nDemo: run it. Break it: give it nothing.\n\nDepends on: %s\n' "$1" "$1" "$2"
  printf '\nDecided: nothing yet.\n\nDecide by proof: nothing.\n\nOpen: none.\n\nQA: the test suite.\n\nTried to break:\n- nothing given\n\nAcceptance: Ada can say %s works.\n' "$1"
}
a_plan() {
  cat <<EOF
# $1

Demo by: owner

Acceptance: Ada runs it and can say $1 works.

- [ ] Build it.
- [ ] Run /serial-build:red on this gate, from a fresh session and never the builder's; its fixer
      fixes every red finding it reproduces.

Proof (the commands done will re-run):

    sh tests/check.sh

Tried to break (the red lane attempts at least these):
- nothing given

Blocking open questions: none
EOF
}
LANES='{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes":{},"red":{"test_paths":["tests/**"]}}'
SERIAL='{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"red":{"test_paths":["tests/**"]}}'
# fill DIR [CONFIG]: a project in the files layout: a shipped gate (base); reads (on base),
# aerials (on reads), captures (on nothing), lookup (on reads and base) and dumps (on base),
# written out; far-off, one line.
fill() {
  mkdir -p "$1/.claude" "$1/docs/decisions/sources" "$1/docs/tech" "$1/docs/roadmap" "$1/docs/done" "$1/docs/plan" "$1/src" "$1/tests"
  printf '%s\n' "${2:-$LANES}" > "$1/.claude/serial-build.json"
  for f in design glossary tech/architecture; do printf '# %s\n\nPlain prose.\n' "${f##*/}" > "$1/docs/$f.md"; done
  printf '# Done\n' > "$1/docs/done.md"; printf '# Open questions\n' > "$1/docs/open.md"
  printf '# Roadmap\n\n## Stage: one\n\nGoal: a place is read.\n\nLater:\n- reads: the place reads.\n- aerials: aerial photographs.\n- captures: dated captures.\n- lookup: a sheet lookup.\n- dumps: database dumps.\n- far-off: a gate not written out yet.\n\n## Tooling fixes\n\n- fix-thing: not a gate.\n' > "$1/docs/roadmap.md"
  entry base > "$1/docs/done/base.md"
  gate_file reads '`base` (the release it reads).' > "$1/docs/roadmap/reads.md"
  gate_file aerials '`reads` (the read service).' > "$1/docs/roadmap/aerials.md"
  gate_file captures 'none.' > "$1/docs/roadmap/captures.md"
  gate_file lookup 'reads; base (the header record).' > "$1/docs/roadmap/lookup.md"
  gate_file dumps '`base`.' > "$1/docs/roadmap/dumps.md"
  echo 'x = 1' > "$1/src/app.py"; printf 'exit 0\n' > "$1/tests/check.sh"
}
# project DIR [CONFIG]: that project at the top of a repository of its own, pushed to an origin
# (DIR.git) it was cloned from nowhere: the origin a lane is cloned from.
project() {
  mkdir -p "$1" && (cd "$1" && git init -q -b main)
  fill "$1" "${2:-$LANES}"
  printf '.env\n' > "$1/.gitignore"; printf '.env\n' > "$1/.worktreeinclude"; echo 'KEY=1' > "$1/.env"
  commit "$1" scope
  git init -q --bare -b main "$1.git"
  (cd "$1" && git remote add origin "$1.git" && git push -q -u origin main) >/dev/null 2>&1
}
push() { (cd "$1" && git add -A && git commit -qm "$2" && git push -q origin main) >/dev/null 2>&1; }
# The stand-in for Claude Code: it logs the gate, the folder and the prompt of every session, and
# then does what FAKE_DOES says: nothing, or "ship" (it ships SB_GATE the way a handoff leaves
# the ledger: the done entry there, the plan and the written-out gate gone, committed), or
# "ship-push" (the same, pushed).
cat > "$WORK/fakeclaude" <<'EOF'
#!/bin/sh
printf '%s|%s|%s\n' "${SB_GATE:-}" "$(pwd -P)" "$(printf '%s' "$*" | sed 's/ --output-format json//')" >> "$FAKE_LOG"
case "${FAKE_DOES:-}" in ship|ship-push)
  cp "$FAKE_ENTRY" "docs/done/$SB_GATE.md"; rm -f "docs/plan/$SB_GATE.md" "docs/roadmap/$SB_GATE.md"
  git add -A && git commit -qm "$SB_GATE shipped"
  [ "$FAKE_DOES" = ship ] || git push -q origin HEAD ;;
esac
exit 0
EOF
chmod +x "$WORK/fakeclaude"; export FAKE_LOG="$WORK/fake.log"; : > "$FAKE_LOG"
export SB_CLAUDE="$WORK/fakeclaude"
# gated DIR GATE SCRIPT ARGS...: a plugin script run in DIR with SB_GATE naming GATE.
gated() {
  _d=$1 _g=$2 _s=$3; shift 3
  (cd "$_d" && SB_GATE=$_g "$SHELL_UNDER_TEST" "$S/$_s" "$@") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
}

echo "-- next-step.sh works on the gate SB_GATE names, not the roadmap's first"
w="$WORK/w"; project "$w"
script "$w" next-step.sh
check "with no SB_GATE the next gate is the roadmap's first, as ever" '[ "$(field gate)" = reads ] && [ "$(field step)" = draft ]' "$out"
gated "$w" captures next-step.sh
check "SB_GATE names a written-out gate that is not the first: its plan is the one drafted" '[ "$code" = 0 ] && [ "$(field gate)" = captures ] && [ "$(field step)" = draft ] && field run | grep -q "gate --draft captures"' "$out"
gated "$w" far-off next-step.sh
check "a gate that is still one line is written out, by name" '[ "$code" = 0 ] && [ "$(field gate)" = far-off ] && [ "$(field step)" = intake ] && field run | grep -q "Write out the one-line roadmap gate far-off in full"' "$out"
gated "$w" base next-step.sh
check "a gate that has shipped leaves nothing to run" '[ "$code" = 3 ] && [ "$(field step)" = none ] && field why | grep -q "^base, the gate this checkout works on (SB_GATE), has shipped"' "$out"
gated "$w" nope next-step.sh
expect "a slug that is no gate of the project is refused" 1 "SB_GATE names nope, which is no gate of docs/roadmap.md"
gated "$w" 'Bad Gate' next-step.sh
expect "and so is one that is no slug" 1 "is no gate's slug"
gated "$w" aerials next-step.sh
check "a gate whose dependency has not shipped still has its plan drafted ahead" '[ "$(field gate)" = aerials ] && [ "$(field step)" = draft ]' "$out"
a_plan reads > "$w/docs/plan/reads.md"; a_plan dumps > "$w/docs/plan/dumps.md"; commit "$w" "two plans, as two other lanes would hold them"
gated "$w" captures next-step.sh
check "other gates' plans in the checkout do not make it ask which gate: SB_GATE said" '[ "$code" = 0 ] && [ "$(field gate)" = captures ] && [ "$(field step)" = draft ]' "$out"
script "$w" next-step.sh
expect "(with no SB_GATE and two plans it still asks)" 1 "several gates are in flight"
{ a_plan captures; printf '\nNew open questions (written to docs/open.md on approval):\n- none\n'; } > "$WORK/draft.md"
gated "$w" captures plan-draft.sh start captures; gated "$w" captures plan-draft.sh save captures "$WORK/draft.md"
gated "$w" captures next-step.sh
check "its saved draft goes to the owner, the command naming the gate" '[ "$code" = 2 ] && [ "$(field step)" = gate ] && [ "$(field run)" = "/serial-build:gate captures" ]' "$out"
gated "$w" captures advance.sh --until captures --said "build captures" --dry-run
check "and under their standing order it is approved, by name" 'printf "%s" "$out" | grep -q "would run approve for captures" && printf "%s" "$out" | grep -q "/serial-build:gate --by-order captures"' "$out"
gated "$w" captures plan-draft.sh drop captures
n="$WORK/n"; project "$n" "$SERIAL"
gated "$n" captures next-step.sh
check "a project that builds one gate at a time takes no gate from SB_GATE" '[ "$(field gate)" = reads ]' "$out"

echo "-- lane.sh: what it refuses, before anything is made"
export SB_LANES="$WORK/lanes"
l="$WORK/l"; project "$l"
script "$n" lane.sh captures
expect "a project with no lanes key has no lanes" 1 "this project builds one gate at a time"
script "$l" lane.sh base
expect "a gate that has shipped" 1 "base has shipped already"
script "$l" lane.sh nope
expect "a slug that is no gate" 1 "nope is no gate of docs/roadmap.md"
script "$l" lane.sh aerials
expect "a gate whose dependency has not shipped: nothing to run now, and how to plan it ahead" 3 "aerials depends on reads, not shipped yet"
check "(--plan is named)" 'printf "%s" "$out" | grep -q -- "--plan drafts its plan ahead"' "$out"
check "nothing was made for any of them" '[ ! -e "$SB_LANES" ]' "$(ls "$SB_LANES" 2>/dev/null)"
script "$l" lane.sh --ledger lookup
check "what the ledger makes of a gate, in a line" '[ "$out" = "waits reads" ]' "$out"
script "$l" lane.sh --ledger far-off
check "(a one-line gate)" '[ "$out" = one-line ]' "$out"
script "$l" lane.sh --where captures
check "where a gate's clone would be" '[ "$out" = "$SB_LANES/captures" ]' "$out"
(cd "$l" && SB_LANES="$l/inside" "$SHELL_UNDER_TEST" "$S/lane.sh" captures) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "a lanes folder inside the repository is refused" 1 "is inside this repository"
(cd "$l" && SB_LANES="../rel-lanes.noindex" "$SHELL_UNDER_TEST" "$S/lane.sh" --where captures) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "a relative folder that climbs out of the repository with .. is resolved, not read as inside it" '[ "$code" = 0 ] && [ "$out" = "$(cd "$WORK" && pwd -P)/rel-lanes.noindex/captures" ]' "$out"
(cd "$l" && SB_LANES="../rel-lanes.noindex" "$SHELL_UNDER_TEST" "$S/lane.sh" captures --dry-run) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "(and a lane would be cloned there)" 0 "rel-lanes.noindex/captures"
(cd "$l" && SB_LANES="../rel-lanes.noindex" "$SHELL_UNDER_TEST" "$S/lanes.sh" --dry-run) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "(the scheduler reads it the same way)" '[ "$code" = 0 ] && ! printf "%s" "$out" | grep -q "inside this repository"' "$out"
rm -rf "$WORK/rel-lanes.noindex"
mkdir -p "$WORK/other" && (cd "$WORK/other" && git init -q)
(cd "$l" && SB_LANES="$WORK/other/lanes" "$SHELL_UNDER_TEST" "$S/lane.sh" captures) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "and so is one inside another checkout" 1 "would be inside the git checkout"
script "$l" lane.sh captures --dry-run
check "a dry run says what would be cloned and run, and makes nothing" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "would clone $l.git into $SB_LANES/captures" && printf "%s" "$out" | grep -q "SB_GATE=captures: advance.sh --max-steps 200" && [ ! -e "$SB_LANES" ]' "$out"
noorigin="$WORK/noorigin"; mkdir -p "$noorigin" && (cd "$noorigin" && git init -q -b main); fill "$noorigin"; commit "$noorigin" scope
script "$noorigin" lane.sh captures
expect "a repository with no origin has nowhere to clone a lane from" 1 "has no origin to clone the lane from"

echo "-- lane.sh: the clone, its setup, and the driver on its gate"
: > "$FAKE_LOG"
script "$l" lane.sh captures
check "the gate's clone is made from origin, outside the repository" '[ -d "$SB_LANES/captures/.git" ] && [ "$(git -C "$SB_LANES/captures" remote get-url origin)" = "$l.git" ]' "$out"
check "it is kept out of the Spotlight index by a file git does not see there" '[ -f "$SB_LANES/captures/.metadata_never_index" ] && [ -z "$(git -C "$SB_LANES/captures" status --porcelain)" ]' "$(git -C "$SB_LANES/captures" status --porcelain)"
check "it is given the ignored files .worktreeinclude names" '[ "$(cat "$SB_LANES/captures/.env" 2>/dev/null)" = "KEY=1" ]' ""
check "the driver ran there for that gate: its draft session has SB_GATE and the gate's own command" 'grep -q "^captures|.*|.*-p /serial-build:gate --draft captures" "$FAKE_LOG"' "$(cat "$FAKE_LOG")"
check "every session of the lane is given this plugin, since Claude Code has no install for a new clone" 'grep -q "^captures|.*|--plugin-dir $P -p /serial-build:gate --draft captures" "$FAKE_LOG"' "$(cat "$FAKE_LOG")"
check "a driver that stops for another reason ends the lane with 1, saying where" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "lane captures: the driver stopped" && printf "%s" "$out" | grep -q "ended without saving a plan"' "$out"
check "this checkout is untouched: no draft, no plan, no order" '[ -z "$(cd "$l" && git status --porcelain)" ] && [ -z "$(cd "$l" && git branch --list "serial-build/*")" ]' "$(cd "$l" && git status --porcelain; git branch)"
(cd "$SB_LANES/captures" && SB_GATE=captures "$SHELL_UNDER_TEST" "$S/plan-draft.sh" drop captures) >/dev/null 2>&1
echo changed > "$l/.env"
script "$l" lane.sh captures
check "run again, the lane goes on in its clone, which is not set up twice" 'printf "%s" "$out" | grep -q "lane captures: going on in $SB_LANES/captures" && [ "$(cat "$SB_LANES/captures/.env")" = "KEY=1" ]' "$out"
(cd "$SB_LANES/captures" && SB_GATE=captures "$SHELL_UNDER_TEST" "$S/plan-draft.sh" drop captures) >/dev/null 2>&1
mkdir -p "$SB_LANES/dumps" && (cd "$SB_LANES/dumps" && git init -q)
script "$l" lane.sh dumps
expect "a folder in the lane's place that is no clone of origin is refused" 1 "is there and is not a clone of"
rm -rf "$SB_LANES/dumps"
# A project whose every checkout has stacks of its own names its setup.
s="$WORK/s"; project "$s" '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes": {"setup": "echo set >> .lane-setup; echo \"gate=${SB_GATE:-none}\" >> .lane-setup"},"red":{"test_paths":["tests/**"]}}'
(cd "$s" && SB_LANES="$WORK/slanes" SB_GATE=reads "$SHELL_UNDER_TEST" "$S/lane.sh" captures; SB_LANES="$WORK/slanes" "$SHELL_UNDER_TEST" "$S/lane.sh" captures) > "$WORK/out" 2>&1; out=$(cat "$WORK/out")
check "\"lanes.setup\" sets a new clone up, once, in place of the copied files, with no gate of the caller's in its environment" '[ "$(cat "$WORK/slanes/captures/.lane-setup")" = "set
gate=none" ] && [ ! -e "$WORK/slanes/captures/.env" ]' "$out $(cat "$WORK/slanes/captures/.lane-setup" 2>&1)"
script "$s" check-config.sh
expect "the config check says what the setup is" 0 "lanes.setup"
s2="$WORK/s2"; project "$s2" '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes": {"setup": "echo \"db=${APP_DB:-none} port=${APP_PORT:-none}\" > .lane-env", "env_drop": ["APP_DB"]},"red":{"test_paths":["tests/**"]}}'
(cd "$s2" && SB_LANES="$WORK/s2lanes" APP_DB=main APP_PORT=5 "$SHELL_UNDER_TEST" "$S/lane.sh" captures) > "$WORK/out" 2>&1; out=$(cat "$WORK/out")
check "\"lanes.env_drop\" unsets the variables it names for the clone, and no other" '[ "$(cat "$WORK/s2lanes/captures/.lane-env")" = "db=none port=5" ]' "$out $(cat "$WORK/s2lanes/captures/.lane-env" 2>&1)"
script "$s2" check-config.sh
expect "the config check says so" 0 "lanes.env_drop: a lane's setup and driver run with 1 variable(s)"

(cd "$SB_LANES/captures" && SB_GATE=captures "$SHELL_UNDER_TEST" "$S/plan-draft.sh" drop captures) >/dev/null 2>&1
: > "$FAKE_LOG"
(cd "$l" && SB_CLAUDE_ARGS="--plugin-dir /elsewhere" "$SHELL_UNDER_TEST" "$S/lane.sh" captures) > "$WORK/out" 2>&1
check "a --plugin-dir the caller already passes is kept, and none is added" 'grep -q "|--plugin-dir /elsewhere -p " "$FAKE_LOG" && ! grep -q "plugin-dir $P" "$FAKE_LOG"' "$(cat "$FAKE_LOG")"
(cd "$SB_LANES/captures" && SB_GATE=captures "$SHELL_UNDER_TEST" "$S/plan-draft.sh" drop captures) >/dev/null 2>&1
cat > "$WORK/noplugin" <<'EOF2'
#!/bin/sh
echo 'The plugin "serial-build" is enabled in project settings but isn'"'"'t installed. Run /plugin to install it.'
EOF2
chmod +x "$WORK/noplugin"
(cd "$l" && SB_CLAUDE="$WORK/noplugin" "$SHELL_UNDER_TEST" "$S/lane.sh" captures) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "a session that says the plugin is not installed stops the driver with that, not with an unsaved draft" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "could not load the serial-build plugin" && printf "%s" "$out" | grep -q "SB_CLAUDE_ARGS=\"--plugin-dir $P\"" && ! printf "%s" "$out" | grep -q "ended without saving a plan"' "$out"

echo "-- lane.sh: a lane takes what origin gained, by a merge"
(cd "$SB_LANES/captures" && SB_GATE=captures "$SHELL_UNDER_TEST" "$S/plan-draft.sh" drop captures) >/dev/null 2>&1
echo 'y = 2' > "$l/src/other.py"; push "$l" "another lane landed"
(cd "$SB_LANES/captures" && echo 'z = 3' > src/mine.py && git add -A && git commit -qm "the lane's own work")
before=$(git -C "$SB_LANES/captures" rev-parse HEAD)
script "$l" lane.sh captures
check "origin's new commit is merged into the lane before the driver runs, the lane's own commits kept as they were" 'printf "%s" "$out" | grep -q "lane captures: merged what origin gained" && [ -f "$SB_LANES/captures/src/other.py" ] && git -C "$SB_LANES/captures" merge-base --is-ancestor "$before" HEAD' "$out"
(cd "$SB_LANES/captures" && SB_GATE=captures "$SHELL_UNDER_TEST" "$S/plan-draft.sh" drop captures) >/dev/null 2>&1
echo 'x = origin' > "$l/src/app.py"; push "$l" "origin changes a line"
(cd "$SB_LANES/captures" && echo 'x = lane' > src/app.py && git add -A && git commit -qm "the lane changes the same line")
: > "$FAKE_LOG"
script "$l" lane.sh captures
check "a merge that conflicts stops the lane, names the file, is undone, and runs no session" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "does not merge into the lane of captures (conflicts: src/app.py)" && [ -z "$(git -C "$SB_LANES/captures" status --porcelain)" ] && [ ! -s "$FAKE_LOG" ]' "$out"
(cd "$SB_LANES/captures" && git reset -q --hard HEAD~1 && echo dirty >> src/mine.py)
script "$l" lane.sh captures
check "nothing is merged into a tree that holds uncommitted work" 'printf "%s" "$out" | grep -q "holds uncommitted work, so nothing is merged yet" && [ "$(cat "$SB_LANES/captures/src/app.py")" = "x = 1" ]' "$out"
(cd "$SB_LANES/captures" && git checkout -q -- src/mine.py)
printf '#!/bin/sh\necho "tools are not installed here. Run: make setup" >&2\nexit 1\n' > "$SB_LANES/captures/.git/hooks/pre-merge-commit"; chmod +x "$SB_LANES/captures/.git/hooks/pre-merge-commit"
: > "$FAKE_LOG"
script "$l" lane.sh captures
check "a merge with no conflict that a hook refuses says so, with the hook's words, not conflicts: unknown" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "merges into the lane of captures with no conflict, but a hook refused the merge commit" && printf "%s" "$out" | grep -q "Run: make setup" && ! printf "%s" "$out" | grep -q "conflicts: unknown" && [ -z "$(git -C "$SB_LANES/captures" status --porcelain)" ] && [ ! -s "$FAKE_LOG" ]' "$out"
rm -f "$SB_LANES/captures/.git/hooks/pre-merge-commit"
(cd "$SB_LANES/captures" && git merge -q --no-edit '@{upstream}' && echo 'w = 4' > src/worker.py && git add -A && git commit -qm "the lane's work on a worker" \
  && git push -q origin HEAD:refs/heads/serial-build/lane-captures && git reset -q --hard HEAD~1) >/dev/null 2>&1
script "$l" lane.sh captures
check "a lane whose work went on on a fleet worker moves up to serial-build/lane-<gate> on origin" 'printf "%s" "$out" | grep -q "lane captures: moved up to serial-build/lane-captures" && [ -f "$SB_LANES/captures/src/worker.py" ]' "$out"
# A file every ship rewrites (an index listed under "generated"): a catch-up merge that conflicts
# only there takes the lane's side, runs its regenerate command, and commits the merge.
(cd "$SB_LANES/captures" && SB_GATE=captures "$SHELL_UNDER_TEST" "$S/plan-draft.sh" drop captures) >/dev/null 2>&1
mkdir -p "$l/tools"; printf 'ls src | sort > docs/tech/index.md\n' > "$l/tools/gen.sh"
printf '%s\n' '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes":{},"red":{"test_paths":["tests/**"]},"generated":[{"path":"docs/tech/index.md","regenerate":"sh tools/gen.sh"}]}' > "$l/.claude/serial-build.json"
(cd "$l" && sh tools/gen.sh); push "$l" "an index every ship rewrites"
script "$l" lane.sh captures
(cd "$SB_LANES/captures" && SB_GATE=captures "$SHELL_UNDER_TEST" "$S/plan-draft.sh" drop captures) >/dev/null 2>&1
echo 'o = 5' > "$l/src/from_origin.py"; (cd "$l" && sh tools/gen.sh); push "$l" "origin ships, rewriting the index"
(cd "$SB_LANES/captures" && echo 'l = 6' > src/from_lane.py && sh tools/gen.sh && git add -A && git commit -qm "the lane's work, rewriting the index")
: > "$FAKE_LOG"
script "$l" lane.sh captures
check "a merge that conflicts only in a generated file takes the lane's side, rebuilds it and commits the merge" 'printf "%s" "$out" | grep -q "lane captures: the merge conflicted only in generated files (docs/tech/index.md): each was taken as the lane had it and rebuilt (sh tools/gen.sh), and the merge committed" && printf "%s" "$out" | grep -q "lane captures: merged what origin gained" && grep -qx from_origin.py "$SB_LANES/captures/docs/tech/index.md" && grep -qx from_lane.py "$SB_LANES/captures/docs/tech/index.md" && ! grep -q "<<<<<<<" "$SB_LANES/captures/docs/tech/index.md" && git -C "$SB_LANES/captures" rev-parse -q --verify "HEAD^2" >/dev/null' "$out$(cat "$SB_LANES/captures/docs/tech/index.md")"
(cd "$SB_LANES/captures" && SB_GATE=captures "$SHELL_UNDER_TEST" "$S/plan-draft.sh" drop captures) >/dev/null 2>&1
echo 'o = 7' > "$l/src/second.py"; echo 'x = origin2' > "$l/src/app.py"; (cd "$l" && sh tools/gen.sh); push "$l" "origin ships again, and changes a line"
(cd "$SB_LANES/captures" && echo 'l = 8' > src/lane2.py && echo 'x = lane2' > src/app.py && sh tools/gen.sh && git add -A && git commit -qm "the lane changes the same line, and the index")
lane_head=$(git -C "$SB_LANES/captures" rev-parse HEAD)
: > "$FAKE_LOG"
script "$l" lane.sh captures
check "a conflict in a generated file and in another file stops the lane as before, naming both, undone" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "does not merge into the lane of captures (conflicts: .*docs/tech/index.md" && printf "%s" "$out" | grep -q "src/app.py" && [ -z "$(git -C "$SB_LANES/captures" status --porcelain --untracked-files=no)" ] && [ "$(git -C "$SB_LANES/captures" rev-parse HEAD)" = "$lane_head" ] && [ ! -s "$FAKE_LOG" ]' "$out"
(cd "$SB_LANES/captures" && git reset -q --hard HEAD~1 && echo 'l = 9' > src/lane3.py && printf 'exit 1\n' > tools/gen.sh && ls src | sort > docs/tech/index.md && git add -A && git commit -qm "the lane breaks its generator, and rewrites the index")
lane_head=$(git -C "$SB_LANES/captures" rev-parse HEAD)
script "$l" lane.sh captures
check "a regenerate command that fails stops the lane, naming it, and the merge is undone" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "their regenerate command failed: sh tools/gen.sh" && printf "%s" "$out" | grep -q "conflicts: docs/tech/index.md" && [ -z "$(git -C "$SB_LANES/captures" status --porcelain --untracked-files=no)" ] && [ "$(git -C "$SB_LANES/captures" rev-parse HEAD)" = "$lane_head" ]' "$out"
(cd "$SB_LANES/captures" && git reset -q --hard HEAD~1)

echo "-- lane.sh: how a lane ends"
e="$WORK/e"; project "$e"
a_plan dumps > "$e/docs/plan/dumps.md"; a_plan lookup > "$e/docs/plan/lookup.md"; push "$e" "two plans approved"
entry dumps > "$WORK/entry-dumps"; entry reads > "$WORK/entry-reads"
(cd "$e" && SB_LANES="$WORK/elanes" FAKE_DOES=ship-push FAKE_ENTRY="$WORK/entry-dumps" "$SHELL_UNDER_TEST" "$S/lane.sh" dumps) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "a gate that ships in its lane, and is pushed, ends it with 0" '[ "$code" = 0 ] && printf "%s" "$out" | tail -n 1 | grep -q "^lane dumps: shipped, and origin has it$"' "$out"
check "(origin holds its done entry, and this checkout was never written to)" 'git -C "$e.git" cat-file -e main:docs/done/dumps.md && [ ! -f "$e/docs/done/dumps.md" ]' ""
(cd "$e" && SB_LANES="$WORK/elanes" "$SHELL_UNDER_TEST" "$S/lane.sh" lookup) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "an approved plan whose dependency has not shipped: the lane is refused here as waiting, with 3" '[ "$code" = 3 ]' "$out"
(cd "$e" && SB_LANES="$WORK/elanes" "$SHELL_UNDER_TEST" "$S/lane.sh" lookup --plan) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "with --plan it starts, and the driver has nothing to run while it waits: 3" '[ "$code" = 3 ] && printf "%s" "$out" | grep -q "nothing to run now: lookup depends on reads" && printf "%s" "$out" | tail -n 1 | grep -q "^lane lookup: nothing to run now"' "$out"
git clone -q "$e.git" "$WORK/e2" && cp "$WORK/entry-reads" "$WORK/e2/docs/done/reads.md" && rm -f "$WORK/e2/docs/roadmap/reads.md" && push "$WORK/e2" "reads shipped"
(cd "$e" && git pull -q origin main) >/dev/null 2>&1
entry lookup > "$WORK/entry-lookup"
(cd "$e" && SB_LANES="$WORK/elanes" FAKE_DOES=ship FAKE_ENTRY="$WORK/entry-lookup" "$SHELL_UNDER_TEST" "$S/lane.sh" lookup) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "once its dependency is on origin the lane merges it and builds; shipped but not pushed, it says origin does not have it" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "merged what origin gained" && printf "%s" "$out" | tail -n 1 | grep -q "^lane lookup: shipped in its clone at .*, and origin does not have it yet"' "$out"
(cd "$e" && SB_LANES="$WORK/elanes" "$SHELL_UNDER_TEST" "$S/lane.sh" --ledger captures) >/dev/null
a_plan captures | sed 's/^# captures$/&\n\nAsk first: which captures?/' > "$WORK/asked.md"
{ printf '# captures\n\nAsk first: which captures?\n'; a_plan captures | sed 1d; } > "$WORK/e2/docs/plan/captures.md"; push "$WORK/e2" "a plan with a question"
(cd "$e" && git pull -q origin main) >/dev/null 2>&1
(cd "$e" && SB_LANES="$WORK/elanes" "$SHELL_UNDER_TEST" "$S/lane.sh" captures) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "a driver that stops for the owner ends the lane with 2, the question above it" '[ "$code" = 2 ] && printf "%s" "$out" | grep -q "which captures?" && printf "%s" "$out" | tail -n 1 | grep -q "^lane captures: the driver stopped for the owner"' "$out"

echo "-- lanes.sh: what the scheduler starts"
# The stand-in for a lane: it logs its gate and arguments, waits a moment, and ends as the file
# $ENDS/<gate> says (default 0). Ending 0 it ships the gate on origin, as a lane does.
cat > "$WORK/fakelane" <<'EOF'
#!/bin/sh
g=$1; shift
pre=$(git rev-parse --show-prefix)
printf '%s%s %s\n' "$pre" "$g" "$*" >> "$LANE_LOG"
printf '%s %s\n' "$pre$g" "${SB_ADMITTED_GATE:-none}" >> "$LANE_LOG.admitted"
rc=0; [ -f "$ENDS/$pre$g" ] && { rc=$(head -n 1 "$ENDS/$pre$g"); sed 1d "$ENDS/$pre$g" > "$ENDS/$pre$g.t"; if [ -s "$ENDS/$pre$g.t" ]; then mv "$ENDS/$pre$g.t" "$ENDS/$pre$g"; else rm -f "$ENDS/$pre$g.t" "$ENDS/$pre$g"; fi; }
sleep 1
if [ "$rc" = 0 ]; then
  c=$(mktemp -d "$TMPDIR/fl.XXXXXX"); git clone -q "$(git remote get-url origin)" "$c/r"
  cd "$c/r/$pre" && cp "$ENTRIES/$g" "docs/done/$g.md" && rm -f "docs/roadmap/$g.md" && git add -A && git commit -qm "$pre$g shipped"
  i=0; until git push -q origin HEAD 2>/dev/null; do i=$((i + 1)); [ "$i" -lt 20 ] || exit 9; git pull -q --no-rebase --no-edit origin main; done
  echo "lane $g: shipped, and origin has it"
else echo "lane $g: ended with $rc"; fi
exit "$rc"
EOF
chmod +x "$WORK/fakelane"
export LANE_LOG="$WORK/lane.log" ENDS="$WORK/ends" ENTRIES="$WORK/entries" SB_LANE_CMD="$WORK/fakelane" SB_LANES_POLL=1
# Sized runs (no --max) measure this Mac before each start; the tests answer for it, and start
# lanes back to back.
export SB_LANES_ROOM='echo "room, for a test"; exit 0' SB_LANES_WARMUP=0
mkdir -p "$ENDS" "$ENTRIES" "$ENDS/a" "$ENDS/b"
for g in reads aerials captures lookup dumps; do entry "$g" > "$ENTRIES/$g"; done
p="$WORK/p"; project "$p"; export SB_LANES="$WORK/planes"; : > "$LANE_LOG"
script "$n" lanes.sh
expect "a project with no lanes key has no scheduler" 1 "this project builds one gate at a time"
script "$noorigin" lanes.sh
expect "nor has a repository with no origin" 1 "has no origin"
script "$p" lanes.sh --dry-run --max 2
check "a dry run names, in roadmap order, the ready gates it would start up to the most lanes" '[ "$code" = 0 ] && [ "$(printf "%s\n" "$out" | grep "would start" | tr "\n" " ")" = "lanes: would start reads lanes: would start captures " ]' "$out"
check "the ready gate that waits for a free lane, the gates that wait for a gate, and the one not written out" 'printf "%s" "$out" | grep -q "dumps is ready, and waits for a free lane (at most 2 at once)" && printf "%s" "$out" | grep -q "aerials waits for reads, not shipped on origin yet" && printf "%s" "$out" | grep -q "lookup waits for reads, not shipped on origin yet" && printf "%s" "$out" | grep -q "far-off is one line of a Later list"' "$out"
check "and starts nothing" '[ ! -s "$LANE_LOG" ]' "$(cat "$LANE_LOG")"
script "$p" lanes.sh --dry-run --max 2 --skip reads
check "--skip leaves a gate to someone else, and the next ready gate takes its lane" 'printf "%s" "$out" | grep -q "reads is left out by --skip" && [ "$(printf "%s\n" "$out" | grep "would start" | tr "\n" " ")" = "lanes: would start captures lanes: would start dumps " ]' "$out"
a_plan captures > "$p/docs/plan/captures.md"
script "$p" lanes.sh --dry-run --max 2
check "a gate whose plan this checkout holds, with no lane's clone, is in flight here: no second driver is started on it" 'printf "%s" "$out" | grep -q "captures is in flight in this checkout (its plan is docs/plan/captures.md here)" && [ "$(printf "%s\n" "$out" | grep "would start" | tr "\n" " ")" = "lanes: would start reads lanes: would start dumps " ]' "$out"
mkdir -p "$SB_LANES/captures"
script "$p" lanes.sh --dry-run --max 2
check "once a lane's clone holds the gate, it is the lane's again" 'printf "%s" "$out" | grep -q "would start captures"' "$out"
rm -rf "$SB_LANES/captures" "$p/docs/plan/captures.md"
script "$p" lanes.sh --max 2 --said "build them all" -- --budget 5
started=$(awk '{ print $1 }' "$LANE_LOG" | tr '\n' ' ')
check "the run starts every gate once what it depends on is on origin, and all five ship" '[ "$(printf "%s\n" $started | sort | tr "\n" " ")" = "aerials captures dumps lookup reads " ]' "$started"
check "the gates that depend on reads start only after it" 'case "$started" in *reads*aerials*) case "$started" in *reads*lookup*) true ;; *) false ;; esac ;; *) false ;; esac' "$started"
check "the first round starts no more than the most lanes, in roadmap order" '[ "$(sed -n 1,2p "$LANE_LOG" | awk "{ print \$1 }" | sort | tr "\n" " ")" = "captures reads " ]' "$(cat "$LANE_LOG")"
check "each lane is given the owner's order for its own gate, and the driver's arguments" 'grep -qx "dumps -- --until dumps --said build them all --budget 5" "$LANE_LOG"' "$(cat "$LANE_LOG")"
check "it ends with 3 when only a gate not written out is left, naming it" '[ "$code" = 3 ] && printf "%s" "$out" | grep -q "far-off: one line of a Later list; write it out through /serial-build:intake" && [ "$(printf "%s\n" "$out" | grep -c ": shipped (log: ")" = 5 ]' "$out"
check "this checkout was never written to" '[ -z "$(cd "$p" && git status --porcelain)" ] && [ ! -f "$p/docs/done/reads.md" ]' "$(cd "$p" && git status --porcelain)"
script "$p" lanes.sh --status
expect "--status prints the last run" 0 "reads: shipped (log: "

echo "-- lanes.sh: a lane that stops does not stop the others"
q="$WORK/q"; project "$q"; export SB_LANES="$WORK/qlanes"; : > "$LANE_LOG"
echo 2 > "$ENDS/reads"; echo 1 > "$ENDS/captures"
script "$q" lanes.sh
check "dumps ships while reads stops for the owner and captures fails; the exit status is the owner's, 2" '[ "$code" = 2 ] && printf "%s" "$out" | grep -q "  dumps: shipped" && printf "%s" "$out" | grep -q "  reads: stopped for the owner" && printf "%s" "$out" | grep -q "  captures: stopped (exit 1)"' "$out"
check "neither is started again in the run, and the gates behind reads never start" '[ "$(grep -c "^reads " "$LANE_LOG")" = 1 ] && [ "$(grep -c "^captures " "$LANE_LOG")" = 1 ] && ! grep -q "^aerials \|^lookup " "$LANE_LOG"' "$(cat "$LANE_LOG")"
check "the summary says what each gate left on origin waits for" 'printf "%s" "$out" | grep -q "aerials: waits for reads, not shipped on origin" && printf "%s" "$out" | grep -q "reads: ready, not started again in this run (stopped for the owner)"' "$out"
: > "$LANE_LOG"; printf '3\n' > "$ENDS/captures"
script "$q" lanes.sh --max 1
check "a lane with nothing to run is started again once origin has moved (reads shipped meanwhile), and only then" '[ "$(grep -c "^captures " "$LANE_LOG")" = 2 ] && [ "$(sed -n 1p "$LANE_LOG" | awk "{ print \$1 }")" = reads ] && printf "%s" "$out" | grep -q "  captures: shipped"' "$(cat "$LANE_LOG") $out"

echo "-- lanes.sh: how many lanes at once is measured, not set (0.29.0)"
r="$WORK/r"; project "$r"; export SB_LANES="$WORK/rlanes"; : > "$LANE_LOG"
script "$r" lanes.sh --dry-run
check "with no --max, a dry run would start the first ready gate and says the rest start as this Mac has room, with the measure" '[ "$(printf "%s\n" "$out" | grep -c "would start")" = 1 ] && printf "%s" "$out" | grep -q "captures is ready, and starts once this Mac has room for another lane (measured before each start: room, for a test)"' "$out"
SB_LANES_ROOM='echo "this Mac is full, for a test"; exit 1' script "$r" lanes.sh
check "with no room, only the first lane starts, the next ready gate waits, naming why, and the run still ends" '[ "$(grep -c . "$LANE_LOG")" -ge 1 ] && printf "%s" "$out" | grep -q "waits: this Mac is full, for a test" && printf "%s" "$out" | grep -q "as many lanes at once as this Mac has room for"' "$out $(cat "$LANE_LOG")"
check "and never two at once: each lane started after the one before ended" '! printf "%s\n" "$out" | awk "/^lanes: started/ { if (open) bad = 1; open = 1 } /^lanes: [a-z-]*: / { open = 0 } END { exit !bad }"' "$out"
r2="$WORK/r2"; project "$r2"; export SB_LANES="$WORK/r2lanes"; : > "$LANE_LOG"
SB_LANES_ROOM='exit 2' SB_LANES_POLL=1 script "$r2" lanes.sh --dry-run
check "where nothing can be measured, a dry run still names what waits" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "would start reads"' "$out"
printf '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes": {"max": 1},"red":{"test_paths":["tests/**"]}}\n' > "$r2/.claude/serial-build.json"; commit "$r2" "a ceiling of one lane"; git -C "$r2" push -q origin HEAD 2>/dev/null
script "$r2" lanes.sh --dry-run
check "lanes.max is a ceiling on the measure, said in the dry run" '[ "$(printf "%s\n" "$out" | grep -c "would start")" = 1 ] && printf "%s" "$out" | grep -q "waits for a free lane (at most 1 at once)"' "$out"

echo "-- lanes.sh: the measure reads memory pressure, not only free pages"
r3="$WORK/r3"; project "$r3"; export SB_LANES="$WORK/r3lanes"
mkdir -p "$WORK/bin"; printf '#!/bin/sh\nexit 1\n' > "$WORK/bin/no-fleet"; chmod +x "$WORK/bin/no-fleet"
(unset SB_LANES_ROOM; cd "$r3" && SB_FLEET="$WORK/bin/no-fleet" SB_LANES_CORES=8 SB_LANES_LOAD=1 SB_LANES_FREE=20 SB_LANES_PRESSURE=2 SB_LANES_SWAP=100 "$SHELL_UNDER_TEST" "$S/lanes.sh" --dry-run) > "$WORK/out" 2>&1; out=$(cat "$WORK/out")
check "a Mac under memory pressure has no room, whatever its free and inactive pages say" 'printf "%s" "$out" | grep -q "measured before each start: this Mac is under memory pressure (warning)"' "$out"
(unset SB_LANES_ROOM; cd "$r3" && SB_FLEET="$WORK/bin/no-fleet" SB_LANES_CORES=8 SB_LANES_LOAD=1 SB_LANES_FREE=20 SB_LANES_PRESSURE=1 SB_LANES_SWAP=100 "$SHELL_UNDER_TEST" "$S/lanes.sh" --dry-run) > "$WORK/out" 2>&1; out=$(cat "$WORK/out")
check "at normal pressure, load and free memory decide" 'printf "%s" "$out" | grep -q "measured before each start: this Mac.s load is 0.12 per core, under 0.8, and 20 GB of memory is free"' "$out"
: > "$LANE_LOG"; rm -f "$TMPDIR/serial-build-$(id -u)/lanes-last-start"
script "$r3" lanes.sh
check "a sized start is written where every scheduler on this Mac reads it, so their warm-ups are shared" '[ -s "$TMPDIR/serial-build-$(id -u)/lanes-last-start" ]' "$(ls "$TMPDIR/serial-build-$(id -u)" 2>&1)"

echo "-- lanes.sh: the ceiling counts every lane of the repository, not only this run's"
k="$WORK/k"; project "$k"; export SB_LANES="$WORK/klanes"; : > "$LANE_LOG"
# A lane that holds its place until it is told to go, then has nothing to run.
cat > "$WORK/slowlane" <<'EOF'
#!/bin/sh
printf '%s %s\n' "$1" "$(date +%s)" >> "$LANE_LOG"
i=0; while [ ! -f "$GO" ] && [ "$i" -lt 60 ]; do sleep 1; i=$((i + 1)); done
echo "lane $1: ended with 3"; exit 3
EOF
chmod +x "$WORK/slowlane"; export GO="$WORK/go"; rm -f "$GO"
(cd "$k" && SB_LANE_CMD="$WORK/slowlane" "$SHELL_UNDER_TEST" "$S/lanes.sh" --all --max 1 --skip captures --skip dumps) > "$WORK/ka.out" 2>&1 &
ka=$!
i=0; until grep -q . "$LANE_LOG" 2>/dev/null || [ "$i" -ge 30 ]; do sleep 1; i=$((i + 1)); done
script "$k" lanes.sh --dry-run --max 1
check "a second run (another scope of the same repository) sees the first run's lane against --max, and would start nothing" '[ "$code" = 0 ] && ! printf "%s" "$out" | grep -q "would start" && printf "%s" "$out" | grep -q "reads is running in another lanes.sh.s lane" && printf "%s" "$out" | grep -q "captures is ready, and waits for a free lane (at most 1 at once)"' "$out"
(cd "$k" && SB_LANE_CMD="$WORK/slowlane" "$SHELL_UNDER_TEST" "$S/lanes.sh" --max 1) > "$WORK/kb.out" 2>&1 &
kb=$!
i=0; until grep -q "ready gates wait for a free lane" "$WORK/kb.out" 2>/dev/null || [ "$i" -ge 90 ]; do sleep 1; i=$((i + 1)); done
check "run for real, it starts no lane while the other run's lane holds the only place, and says why" '[ "$(grep -c . "$LANE_LOG")" = 1 ] && grep -q "ready gates wait for a free lane: 1 lane(s) of this repository are running, from other runs of lanes.sh" "$WORK/kb.out"' "$(cat "$WORK/kb.out" "$LANE_LOG")"
gone=$(date +%s); touch "$GO"; wait "$ka"; wait "$kb"
check "once that lane ends, the waiting run starts its own, and none before" 'grep -q "^lanes: started " "$WORK/kb.out" && [ "$(sed 1d "$LANE_LOG" | grep -c .)" -ge 1 ] && [ "$(sed 1d "$LANE_LOG" | awk -v t="$gone" "\$2 < t" | grep -c .)" = 0 ]' "$(cat "$WORK/kb.out" "$LANE_LOG")"
check "an ended lane counts for nothing: its entry is gone" '[ -z "$(find "$TMPDIR/serial-build-$(id -u)/lanes-live" -type f 2>/dev/null)" ]' "$(find "$TMPDIR/serial-build-$(id -u)/lanes-live" -type f 2>&1)"
rm -f "$GO"
# The other run is in the middle of a git command on the clone they share: git's lock is held.
: > "$SB_LANES/.ledger/.git/index.lock"; (sleep 2; rm -f "$SB_LANES/.ledger/.git/index.lock") &
script "$k" lanes.sh --dry-run --max 1
check "a run that finds the shared clone locked by another run waits for it, and does not give up" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "would start reads"' "$out"
wait $!
mv "$k.git" "$k.gone"; script "$k" lanes.sh --dry-run --max 1
expect "an origin that is out of reach is still refused" 1 "could not be fetched"
mv "$k.gone" "$k.git"

echo "-- lanes.sh --all: every project of a repository, as one run"
m="$WORK/m"; mkdir -p "$m" && (cd "$m" && git init -q -b main)
fill "$m/a"; fill "$m/b" '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes": {"max": 1},"red":{"test_paths":["tests/**"]}}'; fill "$m/c" "$SERIAL"
commit "$m" scope; git init -q --bare -b main "$m.git"; (cd "$m" && git remote add origin "$m.git" && git push -q -u origin main) >/dev/null 2>&1
export SB_LANES="$WORK/mlanes"; : > "$LANE_LOG"
script "$m" lanes.sh
expect "above the projects, a plain run names --all" 1 "--all schedules every project of the repository"
script "$m" lanes.sh --all --dry-run --max 5
check "the dry run takes the projects that switch lanes on, shares the most lanes between them, and keeps a project to its own \"lanes.max\"" '[ "$(printf "%s\n" "$out" | grep "would start" | tr "\n" " ")" = "lanes: would start a/reads lanes: would start a/captures lanes: would start a/dumps lanes: would start b/reads " ] && printf "%s" "$out" | grep -q "b/captures is ready, and waits for a free lane (at most 1 at once)" && ! printf "%s" "$out" | grep -q " c/"' "$out"
check "--all starts no gate whose dependencies have not shipped on origin, and says what each waits for" '! printf "%s" "$out" | grep -q "would start [ab]/\(aerials\|lookup\)" && printf "%s" "$out" | grep -q "a/aerials waits for reads, not shipped on origin yet" && printf "%s" "$out" | grep -q "b/lookup waits for reads, not shipped on origin yet"' "$out"
script "$m/a" lanes.sh --all --max 4
check "run from inside one project, --all still schedules them all, and every written-out gate of both ships" '[ "$code" = 3 ] && [ "$(grep -c "^a/" "$LANE_LOG")" = 5 ] && [ "$(grep -c "^b/" "$LANE_LOG")" = 5 ] && ! grep -q "^c/" "$LANE_LOG" && git -C "$m.git" cat-file -e main:a/docs/done/lookup.md && git -C "$m.git" cat-file -e main:b/docs/done/aerials.md' "$out $(cat "$LANE_LOG")"
script "$m/b" lane.sh --where captures
check "a lane of a project in a subfolder is cloned under that folder's name, the project inside it" '[ "$out" = "$SB_LANES/b/captures/b" ]' "$out"


echo "-- lanes.sh: a fixed-size active list (\"roadmap.active\") is refilled from the backlog"
# al DIR N [WRITTEN]: a project with an active list of N, the gate WRITTEN (if given) written out,
# and a backlog: alpha and beta, which wait on nothing, and gamma, which waits on beta.
al() {
  project "$1" "{\"version\":1,\"owner\":{\"name\":\"Ada\"},\"ledger\":{\"layout\":\"files\"},\"lanes\":{},\"roadmap\":{\"active\":$2},\"red\":{\"test_paths\":[\"tests/**\"]}}"
  rm -f "$1"/docs/roadmap/*.md
  printf '# Roadmap\n\n## Stage: one\n\nGoal: a place is read.\n\nLater:\n%s- alpha: a bow. It waits on nothing.\n  Filed as: P-1\n- beta: a wave. It waits on nothing.\n  Filed as: P-2\n- gamma: a nod. It waits on `beta`.\n' "${3:+- $3: written out.
}" > "$1/docs/roadmap.md"
  [ -z "${3:-}" ] || gate_file "$3" 'none.' > "$1/docs/roadmap/$3.md"
  push "$1" "an active list of $2"
}
for g in one alpha beta gamma; do entry "$g" > "$ENTRIES/$g"; done
started() { awk '{ print $1 }' "$LANE_LOG" | sed -n "$1p" | sort | tr '\n' ' '; }

s="$WORK/al-s"; al "$s" 2 one; export SB_LANES="$WORK/al-slanes"; : > "$LANE_LOG"; : > "$LANE_LOG.admitted"
script "$s" lanes.sh --dry-run --max 4
check "a dry run names the gate it would start from the backlog, and why; the rest wait there" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "would start one$" && printf "%s" "$out" | grep -q "would start beta from the backlog: 1 pending gate(s) wait on it" && ! printf "%s" "$out" | grep -q "would start \(alpha\|gamma\)" && printf "%s" "$out" | grep -q "alpha waits in the backlog" && ! printf "%s" "$out" | grep -q "intake" && [ ! -s "$LANE_LOG" ]' "$out"
script "$s" lanes.sh --max 4
check "written-out ready gates start first, then backlog gates while the list has room, never more than its size" '[ "$(started 1,2)" = "beta one " ] && [ "$(sed -n 1p "$LANE_LOG" | cut -d" " -f1)" = one ]' "$(cat "$LANE_LOG")"
check "a ship is followed by backlog lanes starting, until the backlog is empty" '[ "$code" = 0 ] && [ "$(started 3,4)" = "alpha gamma " ] && [ "$(printf "%s\n" "$out" | grep -c "is started from the backlog")" = 3 ]' "$out"
check "a lane for a backlog gate is told it was admitted, one for a written-out gate is not" 'grep -qx "beta beta" "$LANE_LOG.admitted" && grep -qx "one none" "$LANE_LOG.admitted"' "$(cat "$LANE_LOG.admitted")"

s="$WORK/al-t"; al "$s" 1; export SB_LANES="$WORK/al-tlanes"; : > "$LANE_LOG"; echo 2 > "$ENDS/beta"
script "$s" lanes.sh --max 4
check "a lane that stopped keeps its gate's place: nothing else joins" '[ "$code" = 2 ] && [ "$(started "1,\$")" = "beta " ] && printf "%s" "$out" | grep -q "beta: one line on origin, its lane stopped for the owner" && printf "%s" "$out" | grep -q "alpha: in the backlog; a lane writes it out once it may join" && ! printf "%s" "$out" | grep -q "write it out through"' "$out"
mkdir -p "$SB_LANES/alpha/docs/roadmap"; gate_file alpha none. > "$SB_LANES/alpha/docs/roadmap/alpha.md"
script "$s" lanes.sh --dry-run --max 4
check "a gate a lane's clone holds written out keeps its place in a later run, and is the one started again" 'printf "%s" "$out" | grep -q "would start alpha from the backlog: it already holds a place" && ! printf "%s" "$out" | grep -q "would start \(beta\|gamma\)"' "$out"

s="$WORK/al-u"; al "$s" 1; export SB_LANES="$WORK/al-ulanes"; : > "$LANE_LOG"; rm -f "$GO"
(cd "$s" && SB_LANE_CMD="$WORK/slowlane" "$SHELL_UNDER_TEST" "$S/lanes.sh" --max 4) > "$WORK/al.out" 2>&1 &
al_run=$!
i=0; until grep -q . "$LANE_LOG" 2>/dev/null || [ "$i" -ge 30 ]; do sleep 1; i=$((i + 1)); done
script "$s" lanes.sh --max 4 --skip none
check "another run's lane on a backlog gate takes its place: no second gate joins" '! printf "%s" "$out" | grep -q "lanes: started" && printf "%s" "$out" | grep -q "beta is running in another lanes.sh.s lane" && [ "$(grep -c . "$LANE_LOG")" = 1 ]' "$out $(cat "$LANE_LOG")"
touch "$GO"; wait "$al_run"; rm -f "$GO"

# The real lane, with the stand-in for Claude: the intake step reaches it with the reason.
s="$WORK/al-v"; al "$s" 1; export SB_LANES="$WORK/al-vlanes"; : > "$FAKE_LOG"
SB_LANE_CMD= script "$s" lanes.sh --max 1
check "the lane the scheduler admits is given the intake step, with why the gate joins" 'grep -q "^beta|.*/serial-build:intake Write out the one-line roadmap gate beta in full.*It joins the active list (\"roadmap.active\") because 1 pending gate(s) wait on it.*Leave its line in the roadmap.s index" "$FAKE_LOG"' "$out $(cat "$FAKE_LOG")"
# Another gate is written out meanwhile, so the list a lane's clone counts is full.
gate_file alpha none. > "$s/docs/roadmap/alpha.md"; push "$s" "alpha written out meanwhile"
: > "$FAKE_LOG"
(cd "$s" && SB_ADMITTED_GATE=beta SB_ADMITTED_WHY="it was admitted" "$SHELL_UNDER_TEST" "$S/lane.sh" beta) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "an admitted lane gets the intake step although its clone's list is full" 'grep -q "^beta|.*Write out the one-line roadmap gate beta in full.*because it was admitted" "$FAKE_LOG"' "$out $(cat "$FAKE_LOG")"
: > "$FAKE_LOG"
script "$s" lane.sh beta
check "one that was not admitted still waits" '[ "$code" = 3 ] && printf "%s" "$out" | grep -q "the active list is full" && [ ! -s "$FAKE_LOG" ]' "$out"
(cd "$s" && SB_ADMITTED_GATE=gamma "$SHELL_UNDER_TEST" "$S/lane.sh" beta) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "(and admission is for the gate it names, no other)" '[ "$code" = 3 ]' "$out"

# Two lanes each write a different gate out and both merge.
s="$WORK/al-w"; al "$s" 2; export SB_LANES="$WORK/al-wlanes"
for g in alpha beta; do
  (cd "$s" && SB_ADMITTED_GATE=$g "$SHELL_UNDER_TEST" "$S/lane.sh" "$g") > /dev/null 2>&1
  n_=1; [ "$g" = alpha ] || n_=2
  (cd "$SB_LANES/$g" && mkdir -p docs/roadmap && gate_file "$g" none. > "docs/roadmap/$g.md" && printf 'Filed as: P-%s\n' "$n_" >> "docs/roadmap/$g.md" \
    && grep -v "Filed as: P-$n_" docs/roadmap.md > r.t && mv r.t docs/roadmap.md && git add -A && git commit -qm "Intake: write out $g")
done
(cd "$SB_LANES/alpha" && git push -q origin HEAD:main) >/dev/null 2>&1
script "$s" lane.sh beta
check "two gates written out in two lanes merge: each file is there, and neither index line is lost" 'printf "%s" "$out" | grep -q "lane beta: merged what origin gained" && [ -f "$SB_LANES/beta/docs/roadmap/alpha.md" ] && [ -f "$SB_LANES/beta/docs/roadmap/beta.md" ] && grep -q "^- alpha:" "$SB_LANES/beta/docs/roadmap.md" && grep -q "^- beta:" "$SB_LANES/beta/docs/roadmap.md" && [ -z "$(git -C "$SB_LANES/beta" status --porcelain --untracked-files=no)" ]' "$out"

# A project in a subfolder: its lane's clone is found under the project's name.
s="$WORK/al-x"; mkdir -p "$s" && (cd "$s" && git init -q -b main)
fill "$s/a" '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes":{},"roadmap":{"active":1},"red":{"test_paths":["tests/**"]}}'
rm -f "$s"/a/docs/roadmap/*.md
printf '# Roadmap\n\n## Stage: one\n\nGoal: a place is read.\n\nLater:\n- alpha: a bow. It waits on nothing.\n- beta: a wave. It waits on nothing.\n' > "$s/a/docs/roadmap.md"
commit "$s" scope; git init -q --bare -b main "$s.git"; (cd "$s" && git remote add origin "$s.git" && git push -q -u origin main) >/dev/null 2>&1
export SB_LANES="$WORK/al-xlanes"; mkdir -p "$SB_LANES/a/beta/a/docs/roadmap"; gate_file beta none. > "$SB_LANES/a/beta/a/docs/roadmap/beta.md"
script "$s" lanes.sh --all --dry-run --max 4
check "(with --all, a lane's clone of a project in a subfolder keeps its gate's place)" 'printf "%s" "$out" | grep -q "would start a/beta from the backlog" && ! printf "%s" "$out" | grep -q "would start a/alpha"' "$out"
echo "-- lanes.sh --wait-stop: a stopped lane is told while the run goes on"
# A lane that holds until $GO.<gate> names the status it is to end with, which it takes with it.
cat > "$WORK/heldlane" <<'EOF'
#!/bin/sh
printf '%s\n' "$1" >> "$LANE_LOG"
i=0; while [ ! -f "$GO.$1" ] && [ "$i" -lt 60 ]; do sleep 1; i=$((i + 1)); done
rc=$(cat "$GO.$1" 2>/dev/null) || rc=3; rm -f "$GO.$1"
echo "lane $1: ended with $rc"; exit "$rc"
EOF
chmod +x "$WORK/heldlane"; export SB_LANES_STOP_POLL=1
endlane() { echo "$2" > "$GO.$1.t" && mv "$GO.$1.t" "$GO.$1"; }
# until_has FILE PATTERN [N]: waits for N (1) lines of FILE to hold PATTERN.
until_has() { i=0; until [ "$(grep -c -- "$2" "$1" 2>/dev/null)" -ge "${3:-1}" ] 2>/dev/null || [ "$i" -ge 30 ]; do sleep 1; i=$((i + 1)); done; }
# held_run: a run of three held lanes in the background (held: its pid), once all are started.
held_run() {
  : > "$LANE_LOG"; rm -f "$GO".*
  (cd "$ws" && SB_LANE_CMD="$WORK/heldlane" && export SB_LANE_CMD && exec "$SHELL_UNDER_TEST" "$S/lanes.sh" --max 3) > "$WORK/held.out" 2>&1 &
  held=$!
  until_has "$LANE_LOG" . 3
}
wait_stop() { (cd "$ws" && exec "$SHELL_UNDER_TEST" "$S/lanes.sh" --wait-stop) > "$WORK/stop.out" 2>&1 & waiter=$!; }
waited() { wait "$waiter"; code=$?; out=$(cat "$WORK/stop.out"); }
ws="$WORK/ws"; project "$ws"; export SB_LANES="$WORK/wslanes"
script "$ws" lanes.sh --wait-stop
expect "with no run live it says so and ends with 3" 3 "no run of lanes.sh is live"
script "$ws" lanes.sh --wait-stop --max 2
expect "with an option that starts lanes it is refused" 1 "usage: lanes.sh"
held_run; wait_stop
endlane reads 0; endlane captures 4
until_has "$WORK/held.out" "reads: shipped"; until_has "$LANE_LOG" "^captures" 2
sleep 2
check "a lane that shipped, and one no fleet worker took, do not end the wait" 'kill -0 "$waiter" 2>/dev/null && [ ! -s "$WORK/stop.out" ]' "$(cat "$WORK/stop.out" "$WORK/held.out")"
endlane captures 2; waited
check "a lane that stops while another runs ends it, with one line, the run still live" '[ "$code" = 0 ] && [ "$(grep -c . "$WORK/stop.out")" = 1 ] && printf "%s" "$out" | grep -q "^lanes: captures: stopped for the owner (log: .*captures.log; more: tail -n 40 " && kill -0 "$held" 2>/dev/null' "$out $(cat "$WORK/held.out")"
endlane dumps 1; wait "$held"
script "$ws" lanes.sh --wait-stop
check "a stop between two calls is told at once, also after the run has ended, and the one told before is not" '[ "$code" = 0 ] && [ "$(printf "%s\n" "$out" | grep -c .)" = 1 ] && printf "%s" "$out" | grep -q "^lanes: dumps: stopped (exit 1) (log: "' "$out"
script "$ws" lanes.sh --wait-stop
expect "and no stop is told twice" 3 "no run of lanes.sh is live"
# A stop nobody was told of, in a run that is then killed, its lanes and files left behind.
held_run; endlane reads 1; until_has "$WORK/held.out" "reads: stopped"
kill -9 "$held"; wait "$held" 2>/dev/null
for g in captures dumps; do endlane "$g" 3; done; sleep 2
held_run; wait_stop; sleep 2
check "a new run does not replay the one before it" 'kill -0 "$waiter" 2>/dev/null && [ ! -s "$WORK/stop.out" ]' "$(cat "$WORK/stop.out")"
endlane captures 2; waited
check "(its own stops are told)" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "captures: stopped for the owner" && ! printf "%s" "$out" | grep -q reads' "$out"
wait_stop; sleep 2
kill -9 "$held"; wait "$held" 2>/dev/null; waited
check "a killed run ends the wait, with 3" '[ "$code" = 3 ] && printf "%s" "$out" | grep -q "no run of lanes.sh is live"' "$out"
for g in reads dumps; do endlane "$g" 3; done; sleep 2
# The folder the runs register in cannot be made (a file is in its place): the run goes on all the same.
blocked="$TMPDIR/serial-build-$(id -u)/lanes-runs"; rm -rf "$blocked"; : > "$blocked"
script "$ws" lanes.sh --max 1 --skip reads --skip captures --skip dumps
rm -f "$blocked"
check "a run that cannot register for --wait-stop still runs" 'printf "%s" "$out" | grep -q "no lane is running and none can start"' "$code $out"

finish

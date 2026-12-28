#!/bin/sh
# The red lane's thresholds (0.27.0): red-skip.sh, and how red-status.sh, next-step.sh, red-file.sh,
# red-brief.sh and ship-gate.sh read the "Red skipped:" lines it writes.
# Usage: sh tests/red-thresholds.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
echo "== running with: $SHELL_UNDER_TEST"
today=$SB_TODAY

cfg_on='{"version":1,"owner":{"name":"Ada"},"generated":[{"path":"src/gen/**"}],"red":{"test_paths":["tests/**"],"lanes":[{"name":"core","focus":"the core","paths":["src/core/**"]},{"name":"web","focus":"the routes","paths":["src/web/**"]}],"thresholds":{"no_product_change":true,"clean_run_ends":true,"untouched_lanes":true},"delta_paths":["src/core/kernel/**"]}}'
cfg_off='{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"],"lanes":[{"name":"core","focus":"the core","paths":["src/core/**"]},{"name":"web","focus":"the routes","paths":["src/web/**"]}]}}'
plan() {
  cat <<'EOF'
# thin-gate

Acceptance: Ada runs it and can say it greets her.

Demo by: agent (a command with exact output)

- [x] Print the greeting.
- [ ] Run /serial-build:red on this gate, from a fresh session and never the builder's.

Proof (the commands done will re-run):

    sh tests/check.sh

Tried to break (the red lane attempts at least these):
- an empty name

Blocking open questions: none
EOF
}
# project DIR CONFIG: a project with a gate in flight, its plan committed, and nothing built yet.
project() {
  rm -rf "$1"; mkdir -p "$1/.claude" "$1/docs/decisions/sources" "$1/src/core/kernel" "$1/src/web" "$1/src/gen" "$1/tests"
  (cd "$1" && git init -q)
  printf '%s\n' "$2" > "$1/.claude/serial-build.json"
  printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\n### thin-gate\n\nBuilds: a greeting.\n' > "$1/docs/roadmap.md"
  echo 'k = 1' > "$1/src/core/kernel/k.py"; echo 'c = 1' > "$1/src/core/c.py"; echo 'w = 1' > "$1/src/web/w.py"; echo 'g = 1' > "$1/src/gen/g.py"
  printf 'exit 0\n' > "$1/tests/check.sh"
  echo "# Source: red-breaker output, verbatim" > "$1/docs/decisions/sources/red-thin-gate-$today.md"
  commit "$1" scope
  plan > "$1/docs/plan.md"; commit "$1" "Plan: thin-gate"
}
skip() { script "$1" red-skip.sh "$2" ${3:-}; }

echo "-- no product change, no red run"
p="$WORK/nc"; project "$p" "$cfg_on"
echo '# notes' > "$p/docs/notes.md"; echo 'exit 0' > "$p/tests/t_new.sh"; echo 'g = 2' > "$p/src/gen/g.py"; commit "$p" "docs, a test and a generated file"
skip "$p" no-change; expect "a gate whose commits touch only docs, tests and generated files needs no red run" 0 "applies: Red skipped: no product change since"
script "$p" red-status.sh --fresh; expect "and until the skip is recorded, red-status still asks for a run" 1 "no red run recorded"
script "$p" next-step.sh
check "next-step records the skip, commits it alone, and names the step after the red lane" 'printf "%s" "$out" | grep -q "^step: accept" && [ "$(git -C "$p" log -1 --format=%s)" = "serial-build: red skipped" ] && [ "$(git -C "$p" show --name-only --format= HEAD)" = docs/plan.md ] && grep -q "^Red skipped: no product change since \`" "$p/docs/plan.md"' "$out"
script "$p" red-status.sh --fresh; expect "red-status reads the recorded skip as clear" 0 "no red run, and none is due: no product change since"
script "$p" next-step.sh; acc=$(printf '%s\n' "$out" | sed -n 's/^accepted: //p')
script "$p" ship-gate.sh thin-gate --accepted "$acc"
expect "the gate ships on the skip" 0
check "and its done entry says the red run was skipped, and why" 'grep -q "red run skipped by the project'"'"'s thresholds: no product change since" "$p/docs/done.md"' "$(cat "$p/docs/done.md" 2>/dev/null)"

p="$WORK/nc2"; project "$p" "$cfg_on"
echo '# notes' > "$p/docs/notes.md"; commit "$p" "docs only"
skip "$p" no-change --write; expect "red-skip --write records and commits the skip" 0 "recorded and committed"
echo 'w = 2' > "$p/src/web/w.py"; commit "$p" "product code after the skip"
script "$p" red-status.sh --fresh; expect "a skip whose reason no longer holds stops counting" 1 "no longer holds: the gate changed product code since"
script "$p" next-step.sh
check "and next-step names a red run again" 'printf "%s" "$out" | grep -q "^step: red$" && printf "%s" "$out" | grep -qx "run: /serial-build:red"' "$out"
git -C "$p" reset -q --hard HEAD~1
echo 'w = 3' > "$p/src/web/w.py"
script "$p" red-status.sh --fresh; expect "an uncommitted product change counts too" 1 "no longer holds"
git -C "$p" checkout -q -- src/web/w.py

p="$WORK/nc3"; project "$p" "$cfg_off"
echo '# notes' > "$p/docs/notes.md"; commit "$p" "docs only"
skip "$p" no-change; expect "with no threshold in the config, nothing is skipped" 3 "red.thresholds.no_product_change is not on"
script "$p" next-step.sh
check "and next-step names the red run as before" 'printf "%s" "$out" | grep -q "^step: red$" && [ "$(git -C "$p" log -1 --format=%s)" = "docs only" ]' "$out"
printf 'Red skipped: no product change since `%s`. typed.\n' "$(git -C "$p" rev-parse --short HEAD)" | awk '{ print "\n## Red\n"; print }' >> "$p/docs/plan.md"; commit "$p" "a typed skip"
script "$p" red-status.sh --fresh; expect "a skip line counts only while its threshold is on" 1 "is not on"

p="$WORK/nc4"; project "$p" "$cfg_on"
echo 'c = 2' > "$p/src/core/c.py"; commit "$p" "product code"
skip "$p" no-change; expect "a gate that changed product code gets its red run" 3 "the gate changed product code since"

p="$WORK/nc5"; project "$p" "$(printf '%s' "$cfg_on" | sed 's|"generated":\[{"path":"src/gen/\*\*"}\]|"generated":[{"path":"src/gen/**"},{"path":"uv.lock"}]|')"
echo 'pinned = 2' > "$p/uv.lock"; commit "$p" "a dependency bump"
skip "$p" no-change; expect "a lock file is product code though the project lists it as generated: a dependency bump gets its red run" 3 "the gate changed product code since"
p="$WORK/nc6"; project "$p" "$(printf '%s' "$cfg_on" | sed 's|"thresholds"|"product_generated":["src/gen/schema.py"],"thresholds"|')"
echo 's = 1' > "$p/src/gen/schema.py"; commit "$p" "a generated schema"
skip "$p" no-change; expect "and so is a generated file red.product_generated names" 3 "src/gen/schema.py"

echo "-- red by risk: a gate whose changes lie outside every red lane's paths takes no red session"
p="$WORK/rr"; project "$p" "$cfg_on"
mkdir -p "$p/src/feature"; echo 'f = 1' > "$p/src/feature/f.py"; commit "$p" "a feature outside the lanes"
skip "$p" no-change; expect "product code outside every lane's paths is no product change to the red lane" 0 "touch only docs, tests, generated files or code outside every red lane's paths"
# The driver, with a stand-in for Claude Code that only notes each prompt it is given.
cat > "$WORK/rr.claude" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$WORK/rr.claude.log"
exit 0
EOF
chmod +x "$WORK/rr.claude"; : > "$WORK/rr.claude.log"
(cd "$p" && SB_CLAUDE="$WORK/rr.claude" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 1) > "$WORK/out" 2>&1; out=$(cat "$WORK/out")
check "the driver records the skip with no model, and no session it starts is a red one (no brief, no breaker)" 'grep -q "^Red skipped: no product change since " "$p/docs/plan.md" && ! grep -qi "serial-build:red\|red-brief\|red-breaker" "$WORK/rr.claude.log"' "$(cat "$WORK/rr.claude.log"; printf '%s' "$out")"
check "and its first session is the step after the red lane: accept" 'printf "%s" "$out" | grep -q "^advance: step 1: accept for thin-gate (the red lane is clear" && grep -q "^-p /serial-build:handoff --by-proof" "$WORK/rr.claude.log"' "$out"
p="$WORK/rr2"; project "$p" "$cfg_on"
mkdir -p "$p/src/feature"; echo 'f = 1' > "$p/src/feature/f.py"; echo 'w = 2' > "$p/src/web/w.py"; commit "$p" "a feature, and a route"
skip "$p" no-change; expect "a gate that also touches a lane's paths gets its red run" 3 "the gate changed product code since"
p="$WORK/rr3"; project "$p" "$(printf '%s' "$cfg_on" | sed 's|{"name":"web","focus":"the routes","paths":\["src/web/\*\*"\]}|{"name":"web","focus":"the routes"}|')"
mkdir -p "$p/src/feature"; echo 'f = 1' > "$p/src/feature/f.py"; commit "$p" "a feature"
skip "$p" no-change; expect "a lane with no paths makes every file product code again" 3 "src/feature/f.py"

echo "-- a clean run ends the loop"
p="$WORK/cr"; project "$p" "$cfg_on"
echo 'c = 2' > "$p/src/core/c.py"; commit "$p" "build"
cut=$(git -C "$p" rev-parse --short HEAD)
printf '\n## Red\n\nRed run: %s, 1 attempts, 0 findings. Source: `red-thin-gate-%s`. Partial run. Cut from `%s`. Code moved while it ran: 1 file(s) not attacked as they now are (docs/x.md). Cost: 30 min.\n\nAttempts that found nothing:\n- [T1] an empty name: refused\n' "$today" "$today" "$cut" >> "$p/docs/plan.md"
commit "$p" "Red: thin-gate, 0 findings"
script "$p" red-status.sh --fresh; expect "a clean run filed as partial, because the project moved, does not clear the record alone" 1 "not credible"
skip "$p" clean-run; expect "but when no product code changed since it was cut, it ends the red lane" 0 "applies: Red skipped: the last run, cut from \`$cut\`, found nothing"
script "$p" next-step.sh
check "next-step records it and goes on to the step after the red lane" 'printf "%s" "$out" | grep -q "^step: accept" && grep -q "^Red skipped: the last run, cut from" "$p/docs/plan.md"' "$out"
script "$p" red-status.sh --fresh; expect "the clean run counts as a whole run" 0 "1 credible red run(s), no findings"
echo 'c = 3' > "$p/src/core/c.py"; commit "$p" "product code after the clean run"
script "$p" red-status.sh --fresh; expect "product code changed after it: the skip stops counting" 1 "no longer holds"
skip "$p" clean-run; expect "and only a delta run on what moved is due" 3 "a delta run on what moved is due"
script "$p" next-step.sh
check "next-step names a delta run, not a full one" 'printf "%s" "$out" | grep -qx "run: /serial-build:red --delta" && printf "%s" "$out" | grep -q "src/core/c.py"' "$out"
script "$p" red-guard.sh snapshot
script "$p" red-brief.sh --out "$WORK/crb" --delta
check "the delta brief attacks what moved since the clean run, not the whole gate" 'grep -q "^## A delta run: what moved since a clean run" "$WORK/crb/brief.md" && ! grep -q "after a partial run" "$WORK/crb/brief.md"' "$(head -80 "$WORK/crb/brief.md")"
printf '## Findings\nFindings: none\n\n## Attempts that found nothing\n- the moved file: nothing new.\n' > "$WORK/cr-delta.md"
script "$p" red-file.sh --output "$WORK/cr-delta.md" --delta
expect "and it owes none of the attacks the clean run already named" 0 "Red run: $today, 1 attempts, 0 findings"
script "$p" red-guard.sh abort

p="$WORK/cr2"; project "$p" "$cfg_on"
echo 'c = 2' > "$p/src/core/c.py"; commit "$p" "build"
printf '\n## Red\n\nRed run: %s, 1 attempts, 0 findings. Source: `red-thin-gate-%s`. Partial run. Cut from `%s`.\n\nAttempts that found nothing:\n- [T1] not yet built\n' "$today" "$today" "$(git -C "$p" rev-parse --short HEAD)" >> "$p/docs/plan.md"
commit "$p" "Red: partial"
skip "$p" clean-run; expect "a partial run by choice, on the slices finished then, does not end the loop" 3 "a partial run, on the slices finished then"

echo "-- a delta run only when the fixes touch the shared paths"
p="$WORK/dl"; project "$p" "$cfg_on"
echo 'w = 2' > "$p/src/web/w.py"; printf 'grep -q fixed src/web/w.py\n' > "$p/tests/red_w.sh"; commit "$p" "build, and the red test"
blob=$(git -C "$p" hash-object tests/red_w.sh)
printf '\n## Red\n\nRed run: %s, 1 attempts, 1 findings. Source: `red-thin-gate-%s`. Cut from `%s`.\n\n- red-w: it is not fixed. Test: `tests/red_w.sh@%s`. Reproduce: `sh tests/red_w.sh`.\n\nAttempts that found nothing:\n- none\n' "$today" "$today" "$(git -C "$p" rev-parse --short HEAD)" "$blob" >> "$p/docs/plan.md"
commit "$p" "Red: thin-gate, 1 findings"
echo 'fixed = 1' >> "$p/src/web/w.py"; commit "$p" "the fix, outside the shared paths"
skip "$p" delta; expect "fixes that touch none of red.delta_paths need no delta run" 0 "applies: Red skipped: no delta run"
skip "$p" delta --write; expect "and the skip is recorded" 0 "recorded and committed"
script "$p" red-status.sh --fresh; expect "the record is clear on the fixed finding" 0 "1 of 1 red findings resolved"
echo 'k = 2' > "$p/src/core/kernel/k.py"; commit "$p" "a change to the shared kernel"
script "$p" red-status.sh --fresh; expect "a change under red.delta_paths after the skip makes it stop counting" 1 "the delta run after the last run's fixes was skipped, and that no longer holds"
skip "$p" delta; expect "and a delta run is due" 3 "a delta run is due (/serial-build:red --delta)"
p2="$WORK/dl2"; project "$p2" "$cfg_off"
skip "$p2" delta; expect "with no red.delta_paths, the delta rule is as before" 3 "no red.delta_paths"

echo "-- a class fix across the repository ends the loop (class_fix_ends, 0.43.0)"
cfg_cf=$(printf '%s' "$cfg_on" | sed 's/"untouched_lanes":true/"untouched_lanes":true,"class_fix_ends":true/')
p="$WORK/cf"; project "$p" "$cfg_cf"
echo 'w = 2' > "$p/src/web/w.py"; printf 'grep -q fixed src/web/w.py\n' > "$p/tests/red_w.sh"; commit "$p" "build, and the red test"
blob=$(git -C "$p" hash-object tests/red_w.sh)
printf '\n## Red\n\nRed run: %s, 1 attempts, 1 findings. Source: `red-thin-gate-%s`. Cut from `%s`. Elsewhere due.\n\n- red-w: it is not fixed. Test: `tests/red_w.sh@%s`. Reproduce: `sh tests/red_w.sh`.\n\nAttempts that found nothing:\n- none\n' "$today" "$today" "$(git -C "$p" rev-parse --short HEAD)" "$blob" >> "$p/docs/plan.md"
commit "$p" "Red: thin-gate, 1 findings"
skip "$p" class-fix; expect "with no product code moved since the run, its findings are not fixed yet" 3 "have moved no product code since the run cut from"
echo 'k = 2  # fixed' > "$p/src/core/kernel/k.py"; echo 'fixed = 1' >> "$p/src/web/w.py"; commit "$p" "the fix, the shared kernel too"
skip "$p" class-fix; expect "a fixed kind with no Elsewhere line keeps the delta run due" 3 "has no Elsewhere line"
skip "$p" delta; expect "and the delta_paths rule alone would want a delta run on the kernel" 3 "a delta run is due"
git -C "$p" commit -q --allow-empty -m "Elsewhere for red-w" -m "Elsewhere (red-w): every writer in both projects; src/core/kernel/k.py:1 had it too, fixed with the kind"
skip "$p" class-fix; expect "once the kind's Elsewhere line is committed, no delta run is due" 0 "applies: Red skipped: each kind the run cut from"
skip "$p" class-fix --write; expect "and the skip is recorded" 0 "recorded and committed"
script "$p" red-status.sh --fresh; expect "the record is clear on the class fix" 0 "1 of 1 red findings resolved"
p3="$WORK/cf3"; project "$p3" "$cfg_on"
skip "$p3" class-fix; expect "with class_fix_ends off, the rule is as before" 3 "red.thresholds.class_fix_ends is not on"
p4="$WORK/cf4"; project "$p4" "$cfg_cf"
echo 'w = 2' > "$p4/src/web/w.py"; printf 'grep -q fixed src/web/w.py\n' > "$p4/tests/red_w.sh"; commit "$p4" "build, and the red test"
blob=$(git -C "$p4" hash-object tests/red_w.sh)
printf '\n## Red\n\nRed run: %s, 1 attempts, 1 findings. Source: `red-thin-gate-%s`. Cut from `%s`.\n\n- red-w: it is not fixed. Test: `tests/red_w.sh@%s`. Reproduce: `sh tests/red_w.sh`.\n\nAttempts that found nothing:\n- none\n' "$today" "$today" "$(git -C "$p4" rev-parse --short HEAD)" "$blob" >> "$p4/docs/plan.md"
commit "$p4" "Red: thin-gate, 1 findings"; echo 'fixed = 1' >> "$p4/src/web/w.py"; commit "$p4" "the fix"
skip "$p4" class-fix; expect "a run filed before Elsewhere lines existed cannot end the loop this way" 3 "does not say \"Elsewhere due.\""

echo "-- a red run is scoped to the gate's own code: a catch-up merge of other gates' work moves nothing"
# other P: a branch off the scope commit (origin/main, as other gates shipped to it) that changes
# product code of other gates, the shared kernel included.
other() {
  git -C "$1" branch -q main-other "$(git -C "$1" rev-list --max-parents=0 HEAD)"
  git -C "$1" checkout -q main-other
  echo 'w = 9' > "$1/src/web/w.py"; echo 'k = 9' > "$1/src/core/kernel/k.py"; commit "$1" "another gate shipped"
  git -C "$1" checkout -q -
}
catchup() { git -C "$1" merge -q --no-ff -m "Merge origin/main into the lane" main-other >/dev/null 2>&1; }
p="$WORK/ow"; project "$p" "$cfg_on"
git -C "$p" checkout -q -b claude/thin-gate
echo 'c = 2' > "$p/src/core/c.py"; commit "$p" "build"
other "$p"
script "$p" red-guard.sh snapshot
script "$p" red-brief.sh --out "$WORK/owb"
catchup "$p"
check "the merge brought other gates' product code into the lane" '[ "$(cat "$p/src/web/w.py")" = "w = 9" ]' "$(git -C "$p" log --oneline -3)"
script "$p" red-guard.sh verify
check "red-guard verify: a catch-up merge of other gates' files moves nothing the run attacked" '[ "$code" = 0 ] && ! printf "%s" "$out" | grep -q "^moved:" && printf "%s" "$out" | grep -q "own changes since that commit move no tracked file.*so the run attacked the code that is here"' "$out"
printf '## Findings\nFindings: none\n\n## Attempts that found nothing\n- [T1] an empty name: refused.\n' > "$WORK/ow-run.md"
script "$p" red-file.sh --output "$WORK/ow-run.md"
check "so the run is filed whole: not partial, no code moved" '[ "$code" = 0 ] && grep -q "^Red run: $today, 1 attempts, 0 findings" "$p/docs/plan.md" && ! grep "^Red run:" "$p/docs/plan.md" | grep -q "Partial run\|Code moved"' "$out"
commit "$p" "Red: thin-gate, 0 findings"
script "$p" red-status.sh --fresh; expect "and the record is clear" 0 "1 credible red run(s), no findings"
script "$p" red-skip.sh clean-run; expect "with no own change since, no further run is due" 0 "applies: Red skipped: the last run"
other2() { git -C "$1" checkout -q main-other; echo 'w = 10' > "$1/src/web/w.py"; commit "$1" "a third gate shipped"; git -C "$1" checkout -q -; }
other2 "$p"; catchup "$p"
script "$p" red-status.sh --fresh; expect "a second catch-up merge after filing keeps the record clear" 0 "1 credible red run(s), no findings"
script "$p" red-skip.sh clean-run; expect "and still no run is due" 0 "applies: Red skipped: the last run"
script "$p" next-step.sh
check "next-step goes on past the red lane after the merge" 'printf "%s" "$out" | grep -q "^step: accept"' "$out"
echo 'c = 3' > "$p/src/core/c.py"; commit "$p" "the gate's own change after the run"
script "$p" red-skip.sh clean-run; expect "the gate's own product change after the run makes a delta run due, naming only its own file" 3 "src/core/c.py; a delta run on what moved is due"
check "and not the files the merges brought in" '! printf "%s" "$out" | grep -q "src/web/w.py\|kernel"' "$out"
script "$p" red-pack.sh
check "the context pack lists only the gate's own files, and counts the merged ones" 'printf "%s" "$out" | grep -q "^- src/core/c.py" && ! printf "%s" "$out" | grep -q "^- src/web/w.py" && printf "%s" "$out" | grep -q "2 more file(s) differ only through what a merge brought in"' "$out"

echo "-- the gate's own pull request, merged into main and taken back, is the gate's own change (0.45.2)"
# prback P BRANCH: the gate's work on BRANCH merges into main as GitHub merges a pull request,
# and BRANCH fast-forwards to main, so its own commits sit behind the merge's second parent.
prback() {
  git -C "$1" checkout -q -b mainline "$(git -C "$1" rev-list --max-parents=0 HEAD)"
  git -C "$1" merge -q --no-ff -m "Merge pull request #5 from o/$2" "$2" >/dev/null 2>&1
  git -C "$1" checkout -q "$2"; git -C "$1" merge -q --ff-only mainline
}
p="$WORK/pb"; project "$p" "$cfg_on"
git -C "$p" checkout -q -b claude/thin-gate
echo 'c = 2' > "$p/src/core/c.py"; commit "$p" "build"
prback "$p" claude/thin-gate
check "(the branch's first-parent line now runs through the merge)" '[ "$(git -C "$p" log --first-parent --format=%s -1)" = "Merge pull request #5 from o/claude/thin-gate" ]' "$(git -C "$p" log --oneline --graph -5)"
skip "$p" no-change; expect "the gate's code that came back through its own pull request counts: a red run is due" 3 "the gate changed product code since"
script "$p" red-pack.sh
check "and the context pack lists it as the gate's own file" 'printf "%s" "$out" | grep -q "^- src/core/c.py"' "$out"
p="$WORK/pb2"; project "$p" "$cfg_on"
git -C "$p" checkout -q -b claude/other-gate
echo 'c = 2' > "$p/src/core/c.py"; commit "$p" "another gate's build"
prback "$p" claude/other-gate; git -C "$p" checkout -q -b claude/thin-gate
skip "$p" no-change; expect "another branch's pull request merged in is still not this gate's" 0 "applies: Red skipped: no product change since"

echo "-- a clean run the project moved under: only the gate's own moves count"
p="$WORK/ow2"; project "$p" "$cfg_on"
echo 'c = 2' > "$p/src/core/c.py"; commit "$p" "build"
cut=$(git -C "$p" rev-parse --short HEAD)
printf '\n## Red\n\nRed run: %s, 1 attempts, 0 findings. Source: `red-thin-gate-%s`. Partial run. Cut from `%s`. Code moved while it ran: 1 file(s) not attacked as they now are (docs/x.md). Cost: 30 min.\n\nAttempts that found nothing:\n- [T1] an empty name: refused\n' "$today" "$today" "$cut" >> "$p/docs/plan.md"
commit "$p" "Red: thin-gate, 0 findings"
other "$p"; catchup "$p"
skip "$p" clean-run; expect "a catch-up merge since the clean run's cut leaves no delta run due" 0 "applies: Red skipped: the last run, cut from \`$cut\`"
echo 'c = 3' > "$p/src/core/c.py"
skip "$p" clean-run; expect "an uncommitted own change still counts" 3 "src/core/c.py; a delta run on what moved is due"
git -C "$p" checkout -q -- src/core/c.py

echo "-- the delta_paths rule reads only the gate's own fixes"
p="$WORK/ow3"; project "$p" "$cfg_on"
echo 'w = 2' > "$p/src/web/w.py"; printf 'grep -q fixed src/web/w.py\n' > "$p/tests/red_w.sh"; commit "$p" "build, and the red test"
blob=$(git -C "$p" hash-object tests/red_w.sh)
printf '\n## Red\n\nRed run: %s, 1 attempts, 1 findings. Source: `red-thin-gate-%s`. Cut from `%s`.\n\n- red-w: it is not fixed. Test: `tests/red_w.sh@%s`. Reproduce: `sh tests/red_w.sh`.\n\nAttempts that found nothing:\n- none\n' "$today" "$today" "$(git -C "$p" rev-parse --short HEAD)" "$blob" >> "$p/docs/plan.md"
commit "$p" "Red: thin-gate, 1 findings"
echo 'fixed = 1' >> "$p/src/web/w.py"; commit "$p" "the fix, outside the shared paths"
git -C "$p" branch -q main-other "$(git -C "$p" rev-list --max-parents=0 HEAD)"; git -C "$p" checkout -q main-other
echo 'k = 9' > "$p/src/core/kernel/k.py"; commit "$p" "another gate changed the kernel"; git -C "$p" checkout -q -
catchup "$p"
skip "$p" delta; expect "another gate's kernel change a merge brought in makes no delta run due" 0 "applies: Red skipped: no delta run"
echo 'k = 3' > "$p/src/core/kernel/k.py"; commit "$p" "the gate's own kernel change"
skip "$p" delta; expect "the gate's own kernel change does" 3 "src/core/kernel/k.py; a delta run is due"

echo "-- a lane the gate does not touch is skipped"
p="$WORK/ln"; project "$p" "$cfg_on"
echo 'c = 2' > "$p/src/core/c.py"; commit "$p" "core only"
skip "$p" lanes
check "the untouched lane is named in the form red-file.sh --skipped takes, and the touched one is not" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "^web: the gate'"'"'s own commits since [0-9a-f]* touch none of its paths$" && ! printf "%s" "$out" | grep -q "^core:"' "$out"
echo 'w = 2' > "$p/src/web/w.py"; commit "$p" "web too"
skip "$p" lanes
check "a lane the gate touches is not skipped" '[ "$code" = 0 ] && [ -z "$out" ]' "$out"
p="$WORK/ln3"; project "$p" "$cfg_on"
echo 'c = 2' > "$p/src/core/c.py"; echo 'pinned = 2' > "$p/package-lock.json"; commit "$p" "core and a dependency bump"
skip "$p" lanes
check "a lock file no lane's paths hold reaches every lane, so none is skipped" '[ "$code" = 0 ] && [ -z "$out" ]' "$out"
p="$WORK/ln2"; project "$p" "$(printf '%s' "$cfg_on" | sed 's/"untouched_lanes":true/"untouched_lanes":false/')"
echo 'c = 2' > "$p/src/core/c.py"; commit "$p" "core only"
skip "$p" lanes; expect "with the threshold off, no lane is skipped" 3 "untouched_lanes is not on"

echo "-- files outside the project folder (red.outside_paths)"
r="$WORK/os"; rm -rf "$r"; project "$r/pipeline" "$(printf '%s' "$cfg_on" | sed 's|"thresholds"|"outside_paths":["../.railway/**"],"thresholds"|')"
rm -rf "$r/pipeline/.git"; (cd "$r" && git init -q && mkdir .railway && echo 'svc = 1' > .railway/railway.ts && git add -A && git -c user.name=t -c user.email=t@t commit -qm scope)
echo 'svc = 2' > "$r/.railway/railway.ts"; (cd "$r" && git -c user.name=t -c user.email=t@t commit -qam "a deploy definition")
skip "$r/pipeline" no-change; expect "a deploy definition outside the project that red.outside_paths names is product code: no skip" 3 "../.railway/railway.ts"
echo 'n = 1' > "$r/NOTES.md"; (cd "$r" && git checkout -q HEAD~1 -- .railway/railway.ts && git add -A && git -c user.name=t -c user.email=t@t commit -qm "notes only, and the definition put back")
skip "$r/pipeline" no-change; expect "a file outside the project that it does not name changes nothing" 0 "no product change since"
r2="$WORK/os2"; rm -rf "$r2"; project "$r2/pipeline" "$cfg_on"
rm -rf "$r2/pipeline/.git"; (cd "$r2" && git init -q && mkdir .railway && echo 'svc = 1' > .railway/railway.ts && git add -A && git -c user.name=t -c user.email=t@t commit -qm scope)
echo 'svc = 2' > "$r2/.railway/railway.ts"; (cd "$r2" && git -c user.name=t -c user.email=t@t commit -qam "a deploy definition")
skip "$r2/pipeline" no-change; expect "without red.outside_paths, files outside the project are not looked at, as before" 0 "no product change since"

script "$r/pipeline" check-config.sh
check "the config check names the outside paths" 'printf "%s" "$out" | grep -q "files outside the project folder that count as its product code: ../.railway/\*\*"' "$out"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"],"outside_paths":[".railway/**"]}}\n' > "$WORK/op-bad.json"
script "$r/pipeline" check-config.sh "$WORK/op-bad.json"
check "an outside path must start with ../" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "starting with ../"' "$out"

echo "-- a shipped gate's stale plan"
p="$WORK/st"; project "$p" "$(printf '%s' "$cfg_on" | sed 's|"version":1,|"version":1,"ledger":{"layout":"files"},|')"
mkdir -p "$p/docs/plan" "$p/docs/done"; git -C "$p" mv docs/plan.md docs/plan/thin-gate.md; echo "## thin-gate" > "$p/docs/done/thin-gate.md"; commit "$p" "shipped, and a stale plan merged back"
skip "$p" auto; expect "a plan beside its gate's done entry is a stale copy: nothing is skipped or written for it" 1 "thin-gate has shipped (docs/done/thin-gate.md)"
check "and no red record is written" '[ ! -e "$p/docs/plan/thin-gate.red.md" ]' "$(ls "$p/docs/plan")"

echo "-- check-config"
printf '%s' "$cfg_on" | sed 's/"clean_run_ends":true/"clean_run_ends":"yes","bogus":true/; s/"delta_paths":\["src\/core\/kernel\/\*\*"\]/"delta_paths":[]/' > "$WORK/bad.json"
script "$WORK/nc" check-config.sh "$WORK/bad.json"
check "check-config refuses a threshold that is not true or false, an unknown one, and an empty delta_paths" 'printf "%s" "$out" | grep -q "red.thresholds.clean_run_ends\\\" is \\\"yes\\\"" && printf "%s" "$out" | grep -q "unknown key \\\"bogus\\\"" && printf "%s" "$out" | grep -q "red.delta_paths\\\" is empty"' "$out"
script "$WORK/nc" check-config.sh "$WORK/nc/.claude/serial-build.json"
script "$WORK/cf" check-config.sh "$WORK/cf/.claude/serial-build.json"
check "check-config accepts class_fix_ends and describes it" 'printf "%s" "$out" | grep -q "the red loop ends with no delta run" && ! printf "%s" "$out" | grep -q "unknown key"' "$out"
check "and describes the ones that are on" 'printf "%s" "$out" | grep -q "red threshold: a gate whose own commits touch no product code" && printf "%s" "$out" | grep -q "a delta run is due only when the fixes touch src/core/kernel/\*\*"' "$out"

finish

#!/bin/sh
# The short lane: a gate that only adds along lines the project has drawn gets one red run and no
# demo, and a script, short-lane.sh, decides whether a gate is one, from the plan's list of files
# and then from what its commits changed. These tests cover that decision path by path; the
# plan's Lane: line through next-step.sh (the short red run, acceptance with no demo, the move
# to the full lane when the diff stops being short, and never the reverse); the standing order,
# which covers a short gate its brief did not list; the red scripts; the ship; and the checks.
#
# Usage: sh tests/short-lane.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"

echo "== the short lane, running with: $SHELL_UNDER_TEST"

CONFIG='{
  "version": 1,
  "owner": {"name": "Ada"},
  "standing": {"spend_usd": 5},
  "red": {"test_paths": ["tests/**"], "lanes": [{"name": "product", "focus": "what a reader of the product sees"}, {"name": "tools", "focus": "the check tooling", "paths": ["tools/**"]}]},
  "generated": [{"path": "gen/**", "regenerate": "make gen"}],
  "short_lane": {
    "full": [
      {"paths": ["src/kernel/**", "src/boot.py"]},
      {"paths": ["migrations/**", "src/*/store.py"], "when": "existing"}
    ],
    "allow": [
      {"class": "declarations", "paths": ["sources/**"]},
      {"class": "adapter", "paths": ["src/adapters/**"], "when": "new"},
      {"class": "tables", "paths": ["migrations/**"], "when": "new"},
      {"class": "tests", "paths": ["tests/**"], "when": "new"}
    ],
    "red_lane": "product"
  }
}'
# project DIR [CONFIG]: a project with a kernel, a start-up file, an adapter, a noun with a store
# and its operations, a migration, a declaration, a generated file and a test, all committed, and
# one written-out gate.
project() {
  mkdir -p "$1/.claude" "$1/docs/decisions/sources" "$1/docs/tech" "$1/src/kernel" "$1/src/adapters" "$1/src/parcel" "$1/migrations" "$1/sources" "$1/gen" "$1/tests" "$1/tools"
  (cd "$1" && git init -q)
  printf '%s\n' "${2:-$CONFIG}" > "$1/.claude/serial-build.json"
  for f in design glossary tech/architecture; do printf '# %s\n\nPlain prose.\n' "${f##*/}" > "$1/docs/$f.md"; done
  printf '# Done\n' > "$1/docs/done.md"; printf '# Open questions\n' > "$1/docs/open.md"
  { printf '# Roadmap\n\n## Stage: one\n\nGoal: a second source is read.\n\n### add-source\n\n'
    printf 'Builds: a second source, declared and read by its own adapter.\n\nDemo: none (short lane)\n\nDepends on: none.\n\nDecided: nothing yet.\n\nDecide by proof: nothing.\n\nOpen: none.\n\nQA: the test suite.\n\nTried to break:\n- a source with no rows\n\nAcceptance: Ada can say the second source is read.\n'
  } > "$1/docs/roadmap.md"
  for f in src/kernel/core.py src/boot.py src/adapters/old.py src/parcel/store.py src/parcel/ops.py migrations/001.sql sources/a.yaml gen/out.txt tools/check.py; do echo "one" > "$1/$f"; done
  printf 'exit 0\n' > "$1/tests/check.sh"
  echo "# Source: red-breaker output, verbatim" > "$1/docs/decisions/sources/red-add-source-2026-10-02.md"
  # An order brief that leaves the gate's demo to the owner: it lists no gate for acceptance on its proofs.
  printf '# Order brief: build until add-source\n\nRecommendation: all of it.\n\n## add-source\n\nFinished output. Product: a second source.\n**Demo by:** owner\nForks: none\n' > "$1/docs/decisions/sources/order-add-source.md"
  commit "$1" scope
}
# plan LANE DEMO_BY [TOUCHES...]: a plan for add-source, every task but the red one ticked.
plan() {
  _l=$1 _d=$2; shift 2
  printf '# add-source\n\nAcceptance: Ada runs it and can say the second source is read.\n\nDemo by: %s\n\n' "$_d"
  if [ $# -gt 0 ]; then printf 'Touches:\n'; for _t in "$@"; do printf -- '- %s\n' "$_t"; done; echo; fi
  [ -z "$_l" ] || printf 'Lane: %s\n\n' "$_l"
  cat <<'EOF'
- [x] Declare the source.
- [x] Write its adapter.
- [ ] Run /serial-build:red on this gate, from a fresh session and never the builder's; its fixer
      fixes every red finding it reproduces.

Proof (the commands done will re-run):

    sh tests/check.sh

Tried to break (the red lane attempts at least these):
- a source with no rows

Blocking open questions: none
EOF
}
# red_run KIND: a red record of one clean run; KIND is "" or " Short run." or the like.
red_run() {
  printf '\n## Red\n\nRed run: 2026-10-02, 1 attempts, 0 findings. Source: `red-add-source-2026-10-02`.%s\n\nAttempts that found nothing:\n- a source with no rows: refused, naming the source\n' "$1"
}
# built DIR: the gate's work, as the short lane allows it: a declaration, a new adapter, a new
# migration, a new test; and a doc and a generated file, which do not count.
built() {
  echo two > "$1/sources/b.yaml"; echo more >> "$1/sources/a.yaml"; echo new > "$1/src/adapters/second.py"
  echo new > "$1/migrations/002.sql"; printf 'exit 0\n' > "$1/tests/test_second.sh"
  echo more >> "$1/docs/design.md"; echo two > "$1/gen/out.txt"
  commit "$1" "the gate's work"
}
field() { printf '%s\n' "$out" | sed -n "s/^$1: //p" | head -n 1; }
line_of() { printf '%s\n' "$out" | awk -F '\t' -v p="$1" '$4 == p { print $1 "|" $2 "|" $3 }'; }
clean() { [ -z "$(git -C "$1" status --porcelain)" ]; }

echo "-- short-lane.sh --plan: the lane, from the files a plan says the gate touches"
sl="$WORK/sl"; project "$sl"
verdict() { plan "short (to be decided)" "agent (short lane)" "$@" > "$WORK/p.md"; script "$sl" short-lane.sh --plan "$WORK/p.md"; }
verdict "new sources/b.yaml" "edit sources/a.yaml" "new src/adapters/second.py" "new migrations/002.sql" "new tests/test_second.sh" "edit docs/design.md" "edit gen/out.txt"
expect "a gate that only adds declarations, a new adapter, a new migration and new tests is short" 0 "lane: short"
check "each file is printed with the kind of addition it is allowed as, and whether it is new" '[ "$(line_of sources/b.yaml)" = "short|declarations|A" ] && [ "$(line_of sources/a.yaml)" = "short|declarations|M" ] && [ "$(line_of src/adapters/second.py)" = "short|adapter|A" ] && [ "$(line_of migrations/002.sql)" = "short|tables|A" ] && [ "$(line_of tests/test_second.sh)" = "short|tests|A" ]' "$out"
check "docs and generated files are passed over, counting neither way" '[ "$(line_of docs/design.md)" = "ignored|docs|M" ] && [ "$(line_of gen/out.txt)" = "ignored|generated|M" ]' "$out"
check "it names the commit the files were compared with, and says why in one sentence" '[ "$(field base)" = "$(git -C "$sl" rev-parse HEAD)" ] && field why | grep -q "5 file(s), every one allowed: adapter 1, declarations 2, tables 1, tests 1"' "$out"
# Every kind of path that takes the full loop, one at a time, beside files that are allowed.
while IFS='|' read -r touch want why; do
  [ -n "$touch" ] || continue
  verdict "new sources/b.yaml" "$touch"
  if [ "$code" -eq 3 ] && [ "$(field lane)" = full ] && printf '%s' "$(line_of "${touch#* }")" | grep -q "^full|.*$want" && [ "$(line_of sources/b.yaml)" = "short|declarations|A" ]; then
    ok "full: $why ($touch)"
  else no "full: $why ($touch)" "exit $code: $out"; fi
done <<'EOF'
edit src/kernel/core.py|it fits short_lane.full\[0\] (src/kernel/\*\*, \.\.\.)|an edit to the kernel
new src/kernel/extra.py|it fits short_lane.full\[0\]|a new file in the kernel, which is full whether new or not
edit src/boot.py|it fits short_lane.full\[0\]|an edit to the start-up file
edit migrations/001.sql|it is already there, and fits short_lane.full\[1\] (migrations/\*\*, \.\.\.)|an edit to an existing migration
edit src/parcel/store.py|it is already there, and fits short_lane.full\[1\]|an edit to an existing noun's store
edit src/adapters/old.py|only a new file is allowed as adapter, and this one is already there|an edit to an existing adapter, where only a new one is allowed
edit tests/check.sh|only a new file is allowed as tests, and this one is already there|an edit to an existing test
edit src/parcel/ops.py|no short_lane.allow entry covers it|an edit nothing allows
new src/parcel/extra.py|no short_lane.allow entry covers it|a new file nothing allows
new src/other/store.py|no short_lane.allow entry covers it|a new store, which no entry allows
new src/adapters/old.py|only a new file is allowed as adapter, and this one is already there|a file the plan calls new that is already there
edit tools/check.py|no short_lane.allow entry covers it|check tooling
EOF
check "(the reason names the first file that takes the full loop)" 'field why | grep -q "^tools/check.py takes the full loop: no short_lane.allow entry covers it$"' "$out"
verdict "edit src/kernel/core.py" "edit src/boot.py" "new sources/b.yaml"
check "several such files are counted in the reason" '[ "$code" = 3 ] && field why | grep -q "^src/kernel/core.py takes the full loop: .* (and 1 more)$"' "$out"
verdict "edit docs/design.md" "edit gen/out.txt"
expect "a gate that touches only docs and generated files gives the short lane nothing to decide on: full" 3 "no file outside docs/ and the generated files is touched"
plan "short (claimed)" "agent (short lane)" > "$WORK/p.md"; script "$sl" short-lane.sh --plan "$WORK/p.md"
expect "a plan with no Touches list is full" 3 'the plan has no "Touches:" list'
verdict "change sources/b.yaml"
expect "a line of the list that is neither new nor edit is refused, not guessed" 1 'neither "- new <path>" nor "- edit <path>"'
verdict "new sources/*.yaml"
expect "a pattern in the list is refused: each file is named" 1 "names a pattern, not a file"
script "$sl" short-lane.sh --plan "$WORK/no-such-plan.md"
expect "a plan that is not there is an error" 1 "no plan at"
script "$sl" short-lane.sh
expect "it says how it is called" 1 "usage: short-lane.sh --plan <plan file> | --diff [<base commit>]"
printf '# add-source\n\n**Touches:**\n- new `sources/b.yaml`\n  (the second source)\n* edit `sources/a.yaml`\n\nAcceptance: x\n' > "$WORK/p.md"; script "$sl" short-lane.sh --plan "$WORK/p.md"
check "the list is read loosely: a bold label, backticks, a wrapped line, either bullet" '[ "$code" = 0 ] && [ "$(line_of sources/b.yaml)" = "short|declarations|A" ] && [ "$(line_of sources/a.yaml)" = "short|declarations|M" ]' "$out"
printf '# add-source\n\nAcceptance: x\n\n## Demo brief\n\nTouches:\n- new sources/b.yaml\n' > "$WORK/p.md"; script "$sl" short-lane.sh --plan "$WORK/p.md"
expect "only the plan's top block counts: a list further down is not the plan's" 3 'the plan has no "Touches:" list'
nc="$WORK/nc"; project "$nc" '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}'
plan "short (claimed)" "agent (short lane)" "new sources/b.yaml" > "$WORK/p.md"; script "$nc" short-lane.sh --plan "$WORK/p.md"
expect "a project whose config draws no short lane has none: every gate is full" 3 "draws no short lane (no short_lane.allow entry)"

echo "-- short-lane.sh --diff: the lane, from what the gate's commits changed"
script "$sl" short-lane.sh --diff
expect "with no gate in flight and no base named, there is nothing to compare" 1 "no gate is in flight"
plan "short (5 files, every one allowed)" "agent (short lane)" "new sources/b.yaml" > "$sl/docs/plan.md"; commit "$sl" "Plan: add-source"
planned=$(git -C "$sl" rev-parse HEAD)
built "$sl"
script "$sl" short-lane.sh --diff
expect "the diff since the plan was committed is short" 0 "lane: short"
check "it is compared with the commit that added the plan, file by file" '[ "$(field base)" = "$planned" ] && [ "$(line_of src/adapters/second.py)" = "short|adapter|A" ] && [ "$(line_of sources/a.yaml)" = "short|declarations|M" ] && [ "$(line_of docs/design.md)" = "ignored|docs|M" ] && [ "$(line_of gen/out.txt)" = "ignored|generated|M" ]' "$out"
echo more >> "$sl/src/adapters/second.py"; commit "$sl" "more of the new adapter"
script "$sl" short-lane.sh --diff
expect "a later commit to a file the gate itself added keeps it new, so still short" 0 "lane: short"
echo more >> "$sl/src/kernel/core.py"; commit "$sl" "a fix in the kernel"
script "$sl" short-lane.sh --diff
expect "one commit that edits the kernel makes it full" 3 "why: src/kernel/core.py takes the full loop: it fits short_lane.full[0]"
script "$sl" short-lane.sh --diff HEAD~1
expect "a named base is compared instead" 3 "base: $(git -C "$sl" rev-parse HEAD~1)"
script "$sl" short-lane.sh --diff no-such-commit
expect "a base that is no commit is an error" 1 "no commit named no-such-commit"
git -C "$sl" reset -q --hard HEAD~1
git -C "$sl" rm -q sources/a.yaml; commit "$sl" "a declaration removed"
script "$sl" short-lane.sh --diff
check "a deletion is full, whatever was deleted" '[ "$code" = 3 ] && [ "$(line_of sources/a.yaml)" = "full|it is deleted, which the short lane never covers|D" ]' "$out"
git -C "$sl" reset -q --hard HEAD~1
git -C "$sl" mv src/adapters/second.py src/adapters/renamed.py; commit "$sl" "the new adapter renamed"
script "$sl" short-lane.sh --diff
expect "a file the gate added and then renamed is still one new file" 0 "lane: short"
git -C "$sl" reset -q --hard HEAD~1
git -C "$sl" mv src/adapters/old.py src/adapters/older.py; commit "$sl" "an existing adapter renamed"
script "$sl" short-lane.sh --diff
check "renaming an existing file is a deletion and an addition: full" '[ "$code" = 3 ] && [ "$(line_of src/adapters/old.py)" = "full|it is deleted, which the short lane never covers|D" ] && [ "$(line_of src/adapters/older.py)" = "short|adapter|A" ]' "$out"
git -C "$sl" reset -q --hard HEAD~1
echo undone >> "$sl/src/kernel/core.py"; commit "$sl" "a change to the kernel"; git -C "$sl" revert --no-edit HEAD >/dev/null 2>&1
script "$sl" short-lane.sh --diff
expect "a file changed and changed back counts for nothing" 0 "lane: short"
git -C "$sl" reset -q --hard HEAD~2
# What a merge brings in from another branch is another gate's work, not this one's.
git -C "$sl" checkout -q -b other "$planned"
echo theirs >> "$sl/src/kernel/core.py"; echo theirs >> "$sl/tools/check.py"; echo theirs > "$sl/src/parcel/shared.py"; commit "$sl" "another gate's work, in the kernel and the tooling"
git -C "$sl" checkout -q -
git -C "$sl" merge -q --no-edit other
script "$sl" short-lane.sh --diff
check "files that differ only through a merge from another branch are not the gate's, and are said so" '[ "$code" = 0 ] && [ "$(field merged | cut -d " " -f 1)" = 3 ] && [ -z "$(line_of src/kernel/core.py)" ] && [ "$(line_of src/adapters/second.py)" = "short|adapter|A" ]' "$out"
echo ours >> "$sl/src/parcel/shared.py"; commit "$sl" "the gate edits a file the merge brought"
script "$sl" short-lane.sh --diff
check "a file the gate's own commit then edits counts, as the existing file it is to this branch" '[ "$code" = 3 ] && line_of src/parcel/shared.py | grep -q "^full|no short_lane.allow entry covers it|"' "$out"
git -C "$sl" reset -q --hard HEAD~1
git -C "$sl" checkout -q other; echo theirs-again >> "$sl/src/boot.py"; commit "$sl" "another gate, in the start-up file"; git -C "$sl" checkout -q -
echo ours >> "$sl/src/boot.py"; commit "$sl" "the gate, in the start-up file too"
git -C "$sl" reset -q --hard HEAD~1; echo two > "$sl/sources/c.yaml"; commit "$sl" "one more declaration"
(cd "$sl" && git merge -q --no-edit other >/dev/null 2>&1; echo settled >> src/boot.py; git add -A; git commit -qm "Merge other, settling the start-up file by hand") >/dev/null 2>&1
script "$sl" short-lane.sh --diff
check "a file a merge commit itself changed, against both sides, is the gate's" '[ "$code" = 3 ] && line_of src/boot.py | grep -q "^full|"' "$out"

# A project in a subfolder of its repository: paths are the project's own, and what another
# project of the repository changed is not this gate's.
mono="$WORK/mono"; mkdir -p "$mono"; project "$mono/pipeline"
rm -rf "$mono/pipeline/.git"; (cd "$mono" && git init -q); mkdir -p "$mono/shop"; echo one > "$mono/shop/app.py"; commit "$mono" scope
plan "short (x)" "agent (short lane)" "new sources/b.yaml" > "$mono/pipeline/docs/plan.md"; commit "$mono" "Plan: add-source"
echo two > "$mono/pipeline/sources/b.yaml"; echo two >> "$mono/shop/app.py"; commit "$mono" "the gate, and another project's work"
script "$mono/pipeline" short-lane.sh --diff
check "in a project that is a subfolder of its repository, only its own files are read, by its own paths" '[ "$code" = 0 ] && [ "$(line_of sources/b.yaml)" = "short|declarations|A" ] && ! printf "%s" "$out" | grep -q shop' "$out"
echo more >> "$mono/pipeline/src/boot.py"; commit "$mono" "the start-up file"
script "$mono/pipeline" short-lane.sh --diff
expect "and an existing file there is seen as existing" 3 "why: src/boot.py takes the full loop: "

echo "-- next-step.sh: a short gate gets one red run and no demo"
ns="$WORK/ns"; project "$ns"
plan "short (5 files, every one allowed)" "agent (short lane)" "new sources/b.yaml" "edit sources/a.yaml" "new src/adapters/second.py" "new migrations/002.sql" "new tests/test_second.sh" > "$ns/docs/plan.md"
script "$ns" check-canon.sh
expect "(the fixture passes the canon check: a short gate's roadmap Demo is \"none (short lane)\", its plan lists what it touches)" 0 "PASS  every roadmap gate has"
commit "$ns" "Plan: add-source"; built "$ns"
step() { script "$ns" next-step.sh "$@"; }
step
check "built and committed, its diff still short: the red lane is the short run" '[ "$code" = 0 ] && [ "$(field step)" = red ] && [ "$(field run)" = "/serial-build:red --short" ] && field why | grep -q "its plan puts it in the short lane, and its diff is still short"' "$out"
check "(nothing was written: the plan is as approved)" 'clean "$ns" && grep -qx "Lane: short (5 files, every one allowed)" "$ns/docs/plan.md"'
script "$ns" red-brief.sh --short --no-clone --out "$WORK/rb"
expect "red-brief.sh --short writes one brief" 0 "wrote $WORK/rb/brief.md"
check "which says it is the gate's one run, lists what the gate added with what each is allowed as, and keeps the plan's list as the minimum" 'grep -q "^# Red brief: add-source, short run$" "$WORK/rb/brief.md" && grep -q "^## A short-lane run: what the gate added$" "$WORK/rb/brief.md" && grep -qx -- "- \`src/adapters/second.py\` (adapter, new)" "$WORK/rb/brief.md" && grep -qx -- "- \`sources/a.yaml\` (declarations, changed)" "$WORK/rb/brief.md" && ! grep -q "docs/design.md\` (" "$WORK/rb/brief.md" && grep -qx -- "- a source with no rows" "$WORK/rb/brief.md" && grep -q "no demo" "$WORK/rb/brief.md"' "$(sed -n 1,60p "$WORK/rb/brief.md" | cut -c 1-200)"
check "and gives the breaker the slice of the lane the project names for it" 'grep -q "^Your slice of the product, as the project words it: what a reader of the product sees\.$" "$WORK/rb/brief.md"'
script "$ns" red-brief.sh --short --lane product --no-clone --out "$WORK/rb2"
expect "the short run is one breaker: it takes no --lane" 1 "--short is one run by one breaker"
step mark-brief
expect "a short gate has no demo brief to mark" 1 "puts the gate in the short lane, so there is no demo brief"
script "$ns" ship-gate.sh add-source --accepted "Lane: short, in the plan the owner approved: the gate is accepted on its proofs."
expect "it does not ship before the red lane has run" 1 "does not ship while the red lane"
red_run " Short run." >> "$ns/docs/plan.md"; commit "$ns" "Red: add-source, 0 findings"
script "$ns" red-status.sh
expect "the short run is a red run like any other while the gate is in the short lane" 0 "add-source"
step
check "red clear: the gate is accepted on its proofs, with no demo brief and no demo" '[ "$code" = 0 ] && [ "$(field step)" = accept ] && [ "$(field owner)" = no ] && [ "$(field run)" = "/serial-build:handoff --by-proof" ] && field why | grep -q "the plan puts the gate in the short lane, which has no demo"' "$out"
acc=$(field accepted)
check "the accepting words say the lane, that the script still reads the diff as short, and that no demo was run" 'printf "%s" "$acc" | grep -q "^Lane: short, in the plan the owner approved: the gate is accepted on its proofs: .*No demo was run, and the owner did not run it\. The plan puts the gate in the short lane, and short-lane.sh reads its diff as short at [0-9a-f]*\.$"' "$acc"
cp -R "$ns" "$WORK/ns-clear"
script "$ns" ship-gate.sh add-source --accepted "Lane: short, in the plan the owner approved: the gate is accepted on its proofs."
expect "words that open Lane: short ship nothing unless they are next-step.sh's own" 1 "next-step.sh does not say so with them"
script "$ns" ship-gate.sh add-source --accepted "$acc"
expect "with them, it ships" 0 "add-source moved to docs/done.md"
check "the done entry says the lane and what the script read, and who accepted it" 'grep -q "^Lane: short (5 file(s), every one allowed: adapter 1, declarations 2, tables 1, tests 1)$" "$ns/docs/done.md" && grep -qx "Accepted by: Ada, through the approved plan.s Lane: short" "$ns/docs/done.md" && grep -q "^Accepted: \"Lane: short, in the plan the owner approved" "$ns/docs/done.md"' "$(cat "$ns/docs/done.md")"
commit "$ns" "Handoff: add-source"
script "$ns" check-canon.sh
expect "and the ledger passes the canon check with it" 0 "PASS  every done entry is as ship-gate.sh wrote it"
script "$ns" gate-items.sh
check "(gate-items.sh reads the entry as any shipped gate)" '[ "$code" = 0 ] && printf "%s\n" "$out" | grep "\"key\":\"gate:add-source\"" | grep -q "\"state\":\"shipped\""' "$out"

echo "-- a gate whose diff stops being short moves to the full lane, and never back"
# Before the red lane: the builder edited the kernel.
pb="$WORK/pb"; project "$pb"
plan "short (5 files, every one allowed)" "agent (short lane)" "new sources/b.yaml" > "$pb/docs/plan.md"; commit "$pb" "Plan: add-source"; built "$pb"
echo more >> "$pb/src/kernel/core.py"; commit "$pb" "and a change to the kernel"
at=$(git -C "$pb" rev-parse --short HEAD)
script "$pb" next-step.sh
check "next-step.sh writes the move into the plan and commits it alone" 'grep -qx "Lane: full (promoted at $at: src/kernel/core.py takes the full loop: it fits short_lane.full\[0\] (src/kernel/\*\*, \.\.\.))" "$pb/docs/plan.md" && [ "$(git -C "$pb" log -1 --format=%s)" = "serial-build: lane promoted" ] && [ "$(git -C "$pb" show --name-only --format= HEAD)" = docs/plan.md ] && clean "$pb"' "$(grep "^Lane" "$pb/docs/plan.md"; git -C "$pb" log -3 --format=%s)"
check "and the step is the full red lane, saying why" '[ "$(field step)" = red ] && [ "$(field run)" = "/serial-build:red" ] && field why | grep -q "the gate left the short lane at $at: src/kernel/core.py takes the full loop"' "$out"
script "$pb" red-brief.sh --short --no-clone --out "$WORK/rb3"
expect "the short brief is refused for it" 1 "does not put add-source in it"
was=$(git -C "$pb" rev-parse HEAD)
script "$pb" next-step.sh
check "asking again changes nothing more" '[ "$(git -C "$pb" rev-parse HEAD)" = "$was" ] && [ "$(field run)" = "/serial-build:red" ]' "$out"
red_run "" >> "$pb/docs/plan.md"; commit "$pb" "Red: add-source, 0 findings"
script "$pb" next-step.sh
check "once the full red lane is clear, it gets the demo its plan left out: Demo by: agent (short lane) no longer holds" '[ "$(field step)" = demo-brief ] && field why | grep -q "the gate left the short lane"' "$out"
# After the short run: the fixer's commit touched the kernel.
pa="$WORK/pa"; cp -R "$WORK/ns-clear" "$pa"
echo fixed >> "$pa/src/kernel/core.py"; commit "$pa" "Fix: the red finding, in the kernel"
script "$pa" next-step.sh
check "a fix that touches the kernel after the short run moves the gate too" 'grep -q "^Lane: full (promoted at " "$pa/docs/plan.md" && [ "$(field step)" = red ] && [ "$(field run)" = "/serial-build:red" ]' "$out"
script "$pa" red-status.sh
expect "and the short run no longer stands for the red lane" 1 "the last red run was a short-lane run, on only the files the gate added"
script "$pa" ship-gate.sh add-source --accepted "$acc"
expect "so the words that would have shipped it no longer do" 1 "does not ship while the red lane"
# The ship reads the diff itself: it does not rest on next-step.sh having been asked first.
ps="$WORK/ps"; cp -R "$WORK/ns-clear" "$ps"
echo fixed >> "$ps/src/kernel/core.py"; commit "$ps" "Fix: the red finding, in the kernel"
script "$ps" ship-gate.sh add-source --accepted "$acc"
check "a ship asked for straight after such a fix is refused, and the gate moved, by the ship's own check" '[ "$code" = 1 ] && grep -q "^Lane: full (promoted at " "$ps/docs/plan.md" && ! grep -q "^## add-source" "$ps/docs/done.md"' "$out"
red_run "" | sed 1,2d | sed 's/2026-10-02,/2026-10-03,/' >> "$pa/docs/plan.md"; commit "$pa" "Red: add-source, the full lane"
script "$pa" red-status.sh
expect "a run of the full lane after it clears the record" 0 "add-source"
script "$pa" next-step.sh
expect "and the owner's demo follows" 0 "step: demo-brief"
# Never the reverse.
nr="$WORK/nr"; project "$nr"
plan "full (the owner wants to see it)" "owner (first of its kind)" "new sources/b.yaml" > "$nr/docs/plan.md"; commit "$nr" "Plan: add-source"; built "$nr"
script "$nr" next-step.sh
check "a plan that says full stays full though its diff is short" '[ "$(field run)" = "/serial-build:red" ] && grep -qx "Lane: full (the owner wants to see it)" "$nr/docs/plan.md" && clean "$nr"' "$out"
plan "" "owner (first of its kind)" "new sources/b.yaml" > "$nr/docs/plan.md"; commit "$nr" "the plan with no Lane line"
script "$nr" next-step.sh
check "and so does a plan with no Lane line" '[ "$(field run)" = "/serial-build:red" ] && ! grep -q "^Lane" "$nr/docs/plan.md"' "$out"
red_run " Short run." >> "$nr/docs/plan.md"; commit "$nr" "a short run filed on a full gate"
script "$nr" red-status.sh
expect "whose red lane a short run does not satisfy" 1 "the gate is no longer in the short lane (its plan has no Lane: line)"
# A plan that says short in a project with no short lane, and one whose Demo by says owner.
np="$WORK/np"; project "$np" '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}'
sed 's/^Demo: none (short lane)$/Demo: run it. Break it: give it nothing./' "$np/docs/roadmap.md" > "$np/r.tmp" && mv "$np/r.tmp" "$np/docs/roadmap.md"
plan "short (claimed)" "agent (short lane)" "new sources/b.yaml" > "$np/docs/plan.md"; commit "$np" "Plan: add-source"; built "$np"
script "$np" next-step.sh
check "where the config draws no short lane, a plan that claims it is moved to the full lane" 'grep -q "^Lane: full (promoted at [0-9a-f]*: this project.s config draws no short lane" "$np/docs/plan.md" && [ "$(field run)" = "/serial-build:red" ]' "$(grep "^Lane" "$np/docs/plan.md")"
ow="$WORK/ow"; project "$ow"
plan "short (5 files, every one allowed)" "owner (they like to look)" "new sources/b.yaml" > "$ow/docs/plan.md"; commit "$ow" "Plan: add-source"; built "$ow"
red_run " Short run." >> "$ow/docs/plan.md"; commit "$ow" "Red: add-source, 0 findings"
script "$ow" next-step.sh
expect "the short lane has no demo whatever the Demo by line says" 0 "step: accept"
# A short gate with no command in its Proof block has nothing to be accepted on.
sed '/^    sh tests\/check.sh$/d' "$ow/docs/plan.md" | sed 's/^Proof (the commands done will re-run):$/Manual: Ada looks at it./' > "$ow/p.tmp" && mv "$ow/p.tmp" "$ow/docs/plan.md"; commit "$ow" "the proof made manual"
script "$ow" next-step.sh
check "with no command in its Proof block, nothing could accept it: the owner is asked" '[ "$code" = 2 ] && [ "$(field step)" = proof-missing ] && field why | grep -q "short lane, which has no demo"' "$out"
script "$ow" check-canon.sh
expect "and the canon check says the same of such a plan" 1 "says Lane: short, and its Proof block holds no command"

echo "-- the owner's standing order covers a short gate its brief did not list"
so="$WORK/so"; cp -R "$WORK/ns-clear" "$so"
order() { (cd "$1" && SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --until add-source --said "build until add-source" --brief docs/decisions/sources/order-add-source.md --budget 5 --max-steps 0) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); }
printf '#!/bin/sh\nexit 0\n' > "$WORK/fakeclaude"; chmod +x "$WORK/fakeclaude"
order "$so"
check "(an order is recorded whose brief leaves no gate without a demo)" 'printf "%s" "$out" | grep -q "standing order recorded: build until add-source" && printf "%s" "$out" | grep -q "accepted on their proofs): none"' "$out"
script "$so" next-step.sh
check "the short gate is accepted under the order all the same" '[ "$(field step)" = accept ] && field why | grep -q "standing order to build until add-source covers it"' "$out"
oacc=$(field accepted)
check "in words that name the order and say the short lane is what covers it" 'printf "%s" "$oacc" | grep -q "^Standing order of [0-9-]* (build until add-source): the plan the owner.s order approved puts the gate in the short lane, which the order covers without the brief listing the gate, so the gate is accepted on its proofs"' "$oacc"
script "$so" ship-gate.sh add-source --accepted "$oacc"
expect "and ships on them" 0 "add-source moved to docs/done.md"
check "its entry carries the lane and the order" 'grep -q "^Lane: short (" "$so/docs/done.md" && grep -qx "Accepted by: Ada, through a standing order" "$so/docs/done.md"' "$(cat "$so/docs/done.md")"
# A full-lane gate the brief did not list is not covered: nothing about the order changed for it.
sf="$WORK/sf"; cp -R "$WORK/ns-clear" "$sf"
sed 's/^Lane: short .*$/Lane: full (the owner wants it attacked in full)/; s/^Demo by: .*$/Demo by: agent (exact output)/; s/ Short run\.//' "$sf/docs/plan.md" > "$sf/p.tmp" && mv "$sf/p.tmp" "$sf/docs/plan.md"
commit "$sf" "the same gate, in the full lane"
order "$sf"
script "$sf" next-step.sh
check "a full-lane Demo by: agent gate the brief did not list is accepted by its plan, not by the order" '[ "$(field step)" = accept ] && field accepted | grep -q "^Demo by: agent, in the plan the owner approved"' "$out"
# A drafted plan under the order.
dr="$WORK/dr"; project "$dr"
order "$dr"
draft() { { plan "$@"; printf '\nNew open questions (written to docs/open.md on approval):\n- none\n'; } > "$WORK/draft.md"; script "$dr" plan-draft.sh start add-source; script "$dr" plan-draft.sh save add-source "$WORK/draft.md"; }
draft "short (1 file(s), every one allowed: declarations 1)" "agent (short lane)" "new sources/b.yaml"
expect "(a short draft is saved)" 0
script "$dr" next-step.sh
check "a reviewed draft the script reads as short is approved under the order, though the brief did not list it for no demo" '[ "$(field step)" = approve ] && [ "$(field owner)" = no ] && field why | grep -q "puts the gate in the short lane, as short-lane.sh reads its files"' "$out"
script "$dr" plan-draft.sh drop add-source
draft "short (1 file(s), every one allowed: declarations 1)" "agent (short lane)" "new sources/b.yaml" "edit src/kernel/core.py"
script "$dr" next-step.sh
check "a draft that says short while the script reads its files as full goes to the owner" '[ "$code" = 2 ] && [ "$(field step)" = gate ] && field why | grep -q "short-lane.sh does not read the files it lists as short"' "$out"
script "$dr" plan-draft.sh drop add-source

echo "-- red-file.sh --short: the run line says which kind of run it was"
rf="$WORK/rf"; project "$rf"
plan "short (5 files, every one allowed)" "agent (short lane)" "new sources/b.yaml" > "$rf/docs/plan.md"; commit "$rf" "Plan: add-source"; built "$rf"
script "$rf" red-guard.sh snapshot
script "$rf" red-brief.sh --short --out "$WORK/rb4"
expect "(the short brief cuts the breaker's clone as any brief does)" 0 "the agent works in"
printf '## Findings\n- none\n\n## Attempts that found nothing\n- [T1] a source with no rows: refused, naming the source.\n\n## Files written\n- none\n' > "$WORK/agent.md"
script "$rf" red-file.sh --output "$WORK/agent.md" --short
expect "the run is filed as a short run" 0 "0 findings. Source: \`red-add-source-$(date +%Y-%m-%d)\`. Short run. Cut from"
script "$rf" red-status.sh --record
expect "(and the record is well formed)" 0 "well formed"
rg="$WORK/rg"; project "$rg"
plan "full (the kernel changes)" "owner (x)" "edit src/kernel/core.py" > "$rg/docs/plan.md"; commit "$rg" "Plan: add-source"; built "$rg"
script "$rg" red-guard.sh snapshot
script "$rg" red-file.sh --output "$WORK/agent.md" --short
expect "a run cannot be filed as short for a gate that is not in the short lane" 1 "does not put add-source in it (Lane: full (the kernel changes))"

echo "-- the driver: the Lane line is the owner's, and only the scripted move is not held"
# plan_hard is the driver's own function for what a session changed in a plan's top block that
# only the owner decides; it is run here as advance.sh defines it, with lib.sh loaded.
sed -n '/^plan_hard() {$/,/^}$/p' "$S/advance.sh" > "$WORK/plan_hard.sh"
hard() { (cd "$sl" && SB_PLUGIN="$P" HARD="$WORK/plan_hard.sh" "$SHELL_UNDER_TEST" -c '. "$SB_PLUGIN/scripts/lib.sh"; . "$HARD"; plan_hard "$1" "$2"' sh "$1" "$2") 2>&1; }
check "(the driver's plan_hard was found to run)" 'grep -q "^plan_hard() {$" "$WORK/plan_hard.sh"'
b=$(plan "full (the kernel changes)" "owner (x)" "edit src/kernel/core.py")
check "a session that writes a plan into the short lane changed what only the owner decides" '[ "$(hard "$b" "$(plan "short (it is small really)" "owner (x)" "edit src/kernel/core.py")")" = "the Lane line" ]' "$(hard "$b" "$(plan "short (it is small really)" "owner (x)" "edit src/kernel/core.py")")"
b=$(plan "short (5 files)" "agent (short lane)" "new sources/b.yaml")
check "so did one that rewrote the line by hand, or removed it" '[ "$(hard "$b" "$(plan "full (I say so)" "agent (short lane)" "new sources/b.yaml")")" = "the Lane line" ] && [ "$(hard "$b" "$(plan "" "agent (short lane)" "new sources/b.yaml")")" = "the Lane line" ]'
check "the move next-step.sh writes is not held: it only asks for more" '[ -z "$(hard "$b" "$(plan "full (promoted at 1a2b3c4: src/kernel/core.py: src/kernel/**, which takes the full loop)" "agent (short lane)" "new sources/b.yaml")")" ]' "$(hard "$b" "$(plan "full (promoted at 1a2b3c4: src/kernel/core.py: x)" "agent (short lane)" "new sources/b.yaml")")"
check "and an unchanged line is no change" '[ -z "$(hard "$b" "$b")" ]'

echo "-- the checks"
cc="$WORK/cc"; project "$cc" '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}'
script "$cc" check-canon.sh
expect "a gate may be written with no demo only where the project has drawn a short lane" 1 'its Demo has no "Break it:" step'
cs="$WORK/cs"; project "$cs"
script "$cs" check-canon.sh
expect "where it has, Demo: none (short lane) needs no break step" 0 "PASS  every roadmap gate has"
plan "short (claimed)" "agent (short lane)" > "$cs/docs/plan.md"
script "$cs" check-canon.sh
expect "a plan that says Lane: short lists the files the lane was decided on" 1 'says Lane: short and has no "Touches:" list'
script "$cs" check-config.sh
expect "check-config says what the short lane is" 0 'short lane: a gate that only adds or changes what 4 "allow" entries cover, and nothing 2 "full" entries cover, gets one red run (the lane product) and no demo'
cfg() { printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"short_lane":%s}\n' "$1" > "$cs/.claude/serial-build.json"; script "$cs" check-config.sh; }
cfg '{"full":[{"paths":["src/kernel/**"]}]}'
expect "a short lane that allows nothing is an error" 1 '"short_lane" has no "allow" list'
cfg '{"allow":[{"class":"adapter","paths":["src/adapters/**"],"when":"fresh"}]}'
expect "an entry's when is new or existing" 1 'has "when": "fresh"'
cfg '{"allow":[{"class":"adapter"}]}'
expect "an entry names its paths" 1 'short_lane.allow[0] has no "paths"'
cfg '{"allow":[{"paths":["sources/**"],"only":"new"}]}'
expect "an entry's unknown key is named, not ignored" 1 'short_lane.allow[0] has an unknown key "only"'
cfg '{"allow":[{"paths":["sources/**"]}],"red_lane":"product"}'
expect "the red lane it names is one the project has" 1 '"short_lane.red_lane" names "product", which is no lane under "red.lanes"'
cfg '{"allow":[{"paths":["sources/**"]}]}'
expect "the smallest short lane is one allow entry" 0 'short lane: a gate that only adds or changes what 1 "allow" entry cover'

echo "-- the files layout: the same lane, with the plan in a file of its own"
fl="$WORK/fl"; project "$fl"
script "$fl" gate-items.sh --install .; script "$fl" release-check.sh --install .; commit "$fl" "the scripts' copies" >/dev/null 2>&1
script "$fl" ledger-migrate.sh
expect "(the project moves to one file per gate)" 0 "in one commit"
mkdir -p "$fl/docs/plan"
plan "short (5 files, every one allowed)" "agent (short lane)" "new sources/b.yaml" > "$fl/docs/plan/add-source.md"
script "$fl" check-canon.sh
expect "(and passes the canon check with a short plan, its gate's file saying Demo: none (short lane))" 0 "PASS  every roadmap gate has"
commit "$fl" "Plan: add-source"; built "$fl"
script "$fl" next-step.sh
check "the short red run is named for it" '[ "$(field run)" = "/serial-build:red --short" ]' "$out"
red_run " Short run." | sed 1d > "$fl/docs/plan/add-source.red.md"; commit "$fl" "Red: add-source, 0 findings"
script "$fl" next-step.sh
expect "and red clear accepts it" 0 "step: accept"
cp -R "$fl" "$WORK/fl2"
script "$fl" ship-gate.sh add-source --accepted "$(field accepted)"
check "it ships into its own file, which carries the lane" '[ "$code" = 0 ] && grep -q "^Lane: short (" "$fl/docs/done/add-source.md"' "$out"
echo fixed >> "$WORK/fl2/src/boot.py"; commit "$WORK/fl2" "Fix: in the start-up file"
script "$WORK/fl2" next-step.sh
check "a move to the full lane is written into the plan's own file and committed" 'grep -q "^Lane: full (promoted at [0-9a-f]*: src/boot.py takes the full loop: " "$WORK/fl2/docs/plan/add-source.md" && [ "$(git -C "$WORK/fl2" show --name-only --format= HEAD)" = docs/plan/add-source.md ] && [ "$(field run)" = "/serial-build:red" ]' "$out"

finish

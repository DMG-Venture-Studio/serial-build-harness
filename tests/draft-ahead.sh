#!/bin/sh
# Plans pulled forward (draft-ahead.sh): while the current gate builds, the driver drafts the plans
# of several upcoming gates at once, each in its own drafting worktree and background session, as
# many as the measured capacity allows under an optional ceiling, and writes one-line Later gates
# out ahead one at a time when no gate is left to draft. These tests cover the capacity it
# measures (cores, load, the fleet's main.safe_to_start, driver.draft_ahead), which gates it
# takes and in what order (lanes: only gates whose dependencies have shipped), that a draft made
# ahead and stopped unsaved is kept and resumed, never dropped, that a draft made ahead is never
# approved here, that a draft cut before the active gate changed what it names still costs one
# review pass and that a gate whose dependency has not shipped still waits, how a write-out ahead
# comes into the project (or does not), and the driver around it.
#
# Usage: sh tests/draft-ahead.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
unset SB_DRAFT_AHEAD
# No real fleet: each test that wants one names a stand-in.
export SB_FLEET="$WORK/no-fleet"

echo "== drafting ahead, running with: $SHELL_UNDER_TEST"

field() { printf '%s\n' "$out" | sed -n "s/^$1: //p" | head -n 1; }
# da DIR [NAME=VALUE...] ARGS...: draft-ahead.sh from DIR, with 8 cores and a load of 1 unless a
# NAME=VALUE says otherwise; each NAME=VALUE is set for that run alone (an assignment before a
# function call would outlive it in sh and dash).
da() {
  _d=$1; shift; _e=
  while [ $# -gt 0 ]; do case "$1" in [A-Z]*=*) _e="$_e $1"; shift ;; *) break ;; esac; done
  # shellcheck disable=SC2086
  (cd "$_d" && env SB_CLAUDE="$WORK/fakeclaude" SB_AHEAD_CORES=8 SB_AHEAD_LOAD=1.0 $_e "$SHELL_UNDER_TEST" "$S/draft-ahead.sh" "$@") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
}
# settle DIR GATE...: waits for each gate's session started ahead to end.
settle() { _d=$1; shift; for _g in "$@"; do (cd "$_d" && "$SHELL_UNDER_TEST" "$S/draft-ahead.sh" wait "$_g") >/dev/null 2>&1; done; }

# A stand-in for Claude Code: logs the step, the gate and the arguments, then does what that
# session would: a draft saves a plan naming src/app.py; an intake writes the gate out and
# commits it on its own branch; a build ticks the task.
cat > "$WORK/fakeclaude" <<'EOF'
#!/bin/sh
printf '%s|%s|%s|%s\n' "${SB_STEP:-}" "${SB_GATE:-}" "$(pwd -P)" "$*" | sed 's/ --output-format json//' >> "$FAKE_LOG"
echo "${CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS-unset}" >> "$FAKE_LOG.ceiling"
prompt=
while [ $# -gt 0 ]; do [ "$1" = -p ] && prompt=${2:-}; shift; done
[ -z "${FAKE_SLEEP:-}" ] || sleep "$FAKE_SLEEP"
case "$prompt" in
  "/serial-build:gate --draft "*)
    g=$(printf '%s\n' "$prompt" | sed -n '1s/^\/serial-build:gate --draft \([a-z0-9-]*\).*/\1/p')
    [ "$(sed -n 1p docs/plan.md 2>/dev/null)" != "# $g" ] || echo "found-draft|$g|$(sed -n 3p docs/plan.md)" >> "$FAKE_LOG"
    [ "${FAKE_DRAFT:-}" != nosave ] || exit 0
    # partial: the draft is written and kept part way, and the session is stopped before saving.
    if [ "${FAKE_DRAFT:-}" = partial ]; then
      printf '# %s\n\nhalf a draft\n' "$g" > docs/plan.md; sh "$FAKE_S/plan-draft.sh" keep "$g" >/dev/null; exit 0
    fi
    printf '# %s\n\nAcceptance: Ada can say %s works.\n\n- [ ] Change `src/app.py`.\n' "$g" "$g" > "$TMPDIR/draft-$g.md"
    sh "$FAKE_S/plan-draft.sh" save "$g" "$TMPDIR/draft-$g.md" ;;
  "/serial-build:intake "*)
    g=$(printf '%s\n' "$prompt" | sed -n '1s/^.*one-line roadmap gate, \([a-z0-9-]*\),.*/\1/p')
    case "${FAKE_INTAKE:-}" in
      none) exit 0 ;;
      code) echo 'y = 2' > src/other.py; git add -A && git commit -qm "Intake: and some code"; exit 0 ;;
    esac
    awk -v g="$g" 'index($0, "- " g ": ") == 1 { next } /^Later:/ { print "### " g; print ""; print "Builds: written out."; print "" } { print }' docs/roadmap.md > r.t && mv r.t docs/roadmap.md
    git add docs/roadmap.md && git commit -qm "Intake: write out $g" ;;
  *"unticked tasks"*)
    sed 's/^- \[ \] Refuse/- [x] Refuse/' docs/plan.md > p.t && mv p.t docs/plan.md && git add -A && git commit -qm build ;;
esac
exit 0
EOF
chmod +x "$WORK/fakeclaude"
export FAKE_LOG="$WORK/fake.log" FAKE_S="$S"
: > "$FAKE_LOG"

the_plan() {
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
# project DIR [CONFIG]: one gate at a time; first-gate is in flight, three more are written out,
# and two are one line of a Later list.
CFG='{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}'
project() {
  mkdir -p "$1/.claude" "$1/docs/decisions/sources" "$1/src" "$1/tests"
  (cd "$1" && git init -q)
  printf '%s\n' "${2:-$CFG}" > "$1/.claude/serial-build.json"
  printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\n### first-gate\n\nBuilds: a greeting.\n\n### second-gate\n\nBuilds: a farewell.\n\n### third-gate\n\nBuilds: a wave.\n\n### fourth-gate\n\nBuilds: a nod.\n\nLater:\n- fifth-gate: a bow.\n- sixth-gate: a curtsy.\n' > "$1/docs/roadmap.md"
  echo 'x = 1' > "$1/src/app.py"; printf 'exit 0\n' > "$1/tests/check.sh"
  the_plan > "$1/docs/plan.md"
  commit "$1" "Plan: first-gate"
}

echo "-- how many at once: measured, never a flat number"
p="$WORK/p"; project "$p"
da "$p" slots
check "8 cores at a load of 1: a core each, two kept for the driver's step, so 6 at most and 5 idle now" '[ "$(field most)" = "6 (a core each, two kept for the driver'"'"'s own step)" ] && [ "$(field headroom)" = 5 ] && [ "$(field start)" = 5 ] && [ "$(field fleet)" = "not known" ]' "$out"
da "$p" SB_AHEAD_LOAD=7.5 slots
check "the same Mac under a load of 7.5 starts none" '[ "$(field start)" = 0 ]' "$out"
da "$p" SB_AHEAD_CORES=2 SB_AHEAD_LOAD=0 slots
check "a Mac of 2 cores keeps both for the driver, and starts none" '[ "$(field most)" = "0 (a core each, two kept for the driver'"'"'s own step)" ] && [ "$(field start)" = 0 ]' "$out"
da "$p" SB_AHEAD_CORES=32 SB_AHEAD_LOAD=0.5 slots
check "a bigger, idler Mac starts more" '[ "$(field start)" = 29 ]' "$out"
sed 's/^{/{"driver":{"draft_ahead":2},/' "$p/.claude/serial-build.json" > "$WORK/c" && cp "$WORK/c" "$p/.claude/serial-build.json"
da "$p" slots
check "driver.draft_ahead is a ceiling on the measured number" '[ "$(field most)" = "2 (driver.draft_ahead)" ] && [ "$(field start)" = 2 ]' "$out"
da "$p" SB_AHEAD_LOAD=5.5 slots
check "and the load still lowers what starts under it" '[ "$(field start)" = 0 ]' "$out"
da "$p" SB_DRAFT_AHEAD=1 slots
check "SB_DRAFT_AHEAD sets the ceiling for one run" '[ "$(field start)" = 1 ]' "$out"
da "$p" SB_DRAFT_AHEAD=0 slots
check "0 is off: nothing is printed and nothing starts" '[ "$code" = 0 ] && [ -z "$out" ]' "$out"
cp "$WORK/c" "$WORK/c2"; printf '%s\n' "$CFG" > "$p/.claude/serial-build.json"
# The fleet: main.safe_to_start, when the fleet's status gives it.
fleet() { printf '#!/bin/sh\n%s\n' "$1" > "$WORK/fleet"; chmod +x "$WORK/fleet"; }
fleet 'echo "{\"state\":\"ready\",\"main\":{\"safe_to_start\":1}}"'
da "$p" SB_FLEET="$WORK/fleet" SB_AHEAD_FLEET_WAIT=60 slots
check "the fleet's main.safe_to_start caps what starts" '[ "$(field fleet)" = 1 ] && [ "$(field start)" = 1 ]' "$out"
fleet 'echo "{\"main\":{\"safe_to_start\":false}}"'; da "$p" SB_FLEET="$WORK/fleet" SB_AHEAD_FLEET_WAIT=60 slots
check "false starts none" '[ "$(field start)" = 0 ]' "$out"
fleet 'echo "{\"main\":{\"safe_to_start\":true}}"'; da "$p" SB_FLEET="$WORK/fleet" SB_AHEAD_FLEET_WAIT=60 slots
check "true caps nothing" '[ "$(field fleet)" = none ] && [ "$(field start)" = 5 ]' "$out"
fleet 'echo "{\"state\":\"ready\",\"workers\":[]}"'; da "$p" SB_FLEET="$WORK/fleet" slots
check "a status without the field is left out" '[ "$(field fleet)" = "not known" ] && [ "$(field start)" = 5 ]' "$out"
fleet 'echo "error: no cache" >&2; exit 1'; da "$p" SB_FLEET="$WORK/fleet" slots
check "a fleet command that fails is left out, and nothing waits on it" '[ "$code" = 0 ] && [ "$(field fleet)" = "not known" ] && [ "$(field start)" = 5 ]' "$out"
fleet 'sleep 30; echo "{\"main\":{\"safe_to_start\":0}}"'; t0=$(date +%s); da "$p" SB_FLEET="$WORK/fleet" slots; t1=$(date +%s)
check "a fleet that does not answer within 5 seconds is left out" '[ "$(field fleet)" = "not known" ] && [ $((t1 - t0)) -lt 15 ]' "$out"

# With SB_FLEET unset, the fleet on PATH runs once: before 0.43.1 the script's own function named
# fleet answered "fleet" and called itself in the background without end.
mkdir -p "$WORK/pathfleet"; rm -f "$WORK/fleet-calls"
printf '#!/bin/sh\necho x >> "%s"\necho "{\\"main\\":{\\"safe_to_start\\":2}}"\n' "$WORK/fleet-calls" > "$WORK/pathfleet/fleet"; chmod +x "$WORK/pathfleet/fleet"
(cd "$p" && env -u SB_FLEET PATH="$WORK/pathfleet:$PATH" SB_CLAUDE="$WORK/fakeclaude" SB_AHEAD_CORES=8 SB_AHEAD_LOAD=1.0 SB_AHEAD_FLEET_WAIT=60 "$SHELL_UNDER_TEST" "$S/draft-ahead.sh" slots) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
sleep 2
check "with SB_FLEET unset, the fleet command on PATH runs exactly once and caps what starts" '[ "$(grep -c x "$WORK/fleet-calls" 2>/dev/null)" = 1 ] && [ "$(field fleet)" = 2 ] && [ "$(field start)" = 2 ]' "$out; calls: $(grep -c x "$WORK/fleet-calls" 2>/dev/null)"

echo "-- which gates: the next ones in roadmap order with no plan and no draft"
da "$p" next
check "the written-out gates after the one in flight, in roadmap order" '[ "$out" = "draft second-gate
draft third-gate
draft fourth-gate" ]' "$out"
da "$p" next --except third-gate
check "the gate the driver's own step is for is left to it" '[ "$out" = "draft second-gate
draft fourth-gate" ]' "$out"
cp "$p/docs/roadmap.md" "$WORK/r"; printf '\n### seventh-gate\n\nBuilds: a skip.\n' >> "$p/docs/roadmap.md"
da "$p" next
check "a gate written out but not committed is not drafted: a draft is cut from the last commit" '! printf "%s" "$out" | grep -q seventh-gate' "$out"
cp "$WORK/r" "$p/docs/roadmap.md"

echo "-- launch: several drafts at once, each in its own worktree and background session"
(cd "$p" && git status --porcelain) > "$WORK/st.before"
da "$p" SB_DRAFT_AHEAD=2 launch
check "with room for two, two drafts start, and the third waits" '[ "$(printf "%s\n" "$out" | grep -c "^draft-ahead: drafting the plan of")" = 2 ] && printf "%s" "$out" | grep -q "plan of second-gate ahead" && printf "%s" "$out" | grep -q "plan of third-gate ahead"' "$out"
settle "$p" second-gate third-gate
check "each ran headless in its own drafting worktree, outside the project, as the draft step" 'grep -q "^draft|second-gate|.*/draft-second-gate|-p /serial-build:gate --draft second-gate$" "$FAKE_LOG" && grep -q "^draft|third-gate|.*/draft-third-gate|-p /serial-build:gate --draft third-gate$" "$FAKE_LOG" && ! grep -q "|$p|" "$FAKE_LOG"' "$(cat "$FAKE_LOG")"
da "$p" land
check "once they end, each saved draft is reported" 'printf "%s" "$out" | grep -q "the plan of second-gate, drafted ahead, is saved" && printf "%s" "$out" | grep -q "the plan of third-gate, drafted ahead, is saved"' "$out"
script "$p" plan-draft.sh status third-gate
expect "(the draft is saved on its own branch)" 0 "is saved"
check "the project itself is untouched: no file of the gate in flight changed" '[ "$(cd "$p" && git status --porcelain)" = "$(cat "$WORK/st.before")" ] && grep -qx "# first-gate" "$p/docs/plan.md"' "$(cd "$p" && git status)"
script "$p" next-step.sh
check "a draft made ahead is never approved here: the gate in flight goes on" '[ "$(field step)" = build ] && [ "$(field gate)" = first-gate ]' "$out"
: > "$FAKE_LOG"
da "$p" SB_DRAFT_AHEAD=2 launch
check "the next launch takes the gate left over" '[ "$(printf "%s\n" "$out" | grep -c "^draft-ahead: drafting")" = 1 ] && printf "%s" "$out" | grep -q "plan of fourth-gate ahead"' "$out"
settle "$p" fourth-gate; da "$p" land

echo "-- a draft cut before the gate in flight changed what it names costs one review pass"
echo 'x = 2' > "$p/src/app.py"; commit "$p" "first-gate: refuse an empty name"
script "$p" plan-draft.sh delta second-gate
check "the delta names the changed file, and the draft needs one review pass on it, as a single draft ahead does" '[ "$code" = 3 ] && printf "%s" "$out" | grep -q "needs one review pass" && printf "%s\n" "$out" | grep -qx "src/app.py"' "$out"

echo "-- writing one-line gates out ahead: only when no gate is left to draft, one at a time"
: > "$FAKE_LOG"
da "$p" next
check "with every written-out gate drafted, next is the first one-line gate" '[ "$out" = "intake fifth-gate" ]' "$out"
da "$p" FAKE_SLEEP=3 launch
check "one write-out starts, in a worktree of its own" '[ "$(printf "%s\n" "$out" | grep -c "^draft-ahead: writing out")" = 1 ] && printf "%s" "$out" | grep -q "one-line gate fifth-gate ahead"' "$out"
da "$p" launch
check "while it runs, no second one starts, though there is room: the roadmap is shared" '[ -z "$out" ]' "$out"
settle "$p" fifth-gate
check "it ran as the intake step, outside the project, told to commit on its branch and push nothing" 'grep -q "^intake|fifth-gate|.*/intake-fifth-gate|-p /serial-build:intake Write out the next one-line roadmap gate, fifth-gate, in full, with every section\. .*commit here, on that branch, and push nothing" "$FAKE_LOG" && [ "$(grep -c "^intake|" "$FAKE_LOG")" = 1 ]' "$(cat "$FAKE_LOG")"
da "$p" status
check "status names it as ended and not yet landed" 'printf "%s" "$out" | grep -q "^intake fifth-gate: ended, not yet landed"' "$out"
echo 'scratch' > "$p/docs/roadmap.md.new"; cp "$p/docs/roadmap.md" "$WORK/r"; echo "Note." >> "$p/docs/roadmap.md"
da "$p" land
check "an uncommitted change to the roadmap in the project holds it back, and loses nothing" 'printf "%s" "$out" | grep -q "comes into the project once nothing of what it changed is uncommitted there (docs/roadmap.md)" && grep -qx "Note." "$p/docs/roadmap.md" && ! grep -qx "### fifth-gate" "$p/docs/roadmap.md"' "$out"
cp "$WORK/r" "$p/docs/roadmap.md"; rm -f "$p/docs/roadmap.md.new"
da "$p" land
check "then its commit is brought into the project" 'printf "%s" "$out" | grep -q "fifth-gate, written out ahead, is now in the project: [0-9a-f]* Intake: write out fifth-gate" && grep -qx "### fifth-gate" "$p/docs/roadmap.md" && ! grep -q "^- fifth-gate:" "$p/docs/roadmap.md"' "$out"
check "and its worktree and branch are gone, the project clean" '[ -z "$(cd "$p" && git status --porcelain)" ] && ! (cd "$p" && git show-ref -q --verify refs/heads/serial-build/intake-fifth-gate) && [ -z "$(cd "$p" && git worktree list | grep intake-)" ]' "$(cd "$p" && git status; git worktree list)"
da "$p" next
check "the gate written out is the next to draft" '[ "$out" = "draft fifth-gate" ]' "$out"

echo "-- a write-out ahead that does not land, and a draft that is not saved (kept, and resumed)"
q="$WORK/q"; project "$q"
for g in second-gate third-gate fourth-gate; do script "$q" plan-draft.sh start "$g"; printf '# %s\n\nAcceptance: it works.\n' "$g" > "$WORK/d.md"; script "$q" plan-draft.sh save "$g" "$WORK/d.md"; done
da "$q" FAKE_INTAKE=none launch; settle "$q" fifth-gate; da "$q" land
check "one that ended with no commit is dropped, and left to the driver's intake step" 'printf "%s" "$out" | grep -q "fifth-gate is written out when it is next, by the driver.s intake step: the session writing it out ahead ended with no commit" && ! (cd "$q" && git show-ref -q --verify refs/heads/serial-build/intake-fifth-gate)' "$out"
da "$q" FAKE_SLEEP=2 FAKE_INTAKE=none launch
check "and is not started ahead again" '! printf "%s" "$out" | grep -q fifth-gate' "$out"
settle "$q" sixth-gate; da "$q" land
r="$WORK/r2"; project "$r"
for g in second-gate third-gate fourth-gate; do script "$r" plan-draft.sh start "$g"; printf '# %s\n\nAcceptance: it works.\n' "$g" > "$WORK/d.md"; script "$r" plan-draft.sh save "$g" "$WORK/d.md"; done
da "$r" FAKE_INTAKE=code launch; settle "$r" fifth-gate; da "$r" land
check "one that changed a file outside docs/ is never brought in" 'printf "%s" "$out" | grep -q "changed files outside docs/ (src/other.py), which intake never does" && [ ! -f "$r/src/other.py" ]' "$out"
c="$WORK/c3"; project "$c"
for g in second-gate third-gate fourth-gate; do script "$c" plan-draft.sh start "$g"; printf '# %s\n\nAcceptance: it works.\n' "$g" > "$WORK/d.md"; script "$c" plan-draft.sh save "$g" "$WORK/d.md"; done
da "$c" FAKE_SLEEP=2 launch
sed 's/^- fifth-gate: a bow\./- fifth-gate: a deep bow./' "$c/docs/roadmap.md" > "$WORK/r" && cp "$WORK/r" "$c/docs/roadmap.md"; commit "$c" "Intake: a deeper bow"
settle "$c" fifth-gate; da "$c" land
check "one that conflicts with what the project committed meanwhile is dropped, and the project is left as it was" 'printf "%s" "$out" | grep -q "does not apply to the project.s ledger as it is now" && [ -z "$(cd "$c" && git status --porcelain)" ] && grep -q "^- fifth-gate: a deep bow\.$" "$c/docs/roadmap.md" && [ "$(cd "$c" && git log -1 --format=%s)" = "Intake: a deeper bow" ]' "$out$(cd "$c" && git status)"
u="$WORK/u"; project "$u"; cut=$(git -C "$u" rev-parse HEAD)
da "$u" FAKE_DRAFT=partial SB_DRAFT_AHEAD=1 launch; settle "$u" second-gate; da "$u" land
check "a draft session that ended without saving (a usage limit, say) has what it wrote kept on its branch, not dropped" 'printf "%s" "$out" | grep -q "the session drafting second-gate ahead ended without saving a plan; what it wrote is kept on its draft branch, and the next launch resumes it" && [ "$(git -C "$u" show serial-build/draft-second-gate:docs/plan.md | sed -n 3p)" = "half a draft" ]' "$out"
script "$u" plan-draft.sh status second-gate
expect "its status says it stopped unsaved and is kept, with 4" 4 "stopped before it was saved; its work is kept"
da "$u" next
check "it is next to draft again, to be resumed" '[ "$(printf "%s\n" "$out" | head -n 1)" = "draft second-gate" ]' "$out"
wt=$(git -C "$u" worktree list --porcelain | sed -n 's/^worktree \(.*draft-second-gate\)$/\1/p'); [ -n "$wt" ] && rm -rf "$wt"
: > "$FAKE_LOG"; da "$u" SB_DRAFT_AHEAD=1 launch; settle "$u" second-gate
check "the next launch resumes it, its worktree made again from the branch, and the session finds the kept draft" 'printf "%s" "$out" | grep -q "resuming the kept, unsaved draft of the plan of second-gate ahead" && grep -qx "found-draft|second-gate|half a draft" "$FAKE_LOG" && [ "$(grep -c "gate --draft second-gate" "$FAKE_LOG")" = 1 ]' "$out$(cat "$FAKE_LOG")"
da "$u" land
check "then saved, it is reported as saved, reviewed against the commit the draft was first cut at" 'printf "%s" "$out" | grep -q "the plan of second-gate, drafted ahead, is saved" && [ "$(git -C "$u" log -1 --format=%B serial-build/draft-second-gate | sed -n "s/^Draft-base: //p")" = "$cut" ]' "$out $(git -C "$u" log --format=%B -3 serial-build/draft-second-gate)"
u2="$WORK/u2"; project "$u2"
for i in 1 2 3; do da "$u2" FAKE_DRAFT=nosave SB_DRAFT_AHEAD=1 launch; settle "$u2" second-gate; da "$u2" land; done
check "after three sessions that each ended unsaved, it is not drafted ahead again, and its draft is still kept" 'printf "%s" "$out" | grep -q "as 3 in a row have; what it wrote is kept on its draft branch, and second-gate is not drafted ahead again" && (cd "$u2" && git show-ref -q --verify refs/heads/serial-build/draft-second-gate)' "$out"
da "$u2" next
check "(next leaves it out)" '! printf "%s" "$out" | grep -q second-gate' "$out"

echo "-- several gates in flight: only gates whose dependencies have shipped are drafted ahead"
entry() {
  _t=$(printf '## %s\n\nDate: 2026-10-01\n\nStage: one\n\nSummary: it shipped.\n\nAccepted: "Yes."\nAccepted by: Ada\n' "$1")
  printf '%s\n<!-- ship-gate %s -->\n' "$_t" "$(printf '%s\n' "$_t" | cksum | awk '{print $1 "-" $2}')"
}
gate_file() { printf '# %s\n\nBuilds: the thing %s is.\n\nDemo: run it. Break it: give it nothing.\n\nDepends on: %s\n\nDecided: nothing yet.\n\nDecide by proof: nothing.\n\nOpen: none.\n\nQA: the test suite.\n\nTried to break:\n- nothing given\n\nAcceptance: Ada can say %s works.\n' "$1" "$1" "$2" "$1"; }
l="$WORK/l"
mkdir -p "$l/.claude" "$l/docs/decisions/sources" "$l/docs/roadmap" "$l/docs/done" "$l/docs/plan" "$l/src" "$l/tests"
(cd "$l" && git init -q)
printf '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes":{},"red":{"test_paths":["tests/**"]}}\n' > "$l/.claude/serial-build.json"
printf '# Done\n' > "$l/docs/done.md"; printf '# Open questions\n' > "$l/docs/open.md"
printf '# Roadmap\n\n## Stage: one\n\nGoal: a place is read.\n\nLater:\n- lookup: a sheet lookup.\n- aerials: aerial photographs.\n- reads: the place reads.\n- captures: dated captures.\n- far-off: not written out yet.\n' > "$l/docs/roadmap.md"
entry base > "$l/docs/done/base.md"
gate_file reads '`base`.' > "$l/docs/roadmap/reads.md"
gate_file aerials '`reads`.' > "$l/docs/roadmap/aerials.md"
gate_file lookup '`aerials`.' > "$l/docs/roadmap/lookup.md"
gate_file captures 'none.' > "$l/docs/roadmap/captures.md"
echo 'x = 1' > "$l/src/app.py"; printf 'exit 0\n' > "$l/tests/check.sh"
commit "$l" scope
da "$l" next
check "only the gates whose dependencies have all shipped are drafted, in roadmap order" '[ "$out" = "draft reads
draft captures" ]' "$out"
da "$l" SB_DRAFT_AHEAD=3 launch
check "with room for three, the two ready gates are drafted, and those that wait on a gate not shipped are named and not drafted" '[ "$(printf "%s\n" "$out" | grep -c "^draft-ahead: drafting the plan of")" = 2 ] && printf "%s" "$out" | grep -q "^draft-ahead: aerials is not drafted ahead: it depends on reads, not shipped yet" && printf "%s" "$out" | grep -q "^draft-ahead: lookup is not drafted ahead: it depends on aerials, not shipped yet"' "$out"
settle "$l" reads captures; da "$l" land
da "$l" SB_DRAFT_AHEAD=3 launch
check "(said once, not at every launch)" '! printf "%s" "$out" | grep -q "not drafted ahead"' "$out"
check "a gate in flight (planned, not shipped) does not count as shipped for what depends on it" '! printf "%s" "$out" | grep -q aerials' "$out"
# A draft of a gate that waits, made by hand: it is never put up for approval before its dependency ships.
script "$l" plan-draft.sh start aerials; printf '# aerials\n\nAcceptance: it works.\n' > "$WORK/d.md"; script "$l" plan-draft.sh save aerials "$WORK/d.md"
(cd "$l" && SB_GATE=aerials "$SHELL_UNDER_TEST" "$S/next-step.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "a gate drafted whose dependency has not shipped still waits: its draft is not put up for approval" '[ "$code" = 3 ] && [ "$(field step)" = waits ] && field why | grep -q "the reviewed draft of its plan is saved, and is approved once they have"' "$out"

echo "-- review.sized: a saved draft is reviewed again only when its own section or a gate it depends on changed"
cp "$l/.claude/serial-build.json" "$WORK/l.cfg"
printf 'Plain prose, changed.\n' > "$l/docs/design.md"; commit "$l" "design: a later word"
script "$l" plan-draft.sh delta aerials
check "(without the key, other changes still cost a review pass)" '[ "$code" = 3 ] && printf "%s" "$out" | grep -q "docs/design.md"' "$out"
sed 's/^{/{"review":{"sized":true},/' "$WORK/l.cfg" > "$l/.claude/serial-build.json"
script "$l" plan-draft.sh delta aerials
expect "with review.sized, changes outside its section and its dependencies leave the draft reviewed" 0 "review.sized: the aerials section and the gates it depends on read as they did"
printf 'Date: 2026-12-21\n\n## Decided\n\n- Captures are dated.\n' > "$l/docs/decisions/2026-12-21-dated-captures.md"; commit "$l" "decision: dated captures"
script "$l" plan-draft.sh delta aerials
expect "(a decision record that does not name the gate leaves it reviewed too)" 0 "review.sized: the aerials section"
printf 'Date: 2026-12-21\n\n## Decided\n\n- aerials are read at one scale.\n' > "$l/docs/decisions/2026-12-21-aerial-scale.md"
script "$l" plan-draft.sh delta aerials
expect "a decision record added since the review that names the gate costs one review pass, named" 3 "docs/decisions/2026-12-21-aerial-scale.md, a decision record that names aerials, added since the draft was reviewed"
rm "$l/docs/decisions/2026-12-21-aerial-scale.md"
entry reads > "$l/docs/done/reads.md"
script "$l" plan-draft.sh delta aerials
expect "a dependency that shipped since the review costs one review pass" 3 "reads, which aerials depends on, shipped since the draft was reviewed"
rm "$l/docs/done/reads.md"; sed 's/^QA: the test suite.$/QA: the test suite, and a read of one place./' "$l/docs/roadmap/reads.md" > "$WORK/rr" && cp "$WORK/rr" "$l/docs/roadmap/reads.md"
script "$l" plan-draft.sh delta aerials
expect "so does a change to a dependency's roadmap section" 3 "reads, which aerials depends on, changed since the draft was reviewed"
git -C "$l" checkout -q -- docs/roadmap/reads.md
sed 's/^QA: the test suite.$/QA: the test suite, and two photographs./' "$l/docs/roadmap/aerials.md" > "$WORK/ra" && cp "$WORK/ra" "$l/docs/roadmap/aerials.md"
script "$l" plan-draft.sh delta aerials
expect "and a change to the gate's own section" 3 "the aerials section changed"
git -C "$l" checkout -q -- docs/roadmap/aerials.md
cp "$WORK/l.cfg" "$l/.claude/serial-build.json"
: > "$FAKE_LOG"
(cd "$l" && SB_GATE=lookup SB_CLAUDE="$WORK/fakeclaude" SB_AHEAD_CORES=8 SB_AHEAD_LOAD=0 "$SHELL_UNDER_TEST" "$S/draft-ahead.sh" launch) > "$WORK/out" 2>&1; out=$(cat "$WORK/out")
check "a lane works on its own gate, and drafts nothing ahead" '[ -z "$out" ] && [ ! -s "$FAKE_LOG" ]' "$out"

echo "-- the driver: drafts ahead around its steps, and waits for one it needs"
: > "$FAKE_LOG"
v="$WORK/v"; project "$v"
(cd "$v" && SB_DRAFT_AHEAD=2 SB_AHEAD_CORES=8 SB_AHEAD_LOAD=0 SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --dry-run) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "a dry run names the drafts it would start, and starts none" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "^draft-ahead: would draft ahead, in the background: second-gate, third-gate (2 at once now: 8 cores, load 0)" && printf "%s" "$out" | grep -q "would run build for first-gate" && [ ! -s "$FAKE_LOG" ]' "$out"
(cd "$v" && SB_DRAFT_AHEAD=2 SB_AHEAD_CORES=8 SB_AHEAD_LOAD=0 SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 1) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
v1=$out; settle "$v" second-gate third-gate fourth-gate
check "while the gate builds, the plans of the next two are drafted in the background" 'printf "%s" "$out" | grep -q "plan of second-gate ahead" && printf "%s" "$out" | grep -q "plan of third-gate ahead" && grep -q "^build|first-gate|$v|" "$FAKE_LOG" && grep -q "^draft|second-gate|" "$FAKE_LOG" && grep -q "^draft|third-gate|" "$FAKE_LOG"' "$out$(cat "$FAKE_LOG")"
check "they are not steps: the step limit counts only the build" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "limit of 1 steps" && [ "$(grep -c "^build|" "$FAKE_LOG")" = 1 ]' "$out"
(cd "$v" && SB_DRAFT_AHEAD=0 SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 0) > "$WORK/out" 2>&1; out=$(cat "$WORK/out")
check "what finished ahead is reported by the run that finds it" 'printf "%s\n%s" "$v1" "$out" | grep -q "the plan of second-gate, drafted ahead, is saved"' "$v1$out"
: > "$FAKE_LOG"
w="$WORK/w"; project "$w"; rm "$w/docs/plan.md"; commit "$w" "first-gate is not planned yet"
da "$w" FAKE_SLEEP=10 SB_DRAFT_AHEAD=1 launch
check "(with no gate in flight, the first gate's plan is drafted ahead too)" 'printf "%s" "$out" | grep -q "plan of first-gate ahead"' "$out"
(cd "$w" && SB_DRAFT_AHEAD=0 SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "the driver waits for the draft it needs rather than stopping on it, then stops for the owner's approval" '[ "$code" = 2 ] && printf "%s" "$out" | grep -q "waiting for the session started ahead to draft the plan of first-gate" && printf "%s" "$out" | grep -q "stopped for the owner at gate (first-gate)"' "$out"
check "no second draft of it was made" '[ "$(grep -c "gate --draft first-gate" "$FAKE_LOG")" = 1 ]' "$(cat "$FAKE_LOG")"

echo "-- the config key"
sed 's/^{/{"driver":{"draft_ahead":3},/' "$p/.claude/serial-build.json" > "$WORK/c" && cp "$WORK/c" "$p/.claude/serial-build.json"
script "$p" check-config.sh
expect "check-config reads the ceiling out" 0 "at most 3 at once, fewer when this machine's cores, its load or the fleet (main.safe_to_start) leave less room"
sed 's/"draft_ahead":3/"draft_ahead":0/' "$WORK/c" > "$p/.claude/serial-build.json"
script "$p" check-config.sh
expect "0 is off" 0 "drafts no plan ahead (driver.draft_ahead is 0)"
sed 's/"draft_ahead":3/"draft_ahead":"lots"/' "$WORK/c" > "$p/.claude/serial-build.json"
script "$p" check-config.sh
check "anything but a whole number or auto is refused" '[ "$code" -ne 0 ] && printf "%s" "$out" | grep -q "is the most plans drafted ahead at once, a whole number"' "$out"
da "$p" slots
check "(and the script reads such a value as off)" '[ -z "$out" ]' "$out"

check "every drafting session waits for its background agents: the 10-minute ceiling of claude -p is off" '[ -s "$FAKE_LOG.ceiling" ] && ! grep -qvx 0 "$FAKE_LOG.ceiling"' "$(sort "$FAKE_LOG.ceiling" 2>/dev/null | uniq -c)"
finish

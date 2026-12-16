#!/bin/sh
# Several gates in flight, first part: what a gate depends on, and when it may start. A project
# that says "lanes": {...} in its config builds more than one gate at a time; there a gate starts
# only when every gate the first sentence of its "Depends on:" names has shipped, and until then
# next-step.sh says waits. These tests cover how the paragraph is read (lib.sh sb_gate_deps), the
# waits step at the two points where a gate starts, that a gate in flight does not count as
# shipped, the note check-canon.sh gives, the config key, and that a project without the key
# behaves as before.
#
# Usage: sh tests/depends.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"

echo "== what a gate depends on, running with: $SHELL_UNDER_TEST"

lib() {
  (cd "$LIBDIR" && SB_PLUGIN="$P" "$SHELL_UNDER_TEST" -c '. "$SB_PLUGIN/scripts/lib.sh"; SB_ROOT=$(pwd); '"$1") 2>&1
}
field() { printf '%s\n' "$out" | sed -n "s/^$1: //p" | head -n 1; }
# entry SLUG: a done entry with its checksum, as ship-gate.sh writes one.
entry() {
  _t=$(printf '## %s\n\nDate: 2026-10-01\n\nStage: one\n\nSummary: it shipped.\n\nAccepted: "Yes."\nAccepted by: Ada\n' "$1")
  printf '%s\n<!-- ship-gate %s -->\n' "$_t" "$(printf '%s\n' "$_t" | cksum | awk '{print $1 "-" $2}')"
}
# gate_file GATE DEPENDS...: a written-out gate; DEPENDS is the text after "Depends on:", each
# further argument one more line of that paragraph.
gate_file() {
  _g=$1; shift
  printf '# %s\n\nBuilds: the thing %s is.\n\nDemo: run it. Break it: give it nothing.\n\nDepends on: %s\n' "$_g" "$_g" "$1"; shift
  for _l in "$@"; do printf '%s\n' "$_l"; done
  printf '\nDecided: nothing yet.\n\nDecide by proof: nothing.\n\nOpen: none.\n\nQA: the test suite.\n\nTried to break:\n- nothing given\n\nAcceptance: Ada can say %s works.\n' "$_g"
}
# a_plan GATE [TICK]: a plan; with TICK every task but the red lane's is ticked.
a_plan() {
  _x=' '; [ -z "${2:-}" ] || _x=x
  cat <<EOF
# $1

Demo by: owner

Acceptance: Ada runs it and can say $1 works.

- [$_x] Build it.
- [ ] Run /serial-build:red on this gate, from a fresh session and never the builder's; its fixer
      fixes every red finding it reproduces.

Proof (the commands done will re-run):

    sh tests/check.sh

Tried to break (the red lane attempts at least these):
- nothing given

Blocking open questions: none
EOF
}
# project DIR [CONFIG]: a project in the files layout that builds several gates at once: one
# stage, a shipped gate (base), and the gates reads, aerials, captures, lookup and dumps, pending.
LANES='{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes":{},"red":{"test_paths":["tests/**"]}}'
SERIAL='{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"red":{"test_paths":["tests/**"]}}'
project() {
  mkdir -p "$1/.claude" "$1/docs/decisions/sources" "$1/docs/tech" "$1/docs/roadmap" "$1/docs/done" "$1/docs/plan" "$1/src" "$1/tests"
  (cd "$1" && git init -q)
  printf '%s\n' "${2:-$LANES}" > "$1/.claude/serial-build.json"
  for f in design glossary tech/architecture; do printf '# %s\n\nPlain prose.\n' "${f##*/}" > "$1/docs/$f.md"; done
  printf '# Done\n' > "$1/docs/done.md"; printf '# Open questions\n' > "$1/docs/open.md"
  printf '# Roadmap\n\n## Stage: one\n\nGoal: a place is read.\n\nLater:\n- reads: the place reads.\n- aerials: aerial photographs.\n- captures: dated captures.\n- lookup: a sheet lookup.\n- dumps: database dumps.\n- far-off: a gate not written out yet.\n\n## Tooling fixes\n\n- fix-thing: not a gate.\n' > "$1/docs/roadmap.md"
  entry base > "$1/docs/done/base.md"
  gate_file reads '`base` (the release it reads).' > "$1/docs/roadmap/reads.md"
  gate_file aerials '`reads` (the read service on Railway and the reader'"'"'s token, `place.resolve`, the dated entry. Not `lookup` here),' \
    'and through it `base` (each release pinning v1.2 of its index). Not `captures`. From `lookup` it takes only its tables.' > "$1/docs/roadmap/aerials.md"
  gate_file captures 'none.' > "$1/docs/roadmap/captures.md"
  gate_file lookup 'reads; base (the header record).' > "$1/docs/roadmap/lookup.md"
  gate_file dumps '`base`.' > "$1/docs/roadmap/dumps.md"
  echo 'x = 1' > "$1/src/app.py"; printf 'exit 0\n' > "$1/tests/check.sh"
  commit "$1" scope
}

echo "-- the Depends on paragraph, read strictly"
d="$WORK/d"; project "$d"; LIBDIR="$d"
deps() { lib "sb_gate_deps $1" | tr '\n' ' ' | sed 's/ $//'; }
check "a gate named in backticks, with a note in parentheses" '[ "$(deps reads)" = base ]' "$(deps reads)"
check "only the first sentence counts: a gate named after its full stop is prose (the form eros-aerials has in the pipeline)" '[ "$(deps aerials)" = "reads base" ]' "$(deps aerials)"
check "(the gates named after it are told apart, for the canon check to note)" '[ "$(lib "sb_gate_deps_later aerials" | tr "\n" " ")" = "captures lookup " ]' "$(lib 'sb_gate_deps_later aerials')"
check "a gate named inside parentheses is a note, not a dependency, and a full stop inside them or inside backticks ends nothing" '! deps aerials | grep -q lookup' "$(deps aerials)"
check "none names nothing" '[ -z "$(deps captures)" ]' "$(deps captures)"
check "bare slugs, separated by a semicolon" '[ "$(deps lookup)" = "reads base" ]' "$(deps lookup)"
check "a gate not written out has no paragraph, so names nothing" '[ -z "$(deps far-off)" ]' "$(deps far-off)"
check "a slug that is no gate of the project is not one (a tooling fix, a word)" 'gate_file odd "the fix-thing repair and reads, and through it nothing." > "$d/docs/roadmap/odd.md" && [ "$(deps odd)" = reads ]' "$(deps odd)"
gate_file self 'self and `reads`.' > "$d/docs/roadmap/self.md"
check "a gate does not depend on itself" '[ "$(deps self)" = reads ]' "$(deps self)"
gate_file wrapped 'the read service that' '`reads` built, on the release `base` made. And `captures` is only mentioned.' > "$d/docs/roadmap/wrapped.md"
check "the paragraph may wrap onto further lines" '[ "$(deps wrapped)" = "reads base" ]' "$(deps wrapped)"
printf '# nothing\n\nBuilds: x.\n\nDepends on: None (it stands alone, though `reads` is nearby).\n\nDecided: `reads` is named here too.\n' > "$d/docs/roadmap/nothing.md"
check "None, capitalised and with a note, names nothing; and only the Depends on paragraph is read" '[ -z "$(deps nothing)" ]' "$(deps nothing)"
rm -f "$d/docs/roadmap/odd.md" "$d/docs/roadmap/self.md" "$d/docs/roadmap/wrapped.md" "$d/docs/roadmap/nothing.md"
check "what has not shipped of them: reads has only its shipped dependency, aerials waits for reads" '[ -z "$(lib "sb_gate_unshipped reads")" ] && [ "$(lib "sb_gate_unshipped aerials")" = reads ]' "$(lib 'sb_gate_unshipped aerials')"
# The single layout holds the same paragraph in a section of the one roadmap file.
s1="$WORK/s1"; mkdir -p "$s1/.claude" "$s1/docs"; (cd "$s1" && git init -q)
printf '{"version":1,"owner":{"name":"Ada"}}\n' > "$s1/.claude/serial-build.json"
{ printf '# Roadmap\n\n## Stage: one\n\nGoal: x.\n\n### aerials\n\nBuilds: x.\n\nDepends on: `reads` (a note naming `lookup`). Not `captures`.\n\nDecided: none.\n\n### reads\n\nBuilds: y.\n\nDepends on: none.\n\nLater:\n- lookup: a.\n- captures: b.\n'; } > "$s1/docs/roadmap.md"
printf '# Done\n' > "$s1/docs/done.md"
LIBDIR="$s1"
check "the same reading in the single layout, a gate being a section of the one roadmap file" '[ "$(deps aerials)" = reads ] && [ -z "$(deps reads)" ]' "$(deps aerials)"
check "and a project with no lanes key has several gates in flight switched off" '! lib sb_lanes_on >/dev/null' ""
LIBDIR="$d"
check "the key switches it on, in the files layout" 'lib sb_lanes_on >/dev/null' ""

echo "-- a gate starts only when what it depends on has shipped"
w="$WORK/w"; project "$w"
script "$w" next-step.sh
check "the first roadmap gate, whose one dependency has shipped, is planned as ever" '[ "$(field gate)" = reads ] && [ "$(field step)" = draft ]' "$out"
# reads goes into flight; aerials, which depends on it, is next to look at.
a_plan reads > "$w/docs/plan/reads.md"; commit "$w" "Plan: reads"
(cd "$w" && SB_GATE=reads "$SHELL_UNDER_TEST" "$S/next-step.sh") > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
check "a gate whose dependencies have shipped is built" '[ "$code" = 0 ] && [ "$(field step)" = build ]' "$out"
a_plan aerials > "$w/docs/plan/aerials.md"; commit "$w" "Plan: aerials, approved too early"
(cd "$w" && SB_GATE=aerials "$SHELL_UNDER_TEST" "$S/next-step.sh") > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
check "an approved plan is not built while a gate it depends on has not shipped: the step is waits, nothing to run, no owner" '[ "$code" = 3 ] && [ "$(field step)" = waits ] && [ "$(field owner)" = no ] && [ "$(field gate)" = aerials ]' "$out"
check "it names the gate waited for, and that one in flight is not shipped" 'field why | grep -q "^aerials depends on reads, not shipped yet" && field why | grep -q "one in flight is not accepted"' "$out"
check "a gate in flight does not count as shipped: reads has a plan and no done entry" '[ -f "$w/docs/plan/reads.md" ] && [ ! -f "$w/docs/done/reads.md" ]' ""
# The driver takes waits as nothing to run, and runs no session.
cat > "$WORK/fakeclaude" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" | sed 's/ --output-format json//' >> "$FAKE_LOG"
EOF
chmod +x "$WORK/fakeclaude"; export FAKE_LOG="$WORK/fake.log"; : > "$FAKE_LOG"
(cd "$w" && SB_GATE=aerials SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh") > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
check "the driver stops with nothing to run, and starts no session for it" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "^advance: nothing to run now: aerials depends on reads" && [ ! -s "$FAKE_LOG" ]' "$out"
# reads ships: its entry reaches the done record and its plan and roadmap file leave.
entry reads > "$w/docs/done/reads.md"; rm -f "$w/docs/plan/reads.md" "$w/docs/roadmap/reads.md"; commit "$w" "reads shipped"
script "$w" next-step.sh
check "once it has shipped, the gate that waited is built" '[ "$code" = 0 ] && [ "$(field gate)" = aerials ] && [ "$(field step)" = build ]' "$out"
(cd "$w" && sed 's/^- \[ \] Build it\./- [x] Build it./' docs/plan/aerials.md > p.t && mv p.t docs/plan/aerials.md); commit "$w" built
rm -f "$w/docs/done/reads.md"; commit "$w" "reads moved back"
script "$w" next-step.sh
check "a gate already built is not stopped by it: waits holds the start, and the red lane goes on" '[ "$(field step)" = red ]' "$out"

echo "-- the plan's approval waits too, and drafting it does not"
a="$WORK/a"; project "$a"
# reads is in flight elsewhere (its plan is here); aerials is the gate this checkout looks at.
a_plan reads > "$a/docs/plan/reads.md"; rm -f "$a/docs/roadmap/captures.md" "$a/docs/roadmap/lookup.md" "$a/docs/roadmap/dumps.md"
printf '# Roadmap\n\n## Stage: one\n\nGoal: a place is read.\n\nLater:\n- aerials: aerial photographs.\n- reads: the place reads.\n' > "$a/docs/roadmap.md"
commit "$a" "reads in flight, aerials first in the roadmap"
rm -f "$a/docs/plan/reads.md"; commit "$a" "(its plan is another checkout's)"
script "$a" next-step.sh
check "a gate that waits may still have its plan drafted ahead" '[ "$code" = 0 ] && [ "$(field gate)" = aerials ] && [ "$(field step)" = draft ]' "$out"
{ a_plan aerials; printf '\nNew open questions (written to docs/open.md on approval):\n- none\n'; } > "$WORK/draft.md"
script "$a" plan-draft.sh start aerials; script "$a" plan-draft.sh save aerials "$WORK/draft.md"
expect "(the draft is saved)" 0
script "$a" next-step.sh
check "the reviewed draft is not put to the owner for approval while the gate waits" '[ "$code" = 3 ] && [ "$(field step)" = waits ] && field why | grep -q "the reviewed draft of its plan is saved, and is approved once they have"' "$out"
(cd "$a" && SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --until aerials --said "build until aerials") > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
check "nor approved by a standing order" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "nothing to run now: aerials depends on reads" && [ ! -s "$FAKE_LOG" ]' "$out"
(cd "$a" && "$SHELL_UNDER_TEST" "$S/advance.sh" --stop-order) >/dev/null 2>&1
entry reads > "$a/docs/done/reads.md"; rm -f "$a/docs/roadmap/reads.md"; commit "$a" "reads shipped"
script "$a" next-step.sh
check "once the dependency has shipped, the saved draft goes to the owner as ever" '[ "$code" = 2 ] && [ "$(field step)" = gate ]' "$out"

echo "-- a project that builds one gate at a time is as it was"
n="$WORK/n"; project "$n" "$SERIAL"
a_plan aerials > "$n/docs/plan/aerials.md"; commit "$n" "Plan: aerials"
script "$n" next-step.sh
check "with no lanes key, a plan is built whatever its gate depends on" '[ "$code" = 0 ] && [ "$(field step)" = build ]' "$out"
script "$n" check-canon.sh
check "and the canon check says nothing of the Depends on paragraph" '! printf "%s" "$out" | grep -q "Depends on:\" names"' "$out"
script "$n" check-config.sh
check "nor does the config check speak of several gates in flight" '[ "$code" = 0 ] && ! printf "%s" "$out" | grep -q "several gates"' "$out"

echo "-- the canon check and the config check"
script "$d" check-canon.sh
check "the canon check notes a gate named after the first sentence, and what the gate waits for" 'printf "%s\n" "$out" | grep -q "^NOTE  docs/roadmap/aerials.md: \"Depends on:\" names captures, lookup after its first sentence, which is read as prose: the gate waits only for reads, base\."' "$out"
check "a paragraph with nothing after its first sentence gets no note" '[ "$(printf "%s\n" "$out" | grep -c "Depends on:\" names")" = 1 ]' "$out"
script "$d" check-config.sh
expect "the config check says what the key switches on" 0 "lanes: several gates may be in flight at once; a gate starts"
printf '{"version":1,"owner":{"name":"Ada"},"lanes":{},"red":{"test_paths":["tests/**"]}}\n' > "$WORK/c1.json"
script "$d" check-config.sh "$WORK/c1.json"
expect "lanes without the files layout is an error: a ship would edit files two gates share" 1 '"lanes" (several gates in flight) needs "ledger": {"layout": "files"}'
printf '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes":\n{"max": 2}}\n' > "$WORK/c2.json"
script "$d" check-config.sh "$WORK/c2.json"
expect "the key written so that the one-line pattern misses it is an error, not a silent off" 1 'write "lanes": { on one line'
printf '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"red":{"test_paths":["tests/**"],"lanes":[{"name":"product","focus":"the product"}]}}\n' > "$WORK/c3.json"
script "$d" check-config.sh "$WORK/c3.json"
check "the red lane's own list of lanes is not this key" '[ "$code" = 0 ] && ! printf "%s" "$out" | grep -q "several gates may be in flight"' "$out"
cp "$WORK/c3.json" "$d/.claude/serial-build.json"
check "(and does not switch several gates on)" '! lib sb_lanes_on >/dev/null' ""

finish

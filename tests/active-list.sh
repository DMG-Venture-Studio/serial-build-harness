#!/bin/sh
# The active list ("roadmap": {"active": N}): at most N gates written out and not shipped. New work
# waits as a one-line Later gate, the backlog, and one is written out only when a place is free:
# the one most pending gates wait on, roadmap order breaking a tie. These tests cover what
# next-step.sh, draft-ahead.sh and status.sh then say, that without the key nothing changes, held
# stages, a list already over the size, an empty backlog, the one gate let in over the size when
# every active gate waits on it, the config check, and both ledger layouts.
#
# Usage: sh tests/active-list.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
export SB_FLEET="$WORK/no-fleet"

echo "== the active list, running with: $SHELL_UNDER_TEST"

field() { printf '%s\n' "$out" | sed -n "s/^$1: //p" | head -n 1; }
# cfg DIR [N] [EXTRA]: the config; without N the key is absent.
cfg() {
  _r=; [ -z "${2:-}" ] || _r=$(printf ',"roadmap":{"active":%s}' "$2")
  printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}%s%s}\n' "$_r" "${3:+,$3}" > "$1/.claude/serial-build.json"
}
# project DIR N: two gates written out (one, two), and a backlog: alpha, which nothing waits on;
# beta, which two lines wait on; gamma and delta, which wait on beta; epsilon, which waits on a
# question. Committed.
project() {
  mkdir -p "$1/.claude" "$1/docs"
  (cd "$1" && git init -q)
  cfg "$1" "$2"
  cat > "$1/docs/roadmap.md" <<'R'
# Roadmap

## Stage: one

Goal: a first gate.

### one

Builds: a greeting.

Depends on: none.

### two

Builds: a farewell.

Depends on: none.

Later:
- alpha: a bow. It waits on nothing.
- beta: a wave. It waits on nothing.
- gamma: a nod. It waits on `beta`.
- delta: a curtsy. It waits on `beta`.
- epsilon: a salute. It waits on the open question `which-hand`.
R
  printf '# Done\n' > "$1/docs/done.md"
  printf '# Open questions\n\n## which-hand\n\nWhich hand? Recommendation: the right.\n' > "$1/docs/open.md"
  commit "$1" scope
}
# ship DIR GATE: GATE has shipped: its section leaves the roadmap and the done record names it.
ship() {
  awk -v g="$2" '/^### / || /^## / || /^Later:/ { off = ($0 == "### " g) } !off' "$1/docs/roadmap.md" > "$WORK/r" && cp "$WORK/r" "$1/docs/roadmap.md"
  printf '\n## %s\n\nShipped.\n' "$2" >> "$1/docs/done.md"; commit "$1" "ship $2"
}
step() { script "$1" next-step.sh; }
ready() { script "$1" status.sh --ready; line=$(printf '%s\n' "$out" | grep '^Active list:'); }
# da DIR ARGS...: draft-ahead.sh with 8 idle cores, at most DA (3) sessions at once.
da() {
  _d=$1; shift
  (cd "$_d" && env SB_DRAFT_AHEAD="${DA:-3}" SB_CLAUDE="$WORK/fakeclaude" SB_AHEAD_CORES=8 SB_AHEAD_LOAD=0 "$SHELL_UNDER_TEST" "$S/draft-ahead.sh" "$@") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
}
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$WORK/fake.log" > "$WORK/fakeclaude"; chmod +x "$WORK/fakeclaude"

echo "-- without the key, everything reads as before"
o="$WORK/off"; project "$o" ""
step "$o"
check "the next step is the first written-out gate" '[ "$(field gate)" = one ] && [ "$(field step)" = draft ]' "$out"
ready "$o"
check "status.sh --ready has no active list line" '[ "$code" = 0 ] && [ -z "$line" ]' "$out"
da "$o" next
check "no one-line gate is written out while a gate is left to draft" '[ "$out" = "draft one
draft two" ]' "$out"
ship "$o" one; ship "$o" two
step "$o"
check "with nothing written out, the first one-line gate that waits on nothing, in roadmap order" '[ "$(field step)" = intake ] && [ "$(field gate)" = alpha ] && ! field run | grep -q roadmap.active' "$out"

echo "-- a full list blocks a write-out"
p="$WORK/p"; project "$p" 2
ready "$p"
check "the line counts the list and names the next to join: the most waited on" '[ "$line" = "Active list: 2 of 2; 5 in the backlog. The next to join is beta." ]' "$line"
step "$p"
check "with 2 of 2, the step is the first written-out gate, not a write-out" '[ "$(field gate)" = one ] && [ "$(field step)" = draft ]' "$out"
da "$p" next
check "draft-ahead takes no one-line gate" '[ "$out" = "draft one
draft two" ]' "$out"
da "$p" launch --except one
check "and says so in one line" 'printf "%s\n" "$out" | grep -qx "draft-ahead: the active list is full (2 of 2), so no gate is written out of the backlog until one ships" && ! printf "%s" "$out" | grep -q "writing out"' "$out"
da "$p" wait two
da "$p" land
da "$p" launch --except one
check "(said once)" '! printf "%s" "$out" | grep -q "is full"' "$out"
da "$p" wait two; da "$p" land

echo "-- a ship frees a place, and the right gate joins"
ship "$p" one
step "$p"
check "beta joins before two is planned" '[ "$(field step)" = intake ] && [ "$(field gate)" = beta ] && [ "$code" = 0 ]' "$out"
check "the why and the run line say why it was chosen" 'field why | grep -q "beta joins the active list from the backlog: 2 pending gate(s) wait on it" && field run | grep -q "one-line roadmap gate, beta, in full.*2 pending gate(s) wait on it.*commit message"' "$out"
da "$p" next
check "draft-ahead takes the same gate, ahead of the drafts" '[ "$(printf "%s\n" "$out" | head -n 1)" = "intake beta" ]' "$out"
DA=1 da "$p" launch --dry-run
check "while gates are left to draft, the free place is filled first" 'printf "%s" "$out" | grep -q "would write out the one-line gate beta ahead" && ! printf "%s" "$out" | grep -q "would draft"' "$out"
printf '# two\n\nAcceptance: it works.\n\n- [ ] Build it.\n\nBlocking open questions: none\n' > "$p/docs/plan.md"; commit "$p" "Plan: two"
step "$p"
check "a gate in flight goes on; the write-out beside it is draft-ahead's" '[ "$(field step)" = build ] && [ "$(field gate)" = two ]' "$out"
da "$p" next
check "which takes it while that gate is built" '[ "$out" = "intake beta" ]' "$out"
rm "$p/docs/plan.md"; commit "$p" "drop the plan"

echo "-- the tie: roadmap order"
t="$WORK/t"; project "$t" 3
sed 's/It waits on `beta`\./It waits on nothing./' "$t/docs/roadmap.md" > "$WORK/r" && cp "$WORK/r" "$t/docs/roadmap.md"; commit "$t" "nothing waits on beta"
step "$t"
check "with nothing waited on, the first in roadmap order, a free place filled though two are written out" '[ "$(field step)" = intake ] && [ "$(field gate)" = alpha ] && field why | grep -q "no pending gate waits on any"' "$out"

echo "-- held stages neither count nor get picked"
h="$WORK/h"; project "$h" 2
printf '\n## Stage: later-on\n\nGoal: more.\n\n### parked\n\nBuilds: x.\n\nDepends on: none.\n\nLater:\n- zeta: a hop. It waits on nothing.\n- eta: a skip. It waits on `zeta`.\n- theta: a jump. It waits on `zeta`.\n- iota: a leap. It waits on `zeta`.\n' >> "$h/docs/roadmap.md"
cfg "$h" 2 '"idle":{"held_stages":["later-on"]}'; commit "$h" "a held stage"
ready "$h"
check "the held gate does not count, and zeta, though most waited on, is not next" '[ "$line" = "Active list: 2 of 2; 5 in the backlog. The next to join is beta." ]' "$line"
ship "$h" one; ship "$h" two; ship "$h" alpha
cfg "$h" 9 '"idle":{"held_stages":["later-on"]}'
da "$h" next
check "nor written out ahead" '! printf "%s" "$out" | grep -q zeta && printf "%s" "$out" | grep -qx "intake beta"' "$out"

echo "-- over the size: nothing is removed, and none joins until enough have shipped"
v="$WORK/v"; project "$v" 1
ready "$v"
check "2 of 1" '[ "$line" = "Active list: 2 of 1; 5 in the backlog. The next to join is beta." ]' "$line"
ship "$v" one; step "$v"
check "1 of 1 after a ship: still none joins, and both written-out gates are as they were" '[ "$(field gate)" = two ] && [ "$(field step)" = draft ] && grep -qx "### two" "$v/docs/roadmap.md"' "$out"
ship "$v" two; step "$v"
check "a free place after the next ship" '[ "$(field step)" = intake ] && [ "$(field gate)" = beta ]' "$out"

echo "-- nothing to pick is not an error"
e="$WORK/e"; project "$e" 5
grep -v -e '^- ' "$e/docs/roadmap.md" > "$WORK/r" && cp "$WORK/r" "$e/docs/roadmap.md"; commit "$e" "no backlog"
step "$e"
check "an empty backlog: the list is just shorter, and the written-out gate goes on" '[ "$(field gate)" = one ] && [ "$(field step)" = draft ] && [ "$code" = 0 ]' "$out"
ship "$e" one; ship "$e" two; step "$e"
check "nothing left at all reads as before" '[ "$code" = 3 ] && [ "$(field step)" = none ] && [ "$(field why)" = "the roadmap has no pending gate" ]' "$out"
printf '\nLater:\n- epsilon: a salute. It waits on the open question `which-hand`.\n' >> "$e/docs/roadmap.md"; commit "$e" "a waiting line"
step "$e"
check "only a gate that waits: nothing to run, and why" '[ "$code" = 3 ] && [ "$(field step)" = none ] && field why | grep -q "none of the 1 one-line gate(s) in the backlog can be picked yet"' "$out"
ready "$e"
check "status says none can be picked" '[ "$line" = "Active list: 0 of 5; 1 in the backlog. None of them can be picked yet." ]' "$line"

echo "-- every active gate waits on the backlog: that gate is let in over the size"
d="$WORK/d"; project "$d" 2
awk '/^### / { g = $2 } /^Depends on:/ { if (g == "one") $0 = "Depends on: `gamma`."; else $0 = "Depends on: `one`." } { print }' "$d/docs/roadmap.md" > "$WORK/r" && cp "$WORK/r" "$d/docs/roadmap.md"; commit "$d" "stuck"
step "$d"
check "gamma waits on beta, so beta is the one to write out, and why is said" '[ "$(field step)" = intake ] && [ "$(field gate)" = beta ] && field why | grep -q "every active gate waits on a gate in the backlog, so it joins although the list is full"' "$out"
ready "$d"
check "status says it too" 'printf "%s" "$line" | grep -q "2 of 2; 5 in the backlog. The next to join is beta. It joins now, over the limit"' "$line"
da "$d" next
check "so does draft-ahead" '[ "$(printf "%s\n" "$out" | head -n 1)" = "intake beta" ]' "$out"
awk '/^### / { g = $2 } /^Depends on:/ && g == "two" { $0 = "Depends on: none." } { print }' "$d/docs/roadmap.md" > "$WORK/r" && cp "$WORK/r" "$d/docs/roadmap.md"; commit "$d" "two can be built"
step "$d"
check "one buildable active gate is enough to keep the list closed, and it is the one taken" '[ "$(field step)" = draft ] && [ "$(field gate)" = two ]' "$out"

echo "-- a lane's one-line gate with the list full"
l="$WORK/l"
mkdir -p "$l/.claude" "$l/docs/roadmap"
(cd "$l" && git init -q)
printf '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"lanes":{},"roadmap":{"active":1},"red":{"test_paths":["tests/**"]}}\n' > "$l/.claude/serial-build.json"
printf '# Done\n' > "$l/docs/done.md"; printf '# Open questions\n' > "$l/docs/open.md"
printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\nLater:\n- one: a greeting.\n- alpha: a bow. It waits on nothing.\n- beta: a wave. It waits on nothing.\n- gamma: a nod. It waits on `beta`.\n' > "$l/docs/roadmap.md"
printf '# one\n\nBuilds: a greeting.\n\nDepends on: none.\n' > "$l/docs/roadmap/one.md"
commit "$l" scope
(cd "$l" && SB_GATE=beta "$SHELL_UNDER_TEST" "$S/next-step.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "files layout: the lane waits, in one line that says why" '[ "$code" = 3 ] && [ "$(field step)" = waits ] && field why | grep -qx "the active list is full (1 of 1), so beta is not written out of the backlog until a gate ships"' "$out"

echo "-- the files layout counts the same"
ready "$l"
check "1 of 1, three in the backlog, the most waited on next" '[ "$line" = "Active list: 1 of 1; 3 in the backlog. The next to join is beta." ]' "$out"
mkdir -p "$l/docs/done"; printf '## one\n\nShipped.\n' > "$l/docs/done/one.md"; commit "$l" "ship one"
step "$l"
check "and a ship frees the place for it" '[ "$(field step)" = intake ] && [ "$(field gate)" = beta ]' "$out"

echo "-- a write-out ahead comes in while there is a place, and not once the list has filled"
# A stand-in session: writes the named gate out and commits it on its branch.
cat > "$WORK/writer" <<'W'
#!/bin/sh
g=$(printf '%s\n' "$*" | sed -n 's/.*one-line roadmap gate, \([a-z0-9-]*\),.*/\1/p')
[ -n "$g" ] || exit 0
printf '%s\n' "$*" >> "$WRITER_LOG"
awk -v g="$g" 'index($0, "- " g ": ") == 1 { next } /^Later:/ { print "### " g; print ""; print "Builds: written out."; print ""; print "Depends on: none."; print "" } { print }' docs/roadmap.md > r.t && mv r.t docs/roadmap.md
git add docs/roadmap.md && git commit -qm "Intake: write out $g"
W
chmod +x "$WORK/writer"; export WRITER_LOG="$WORK/writer.log"
ahead() { _d=$1; shift; (cd "$_d" && env SB_DRAFT_AHEAD=1 SB_CLAUDE="$WORK/writer" SB_AHEAD_CORES=8 SB_AHEAD_LOAD=0 "$SHELL_UNDER_TEST" "$S/draft-ahead.sh" "$@") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); }
w="$WORK/w"; project "$w" 3
ahead "$w" launch; ahead "$w" wait beta; ahead "$w" land
check "with a place free it is brought in" 'grep -qx "### beta" "$w/docs/roadmap.md" && grep -q "It joins the active list.*2 pending gate(s) wait on it" "$WRITER_LOG"' "$out"
w2="$WORK/w2"; project "$w2" 3
ahead "$w2" launch; ahead "$w2" wait beta; cfg "$w2" 2; commit "$w2" "a smaller list"; ahead "$w2" land
check "with the list filled meanwhile it is dropped, and said" '! grep -qx "### beta" "$w2/docs/roadmap.md" && printf "%s" "$out" | grep -q "beta was written out ahead and is not brought in: the active list has no place for it now"' "$out"

echo "-- a new session names the gate the list lets in"
ship "$w" one; ship "$w" two; ship "$w" beta
hook "$w" session-start.sh '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}'
check "the most waited on of the backlog" 'printf "%s" "$out" | grep -q "The next one-line gate is alpha;"' "$out"

echo "-- the config key"
script "$p" check-config.sh
expect "check-config reads it out" 0 "active list: at most 2 gate(s) written out at once"
for bad in 0 -1 1.5 '"lots"' '""' '[2]' 03; do
  cfg "$p" "$bad"; script "$p" check-config.sh
  check "$bad is refused" '[ "$code" -ne 0 ] && printf "%s" "$out" | grep -q "roadmap.active"' "$out"
done
printf '{"version":1,"owner":{"name":"Ada"},"roadmap":3}\n' > "$p/.claude/serial-build.json"; script "$p" check-config.sh
check "roadmap that is no object is refused" '[ "$code" -ne 0 ] && printf "%s" "$out" | grep -q "is an object"' "$out"

finish

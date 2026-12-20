#!/bin/sh
# The ledger as one file per gate and per question (the files layout): the migration into it,
# which must leave gate-items.sh printing the same bytes; the cap on a gate's size; a gate's
# whole life in it; several gates in flight; and a ledger a late branch left half in each layout.
#
# Usage: sh tests/ledger-files.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"

echo "== the ledger as one file per gate, running with: $SHELL_UNDER_TEST"

# lib EXPR: runs EXPR with lib.sh loaded, from the folder $LIBDIR, as a script does.
lib() {
  (cd "$LIBDIR" && SB_PLUGIN="$P" "$SHELL_UNDER_TEST" -c '. "$SB_PLUGIN/scripts/lib.sh"; SB_ROOT=$(pwd); '"$1") 2>&1
}
# entry SLUG BODY: a done entry with its checksum, as ship-gate.sh writes one.
entry() {
  _t=$(printf '## %s\n\n%s\n' "$1" "$2")
  printf '%s\n<!-- ship-gate %s -->\n' "$_t" "$(printf '%s\n' "$_t" | cksum | awk '{print $1 "-" $2}')"
}
# gate_body BUILDS DEPENDS: a written-out gate's nine sections.
gate_body() {
  cat <<EOF
Builds: $1

Demo: run it. Break it: give it nothing.

Depends on: $2

Decided: nothing yet.

Decide by proof: nothing.

Open: none.

QA: the test suite.

Tried to break:
- an empty name

Acceptance: the owner runs it and can say
"it works".
EOF
}
# single_project DIR: a project in the single layout that passes the canon check and holds every
# shape the migration must carry: a regressions stage, a code fence holding what looks like a
# Later list, a Filed as line, a tooling-fix section, a bold Later line, a done entry from before
# entries named a stage, an open question with a fenced heading; two releases' worth of history
# and a production ref.
single_project() {
  mkdir -p "$1/.claude" "$1/docs/decisions/sources" "$1/docs/tech" "$1/tests"
  (cd "$1" && git init -q)
  printf '{\n  "version": 1,\n  "owner": {"name": "Ada"},\n  "release": {"production": "production"},\n  "red": {"test_paths": ["tests/**"]}\n}\n' > "$1/.claude/serial-build.json"
  for f in design glossary tech/architecture; do printf '# %s\n\nPlain prose.\n' "${f##*/}" > "$1/docs/$f.md"; done
  {
    printf '# Roadmap\n\nWhat comes next, in order.\n\n## Stage: regressions\n\nGoal: every shipped gate still passes.\n\n### fix-old\n\n'
    gate_body 'the old proof passes again. It regressed.' 'none.'
    printf '\n## Stage: First steps\n\nGoal: the command greets a person.\n\n### greet-by-name\n\n'
    gate_body 'a greeting by name, with a "quoted" word. And a second sentence.' 'none.'
    printf '\n```\nLater:\n- not-a-gate: fake.\n```\n\n### greet-loud\n\n'
    gate_body 'a loud greeting.' 'greet-by-name (needs it),
old-shipped.'
    printf '\nLater:\n- greet-many: greet several names.\n  Filed as: #12\n- greet-all: greet everyone.\n\n## Tooling fixes\n\n- fix-thing: not a gate.\n\n## Stage: Second\n\nGoal: more.\n\n**Later (in order):**\n- second-a: a thing.\n'
  } > "$1/docs/roadmap.md"
  { printf '# Done\n\nShipped gates, oldest first.\n\n'
    entry ancient 'Date: 2026-10-01

Manual: the owner looked.

Tried to break: nothing found.

Accepted: "old"'; } > "$1/docs/done.md"
  printf '# Open questions\n\nAsked, not yet answered.\n\n## which-name\n\nWhich name is greeted first?\n\n```\n## not-a-question\n```\n\nBlocks: greet-loud\n\n## how-loud\n\nHow loud is loud?\n' > "$1/docs/open.md"
  printf 'exit 0\n' > "$1/tests/check.sh"
  commit "$1" scope
  (cd "$1" && git tag v0.1.0 && git branch production)
  { printf '\n'
    entry old-shipped 'Date: 2026-11-01

Stage: First steps

Summary: An older gate.

Proof:

    sh tests/check.sh

Tried to break: nothing found.

Accepted: "it works"
Accepted by: Ada'; } >> "$1/docs/done.md"
  commit "$1" "old-shipped shipped"
}
# items DIR OUT: what gate-items.sh prints over DIR under each set of flags it has, into OUT.
items() {
  for _a in "" "--releases" "--production production" "--production production --releases"; do
    printf -- '-- %s\n' "$_a"
    (cd "$1" && "$SHELL_UNDER_TEST" "$S/gate-items.sh" $_a .) 2>&1
  done > "$2"
}
head_of() { git -C "$1" rev-parse HEAD; }
clean() { [ -z "$(git -C "$1" status --porcelain)" ]; }

echo "-- the migration: one commit, and gate-items.sh prints the same bytes before and after"
base="$WORK/base"; single_project "$base"
m="$WORK/m"; cp -R "$base" "$m"
script "$m" check-canon.sh
expect "(the fixture passes the canon check as a single-layout ledger)" 0 "PASS  every roadmap gate has"
items "$m" "$WORK/items.before"
check "(the fixture has gates, questions, a release and a production ref to print)" 'grep -q "\"key\":\"release:v0.1.0\"" "$WORK/items.before" && grep -q "\"where\":\"staging\"" "$WORK/items.before" && grep -q "\"key\":\"question:which-name\"" "$WORK/items.before"' "$(cut -c 1-160 "$WORK/items.before")"
(cd "$m" && "$SHELL_UNDER_TEST" "$S/release-check.sh" v0.1.0 --at HEAD) > "$WORK/notes.before" 2>&1
was=$(head_of "$m")
script "$m" ledger-migrate.sh --dry-run
expect "a dry run says what it would move and that the items are identical" 0 "dry run: would move 3 written-out gate(s) to docs/roadmap/, 2 done entr(ies) to docs/done/, 2 open question(s) to docs/open/"
check "and leaves everything as it was: no commit, no file, the config untouched" '[ "$(head_of "$m")" = "$was" ] && clean "$m" && [ ! -e "$m/docs/roadmap" ] && [ ! -e "$m/docs/done" ] && ! grep -q layout "$m/.claude/serial-build.json"' "$(git -C "$m" status --porcelain)"
script "$m" ledger-migrate.sh
expect "the migration moves every gate, entry and question to a file of its own, in one commit" 0 "in one commit"
items "$m" "$WORK/items.after"
check "gate-items.sh prints the same bytes after it, with and without --releases and --production" 'cmp -s "$WORK/items.before" "$WORK/items.after"' "$(diff "$WORK/items.before" "$WORK/items.after" | cut -c 1-300 | head -n 6)"
check "that commit is the only one, and holds the ledger and the config and nothing else" '[ "$(git -C "$m" rev-parse HEAD~1)" = "$was" ] && clean "$m" && [ -z "$(git -C "$m" show --name-only --format= HEAD | grep -v -e "^docs/" -e "^\.claude/serial-build\.json$")" ]' "$(git -C "$m" show --name-only --format= HEAD)"
check "its message carries the item count and their checksum" 'git -C "$m" log -1 --format=%B | grep -q "prints the same [0-9]* item(s) before and after, checksum [0-9]*-[0-9]*"' "$(git -C "$m" log -1 --format=%B)"
check "the config names the layout, and is still the JSON it was" '[ "$(jget "$m/.claude/serial-build.json" ledger.layout)" = files ] && [ "$(jget "$m/.claude/serial-build.json" owner.name)" = Ada ] && [ "$(jget "$m/.claude/serial-build.json" release.production)" = production ]' "$(cat "$m/.claude/serial-build.json")"
check "a written-out gate is a file opening with its name, its fenced lines kept" '[ "$(sed -n 1p "$m/docs/roadmap/greet-by-name.md")" = "# greet-by-name" ] && grep -qx -- "- not-a-gate: fake." "$m/docs/roadmap/greet-by-name.md" && [ ! -e "$m/docs/roadmap/not-a-gate.md" ]' "$(cat "$m/docs/roadmap/greet-by-name.md" 2>&1)"
check "the roadmap is the index: no gate written out, one line each with the gate's first Builds sentence, in order" '! grep -q "^### " "$m/docs/roadmap.md" && [ "$(grep "^- " "$m/docs/roadmap.md" | tr "\n" "|")" = "- fix-old: the old proof passes again.|- greet-by-name: a greeting by name, with a \"quoted\" word.|- greet-loud: a loud greeting.|- greet-many: greet several names.|- greet-all: greet everyone.|- fix-thing: not a gate.|- second-a: a thing.|" ]' "$(cat "$m/docs/roadmap.md")"
check "a one-line gate keeps its Filed as line, the stages their goals, the tooling fixes their section" 'grep -A1 "^- greet-many: " "$m/docs/roadmap.md" | grep -qx "  Filed as: #12" && grep -qx "Goal: the command greets a person." "$m/docs/roadmap.md" && grep -qx "## Tooling fixes" "$m/docs/roadmap.md" && grep -qx "\*\*Later (in order):\*\*" "$m/docs/roadmap.md"' "$(cat "$m/docs/roadmap.md")"
check "each done entry is a file as ship-gate.sh wrote it, their order kept, and docs/done.md keeps its header" '[ "$(cat "$m/docs/done/ORDER")" = "ancient
old-shipped" ] && [ "$(sed -n 1p "$m/docs/done/old-shipped.md")" = "## old-shipped" ] && grep -q "^<!-- ship-gate [0-9-]* -->$" "$m/docs/done/old-shipped.md" && ! grep -q "^## " "$m/docs/done.md" && grep -qx "Shipped gates, oldest first." "$m/docs/done.md"' "$(cat "$m/docs/done.md"; ls "$m/docs/done")"
check "each open question is a file opening with its slug, a fenced heading kept inside it" '[ "$(cat "$m/docs/open/ORDER")" = "which-name
how-loud" ] && [ "$(sed -n 1p "$m/docs/open/which-name.md")" = "# which-name" ] && grep -qx "## not-a-question" "$m/docs/open/which-name.md" && [ ! -e "$m/docs/open/not-a-question.md" ] && ! grep -q "^## " "$m/docs/open.md"' "$(ls "$m/docs/open")"
script "$m" check-canon.sh
expect "the migrated ledger passes the canon check, each file checked where it is" 0 "PASS  every file of the ledger is named after the one gate, entry or question it holds"
check "(and every done entry still carries the checksum ship-gate.sh gave it)" 'printf "%s" "$out" | grep -q "^PASS  every done entry is as ship-gate.sh wrote it"' "$out"
script "$m" check-config.sh
expect "check-config says which layout the ledger is in" 0 "ledger: one file per gate and per question"
(cd "$m" && "$SHELL_UNDER_TEST" "$S/release-check.sh" v0.1.0 --at HEAD) > "$WORK/notes.after" 2>&1
check "release-check.sh writes the same notes for the gates shipped since the last tag" 'cmp -s "$WORK/notes.before" "$WORK/notes.after" && grep -q "^## old-shipped: An older gate\.$" "$WORK/notes.after" && ! grep -q ancient "$WORK/notes.after"' "$(cat "$WORK/notes.after")"
script "$m" ledger.sh show roadmap
check "the roadmap reads as one text again: each gate a section under its stage, the one-line gates after" '[ "$(printf "%s\n" "$out" | grep -e "^## " -e "^### " -e "^- greet" | tr "\n" "|")" = "## Stage: regressions|### fix-old|## Stage: First steps|### greet-by-name|### greet-loud|- greet-many: greet several names.|- greet-all: greet everyone.|## Tooling fixes|## Stage: Second|" ]' "$(printf '%s\n' "$out" | grep -e '^#' -e '^- ')"
script "$m" ledger.sh paths greet-loud
check "ledger.sh names each part's path for a gate" 'printf "%s\n" "$out" | grep -q "^gate	docs/roadmap/greet-loud.md	" && printf "%s\n" "$out" | grep -q "^plan	docs/plan/greet-loud.md	" && printf "%s\n" "$out" | grep -q "^red	docs/plan/greet-loud.red.md	" && printf "%s\n" "$out" | grep -q "^done	docs/done/greet-loud.md	"' "$out"
was=$(head_of "$m")
script "$m" ledger-migrate.sh
expect "run again, it says the ledger is migrated" 0 "already in the files layout"
check "and changes nothing" '[ "$(head_of "$m")" = "$was" ] && clean "$m"'

echo "-- the migration refuses, changing nothing, whatever would make it unsafe"
# refused DIR: nothing was written and nothing committed since $was.
refused() { [ "$(head_of "$1")" = "$was" ] && [ ! -e "$1/docs/roadmap" ] && [ ! -e "$1/docs/done" ] && [ ! -e "$1/docs/open" ] && ! grep -q layout "$1/.claude/serial-build.json"; }
r="$WORK/r-plan"; cp -R "$base" "$r"
printf '# greet-by-name\n\nAcceptance: it greets.\n\n- [ ] task\n\nProof:\n\n    sh tests/check.sh\n\nTried to break:\n- an empty name\n' > "$r/docs/plan.md"; commit "$r" "Plan: greet-by-name"
was=$(head_of "$r")
script "$r" ledger-migrate.sh
expect "a gate in flight: the red lane's record is checked against the plan's path, which a move would cut" 1 "a gate is in flight (greet-by-name)"
check "(nothing moved)" 'refused "$r" && clean "$r"'
r="$WORK/r-dirty"; cp -R "$base" "$r"; was=$(head_of "$r")
echo "More prose." >> "$r/docs/open.md"
script "$r" ledger-migrate.sh
expect "uncommitted changes under docs/: a failed migration is undone from the last commit" 1 "not committed"
check "(nothing moved, and the change is still there)" 'refused "$r" && grep -qx "More prose." "$r/docs/open.md"'
r="$WORK/r-copy"; cp -R "$base" "$r"
mkdir -p "$r/scripts/serial-build" && printf '#!/bin/sh\n# an older contract\n' > "$r/scripts/serial-build/gate-items.sh"; commit "$r" "an old copy of the emitter"
was=$(head_of "$r")
script "$r" ledger-migrate.sh
expect "a project copy of the emitter older than the plugin's: CI would read the migrated ledger as nothing shipped" 1 "scripts/serial-build/gate-items.sh differs from the plugin's"
check "(nothing moved, and the refusal names the command that refreshes the copy)" 'refused "$r" && printf "%s" "$out" | grep -q "gate-items.sh\" --install"' "$out"
(cd "$r" && sh "$S/gate-items.sh" --install . && sh "$S/release-check.sh" --install .) >/dev/null 2>&1; commit "$r" "the copies refreshed"
script "$r" ledger-migrate.sh
expect "with the copies refreshed and committed, it migrates" 0 "in one commit"
r="$WORK/r-canon"; cp -R "$base" "$r"
grep -v '^QA: ' "$r/docs/roadmap.md" > "$WORK/t" && cp "$WORK/t" "$r/docs/roadmap.md"; commit "$r" "a gate loses a section"
was=$(head_of "$r")
script "$r" ledger-migrate.sh
expect "a ledger the canon check fails is not moved" 1 "the canon check fails on the ledger as it stands"
check "(nothing moved)" 'refused "$r" && clean "$r"'
r="$WORK/r-slug"; cp -R "$base" "$r"
sed 's/^## how-loud$/## How loud/' "$r/docs/open.md" > "$WORK/t" && cp "$WORK/t" "$r/docs/open.md"; commit "$r" "a question with a heading that is no slug"
was=$(head_of "$r")
script "$r" ledger-migrate.sh
expect "a heading no file can be named after" 1 "these headings are not slugs"
check "(nothing moved)" 'refused "$r" && clean "$r"'
# An emitter that prints one more item once the ledger is in files: the plugin copied, its
# emitter wrapped. The migration must see the difference and put everything back.
r="$WORK/r-differ"; cp -R "$base" "$r"; was=$(head_of "$r")
bad="$WORK/badplugin"; mkdir -p "$bad" && cp -R "$P/scripts" "$bad/scripts" && mv "$bad/scripts/gate-items.sh" "$bad/scripts/gate-items-real.sh"
cat > "$bad/scripts/gate-items.sh" <<'EOF'
#!/bin/sh
sh "$(dirname "$0")/gate-items-real.sh" "$@" || exit $?
case " $* " in *" --stream "*) exit 0 ;; esac
[ -d docs/roadmap ] && echo '{"v":1,"key":"gate:made-up"}'
exit 0
EOF
(cd "$r" && "$SHELL_UNDER_TEST" "$bad/scripts/ledger-migrate.sh") > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
expect "when the items would differ, it refuses and names the first item that does" 1 "does not print the same items: the item gate:made-up is printed after and not before"
check "and puts everything back as it was" 'refused "$r" && clean "$r" && git -C "$r" diff --quiet HEAD' "$(git -C "$r" status --porcelain)"

echo "-- the cap on a written-out gate and a plan: 12,000 bytes, unless it was already larger"
pad() { awk -v n="$1" 'BEGIN { for (i = 0; i < n; i += 50) print "Forty-nine bytes of prose to fill a gate up with." }'; }
c="$WORK/cap"; cp -R "$base" "$c"
{ sed -n '1,/^### greet-loud$/p' "$c/docs/roadmap.md"; echo; gate_body 'a loud greeting.' 'greet-by-name.'; echo; pad 13000
  printf '\nLater:\n- greet-many: greet several names.\n\n## Stage: Second\n\nGoal: more.\n\nLater:\n- second-a: a thing.\n'; } > "$WORK/t" && cp "$WORK/t" "$c/docs/roadmap.md"
commit "$c" "a gate already larger than the cap"
script "$c" ledger-migrate.sh
expect "a gate already over the cap is moved as it is: the migration cuts nothing" 0 "in one commit"
script "$c" check-canon.sh
expect "and it is reported, not refused, while it does not grow" 0 "NOTE  over the cap of 12000 bytes since before this branch, and not grown (each may only shrink): docs/roadmap/greet-loud.md"
(cd "$c" && git checkout -q -b work)
pad 100 >> "$c/docs/roadmap/greet-loud.md"
script "$c" check-canon.sh
expect "grown on a branch, it fails" 1 "over the cap of 12000, and grew from"
git -C "$c" checkout -q -- docs/roadmap/greet-loud.md
sed '$d' "$c/docs/roadmap/greet-loud.md" > "$WORK/t" && cp "$WORK/t" "$c/docs/roadmap/greet-loud.md"; commit "$c" "the large gate, a line shorter"
script "$c" check-canon.sh
expect "shrunk, it passes" 0 "not grown (each may only shrink): docs/roadmap/greet-loud.md"
{ printf '# greet-all\n\n'; gate_body 'a greeting for everyone.' 'none.'; echo; pad 13000; } > "$c/docs/roadmap/greet-all.md"
printf '%s\n' '- greet-all: a greeting for everyone.' >> "$c/docs/roadmap.md"
script "$c" check-canon.sh
expect "a new gate over the cap fails" 1 "docs/roadmap/greet-all.md is "
check "(the refusal gives its size and the cap)" 'printf "%s" "$out" | grep -q "bytes, over the cap of 12000 for a gate file; cut it, or split the gate"' "$out"
sed 's/"layout": "files"/"layout": "files", "gate_bytes": 20000/' "$c/.claude/serial-build.json" > "$WORK/t" && cp "$WORK/t" "$c/.claude/serial-build.json"
script "$c" check-canon.sh
expect "\"ledger.gate_bytes\" sets another cap" 0 "PASS  no written-out gate or plan is over 20000 bytes"
git -C "$c" checkout -q -- .claude/serial-build.json; rm -f "$c/docs/roadmap/greet-all.md"; git -C "$c" checkout -q -- docs/roadmap.md
mkdir -p "$c/docs/plan"
{ printf '# greet-loud\n\nAcceptance: it is loud.\n\nProof:\n\n    sh tests/check.sh\n\nTried to break:\n- an empty name\n\n'; pad 13000; } > "$c/docs/plan/greet-loud.md"
script "$c" check-canon.sh
expect "the cap binds a plan too" 1 "docs/plan/greet-loud.md is "
sed '/^Forty-nine/d' "$c/docs/plan/greet-loud.md" > "$WORK/t" && cp "$WORK/t" "$c/docs/plan/greet-loud.md"
{ printf '## Red\n\n'; pad 13000; } > "$c/docs/plan/greet-loud.red.md"
script "$c" check-canon.sh
expect "what scripts add to a plan (its red record, its demo sections) is reported, never refused" 0 "NOTE  written by scripts and over 12000 bytes (reported, not refused): docs/plan/greet-loud.red.md"
script "$c" check-config.sh "$c/.claude/serial-build.json"
expect "(check-config accepts the migrated config)" 0 "may hold 12000 bytes"
printf '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"folders"}}\n' > "$WORK/cfg.json"
script "$c" check-config.sh "$WORK/cfg.json"
expect "check-config refuses a layout it does not know" 1 "\"ledger.layout\" is \"single\""
printf '{"version":1,"owner":{"name":"Ada"},\n"ledger":{\n"layout":\n"files"}}\n' > "$WORK/cfg.json"
script "$c" check-config.sh "$WORK/cfg.json"
expect "and one written so the scripts' one-line reading would miss it" 1 "write \"layout\": \"files\" on one line"

echo "-- the functions every script reads the ledger through, in the files layout"
LIBDIR="$m"
check "the layout is files" '[ "$(lib sb_layout)" = files ]' "$(lib sb_layout)"
got=$(lib 'sb_roadmap_file; sb_roadmap_file g; sb_plan_file g; sb_demo_file g; sb_red_file g; sb_open_file q; sb_done_file g; sb_done_file old-shipped')
want='docs/roadmap.md
docs/roadmap/g.md
docs/plan/g.md
docs/plan/g.demo.md
docs/plan/g.red.md
docs/open/q.md
docs/done/g.md
docs/done/old-shipped.md'
check "each gate and question has paths of its own" '[ "$got" = "$want" ]' "$got"
check "the plan is kept in three files" '[ "$(lib "sb_plan_paths g" | tr "\n" " ")" = "docs/plan/g.md docs/plan/g.demo.md docs/plan/g.red.md " ]' "$(lib 'sb_plan_paths g')"
check "no gate is in flight without a plan, and the plan's path then names no file" '! lib sb_active_gate >/dev/null && [ ! -e "$m/$(lib sb_plan_file)" ]' "$(lib sb_plan_file)"
check "only ship-gate.sh writes under docs/done/, and the header file beside it" 'lib "sb_is_done_path docs/done/old-shipped.md" >/dev/null && lib "sb_is_done_path docs/done/ORDER" >/dev/null && lib "sb_is_done_path docs/done.md" >/dev/null && ! lib "sb_is_done_path docs/roadmap/greet-loud.md" >/dev/null'
check "a view is the part as one text, built outside the project" 'v=$(lib sb_done_view) && [ "${v#"$m"/}" = "$v" ] && [ "$(grep -c "^## " "$v")" = 2 ] && v=$(lib sb_open_view) && [ "$(grep "^## " "$v" | tr "\n" " ")" = "## which-name ## not-a-question ## how-loud " ]' "$(lib sb_done_view)"
check "a gate as a commit held it comes back as its section" '[ "$(lib "sb_roadmap_at HEAD greet-loud" | sed -n 1p)" = "### greet-loud" ] && lib "sb_roadmap_at HEAD greet-loud" | grep -q "^Builds: a loud greeting\.$"' "$(lib 'sb_roadmap_at HEAD greet-loud' | head -n 3)"

# files_project DIR: a project that starts in the files layout, one stage, its first gate written out.
files_project() {
  mkdir -p "$1/.claude" "$1/docs/decisions/sources" "$1/docs/tech" "$1/docs/roadmap" "$1/src" "$1/tests"
  (cd "$1" && git init -q)
  printf '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"files"},"red":{"test_paths":["tests/**"]}}\n' > "$1/.claude/serial-build.json"
  for f in design glossary tech/architecture; do printf '# %s\n\nPlain prose.\n' "${f##*/}" > "$1/docs/$f.md"; done
  printf '# Done\n' > "$1/docs/done.md"; printf '# Open questions\n' > "$1/docs/open.md"
  printf '# Roadmap\n\n## Stage: one\n\nGoal: Ada is greeted and seen off by name.\n\nLater:\n- first-gate: a greeting.\n- second-gate: says goodbye\n' > "$1/docs/roadmap.md"
  { printf '# first-gate\n\n'; gate_body 'a greeting.' 'none.'; } > "$1/docs/roadmap/first-gate.md"
  echo 'x = 1' > "$1/src/app.py"
  printf 'exit 0\n' > "$1/tests/check.sh"; printf 'exit 0\n' > "$1/tests/check2.sh"
  echo "# Source: red-breaker output, verbatim" > "$1/docs/decisions/sources/red-first-gate-2026-10-02.md"
  commit "$1" scope
}
# a_plan GATE DEMO-BY: a plan, every task but the red lane's ticked.
a_plan() {
  cat <<EOF
# $1

Demo by: $2

Acceptance: Ada runs it and can say it greets her by name.

- [x] Print the greeting.
- [x] Refuse an empty name.
- [ ] Run /serial-build:red on this gate, from a fresh session and never the builder's; its fixer
      fixes every red finding it reproduces.

Proof (the commands done will re-run):

    sh tests/check.sh
    sh tests/check2.sh

Tried to break (the red lane attempts at least these):
- an empty name

Blocking open questions: none
EOF
}
red_clear='## Red

Red run: 2026-10-02, 1 attempts, 0 findings. Source: `red-first-gate-2026-10-02`.

Attempts that found nothing:
- an empty name: refused, naming the field
'
gi_line() { printf '%s\n' "$out" | grep "\"key\":\"$1\""; }
accw() { (cd "$1" && "$SHELL_UNDER_TEST" "$S/next-step.sh" 2>/dev/null) | sed -n 's/^accepted: //p'; }

echo "-- a gate's whole life in the files layout: planned, attacked, shipped, a proof retired, regressed"
lf="$WORK/lf"; files_project "$lf"
script "$lf" check-canon.sh
expect "(a project that starts in the files layout passes the canon check)" 0 "PASS  every file of the ledger"
script "$lf" next-step.sh
check "with no plan, the next gate is the first one written out" 'printf "%s" "$out" | grep -qx "gate: first-gate" && printf "%s" "$out" | grep -q "^why: the next roadmap gate, first-gate, has no plan"' "$out"
mkdir -p "$lf/docs/plan"; a_plan first-gate "agent (a command with exact output, nothing judged by feel)" > "$lf/docs/plan/first-gate.md"; commit "$lf" "Plan: first-gate, built"
script "$lf" next-step.sh
expect "a plan in docs/plan/ puts its gate in flight" 0 "step: red"
script "$lf" gate-items.sh
check "its item is active and links the plan where it is" 'gi_line gate:first-gate | grep -q "\"state\":\"active\",\"parent\":\"stage:one\"" && gi_line gate:first-gate | grep -q "\"label\":\"Plan\",\"path\":\"docs/plan/first-gate.md\"" && [ "$(printf "%s\n" "$out" | grep -c "\"key\":\"gate:first-gate\"")" = 1 ]' "$(gi_line gate:first-gate)"
script "$lf" next-step.sh park "Which name comes first?"
expect "a question for the owner is parked in the plan" 0 "parked at the top of docs/plan/first-gate.md"
script "$lf" next-step.sh answer "The given name."
check "and their answer recorded there, committed" '[ "$code" = 0 ] && grep -q "^Answered: Which name comes first? The owner said: \"The given name.\"$" "$lf/docs/plan/first-gate.md" && clean "$lf"' "$out"
script "$lf" ship-gate.sh first-gate --accepted "Demo by: agent, in the plan the owner approved: the gate is accepted on its proofs."
expect "it does not ship before the red lane has run" 1 "does not ship while the red lane"
printf '%s' "$red_clear" > "$lf/docs/plan/first-gate.red.md"; commit "$lf" "red, clear"
script "$lf" red-status.sh
expect "the red record beside the plan is read, and checked against that file's history" 0 "first-gate"
script "$lf" next-step.sh
expect "red clear: the gate is accepted on its proofs" 0 "step: accept"
index_was=$(cksum < "$lf/docs/roadmap.md")
script "$lf" ship-gate.sh first-gate --accepted "$(accw "$lf")"
expect "it ships into a file of its own" 0 "first-gate moved to docs/done/first-gate.md"
check "the entry is as ship-gate.sh writes one, with its stage and its checksum" '[ "$(sed -n 1p "$lf/docs/done/first-gate.md")" = "## first-gate" ] && grep -qx "Stage: one" "$lf/docs/done/first-gate.md" && grep -qx "Summary: a greeting." "$lf/docs/done/first-gate.md" && grep -q "^<!-- ship-gate [0-9-]* -->$" "$lf/docs/done/first-gate.md"' "$(cat "$lf/docs/done/first-gate.md" 2>&1)"
check "the ship edited no file two gates share: the index and docs/done.md are as they were" '[ "$(cksum < "$lf/docs/roadmap.md")" = "$index_was" ] && git -C "$lf" diff --quiet HEAD -- docs/done.md docs/roadmap.md' "$(git -C "$lf" status --porcelain)"
check "the gate's roadmap file and its plan's files are gone, the plan filed whole as a decision source" '[ ! -e "$lf/docs/roadmap/first-gate.md" ] && [ -z "$(ls "$lf/docs/plan" 2>/dev/null)" ] && grep -q "^Red run: 2026-10-02" "$lf"/docs/decisions/sources/plan-first-gate-*.md && grep -q "^# first-gate$" "$lf"/docs/decisions/sources/plan-first-gate-*.md' "$(ls "$lf/docs/plan" "$lf/docs/decisions/sources")"
commit "$lf" "Handoff: first-gate"
script "$lf" check-canon.sh
expect "the canon check passes on the shipped gate" 0 "PASS  every done entry is as ship-gate.sh wrote it"
script "$lf" gate-items.sh
check "its item is shipped, under its stage, once" 'gi_line gate:first-gate | grep -q "\"state\":\"shipped\",\"parent\":\"stage:one\"" && [ "$(printf "%s\n" "$out" | grep -c "\"key\":\"gate:first-gate\"")" = 1 ]' "$(gi_line gate:first-gate)"
script "$lf" next-step.sh
check "every reader passes over the shipped gate's line in the index: the next gate is the one after" 'printf "%s" "$out" | grep -q "the next one-line gate is second-gate"' "$out"
script "$lf" run-proofs.sh
expect "the handoff re-runs the shipped gate's proofs from its file" 0 "sh tests/check2.sh"
printf 'Date: 2026-10-24\n\n## Decided\n\n- The second check, tests/check2.sh, runs weekly instead.\n\n## Rejected\n\n- Keeping it.\n\n## Reopens if\n\n- It finds something.\n' > "$lf/docs/decisions/2026-10-24-red-weekly.md"; commit "$lf" "a decision"
script "$lf" ship-gate.sh --retire-proof first-gate "sh tests/check2.sh" --decision red-weekly --owner-said "Run it weekly instead."
expect "a proof is retired from the entry's own file" 0 "is retired from first-gate's proof"
check "the entry lost the command, says why, and the commit holds that file and the old entry's source only" '! grep -qx "    sh tests/check2.sh" "$lf/docs/done/first-gate.md" && grep -q "^Retired: .sh tests/check2.sh. from the proof" "$lf/docs/done/first-gate.md" && [ "$(git -C "$lf" show --name-only --format= HEAD | grep -c -v -e "^docs/done/first-gate\.md$" -e "^docs/decisions/sources/retired-first-gate-")" = 0 ] && clean "$lf"' "$(git -C "$lf" show --name-only --format= HEAD)"
script "$lf" check-canon.sh
expect "(the rewritten entry carries a checksum that holds)" 0 "PASS  every done entry is as ship-gate.sh wrote it"
script "$lf" ship-gate.sh --regress first-gate --failed "boom: the greeting is gone"
expect "a shipped gate whose proof fails goes back to the roadmap" 0 "first-gate is back at the top of the roadmap as a regression gate"
check "as its own file, marked a regression; its entry is gone and the index is not edited" 'sed -n 3p "$lf/docs/roadmap/first-gate.md" | grep -qx "Stage: regressions" && [ ! -e "$lf/docs/done/first-gate.md" ] && [ "$(cksum < "$lf/docs/roadmap.md")" = "$index_was" ] && grep -q "boom: the greeting is gone" "$lf/docs/decisions/sources/regression-first-gate.md"' "$(cat "$lf/docs/roadmap/first-gate.md" 2>&1)"
commit "$lf" "first-gate regressed"
script "$lf" gate-items.sh
check "its item is pending again, under the regressions stage, once, though the index still lists it under its old stage" 'gi_line gate:first-gate | grep -q "\"state\":\"ready\",\"parent\":\"stage:regressions\"" && [ "$(printf "%s\n" "$out" | grep -c "\"key\":\"gate:first-gate\"")" = 1 ] && printf "%s\n" "$out" | sed -n 1p | grep -q "\"key\":\"stage:regressions\""' "$(printf '%s\n' "$out" | cut -c 1-120)"
script "$lf" next-step.sh
check "and it is the next gate" 'printf "%s" "$out" | grep -qx "gate: first-gate"' "$out"
script "$lf" check-canon.sh
expect "(a regression gate needs no line in the index)" 0 "PASS  every file of the ledger"

echo "-- the driver runs a gate the owner demos, in the files layout"
cat > "$WORK/fakeclaude" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" | sed 's/ --output-format json//' >> "$FAKE_LOG"
prompt=
while [ $# -gt 0 ]; do [ "$1" = -p ] && prompt=${2:-}; shift; done
trap 'printf "{\"type\":\"result\",\"total_cost_usd\":0}\n"' EXIT
case "$prompt" in
  *"unticked tasks"*)
    # What the plan's task orders (a decision record by its slug, closing the open question of
    # that name), and a change to the gate's roadmap file that the plan did not order.
    sed 's/^- \[ \] Refuse/- [x] Refuse/' docs/plan/first-gate.md > p.tmp && mv p.tmp docs/plan/first-gate.md
    printf 'Date: 2026-10-02\n\n## Decided\n\n- An empty name is greeted as a guest.\n\n## Rejected\n\n- Refusing it.\n\n## Reopens if\n\n- Never.\n' > docs/decisions/2026-10-02-guest-greeting.md
    rm docs/open/guest-greeting.md
    sed 's/^Builds: a greeting\.$/Builds: a greeting, guests included./' docs/roadmap/first-gate.md > r.tmp && mv r.tmp docs/roadmap/first-gate.md
    git add -A && git commit -qm "build, recording the decision the plan orders" ;;
  /serial-build:red*)
    printf '%s' "$FAKE_RED" > docs/plan/first-gate.red.md && git add -A && git commit -qm red ;;
  /serial-build:demo-brief*)
    printf '## Demo brief\n\nWhat to do: run it with your name.\n\n## Agent demo\n\nResult: passed\n' > docs/plan/first-gate.demo.md
    sh "$FAKE_S/next-step.sh" mark-brief && git add -A && git commit -qm brief && sh "$FAKE_S/next-step.sh" mark-agent-demo passed && git add -A && git commit -qm "agent demo" ;;
esac
EOF
chmod +x "$WORK/fakeclaude"
export FAKE_LOG="$WORK/fake.log" FAKE_S="$S" FAKE_RED="$red_clear"
: > "$FAKE_LOG"
drive() { _d=$1; shift; (cd "$_d" && SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --budget 1000 "$@") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out"); err=; }
dr="$WORK/dr"; files_project "$dr"
mkdir -p "$dr/docs/plan" "$dr/docs/open"
a_plan first-gate owner | sed 's/^- \[x\] Refuse an empty name\./- [ ] Refuse an empty name.\
      Record it as the decision record `guest-greeting`, which closes that open question./' > "$dr/docs/plan/first-gate.md"
printf '# guest-greeting\n\nGreet an empty name as a guest?\n' > "$dr/docs/open/guest-greeting.md"
printf '# later-idea\n\nSomething else.\n' > "$dr/docs/open/later-idea.md"
commit "$dr" "Plan: first-gate"
drive "$dr"
expect "build, red lane and demo brief run, and the driver stops at the owner's demo" 2 "stopped for the owner at demo"
check "(those three sessions, in that order)" '[ "$(sed -n "s/^-p \([^ ]*\).*/\1/p" "$FAKE_LOG" | tr "\n" " ")" = "Continue /serial-build:red /serial-build:demo-brief " ]' "$(cut -c 1-60 "$FAKE_LOG")"
check "the build's changes to what the owner decides are held by file: the gate's own roadmap file unplanned, the question's removed file and the decision record as the plan ordered" 'printf "%s\n" "$out" | grep -A1 "^Not in the approved plan (read these first):$" | grep -qx "docs/roadmap/first-gate.md" && printf "%s\n" "$out" | grep -A2 "^Ordered by the approved plan:$" | grep -qx "docs/decisions/2026-10-02-guest-greeting.md" && printf "%s\n" "$out" | grep -A2 "^Ordered by the approved plan:$" | grep -qx "docs/open/guest-greeting.md"' "$out"
check "the plan the owner approved holds no section a script wrote: the demo marks and the red record are in the files beside it" '! grep -q "^## " "$dr/docs/plan/first-gate.md" && grep -q "^Refreshed: red clear at [0-9a-f]*\.$" "$dr/docs/plan/first-gate.demo.md" && grep -q "^Agent demo ran at [0-9a-f]*: passed\.$" "$dr/docs/plan/first-gate.demo.md" && grep -q "^Red run: " "$dr/docs/plan/first-gate.red.md"' "$(ls "$dr/docs/plan")"
script "$dr" ship-gate.sh first-gate --accepted "Yes, it greets me by name."
expect "nothing ships while the hold stands" 1 "does not ship yet: a build session changed what only the owner decides"
drive "$dr" --reviewed --max-steps 0
script "$dr" ship-gate.sh first-gate --accepted "Yes, it greets me by name."
expect "once the owner has read it, their acceptance ships the gate" 0 "first-gate moved to docs/done/first-gate.md"
check "(the entry carries their words, and the plan as filed holds the brief, the agent's run and the red record)" 'grep -qx "Accepted: \"Yes, it greets me by name.\"" "$dr/docs/done/first-gate.md" && grep -q "^## Demo brief" "$dr"/docs/decisions/sources/plan-first-gate-*.md && grep -q "^## Agent demo" "$dr"/docs/decisions/sources/plan-first-gate-*.md && grep -q "^## Red" "$dr"/docs/decisions/sources/plan-first-gate-*.md' "$(cat "$dr/docs/done/first-gate.md" 2>&1)"

echo "-- a red finding demoted on the owner's word, in the files layout"
dm="$WORK/dm"; files_project "$dm"
mkdir -p "$dm/docs/plan"; a_plan first-gate owner > "$dm/docs/plan/first-gate.md"
printf 'exit 1\n' > "$dm/tests/red_empty.sh"; commit "$dm" "Plan: first-gate, and a red test"
blob=$(git -C "$dm" hash-object tests/red_empty.sh)
printf '## Red\n\nRed run: 2026-10-02, 1 attempts, 1 findings. Source: `red-first-gate-2026-10-02`.\n\n- red-empty-statement: an empty name crashes instead of being refused. Test: `tests/red_empty.sh@%s`. Reproduce: `sh tests/red_empty.sh`.\n\nAttempts that found nothing:\n- an empty name: see the finding\n' "$blob" > "$dm/docs/plan/first-gate.red.md"; commit "$dm" "red, one finding"
script "$dm" red-status.sh
expect "(the finding is open)" 1 "red-empty-statement"
script "$dm" ship-gate.sh --demote red-empty-statement --owner-said "Not worth fixing now."
expect "the demotion is recorded" 0 "red-empty-statement demoted on the owner's word and committed"
check "in the red record's own file, which is all the commit holds" 'grep -qx "Demoted red-empty-statement: \"Not worth fixing now.\"" "$dm/docs/plan/first-gate.red.md" && [ "$(git -C "$dm" show --name-only --format= HEAD)" = docs/plan/first-gate.red.md ] && ! grep -q Demoted "$dm/docs/plan/first-gate.md"' "$(git -C "$dm" show --name-only --format= HEAD)"
script "$dm" red-status.sh
expect "and the red lane's record is clear with it" 0 "DEMOTED   red-empty-statement"

echo "-- several gates in flight: each plan is its own file, and a script is told which it works on"
tw="$WORK/tw"; files_project "$tw"
{ printf '# second-gate\n\n'; gate_body 'a goodbye.' 'first-gate.'; } > "$tw/docs/roadmap/second-gate.md"
mkdir -p "$tw/docs/plan"
a_plan first-gate owner > "$tw/docs/plan/first-gate.md"
a_plan second-gate owner | sed 's/^- \[x\] Refuse/- [ ] Refuse/' > "$tw/docs/plan/second-gate.md"
commit "$tw" "two plans"
script "$tw" gate-items.sh
check "both gates are active, each linking its own plan, and their stage is active" 'gi_line gate:first-gate | grep -q "\"state\":\"active\"" && gi_line gate:first-gate | grep -q "\"path\":\"docs/plan/first-gate.md\"" && gi_line gate:second-gate | grep -q "\"state\":\"active\"" && gi_line gate:second-gate | grep -q "\"path\":\"docs/plan/second-gate.md\"" && gi_line stage:one | grep -q "\"state\":\"active\""' "$(printf '%s\n' "$out" | cut -c 1-200)"
check "each carries its own step: one built and waiting for the red lane, one still being built" 'gi_line gate:first-gate | grep -q "\"step\":\"red\"" && gi_line gate:second-gate | grep -q "\"step\":\"building\""' "$(printf '%s\n' "$out" | grep -o '"step":"[a-z]*"' | tr '\n' ' ')"
script "$tw" next-step.sh
expect "with no gate named, the next step is refused, never guessed" 1 "several gates are in flight (first-gate second-gate)"
(cd "$tw" && SB_GATE=second-gate "$SHELL_UNDER_TEST" "$S/next-step.sh") > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
check "SB_GATE names the gate this checkout works on" '[ "$code" = 0 ] && printf "%s" "$out" | grep -qx "gate: second-gate" && printf "%s" "$out" | grep -qx "step: build"' "$out"
(cd "$tw" && SB_GATE=first-gate "$SHELL_UNDER_TEST" "$S/next-step.sh") > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
check "and each gate has its own step" 'printf "%s" "$out" | grep -qx "gate: first-gate" && printf "%s" "$out" | grep -qx "step: red"' "$out"
script "$tw" next-step.sh answer "Yes."
check "answer with no gate named and no question parked says which gates are in flight, not that docs/plan/<gate>.md has none" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "no gate in flight has a parked question" && printf "%s" "$out" | grep -q "first-gate, second-gate" && ! printf "%s" "$out" | grep -q "<gate>"' "$out"
script "$tw" next-step.sh mark-brief
check "a mark with no gate named names the gates in flight and how to name one" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "several gates are in flight (first-gate, second-gate), so say which one: SB_GATE=<gate> sh .*next-step.sh\" mark-brief"' "$out"
(cd "$tw" && SB_GATE=second-gate "$SHELL_UNDER_TEST" "$S/next-step.sh" park "Greet a guest?") > "$WORK/out" 2>&1
script "$tw" next-step.sh answer "Yes, greet a guest."
check "answer with no gate named takes the only gate in flight with a parked question" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "second-gate is the only gate in flight with a parked question" && grep -q "^Answered: Greet a guest? The owner said: \"Yes, greet a guest.\"$" "$tw/docs/plan/second-gate.md" && ! grep -q "^Answered" "$tw/docs/plan/first-gate.md"' "$out"
(cd "$tw" && SB_GATE=second-gate "$SHELL_UNDER_TEST" "$S/next-step.sh" park "Greet loudly?" && SB_GATE=first-gate "$SHELL_UNDER_TEST" "$S/next-step.sh" park "Greet twice?") > "$WORK/out" 2>&1
script "$tw" next-step.sh answer "No."
check "with a question parked in two gates, answer names both and how to say whose" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "several gates in flight have a parked question (first-gate, second-gate), so say whose answer this is: SB_GATE=<gate>"' "$out"
(cd "$tw" && SB_GATE=nope "$SHELL_UNDER_TEST" "$S/next-step.sh" answer "No.") > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
check "SB_GATE naming no gate in flight is said so" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "SB_GATE names nope, which is not in flight here"' "$out"
(cd "$tw" && SB_GATE=first-gate "$SHELL_UNDER_TEST" "$S/next-step.sh" answer "No." && SB_GATE=second-gate "$SHELL_UNDER_TEST" "$S/next-step.sh" answer "No.") > /dev/null 2>&1
LIBDIR="$tw"
check "the gate in flight is ambiguous (status 2) until one is named" 'lib sb_active_gate >/dev/null; [ $? = 2 ] && [ "$(SB_GATE=second-gate lib sb_active_gate)" = second-gate ] && [ "$(lib sb_plans | tr "\n" " ")" = "first-gate second-gate " ]' "$(lib sb_plans)"
script "$tw" check-canon.sh
expect "the canon check reads every plan, and says how many gates are in flight" 0 "NOTE  2 gates are in flight (first-gate second-gate)"
(cd "$tw" && "$SHELL_UNDER_TEST" "$S/release-check.sh" none --at HEAD) > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
expect "a commit with plans under docs/plan/ has gates in flight, so it is not released" 1 "has the gate first-gate second-gate in flight"
script "$tw" status.sh
check "status lists both gates in flight" 'printf "%s\n" "$out" | grep -q "^  - first-gate: .*being attacked by the red lane" && printf "%s\n" "$out" | grep -q "^  - second-gate: .*being built"' "$out"
hook "$tw" session-start.sh '{"session_id":"s2","source":"startup"}'
expect "session start says where the ledger is" 0 "this project keeps its ledger as one file per gate and per question"
check "and that several gates are in flight" 'printf "%s" "$out" | grep -q "several gates are in flight (first-gate second-gate)"' "$out"

echo "-- the write guard in the files layout"
hook "$m" guard-generated.sh "$(write_input "$m/docs/done/old-shipped.md")"
expect "a hand edit to a done entry's file is refused" 2 "Refusing a hand edit to docs/done/old-shipped.md"
hook "$m" guard-generated.sh "$(write_input "$m/docs/done/new-gate.md")"
expect "and so is writing a new one by hand" 2 "Refusing a hand edit to docs/done/new-gate.md"
hook "$m" guard-generated.sh "$(write_input "$m/docs/roadmap/greet-loud.md")"
silent "a gate's roadmap file is the owner's to change, through intake"

echo "-- a ledger a late branch left half in each layout: read whole, and migrated by moving only the rest"
x="$WORK/mixed"; cp -R "$m" "$x"
# A branch cut before the migration, merged after it: a gate written out and a question added the old way.
gate_body 'a late thing.' 'none.' > "$WORK/late"
awk -v f="$WORK/late" '{ print } /^Goal: more\.$/ { print ""; print "### late-gate"; print ""; while ((getline l < f) > 0) print l }' "$x/docs/roadmap.md" > "$WORK/t" && cp "$WORK/t" "$x/docs/roadmap.md"
printf '\n## late-question\n\nAsked on a late branch?\n' >> "$x/docs/open.md"
commit "$x" "a late branch, merged"
script "$x" gate-items.sh
check "both are read beside the files" 'gi_line gate:late-gate | grep -q "\"state\":\"ready\",\"parent\":\"stage:second\"" && gi_line question:late-question | grep -q "\"state\":\"open\"" && gi_line gate:greet-loud | grep -q "\"state\":\"ready\""' "$(printf '%s\n' "$out" | cut -c 1-100)"
script "$x" check-canon.sh
expect "(the canon check passes on it)" 0 "PASS  every roadmap gate has"
items "$x" "$WORK/mixed.before"
script "$x" ledger-migrate.sh
expect "the migration moves only what is still in the three files" 0 "moved 1 written-out gate(s) to docs/roadmap/, 0 done entr(ies) to docs/done/, 1 open question(s) to docs/open/"
items "$x" "$WORK/mixed.after"
check "and the items are the same bytes" 'cmp -s "$WORK/mixed.before" "$WORK/mixed.after"' "$(diff "$WORK/mixed.before" "$WORK/mixed.after" | cut -c 1-300 | head -n 4)"
check "the late gate and question are files now, the question after those already there" '[ -f "$x/docs/roadmap/late-gate.md" ] && grep -qx -- "- late-gate: a late thing." "$x/docs/roadmap.md" && [ -f "$x/docs/open/late-question.md" ] && ! grep -q "^## " "$x/docs/open.md" && ! grep -q "^### " "$x/docs/roadmap.md"' "$(cat "$x/docs/roadmap.md")"

echo "-- pruning the index: the line of a shipped gate, which ship-gate.sh leaves, is cleared on the default branch"
pr="$WORK/prune"; files_project "$pr"
mkdir -p "$pr/docs/plan"; a_plan first-gate "agent (a command with exact output, nothing judged by feel)" > "$pr/docs/plan/first-gate.md"; commit "$pr" "Plan: first-gate, built"
printf '%s' "$red_clear" > "$pr/docs/plan/first-gate.red.md"; commit "$pr" "red, clear"
script "$pr" ship-gate.sh first-gate --accepted "$(accw "$pr")"; commit "$pr" "Handoff: first-gate"
items_plain() { (cd "$1" && "$SHELL_UNDER_TEST" "$S/gate-items.sh" .); }
items_plain "$pr" > "$WORK/prune.before"
script "$pr" ledger-migrate.sh --prune
expect "the shipped gate's line is pruned" 0 "pruned from the index of docs/roadmap.md the line of each shipped gate: first-gate"
items_plain "$pr" > "$WORK/prune.after"
check "the index lost that line and nothing else, and the items are the same bytes" '! grep -q "^- first-gate: " "$pr/docs/roadmap.md" && grep -qx -- "- second-gate: says goodbye" "$pr/docs/roadmap.md" && cmp -s "$WORK/prune.before" "$WORK/prune.after"' "$(cat "$pr/docs/roadmap.md")"
script "$pr" ledger-migrate.sh --prune
expect "with nothing to prune, it says so" 0 "nothing to prune"
commit "$pr" "the index, pruned"; (cd "$pr" && git tag v0.1.0)
script "$pr" gate-items.sh --releases
check "a release tagged on a files-layout ledger lists the gates whose files it holds" 'gi_line release:v0.1.0 | grep -q "\"gates\":\[\"gate:first-gate\"\]" && gi_line gate:first-gate | grep -q "\"release\":\"v0.1.0\""' "$(gi_line release:v0.1.0)"
(cd "$pr" && "$SHELL_UNDER_TEST" "$S/release-check.sh" v0.1.0) > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
expect "and with nothing shipped since, there is nothing to release" 3 "no gate shipped since v0.1.0"
(cd "$pr" && "$SHELL_UNDER_TEST" "$S/release-check.sh" none) > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
expect "release-check.sh proposes a release from the entries' files" 0 "## first-gate: a greeting."

echo "-- the owner's demo of a stage, owed when its last gate ships, in the files layout"
so="$WORK/so"; files_project "$so"
grep -v '^- second-gate: ' "$so/docs/roadmap.md" > "$WORK/t" && cp "$WORK/t" "$so/docs/roadmap.md"
mkdir -p "$so/docs/plan"; a_plan first-gate "agent (a command with exact output, nothing judged by feel)" > "$so/docs/plan/first-gate.md"; commit "$so" "Plan: first-gate, the only gate of its stage"
printf '%s' "$red_clear" > "$so/docs/plan/first-gate.red.md"; commit "$so" "red, clear"
script "$so" ship-gate.sh first-gate --accepted "$(accw "$so")"
expect "the last gate of a stage ships, and the stage's demo is owed, though the index still holds the gate's line" 0 "was the last gate of the stage one, so the owner's demo of the whole stage is owed"
check "(the entry says so)" 'grep -qx "Stage demo owed: one" "$so/docs/done/first-gate.md"' "$(cat "$so/docs/done/first-gate.md" 2>&1)"
commit "$so" "Handoff: first-gate"
printf '# Source: the brief for the demo of the stage one\n\nRun it.\n' > "$so/docs/decisions/sources/stage-demo-one-2026-12-01.md"; commit "$so" "the stage's brief"
script "$so" ship-gate.sh --stage-demo one --accepted "The whole stage works."
expect "the owner's demo of the stage is recorded as an entry of its own, in its own file" 0 "is recorded in docs/done/stage-demo-one.md as stage-demo-one"
script "$so" gate-items.sh
check "it is no gate: it makes no item, and shows on its stage" '! printf "%s" "$out" | grep -q "\"key\":\"gate:stage-demo-one\"" && gi_line stage:one | grep -q "The whole stage works."' "$(gi_line stage:one | cut -c 1-300)"
script "$so" check-canon.sh
expect "(and the canon check passes)" 0 "PASS  every done entry is as ship-gate.sh wrote it"
script "$so" status.sh
expect "status reads the files-layout ledger" 0 "first-gate"
script "$base" ledger-migrate.sh --prune
expect "a single-layout ledger has no index to prune" 1 "there is no index to prune"

echo "-- release-check.sh in a project that is a subfolder of its repository"
mono="$WORK/mono"; mkdir -p "$mono"; cp -R "$base" "$mono/app"; rm -rf "$mono/app/.git"
(cd "$mono" && git init -q) && commit "$mono" "a project in a subfolder"
(cd "$mono/app" && "$SHELL_UNDER_TEST" "$S/release-check.sh" none) > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
expect "it finds the gates shipped there (it read the done record from the wrong folder, and found nothing to release)" 0 "## old-shipped: An older gate."
printf '# greet-by-name\n\nAcceptance: it greets.\n' > "$mono/app/docs/plan.md"; commit "$mono" "a plan"
(cd "$mono/app" && "$SHELL_UNDER_TEST" "$S/release-check.sh" none --at HEAD) > "$WORK/out" 2>&1; code=$? out=$(cat "$WORK/out")
expect "and sees a gate in flight there" 1 "has the gate greet-by-name in flight"

finish

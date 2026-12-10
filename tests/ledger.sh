#!/bin/sh
# The ledger seam: every script and hook reads and writes the roadmap, the plan, the done record
# and the open questions through the functions in scripts/lib.sh, so where those four live is
# decided in one place.
#
# Usage: sh tests/ledger.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"

echo "== the ledger seam, running with: $SHELL_UNDER_TEST"

# lib EXPR...: runs EXPR with lib.sh loaded, from the folder $LIBDIR, as a script does.
lib() {
  (cd "$LIBDIR" && SB_PLUGIN="$P" "$SHELL_UNDER_TEST" -c '. "$SB_PLUGIN/scripts/lib.sh"; SB_ROOT=$(pwd); '"$1") 2>&1
}

echo "-- no script or hook names a ledger path of its own"
# gate-items.sh and release-check.sh are copied into projects and run there without the plugin,
# and detect-state.sh runs before a project has a config; each keeps its own reading.
# ledger-migrate.sh is the one script that turns one layout into the other, so it names both.
named=$(for f in "$S"/*.sh "$H"/*.sh; do
  case "${f##*/}" in (lib.sh|gate-items.sh|release-check.sh|detect-state.sh|ledger-migrate.sh) continue ;; esac
  # Comments say what a script does in the words a reader knows; only code counts.
  awk -v f="${f#"$P"/}" '/^[ \t]*#/ { next } /docs\/(plan|roadmap|done|open)(\.md|\/)/ { printf "%s:%d %s\n", f, NR, $0 }' "$f"
done)
check "outside lib.sh, no line of code holds docs/plan.md, docs/roadmap.md, docs/done.md or docs/open.md" '[ -z "$named" ]' "$named"

echo "-- the single layout: one file each, and a view is the file itself"
LIBDIR="$WORK/single"
mkdir -p "$LIBDIR/docs" "$LIBDIR/.claude"
printf '{"owner":{"name":"Ada"}}\n' > "$LIBDIR/.claude/serial-build.json"
check "the layout is single where the config names none" '[ "$(lib sb_layout)" = single ]' "$(lib sb_layout)"
got=$(lib 'sb_roadmap_file; sb_done_file; sb_open_file; sb_plan_file; sb_demo_file; sb_red_file; sb_plan_paths')
want='docs/roadmap.md
docs/done.md
docs/open.md
docs/plan.md
docs/plan.md
docs/plan.md
docs/plan.md'
check "the files written are docs/roadmap.md, docs/done.md, docs/open.md and docs/plan.md, the plan holding its demo and red sections" '[ "$got" = "$want" ]' "$got"
got=$(lib 'sb_roadmap_file g; sb_done_file g; sb_open_file q; sb_plan_file g; sb_plan_view g')
want='docs/roadmap.md
docs/done.md
docs/open.md
docs/plan.md
docs/plan.md'
check "naming a gate or a question changes no path" '[ "$got" = "$want" ]' "$got"
got=$(lib 'sb_roadmap_view; sb_done_view; sb_open_view; sb_plan_view')
want='docs/roadmap.md
docs/done.md
docs/open.md
docs/plan.md'
check "each view is the file itself, so reading costs no copy" '[ "$got" = "$want" ]' "$got"
check "no gate is in flight without a plan (status 1, nothing printed)" '[ -z "$(lib "sb_active_gate")" ] && ! lib sb_active_gate >/dev/null'
printf '# first-gate\n\nAcceptance: it works.\n\n## Red\n\nRed run: none\n' > "$LIBDIR/docs/plan.md"
check "the gate in flight is read from the plan's first line" '[ "$(lib sb_active_gate)" = first-gate ]' "$(lib sb_active_gate)"
check "the done record is the path only ship-gate.sh writes" 'lib "sb_is_done_path docs/done.md" >/dev/null && ! lib "sb_is_done_path docs/plan.md" >/dev/null'
(cd "$LIBDIR" && git init -q && git add -A && git commit -qm "plan") >/dev/null 2>&1
printf '\nRed run: later\n' >> "$LIBDIR/docs/plan.md"
check "the plan as a commit held it is the committed file, not the working copy" '[ "$(lib "sb_plan_at HEAD" | grep -c "^Red run:")" = 1 ] && [ "$(grep -c "^Red run:" "$LIBDIR/docs/plan.md")" = 2 ]'
check "a commit that held no plan gives status 1 and nothing" '! lib "sb_roadmap_at HEAD" >/dev/null && [ -z "$(lib "sb_roadmap_at HEAD")" ]'
check "the commit that added the plan is found" '[ "$(lib sb_plan_added)" = "$(cd "$LIBDIR" && git rev-parse HEAD)" ]'
check "a ledger path is made absolute from the project root, and an absolute one is kept" '[ "$(lib "sb_in_root docs/plan.md")" = "$LIBDIR/docs/plan.md" ] && [ "$(lib "sb_in_root /x/y")" = /x/y ]'

finish

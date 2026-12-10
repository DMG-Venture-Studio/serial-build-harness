#!/bin/sh
# ledger.sh: where this project keeps its ledger, for a session or a skill that is about to read
# or write it. The skills name the ledger's files as the single layout has them (docs/roadmap.md,
# docs/plan.md, docs/done.md, docs/open.md); a project in the files layout ("ledger": {"layout":
# "files"} in .claude/serial-build.json, one file per gate and per question) keeps each
# somewhere else, and this says where. lib.sh decides; this only prints.
#
#   ledger.sh layout
#       "single" or "files".
#   ledger.sh paths [GATE]
#       Every part of the ledger, one "<part><TAB><path><TAB><what it holds>" line each, for GATE
#       (default: the gate in flight; "<gate>" stands in the paths when there is none).
#   ledger.sh path roadmap|gate|plan|demo|red|done|open [NAME]
#       One path. roadmap: the roadmap (the files layout: its index of one line per gate).
#       gate NAME: where the gate NAME is written out in full. plan, demo, red [GATE]: the plan,
#       its "## Demo brief" and "## Agent demo" sections, its "## Red" record. done [GATE]: the
#       done record, or that gate's entry. open [SLUG]: the open questions, or that question.
#   ledger.sh show roadmap|done|open|plan [GATE]
#       That part in the single-file form, whichever layout holds it: the roadmap with every
#       written-out gate as a "### <gate>" section under its stage, the done record and the open
#       questions as "## <slug>" entries, the plan with its demo sections and red record. For
#       reading; a write goes to the path above.
#
# Exit 0; 1 for a part that is not there to show; 2 for a call it does not know.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
usage() { echo "usage: ledger.sh layout | paths [GATE] | path roadmap|gate|plan|demo|red|done|open [NAME] | show roadmap|done|open|plan [GATE]" >&2; exit 2; }
mode=${1:-}; [ -n "$mode" ] || usage
shift
SB_ROOT=$(sb_project_root)
cd "$SB_ROOT" || exit 1
SB_ROOT=$(pwd)
sb_layout > /dev/null
one() { # one PART [NAME]
  case "$1" in
    roadmap) sb_roadmap_file ;;
    gate) [ -n "${2:-}" ] || usage; sb_roadmap_file "$2" ;;
    plan) sb_plan_file ${2:+"$2"} ;;
    demo) sb_demo_file ${2:+"$2"} ;;
    red) sb_red_file ${2:+"$2"} ;;
    done) sb_done_file ${2:+"$2"} ;;
    open) sb_open_file ${2:+"$2"} ;;
    *) usage ;;
  esac
}
case "$mode" in
  layout) sb_layout ;;
  path) [ $# -ge 1 ] || usage; one "$@" ;;
  paths)
    g=${1:-}; [ -n "$g" ] || g=$(sb_active_gate) || g=
    n=${g:-<gate>}
    if sb_files_layout; then
      printf 'roadmap\t%s\tthe index: stages, and one "- <gate>: <sentence>" line per pending gate under a stage'"'"'s Later: list\n' "$(sb_roadmap_file)"
      printf 'gate\t%s\ta gate written out in full, opening "# <gate>" (its line stays in the index)\n' "$(sb_roadmap_file "$n")"
      printf 'plan\t%s\tthe plan of a gate in flight: what the owner approved, opening "# <gate>"\n' "$(sb_plan_file "$n")"
      printf 'demo\t%s\tthat plan'"'"'s "## Demo brief" and "## Agent demo" sections\n' "$(sb_demo_file "$n")"
      printf 'red\t%s\tthat plan'"'"'s "## Red" record, written by the red lane'"'"'s scripts only\n' "$(sb_red_file "$n")"
      printf 'done\t%s\ta shipped gate'"'"'s entry, written by ship-gate.sh only\n' "$(sb_entry_file "$n")"
      printf 'open\t%s\tone open question, opening "# <slug>"; answering it removes the file\n' "$(sb_open_file '<slug>')"
      cat <<RULES

How each part is written in this layout:
- A gate is written out as its own file, opening "# <gate>" and holding every section. Its
  "- <gate>: <sentence>" line stays in the index, under its stage's Later: list, where it gives
  the gate its stage and its place in the order; add the line when the gate is new. A "Filed as:"
  line moves from under the index line into the file, on a line of its own.
- A one-line gate is a line of the index, as in the other layout. Tooling fixes stay a section
  of the index.
- The plan holds what the owner approves and nothing else; the demo sections and the red record
  go to the two files beside it, each opening with its "## " heading.
- A written-out gate and a plan each hold at most $(sb_gate_bytes) bytes; check-canon.sh refuses a larger
  one, unless it already was and has not grown. Cut it, or split the gate.
- An open question is its own file, opening "# <slug>"; a new one needs no other edit, and an
  answered one is deleted.
- Nothing edits a done entry but ship-gate.sh. $(sb_done_head) and $(sb_open_head) stay as they are:
  they hold their headers, and whatever a branch from before the migration added the old way
  (ledger-migrate.sh moves that). A shipped gate's line stays in the index until
  ledger-migrate.sh --prune clears it; every reader passes over it.
RULES
    else
      printf 'roadmap\t%s\tstages, each gate written out as a "### <gate>" section or one line under Later:\n' "$(sb_roadmap_file)"
      printf 'gate\t%s\tthe same file: the gate'"'"'s "### <gate>" section\n' "$(sb_roadmap_file "$n")"
      printf 'plan\t%s\tthe plan of the gate in flight, opening "# <gate>"\n' "$(sb_plan_file)"
      printf 'demo\t%s\tthe same file: its "## Demo brief" and "## Agent demo" sections\n' "$(sb_demo_file)"
      printf 'red\t%s\tthe same file: its "## Red" record, written by the red lane'"'"'s scripts only\n' "$(sb_red_file)"
      printf 'done\t%s\tevery shipped gate, a "## <gate>" entry each, written by ship-gate.sh only\n' "$(sb_done_file)"
      printf 'open\t%s\tevery open question, a "## <slug>" section each\n' "$(sb_open_file)"
    fi ;;
  show)
    case "${1:-}" in
      roadmap) v=$(sb_roadmap_view) ;;
      done) v=$(sb_done_view) ;;
      open) v=$(sb_open_view) ;;
      plan) v=$(sb_plan_view ${2:+"$2"}) ;;
      *) usage ;;
    esac
    [ -f "$v" ] || { echo "ledger: this project has no $1 to show" >&2; exit 1; }
    cat "$v" ;;
  *) usage ;;
esac

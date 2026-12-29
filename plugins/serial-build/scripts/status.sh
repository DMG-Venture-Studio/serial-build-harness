#!/bin/sh
# status.sh: where everything in the project stands, in the four places a product update or a
# roadmap update asks about: in production (by release), staged (accepted, on staging, not in
# production, and why), in flight (the gate being built, its step and what it waits on), and the
# backlog; then the open questions, what is billing, and a finished stage whose demo the owner
# still owes. One read of the ledger and git, through
# gate-items.sh, so the answer is the same one the GitHub and Plane mirrors show.
#
#   status.sh [project root]
#   status.sh --ready [--all] [project root]
#     What could be worked on now, in a second or two: one line that counts the pending gates by
#     state ("0 running, 6 ready, 9 waiting on gates, 4 on the owner"), then each gate, written out
#     or one line of a Later list, with the one thing it waits for (lib.sh sb_ready_rows says how
#     that is read and what counts as running). --all: every project of the repository, from
#     anywhere in it. With "roadmap.active" set, a second line says how full the active list is,
#     how many gates the backlog holds and which joins next (lib.sh sb_active_list). Read-only.
#
# Where a shipped gate is comes from "release.production" in .claude/serial-build.json: the git
# ref production deploys from (origin/production when a promote command moves a production
# branch; origin/main when production follows main). Without it, shipped gates are listed with
# where unknown, and the line says how to set it.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
ready= all=
while :; do case "${1:-}" in --ready) ready=1 ;; --all) all=1 ;; --*) echo "usage: status.sh [--ready [--all]] [project root]" >&2; exit 1 ;; *) break ;; esac; shift; done
if [ -n "${1:-}" ]; then cd "$1" || exit 1; fi
if [ -n "$ready" ]; then
  if [ -n "$all" ]; then SB_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "status: $(pwd) is not in a git work tree" >&2; exit 1; }
  else sb_load_config || { printf 'status: not a serial-build project (no .claude/serial-build.json here).%s --all reads every project of the repository.\n' "$(sb_below_hint)" >&2; exit 1; }; fi
  rows=$(sb_ready_rows run)
  if [ -z "$all" ]; then
    here=$(cd "$SB_ROOT" && git rev-parse --show-prefix 2>/dev/null); here=${here%/}
    rows=$(printf '%s\n' "$rows" | awk -F '\t' -v p="${here:-.}" '$1 == p')
  fi
  if [ -z "$rows" ]; then echo "No gate is pending."; exit 0; fi
  printf '%s\n' "$rows" | sb_ready_head
  # Where "roadmap.active" is set, how full the list is, project by project.
  if [ -z "$all" ]; then sb_active_line
  else
    sb_projects "$SB_ROOT" | while IFS= read -r _p; do
      _n=${_p#"$SB_ROOT"}; _n=${_n#/}
      _l=$(SB_ROOT=$_p; unset SB_PROJECT SB_GATE; cd "$_p" && sb_active_line)
      [ -z "$_l" ] || printf '%s%s\n' "${_n:+$_n: }" "$_l"
    done
  fi
  printf '%s\n' "$rows" | sb_ready_list
  # A sandboxed shell cannot list other processes.
  ps -axo args= >/dev/null 2>&1 || echo "  (this shell may not list processes, so a lane or driver running now may not be counted)"
  exit 0
fi
sb_load_config || { printf 'status: not a serial-build project (no .claude/serial-build.json here).%s\n' "$(sb_below_hint)" >&2; exit 1; }
cd "$SB_ROOT" || exit 1
prod=$(sb_get "$SB_CFG" release.production 2>/dev/null) || prod=
tmp=$(mktemp -d "${TMPDIR:-/tmp}/sb-status.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
if ! sh "$SB_PLUGIN/scripts/gate-items.sh" ${prod:+--production "$prod"} --releases "$SB_ROOT" > "$tmp/items" 2> "$tmp/err"; then
  printf 'status: %s\n' "$(cat "$tmp/err")" >&2; exit 1
fi
# One tab-separated row per item: kind, key, title, state, step, release, where.
while IFS= read -r line; do
  flat=$(printf '%s' "$line" | sb_flatten)
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(sb_get "$flat" kind)" "$(sb_get "$flat" key)" "$(sb_get "$flat" title)" \
    "$(sb_get "$flat" state)" "$(sb_get "$flat" fields.step)" "$(sb_get "$flat" fields.release)" "$(sb_get "$flat" fields.where)"
done < "$tmp/items" | sed 's/\tnull/\t/g' > "$tmp/rows"

section() { printf '\n%s\n' "$1"; if [ -s "$2" ]; then cat "$2"; else printf '  none\n'; fi; }
awk -F '\t' '$1 == "gate" && $4 == "shipped" && $7 == "production" { printf "  - %s%s\n", $3, ($6 == "" ? " (no release tag: live from main)" : " (" $6 ")") }' "$tmp/rows" > "$tmp/prod"
awk -F '\t' '$1 == "gate" && $4 == "shipped" && $7 == "staging" { printf "  - %s: %s\n", $3, ($6 == "" ? "accepted, in no release yet; /serial-build:release proposes one" : "in " $6 ", tagged and not yet promoted to production") }' "$tmp/rows" > "$tmp/staged"
awk -F '\t' '$1 == "gate" && $4 == "shipped" && $7 == "" { printf "  - %s%s\n", $3, ($6 == "" ? "" : " (" $6 ")") }' "$tmp/rows" > "$tmp/unknown"
awk -F '\t' '$1 == "gate" && $4 == "active" { printf "  - %s: %s\n", $3, ($5 == "" ? "in flight" : $5 == "building" ? "being built" : $5 == "red" ? "being attacked by the red lane" : "in its demo") }' "$tmp/rows" > "$tmp/flight"
awk -F '\t' '$1 == "gate" && ($4 == "ready" || $4 == "planned") { printf "  - %s%s\n", $3, ($4 == "ready" ? " (written out, next to plan)" : "") }' "$tmp/rows" > "$tmp/backlog"
awk -F '\t' '$1 == "release" { printf "  - %s: %s\n", $3, ($7 == "production" ? "in production" : $7 == "staging" ? "tagged, not yet in production" : "where unknown") }' "$tmp/rows" > "$tmp/releases"
nq=$(awk -F '\t' '$1 == "question"' "$tmp/rows" | grep -c .)

name=$(sb_get "$SB_CFG" owner.name 2>/dev/null) || name=
printf 'Status of %s, %s.\n' "$(basename "$SB_ROOT")" "$(sb_today)"
section "In production:" "$tmp/prod"
section "Staged (accepted on staging, not in production), and why:" "$tmp/staged"
if [ -s "$tmp/unknown" ]; then
  section "Shipped, where unknown (set \"release.production\" in .claude/serial-build.json to the ref production deploys from):" "$tmp/unknown"
fi
# What exactly the in-flight gate waits on is next-step.sh's answer; it is not asked here, since
# it re-checks the red lane's tests, which can take minutes.
section "In flight:" "$tmp/flight"
# Where production deploys from the branch gates are built on (origin/main), the commit it runs can
# hold a gate in flight: that gate's merged work is live before anyone accepted it. Said here, since
# "in flight" alone reads as "not in production".
if [ -n "$prod" ] && live=$(sb_plans_at "$prod"); then
  live=$(printf '%s\n' "$live" | awk '{ printf "%s%s", (NR > 1 ? " and " : ""), $0 }')
  printf '  Production (%s) runs a commit with %s in flight: its merged work is live before it is accepted.\n' "$prod" "${live:-a gate}"
fi
section "Backlog, in roadmap order:" "$tmp/backlog"
section "Releases:" "$tmp/releases"
printf '\nOpen questions: %s%s.\n' "$nq" "$([ "$nq" -gt 0 ] && printf ', each awaiting %s' "${name:-the owner}")"
billing=$(sb_spend_running)
printf 'Third-party spend recorded (services, infrastructure, paid APIs): $%s.%s\n' "$(sb_spend_total | sed 's/\.\{0,1\}0*$//; s/^$/0/')" "$([ -n "$billing" ] && printf ' Still billing: %s.' "$(printf '%s' "$billing" | tr '\n' ';' | sed 's/;/; /g')")"
if sb_order_live; then
  printf 'Standing order: build until %s (given %s).\n' "$SB_ORDER_GATE" "$SB_ORDER_DATE"
fi
# A finished stage whose demo the owner has not run: it holds no gate, so nothing above shows it.
owed=$(sb_stages_owed | awk '{ printf "%s%s", (NR > 1 ? "; " : ""), $0 }')
[ -z "$owed" ] || printf 'Stage demo owed by %s, every gate of the stage having shipped: %s. It holds no gate; /serial-build:demo-brief stage <name> writes its brief.\n' "${name:-the owner}" "$owed"
exit 0

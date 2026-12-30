#!/bin/sh
# SessionStart: tells the new session where the work stands, so it picks up the
# gate ledger instead of re-deriving it: the active plan's gate, or the next
# roadmap gate to plan; the inbox items waiting to be moved home; and a broken
# config, which otherwise switches every hook off without a word; a plugin older than the
# one its marketplace publishes; and a driver running, so the check-in is scheduled again. Stdout becomes
# session context. A session started above every project (a monorepo's root)
# is told which projects it found, then this for each, tagged with its folder.
# No project: exit 0, silent.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/../.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"

# report ROOT: where the work stands in the project at ROOT.
report() (
  if ! sb_load_at "$1"; then
    if [ -n "$SB_CONFIG_ERROR" ]; then
      printf 'serial-build: .claude/serial-build.json is not valid JSON (%s), so every serial-build hook is off until it parses. Check it with: sh "%s/scripts/check-config.sh"\n' "$SB_CONFIG_ERROR" "$SB_PLUGIN"
    fi
    exit 0
  fi
  sb_hooks_on || exit 0


  # A worktree that holds a plan drafted ahead: its plan is the active gate's, not
  # this session's work.
  case "$(git -C "$SB_ROOT" symbolic-ref -q --short HEAD 2>/dev/null)" in serial-build/draft-*|serial-build/*/draft-*)
    _g=$(git -C "$SB_ROOT" symbolic-ref -q --short HEAD); _g=${_g##*/draft-}
    printf 'serial-build: this is the worktree where the plan for %s is drafted ahead, outside the project. Its %s is the active gate'"'"'s; the work here is /serial-build:gate --draft %s, nothing else.\n' "$_g" "$(sb_plan_file "$_g")" "$_g"
    exit 0 ;;
  # A worktree where the driver writes a one-line gate out ahead (draft-ahead.sh): its commit is
  # brought into the project by the driver, so it is made here and pushed nowhere.
  serial-build/intake-*|serial-build/*/intake-*)
    _g=$(git -C "$SB_ROOT" symbolic-ref -q --short HEAD); _g=${_g##*/intake-}
    printf 'serial-build: this is the worktree where the one-line gate %s is written out ahead, outside the project. The work here is /serial-build:intake writing out %s, committed on this branch and pushed nowhere; the driver brings the commit into the project.\n' "$_g" "$_g"
    exit 0 ;;
  esac
  # A driver running here: a /loop lasts only as long as the session that made it, so a new
  # session is told to schedule the half-hourly check-in again.
  if _dp=$(sb_driver_pid); then
    printf 'serial-build: a driver runs for this project (pid %s, logs in %s/advance). If no check-in is scheduled in this session, schedule it now, without asking: /loop 30m /serial-build:check-in\n' "$_dp" "$(sb_state_dir)"
  fi
  # Where the ledger is, when it is not where the skills' own words put it.
  if sb_files_layout; then
    printf 'serial-build: this project keeps its ledger as %s. Where a skill or a rule names the ledger as %s, the file meant is the one of those. For the exact paths and how each is written: sh "%s/scripts/ledger.sh" paths; to read a whole part as one text: sh "%s/scripts/ledger.sh" show roadmap|plan|done|open\n' "$(sb_layout_words files)" "$(sb_layout_words single)" "$SB_PLUGIN" "$SB_PLUGIN"
    sb_active_gate >/dev/null 2>&1
    if [ $? -eq 2 ]; then
      printf 'serial-build: several gates are in flight (%s). A script works on the one SB_GATE names; set it to the gate this checkout builds before running any.\n' "$(sb_plans | tr '\n' ' ' | sed 's/ $//')"
    fi
  fi
  # The ledger, by lib.sh: the plan in flight, and the view the roadmap is read from.
  planname=$(sb_plan_file)
  plan=$(sb_in_root "$planname")
  roadmap=$(sb_in_root "$(sb_roadmap_view)")
  if [ -f "$plan" ]; then
    gate=$(sb_active_gate)
    open=$(grep -c '^- \[ \]' "$plan" 2>/dev/null)
    printf 'serial-build: the active gate is %s; %s holds its tasks (%s unticked). Continue it; findings go through /serial-build:intake, never into the plan.\n' "${gate:-unnamed}" "$planname" "${open:-0}"
    if grep -q '^Ask first' "$plan" 2>/dev/null; then
      printf 'serial-build: %s opens with an "Ask first" line; ask the product owner before any other work.\n' "$planname"
    fi
    printf 'serial-build: for the exact next step and whether the owner is needed, run: sh "%s/scripts/next-step.sh"\n' "$SB_PLUGIN"
  elif [ -f "$roadmap" ]; then
    # Gates end where the tooling fixes begin.
    gate=$(awk '/^## Tooling fixes/ { skip = 1; next } /^## / { skip = 0 } !skip && /^### / { print substr($0, 5); exit }' "$roadmap")
    # The first one-line gate that could start, not the first in the list (lib.sh sb_later_pick).
    later= passed=
    if [ -z "$gate" ] && sb_active_max >/dev/null; then
      # "roadmap.active": the gate the active list lets in (lib.sh sb_active_list).
      later=$(sb_active_list | sb_active_get write); later=${later%%"$(printf '\t')"*}
    elif [ -z "$gate" ]; then
      later=$(sb_later_pick); passed=$(printf '%s' "$later" | awk -F '\t' '{ print $2; exit }'); later=${later%%"$(printf '\t')"*}
    fi
    if [ -n "$gate" ]; then
      printf 'serial-build: no active plan. The next roadmap gate is %s; plan it with /serial-build:gate.\n' "$gate"
    elif [ -n "$later" ]; then
      printf 'serial-build: no active plan, and no roadmap gate is written out. The next one-line gate is %s%s; write it out in full with /serial-build:intake, then plan it with /serial-build:gate.\n' "$later" "${passed:+ ($passed)}"
    fi
  fi

  # A finished stage whose demo the owner has not run. It holds no gate, so only this line and
  # next-step.sh's "owed:" say it.
  sb_stages_owed | while IFS= read -r _st; do
    printf 'serial-build: every gate of the stage %s has shipped, and the owner owes one demo of the whole stage. It holds no gate and no session waits for it: when they want to run it, /serial-build:demo-brief stage %s writes its brief, and /serial-build:handoff records it on their sentence.\n' "$_st" "$_st"
  done

  # A stop check that failed and has not passed since: the next session must know.
  state=$(sb_state_dir)
  if [ -f "$state/red-snapshot" ]; then
    printf 'serial-build: a red run is out, cut from %s: red-breaker agents are attacking a clone of that commit, outside the project. Nothing here is locked; what changes meanwhile is named when the run is filed. File it with red-file.sh when the agents return, or drop it with: sh "%s/scripts/red-guard.sh" abort\n' "$(head -n 1 "$state/red-snapshot")" "$SB_PLUGIN"
  fi
  # Once per project: red tests of gates that already shipped are ordinary tests now.
  (cd "$SB_ROOT" && SB_AT=$SB_ROOT sh "$SB_PLUGIN/scripts/red-pins.sh" migrate 2>/dev/null)
  pid=$(sb_proof_running); case $? in
    0) printf 'serial-build: proofs are running (pid %s), and the stop checks wait until they finish.\n' "$pid" ;;
    2) printf 'serial-build: a proof run (pid %s) died before it finished, so a proof that changes the tree on purpose may have left its change in it. Check git status and undo what the proof changed, then clear its marker with: sh "%s/scripts/run-proofs.sh" --clear\n' "$pid" "$SB_PLUGIN" ;;
  esac
  for why in "$state"/stop-*.why; do
    [ -f "$why" ] || continue
    stamp=${why%.why}
    case "$(cat "$stamp" 2>/dev/null)" in *:fail)
      printf 'serial-build: warning: a stop check was failing when the last session ended:\n%s\n' "$(cat "$why")" ;;
    esac
  done

  # What the owner approved once, so no session stops to ask it again; and a standing order.
  standing=$(sb_standing)
  if [ -n "$standing" ]; then
    printf 'serial-build: the owner'"'"'s standing approvals; act on these without asking, and report what you did:\n%s\n' "$standing"
  fi
  billing=$(sb_spend_running)
  if [ -n "$billing" ]; then
    printf 'serial-build: still billing, recorded by earlier sessions (record a teardown with next-step.sh spend --stopped "<what>"):\n%s\n' "$billing"
  fi
  if sb_order_live; then
    printf 'serial-build: standing order of %s: build until %s has shipped (%s). The driver approves plan drafts that raise no question for the owner, or only questions that each carry a recommendation (taken, and listed by advance.sh --taken), and a gate whose plan says Demo by: agent ships on its proofs, with no demo (where the brief of the order lists it, it ships past a change to the docs the owner has not read); everything else still stops for the owner.\n' "$SB_ORDER_DATE" "$SB_ORDER_GATE" "$SB_ORDER_WORDS"
  fi

  # The project's copy of the item emitter is what its issue-tracker projector runs; one left at an
  # older plugin version mirrors the ledger by the older contract.
  for _s in gate-items release-check; do
    gi="$SB_ROOT/scripts/serial-build/$_s.sh"
    if [ -f "$gi" ] && ! cmp -s "$gi" "$SB_PLUGIN/scripts/$_s.sh"; then
      printf 'serial-build: scripts/serial-build/%s.sh differs from this plugin version'"'"'s, so what runs in GitHub Actions reads the ledger the old way. Refresh it with: sh "%s/scripts/%s.sh" --install "%s", then commit it.\n' "$_s" "$SB_PLUGIN" "$_s" "$SB_ROOT"
    fi
  done

  inbox=$(sb_inbox) || inbox=
  if [ -n "$inbox" ]; then
    items=$(sb_inbox_items "$inbox")
    if [ -n "$items" ]; then
      printf 'serial-build: the %s/ inbox holds items to move to their home or delete:\n%s\n' "$inbox" "$items"
    fi
  fi
)

home=${CLAUDE_PROJECT_DIR:-$(pwd)}
# When this session started, once (a resumed or compacted session keeps its first start), so the
# end-of-turn check can tell what this session changed from what another one did (lib.sh, sb_mine).
input=$(sb_read_input "session_id")
session=$(sb_get "$input" session_id 2>/dev/null) || session=
case "$session" in ''|*/*) ;; *)
  if sb_find_root "$home" >/dev/null || [ -n "$(sb_projects "$home")" ]; then
    started=$(sb_started_file "$session"); mkdir -p "${started%/*}" 2>/dev/null
    [ -f "$started" ] || : > "$started"
  fi ;;
esac
# An older plugin than the one published: said once, before any project's report.
if root=$(sb_find_root "$home"); then sb_behind_note "$root"; report "$root"; exit 0; fi
roots=$(sb_projects "$home")
[ -n "$roots" ] || exit 0
sb_behind_note "$home"
names=$(printf '%s\n' "$roots" | while IFS= read -r r; do sb_label "$r"; done | sed 's/^serial-build \[\(.*\)\]:$/\1/' | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }')
printf 'serial-build: this session started above its projects, at %s. It found: %s. The hooks guard each project'"'"'s files wherever the session works. A /serial-build: command or plugin script acts for the project of the working folder: cd into the project'"'"'s folder first (or name it with SB_PROJECT=<folder>), and ask the owner which project when the request does not say.\n' "$home" "$names"
printf '%s\n' "$roots" | while IFS= read -r r; do
  label=$(sb_label "$r")
  report "$r" < /dev/null | sed "s|^serial-build: |$label |"
done
exit 0

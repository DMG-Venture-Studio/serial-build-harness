#!/bin/sh
# The handoff's audit: re-runs every command in every Proof block of
# docs/done.md, from the project root, and reports each result; a Manual: entry
# is reported as "manual, not re-run". It holds the proof marker while it runs,
# because a proof may change the tree on purpose and undo the change at its end
# (a planted-violation check), and the stop hook must not run the tests on the
# half-changed tree, however many turns the run spans. A proof that leaves the
# tree changed is named, since the next stop check would test what it left.
#
#   run-proofs.sh           exit 0 when every proof passes, 1 when one fails
#                           (its output's tail is printed for ship-gate.sh
#                           --regress), 3 while another proof run is live.
#   run-proofs.sh --plan    the same, then the proofs of the gate in flight: every
#                           command ship-gate.sh would run before shipping it (the
#                           Proof block of docs/plan.md, and each red finding's
#                           reproduce command the project's suite does not already
#                           run). When all of those pass, on a commit with no tracked
#                           file changed and with no proof having left the tree
#                           changed, it records the pass (lib.sh, sb_proofs_record),
#                           and ship-gate.sh takes that record instead of running the
#                           same commands again. The record names the commit, the
#                           commands and the untracked files, so a new commit, a
#                           changed proof line or a changed tree makes it count for
#                           nothing; every run with --plan removes the old record
#                           first, so only a run that ended in a pass leaves one. A
#                           proof of the plan that fails is the gate not being done,
#                           never a regression. With no docs/plan.md it says so and
#                           runs the shipped gates' proofs alone.
#   run-proofs.sh --clear   removes a marker a run left when it died. Refuses
#                           while the run that holds it is alive.
#
# A command listed under several gates (the whole suite, an image build) runs once per run:
# its first result is reported under every gate that lists it, saying so, and a failure counts
# against each of them. A proof whose result depends on what ran before it is a broken proof
# already, and the left-the-tree-changed check below names the ones that change what the next
# command sees.
#
# Run from the project root. Let it finish: run it in the background when it
# may outlast the tool's timeout, rather than running proofs one by one.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
SB_ROOT=$(sb_project_root)
cd "$SB_ROOT" || exit 1
# The ledger, by lib.sh: the done record as a message names it, and the view read.
done=$(sb_done_file) donev=$(sb_done_view)
TAB=$(printf '\t')

if [ "${1:-}" = --clear ]; then
  pid=$(sb_proof_running); st=$?
  case $st in
    0) echo "run-proofs: a proof run (pid $pid) is still running; let it finish" >&2; exit 3 ;;
    1) echo "run-proofs: no proof marker is held"; exit 0 ;;
  esac
  rm -f "$(sb_proof_marker)"
  echo "run-proofs: cleared the marker left by proof run $pid"
  exit 0
fi

# --plan: the gate in flight and its proofs, as ship-gate.sh reads them. The old record goes
# first, whatever this run comes to.
plan=$(sb_plan_file) planned= pgate= pcmds=
if [ "${1:-}" = --plan ]; then
  rm -f "$(sb_proofs_record)"
  if [ -f "$plan" ]; then
    sb_load_config || SB_CFG=
    planned=1
    pgate=$(sb_active_gate)
    pcmds=$(sb_gate_proofs "$(sb_plan_view)")
  else
    echo "run-proofs: no $plan, so no gate is in flight; only the shipped gates' proofs are re-run"
  fi
fi

rows=
if [ -f "$donev" ]; then
  # One row per command: gate, then the command or MANUAL. A gate with neither is
  # listed with NONE, so a done entry with nothing to re-run is not passed over.
  rows=$(awk -v tab="$TAB" '
    function flush() { if (gate != "" && !any) print gate tab "NONE" }
    /^## / { flush(); gate = substr($0, 4); any = 0; on = 0; next }
    gate == "" { next }
    /^Proof:/ { on = 1; next }
    /^Manual:/ { print gate tab "MANUAL"; any = 1; on = 0; next }
    on && /^    / { print gate tab substr($0, 5); any = 1; next }
    on && NF { on = 0 }
    END { flush() }' "$donev")
  [ -n "$rows" ] || echo "run-proofs: $done holds no shipped gate"
else
  echo "run-proofs: no $done, so nothing has shipped and there is nothing to re-run"
fi
if [ -n "$planned" ] && [ -z "$pcmds" ]; then
  echo "run-proofs: the plan for $pgate has no proof command to run (no Proof block, or only a Manual: line), so no pass is recorded for it"
fi
# The plan's commands follow the shipped gates', each row marked with a gate name no done entry
# can have (a slug holds no space).
prows=$(printf '%s\n' "$pcmds" | G="plan $pgate" awk -v tab="$TAB" 'NF { print ENVIRON["G"] tab $0 }')
rows=$(printf '%s\n%s\n' "$rows" "$prows" | sed '/^$/d')
[ -n "$rows" ] || exit 0

if ! sb_proof_hold run-proofs.sh; then
  echo "run-proofs: another proof run (pid $(sb_proof_running)) is live; two at once would change the tree under each other" >&2
  exit 3
fi
out=$(mktemp "${TMPDIR:-/tmp}/sb-proofs.XXXXXX") || exit 1
# Each command's result, kept for the rest of the run: <checksum of the command>.status (pass or
# fail), .out (its output's tail) and .gate (the gate it first ran for).
memo=$(mktemp -d "${TMPDIR:-/tmp}/sb-proofs-memo.XXXXXX") || exit 1
trap 'sb_proof_release; rm -rf "$out" "$memo"' EXIT
trap 'exit 130' INT TERM HUP

# tree: the uncommitted files and their checksums, to see what a proof left.
tree() { sb_changed_files | while IFS= read -r f; do printf '%s %s\n' "$(sb_sum "$f")" "$f"; done; }

failed= left= status=0 pfailed=
# failed_for GATE: a failure counts against GATE (the gate in flight's own, or a shipped one's).
failed_for() { case "$1" in "plan "*) pfailed=1 ;; *) failed="$failed $1" ;; esac; status=1; }
while IFS="$TAB" read -r gate cmd; do
  case "$cmd" in
    MANUAL) echo "manual, not re-run: $gate"; continue ;;
    NONE) echo "no proof to re-run: $gate"; continue ;;
  esac
  m="$memo/$(printf '%s' "$cmd" | sb_hash)"
  if [ -f "$m.status" ]; then
    # Run already in this run, for another gate: its result stands for this one too.
    if [ "$(cat "$m.status")" = pass ]; then
      echo "pass: $gate: $cmd (ran once for $(cat "$m.gate"), not run again)"
    else
      echo "FAIL: $gate: $cmd (ran once for $(cat "$m.gate"), not run again; its output is above)"
      failed_for "$gate"
    fi
    continue
  fi
  printf '%s' "$gate" > "$m.gate"
  before=$(tree)
  if (sh -c "$cmd") > "$out" 2>&1 < /dev/null; then
    echo pass > "$m.status"
    echo "pass: $gate: $cmd"
  else
    echo fail > "$m.status"
    echo "FAIL: $gate: $cmd"
    tail -n 20 "$out" | sed 's/^/    /'
    failed_for "$gate"
  fi
  after=$(tree)
  if [ "$before" != "$after" ]; then
    changed=$( { printf '%s\n' "$before"; printf '%s\n' "$after"; } | sort | uniq -u | cut -d ' ' -f 2- | sort -u | tr '\n' ' ')
    echo "    warning: it left the tree changed: $changed"
    left="$left $gate"
  fi
done <<EOF
$rows
EOF

if [ -n "$left" ]; then
  echo "run-proofs: a proof left changes in the tree (${left# }). A proof that changes the tree must undo it before it exits, even when it fails; undo what it left, and file the fix to the proof through /serial-build:intake."
fi
if [ -n "$failed" ]; then
  for g in $(printf '%s\n' $failed | sort -u); do
    echo "run-proofs: $g fails its proof; move it back with: ship-gate.sh --regress $g --failed \"<the failing output above>\""
  done
fi
if [ -n "$pfailed" ]; then
  echo "run-proofs: $pgate, the gate in flight, fails a proof of its own plan (above), so it does not ship; fix the product, or the proof where the proof is what is wrong. This is not a regression: nothing is moved back."
elif [ -n "$planned" ] && [ -n "$pcmds" ]; then
  # The pass counts for ship-gate.sh only as a pass of this exact tree: the commit, with no
  # tracked file changed, the commands as the plan lists them now, and the untracked files as
  # they are, none of them left behind by a proof of this run.
  if [ -n "$left" ]; then
    echo "run-proofs: every proof of $pgate passed, but a proof left the tree changed, so the pass is not recorded; ship-gate.sh will run them itself."
  elif key=$(sb_proofs_key "$pcmds"); then
    rec=$(sb_proofs_record)
    printf 'pass\t%s\t%s\n' "$pgate" "$key" > "$rec.sb-tmp" && mv "$rec.sb-tmp" "$rec"
    echo "run-proofs: every proof of $pgate passed at ${key%% *}; ship-gate.sh takes this pass while the commit, the tree and the plan's proof commands stay as they are."
  else
    echo "run-proofs: every proof of $pgate passed, but a tracked file differs from the last commit (or there is no commit), so the pass is not recorded; commit first, or ship-gate.sh will run them itself."
  fi
fi
exit $status

#!/bin/sh
# The only writer of docs/done.md, so "done" is decided by code: models propose,
# code decides. A hook refuses Edit and Write calls on that file, and every entry
# this script writes ends with a checksum the canon check verifies, so an entry
# changed any other way is reported.
#
#   ship-gate.sh <gate-slug> --accepted "<the owner's words, verbatim>" [--lower-score "<the owner's words, verbatim>"]
#     Refuses, writing nothing, unless: docs/plan.md is this gate's plan; the red
#     lane's record is credible and every finding resolved or demoted
#     (red-status.sh), and each kind of finding fixed has its "Elsewhere (red-<slug>):"
#     line in a commit since the plan was added, saying where else in the repository
#     the same fault was looked for (lib.sh, sb_elsewhere_missing: that the line is
#     there, never what it says; runs filed before 0.42.0 owe none); the plan has a Proof block or a Manual: line; every proof
#     command passes; and the words that accept it are given. Then it appends the
#     done entry (date, proof commands plus each red finding's reproduce command,
#     what the red lane tried, where the plan is filed, the accepting words),
#     removes the gate from docs/roadmap.md, lists the plan's unticked tasks, files
#     the plan verbatim as the decision source plan-<gate-slug>-<date> (so the
#     tasks, the demo brief, and the red record of a shipped gate stay readable),
#     and removes docs/plan.md, since there is only ever one active plan.
#
#     Shipping releases the gate's red tests (red-pins.sh release). Each was pinned
#     from the moment its finding was filed, so that no fix could quietly change the
#     test that caught it; from the ship on it is an ordinary test of the project,
#     which a later gate may change like any other.
#
#     Recommendations taken at approval. Under a standing order the driver approves
#     a plan whose questions each carry a recommendation, and writes each one taken
#     as a "Taken:" line at the top of the plan (advance.sh). Those lines are copied
#     into the done entry as they stand, after the accepting words, so the owner
#     finds in the ledger what was decided for them, and may overrule it through
#     /serial-build:intake, after the plan itself is filed away.
#
#     Who accepts. A gate the owner demos ships on the sentence they said after
#     running its demo, where next-step.sh shows the step "demo". A gate whose
#     approved plan says "Demo by: agent" has no demo: it ships on the red lane's
#     record being clear and every proof passing, with exactly the words
#     next-step.sh gives on its "accepted:" line at the step "accept" (they say the
#     gate was accepted on its proofs under Demo by: agent, that no demo was run
#     and that the owner did not run it; under a standing order whose confirmed
#     brief lists the gate they name the order). A gate whose plan says "Lane: short"
#     (short-lane.sh) has no demo either and ships the same way, on words that open
#     "Lane: short", and under a standing order without the brief listing it; its entry
#     gains a "Lane: short (...)" line. Words that open "Standing order of",
#     "Demo by: agent" or "Lane: short" are refused anywhere else, so no session ships a
#     gate by writing them; the owner's own sentence ships such a gate too.
#
#     Every proof passes. The commands are the plan's Proof block and each red
#     finding's reproduce command (lib.sh, sb_gate_proofs). A reproduce command
#     that only runs the finding's own test file with the project's single-file
#     test command ("red.test_command", the file under "red.test_paths") is left
#     out, of the run and of the done entry: red-status.sh has just run it on the
#     recorded test, and the project's suite runs that file from now on, so listing
#     it would make every later handoff run it a second time. Any other reproduce
#     command is kept. When run-proofs.sh --plan recorded a pass of exactly these
#     commands on this commit, with no tracked file changed and the untracked
#     files as they were (lib.sh, sb_proofs_key), they are not run again; with no
#     such record, or one for another commit, command list or tree, they run here.
#
#     Shipping on CI. With "proofs": {"source": "ci"} in .claude/serial-build.json no
#     proof runs here: once the acceptance checks pass, the gate's branch (the one
#     checked out; never the default branch, nor a detached HEAD) is pushed, its pull
#     request opened against the repository's default branch (origin/HEAD, else main)
#     or found open, and a green CI run on the exact head commit is the proof pass:
#     every check run and commit status on that commit completed, with success,
#     neutral or skipped, and at least one of them. A failed, cancelled, timed-out or
#     action_required check is a proof failing (the gate does not ship; it is not a
#     regression). A tracked file changed and not committed is refused first, since CI
#     tests the commit and not this tree; so is an open pull request into another base
#     (the CI may run only on pull requests into the default branch). The wait is
#     bounded (SB_CI_WAIT seconds, 3600; polled every SB_CI_POLL, 30), and nothing
#     having passed by then refuses the ship. A plan proof that proofs.local names (a
#     live or deployed-service proof) is one the CI does not run: it reads
#     "not run", as a proof's exit 77 does, and the entry says so. The entry records
#     the result as "CI: green on <commit>, <n> check(s): <a check's URL>; pull
#     request <URL>". SB_GH names the gh command (tests use a fake).
#
#     The score. A project may name a command that measures the running product
#     ("score.command" in .claude/serial-build.json: a scored run over a fixed list of
#     real cases, say). With one configured, it runs here, from the project root, once
#     everything above says the gate ships; the last line it prints must open with a
#     number, the score, higher being better, and may say what the number is after it.
#     The done entry records it as a "Score:" line. The score only improves: when the
#     number is lower than the one in the newest done entry that carries a score, the
#     ship is refused and nothing is written, unless --lower-score gives the owner's
#     own words allowing this lower score, which the entry then quotes. A command
#     that fails, or prints no number, refuses the ship too. A command that exits 77
#     did not run the score here (the service it reaches cannot be reached from this
#     machine, say): the ship goes on, the entry records "Score: not run (<the last
#     line it printed>)", and that line is never compared with, nor the score a later
#     ship is compared with: the newest numeric Score: line is. With no command
#     configured none of this happens: no command runs, no line is written, and no
#     earlier score is compared with.
#
#     The last gate of a stage. When the gate shipped leaves no gate under its
#     "## Stage:" heading in the roadmap, its done entry carries "Stage demo owed:
#     <stage>": the owner owes one demo of the whole stage (never for the
#     "regressions" stage). It holds no gate; next-step.sh names it.
#
#   ship-gate.sh --stage-demo "<stage name>" --accepted "<the owner's words, verbatim>"
#     Records the owner's demo of a finished stage as its entry in docs/done.md.
#     Refuses unless that stage's demo is owed (above), a brief for it is filed as
#     the decision source stage-demo-<stage-slug>-<date> (written by
#     /serial-build:demo-brief from the stage's shipped gates) that no earlier
#     stage demo used, and the words are the owner's own: an order or a proof never
#     accepts a stage. The entry names the stage, its gates and the brief, and
#     carries the checksum every entry does.
#
#   ship-gate.sh --demote <red-slug> --owner-said "<the owner's words, verbatim>"
#     Records that the owner judged a red finding not to be a real failure (the
#     test asserts something the product should not do), and commits the plan as
#     "serial-build: demote <red-slug>", the only form red-status.sh accepts.
#
#   ship-gate.sh --regress <gate-slug> --failed "<the failing proof output>"
#     Moves a shipped gate whose proof no longer passes back to the top of the
#     roadmap as a regression gate, files the failing output and the old entry
#     under the decision sources, and only then removes its done entry.
#
#   ship-gate.sh --retire-proof <gate-slug> "<proof command>" --decision <slug> --owner-said "<words>"
#     Removes one command from a shipped gate's Proof block, so the handoff stops
#     re-running a proof that became redundant or moved to a schedule. Refuses
#     unless: the entry is as ship-gate wrote it; the command is in its Proof
#     block and is not the last one; it passes now (a failing proof is a
#     regression, never a retirement); a committed decision record
#     docs/decisions/*-<slug>.md says why, and names every test file the command
#     runs (so a red finding's test is retired only where the record says what
#     still runs it); and the owner's words are given. Files the old entry under
#     the decision sources, adds a "Retired:" line citing the record and the
#     owner's words, writes the entry's new checksum, and commits as
#     "serial-build: retire proof <gate-slug>". Warns, naming the line, when the
#     active plan's Proof block still runs a test file the command runs, which
#     the plan must drop before that file is deleted.
#
#   ship-gate.sh --replace-proof <gate-slug> --old "<cmd>" [--old "<cmd>"]... --new "<cmd>" --decision <slug> --owner-said "<words>"
#     Replaces one or more commands of a shipped gate's Proof block with one new
#     command, where the first old one stood: several single-file test runs
#     merged into one call, or a slow check swapped for a cheaper one that
#     proves the same. Refuses unless: the entry is as ship-gate wrote it; every
#     old command is in its Proof block; the new one is not there already; every
#     old command passes now (a failing proof is a regression, never a
#     replacement), and so does the new one; a committed decision record
#     docs/decisions/*-<slug>.md says why, and names every test file under
#     red.test_paths the old commands run that the new one does not name; and
#     the owner's words are given. Files the old entry under the decision
#     sources, adds a "Replaced:" line citing the record and the owner's words,
#     writes the entry's new checksum, and commits as
#     "serial-build: replace proof <gate-slug>".
#
#     Under "proofs": {"source": "ci"} both read "passes now" from the CI instead
#     of running the commands: the CI run on the default branch's head commit
#     (origin/<default>, fetched first), every check green, passes them, and
#     their Retired: or Replaced: line records it ("Passed in CI on origin/main at
#     <commit>, <n> check(s): <URL>."). A failed, cancelled or timed-out check
#     refuses as a failing run does, pending checks are waited for within
#     SB_CI_WAIT, and no check at all refuses. A command proofs.local names still
#     runs here.
#
# The owner's acceptance and demotions are their acts; this script only records
# them. Pass words they actually said, never a paraphrase. Run from the project root.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
SB_ROOT=$(sb_project_root)
cd "$SB_ROOT" || exit 1
# The ledger, by lib.sh: the files written, and the views read.
# In the files layout (one file per gate) every mode below writes only the files of the gate it
# is about: an entry is docs/done/<gate>.md, a gate written out is docs/roadmap/<gate>.md. A
# ship edits no file two gates share, so two branches that each ship a gate merge cleanly.
files=; sb_files_layout && files=1
# The gate a ship names is the gate in flight it works on, where several are.
case "${1:-}" in ''|-*) ;; *)
  if [ -n "$files" ] && [ -z "${SB_GATE:-}" ] && [ -f "$(sb_plan_file "$1")" ]; then SB_GATE=$1; export SB_GATE; fi ;;
esac
plan=$(sb_plan_file) plan_red=$(sb_red_file) planv=$(sb_plan_view)
done=$(sb_done_file) donev=$(sb_done_view) roadmap=$(sb_roadmap_file) roadmapv=$(sb_roadmap_view)
# write_entry SLUG FILE SUM: the done entry in FILE, with its checksum, into the done record;
# sets home to the file that now holds it.
write_entry() {
  if [ -n "$files" ]; then
    home=$(sb_entry_file "$1")
    mkdir -p "$(dirname "$home")"
    { cat "$2"; printf '\n<!-- ship-gate %s -->\n' "$3"; } > "$home"
  else
    home=$done
    {
      [ -s "$done" ] && [ -n "$(tail -c 1 "$done")" ] && echo
      echo
      cat "$2"
      printf '\n<!-- ship-gate %s -->\n' "$3"
    } >> "$done"
  fi
}
today=$(sb_today)
TAB=$(printf '\t')
refuse() { printf 'ship-gate: %s\n' "$1" >&2; exit 1; }
# hold_proofs: takes the proof marker, so the stop hook waits while a proof may
# have the tree half-changed; sb_proof_release gives it back once they have run.
hold_proofs() {
  sb_proof_hold ship-gate.sh || refuse "a proof run (pid $(sb_proof_running)) is live; let it finish first"
  trap 'sb_proof_release; exit 130' INT TERM HUP
}

# ci_local CMD: CMD matches a pattern of proofs.local (a substring or a shell glob), so the CI,
# which runs only what the repository's workflows run, does not run it.
ci_local() {
  _cl=$(_k=0; _n=$(sb_count "$SB_CFG" proofs.local); while [ "$_k" -lt "$_n" ]; do sb_get "$SB_CFG" "proofs.local.$_k"; _k=$((_k + 1)); done)
  printf '%s\n' "$_cl" | { while IFS= read -r _cp; do
    [ -n "$_cp" ] || continue
    case "$1" in *"$_cp"*) exit 0 ;; esac
    # shellcheck disable=SC2254
    case "$1" in $_cp) exit 0 ;; esac
  done; exit 1; }
}
# ci_default: the repository's default branch: origin/HEAD, else main or master on origin, else main.
ci_default() {
  _cd=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) && [ -n "$_cd" ] && { echo "${_cd#origin/}"; return; }
  for _cd in main master; do git rev-parse -q --verify "refs/remotes/origin/$_cd" >/dev/null 2>&1 && { echo "$_cd"; return; }; done
  echo main
}
# ci_checks SHA: lib.sh sb_ci_checks, through this script's gh.
ci_checks() { SB_GH=$gh sb_ci_checks "$1"; }
# ci_wait SHA: waits, within SB_CI_WAIT seconds (3600), polling every SB_CI_POLL (30), for the
# CI's checks on commit SHA. 0: green (every check completed with success, neutral or skipped, and
# at least one), with ci_n checks and ci_url, a check's URL; 1: a check failed, was cancelled or
# timed out (each named on stderr); 2: checks still pending at the end (ci_pending of them); 3: no
# check at all. ci_waited is the wait.
ci_wait() {
  gh=${SB_GH:-gh}
  ci_waited=${SB_CI_WAIT:-3600} _poll=${SB_CI_POLL:-30} _t0=$(date +%s) _said= ci_n=0 ci_url= ci_pending=0
  while :; do
    if _ck=$(ci_checks "$1"); then
      _fail=$(printf '%s\n' "$_ck" | awk -F '\t' '$1 == "fail"')
      if [ -n "$_fail" ]; then
        printf '%s\n' "$_fail" | awk -F '\t' '{ print "ci: FAIL: " $2 (($3 != "") ? " (" $3 ")" : "") }' >&2
        return 1
      fi
      ci_n=$(printf '%s\n' "$_ck" | grep -c '^ok' || :)
      ci_pending=$(printf '%s\n' "$_ck" | grep -c '^pend' || :)
      if [ "$ci_n" -gt 0 ] && [ "$ci_pending" -eq 0 ]; then
        ci_url=$(printf '%s\n' "$_ck" | awk -F '\t' '$3 != "" { print $3; exit }')
        printf '%s\n' "$_ck" | awk -F '\t' 'NF { print "ci: pass: " $2 }'
        return 0
      fi
    else
      ci_pending=0; [ -n "$_said" ] || { _said=1; echo "ci: $gh could not read the checks of $(git rev-parse --short "$1") yet; asking again"; }
    fi
    if [ $(( $(date +%s) - _t0 )) -ge "$ci_waited" ]; then
      [ "$ci_pending" -gt 0 ] && return 2
      return 3
    fi
    sleep "$_poll"
  done
}
# ci_main COMMANDS WHAT: under proofs.source ci, whether COMMANDS (one per line) "pass now" for
# --retire-proof and --replace-proof: one that proofs.local names runs here, since the CI does not
# run it; the rest pass on a green CI run on the default branch's head commit (origin/<default>,
# fetched first), and are not run. Refuses as a failing run does; sets ci_said, the pass as the
# entry's line records it.
ci_main() {
  ci_said=
  _rest=$(printf '%s\n' "$1" | while IFS= read -r _c; do [ -n "$_c" ] && ! ci_local "$_c" && printf '%s\n' "$_c"; done)
  _here=$(printf '%s\n' "$1" | while IFS= read -r _c; do [ -n "$_c" ] && ci_local "$_c" && printf '%s\n' "$_c"; done)
  if [ -n "$_rest" ]; then
    _b=$(ci_default)
    git fetch -q origin "$_b" > "$out" 2>&1 || { cat "$out" >&2; refuse "proofs.source is ci, and origin/$_b could not be fetched (above), so whether the proof passes now cannot be read from its CI run"; }
    _ms=$(git rev-parse -q --verify "refs/remotes/origin/$_b^{commit}" 2>/dev/null) || refuse "proofs.source is ci, and origin has no branch $_b to read a CI run from"
    echo "ci: reading the CI run on origin/$_b at $(git rev-parse --short "$_ms") for $2"
    ci_wait "$_ms"; _cw=$?
    case $_cw in
      1) refuse "the CI run on origin/$_b at $(git rev-parse --short "$_ms") failed (above), so $slug has regressed or $_b is broken; a failing proof is never $3. Move the gate back with: ship-gate.sh --regress $slug --failed \"<the failing output>\"" ;;
      2) refuse "the CI run on origin/$_b at $(git rev-parse --short "$_ms") had not finished after $ci_waited seconds ($ci_pending check(s) still pending), so whether the proof passes now is not known: try again once it has (SB_CI_WAIT sets the wait)" ;;
      3) refuse "no CI check appeared on origin/$_b at $(git rev-parse --short "$_ms") within $ci_waited seconds, so whether the proof passes now cannot be read from CI (the CI may run only on pull requests, not on $_b itself); nothing was $3" ;;
    esac
    ci_said="Passed in CI on origin/$_b at $(git rev-parse --short=12 "$_ms"), $ci_n check(s)${ci_url:+: $ci_url}."
    printf '%s\n' "$_rest" | while IFS= read -r _c; do echo "passes in CI, not run here: $_c"; done
  fi
  if [ -n "$_here" ]; then
    hold_proofs
    _hf=$(printf '%s\n' "$_here" | while IFS= read -r _c; do (sh -c "$_c") > /dev/null 2>&1 < /dev/null || printf '%s\n' "$_c"; done)
    sb_proof_release
    [ -z "$_hf" ] || refuse "\"$(printf '%s\n' "$_hf" | head -n 1)\" fails now (proofs.local names it, so it runs here), so $slug has regressed; a failing proof is never $3. Move the gate back with: ship-gate.sh --regress $slug --failed \"<the failing output>\""
    printf '%s\n' "$_here" | while IFS= read -r _c; do echo "passes here (proofs.local, which the CI does not run): $_c"; done
  fi
  return 0
}
# ci_ready: what the CI cannot test is refused before anything else runs: a detached HEAD, the
# default branch, and a tracked file that differs from the commit the CI would test.
ci_ready() {
  branch=$(git symbolic-ref -q --short HEAD 2>/dev/null) || branch=
  [ -n "$branch" ] || refuse "proofs.source is ci, and HEAD is detached: check out the gate's branch, so it can be pushed and its pull request's CI run, then ship again"
  base=$(ci_default)
  [ "$branch" != "$base" ] || refuse "proofs.source is ci, and $branch is the default branch: the gate ships from a branch of its own, whose pull request into $base the CI runs on; create one (git switch -c <branch>) and ship again"
  _tc=$(sb_tracked_changes)
  [ -z "$_tc" ] || refuse "proofs.source is ci, and these tracked files differ from the last commit, which is what the CI tests: $(printf '%s\n' "$_tc" | tr '\n' ' ')- commit them (or undo them) and ship again"
  return 0
}
# ci_pass: pushes the gate's branch, opens or finds its pull request into the default branch, and
# waits for a green CI run on the exact head commit; sets ciline for the done entry, or refuses.
ci_pass() {
  gh=${SB_GH:-gh}
  sha=$(git rev-parse HEAD) || refuse "proofs.source is ci, and there is no commit to push"
  git push -q -u origin "$branch" > "$out" 2>&1 || { cat "$out" >&2; refuse "proofs.source is ci, and pushing $branch to origin failed (above), so the CI cannot run on it"; }
  _pv=$("$gh" pr view "$branch" --json url,baseRefName,state 2>/dev/null) && _pv=$(printf '%s\n' "$_pv" | sb_flatten) || _pv=
  _pst=$(sb_get "$_pv" state 2>/dev/null) || _pst=
  if [ "$_pst" = OPEN ]; then
    prurl=$(sb_get "$_pv" url 2>/dev/null) || prurl=
    _pb=$(sb_get "$_pv" baseRefName 2>/dev/null) || _pb=
    [ "$_pb" = "$base" ] || refuse "proofs.source is ci, and the open pull request for $branch ($prurl) is into $_pb, not $base, the default branch: the CI may run only on pull requests into $base, so its checks may never appear. Change its base to $base (gh pr edit $branch --base $base) and ship again"
    echo "ci: pushed $branch at $(git rev-parse --short "$sha"); its pull request into $base is $prurl"
  else
    prurl=$("$gh" pr create --head "$branch" --base "$base" --title "$slug" --body "The gate $slug, shipped by serial-build's ship-gate.sh on a green CI run of this commit (proofs.source ci)." 2> "$out.err" | awk 'NF { l = $0 } END { print l }')
    [ -n "$prurl" ] || { cat "$out.err" >&2; refuse "proofs.source is ci, and no pull request for $branch into $base could be opened (above)"; }
    echo "ci: pushed $branch at $(git rev-parse --short "$sha"); opened its pull request into $base: $prurl"
  fi
  # proofs.docs_only: a head that changed only docs since a green run of the same code takes that
  # run (ci-tested.sh), so the gate does not wait for a second full run of identical code.
  _tsha=$sha _ct= _cw=
  if sb_get "$SB_CFG" 'proofs.docs_only.#' >/dev/null 2>&1; then
    _ct=$(cd "$SB_ROOT" && SB_GH=$gh sh "$SB_PLUGIN/scripts/ci-tested.sh" "$sha" 2>&1) && _cw=0 || _cw=
    printf '%s\n' "$_ct" | grep -v '^ciline: '
  fi
  if [ "$_cw" = 0 ]; then
    ciline="CI: $(printf '%s\n' "$_ct" | sed -n 's/^ciline: //p'); pull request $prurl"
    _tsha=$(printf '%s\n' "$_ct" | sed -n 's/^ciline: green on \([0-9a-f]*\),.*/\1/p')
  else
  ci_wait "$sha"; _cw=$?
  fi
  case $_cw in
    1) refuse "a proof fails now, so $slug does not ship: the CI run on $(git rev-parse --short "$sha") failed (above; $prurl). Fix the product, or the proof where the proof is what is wrong, push, and ship again. This is not a regression: nothing is moved back." ;;
    2) refuse "the CI run on $(git rev-parse --short "$sha") had not finished after $ci_waited seconds ($ci_pending check(s) still pending; $prurl), so $slug does not ship yet: ship again once it has (SB_CI_WAIT sets the wait)" ;;
    3) refuse "no CI check appeared on $(git rev-parse --short "$sha") within $ci_waited seconds ($prurl), so $slug does not ship: the CI may not run on pull requests into $base, or on this branch. Check the workflows' triggers, or ship with \"proofs.source\" local" ;;
  esac
  [ -n "$ciline" ] || ciline="CI: green on $(git rev-parse --short=12 "$sha"), $ci_n check(s)${ci_url:+: $ci_url}; pull request $prurl"
  printf '%s\n' "$all" | while IFS= read -r _cmd; do
    [ -n "$_cmd" ] || continue
    if ci_local "$_cmd"; then echo "not run: $_cmd (proofs.source is ci, and the CI does not run it: proofs.local names it)"
    else echo "proof passed in CI at $(git rev-parse --short "$_tsha"): $_cmd"; fi
  done
  _nr=$(printf '%s\n' "$all" | while IFS= read -r _cmd; do [ -n "$_cmd" ] && ci_local "$_cmd" && printf '`%s`\n' "$_cmd"; done | awk 'NF { printf "%s%s", (n++ ? ", " : ""), $0 }')
  [ -z "$_nr" ] || ciline="$ciline; not run (proofs.local, which the CI does not run): $_nr"
}

# remove_section FILE HEADING_PREFIX SLUG: drops the "<prefix> <slug>" section, up
# to the next heading of the same or a higher level or a stage's "Later:" list,
# which belongs to the stage. Lines inside fenced code blocks never end it.
remove_section() {
  awk -v h="$2 $3" -v level="$2" '
    $0 == h { skip = 1; fence = 0; next }
    skip && /^(```|~~~)/ { fence = !fence; next }
    skip && !fence && /^#+ / { split($0, parts, " "); if (length(parts[1]) <= length(level)) skip = 0 }
    skip && !fence { t = tolower($0); gsub(/^[ \t*]+/, "", t); if (t ~ /^later[ \t]*(\([^)]*\))?[ \t]*:/) skip = 0 }
    !skip' "$1" > "$1.sb-tmp" && mv "$1.sb-tmp" "$1"
}

if [ "${1:-}" = --demote ]; then
  slug=${2:-}
  [ "${3:-}" = --owner-said ] && [ -n "${4:-}" ] || refuse 'usage: ship-gate.sh --demote <red-slug> --owner-said "<the owner'"'"'s words>"'
  [ -f "$plan" ] || refuse "no $plan"
  LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$planv" | awk -F '\t' -v s="$slug" '$1 == "FIND" && $3 == s { f = 1 } END { exit !f }' \
    || refuse "$plan_red records no finding $slug"
  line="Demoted $slug: \"$4\""
  awk -v add="$line" '
    /^## Red[[:space:]]*$/ { inred = 1 }
    inred && /^## / && !/^## Red/ { print add; print ""; inred = 0; done = 1 }
    { print }
    END { if (!done) { print ""; print add } }' "$plan_red" > "$plan_red.sb-tmp" && mv "$plan_red.sb-tmp" "$plan_red"
  git add -- "$plan_red" && git commit -q -m "serial-build: demote $slug" -- "$plan_red" || refuse "could not commit the demotion"
  echo "ship-gate: $slug demoted on the owner's word and committed; it no longer blocks the gate, and its test is not part of the proof."
  exit 0
fi

if [ "${1:-}" = --regress ]; then
  slug=${2:-}
  [ "${3:-}" = --failed ] && [ -n "${4:-}" ] || refuse 'usage: ship-gate.sh --regress <gate-slug> --failed "<the failing output>"'
  failed=$4
  [ -f "$donev" ] && grep -qx "## $slug" "$donev" || refuse "$done has no entry \"## $slug\""
  [ -f "$roadmap" ] || refuse "no $roadmap to move $slug back to"
  home=$(sb_done_file "$slug")
  entry=$(awk -v h="## $slug" '$0 == h { on = 1; next } on && /^## / { exit } on' "$donev")
  accepted=$(printf '%s\n' "$entry" | sed -n 's/^Accepted: //p' | head -n 1)
  src="regression-$slug"
  k=1
  while [ -e "docs/decisions/sources/$src.md" ]; do k=$((k + 1)); src="regression-$slug-$k"; done
  cat > "$roadmap.sb-gate" <<EOF
### $slug

Builds: the behaviour the shipped gate of the same name proved, restored. Its proof stopped passing; the failing output and the old proof commands are filed as the decision source $src.

Demo: the owner runs the gate's original demo again. Break it: the owner repeats the break step they used when they first accepted it.

Depends on: none.

Decided: the gate's original acceptance stands.

Decide by proof: none.

Open: none.

QA: every proof command in the decision source $src passes again.

Tried to break: the attacks recorded in the done entry filed in the decision source $src, and whatever change broke it, attacked again.

Acceptance: the owner can again say ${accepted:-the sentence they said when it first shipped}.
EOF
  if [ -n "$files" ]; then
    # The gate's own file, marked as a regression: every reader puts such a gate at the top of
    # the regressions stage, so the roadmap's index, which every gate shares, is not edited.
    gatefile=$(sb_roadmap_file "$slug")
    mkdir -p "$(dirname "$gatefile")"
    { printf '# %s\n\nStage: regressions\n' "$slug"; sed 1d "$roadmap.sb-gate"; } > "$gatefile" \
      || { rm -f "$roadmap.sb-gate"; refuse "could not write $gatefile, so its done entry is left as it was"; }
    rm -f "$roadmap.sb-gate"
  else
  cp "$roadmap" "$roadmap.sb-before"
  if grep -qx '## Stage: regressions' "$roadmap"; then
    awk -v f="$roadmap.sb-gate" -v goal="Goal: every shipped gate's proof passes again." '
      function put() { if (!hadgoal) { print goal; print "" } while ((getline l < f) > 0) print l; print ""; instage = 0 }
      $0 == "## Stage: regressions" { print; instage = 1; next }
      instage && /^Goal:/ { hadgoal = 1 }
      instage && /^#/ { put() }
      { print }
      END { if (instage) { print ""; put() } }' "$roadmap" > "$roadmap.sb-tmp"
  elif grep -q '^## ' "$roadmap"; then
    awk -v f="$roadmap.sb-gate" '!done && /^## / { print "## Stage: regressions\n\nGoal: every shipped gate'"'"'s proof passes again.\n"; while ((getline l < f) > 0) print l; print ""; done = 1 } { print }' "$roadmap" > "$roadmap.sb-tmp"
  else
    { cat "$roadmap"; printf '\n## Stage: regressions\n\nGoal: every shipped gate'"'"'s proof passes again.\n\n'; cat "$roadmap.sb-gate"; } > "$roadmap.sb-tmp"
  fi
  mv "$roadmap.sb-tmp" "$roadmap"
  rm -f "$roadmap.sb-gate"
  if ! grep -qx "### $slug" "$roadmap"; then
    mv "$roadmap.sb-before" "$roadmap"
    refuse "could not place $slug in $roadmap, so its done entry is left as it was"
  fi
  rm -f "$roadmap.sb-before"
  fi
  mkdir -p docs/decisions/sources
  {
    printf '# Source: %s stopped passing its proof\n\nRecorded %s by the handoff. The done entry as it stood, then the failing output, verbatim.\n\n---\n\n## The done entry\n\n%s\n\n## The failing output\n\n' "$slug" "$today" "$entry"
    printf '%s\n' "$failed" | sed 's/^/    /'
  } > "docs/decisions/sources/$src.md"
  if [ "$home" = "$(sb_done_head)" ]; then remove_section "$home" "##" "$slug"
  else
    rm -f "$home"
    # Shipped again, it takes its place by its new date, not the one the migration listed.
    order=$(sb_done_order)
    if [ -f "$order" ] && grep -qxF -- "$slug" "$order"; then
      grep -vxF -- "$slug" "$order" > "$order.sb-tmp"; mv "$order.sb-tmp" "$order"
    fi
  fi
  echo "ship-gate: $slug is back at the top of the roadmap as a regression gate; its failing output is filed as the decision source $src."
  exit 0
fi

if [ "${1:-}" = --stage-demo ]; then
  stage=${2:-}
  [ -n "$stage" ] && [ "${3:-}" = --accepted ] && [ -n "${4:-}" ] || refuse 'usage: ship-gate.sh --stage-demo "<stage name>" --accepted "<the owner'"'"'s words, verbatim>"'
  accepted=$4
  case "$accepted" in "Standing order of "*|"$SB_AUTO_ACCEPT"*|"$SB_RUN_ACCEPT"*|"Demo by: agent"*|"Lane: short"*)
    refuse "a stage's demo is the owner's own: it is recorded only on words they said after running it, never on a standing order or on proofs" ;;
  esac
  sb_stages_owed | grep -qxF -- "$stage" \
    || refuse "no demo of the stage \"$stage\" is owed: its last gate has not shipped (or a gate is back under it in the roadmap), its demo is already recorded, or no stage has that name. Owed now: $(sb_stages_owed | tr '\n' ';' | sed 's/;$//; s/;/; /g; s/^$/none/')"
  sslug=$(printf '%s' "$stage" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9][^a-z0-9]*/-/g; s/^-//; s/-$//')
  [ -n "$sslug" ] || refuse "the stage name \"$stage\" has no letter or digit to name its entry by"
  # The brief the owner ran: the newest one filed for this stage that no earlier demo of it cites.
  brief=
  for f in docs/decisions/sources/stage-demo-"$sslug"-[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*.md; do
    [ -f "$f" ] || continue
    b=${f##*/}; b=${b%.md}
    grep -qF -- "\`$b\`" "$donev" || brief=$b
  done
  [ -n "$brief" ] || refuse "no brief for the demo of the stage \"$stage\" is filed (docs/decisions/sources/stage-demo-$sslug-<date>.md, one no earlier demo used); /serial-build:demo-brief stage $stage writes it from the stage's shipped gates, and the owner runs that"
  # The gates the demo covers: those shipped from the stage since its last recorded demo.
  gates=$(awk -v st="$stage" '
    /^## / { g = substr($0, 4); next }
    $0 == "Stage demo: " st { n = 0; next }
    $0 == "Stage: " st { list[++n] = g }
    END { for (i = 1; i <= n; i++) printf "%s%s", (i > 1 ? ", " : ""), list[i] }' "$donev")
  eslug="stage-demo-$sslug" k=1
  while grep -qx "## $eslug" "$donev"; do k=$((k + 1)); eslug="stage-demo-$sslug-$k"; done
  owner=; sb_load_config && owner=$(sb_get "$SB_CFG" owner.name) || owner=
  entryf=$(mktemp "${TMPDIR:-/tmp}/sb-entry.XXXXXX") || exit 1
  trap 'rm -f "$entryf"' EXIT
  {
    printf '## %s\n\nDate: %s\n\nStage: %s\n\nStage demo: %s\n\n' "$eslug" "$today" "$stage" "$stage"
    printf 'Summary: The demo of the whole stage %s, run by %s once its last gate had shipped.\n\n' "$stage" "${owner:-the owner}"
    printf 'Gates: %s\n\n' "${gates:-none recorded}"
    printf 'Manual: %s ran one demo of the stage on the running product, from the brief filed as the decision source `%s`.\n\n' "${owner:-the owner}" "$brief"
    printf 'Tried to break: the break step of that brief, run by %s; what the red lane tried on each gate is in that gate'"'"'s own entry.\n' "${owner:-the owner}"
    printf '\nAccepted: "%s"\n' "$accepted"
    printf 'Accepted by: %s\n' "${owner:-the owner}"
  } > "$entryf"
  sum=$(cksum < "$entryf" | awk '{print $1 "-" $2}')
  write_entry "$eslug" "$entryf" "$sum"
  echo "ship-gate: the owner's demo of the stage $stage is recorded in $home as $eslug, citing the brief $brief."
  if ! canon=$(sh "$SB_PLUGIN/scripts/check-canon.sh" "$SB_ROOT"); then
    printf '%s\n' "$canon"
    echo "ship-gate: warning: the stage's demo is recorded, but the canon check above fails; fix the docs it names (the record itself is done and must not be repeated)."
  fi
  exit 0
fi

if [ "${1:-}" = --replace-proof ]; then
  rp_usage='usage: ship-gate.sh --replace-proof <gate-slug> --old "<proof command>" [--old "<proof command>"]... --new "<command>" --decision <decision-slug> --owner-said "<the owner'"'"'s words, verbatim>"'
  slug=${2:-}; [ -n "$slug" ] || refuse "$rp_usage"
  shift 2
  olds= new= dec= said=
  while [ $# -gt 0 ]; do
    [ -n "${2:-}" ] || refuse "$rp_usage"
    case "$1" in
      --old) olds="$olds$2
" ;;
      --new) [ -z "$new" ] || refuse "one --new command replaces the old ones; give it once"; new=$2 ;;
      --decision) dec=$2 ;;
      --owner-said) said=$2 ;;
      *) refuse "$rp_usage" ;;
    esac
    shift 2
  done
  [ -n "$olds" ] && [ -n "$new" ] && [ -n "$dec" ] && [ -n "$said" ] || refuse "$rp_usage"
  case "$olds$new" in *"$(printf '\r')"*) refuse "a command holds a carriage return" ;; esac
  [ -f "$donev" ] && grep -qx "## $slug" "$donev" || refuse "$done has no entry \"## $slug\""
  record=$(ls docs/decisions/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-"$dec".md 2>/dev/null | head -n 1)
  [ -n "$record" ] || refuse "no decision record docs/decisions/<date>-$dec.md; a proof is replaced only for a reason the owner can read, so record the decision first (through /serial-build:intake)"
  git ls-files --error-unmatch -- "$record" >/dev/null 2>&1 && git diff --quiet HEAD -- "$record" \
    || refuse "$record is not committed as it stands; a replacement cites a record the history holds"
  entry=$(awk -v h="## $slug" '
    $0 == h { on = 1; print; next }
    on && /^<!-- ship-gate [0-9-]+ -->$/ { exit }
    on && !NF { held = held "\n"; next }
    on { printf "%s%s\n", held, $0; held = "" }' "$donev")
  sum=$(awk -v h="## $slug" '$0 == h { on = 1; next } on && /^<!-- ship-gate [0-9-]+ -->$/ { print $3; exit } on && /^## / { exit }' "$donev")
  [ -n "$sum" ] && [ "$(printf '%s\n' "$entry" | cksum | awk '{print $1 "-" $2}')" = "$sum" ] \
    || refuse "the done entry $slug is not as ship-gate.sh wrote it, so no proof of it is replaced; that is the owner's call"
  proof=$(printf '%s\n' "$entry" | awk '/^Proof:/ { on = 1; next } on && /^    / { print substr($0, 5); next } on && NF { exit }')
  olds=$(printf '%s' "$olds" | awk 'NF && !seen[$0]++')
  printf '%s\n' "$olds" | while IFS= read -r c; do
    printf '%s\n' "$proof" | grep -qxF -- "$c" || { printf 'ship-gate: the Proof block of %s has no command "%s"; give each exactly as listed\n' "$slug" "$c" >&2; exit 1; }
  done || exit 1
  if printf '%s\n' "$proof" | grep -qxF -- "$new" && ! printf '%s\n' "$olds" | grep -qxF -- "$new"; then
    refuse "\"$new\" is in the Proof block of $slug already; retire the old commands instead (--retire-proof)"
  fi
  # A red test the old commands run and the new one does not name is named in the record.
  if sb_load_config && [ "$(sb_count "$SB_CFG" red.test_paths)" -gt 0 ]; then
    set -f
    for w in $olds; do
      w=${w%%::*}
      [ -f "$w" ] || continue
      printf '%s\n' "$w" | sb_filter "$SB_CFG" red.test_paths | grep -q . || continue
      named=
      for nw in $new; do [ "${nw%%::*}" = "$w" ] && named=1; done
      [ -n "$named" ] || grep -qF -- "$w" "$record" \
        || refuse "the old commands run the test $w, which \"$new\" does not name, and $record does not name it either; say in the record what runs it now"
    done
    set +f
  fi
  ci_said=
  if [ "$(sb_get "${SB_CFG:-}" proofs.source 2>/dev/null)" = ci ]; then
    out=$(mktemp "${TMPDIR:-/tmp}/sb-ci.XXXXXX") || exit 1
    ci_main "$(printf '%s\n%s\n' "$olds" "$new")" "the old commands and the new one" replaced
    rm -f "$out"
  else
  hold_proofs
  failed=$(printf '%s\n' "$olds" | while IFS= read -r c; do (sh -c "$c") > /dev/null 2>&1 < /dev/null || printf '%s\n' "$c"; done)
  if [ -n "$failed" ]; then
    sb_proof_release
    refuse "\"$(printf '%s\n' "$failed" | head -n 1)\" fails now, so $slug has regressed; a failing proof is never replaced. Move the gate back with: ship-gate.sh --regress $slug --failed \"<the failing output>\""
  fi
  rout=$(mktemp "${TMPDIR:-/tmp}/sb-replace-out.XXXXXX") || exit 1
  if ! (sh -c "$new") > "$rout" 2>&1 < /dev/null; then
    sb_proof_release
    why=$(tail -n 3 "$rout" | tr '\n' ' '); rm -f "$rout"
    refuse "the new command \"$new\" fails now, so it replaces nothing: $why"
  fi
  rm -f "$rout"
  sb_proof_release
  fi
  newf=$(mktemp "${TMPDIR:-/tmp}/sb-replace.XXXXXX") || exit 1
  home=$(sb_done_file "$slug")
  trap 'rm -f "$newf" "$home.sb-tmp"' EXIT
  oldlist=$(printf '%s\n' "$olds" | awk '{ printf "%s`%s`", (NR > 1 ? ", " : ""), $0 }')
  printf '%s\n' "$entry" | OLDS=$olds NEW=$new SAID=$said awk -v add="Replaced: $oldlist in the proof with \`$new\`.${ci_said:+ $ci_said} See \`$dec\`. The owner said: " '
    BEGIN { add = add "\"" ENVIRON["SAID"] "\""; n = split(ENVIRON["OLDS"], o, "\n"); for (i = 1; i <= n; i++) if (o[i] != "") old["    " o[i]] = 1 }
    /^Proof:/ { on = 1 } on && ($0 in old) { if (!put_new) { print "    " ENVIRON["NEW"]; put_new = 1 }; next } on && NF && !/^    / && !/^Proof:/ { on = 0 }
    /^Accepted: / && !put { print add; print ""; put = 1 }
    { print }' > "$newf"
  newsum=$(cksum < "$newf" | awk '{print $1 "-" $2}')
  src="replaced-$slug-$today" k=1
  while [ -e "docs/decisions/sources/$src.md" ]; do k=$((k + 1)); src="replaced-$slug-$today-$k"; done
  mkdir -p docs/decisions/sources
  printf '# Source: proofs of %s replaced\n\nRecorded %s by ship-gate.sh --replace-proof. Replaced: %s with `%s`. Why: See `%s`. The done entry as it stood, verbatim.\n\n---\n\n%s\n' "$slug" "$today" "$oldlist" "$new" "$dec" "$entry" > "docs/decisions/sources/$src.md"
  awk -v h="## $slug" -v f="$newf" -v mark="<!-- ship-gate $newsum -->" '
    $0 == h { while ((getline l < f) > 0) print l; print ""; print mark; skip = 1; next }
    skip && /^<!-- ship-gate [0-9-]+ -->$/ { skip = 0; next }
    !skip' "$home" > "$home.sb-tmp" && mv "$home.sb-tmp" "$home"
  git add -- "$home" "docs/decisions/sources/$src.md" && git commit -q -m "serial-build: replace proof $slug" -- "$home" "docs/decisions/sources/$src.md" \
    || refuse "the entry is rewritten but could not be committed; commit $home and the source yourself"
  echo "ship-gate: in $slug's proof, $oldlist replaced with \`$new\` (See \`$dec\`${ci_said:+; $ci_said}); the old entry is filed as the decision source $src."
  exit 0
fi

if [ "${1:-}" = --retire-proof ]; then
  slug=${2:-} cmd=${3:-}
  [ -n "$slug" ] && [ -n "$cmd" ] && [ "${4:-}" = --decision ] && [ -n "${5:-}" ] && [ "${6:-}" = --owner-said ] && [ -n "${7:-}" ] \
    || refuse 'usage: ship-gate.sh --retire-proof <gate-slug> "<proof command>" --decision <decision-slug> --owner-said "<the owner'"'"'s words, verbatim>"'
  dec=$5 said=$7
  [ -f "$donev" ] && grep -qx "## $slug" "$donev" || refuse "$done has no entry \"## $slug\""
  record=$(ls docs/decisions/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-"$dec".md 2>/dev/null | head -n 1)
  [ -n "$record" ] || refuse "no decision record docs/decisions/<date>-$dec.md; a proof is retired only for a reason the owner can read, so record the decision first (through /serial-build:intake)"
  git ls-files --error-unmatch -- "$record" >/dev/null 2>&1 && git diff --quiet HEAD -- "$record" \
    || refuse "$record is not committed as it stands; a retirement cites a record the history holds"
  # The entry as check-canon.sh reads it: from its heading to its checksum line,
  # blank lines kept only between text.
  entry=$(awk -v h="## $slug" '
    $0 == h { on = 1; print; next }
    on && /^<!-- ship-gate [0-9-]+ -->$/ { exit }
    on && !NF { held = held "\n"; next }
    on { printf "%s%s\n", held, $0; held = "" }' "$donev")
  sum=$(awk -v h="## $slug" '$0 == h { on = 1; next } on && /^<!-- ship-gate [0-9-]+ -->$/ { print $3; exit } on && /^## / { exit }' "$donev")
  [ -n "$sum" ] && [ "$(printf '%s\n' "$entry" | cksum | awk '{print $1 "-" $2}')" = "$sum" ] \
    || refuse "the done entry $slug is not as ship-gate.sh wrote it, so nothing is retired from it; that is the owner's call"
  proof=$(printf '%s\n' "$entry" | awk '/^Proof:/ { on = 1; next } on && /^    / { print substr($0, 5); next } on && NF { exit }')
  printf '%s\n' "$proof" | grep -qxF -- "$cmd" || refuse "the Proof block of $slug has no command \"$cmd\"; give it exactly as listed"
  [ "$(printf '%s\n' "$proof" | grep -c .)" -gt 1 ] || refuse "\"$cmd\" is the last proof of $slug; a shipped gate keeps at least one proof the handoff re-runs"
  if sb_load_config && [ "$(sb_count "$SB_CFG" red.test_paths)" -gt 0 ]; then
    set -f
    for w in $cmd; do
      w=${w%%::*}
      [ -f "$w" ] || continue
      if printf '%s\n' "$w" | sb_filter "$SB_CFG" red.test_paths | grep -q . && ! grep -qF -- "$w" "$record"; then
        refuse "\"$cmd\" runs the test $w, and $record does not name it; say in the record which proof still runs it, or that it is retired on purpose"
      fi
    done
    set +f
  fi
  ci_said=
  if [ "$(sb_get "${SB_CFG:-}" proofs.source 2>/dev/null)" = ci ]; then
    out=$(mktemp "${TMPDIR:-/tmp}/sb-ci.XXXXXX") || exit 1
    ci_main "$cmd" "the command" retired
    rm -f "$out"
  else
  hold_proofs
  if ! (sh -c "$cmd") > /dev/null 2>&1 < /dev/null; then
    sb_proof_release
    refuse "\"$cmd\" fails now, so $slug has regressed; a failing proof is never retired. Move the gate back with: ship-gate.sh --regress $slug --failed \"<the failing output>\""
  fi
  sb_proof_release
  fi
  newf=$(mktemp "${TMPDIR:-/tmp}/sb-retire.XXXXXX") || exit 1
  home=$(sb_done_file "$slug")
  trap 'rm -f "$newf" "$home.sb-tmp"' EXIT
  printf '%s\n' "$entry" | CMD=$cmd SAID=$said awk -v add="Retired: \`$cmd\` from the proof.${ci_said:+ $ci_said} See \`$dec\`. The owner said: " '
    BEGIN { add = add "\"" ENVIRON["SAID"] "\"" }
    /^Proof:/ { on = 1 } on && $0 == "    " ENVIRON["CMD"] && !gone { gone = 1; next } on && NF && !/^    / && !/^Proof:/ { on = 0 }
    /^Accepted: / && !put { print add; print ""; put = 1 }
    { print }' > "$newf"
  newsum=$(cksum < "$newf" | awk '{print $1 "-" $2}')
  src="retired-$slug-$today" k=1
  while [ -e "docs/decisions/sources/$src.md" ]; do k=$((k + 1)); src="retired-$slug-$today-$k"; done
  mkdir -p docs/decisions/sources
  printf '# Source: a proof of %s retired\n\nRecorded %s by ship-gate.sh --retire-proof. Retired: `%s`. Why: See `%s`. The done entry as it stood, verbatim.\n\n---\n\n%s\n' "$slug" "$today" "$cmd" "$dec" "$entry" > "docs/decisions/sources/$src.md"
  awk -v h="## $slug" -v f="$newf" -v mark="<!-- ship-gate $newsum -->" '
    $0 == h { while ((getline l < f) > 0) print l; print ""; print mark; skip = 1; next }
    skip && /^<!-- ship-gate [0-9-]+ -->$/ { skip = 0; next }
    !skip' "$home" > "$home.sb-tmp" && mv "$home.sb-tmp" "$home"
  git add -- "$home" "docs/decisions/sources/$src.md" && git commit -q -m "serial-build: retire proof $slug" -- "$home" "docs/decisions/sources/$src.md" \
    || refuse "the entry is rewritten but could not be committed; commit $home and the source yourself"
  echo "ship-gate: \`$cmd\` is retired from $slug's proof (See \`$dec\`${ci_said:+; $ci_said}); the old entry is filed as the decision source $src. The handoff no longer re-runs it."
  # The active plan may run the same test files; deleting them would fail its
  # handoff with no hint why, so name each line that does.
  if [ -f "$plan" ]; then
    planproof=$(awk '/^## / { exit } /^Proof/ { on = 1; next } on && /^(    |\t)/ { print; next } on && NF { exit }' "$plan")
    set -f
    for w in $cmd; do
      w=${w%%::*}
      [ -f "$w" ] || continue
      hits=$(printf '%s\n' "$planproof" | grep -F -- "$w")
      [ -n "$hits" ] && printf 'ship-gate: warning: the active plan'"'"'s Proof block still runs %s:\n%s\nDrop it from %s before deleting %s, or the active gate'"'"'s handoff fails.\n' "$w" "$hits" "$plan" "$w" >&2
    done
    set +f
  fi
  exit 0
fi

slug=${1:-}
ship_usage='usage: ship-gate.sh <gate-slug> --accepted "<the owner'"'"'s words, verbatim>" [--lower-score "<the owner'"'"'s words, verbatim>"]'
[ "${2:-}" = --accepted ] && [ -n "${3:-}" ] || refuse "$ship_usage"
accepted=$3
# The owner's words allowing this ship to record a lower score than the last one (the score, below).
lower=
if [ $# -gt 3 ]; then
  [ "$4" = --lower-score ] && [ -n "${5:-}" ] && [ $# -eq 5 ] || refuse "$ship_usage"
  lower=$5
fi
[ -f "$plan" ] || refuse "no $plan, so no gate in flight"
active=$(awk '/^# /{print substr($0, 3); exit}' "$plan")
[ "$active" = "$slug" ] || refuse "$plan is the plan for $active, not $slug"
# A build changed what only the owner decides and nobody has said the owner read it: the driver
# lets the red lane and the demo go on meanwhile. Only the standing order, accepting a gate whose
# plan says Demo by: agent on its proofs, ships with such changes, and only those that hold
# acceptance alone: the done entry lists them for the owner to read after the ship (the owner's
# choice of 2026-12-07), and so does the project's setting "autonomy.demos": "agent", which is
# that choice made for every gate (2026-12-17). The order's or the setting's words are checked against next-step.sh below, before
# anything is written; a gate accepted on its proofs with no order waits for the owner to read.
hold=$(sb_review_hold) unread=
if [ -f "$hold" ]; then
  case "$accepted" in "Standing order of "*|"$SB_AUTO_ACCEPT"*|"$SB_RUN_ACCEPT"*)
    sb_hold_hard "$hold" || unread=$(awk -F '\t' 'NF { printf "%s%s", (n++ ? "; " : ""), $NF }' "$hold") ;;
  esac
  [ -n "$unread" ] || refuse "$slug does not ship yet: a build session changed what only the owner decides, and nobody has said the owner read it:
$(awk -F '\t' '{ print $NF }' "$hold")
Once the owner has read the change (git diff and git log on docs/) and said so, clear the hold, running nothing else: sh \"$SB_PLUGIN/scripts/advance.sh\" --reviewed --max-steps 0"
fi

if ! red=$(sh "$SB_PLUGIN/scripts/red-status.sh" --fresh "$SB_ROOT"); then
  printf '%s\n' "$red" >&2
  refuse "$slug does not ship while the red lane's record is not clear (above)."
fi
printf '%s\n' "$red"
elsewhere=$(sb_elsewhere_missing "$planv")
if [ -n "$elsewhere" ]; then
  refuse "$slug does not ship yet: these kinds of finding were fixed here, and no commit says where else in the repository the same fault can be:
$(printf '%s\n' "$elsewhere" | awk -F '\t' '{ printf "  %s (%s)\n", $1, $2 }')
For each, search the whole repository for a few minutes, every project in it, by what the code does, then record it (\"nothing\" is an answer), as:
$(printf '%s\n' "$elsewhere" | awk -F '\t' '{ printf "  git commit --allow-empty -m \"Elsewhere: %s\" -m \"Elsewhere (%s): <what was searched>; <each file:line and what is wrong there, or nothing>\"\n", $2, $2 }')
What it finds outside this gate goes to /serial-build:intake and does not hold this ship."
fi

# Only the plan's top block, before its first "## " section (Demo brief, Red), holds
# the proof; a line in a later section that happens to start with "Proof" is not one.
proofs=$(sb_plan_proofs < "$plan")
manual=$(awk '/^## / { exit } /^Manual:/ { on = 1 } on && !NF { exit } on' "$plan")
# The recommendations the driver took at the plan's approval under a standing order (advance.sh).
taken=$(awk '/^## / { exit } /^Taken: /' "$plan")
# What the proofs exercise beyond the paths they name, for proofs.rerun affected (run-proofs.sh).
covers=$(awk '/^## / { exit } /^Covers:/' "$plan")
[ -n "$proofs$manual" ] || refuse "$plan has no Proof block (indented commands under a line starting \"Proof\") and no Manual: line; done needs a proof that can be re-run"

records=$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$planv")
rows() { printf '%s\n' "$records" | awk -F '\t' -v k="$1" '$1 == k'; }
demoted_slugs=$(rows DEMOTE | cut -f 2)
is_demoted() { printf '%s\n' "$demoted_slugs" | grep -qx "$1"; }
# The proofs: the plan's, and each finding's reproduce command, less those that only run the
# finding's own test file the way the project's suite does (red-status.sh ran them just above).
sb_load_config || SB_CFG=
suite_slugs=$(sb_red_repros "$planv" | awk -F '\t' '$2 == "suite" { print $1 }')
in_suite() { printf '%s\n' "$suite_slugs" | grep -qx "$1"; }
all=$(sb_gate_proofs "$planv")
out=$(mktemp "${TMPDIR:-/tmp}/sb-ship.XXXXXX") || exit 1
entryf=$(mktemp "${TMPDIR:-/tmp}/sb-entry.XXXXXX") || exit 1
trap 'sb_proof_release; rm -f "$out" "$out.err" "$entryf"' EXIT
# A pass run-proofs.sh --plan recorded for this gate, these commands, this commit and this tree
# stands in for running them again; anything else, and they run here as they always did.
recorded= ciline=
psource=$(sb_get "$SB_CFG" proofs.source 2>/dev/null) || psource=
if [ "$psource" = ci ] && [ -n "$all" ]; then
  ci_ready
  echo "proofs: proofs.source is ci, so no proof runs here: a green CI run on the gate's pushed head commit is its proof pass, once the acceptance checks below pass"
elif [ -n "$all" ] && key=$(sb_proofs_key "$all") && [ -f "$(sb_proofs_record)" ] \
   && [ "$(cat "$(sb_proofs_record)")" = "pass$TAB$slug$TAB$key" ]; then
  recorded=${key%% *}
  printf '%s\n' "$all" | while IFS= read -r cmd; do echo "proof passed at $recorded (run-proofs.sh --plan, not run again): $cmd"; done
elif [ -n "$all" ]; then
  hold_proofs
  while IFS= read -r cmd; do
    if ! (sh -c "$cmd") > "$out" 2>&1 < /dev/null; then
      tail -n 20 "$out" >&2
      refuse "a proof fails now, so $slug does not ship: $cmd"
    fi
    echo "proof passes: $cmd"
  done <<EOF
$all
EOF
  sb_proof_release
fi

# Acceptance is the owner's: ship only where next-step.sh says the gate waits on their demo
# (built, attacked, briefed, the agent's run of the brief passed), or, for a gate whose approved
# plan says Demo by: agent, where it says the gate is accepted on its proofs (the step accept),
# with exactly the words it gives when the words are not the owner's own. The red lane was
# checked above, so next-step need not run its tests again.
ns=$(SB_SHIP_RED_CLEAR=1 sh "$SB_PLUGIN/scripts/next-step.sh" "$SB_ROOT" 2>&1)
nstep=$(printf '%s\n' "$ns" | sed -n 's/^step: //p' | head -n 1)
nwhy=$(printf '%s\n' "$ns" | sed -n 's/^why: //p' | head -n 1)
case "$accepted" in
  "Standing order of "*)
    [ "$nstep" = accept ] && [ "$(printf '%s\n' "$ns" | sed -n 's/^accepted: //p')" = "$accepted" ] \
      || refuse "these words name a standing order, but next-step.sh does not say the order accepts $slug with them (its step: ${nstep:-none}, because $nwhy)" ;;
  "$SB_AUTO_ACCEPT"*)
    [ "$nstep" = accept ] && [ "$(printf '%s\n' "$ns" | sed -n 's/^accepted: //p')" = "$accepted" ] \
      || refuse "these words name the project's setting \"autonomy\": {\"demos\": \"agent\"}, but next-step.sh does not say the setting accepts $slug with them (its step: ${nstep:-none}, because $nwhy)" ;;
  "$SB_RUN_ACCEPT"*)
    [ "$nstep" = accept ] && [ "$(printf '%s\n' "$ns" | sed -n 's/^accepted: //p')" = "$accepted" ] \
      || refuse "these words name the project's setting \"autonomy\": {\"demos\": \"run\"}, but next-step.sh does not say the agent's whole demo accepts $slug with them (its step: ${nstep:-none}, because $nwhy)" ;;
  "Demo by: agent"*)
    [ "$nstep" = accept ] && [ "$(printf '%s\n' "$ns" | sed -n 's/^accepted: //p')" = "$accepted" ] \
      || refuse "these words say $slug is accepted on its proofs under Demo by: agent, but next-step.sh does not say so with them (its step: ${nstep:-none}, because $nwhy)" ;;
  "Lane: short"*)
    [ "$nstep" = accept ] && [ "$(printf '%s\n' "$ns" | sed -n 's/^accepted: //p')" = "$accepted" ] \
      || refuse "these words say $slug is accepted on its proofs in the short lane, but next-step.sh does not say so with them (its step: ${nstep:-none}, because $nwhy)" ;;
  *)
    case "$nstep" in demo|accept) ;; *)
      # A fix made during the owner's demo left the brief and the agent's run behind the code:
      # name what changed and the command that re-verifies it, so the owner need not start over.
      if drift=$(sh "$SB_PLUGIN/scripts/next-step.sh" drift 2>/dev/null); then :; elif printf '%s\n' "$drift" | grep -q '^drift: [0-9]'; then
        refuse "the code changed after the demo was verified, so $slug is not shipped on code nobody checked:
$(printf '%s\n' "$drift" | sed -n '/^drift:/,$p')
/serial-build:handoff re-verifies the change (the red lane on what changed where its record is stale, then the demo brief and the agent's run) and ships on the owner's sentence already given; the owner is asked again only if a check fails."
      fi
      refuse "$slug is not waiting on the owner's acceptance: next-step.sh says the next step is ${nstep:-none}, because $nwhy. The owner accepts only once the gate is built, attacked and briefed." ;;
    esac ;;
esac

# Under proofs.source ci the proofs pass when the CI run on the pushed head commit is green.
if [ "$psource" = ci ] && [ -n "$all" ]; then ci_pass; fi

# The score: measured last, once everything else says the gate ships, since the command may be
# slow or call a deployed service. Nothing has been written yet, so a refusal here leaves the
# gate exactly where it was.
scoreline=
scmd=$(sb_get "$SB_CFG" score.command 2>/dev/null) || scmd=
if [ -n "$scmd" ]; then
  (SB_SCORE_GATE=$slug sh -c "$scmd") > "$out" 2> "$out.err" < /dev/null; src=$?
  said=$(awk 'NF { l = $0 } END { print l }' "$out")
fi
if [ -n "$scmd" ] && [ "$src" = 77 ]; then
  # Exit 77: the score was not run here (a test runner's "skipped"). The ship goes on with a
  # Score: line saying so, which no later ship compares with.
  [ -n "$said" ] || said=$(awk 'NF { l = $0 } END { print l }' "$out.err")
  said=$(printf '%s' "${said:-exit 77}" | tr -d '"()' | sed 's/^[ 	]*//; s/[ 	]*$//')
  scoreline="Score: not run ($said)"
  echo "score: not run: $said"
  [ -z "$lower" ] || echo "score: it was not run, so there is no lower score to allow: the owner's words allowing one were not needed and are not recorded"
elif [ -n "$scmd" ]; then
  if [ "$src" != 0 ]; then
    { tail -n 20 "$out"; tail -n 20 "$out.err"; } >&2
    refuse "the score command fails, so $slug does not ship: a project that scores each ship records a score with every one (exit 77 alone says it was not run here, and the ship goes on). The command (\"score.command\" in .claude/serial-build.json): $scmd"
  fi
  score=$(printf '%s\n' "$said" | awk '{ print $1 }')
  if ! printf '%s\n' "$score" | grep -Eq '^-?[0-9]+(\.[0-9]+)?$'; then
    { tail -n 20 "$out"; tail -n 20 "$out.err"; } >&2
    refuse "the score command printed no score, so $slug does not ship: the last line it prints must open with a number (\"87.5\", or \"87.5 of 100 places answered\"), and it printed \"$said\". The command: $scmd"
  fi
  note=$(printf '%s\n' "$said" | sed 's/^[^ 	]*[ 	]*//' | tr -d '"')
  # The newest done entry that carries a score, and the gate it belongs to: a "Score: not run"
  # line is no score, so it is passed over.
  prev=$([ -f "$donev" ] && awk '/^## / { g = substr($0, 4) } /^Score: -?[0-9]/ { s = $2; at = g } END { if (s != "") print s "\t" at }' "$donev")
  pscore=${prev%%"$TAB"*} pgate=${prev#*"$TAB"}
  scoreline="Score: $score${note:+ $note}"
  if [ -z "$prev" ]; then
    scoreline="$scoreline (the first recorded)"
    echo "score: $score${note:+ $note}; the first recorded"
  elif awk -v a="$score" -v b="$pscore" 'BEGIN { exit !(a + 0 < b + 0) }'; then
    [ -n "$lower" ] || refuse "$slug would record a score of $score, lower than the $pscore recorded when $pgate shipped, and the score only improves. Nothing was written. Find what lowered it and fix it in this gate. Only the owner can allow a lower score, for this ship alone, in their own words: ship-gate.sh $slug --accepted \"<the accepting words>\" --lower-score \"<the owner's words, verbatim>\""
    scoreline="$scoreline (lower than the $pscore recorded when $pgate shipped; allowed by the owner: \"$(printf '%s' "$lower" | tr -d '"' | tr '\n' ' ')\")"
    echo "score: $score${note:+ $note}; lower than the $pscore recorded when $pgate shipped, which the owner's words allow for this ship"
  else
    scoreline="$scoreline (the last recorded was $pscore, when $pgate shipped)"
    echo "score: $score${note:+ $note}; the last recorded was $pscore, when $pgate shipped"
    [ -z "$lower" ] || echo "score: it is not lower, so the owner's words allowing a lower one were not needed and are not recorded"
  fi
elif [ -n "$lower" ]; then
  refuse "--lower-score allows a lower score, and this project scores nothing (no \"score.command\" in .claude/serial-build.json); nothing was done"
fi

attempts=$(rows RUN | awk -F '\t' '{ t += $3 } END { print t + 0 }')
runs=$(rows RUN | grep -c .)
sources=$(rows RUN | cut -f 5 | grep -v '^-$' | tr '\n' ',' | sed 's/,$//; s/,/, /g')
voids=$(rows VOID | grep -c .)
costs=$( { rows COST | awk -F '\t' '{ print "run " $2 ": " $3 }'
  rows VOID | cut -f 2 | sed 's/^Voided red run: */voided: /; s/\.$//'; } | awk 'NF { printf "%s%s", (n++ ? "; " : ""), $0 }')
join() { awk 'NF { printf "%s%s", (n++ ? "; " : ""), $0 }'; }
named=$(rows FIND | awk -F '\t' '!seen[$3]++ { b = $6; sub(/^- red-[a-z0-9-]*: /, "", b); sub(/[. ]*Kind: `.*/, "", b); sub(/[. ]*Test: `.*/, "", b); print $3 " (" b ")" }' \
  | while IFS= read -r g; do is_demoted "${g%% *}" || printf '%s\n' "$g"; done)
guarded=$(printf '%s\n' "$named" | while IFS= read -r g; do in_suite "${g%% *}" || printf '%s\n' "$g"; done | join)
by_suite=$(printf '%s\n' "$named" | while IFS= read -r g; do [ -n "$g" ] && in_suite "${g%% *}" && printf '%s\n' "$g"; done | join)
demoted=$(rows DEMOTE | cut -f 3 | sed 's/^Demoted //' | join)
# Runs a threshold spared (red-skip.sh), with their reasons, which red-status.sh has just re-checked.
skipped=$(rows SKIP | awk -F '\t' -v r="$runs" '$2 == r { print $3 }' | sed 's/^Red skipped: //; s/\.$//' | join)

# The plan outlives the ship as a decision source, named here so the entry can cite it.
plansrc="plan-$slug-$today" k=1
while [ -e "docs/decisions/sources/$plansrc.md" ]; do k=$((k + 1)); plansrc="plan-$slug-$today-$k"; done

# The stage the gate sat under, so a tracker mirroring the ledger keeps a shipped gate's parent.
stage=$(awk -v h="### $slug" '/^## / { s = "" } /^## Stage: / { s = substr($0, 11) } $0 == h { print s; exit }' "$roadmapv")
# The last gate of its stage: the owner owes one demo of the whole stage (lib.sh, sb_stages_owed).
# A gate that ships in the short lane says so in its entry, with what short-lane.sh read in its diff.
shortlane=
if [ "$(sb_lane < "$plan")" = short ]; then
  shortlane=$(sh "$SB_PLUGIN/scripts/short-lane.sh" --diff 2>/dev/null | sed -n 's/^why: //p' | head -n 1)
  shortlane=${shortlane:-as its approved plan says}
fi
stage_owed=
[ -n "$stage" ] && [ "$stage" != regressions ] && ! sb_stage_open "$stage" "$slug" && stage_owed=$stage
# What the gate built, in one sentence (its Builds paragraph's first), so the shipped gate keeps a
# readable title wherever the ledger is mirrored.
summary=$(awk -v h="### $slug" '
  $0 == h { on = 1; next }
  on && /^#/ { exit }
  on { t = $0; gsub(/^[ \t*]+/, "", t) }
  on && !b && tolower(t) ~ /^builds[*]*:/ { sub(/^[^:]*:[* \t]*/, "", t); b = t; inb = 1; next }
  inb && NF { b = b " " $0; next }
  inb { exit }
  END { gsub(/[ \t]+/, " ", b); if (match(b, /[.?!]( |$)/)) b = substr(b, 1, RSTART); print b }' "$roadmapv")
# Who accepted it: the owner, in their own session, or through their standing order.
owner=; sb_load_config && owner=$(sb_get "$SB_CFG" owner.name) || owner=
case "$accepted" in
  "Standing order of "*) by="${owner:-the owner}, through a standing order" ;;
  "$SB_AUTO_ACCEPT"*) by="${owner:-the owner}, through the project's setting that every gate is accepted on its proofs" ;;
  "$SB_RUN_ACCEPT"*) by="${owner:-the owner}, through the project's setting that the demo-runner agent's passed run of the whole demo accepts each gate" ;;
  "Demo by: agent"*) by="${owner:-the owner}, through the approved plan's Demo by: agent" ;;
  "Lane: short"*) by="${owner:-the owner}, through the approved plan's Lane: short" ;;
  *) by=${owner:-the owner} ;;
esac

{
  printf '## %s\n\nDate: %s\n\n' "$slug" "$today"
  [ -n "$stage" ] && printf 'Stage: %s\n\n' "$stage"
  [ -n "$stage_owed" ] && printf 'Stage demo owed: %s\n\n' "$stage_owed"
  [ -z "$shortlane" ] || printf 'Lane: short (%s)\n\n' "$shortlane"
  [ -n "$summary" ] && printf 'Summary: %s\n\n' "$summary"
  [ -z "$scoreline" ] || printf '%s\n\n' "$scoreline"
  if [ -n "$all" ]; then
    printf 'Proof:\n\n'
    printf '%s\n' "$all" | sed 's/^/    /'
    echo
  fi
  [ -z "$ciline" ] || printf '%s\n\n' "$ciline"
  [ -z "$covers" ] || printf '%s\n\n' "$covers"
  [ -n "$manual" ] && printf '%s\n\n' "$manual"
  printf 'Tried to break: %s attempts by the red lane over %s run(s)' "$attempts" "$runs"
  [ "$voids" -gt 0 ] && printf ' and %s voided run(s)' "$voids"
  printf ', raw output filed as %s; ' "${sources:-no source}"
  [ -n "$costs" ] && printf 'red lane cost: %s; ' "$costs"
  if [ -n "$guarded" ]; then printf 'findings now guarded by the proof above: %s' "$guarded"
  elif [ -z "$by_suite" ]; then printf 'none found'; fi
  if [ -n "$by_suite" ]; then
    [ -n "$guarded" ] && printf '; '
    printf 'findings guarded by their own tests, which the suite runs, so their reproduce commands are not listed: %s' "$by_suite"
  fi
  [ -n "$demoted" ] && printf '; demoted by the owner: %s' "$demoted"
  [ -n "$skipped" ] && printf '; red run skipped by the project'"'"'s thresholds: %s' "$skipped"
  printf '.\n\nPlan: the plan as shipped is filed as the decision source `%s`.\n' "$plansrc"
  printf '\nAccepted: "%s"\n' "$accepted"
  printf 'Accepted by: %s\n' "$by"
  [ -z "$unread" ] || printf 'Unread when accepted: %s. A build changed these, which only the owner decides; the gate was accepted on its proofs, under the owner'"'"'s standing order or the project'"'"'s setting, before the owner read them, so they are read now (git log on docs/).\n' "$unread"
  [ -z "$taken" ] || printf '\n%s\n' "$taken"
} > "$entryf"
sum=$(cksum < "$entryf" | awk '{print $1 "-" $2}')
write_entry "$slug" "$entryf" "$sum"

# The gate leaves the roadmap. In the files layout that is its own file; its line in the index
# stays, since the index is the one file every gate shares: readers pass over the line of a
# shipped gate, and ledger-migrate.sh --prune (run by the handoff) clears it.
if [ -n "$files" ]; then
  rm -f "$(sb_roadmap_file "$slug")"
  ! grep -qx "### $slug" "$roadmap" 2>/dev/null || remove_section "$roadmap" "###" "$slug"
else
  remove_section "$roadmap" "###" "$slug"
fi
# A red test is pinned only until its gate ships: from here on each is an ordinary test.
sh "$SB_SCRIPTS/red-pins.sh" release "$slug"
# The held changes are in the done entry now, where the owner reads them.
[ -z "$unread" ] || rm -f "$hold" "$hold.base"
# The recorded pass was this plan's; the next gate's proofs are its own.
rm -f "$(sb_proofs_record)"
# The red task is the red lane's, and its record is what just let the gate ship.
unticked=$(sb_unticked < "$plan" | grep -v 'serial-build:red' | sed 's/^/- [ ] /')
mkdir -p docs/decisions/sources
if { printf '# Source: the plan for %s, as shipped\n\nFiled %s by ship-gate.sh when the gate shipped. The plan as it stood, verbatim: its tasks, its demo brief, and the red lane'"'"'s record.\n\n---\n\n' "$slug" "$today"
     cat "$planv"; } > "docs/decisions/sources/$plansrc.md"; then
  planfiles=$(sb_plan_paths)
  printf '%s\n' "$planfiles" | while IFS= read -r f; do rm -f "$f"; done
  echo "ship-gate: $slug moved to $home; its plan is filed as the decision source $plansrc, and $plan is removed."
else
  echo "ship-gate: warning: $slug moved to $home, but its plan could not be filed as docs/decisions/sources/$plansrc.md, so $plan is left in place; file it there by hand, then remove it."
fi
if [ -n "$unticked" ]; then
  printf 'ship-gate: these tasks were not ticked; file each still-relevant one as a roadmap gate through /serial-build:intake:\n%s\n' "$unticked"
fi
if [ -n "$taken" ]; then
  echo "ship-gate: $(printf '%s\n' "$taken" | grep -c .) recommendation(s) were taken at this plan's approval under a standing order, not answered by the owner; each is a \"Taken:\" line in the done entry, and the owner overrules one through /serial-build:intake."
fi
if [ -n "$stage_owed" ]; then
  echo "ship-gate: $slug was the last gate of the stage $stage_owed, so the owner's demo of the whole stage is owed. It holds no gate; next-step.sh names it, and /serial-build:demo-brief stage $stage_owed writes its brief."
fi
if ! canon=$(sh "$SB_PLUGIN/scripts/check-canon.sh" "$SB_ROOT"); then
  printf '%s\n' "$canon"
  echo "ship-gate: warning: the gate shipped, but the canon check above fails; fix the docs it names (the ship itself is done and must not be repeated)."
fi
exit 0

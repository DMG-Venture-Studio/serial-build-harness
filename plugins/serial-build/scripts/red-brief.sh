#!/bin/sh
# Writes a red-breaker agent's whole brief to a file, generated from the project
# rather than typed, so the session running /serial-build:red briefs the agent
# with one line ("Read <file> and follow it") instead of retyping a pack of
# hundreds of kilobytes, and so the report form the agent is given is always the
# one red-file.sh reads. It also cuts the clone the agent works in
# (red-guard.sh clone, at the commit red-guard.sh snapshot recorded) and names
# its folder in the brief; --no-clone writes the brief alone, for a brief that
# is only read.
#
# The brief holds: the instruction that the agent did not build the gate; where
# it works (the clone's folder, outside the project); the gate's acceptance
# sentence, Proof, and roadmap section; what counts as a finding (the default
# rule: a wrong answer, lost or half-written data, a broken floor, a state the
# next run does not repair, a failing or hanging read someone depends on, and
# never how a failure is worded; then the project's threat model, the
# "threat_model" section copied in, which adds to or narrows it, or, with none
# declared, the setups any reviewer would call contrived; and, either way, a disguise only the
# project's own authors could write, unless the threat model names it); the attack order
# (the surface the demo and acceptance sentence depend on first, the plan's
# Supporting items after); the "Tried to break" minimum; the run's mode (full,
# delta, or partial) and lane; the test paths and single-file test command; the
# path of the context pack (red-pack.sh, written beside it); and the report
# form, copied from agents/red-breaker.md.
#
#   --out DIR        where to write brief[-<lane>].md and pack[-<lane>].md; an
#                    absolute folder outside the project, so nothing of the run
#                    is written into it
#   --lane NAME      one lane of red.lanes
#   --delta          the run after fixes: regressions only (the fix commits since
#                    the last Red commit and the findings they close are listed)
#   --partial TEXT   a run on finished slices while the builder waits on
#                    something outside the repository; TEXT names the slices
#   --short          the one run of a gate in the short lane (the plan says "Lane: short" and
#                    short-lane.sh still reads its diff as short): one breaker, briefed on the
#                    files the gate added and where they meet the code they plug into. The
#                    project's "short_lane.red_lane", if set, names the lane of red.lanes whose
#                    slice it takes. Refused for any other gate.
#   --quarantine DIR a voided run's salvaged tests for the agent to judge
#   --no-clone       cut no clone and name none
#
# Usage: red-brief.sh --out DIR [--lane NAME] [--delta | --partial TEXT | --short] [--quarantine DIR] [--no-clone]
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
refuse() { printf 'red-brief: %s\n' "$1" >&2; exit 1; }
usage='usage: red-brief.sh --out DIR [--lane NAME] [--delta | --partial TEXT | --short | --top-up] [--quarantine DIR] [--no-clone]'
out= lane= mode=full partial= quarantine= noclone=
while [ $# -gt 0 ]; do
  case "$1" in
    --out) out=${2:-}; shift ;;
    --lane) lane=${2:-}; shift ;;
    --delta) mode=delta ;;
    --short) mode=short ;;
    --top-up) mode=top-up ;;
    --partial) mode=partial; partial=${2:-}; [ -n "$partial" ] || refuse "--partial needs the finished slices, in words"; shift ;;
    --quarantine) quarantine=${2:-}; shift ;;
    --no-clone) noclone=1 ;;
    *) refuse "$usage" ;;
  esac
  shift
done
[ -n "$out" ] || refuse "$usage"
sb_load_config || refuse "no usable .claude/serial-build.json"
cd "$SB_ROOT" || exit 1
sb_outside_project "$out/brief.md" || refuse "--out must be an absolute folder outside the project, its repository, and .git: $out"
# The ledger, by lib.sh: the plan (its top block), and the view the whole plan is read from.
plan=$(sb_plan_file) planv=$(sb_plan_view)
[ -f "$plan" ] || refuse "no $plan, so no gate to brief"
gate=$(sb_active_gate)
[ "$(sb_count "$SB_CFG" red.test_paths)" -gt 0 ] || refuse "no red.test_paths in .claude/serial-build.json"
# The threat model, read before anything is written, so a broken one writes nothing.
tmv=$(sb_get "$SB_CFG" threat_model) || tmv=
tmt=
if [ -n "$tmv" ]; then
  tmt=$(sb_threat_model "$tmv") || refuse "$tmt; fix .claude/serial-build.json or that doc (check-config.sh says the same)"
fi
# A short-lane run: the gate must be in the short lane by its plan and, still, by its diff.
shortlist= shortfocus=
if [ "$mode" = short ]; then
  [ -z "$lane" ] || refuse "--short is one run by one breaker, so it takes no --lane; \"short_lane.red_lane\" in .claude/serial-build.json names the lane whose slice it takes"
  [ "$(sb_lane < "$plan")" = short ] || refuse "--short briefs the one run of a gate in the short lane, and $plan does not put $gate in it ($(sb_lane_words < "$plan")); brief it without --short"
  shortlist=$(sh "$SB_SCRIPTS/short-lane.sh" --diff 2>&1) || refuse "$gate is no longer in the short lane by its diff: $(printf '%s\n' "$shortlist" | sed -n 's/^why: //p;s/^short-lane: //p' | head -n 1). Run next-step.sh, which moves it to the full lane, and brief the full run"
  if rl=$(sb_get "$SB_CFG" short_lane.red_lane); then
    i=0 n=$(sb_count "$SB_CFG" red.lanes)
    while [ "$i" -lt "$n" ]; do
      [ "$(sb_get "$SB_CFG" "red.lanes.$i.name")" = "$rl" ] && shortfocus=$(sb_get "$SB_CFG" "red.lanes.$i.focus")
      i=$((i + 1))
    done
  fi
fi
lanekey= first=
if [ -n "$lane" ]; then
  i=0 n=$(sb_count "$SB_CFG" red.lanes)
  while [ "$i" -lt "$n" ]; do
    if [ "$(sb_get "$SB_CFG" "red.lanes.$i.name")" = "$lane" ]; then lanekey="red.lanes.$i"; [ "$i" -eq 0 ] && first=1; fi
    i=$((i + 1))
  done
  [ -n "$lanekey" ] || refuse "no lane named \"$lane\" under red.lanes in .claude/serial-build.json"
fi
# The clone is cut before anything is written, so a brief never names a folder that is not there.
work=
if [ -z "$noclone" ]; then
  [ -f "$(sb_state_dir)/red-snapshot" ] || refuse "no snapshot, so no commit to cut the agent's clone at; run red-guard.sh snapshot first (or pass --no-clone for a brief that is only read)"
  work=$(sh "$SB_SCRIPTS/red-guard.sh" clone "${lane:-run}" 2>&1) || refuse "${work#red-guard: }"
fi
mkdir -p "$out" || refuse "cannot make $out"
out=$(cd "$out" && pwd -P)
suffix=${lane:+-$lane}
brief="$out/brief$suffix.md" pack="$out/pack$suffix.md"
if [ -n "$lane" ]; then
  sh "$SB_SCRIPTS/red-pack.sh" "$lane" --out "$pack" >/dev/null || refuse "red-pack.sh could not write $pack"
else
  sh "$SB_SCRIPTS/red-pack.sh" --out "$pack" >/dev/null || refuse "red-pack.sh could not write $pack"
fi

top() { awk '/^## / { exit } { print }' "$plan"; }  # the plan's top block
# A bullet that wraps keeps its indented lines, so neither it nor the bullets
# after it are cut.
# Each attack is numbered, [T1] on, so the report names which listed attacks each attempt
# carried out and red-file.sh can see that none was left out.
tried=$(top | awk '/^Tried to break/ { on = 1; next } on && /^- / { n++; print "- [T" n "] " substr($0, 3); next } on && /^[ \t]+[^ \t]/ { print; next } on && NF { exit }')
ntried=$(printf '%s\n' "$tried" | grep -c '^- \[T')
# cover_rule: what the report must say of the listed attacks, said in every run that owes them.
cover_rule() {
  [ "$ntried" -gt 0 ] || return 0
  printf 'The plan lists %s attacks, numbered T1 to T%s. Your report must name each one it carried out: start the text of every finding and every attempt with the numbers of the listed attacks it is, as `[T4]`, or `[T4, T5]` only when that one attempt truly carried out each of them. Every listed attack%s needs at least one line naming it; a line may name none when it goes past the list. red-file.sh counts them, and refuses a report that leaves one out, while you are still here to add it.\n\n' "$ntried" "$ntried" "$1"
}
# The acceptance sentence, joined onto one line when it wraps (up to its blank line).
acceptance=$(top | awk '/^Acceptance: / { on = 1; s = substr($0, 13); next } on && (!NF || /^- / || /^Supporting/) { exit } on { sub(/^[ \t]+/, ""); s = s " " $0 } END { print s }')
# The Supporting block: every line from its own up to the first blank line (the
# task list follows it) or the first task, so a wrapped line or bullet stays
# whole; or nothing when it says none.
supporting=$(top | awk '/^Supporting/ { on = 1 } on && (!NF || /^- \[/) { exit } on && /^- / { list = 1 } on { b = b $0 "\n"; if (!list) h = h $0 "\n" } END { if (h !~ /(:|\|)[[:space:]]*none\.?[[:space:]]*\n$/) printf "%s", b }')
proof=$(top | awk '/^Proof/ { on = 1; next } on && /^(    |\t)/ { print; next } on && NF { exit }')
roadmapv=$(sb_roadmap_view)
section=$( [ -f "$roadmapv" ] && awk -v h="### $gate" '$0 == h { on = 1; next } on && (/^(#|##|###) / || /^Later:/) { exit } on' "$roadmapv")
paths=$(k=0; m=$(sb_count "$SB_CFG" red.test_paths); while [ "$k" -lt "$m" ]; do printf '`%s` ' "$(sb_get "$SB_CFG" "red.test_paths.$k")"; k=$((k + 1)); done)
tc=$(sb_get "$SB_CFG" red.test_command) || tc=
cc=$(sb_get "$SB_CFG" red.check_command) || cc=
form=$(awk '/^## Output/ { on = 1; next } on && /^```/ { fence = !fence } on && !fence && /^## / { exit } on' "$SB_PLUGIN/agents/red-breaker.md")

{
  printf '# Red brief: %s%s, %s run\n\n' "$gate" "${lane:+, lane $lane}" "$mode"
  printf 'Generated by red-brief.sh at %s. Follow it as written.\n\n' "$(git rev-parse --short HEAD)"
  echo "You did not build this gate. Trust no claim that it works, including anything in the code's comments or the plan's ticks. Your only outputs are failing tests under the test paths below, or \"nothing found\" with every attempt listed. You never write the fix."
  echo
  if [ -n "$work" ]; then
    echo "## Where you work"
    echo
    printf 'Your workspace is `%s`: the project'"'"'s folder in a clone of the repository, cut for you at commit %s, outside the project, with a .git of its own. Nothing you do there reaches the project.\n\n' "$work" "$(git -C "$work" rev-parse --short HEAD 2>/dev/null)"
    printf -- '- Start every Bash command with `cd "%s" &&`: your shell starts somewhere else each time.\n' "$work"
    printf -- '- Give Write and Edit the absolute path under that folder. Never write into the project itself (`%s`): only what is in your clone comes back, and only the tests.\n' "$SB_ROOT"
    echo "- Paths in your report (Test:, Reproduce:, Files written) are relative to that folder, as if it were the project root: each Reproduce command is run again from the project root itself."
    echo
  fi
  echo "## The gate"
  echo
  printf 'Acceptance: %s\n\n' "${acceptance:-(the plan states none)}"
  if [ -n "$section" ]; then printf 'From the roadmap:\n\n%s\n\n' "$section"; fi
  if [ -n "$proof" ]; then printf 'Proof (the commands that must pass for it to ship):\n\n%s\n\n' "$proof"; fi
  echo "## What counts as a finding"
  echo
  echo "A red finding counts only when the product gives or serves a wrong answer, loses or half-writes data, breaks one of the project's floors (the rules its CLAUDE.md says are never broken), leaves work in a state the next run does not repair (a job, a lock, a release left half-done), or makes something a user depends on fail or hang."
  echo
  echo "How a failure is worded for whoever operates the product, a traceback where a one-line refusal was meant included, is never a finding: write no test for it, and list it under \"## For intake, not findings\"."
  echo
  if [ -n "$tmt" ]; then
    printf 'The project'"'"'s threat model adds to that rule or narrows it: a failure counts only if it can happen in a setup this project'"'"'s checks defend against. Its threat model, `%s`, says which, copied here:\n\n%s\n\n' "$tmv" "$tmt"
    echo "A failure that needs a setup the threat model excludes, or one it does not name that you would yourself call contrived, is not a finding: write no test for it, and list it under \"## For intake, not findings\" with the setup it needs. It is never filed as a red finding."
  else
    echo "This project declares no threat model. A failure that needs a setup you would yourself call contrived (non-default git config, hand-built git objects, a filesystem nobody here uses, an interpreter build missing standard modules, a commit that skipped the hooks) is not a finding: write no test for it, and list it under \"## For intake, not findings\" with the setup it needs. It is never filed as a red finding."
  fi
  echo
  echo "Deception by the project's own authors is not a finding$([ -z "$tmt" ] || echo ", unless the threat model above names it in scope"): a failure that needs someone writing the project's own source, config or text to disguise something on purpose (a lookalike letter from another script, an invisible or control character chosen to slip past a check). Write no test for it, and list it under \"## For intake, not findings\" naming the disguise it needs. Input the product is given from outside (a user's, a source it reads, an upload) is not this case: a lookalike there counts as any other wrong answer does."
  echo
  echo "## Attack order"
  echo
  echo "1. The acceptance sentence's surface first: everything the demo and the acceptance sentence depend on, taken literally. Look for a case where the sentence is false while every check passes."
  if [ -n "$supporting" ]; then
    echo "2. Then the supporting items the plan builds alongside, which neither the demo nor the acceptance sentence needs. They are secondary: attack them only after the surface above."
    echo
    printf '%s\n' "$supporting"
  fi
  echo
  case "$mode" in
    full)
      echo "## Your minimum"
      echo
      echo "Attempt at least every attack on this list, then go past it: neighbours of each, boundaries, order and repetition, the environment."
      echo
      printf '%s\n\n' "${tried:-- (the plan lists none)}"
      cover_rule "" ;;
    top-up)
      left=$(sh "$SB_SCRIPTS/red-status.sh" --uncovered "$SB_ROOT" 2>/dev/null)
      [ -n "$left" ] || refuse "every attack on the plan's Tried to break list is covered by the record already: a top-up run has nothing to attempt"
      echo "## A top-up run: the listed attacks no run has attempted"
      echo
      echo "An earlier run attacked this gate in full and found nothing more to file, but left these attacks of the plan's list without an attempt. Attempt each of them, and only them; follow a bug wherever one of them leads. Name each in your report by its number, as below: red-file.sh refuses a report that leaves one out."
      echo
      printf '%s\n' "$left" | awk -F '\t' '{ printf "- [T%s] %s\n", $1, $2 }'
      echo ;;
    short)
      echo "## A short-lane run: what the gate added"
      echo
      echo "This gate is in the short lane: a script (short-lane.sh) read the files it touches and found only additions along lines the project has already drawn. It gets this one red run and no demo, so your run and the Proof commands above are all that stands between it and shipping."
      echo
      echo "The files it added or changed, each with the kind of addition the project allows it as:"
      echo
      printf '%s\n' "$shortlist" | awk -F '\t' '$1 == "short" { printf "- `%s` (%s%s)\n", $4, $2, ($3 == "A" ? ", new" : ", changed") }'
      echo
      echo "Attack those files and where they meet the code they plug into: what reads the declaration, what loads the adapter, what the new tables do to a database that already holds data, what the gate's own tests do not cover. Do not hunt in code the gate did not touch; a failure there that this gate neither causes nor reaches goes under \"## For intake, not findings\"."
      [ -z "$shortfocus" ] || printf '\nYour slice of the product, as the project words it: %s.\n' "$shortfocus"
      echo
      echo "Attempt at least every attack on this list:"
      echo
      printf '%s\n\n' "${tried:-- (the plan lists none)}"
      cover_rule "" ;;
    partial)
      echo "## A partial run"
      echo
      printf 'The builder is waiting on something outside the repository, and these slices are finished: %s.\n\n' "$partial"
      echo "Attack only those slices. Of the list below, attempt every attack that falls in them, and list the ones that do not as \"not yet built\" under Attempts that found nothing. The run before handoff covers everything changed after this one."
      echo
      printf '%s\n\n' "${tried:-- (the plan lists none)}"
      cover_rule ", the ones not yet built included (as \"[T6] not yet built\")," ;;
    delta)
      redc=$(git log -1 --format=%H --grep='^Red: ' -- $(sb_plan_paths) 2>/dev/null)
      lastrun=$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$planv" | awk -F '\t' '$1 == "RUN" { n = $2 } END { print n + 0 }')
      # A clean run the project moved under (red.thresholds.clean_run_ends): only what moved is new.
      cleanmoved=
      if sb_red_threshold clean_run_ends && awk '/^Red run:/ { last = $0 } END { exit !(last ~ / 0 findings\./ && last ~ / Partial run\./ && last ~ / Code moved while it ran/) }' "$planv"; then cleanmoved=1; fi
      if [ -n "$cleanmoved" ]; then
        echo "## A delta run: what moved since a clean run"
        echo
        echo "The last run attacked this gate and found nothing, but the project moved while it ran, so it is a verdict on the commit it was cut from. Attack what changed since that commit, listed below, and what those changes reach: neighbours, boundaries, order and repetition. Do not hunt again in code that has not changed since; the last run covered it."
        echo
        if [ -n "$tried" ]; then
          echo "Name in your report each attack of this list that the changes touch:"
          echo
          printf '%s\n\n' "$tried"
        fi
      elif awk '/^Red run:/ { last = $0 } END { exit !(last ~ / Partial run\./) }' "$planv"; then
        echo "## The run before handoff, after a partial run"
        echo
        echo "The last run was a partial run, on the slices finished then. Everything built or changed since is yours to attack in full, as a first run would: neighbours, boundaries, order and repetition, the environment. Also attack what the fixes of the partial run's findings made newly possible. Attempt every attack on this list that the partial run marked not yet built, and go past it."
        echo
        printf '%s\n\n' "${tried:-- (the plan lists none)}"
        cover_rule ""
      else
        echo "## A delta run: regressions only"
        echo
        echo "The builder fixed the findings below. Attack what the fixes made newly possible, and cases of each fixed kind that the fix's enumerating test misses. Do not hunt fresh neighbours in code the fixes did not touch."
        echo
      fi
      echo "How a failure is worded goes under \"## For intake, not findings\", never under Findings."
      echo
      # A run the project moved under names the commit it attacked; what differs from it is still unattacked.
      cutc=$(awk '/^Red run:/ { last = $0 } END { if (last ~ / Code moved while it ran/ && match(last, /Cut from `[0-9a-f]+`/)) print substr(last, RSTART + 10, RLENGTH - 11) }' "$planv")
      if [ -n "$cutc" ] && git cat-file -e "$cutc^{commit}" 2>/dev/null; then
        # Only what the gate's own changes moved: another gate's files a catch-up merge brought in
        # were attacked in that gate's lane (lib.sh, sb_own_tracked).
        unatt=$(sb_own_tracked "$cutc" | grep -v '^docs/' | head -n 60)
        if [ -n "$unatt" ]; then
          printf 'The gate moved while the last run was out: it attacked commit %s. The gate'"'"'s own changes since then moved these tracked files, and no run has attacked them as they are; they are yours, in full:\n\n%s\n\n' "$cutc" "$(printf '%s\n' "$unatt" | sed 's/^/- /')"
        fi
      fi
      # The gate's own commits only (first parent): a catch-up merge's other gates' commits are not fixes.
      if [ -n "$redc" ] && [ -n "$(git log --first-parent --format=%h "$redc..HEAD" -- . | head -n 1)" ]; then
        printf 'The gate'"'"'s own commits since the last Red commit (%s):\n\n' "$(git rev-parse --short "$redc")"
        git log --first-parent --format='- %h %s' "$redc..HEAD" -- . | head -n 40
        echo
      fi
      found=$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$planv" | awk -F '\t' -v r="$lastrun" '$1 == "FIND" && $2 == r { print $6 }')
      if [ -n "$found" ]; then
        echo "The last run's findings, which those commits fix:"
        echo
        printf '%s\n\n' "$found"
      fi ;;
  esac
  if [ -n "$lanekey" ]; then
    echo "## Your lane"
    echo
    printf 'You are lane %s of several. Your slice: %s.\n' "$lane" "$(sb_get "$SB_CFG" "$lanekey.focus" || echo "(no focus given)")"
    echo "Go past the list in your slice, and follow a bug anywhere it leads."
    printf 'Name every test file red_%s_<what>, so no other lane writes the same file.\n' "$lane"
    if [ -n "$first" ]; then echo "Every subprocess and timing attack is yours."; else echo "Subprocess and timing attacks belong to the first lane; leave them."; fi
    echo
  fi
  if [ -n "$quarantine" ]; then
    echo "## A voided run's tests"
    echo
    printf 'A voided run left its tests in %s. Judge each: write the ones that still reproduce into your own workspace as your own findings, drop the rest, then go past them.\n\n' "$quarantine"
  fi
  echo "## Tests"
  echo
  printf 'Write tests only under %s%s, with the Write tool.\n' "$paths" "${work:+ of your workspace}"
  if [ -n "$tc" ]; then printf 'Run one test file with: `%s`\n' "$tc"; else echo "Run tests with the commands in CLAUDE.md, one file at a time."; fi
  if [ -n "$cc" ]; then printf 'Before you report, run the project'"'"'s static checks on each test file you wrote, and fix what they report without changing what the test asserts: `%s`. A test that fails them is refused at filing.\n' "$cc"; fi
  echo
  echo "## Context"
  echo
  printf 'Read %s first: the files the gate itself changed since its plan (not what a merge of another branch brought in), that changed source in full, and the test fixtures you can reuse. Those files are your target; you may still read anything, and follow a bug wherever it leads.\n\n' "$pack"
  echo "## Report"
  echo
  echo "Return exactly the form below; red-file.sh reads it mechanically, and refuses a report it cannot read."
  printf '%s\n' "$form"
} > "$brief"
# The run's brief numbered the listed attacks: red-file.sh then holds the report to them.
[ "$ntried" -eq 0 ] || [ -n "$noclone" ] || : > "$(sb_state_dir)/red-numbered"
printf 'red-brief: wrote %s and %s.\n' "$brief" "$pack"
[ -z "$work" ] || printf 'red-brief: the agent works in %s, a clone cut at %s; launch it with no worktree isolation.\n' "$work" "$(git -C "$work" rev-parse --short HEAD 2>/dev/null)"
printf 'Brief the agent with one line: Read %s and follow it.\n' "$brief"

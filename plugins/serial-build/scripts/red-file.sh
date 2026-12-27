#!/bin/sh
# The red lane's mechanical steps after the red-breaker agents return, in one call,
# so the session running /serial-build:red spends its turns on judgement, not on
# bookkeeping. It stops at the first step that fails:
#
#   1. Reads every response. A line in a Findings section that names a red
#      finding but is not in the agent's output form stops everything, with
#      nothing done: a finding it could not read must not vanish. Items under
#      "## For intake, not findings" (how a failure is worded, a setup outside
#      the threat model, anything outside the gate) are read apart: they are
#      listed for /serial-build:intake and never filed as findings.
#   2. red-guard.sh verify: where the project stands against the commit the run
#      was cut from. Nothing here voids the run. Tracked files of the project,
#      outside docs/ and the test paths, that the gate's own changes moved since
#      that commit (its first-parent commits and uncommitted edits; never what a
#      catch-up merge brought in from other gates) are code the run did not attack: the run line names them, and a first run is then
#      filed as a partial run, so by the rule partial runs already follow it
#      meets the plan's list only together with the run after it, which is
#      briefed to attack everything changed since. A delta run stays a delta
#      run, so the count that stops a third fix round still sees it.
#   3. red-import.sh --remove, on every clone cut for this run: only tests come
#      home, two lanes did not write the same test file, and the clones are
#      deleted. A tracked file an agent changed outside the test paths stays in
#      its clone and is listed.
#   4. Refuses, recording nothing, when a finding's test is not in the project,
#      or, with red.check_command set, when a finding's test file fails it (the
#      project's lint and type checks on one file), so no test is pinned that the
#      pre-push checks would refuse.
#   5. Re-runs each finding's Reproduce command from the project root, renaming a
#      finding whose slug is taken. One whose command passes now is recorded as an
#      attempt that found nothing, saying why. A command that changes any tracked
#      file outside the test paths stops it, recording nothing.
#   6. Files the responses verbatim as one decision source,
#      docs/decisions/sources/red-<gate>-<date>[-n].md, one section per lane.
#   7. Appends the Red run to docs/plan.md's "## Red" section: the run line (with
#      the lanes --skipped, the commit it was cut from, and --cost, if given),
#      each finding with its test's git blob hash (the pin: the test may not
#      change until the gate ships), and the fruitless attempts. Runs voided
#      since the last filing are recorded above it as "Voided red run:" lines,
#      so the done entry states the true cost. A run with findings says "Elsewhere
#      due.": ship-gate.sh then asks, for each kind fixed, for the line that says
#      where else in the repository it was looked for (lib.sh, sb_elsewhere_missing).
#
# Only two lanes writing the same test file, or an on-edit rule that changes
# other files during the import, void a run now (3): that records nothing in the
# project, remembers the void for the next filing, and prints the command that
# salvages the agents' tests. After a refusal in 4 or 5, run it again once fixed.
# Nothing is committed: judge the drafted section against the raw output (a
# finding counts only if it fails for the reason the agent gave), check it with
# red-status.sh --record, then commit.
#
# Usage: red-file.sh --output FILE [--output FILE]... [--skipped "<lane>: <why>"]... [--cost "<text>"] [--delta | --partial | --short]
#   --short     the one run of a gate in the short lane (briefed with red-brief.sh --short),
#               so the run line says "Short run."; refused for a plan that is not in it
#   --output    a file holding one red-breaker agent's response, verbatim; one per lane
#               that ran, which may be fewer than red.lanes names
#   --skipped   a lane of red.lanes this run did not brief, and why; the run line
#               names it and the filed source says why, so a skip is never silent
#   --cost      what the run cost, as the harness reported it ("26 min, 1.4M tokens")
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
refuse() { printf 'red-file: %s\n' "$1" >&2; exit 1; }
outputs= cost= runkind= skipped= leave=
usage='usage: red-file.sh --output FILE [--output FILE]... [--skipped "<lane>: <why>"]... [--cost "<text>"] [--delta | --partial | --short | --top-up] [--leave-uncovered]'
while [ $# -gt 0 ]; do
  case "$1" in
    --delta) runkind=" Delta run." ;;
    --partial) runkind=" Partial run." ;;
    --short) runkind=" Short run." ;;
    --top-up) runkind=" Top-up run." ;;
    --leave-uncovered) leave=1 ;;
    --output) [ -f "${2:-}" ] || refuse "--output needs a file holding the agent's response"; outputs="$outputs$2
"; shift ;;
    --worktree) refuse "--worktree is gone: the agents work in clones red-guard.sh cut, and every clone of this run is imported without being named. $usage" ;;
    --skipped) case "${2:-}" in *:*[![:space:]]*) ;; *) refuse "--skipped needs \"<lane>: <why>\", the lane and why this run did not brief it" ;; esac
      skipped="$skipped$2
"; shift ;;
    --cost) cost=${2:-}; shift ;;
    *) refuse "$usage" ;;
  esac
  shift
done
[ -n "$outputs" ] || refuse "$usage"
sb_load_config || refuse "no usable .claude/serial-build.json"
cd "$SB_ROOT" || exit 1
# The ledger, by lib.sh: the plan (its top block), where its red record is written, and the view
# the whole plan is read from.
plan=$(sb_plan_file) plan_red=$(sb_red_file) planv=$(sb_plan_view)
[ -f "$plan" ] || refuse "no $plan, so no gate to record a red run for"
gate=$(sb_active_gate)
if [ "$runkind" = " Short run." ] && [ "$(sb_lane < "$plan")" != short ]; then
  refuse "--short files the one run of a gate in the short lane, and $plan does not put $gate in it ($(sb_lane_words < "$plan")); file the run without --short"
fi
today=$(sb_today)
state=$(sb_state_dir)
voids="$state/red-voids"
[ -f "$state/red-snapshot" ] || refuse "no red run is out (no snapshot): run red-guard.sh snapshot, brief the agents with red-brief.sh, and file their responses when they return"
wts=$(sh "$SB_SCRIPTS/red-guard.sh" clones 2>/dev/null)
TAB=$(printf '\t')

# A skipped lane must be one the config names, or the record would claim a skip
# of a lane that does not exist.
skipnames=
while IFS= read -r sk; do
  [ -n "$sk" ] || continue
  sn=$(printf '%s' "${sk%%:*}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  found= i=0 n=$(sb_count "$SB_CFG" red.lanes)
  while [ "$i" -lt "$n" ]; do
    [ "$(sb_get "$SB_CFG" "red.lanes.$i.name")" = "$sn" ] && found=1
    i=$((i + 1))
  done
  [ -n "$found" ] || refuse "--skipped names no lane called \"$sn\" under red.lanes in .claude/serial-build.json; nothing was done"
  skipnames="$skipnames${skipnames:+, }$sn"
done <<EOF
$skipped
EOF

void() { # void REASON
  _why=$(printf '%s\n' "$1" | awk 'NR == 1 { f = $0 } NR == 2 { print; done = 1; exit } END { if (!done) print f }' | sed 's/^red-[a-z]*: //; s/\.$//')
  printf 'Voided red run: %s, %s. Why: %s.\n' "$today" "${cost:-cost not given}" "$_why" >> "$voids"
  printf '%s\n' "$1" >&2
  if [ -n "$wts" ]; then
    printf 'red-file: the run is void and nothing was recorded. Salvage its tests for the next run with:\n  sh "%s/scripts/red-import.sh"' "$SB_PLUGIN" >&2
    printf '%s' "$wts" | while IFS= read -r w; do printf ' "%s"' "$w" >&2; done
    printf ' --quarantine "$(mktemp -d)" --remove\nThen drop the run: sh "%s/scripts/red-guard.sh" abort\n' "$SB_PLUGIN" >&2
  else
    printf 'red-file: the run is void and nothing was recorded. Drop it before the next: sh "%s/scripts/red-guard.sh" abort\n' "$SB_PLUGIN" >&2
  fi
  exit 1
}

# Read the responses first, so a response the script cannot read whole stops
# everything before anything is checked, moved, or recorded. Rows:
# F<TAB>slug<TAB>what<TAB>test<TAB>command<TAB>kind, A<TAB>attempt,
# I<TAB>an item for intake, U<TAB>a line that looks like a finding but is not one.
# Which section a line is in is decided by its heading, intake before attempts
# before findings: "## For intake, not findings" is the intake section, and a
# bullet there is never filed as a finding, whatever it is called.
all=$(mktemp "${TMPDIR:-/tmp}/sb-file-all.XXXXXX") || exit 1
while IFS= read -r o; do [ -n "$o" ] && cat "$o" && printf '\n## End\n'; done > "$all" <<EOF
$outputs
EOF
rows=$(LC_ALL=C awk '
  function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
  function flush(   slug, what, test, cmd, k) {
    if (cur == "") return
    if (kind == "F") {
      slug = cur; sub(/^([-*]|[0-9]+[.)]) +/, "", slug); sub(/:.*/, "", slug); slug = tolower(slug); gsub(/[_.]/, "-", slug)
      what = cur; sub(/^([-*]|[0-9]+[.)]) +[Rr][Ee][Dd]-[A-Za-z0-9_.-]*:[ ]*/, "", what); sub(/(^|[ .])(Kind|Test|Reproduce|Seen): .*/, "", what); sub(/[ .]*$/, "", what)
      k = "-"; if (match(cur, /(^|[ .])Kind: /)) { k = substr(cur, RSTART + RLENGTH); sub(/(^|[ .])(Test|Reproduce|Seen): .*/, "", k); gsub(/`/, "", k); sub(/[ .]*$/, "", k) }
      test = "-"; if (match(cur, /(^|[ .])Test: `?[^ `]+/)) { test = substr(cur, RSTART, RLENGTH); sub(/^.*Test: /, "", test); gsub(/`/, "", test); sub(/[.,;]$/, "", test) }
      cmd = "-"; if (match(cur, /Reproduce: `[^`]*`/)) cmd = substr(cur, RSTART + 12, RLENGTH - 13)
      printf "F\t%s\t%s\t%s\t%s\t%s\n", slug, what, test, cmd, k
    } else { a = cur; sub(/^([-*]|[0-9]+[.)]) +/, "", a); printf "%s\t%s\n", kind, a }
    cur = ""
  }
  # A heading is read for intake first, so "For intake, not findings" is never a Findings section.
  /^#+ / { flush(); sec = tolower($0); ks = (sec ~ /intake/ ? "I" : (sec ~ /attempt/ ? "A" : (sec ~ /finding/ ? "F" : ""))); if (ks != "A" && ks != "I" && $0 ~ /[Rr][Ee][Dd]-[A-Za-z0-9_.-]+:/) printf "U\t%s\n", trim($0); next }
  cur != "" && /^[ \t]+[^ \t]/ { cur = cur " " trim($0); next }
  { flush() }
  ks == "F" && /^([-*]|[0-9]+[.)]) +[Rr][Ee][Dd]-[A-Za-z0-9_.-]+:/ { kind = "F"; cur = trim($0); next }
  ks == "F" && /[Rr][Ee][Dd]-[A-Za-z0-9]/ { printf "U\t%s\n", trim($0); next }
  ks == "A" && /^([-*]|[0-9]+[.)]) / && !/^- none\.?$/ { kind = "A"; cur = trim($0); next }
  ks == "I" && /^([-*]|[0-9]+[.)]) / && !/^- none\.?$/ { kind = "I"; cur = trim($0); next }
  ks != "A" && ks != "I" && /Reproduce: `/ { printf "U\t%s\n", trim($0); next }
  END { flush() }' "$all")
rm -f "$all"
unread=$(printf '%s\n' "$rows" | awk -F '\t' '$1 == "U" { print "  " $2 }')
if [ -n "$unread" ]; then
  printf 'red-file: these lines look like findings (a heading or line naming red-<slug>, or a Reproduce: command) but are not in the form "- red-<slug>: <what>. Kind: <class>. Test: <path>. Reproduce: `<command>`." directly under "## Findings", so nothing was done (the run is still out, its clones kept):\n%s\nAsk the agent to restate its findings in the form agents/red-breaker.md gives, save that response, and run red-file.sh again with it.\n' "$unread" >&2
  exit 1
fi

# Every attack of the plan's "Tried to break" list that this run owes must be named ([T3]) by one
# of its findings or attempts, checked before anything is recorded, while the agent is still there
# to add what it left out (when red-brief.sh numbered the list for this run). A top-up run owes the attacks no run has covered; a delta run owes
# none, unless it follows a partial run, when it owes the list as a first run does (only what that
# run left unnamed, when it found nothing and the project's red.thresholds.clean_run_ends is on).
owed=
ntried=$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$(sb_plan_view)" | awk -F '\t' '$1 == "TRIED" { print $2 + 0 }')
if [ "${ntried:-0}" -gt 0 ] && [ -z "$leave" ] && [ -f "$(sb_state_dir)/red-numbered" ]; then
  case "$runkind" in
    " Top-up run.") owed=$(sh "$SB_SCRIPTS/red-status.sh" --uncovered "$SB_ROOT" 2>/dev/null | cut -f 1) ;;
    " Delta run.")
      if awk '/^Red run:/ { last = $0 } END { exit !(last ~ / Partial run\./) }' "$(sb_plan_view)"; then
        owed=$(seq 1 "$ntried")
        # After a clean run the project moved under (red.thresholds.clean_run_ends), the delta run
        # attacks only what moved: it owes just the attacks that run did not name.
        _rec=$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$(sb_plan_view)")
        _last=$(printf '%s\n' "$_rec" | awk -F '\t' '$1 == "RUN" { l = $0 } END { print l }')
        if sb_red_threshold clean_run_ends && [ "$(printf '%s\n' "$_last" | cut -f 8)" = 0 ]; then
          case "$(printf '%s\n' "$_last" | cut -f 9)" in
            *" Code moved while it ran"*)
              _cov=$(printf '%s\n' "$_rec" | awk -F '\t' -v r="$(printf '%s\n' "$_last" | cut -f 2)" '$1 == "COVER" && $2 == r { print $3 }' | tr ' ' '\n')
              owed=$(seq 1 "$ntried" | while IFS= read -r t; do printf '%s\n' "$_cov" | grep -qx "$t" || printf '%s\n' "$t"; done) ;;
          esac
        fi
      fi ;;
    *) owed=$(seq 1 "$ntried") ;;
  esac
fi
if [ -n "$owed" ]; then
  named=$(printf '%s\n' "$rows" | awk -F '\t' '$1 == "F" || $1 == "A"' | LC_ALL=C awk '
    { s = $0; while (match(s, /\[ *T[0-9]+( *[,;&] *(and +)?T?[0-9]+)* *\]/)) { t = substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, RSTART + RLENGTH); gsub(/[^0-9]+/, " ", t); n = split(t, w, " "); for (i = 1; i <= n; i++) if (w[i] != "") print w[i] + 0 } }' | sort -un)
  missing=$(printf '%s\n' "$owed" | while IFS= read -r t; do [ -n "$t" ] || continue; printf '%s\n' "$named" | grep -qx "$t" || printf 'T%s\n' "$t"; done)
  if [ -n "$missing" ]; then
    _items=$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$(sb_plan_view)" | awk -F '\t' '$1 == "TITEM"')
    printf 'red-file: the report names no finding or attempt for %s of the %s attacks this run owes on the plan'"'"'s Tried to break list; nothing was recorded:\n%s\nAsk the agent, which is still there, to attempt each and add one line per attack under "## Attempts that found nothing" (or a finding), starting with its number, as "- [T4] <what you ran>, <what happened>". Then run red-file.sh again. Only if the agent cannot be reached, file it as it is with --leave-uncovered; the next run is then a top-up of what is left.\n' \
      "$(printf '%s\n' "$missing" | grep -c .)" "$(printf '%s\n' "$owed" | grep -c .)" \
      "$(printf '%s\n' "$missing" | while IFS= read -r t; do printf '%s\n' "$_items" | awk -F '\t' -v n="${t#T}" '$2 == n { printf "  [T%s] %s\n", $2, $3 }'; done)" >&2
    exit 1
  fi
fi

# 2: where the project stands against the commit the run attacked. Never a void.
v=$(sh "$SB_SCRIPTS/red-guard.sh" verify 2>&1) || refuse "${v#red-guard: }"
cut=$(head -n 1 "$state/red-snapshot")
moved=$(printf '%s\n' "$v" | sed -n '/^moved:$/,$p' | sed '1d; /^$/d')
# 3: only tests come home.
im=
if [ -n "$wts" ]; then
  set --
  while IFS= read -r w; do [ -n "$w" ] && set -- "$@" "$w"; done <<EOF
$wts
EOF
  im=$(sh "$SB_SCRIPTS/red-import.sh" "$@" --remove 2>&1); imcode=$?
  case $imcode in
    0) printf '%s\n' "$im" ;;
    3) printf '%s\nred-file: nothing was recorded; the run is still out. Run red-file.sh again once that is settled.\n' "$im" >&2; exit 1 ;;
    *) void "$im" ;;
  esac
fi

# Tests came back but the report names no finding: a report the script could
# not read is never filed as a clean run.
imported=$(printf '%s\n' "$im" | sed -n '/^imported:$/,$p' | sed '1d; /^red-import:/d; /^$/d')
# A test named only by an item outside Findings (under For intake, or under
# Attempts) would be left behind, failing and unrecorded.
stray=$(printf '%s\n' "$imported" | while IFS= read -r t; do
  [ -n "$t" ] || continue
  printf '%s\n' "$rows" | awk -F '\t' -v t="$t" '$1 == "F" && ($4 == t || index($4, t "::") == 1) { f = 1 } END { exit !f }' && continue
  printf '%s\n' "$rows" | awk -F '\t' -v t="$t" '($1 == "I" || $1 == "A") && index($2, t) { f = 1 } END { exit !f }' && printf '  %s\n' "$t"
done)
if [ -n "$stray" ]; then
  printf 'red-file: these imported tests are named by an item under For intake or Attempts, not by a finding, so they would be left failing and unrecorded; nothing was recorded:\n%s\nA failing test is a finding: ask the agent to restate it under "## Findings", or to remove the test. Then run red-file.sh again.\n' "$stray" >&2
  exit 1
fi
if [ -n "$imported" ] && ! printf '%s\n' "$rows" | grep -q '^F'; then
  printf 'red-file: the agents brought back these test files, but their reports hold no finding in the form "- red-<slug>: ..." under "## Findings", so nothing was recorded:\n%s\nThe tests are in the project, uncommitted. Ask the agent to restate its findings in the form agents/red-breaker.md gives, save that response, and run red-file.sh again with it.\n' "$(printf '%s\n' "$imported" | sed 's/^/  /')" >&2
  exit 1
fi

# Every finding with a command must have its test here now; a missing one is a
# mistake in filing, never a fruitless attempt.
missing=$(printf '%s\n' "$rows" | awk -F '\t' '$1 == "F" && $5 != "-" { print $4 }' | while IFS= read -r t; do
  t=${t%%::*}; [ "$t" != - ] && [ -f "$t" ] || printf '  %s\n' "$t"
done)
if [ -n "$missing" ]; then
  printf 'red-file: these findings'"'"' tests are not in the project, so nothing was recorded:\n%s\nIf the agent wrote the test outside its clone or named a wrong path, ask it to restate, and put the test where the finding says. Then run red-file.sh again.\n' "$missing" >&2
  exit 1
fi

# 4b: the project's static checks on each finding's test file (red.check_command, {file} for the
# file), before anything is pinned: a test pinned with a lint or type error is refused by the
# pre-push checks and costs a whole re-pin round, while here it is still free to change.
cc=$(sb_get "$SB_CFG" red.check_command 2>/dev/null) || cc=
if [ -n "$cc" ]; then
  ccout=$(mktemp "${TMPDIR:-/tmp}/sb-check.XXXXXX") || exit 1
  bad=$(printf '%s\n' "$rows" | awk -F '\t' '$1 == "F" && $5 != "-" { t = $4; sub(/::.*/, "", t); print t }' | LC_ALL=C sort -u | while IFS= read -r t; do
    [ -n "$t" ] || continue
    c=$(printf '%s\n' "$cc" | awk -v f="$t" '{ while ((i = index($0, "{file}")) > 0) $0 = substr($0, 1, i - 1) f substr($0, i + 6); print }')
    (sh -c "$c") > "$ccout" 2>&1 && continue
    printf '  %s (`%s`):\n%s\n' "$t" "$c" "$(tail -n 15 "$ccout" | sed 's/^/      /')"
  done)
  rm -f "$ccout"
  if [ -n "$bad" ]; then
    printf 'red-file: these findings'"'"' tests fail the project'"'"'s static checks (red.check_command), so nothing was recorded and nothing pinned:\n%s\nThe tests are in the project, uncommitted. Fix what the check reports (an annotation, an import, the formatting) without changing what each test asserts or how it fails, then run red-file.sh again.\n' "$bad" >&2
    exit 1
  fi
fi

# 5: re-run each finding, watching that no command changes a tracked file that is not a test.
taken=$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$planv" | awk -F '\t' '$1 == "FIND" { print $3 }')
out=$(mktemp "${TMPDIR:-/tmp}/sb-file.XXXXXX") || exit 1
trap 'rm -f "$out" "$out.find" "$out.att" "$plan_red.sb-add" "$plan_red.sb-tmp"' EXIT
: > "$out.find"; : > "$out.att"
nontest() { # each tracked file changed outside the test paths, with its checksum
  _all=$(sb_tracked_changes)
  _t=$(printf '%s\n' "$_all" | sb_filter "$SB_CFG" red.test_paths)
  printf '%s\n' "$_all" | while IFS= read -r f; do
    [ -n "$f" ] || continue
    printf '%s\n' "$_t" | grep -qxF -- "$f" && continue
    printf '%s %s\n' "$f" "$(sb_sum "$f")"
  done
}
before=$(nontest)
printf '%s\n' "$rows" | awk -F '\t' '$1 == "A" { print "- " $2 }' >> "$out.att"
printf '%s\n' "$rows" | awk -F '\t' '$1 == "F"' | while IFS="$TAB" read -r _ slug what test cmd kind; do
  base=$slug k=1
  while printf '%s\n' "$taken" | grep -qx "$slug"; do k=$((k + 1)); slug="$base-$k"; done
  taken="$taken
$slug"
  path=${test%%::*}
  if [ "$cmd" = - ]; then
    printf -- '- %s: reported with no Reproduce command, so it is not a finding (%s)\n' "$what" "$base" >> "$out.att"
  elif (sh -c "$cmd") > "$out" 2>&1; then
    printf -- '- %s: re-run by red-file.sh, `%s` passed, so it is not a finding (%s)\n' "$what" "$cmd" "$base" >> "$out.att"
  else
    if [ "$kind" != - ] && [ -n "$kind" ]; then
      printf -- '- %s: %s. Kind: `%s`. Test: `%s@%s`. Reproduce: `%s`.\n' "$slug" "$what" "$kind" "$path" "$(git hash-object "$path")" "$cmd" >> "$out.find"
    else
      printf -- '- %s: %s. Test: `%s@%s`. Reproduce: `%s`.\n' "$slug" "$what" "$path" "$(git hash-object "$path")" "$cmd" >> "$out.find"
    fi
  fi
done
after=$(nontest)
if [ "$before" != "$after" ]; then
  printf 'red-file: a reproduce command changed files that are not tests, so nothing was recorded. Restore them, and ask the agent for commands that only run its tests:\n%s\n' "$(printf '%s\n%s\n' "$before" "$after" | LC_ALL=C sort | uniq -u | cut -d ' ' -f 1 | LC_ALL=C sort -u | sed 's/^/  /')" >&2
  exit 1
fi

# 6: the raw output, verbatim.
mkdir -p docs/decisions/sources
src="red-$gate-$today" k=1
while [ -e "docs/decisions/sources/$src.md" ]; do k=$((k + 1)); src="red-$gate-$today-$k"; done
lanes=$(printf '%s' "$outputs" | grep -c .)
{
  printf '# Source: the red-breaker agent'"'"'s output for %s, %s\n\n' "$gate" "$today"
  printf 'The red lane'"'"'s raw output, unedited, from %s agent(s) in one run. The "## Red" section of the plan for %s cites it.\n' "$lanes" "$gate"
  if [ -n "$skipnames" ]; then
    printf '\nLanes this run did not brief, and why:\n'
    printf '%s' "$skipped" | while IFS= read -r sk; do [ -n "$sk" ] && printf -- '- %s\n' "$sk"; done
  fi
  n=0
  while IFS= read -r o; do
    [ -n "$o" ] || continue
    n=$((n + 1))
    printf '\n---\n\n'
    [ "$lanes" -gt 1 ] && printf '## Lane %s\n\n' "$n"
    cat "$o"
  done <<EOF
$outputs
EOF
} > "docs/decisions/sources/$src.md"

# 7: the Red run, appended to the plan's Red section. A first run the code moved under is a
# partial run: it covered the commit it was cut from, and the run after it covers the rest.
# A delta run keeps its mark, which the stop after two fix rounds counts.
nmoved=$(printf '%s\n' "$moved" | grep -c .)
[ "$nmoved" -eq 0 ] || [ -n "$runkind" ] || runkind=" Partial run."
nf=$(grep -c . "$out.find")
na=$(grep -c . "$out.att")
{
  if [ -s "$voids" ]; then cat "$voids"; echo; fi
  printf 'Red run: %s, %s attempts, %s findings. Source: `%s`.%s' "$today" "$((nf + na))" "$nf" "$src" "$runkind"
  [ -n "$skipnames" ] && printf ' Lanes skipped: %s.' "$skipnames"
  printf ' Cut from `%s`.' "$(git rev-parse --short "$cut" 2>/dev/null || printf '%s' "$cut")"
  [ "$nmoved" -eq 0 ] || printf ' Code moved while it ran: %s file(s) not attacked as they now are (%s).' "$nmoved" "$(printf '%s\n' "$moved" | sed 's/^ *//' | awk 'NR <= 5 { printf "%s%s", (NR > 1 ? ", " : ""), $0 } END { if (NR > 5) printf ", and %d more", NR - 5 }')"
  [ "$nf" -eq 0 ] || printf ' Elsewhere due.'
  [ -n "$cost" ] && printf ' Cost: %s.' "$cost"
  printf '\n\n'
  if [ "$nf" -gt 0 ]; then cat "$out.find"; echo; fi
  echo "Attempts that found nothing:"
  if [ "$na" -gt 0 ]; then cat "$out.att"; else echo "- none"; fi
} > "$plan_red.sb-add"
if grep -q '^## Red[[:space:]]*$' "$plan_red" 2>/dev/null; then
  awk -v f="$plan_red.sb-add" '
    function add(   l) { while ((getline l < f) > 0) print l }
    /^## Red[[:space:]]*$/ { inred = 1; print; next }
    inred && /^## / { print ""; add(); print ""; inred = 0; done = 1 }
    { print }
    END { if (!done) { print ""; add() } }' "$plan_red" > "$plan_red.sb-tmp" && mv "$plan_red.sb-tmp" "$plan_red"
else
  { if [ -s "$plan_red" ]; then cat "$plan_red"; echo; fi; printf '## Red\n\n'; cat "$plan_red.sb-add"; } > "$plan_red.sb-tmp" && mv "$plan_red.sb-tmp" "$plan_red"
fi
planv=$(sb_plan_view)
rm -f "$voids" "$state/red-snapshot" "$state/red-numbered"
printf 'red-file: filed the raw output as `%s` and recorded this run in %s (not committed):\n\n' "$src" "$plan_red"
cat "$plan_red.sb-add"
tried=$(LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$planv" | awk -F '\t' '$1 == "TRIED" { print $2 }')
[ "$((nf + na))" -lt "${tried:-0}" ] && printf '\nred-file: warning: %s attempts is fewer than the %s on the plan'"'"'s Tried to break list; red-status counts only a run that covers the list (a delta run may be fewer if an earlier run covered it).\n' "$((nf + na))" "$tried"
kinds=$(sed -n 's/.* Kind: `\([^`]*\)`.*/\1/p' "$out.find" | LC_ALL=C sort | uniq -c | sed 's/^ *\([0-9]*\) /\1 x /')
if [ -n "$kinds" ]; then
  printf '\nred-file: the findings fall into these kinds; fix each kind once, with one test that enumerates the class, not one fix per case:\n%s\n' "$(printf '%s\n' "$kinds" | sed 's/^/  /')"
fi
intake=$(printf '%s\n' "$rows" | awk -F '\t' '$1 == "I" { print "  - " $2 }')
if [ -n "$intake" ]; then
  printf '\nred-file: these are for /serial-build:intake, not findings, and were not filed in the plan (how a failure is worded for the operator, a setup outside the threat model, or outside this gate):\n%s\n' "$intake"
fi
if [ "$nmoved" -gt 0 ]; then
  printf '\nred-file: the project moved while the run was out; the run is kept, as a verdict on %s, the commit it attacked%s. The gate'"'"'s own changes since that commit moved these tracked files, which were not attacked as they are now:\n%s\nThe run after it (red-brief.sh --delta) is briefed to attack them; a finding above that fails only because of one of these changes is not a finding.\n' "$cut" "$([ "$runkind" = " Partial run." ] && printf ', and is filed as a partial run, which meets the plan'"'"'s list only with the run after it')" "$(printf '%s\n' "$moved" | sed 's/^ */  /')"
fi
if [ -n "$runkind" ] && [ "$runkind" = " Delta run." ] && [ "$nf" -gt 0 ]; then
  # The run before handoff after a partial run is marked a delta run but is not
  # a fix round, so it does not count toward the stop.
  # Only this fix chain counts: the delta runs after the last full run.
  deltas=$(awk '/^Red run:/ {
      if ($0 ~ / Partial run\./) { n = 0; afterpartial = 1; next }
      if ($0 !~ / Delta run\./) { n = 0; afterpartial = 0; next }
      if ($0 !~ / 0 findings\./ && !afterpartial) n++
      afterpartial = 0 } END { print n + 0 }' "$planv")
  if [ "$deltas" -ge 2 ]; then
    printf '\nred-file: STOP. This is the second delta run with findings. Another round would patch the next neighbour, so do not fix again: put the owner one line, a structural change that removes the whole class (a narrower gate, or refusing the class outright), or accepting the risk (each open finding demoted on their words, and filed through intake).\n'
  fi
fi
printf '\nred-file: read each finding against the raw output (it counts only if it fails for the reason the agent gave), then commit the tests, the source, and the plan.\n'
exit 0

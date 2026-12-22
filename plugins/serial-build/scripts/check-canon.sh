#!/bin/sh
# The mechanical checks /serial-build:intake, /serial-build:gate, and
# /serial-build:handoff run before asking the product owner for anything, so a
# broken ledger is caught by a command rather than by the owner reading prose.
# Prints PASS or FAIL per check with file:line for each problem; exit 1 on any FAIL.
# Usage: check-canon.sh [project root, default: the working directory]
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
root=${1:-$(sb_project_root)}
cd "$root" || exit 1
SB_ROOT=$(pwd)
docs=docs
# The ledger, by lib.sh: each file as a message names it, and the view each check reads.
sb_layout > /dev/null
files=; sb_files_layout && files=1
roadmap=$(sb_roadmap_file) roadmapv=$(sb_roadmap_view) done=$(sb_done_file) donev=$(sb_done_view)
open=$(sb_open_file) openv=$(sb_open_view) plan=$(sb_plan_file) planv=$(sb_plan_view)
failed=0

report() { # report NAME PROBLEMS
  if [ -z "$2" ]; then
    printf 'PASS  %s\n' "$1"
  else
    printf 'FAIL  %s\n' "$1"
    printf '%s\n' "$2" | sed 's/^/        /'
    failed=1
  fi
}

for f in design.md roadmap.md done.md open.md glossary.md tech/architecture.md; do
  [ -f "$docs/$f" ] || missing="${missing:-}$docs/$f is missing
"
done
report "every standing doc exists" "$(printf '%s' "${missing:-}" | sed '/^$/d')"

# Roadmap gates carry the full section set, and every demo has the owner's break step.
gate_awk='
  function flush(   i) {
    if (gate == "") return
    for (i = 1; i <= nlab; i++) if (!(lab[i] in seen)) printf "%s:%d gate %s has no \"%s:\" section\n", file, line, gate, lab[i]
    if (!brk) printf "%s:%d gate %s: its Demo has no \"Break it:\" step, where the owner tries to break it\n", file, line, gate
  }
  BEGIN { nlab = split("Builds|Demo|Depends on|Decided|Decide by proof|Open|QA|Tried to break|Acceptance", lab, "|") }
  /^### / { flush(); gate = substr($0, 5); line = NR; delete seen; brk = 0; next }
  /^## / { flush(); gate = ""; next }
  gate != "" {
    for (i = 1; i <= nlab; i++) if (index($0, lab[i] ":") == 1) seen[lab[i]] = 1
    if (index($0, "Break it:") > 0) brk = 1
    # A gate written for the short lane (short-lane.sh) has no demo, so no break step either.
    if (short && $0 ~ /^Demo:[ \t]*none \(short lane\)/) brk = 1
  }
  END { flush() }'
# Only a project that has drawn a short lane ("short_lane.allow" in its config) may write one.
has_short=0
if [ -f .claude/serial-build.json ] && _cc=$(sb_flatten < .claude/serial-build.json 2>/dev/null) && [ "$(sb_count "$_cc" short_lane.allow)" -gt 0 ]; then has_short=1; fi
if [ -z "$files" ]; then
  problems=$([ -f "$roadmapv" ] && awk -v file="$roadmap" -v short="$has_short" "$gate_awk" "$roadmapv")
else
  # One file per written-out gate, each checked where it is, so a problem names its own file;
  # then any gate the index itself still writes out.
  problems=$( { for f in "$docs"/roadmap/*.md; do
      [ -f "$f" ] || continue
      g=${f##*/}; g=${g%.md}
      { printf '### %s\n' "$g"; sed 1d "$f"; } | awk -v file="$f" -v short="$has_short" "$gate_awk"
    done
    [ -f "$roadmap" ] && awk -v file="$roadmap" -v short="$has_short" "$gate_awk" "$roadmap"; } | sed '/^$/d')
fi
report "every roadmap gate has Builds, Demo (with a Break it: step), Depends on, Decided, Decide by proof, Open, QA, Tried to break, Acceptance" "$problems"

if [ -n "$files" ]; then
  # A file is named after what it holds, and the roadmap's index knows every written-out gate.
  indexed=$([ -f "$roadmap" ] && awk '
    { sub(/\r$/, "") } /^(```|~~~)/ { fence = !fence; next } fence { next }
    /^## / { later = 0; skip = /^## Tooling fixes/; next } skip { next } /^#/ { later = 0; next }
    { t = tolower($0); gsub(/^[ \t*]+/, "", t) } t ~ /^later[ \t]*(\([^)]*\))?[ \t]*:/ { later = 1; next }
    later && /^- [a-z0-9][a-z0-9-]*: / { s = substr($0, 3); sub(/:.*/, "", s); print s }' "$roadmap")
  problems=$( {
    for f in "$docs"/roadmap/*.md; do
      [ -f "$f" ] || continue
      g=${f##*/}; g=${g%.md}
      [ "$(head -n 1 "$f")" = "# $g" ] || printf '%s:1 the first line must be "# %s", the gate the file is named after\n' "$f" "$g"
      printf '%s\n' "$indexed" | grep -qxF -- "$g" || grep -q '^Stage: regressions[[:space:]]*$' "$f" \
        || printf '%s: the gate %s has no line in the index of %s, so it belongs to no stage; add "- %s: <one sentence>" under its stage'"'"'s Later: list\n' "$f" "$g" "$roadmap" "$g"
    done
    # A gate's "Filed as:" line (the issue it was filed as) goes with the gate into its file when
    # it is written out: the one left under its index line is read by nothing.
    [ -f "$roadmap" ] && awk -v file="$roadmap" -v dir="$docs/roadmap" '
      { sub(/\r$/, "") } /^(```|~~~)/ { fence = !fence; next } fence { next }
      /^- [a-z0-9][a-z0-9-]*: / { g = substr($0, 3); sub(/:.*/, "", g); next }
      /^[ \t]+Filed as: / && g != "" { f = dir "/" g ".md"; if ((getline l < f) >= 0) { close(f); printf "%s:%d the gate %s is written out in %s, so its \"Filed as:\" line belongs there, on a line of its own; under the index line nothing reads it\n", file, NR, g, f } next }
      /[^ \t]/ { g = "" }' "$roadmap"
    for f in "$docs"/done/*.md; do
      [ -f "$f" ] || continue
      g=${f##*/}; g=${g%.md}
      [ "$(head -n 1 "$f")" = "## $g" ] || printf '%s:1 the first line must be "## %s", the entry the file is named after\n' "$f" "$g"
      [ "$(grep -c '^## ' "$f")" -le 1 ] || printf '%s holds more than one entry; a file holds one\n' "$f"
    done
    for f in "$docs"/open/*.md; do
      [ -f "$f" ] || continue
      g=${f##*/}; g=${g%.md}
      [ "$(head -n 1 "$f")" = "# $g" ] || printf '%s:1 the first line must be "# %s", the question the file is named after\n' "$f" "$g"
    done
    for f in "$docs"/plan/*.md; do
      [ -f "$f" ] || continue
      case "$f" in (*.demo.md|*.red.md) [ -f "${f%.*.md}.md" ] || printf '%s belongs to no plan: there is no %s\n' "$f" "${f%.*.md}.md" ;; esac
    done; } | sed '/^$/d')
  report "every file of the ledger is named after the one gate, entry or question it holds" "$problems"

  # The cap. A written-out gate and a plan are what a session must read whole, so each stays
  # under the cap ("ledger.gate_bytes", 12,000 bytes unless set). One already over it (moved
  # as it was by the migration, say) may stay while it does not grow: it fails only when it is
  # new or larger than the default branch has it. What scripts add to (the demo sections, the
  # red record, a done entry) is reported, never refused.
  cap=$(sb_gate_bytes)
  base=
  if git rev-parse -q --verify HEAD >/dev/null 2>&1; then
    def=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) || def=
    for d in "$def" origin/main origin/master main master; do
      [ -n "$d" ] && git rev-parse -q --verify "$d^{commit}" >/dev/null 2>&1 && { base=$(git merge-base HEAD "$d" 2>/dev/null) && break; }
    done
    [ -n "$base" ] || base=$(git rev-parse HEAD)
  fi
  size() { wc -c < "$1" | tr -d ' '; }
  problems= notes=
  for f in "$docs"/roadmap/*.md "$docs"/plan/*.md; do
    [ -f "$f" ] || continue
    case "$f" in (*.demo.md|*.red.md) continue ;; esac
    n=$(size "$f"); [ "$n" -gt "$cap" ] || continue
    was=
    [ -n "$base" ] && was=$(git cat-file -s "$base:./$f" 2>/dev/null) || was=
    # A gate the default branch still writes out in the roadmap itself (it was moved to its file
    # on this branch, by the migration) is as large as its section there.
    case "$f" in ("$docs"/roadmap/*)
      if [ -z "$was" ] && [ -n "$base" ]; then
        g=${f##*/}; g=${g%.md}
        was=$(git show "$base:./$roadmap" 2>/dev/null | LC_ALL=C awk -v h="### $g" '
          { t = $0; sub(/\r$/, "", t) }
          on && t ~ /^(```|~~~)/ { fence = !fence }
          on && !fence && (t ~ /^##+ / || tolower(t) ~ /^[ \t*]*later[ \t]*(\([^)]*\))?[ \t]*:/) { exit }
          t == h && !on { on = 1 }
          on { n++; len[n] = length($0) + 1; if (t ~ /[^ \t]/) last = n }
          END { for (i = 1; i <= last; i++) b += len[i]; if (last) print b }')
      fi ;;
    esac
    if [ -z "$was" ]; then problems="$problems$f is $n bytes, over the cap of $cap for a gate file; cut it, or split the gate
"
    elif [ "$n" -gt "$was" ]; then problems="$problems$f is $n bytes, over the cap of $cap, and grew from $was; a file already over the cap may only shrink
"
    else notes="$notes$f ($n bytes); "; fi
  done
  report "no written-out gate or plan is over $cap bytes, unless it already was and has not grown" "$(printf '%s' "$problems" | sed '/^$/d')"
  [ -z "$notes" ] || printf 'NOTE  over the cap of %s bytes since before this branch, and not grown (each may only shrink): %s\n' "$cap" "${notes%; }"
  big=$(for f in "$docs"/plan/*.demo.md "$docs"/plan/*.red.md "$docs"/done/*.md; do
    [ -f "$f" ] || continue
    n=$(size "$f"); [ "$n" -gt "$cap" ] && printf '%s (%s bytes); ' "$f" "$n"
  done)
  [ -z "$big" ] || printf 'NOTE  written by scripts and over %s bytes (reported, not refused): %s\n' "$cap" "${big%; }"
fi

# Done entries carry their proof, the red lane's record, and the owner's words.
done_awk='
  function flush(   i) {
    if (gate == "") return
    if (!(("Proof") in seen) && !(("Manual") in seen)) printf "%s:%d %s has neither Proof: nor Manual:\n", file, line, gate
    for (i = 1; i <= nlab; i++) if (!(lab[i] in seen)) printf "%s:%d %s has no \"%s:\" line\n", file, line, gate, lab[i]
  }
  BEGIN { nlab = split("Date|Tried to break|Accepted", lab, "|") }
  /^## / { flush(); gate = substr($0, 4); line = NR; delete seen; next }
  gate != "" { if (match($0, /^[A-Z][A-Za-z ]*:/)) seen[substr($0, 1, RLENGTH - 1)] = 1 }
  END { flush() }'
if [ -z "$files" ]; then
  problems=$([ -f "$donev" ] && awk -v file="$done" "$done_awk" "$donev")
else
  problems=$( { for f in "$docs"/done/*.md; do [ -f "$f" ] && awk -v file="$f" "$done_awk" "$f"; done
    head=$(sb_done_head); [ -f "$head" ] && awk -v file="$head" "$done_awk" "$head"; } | sed '/^$/d')
fi
report "every done entry has Date, Proof or Manual, Tried to break, Accepted" "$problems"

# Every done entry was written by ship-gate.sh: its closing checksum matches.
if [ -f "$donev" ]; then
  tmpd=$(mktemp -d "${TMPDIR:-/tmp}/sb-canon.XXXXXX")
  awk -v dir="$tmpd" '
    function close_entry() { if (slug != "") printf "%d\t%s\t%s\n", n, slug, (sum == "" ? "none" : sum); slug = ""; sum = ""; held = "" }
    /^## / { close_entry(); n++; slug = substr($0, 4); f = dir "/" n; printf "%s\n", $0 > f; on = 1; next }
    on && /^<!-- ship-gate [0-9-]+ -->$/ { sum = $3; on = 0; close(f); next }
    on && !NF { held = held "\n"; next }
    on { printf "%s%s\n", held, $0 > f; held = ""; next }
    END { close_entry() }' "$donev" > "$tmpd/index"
  problems=$(while IFS="$(printf '\t')" read -r k slug sum; do
    if [ "$sum" = none ]; then
      printf '%s: entry %s has no ship-gate checksum; only scripts/ship-gate.sh writes done entries\n' "$done" "$slug"
    elif [ "$(cksum < "$tmpd/$k" | awk '{print $1 "-" $2}')" != "$sum" ]; then
      printf '%s: entry %s changed after ship-gate.sh wrote it\n' "$done" "$slug"
    fi
  done < "$tmpd/index")
  rm -rf "$tmpd"
  report "every done entry is as ship-gate.sh wrote it" "$problems"
fi

# One slug, one thing: no gate both pending and done, no duplicate headings.
problems=$( {
  [ -f "$roadmapv" ] && awk '/^### /{print substr($0, 5) "\troadmap"}' "$roadmapv"
  [ -f "$donev" ] && awk '/^## /{print substr($0, 4) "\tdone"}' "$donev"
  [ -f "$openv" ] && awk '/^## /{print substr($0, 4) "\topen"}' "$openv"
} | awk -F '\t' '{ if ($1 in at) printf "slug %s appears in %s and in %s\n", $1, at[$1], $2; else at[$1] = $2 }')
report "every gate and open-question slug is unique" "$problems"

# Every task line in the plan is one the scripts read: a near miss would be skipped, and the
# driver would take the gate for built and start the red lane on unfinished work. In the files
# layout every plan there is is checked, one per gate in flight.
plans=$(sb_plans)
[ -n "$plans" ] || plans=-
problems=$(printf '%s\n' "$plans" | while IFS= read -r g; do
  p=$(sb_plan_file "$([ "$g" = - ] || printf '%s' "$g")")
  [ -f "$p" ] && sb_task_shapes < "$p" | while IFS="$(printf '\t')" read -r n l; do
    printf '%s:%s "%s" looks like a task but is not one: write it "- [ ] <task>"\n' "$p" "$n" "$l"; done
done)
planlabel=$plan; [ -z "$files" ] || planlabel="each plan in flight"
report "every task line in $planlabel is one the scripts read" "$problems"

# Every "See `slug`" resolves to a decision record, an open question, or a gate.
slugs=$( {
  for f in "$docs"/decisions/*.md; do [ -f "$f" ] && basename "$f" .md | sed 's/^[0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}-//'; done
  [ -f "$openv" ] && awk '/^## /{print substr($0, 4)}' "$openv"
  [ -f "$roadmapv" ] && awk '/^### /{print substr($0, 5)}' "$roadmapv"
  [ -f "$donev" ] && awk '/^## /{print substr($0, 4)}' "$donev"
  sb_plans
} | sort -u)
files=$(find "$docs" -name '*.md' ! -path '*/decisions/sources/*' 2>/dev/null | sort)
problems=$(for f in $files; do
  awk -v file="$f" '{
    line = $0
    while (match(line, /[Ss]ee `[a-z0-9][a-z0-9-]*`/)) {
      ref = substr(line, RSTART, RLENGTH); sub(/^[Ss]ee `/, "", ref); sub(/`$/, "", ref)
      print file ":" NR "\t" ref
      line = substr(line, RSTART + RLENGTH)
    }
  }' "$f"
done | while IFS="$(printf '\t')" read -r at ref; do
  printf '%s\n' "$slugs" | grep -qx "$ref" || printf '%s See `%s` names no decision record, open question, or gate\n' "$at" "$ref"
done)
report "every See \`slug\` reference resolves" "$problems"

# Standing docs are plain prose: no file paths, and no dates outside the history.
prose="design.md roadmap.md open.md glossary.md"
# In the files layout the written-out gates and the questions are roadmap and open text too.
[ -z "$files" ] || prose="$prose $(cd "$docs" && ls roadmap/*.md open/*.md 2>/dev/null | tr '\n' ' ')"
problems=$(for f in $prose; do
  [ -f "$docs/$f" ] && awk -v file="$docs/$f" '/docs\/|[A-Za-z0-9_-]+\.md([^A-Za-z]|$)/ { printf "%s:%d names a file path; cite a slug and say what it is\n", file, NR }' "$docs/$f"
done)
report "no file paths in design, roadmap, open, glossary" "$problems"
problems=$(for f in $prose tech/architecture.md; do
  [ -f "$docs/$f" ] && awk -v file="$docs/$f" '/[12][0-9][0-9][0-9]-[01][0-9]-[0-3][0-9]/ { printf "%s:%d carries a date; dates live only in decision records and done entries\n", file, NR }' "$docs/$f"
done)
report "no dates in the standing docs" "$problems"

# Decision records are dated, named by slug, and carry their three sections.
check_record() { # a function, not inline: bash 3.2 misparses case inside $( )
  case "$(basename "$1")" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-*.md) ;;
    *) printf '%s is not named YYYY-MM-DD-slug.md\n' "$1" ;;
  esac
  for h in '^Date: ' '^## Decided' '^## Rejected' '^## Reopens if'; do
    grep -q "$h" "$1" || printf '%s has no "%s" line\n' "$1" "$(printf '%s' "$h" | sed 's/^\^//')"
  done
}
problems=$(for f in "$docs"/decisions/*.md; do [ -f "$f" ] && check_record "$f"; done)
report "every decision record has Date, Decided, Rejected, Reopens if" "$problems"

# A record that replaces others names them on a "Supersedes:" line (intake.records supersede);
# each must be a decision record. Said only where some record has such a line.
if grep -lq '^Supersedes:' "$docs"/decisions/*.md 2>/dev/null; then
  problems=$(for f in "$docs"/decisions/*.md; do
    [ -f "$f" ] || continue
    sb_supersedes "$f" | while IFS= read -r s; do
      ls "$docs"/decisions/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-"$s".md >/dev/null 2>&1 || printf '%s: Supersedes: %s names no decision record\n' "$f" "$s"
    done
  done)
  report "every Supersedes: line names a decision record" "$problems"
fi

# The glossary is alphabetical; entries added since the last commit need the owner's approval by name.
if [ -f "$docs/glossary.md" ]; then
  problems=$(awk -v file="$docs/glossary.md" '/^- \*\*/ { t = $0; sub(/^- \*\*/, "", t); sub(/\*\*.*/, "", t); t = tolower(t)
    if (prev != "" && t < prev) printf "%s:%d \"%s\" is out of alphabetical order\n", file, NR, t; prev = t }' "$docs/glossary.md")
  report "glossary entries are alphabetical" "$problems"
  if command -v git >/dev/null 2>&1 && git rev-parse --verify -q HEAD >/dev/null 2>&1; then
    added=$(git diff HEAD -- "$docs/glossary.md" 2>/dev/null | awk '/^\+- \*\*/ { t = $0; sub(/^\+- \*\*/, "", t); sub(/\*\*.*/, "", t); print t }')
  else
    added=$(awk '/^- \*\*/ { t = $0; sub(/^- \*\*/, "", t); sub(/\*\*.*/, "", t); print t }' "$docs/glossary.md")
  fi
  if [ -n "$added" ]; then
    printf 'NOTE  glossary entries new since the last commit; name each for the owner'"'"'s approval: %s\n' "$(printf '%s' "$added" | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
  fi
fi

# The active plan names its gate, its acceptance, and what the red lane must try.
check_plan() { # check_plan GATE-OR-EMPTY: a function, not inline: bash 3.2 misparses case inside $( )
  p=$(sb_plan_file "$1") pv=$(sb_plan_view "$1")
  [ -f "$p" ] || return 0
  awk -v file="$p" -v want="$1" '
    NR == 1 && !/^# [a-z0-9][a-z0-9-]*$/ { printf "%s:1 the first line must be \"# <gate-slug>\"\n", file }
    NR == 1 && want != "" && $0 != "# " want { printf "%s:1 the first line must be \"# %s\", the gate the file is named after\n", file, want }
    /^Acceptance:/ { acc = 1 } /^Tried to break/ { tried = 1 } /^Proof/ || /^Manual:/ { proof = 1 }
    END { if (!acc) printf "%s has no Acceptance: line\n", file; if (!tried) printf "%s has no \"Tried to break\" list for the red lane\n", file
          if (!proof) printf "%s has no Proof block (indented commands) or Manual: line for done to re-run\n", file }' "$pv"
  # A plan that leaves the demo to nobody ("Demo by: agent") is accepted on its Proof block alone,
  # so that block must hold the commands that show the gate working: with none, nothing accepts it.
  # A plan in the short lane says which files it adds or changes, since that list is what the
  # lane was decided on, and it too is accepted on its Proof block.
  if [ "$(sb_lane < "$p")" = short ]; then
    awk '/^## / { exit } tolower($0) ~ /^[ \t*]*touches[*]*:/ { f = 1 } END { exit !f }' "$p" \
      || printf '%s\n' "$p says Lane: short and has no \"Touches:\" list, the files the gate adds (- new <path>) or changes (- edit <path>) that short-lane.sh --plan decides the lane on"
    [ -n "$(sb_plan_proofs < "$p")" ] \
      || printf '%s\n' "$p says Lane: short, and its Proof block holds no command: the short lane has no demo, so the gate is accepted on its proofs"
  fi
  if [ "$(sb_lane < "$p")" != short ] && [ "$(sb_demo_by < "$p")" = agent ] && [ -z "$(sb_plan_proofs < "$p")" ]; then
    printf '%s\n' "$p says Demo by: agent, and its Proof block holds no command: such a gate has no demo and is accepted on its proofs, so the Proof block carries the commands that show the acceptance sentence on the running product (a Manual: line needs a person; then the demo is the owner's)"
  fi
}
if [ -z "$files" ] && [ -f "$plan" ]; then
  report "the active plan names its gate, acceptance, proof, and tried-to-break list" "$(check_plan "" | sed '/^$/d')"
elif [ -n "$files" ] && [ "$plans" != - ]; then
  problems=$(printf '%s\n' "$plans" | while IFS= read -r g; do check_plan "$g"; done | sed '/^$/d')
  report "the active plan names its gate, acceptance, proof, and tried-to-break list" "$problems"
  [ "$(printf '%s\n' "$plans" | grep -c .)" -le 1 ] || printf 'NOTE  %s gates are in flight (%s); a script that works on one is told which with SB_GATE=<gate>\n' "$(printf '%s\n' "$plans" | grep -c .)" "$(printf '%s' "$plans" | tr '\n' ' ')"
fi

# Several gates in flight: what a gate depends on decides when it may start, and only the first
# sentence of its "Depends on:" is read for it (lib.sh sb_gate_deps). A gate named further on is
# prose, which is worth a look: it may be one the gate does depend on.
if sb_lanes_on && [ -f "$roadmapv" ]; then
  for g in $(awk '/^## / { skip = /^## Tooling fixes/; next } !skip && /^### / { print substr($0, 5) }' "$roadmapv"); do
    more=$(sb_gate_deps_later "$g" | tr '\n' ' ' | sed 's/ $//; s/ /, /g')
    [ -z "$more" ] || printf 'NOTE  %s: "Depends on:" names %s after its first sentence, which is read as prose: the gate waits only for %s. A gate it does depend on goes in the first sentence.\n' \
      "$(sb_roadmap_file "$g")" "$more" "$(sb_gate_deps "$g" | tr '\n' ' ' | sed 's/ $//; s/ /, /g; s/^$/no gate/')"
  done
fi

exit $failed

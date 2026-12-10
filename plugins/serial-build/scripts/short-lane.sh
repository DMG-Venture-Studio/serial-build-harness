#!/bin/sh
# short-lane.sh: whether a gate may take the short lane, decided from the files it touches and
# never by a session's judgement. The short lane is for a gate that only adds to the product
# along lines the project has already drawn (declarations, a new adapter, new tables, their
# tests): it gets one plan review, one red run on its own diff, and no demo. Anything that
# edits the code other gates run through takes the full loop. Which paths are which is the
# project's to say, in "short_lane" in .claude/serial-build.json; with no such key every gate is
# full, so a project that never asks for the short lane never gets it.
#
#   short-lane.sh --plan <plan file>
#       Before the gate is built: reads the plan's "Touches:" list, the files the gate will add
#       or change, one "- new <path>" or "- edit <path>" line each. A plan with no list is full.
#       The gate skill runs this on the draft and writes the answer into the plan as its
#       "Lane:" line, which the owner approves with the plan.
#   short-lane.sh --diff [<base>]
#       Once it is built: reads what the gate's own commits changed since <base>, which
#       defaults to the commit that added the gate's plan. Its own commits are the ones made on
#       this branch: what a merge brought in from another branch (the default branch's newer
#       work, say) is another gate's and is not counted, though a file a merge commit itself had
#       to settle is. Each file is then judged by how it differs between <base> and HEAD, so one
#       changed and changed back counts for nothing. next-step.sh runs this for a plan that says
#       short, before the red lane and again before the gate is accepted, and moves the gate to
#       the full lane when the answer is no longer short. Nothing moves one back.
#
# It prints:
#   lane: short|full
#   base: <commit the files were compared with>
#   why: <one sentence>
#   merged: <n> file(s) ...     only with --diff, when a merge brought in files that are not counted
#   <short|full|ignored><TAB><class, or the reason><TAB><A|M|D><TAB><path>     one line per path
#
# Each path is judged alone, the first rule that fits deciding:
#   1. under docs/, or a generated file ("generated" in the config): ignored;
#   2. it fits an entry of "short_lane.full" whose "when" holds: full;
#   3. it is deleted: full;
#   4. it fits an entry of "short_lane.allow" whose "when" holds: short, of that entry's class
#      (the entry's "class", a word for what the file is; its first pattern when it has none);
#   5. anything else: full.
# "when" is "new" (the file is not in the base commit), "existing" (it is), or absent (either).
# A file the plan calls new that the base commit already holds is judged as existing.
# The gate is short only when at least one path counted and none is full.
#
# Exit 0: short. 3: full. 1: it could not decide (the reason on stderr); callers treat that as full.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
fail() { printf 'short-lane: %s\n' "$1" >&2; exit 1; }
usage='usage: short-lane.sh --plan <plan file> | --diff [<base commit>]'
mode= arg=
case "${1:-}" in
  --plan) mode=plan; arg=${2:-}; [ -n "$arg" ] || fail "$usage" ;;
  --diff) mode=diff; arg=${2:-} ;;
  *) fail "$usage" ;;
esac
case "$arg" in /*|'') ;; *) [ "$mode" = plan ] && arg="$(pwd)/$arg" ;; esac
sb_load_config || fail "no usable .claude/serial-build.json here, so this is not a serial-build project"
cd "$SB_ROOT" || exit 1
TAB=$(printf '\t')
git rev-parse -q --verify HEAD >/dev/null 2>&1 || fail "not a git repository with a commit: new and existing files are told apart by the commit the gate started from"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/sb-lane.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
# The paths to judge, as "<A|M|D><TAB><path>" lines relative to the project root, and the base.
if [ "$mode" = plan ]; then
  [ -f "$arg" ] || fail "no plan at $arg"
  base=$(git rev-parse HEAD)
  awk '
    /^## / { exit }
    { t = $0; sub(/\r$/, "", t) }
    tolower(t) ~ /^[ \t*]*touches[*]*:/ { on = 1; seen = 1; next }
    on && t ~ /^[-*+][ \t]/ {
      l = t; sub(/^[-*+][ \t]+/, "", l); gsub(/`/, "", l)
      k = l; sub(/[ \t].*/, "", k); p = l; sub(/^[^ \t]+[ \t]+/, "", p); sub(/[ \t]+$/, "", p)
      k = tolower(k)
      if ((k != "new" && k != "edit") || p == "" || p == l) { printf "BAD\t%s\n", t; next }
      printf "%s\t%s\n", (k == "new" ? "A" : "M"), p; next
    }
    on && t ~ /^[ \t]+[^ \t]/ { next }
    on && t ~ /[^ \t]/ { on = 0 }
    END { if (!seen) print "NONE" }' "$arg" > "$tmp/paths"
  if grep -q '^NONE$' "$tmp/paths"; then
    printf 'lane: full\nbase: %s\nwhy: the plan has no "Touches:" list of the files the gate adds or changes, so nothing says it is small\n' "$base"; exit 3
  fi
  bad=$(sed -n 's/^BAD	//p' "$tmp/paths" | head -n 3)
  [ -z "$bad" ] || fail "a line of the plan's Touches list is neither \"- new <path>\" nor \"- edit <path>\": $bad"
  if grep -q '[*?]' "$tmp/paths"; then fail "the plan's Touches list names a pattern, not a file ($(grep '[*?]' "$tmp/paths" | head -n 1 | cut -f 2)); name each file the gate adds or changes"; fi
else
  base=$arg
  if [ -z "$base" ]; then
    [ -f "$(sb_plan_file)" ] || fail "no gate is in flight, so there is no plan whose first commit the diff starts from; name the base commit"
    base=$(sb_plan_added)
    [ -n "$base" ] || fail "the plan has never been committed, so there is no commit the gate started from"
  fi
  base=$(git rev-parse -q --verify "$base^{commit}" 2>/dev/null) || fail "no commit named $arg"
  git diff --name-status --no-renames --relative "$base" HEAD -- . > "$tmp/net" 2>/dev/null || fail "git could not compare $base with HEAD"
  # The files this branch's own commits touched: each commit on the first-parent line since the
  # base, a merge commit counting only for what it changed against every parent.
  git log --first-parent --cc --no-renames --relative --format= --name-only "$base..HEAD" -- . 2>/dev/null | LC_ALL=C sort -u > "$tmp/own" || fail "git could not list the commits since $base"
  awk -F '\t' 'NR == FNR { if ($0 != "") own[$0] = 1; next } ($2 in own) { print; next } { n++ } END { if (n) printf "MERGED\t%d\n", n }' "$tmp/own" "$tmp/net" > "$tmp/paths"
fi
nmerged=$(sed -n 's/^MERGED	//p' "$tmp/paths")
grep -v '^MERGED	' "$tmp/paths" > "$tmp/paths.t"; mv "$tmp/paths.t" "$tmp/paths"

# With no "short_lane" in the config, nothing is short.
if [ "$(sb_count "$SB_CFG" short_lane.allow)" -eq 0 ]; then
  printf 'lane: full\nbase: %s\nwhy: this project'"'"'s config draws no short lane (no short_lane.allow entry), so every gate takes the full loop\n' "$base"
  exit 3
fi
# fits KEY PATH: PATH fits one of the patterns listed at KEY.
fits() { [ "$(sb_count "$SB_CFG" "$1")" -gt 0 ] && printf '%s\n' "$2" | sb_filter "$SB_CFG" "$1" | grep -q .; }
# generated PATH: PATH is a generated file of the project.
ngen=$(sb_count "$SB_CFG" generated)
generated() {
  _g=0
  while [ "$_g" -lt "$ngen" ]; do
    _gp=$(sb_get "$SB_CFG" "generated.$_g.path" 2>/dev/null) || _gp=
    [ -n "$_gp" ] && sb_match "$1" "$_gp" && return 0
    _g=$((_g + 1))
  done
  return 1
}
# holds KEY PATH: the "when" of the entry KEY holds for PATH.
holds() {
  _w=$(sb_get "$SB_CFG" "$1.when" 2>/dev/null) || _w=
  case "$_w" in
    new) ! git cat-file -e "$base:./$2" 2>/dev/null ;;
    existing) git cat-file -e "$base:./$2" 2>/dev/null ;;
    *) return 0 ;;
  esac
}
nfull=$(sb_count "$SB_CFG" short_lane.full) nallow=$(sb_count "$SB_CFG" short_lane.allow)
: > "$tmp/out"
while IFS="$TAB" read -r st p; do
  [ -n "$p" ] || continue
  st=$(printf '%s' "$st" | cut -c 1)
  # What the plan calls new and the base already holds is an edit.
  if [ "$mode" = plan ] && [ "$st" = A ] && git cat-file -e "$base:./$p" 2>/dev/null; then st=M; fi
  case "$p" in docs/*) printf 'ignored\tdocs\t%s\t%s\n' "$st" "$p" >> "$tmp/out"; continue ;; esac
  if generated "$p"; then printf 'ignored\tgenerated\t%s\t%s\n' "$st" "$p" >> "$tmp/out"; continue; fi
  verdict= i=0
  while [ "$i" -lt "$nfull" ]; do
    if fits "short_lane.full.$i.paths" "$p" && holds "short_lane.full.$i" "$p"; then
      w=$(sb_get "$SB_CFG" "short_lane.full.$i.when" 2>/dev/null) || w=
      pats="$(sb_get "$SB_CFG" "short_lane.full.$i.paths.0")$([ "$(sb_count "$SB_CFG" "short_lane.full.$i.paths")" -gt 1 ] && printf ', ...')"
      case "$w" in
        existing) verdict="full${TAB}it is already there, and fits short_lane.full[$i] ($pats)" ;;
        new) verdict="full${TAB}it is new, and fits short_lane.full[$i] ($pats)" ;;
        *) verdict="full${TAB}it fits short_lane.full[$i] ($pats)" ;;
      esac
      break
    fi
    i=$((i + 1))
  done
  if [ -z "$verdict" ] && [ "$st" = D ]; then verdict="full${TAB}it is deleted, which the short lane never covers"; fi
  if [ -z "$verdict" ]; then
    near= i=0
    while [ "$i" -lt "$nallow" ]; do
      if fits "short_lane.allow.$i.paths" "$p"; then
        cls=$(sb_get "$SB_CFG" "short_lane.allow.$i.class" 2>/dev/null) || cls=
        [ -n "$cls" ] || cls=$(sb_get "$SB_CFG" "short_lane.allow.$i.paths.0")
        if holds "short_lane.allow.$i" "$p"; then verdict="short${TAB}$cls"; break; fi
        case "$(sb_get "$SB_CFG" "short_lane.allow.$i.when")" in
          new) near="only a new file is allowed as $cls, and this one is already there" ;;
          *) near="only a file already there is allowed as $cls, and this one is new" ;;
        esac
      fi
      i=$((i + 1))
    done
    [ -n "$verdict" ] || verdict="full${TAB}${near:-no short_lane.allow entry covers it}"
  fi
  printf '%s\t%s\t%s\n' "$verdict" "$st" "$p" >> "$tmp/out"
done < "$tmp/paths"

counted=$(grep -c -v '^ignored	' "$tmp/out")
fulls=$(grep -c '^full	' "$tmp/out")
if [ "$counted" -eq 0 ]; then
  lane=full why="no file outside docs/ and the generated files is touched, so there is nothing for the short lane to be decided on"
elif [ "$fulls" -gt 0 ]; then
  lane=full why=$(awk -F '\t' '$1 == "full" { printf "%s takes the full loop: %s", $4, $2; exit }' "$tmp/out")
  [ "$fulls" -eq 1 ] || why="$why (and $((fulls - 1)) more)"
else
  lane=short why="$counted file(s), every one allowed: $(awk -F '\t' '$1 == "short" { print $2 }' "$tmp/out" | LC_ALL=C sort | uniq -c | awk '{ n = $1; sub(/^[ \t]*[0-9]+[ \t]+/, ""); printf "%s%s %d", (k++ ? ", " : ""), $0, n }')"
fi
printf 'lane: %s\nbase: %s\nwhy: %s\n' "$lane" "$base" "$why"
[ -z "$nmerged" ] || printf 'merged: %s file(s) differ from the base only through commits merged in from another branch, which are not this gate'"'"'s and are not counted\n' "$nmerged"
cat "$tmp/out"
[ "$lane" = short ] && exit 0
exit 3

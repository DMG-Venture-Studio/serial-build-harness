#!/bin/sh
# Whether a commit's code was already tested green by CI, so that under "proofs.source": "ci" a
# change of docs alone does not wait for a second full run of identical code. Read under the
# project's "proofs.docs_only" patterns (globs from the project root, as "docs/**"); with no such
# key it says no, and nothing changes.
#
# SHA (default HEAD) is taken as tested when:
#   - the nearest commit before it on its first-parent line (at most SB_CI_BACK, 30, back) whose
#     checks all completed green, at least one of them having really run (success, not only
#     skipped or neutral), is found; a commit with no checks yet, still pending or only cancelled
#     ones is passed over, and one with a check that failed ends the search;
#   - every file changed from that commit to SHA lies inside the project and matches a
#     proofs.docs_only pattern (compared with that commit, not SHA's parent, so a code change under
#     a later docs commit is never missed);
#   - no check on SHA itself has failed so far;
#   - each check "proofs.head_checks" names (a cheap job such as a secrets scan) has passed on SHA
#     itself, waited for within SB_CI_WAIT seconds (3600), polled every SB_CI_POLL (30). When no
#     check at all has started on SHA after SB_CI_START seconds (120) and its branch has no open
#     pull request, none will (a CI that runs on pull requests and pushes to the default branch
#     only): it says no then, rather than wait out the hour. --now never waits: it reads once.
# Exit 0, printing why and a last line "ciline: <the done entry's CI words>". Exit 1, printing
# why not: wait for the run on SHA as always. ship-gate.sh uses it before it waits, and a
# project's merge step after the ship (the done entry, docs alone) can ask it the same question.
#
# Usage: ci-tested.sh [--now] [SHA]   (from the project root; needs gh logged in)
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
sb_load_config || { echo "ci-tested: no usable .claude/serial-build.json here" >&2; exit 1; }
no() { echo "ci-tested: no: $*"; exit 1; }
now=; [ "${1:-}" = --now ] && { now=1; shift; }
sb_get "$SB_CFG" 'proofs.docs_only.#' >/dev/null 2>&1 || no "the project's config sets no \"proofs.docs_only\""
sha=$(git -C "$SB_ROOT" rev-parse -q --verify "${1:-HEAD}^{commit}" 2>/dev/null) || no "${1:-HEAD} is not a commit"
short() { git -C "$SB_ROOT" rev-parse --short=12 "$1"; }
prefix=$(cd "$SB_ROOT" && git rev-parse --show-prefix)

# The head's own checks so far: one that failed refuses here (the wait refuses it too).
if head_ck=$(sb_ci_checks "$sha"); then
  bad=$(printf '%s\n' "$head_ck" | awk -F '\t' '$1 == "fail" { printf "%s%s (%s)", (n++ ? ", " : ""), $2, $4 }')
  [ -z "$bad" ] || no "a check on $(short "$sha") itself failed: $bad"
else
  no "gh could not read the checks of $(short "$sha")"
fi

# The nearest green ancestor whose diff to SHA is docs alone.
tested= tn=0 turl=
for c in $(git -C "$SB_ROOT" rev-list --first-parent --max-count="${SB_CI_BACK:-30}" "$sha^" 2>/dev/null); do
  # Everything from c to SHA must be inside the project and under a docs pattern.
  paths=$(git -C "$SB_ROOT" diff --name-only "$c" "$sha" -- 2>/dev/null)
  outside=$(printf '%s\n' "$paths" | awk -v p="$prefix" 'NF && substr($0, 1, length(p)) != p')
  [ -z "$outside" ] || no "$(printf '%s\n' "$outside" | head -n 1) changed since $(short "$c") and lies outside the project"
  rel=$(printf '%s\n' "$paths" | awk -v p="$prefix" 'NF { print substr($0, length(p) + 1) }')
  code=$(printf '%s\n' "$rel" | awk 'NF' | while IFS= read -r f; do
    printf '%s\n' "$f" | sb_filter "$SB_CFG" proofs.docs_only | grep -q . || printf '%s\n' "$f"; done)
  [ -z "$code" ] || no "$(printf '%s\n' "$code" | head -n 1) changed since $(short "$c"), and proofs.docs_only does not cover it, so the run on $(short "$sha") is waited for"
  ck=$(sb_ci_checks "$c") || continue
  [ -n "$ck" ] || continue
  if printf '%s\n' "$ck" | awk -F '\t' '$1 == "fail" && $4 != "cancelled" { f = 1 } END { exit !f }'; then
    no "the CI run on $(short "$c") failed ($(printf '%s\n' "$ck" | awk -F '\t' '$1 == "fail" { print $2; exit }')), so nothing before it is taken"
  fi
  printf '%s\n' "$ck" | awk -F '\t' '$1 != "ok" { f = 1 } END { exit f }' || continue
  printf '%s\n' "$ck" | awk -F '\t' '$4 == "success" { f = 1 } END { exit !f }' || continue
  tested=$c; tn=$(printf '%s\n' "$ck" | grep -c .); turl=$(printf '%s\n' "$ck" | awk -F '\t' '$3 != "" { print $3; exit }')
  break
done
[ -n "$tested" ] || no "no commit before $(short "$sha") within ${SB_CI_BACK:-30} has a green CI run that really ran"

# The checks proofs.head_checks names pass on SHA itself.
hn=$(sb_count "$SB_CFG" proofs.head_checks 2>/dev/null) || hn=0
said_head=
if [ "${hn:-0}" -gt 0 ]; then
  names=$(i=0; while [ "$i" -lt "$hn" ]; do sb_get "$SB_CFG" "proofs.head_checks.$i"; i=$((i + 1)); done)
  wait_s=${SB_CI_WAIT:-3600} poll=${SB_CI_POLL:-30} start_s=${SB_CI_START:-120} t0=$(date +%s) pr_seen=
  [ -z "$now" ] || wait_s=0 start_s=0
  while :; do
    ck=$(sb_ci_checks "$sha") || ck=
    left= failed=
    for n in $(printf '%s\n' "$names" | tr ' ' '\001'); do
      n=$(printf '%s' "$n" | tr '\001' ' ')
      v=$(printf '%s\n' "$ck" | awk -F '\t' -v n="$n" '$2 == n { print $1; exit }')
      case "$v" in ok) ;; fail) failed="$failed${failed:+, }$n" ;; *) left="$left${left:+, }$n" ;; esac
    done
    [ -z "$failed" ] || no "the check $failed failed on $(short "$sha") itself (proofs.head_checks)"
    [ -n "$left" ] || break
    # No check at all on SHA, and no open pull request for its branch: nothing will start one.
    if [ -z "$ck" ] && [ -z "$pr_seen" ] && [ $(( $(date +%s) - t0 )) -ge "$start_s" ]; then
      br=$(git -C "$SB_ROOT" for-each-ref --format='%(refname:short)' --points-at "$sha" refs/heads 2>/dev/null | head -n 1)
      [ -n "$br" ] || br=$(git -C "$SB_ROOT" symbolic-ref -q --short HEAD 2>/dev/null)
      _ps=; [ -z "$br" ] || _ps=$("${SB_GH:-gh}" pr view "$br" --json state 2>/dev/null | sb_flatten | sb_get_stdin state 2>/dev/null)
      [ "$_ps" = OPEN ] || no "no check has started on $(short "$sha") after ${start_s}s, and its branch${br:+ $br} has no open pull request, so the check $left may never run there (a CI that runs on pull requests and on pushes to the default branch only); open its pull request (ship-gate.sh opens one) and ask again"
      pr_seen=1
    fi
    [ $(( $(date +%s) - t0 )) -lt "$wait_s" ] || no "the check $left had not passed on $(short "$sha") after ${wait_s}s (proofs.head_checks)"
    sleep "$poll"
  done
  said_head="; $(printf '%s\n' "$names" | awk 'NF { printf "%s%s", (n++ ? ", " : ""), $0 }') passed on $(short "$sha") itself"
fi

echo "ci-tested: $(short "$sha") takes the green CI run on $(short "$tested") ($tn check(s)): only files proofs.docs_only covers changed since$said_head"
echo "ciline: green on $(short "$tested"), $tn check(s)${turl:+: $turl}; docs only since, shipped at $(short "$sha")$said_head"

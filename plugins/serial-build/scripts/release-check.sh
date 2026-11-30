#!/bin/sh
# release-check.sh: whether a project may be released now, and its release notes. A release
# (a v* tag on main, which a release workflow promotes to production) must carry only accepted
# work, so it is refused while a gate shipped since the last release has no acceptance on record,
# or a gate is still in flight in this project.
#
# It is self-contained (POSIX sh, awk and git, no other plugin file) because it is copied into
# each project: a release workflow runs in GitHub Actions, where the plugin is not installed.
#
#   sh release-check.sh <previous-tag | none> [--allow-active] [project-dir]
#   sh release-check.sh --install [project-dir]   copy this file to scripts/serial-build/
#   sh release-check.sh --version
#
# It prints the release notes on stdout: one section per gate shipped since <previous-tag> (every
# shipped gate with "none"), in the order shipped, each with its summary, date, who accepted it and
# their words. Problems go to stderr, one line each.
# Exit 0: ready to release. 1: refused (each reason named): a done entry since the tag with no
# ship-gate checksum, a checksum that no longer matches (edited by hand), or no Accepted line; or
# docs/plan.md holds a gate in flight, whose work may already be on main, unless --allow-active.
# 2: usage (an unknown tag, no ledger).
set -eu

VERSION=1
case "${1:-}" in
  --version) echo "$VERSION"; exit 0 ;;
  --install)
    dir=${2:-.} to=${2:-.}/scripts/serial-build/release-check.sh
    mkdir -p "$dir/scripts/serial-build"
    cmp -s "$0" "$to" || cp "$0" "$to"
    echo "release-check: $to is version $VERSION; commit it so the release workflow can run it."
    exit 0 ;;
  ''|-*) echo "usage: sh release-check.sh <previous-tag | none> [--allow-active] [project-dir] | --install [project-dir] | --version" >&2; exit 2 ;;
esac
since=$1; shift
allow=
[ "${1:-}" = --allow-active ] && { allow=1; shift; }
if [ -n "${1:-}" ]; then
  cd "$1"
else
  while [ ! -f docs/roadmap.md ] && [ ! -f docs/done.md ] && [ "$(pwd -P)" != / ]; do cd ..; done
fi
export LC_ALL=C
[ -f docs/roadmap.md ] || [ -f docs/done.md ] || { echo "release-check: no serial-build ledger (docs/roadmap.md or docs/done.md) here or above" >&2; exit 2; }

# The done record as it stood at the previous release, read from git.
before=
if [ "$since" != none ]; then
  git rev-parse -q --verify "refs/tags/$since" >/dev/null 2>&1 || { echo "release-check: no tag named $since" >&2; exit 2; }
  prefix=$(git rev-parse --show-prefix)
  before=$(git show "$since:./${prefix}docs/done.md" 2>/dev/null | sed -n 's/^## //p') || before=
fi

problems=0
tmpd=$(mktemp -d "${TMPDIR:-/tmp}/sb-release.XXXXXX")
trap 'rm -rf "$tmpd"' EXIT
if [ -f docs/done.md ]; then
  # Each entry as ship-gate.sh checksummed it (blank lines before the marker dropped), with its
  # marker's sum; the same reading as the plugin's canon check.
  awk -v dir="$tmpd" '
    function close_entry() { if (slug != "") printf "%d\t%s\t%s\n", n, slug, (sum == "" ? "none" : sum); slug = ""; sum = ""; held = "" }
    /^## / { close_entry(); n++; slug = substr($0, 4); f = dir "/" n; printf "%s\n", $0 > f; on = 1; next }
    on && /^<!-- ship-gate [0-9-]+ -->$/ { sum = $3; on = 0; close(f); next }
    on && !NF { held = held "\n"; next }
    on { printf "%s%s\n", held, $0 > f; held = ""; next }
    END { close_entry() }' docs/done.md > "$tmpd/index"
  while IFS="$(printf '\t')" read -r k slug sum; do
    if printf '%s\n' "$before" | grep -qxF -- "$slug"; then continue; fi
    e="$tmpd/$k"
    if [ "$sum" = none ]; then
      echo "release-check: $slug has no ship-gate checksum in docs/done.md; only ship-gate.sh writes done entries" >&2; problems=$((problems + 1)); continue
    fi
    if [ "$(cksum < "$e" | awk '{print $1 "-" $2}')" != "$sum" ]; then
      echo "release-check: $slug's done entry changed after ship-gate.sh wrote it" >&2; problems=$((problems + 1)); continue
    fi
    words=$(sed -n 's/^Accepted: //p' "$e" | head -n 1)
    if [ -z "$words" ]; then
      echo "release-check: $slug has no Accepted line, so nobody accepted it" >&2; problems=$((problems + 1)); continue
    fi
    summary=$(sed -n 's/^Summary: //p' "$e" | head -n 1)
    date=$(sed -n 's/^Date: //p' "$e" | head -n 1)
    by=$(sed -n 's/^Accepted by: //p' "$e" | head -n 1)
    printf '## %s%s\n\nShipped %s, accepted by %s: %s\n\n' "$slug" "${summary:+: $summary}" "${date:-on an unrecorded date}" "${by:-the owner}" "$words"
  done < "$tmpd/index"
fi
if [ -f docs/plan.md ] && [ -z "$allow" ]; then
  gate=$(awk '/^# / { print substr($0, 3); exit }' docs/plan.md)
  echo "release-check: the gate ${gate:-in docs/plan.md} is in flight, and its work may already be on main unaccepted; release after it ships, or pass --allow-active once its work is known to be off main or harmless" >&2
  problems=$((problems + 1))
fi
[ "$problems" -eq 0 ] || exit 1
exit 0

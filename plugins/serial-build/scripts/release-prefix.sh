#!/bin/sh
# Which release tags the project uses, for /serial-build:release. A release tag is
# <prefix>v<version>, the prefix being "release.tag_prefix" in .claude/serial-build.json.
# In a repository holding one project it may be left out: plain v* tags. In one holding
# several (a monorepo), every project's releases would share the v* tags, each one's
# version counting on from another's, so the prefix must be chosen first: until the
# config says it, this exits 3 with the question to put to the owner.
#
# Prints "tags: <prefix>v*" and "previous: <newest such tag reachable from HEAD | none>".
# Usage: release-prefix.sh   (from the project's folder)
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
sb_load_config || { printf 'release-prefix: not a serial-build project (no usable .claude/serial-build.json here).%s\n' "$(sb_below_hint)" >&2; exit 1; }
cd "$SB_ROOT" || exit 1
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "release-prefix: not in a git repository; a release is a tag" >&2; exit 1; }

if ! prefix=$(sb_get "$SB_CFG" release.tag_prefix); then
  top=$(git rev-parse --show-toplevel)
  others=$(sb_projects "$top" | awk -v me="$(pwd -P)" -v top="$top/" '{ p = $0; if (p == me) next; if (index(p, top) == 1) p = substr(p, length(top) + 1); printf "%s%s", (n++ ? ", " : ""), p }')
  if [ -n "$others" ]; then
    name=$(basename "$(pwd -P)")
    printf 'release-prefix: this repository holds other serial-build projects (%s), and this one has no "release.tag_prefix" in .claude/serial-build.json, so its releases would share the plain v* tags with theirs. Ask the owner which prefix this project'"'"'s release tags carry: suggest "%s-" (tags such as %s-v0.1.0), or none, keeping the plain v* tags (at most one project of the repository should). Record the answer in .claude/serial-build.json as "release": {"tag_prefix": "<answer>"} ("" for none), written on one line, commit it, and if a release workflow starts on pushed tags, make its tag pattern match <answer>v*.\n' "$others" "$name" "$name" >&2
    exit 3
  fi
  prefix=
fi
case "$prefix" in *[!A-Za-z0-9._/-]*) printf 'release-prefix: "release.tag_prefix" may hold only letters, digits, ".", "_", "/" and "-": %s\n' "$prefix" >&2; exit 1 ;; esac
previous=$(git describe --tags --abbrev=0 --match "${prefix}v*" 2>/dev/null) || previous=none
printf 'tags: %sv*\nprevious: %s\n' "$prefix" "$previous"

#!/bin/sh
# Brings the red lane's tests home from the clones the red-breaker agents worked
# in, and nothing else. Each clone is a repository of its own, outside the
# project (red-guard.sh clone cuts it); whatever an agent did to code there never
# reaches the project, and it does not have to be undone or punished: a finding
# counts only if its test fails here, in the project, where the agent's other
# changes are not (red-file.sh re-runs each).
#
# What comes home from a clone: every file under red.test_paths that the agent
# created or changed, measured against the commit the clone was cut at, whether
# or not the agent committed there. What stays, and is listed after "left in the
# clone:": a tracked file outside the test paths that it changed, and a test it
# deleted. What is never looked at: an untracked file outside the test paths,
# anything the project ignores, and the caches a test run leaves even where the
# project does not ignore them (__pycache__, .pytest_cache, .ruff_cache,
# .mypy_cache, node_modules, .venv, coverage files).
#
# Refuses, copying nothing, when: a folder is not a clone red-guard.sh cut for
# this project at the snapshot's commit; two clones (two lanes of one run)
# wrote the same test file, which voids the run (exit 1); or a test it would
# bring home was itself changed in the project since that commit, which it would
# overwrite (exit 3: settle that file and import again; the clones are kept).
#
# --quarantine DIR salvages a voided run instead: it copies each clone's test
# files into DIR/<clone name>/ (DIR must be outside the project) and records
# nothing. The next run is briefed to judge and extend them; only a clean run's
# tests are ever imported.
#
# After copying, each imported test goes through the project's checks.on_edit
# rules whose paths match it, with SB_FILE set, exactly as an edit would; a rule
# that formats (ruff format, prettier --write) formats it now, before red-file.sh
# fingerprints it, instead of later, which would force a judge run and a re-pin.
# A rule that fails is reported and does not stop the import.
#
# Usage: red-import.sh [CLONE...] [--remove] [--quarantine DIR]   (from the project root)
#   CLONE     a clone's top folder or the project's folder inside it; with none
#             named, every clone of the run that is out (red-guard.sh clones)
#   --remove  delete each clone afterwards
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
usage="red-import: usage: red-import.sh [CLONE...] [--remove] [--quarantine DIR]"
wts= remove= quarantine=
while [ $# -gt 0 ]; do
  case "$1" in
    --remove) remove=1 ;;
    --quarantine) [ $# -ge 2 ] || { echo "$usage" >&2; exit 1; }; quarantine=$2; shift ;;
    *) [ -d "$1" ] || { echo "$usage ($1 is not a folder)" >&2; exit 1; }
       wts="$wts$(cd "$1" && pwd -P)
" ;;
  esac
  shift
done

sb_load_config || { echo "red-import: no usable .claude/serial-build.json" >&2; exit 1; }
[ "$(sb_count "$SB_CFG" red.test_paths)" -gt 0 ] || { echo "red-import: no red.test_paths in .claude/serial-build.json" >&2; exit 1; }
cd "$SB_ROOT" || exit 1
here=$(pwd -P)
prefix=$(git rev-parse --show-prefix)
snap="$(sb_state_dir)/red-snapshot"
[ -n "$wts" ] || wts=$(sh "$SB_SCRIPTS/red-guard.sh" clones 2>/dev/null)
[ -n "$wts" ] || { echo "$usage (no clone was named and the run that is out has none)" >&2; exit 1; }
was=
if [ -z "$quarantine" ]; then
  [ -f "$snap" ] || { echo "red-import: no red-guard snapshot, so no red run is out to import from" >&2; exit 1; }
  was=$(head -n 1 "$snap")
else
  mkdir -p "$quarantine" && quarantine=$(cd "$quarantine" && pwd -P) || { echo "red-import: cannot make $quarantine" >&2; exit 1; }
  case "$quarantine/" in "$here"/*) echo "red-import: the quarantine folder must be outside the project: $quarantine" >&2; exit 1 ;; esac
fi

# Each clone, by its top folder, checked to be one red-guard.sh cut for this project.
tops=
while IFS= read -r wt; do
  [ -n "$wt" ] || continue
  ctop=$(sb_red_clone "$wt") || { echo "red-import: $wt is not a clone red-guard.sh cut for a red-breaker agent" >&2; exit 1; }
  [ "$(sed -n 1p "$ctop/.git/$SB_CLONE_MARK")" = "$here" ] || { echo "red-import: the clone $ctop was cut for another project ($(sed -n 1p "$ctop/.git/$SB_CLONE_MARK")), not this one" >&2; exit 1; }
  cut=$(sed -n 2p "$ctop/.git/$SB_CLONE_MARK")
  if [ -z "$quarantine" ] && [ "$cut" != "$was" ]; then
    echo "red-import: the clone $ctop was cut at $cut, not the snapshot's $was, so it belongs to another run; drop it, or drop this run with red-guard.sh abort" >&2
    exit 1
  fi
  [ -d "$ctop/${prefix%/}" ] || { echo "red-import: the clone $ctop has no $prefix" >&2; exit 1; }
  printf '%s\n' "$tops" | grep -qxF -- "$ctop" || tops="$tops$ctop
"
done <<EOF
$wts
EOF

# changed_in CLONE: "T<TAB>path" for each tracked file of the project that
# differs there from the commit it was cut at, "U<TAB>path" for each untracked
# file git does not ignore; caches dropped from both.
changed_in() {
  _p="$1/${prefix%/}"; _p=${_p%/}
  _c=$(sed -n 2p "$1/.git/$SB_CLONE_MARK")
  (cd "$_p" && git -c core.quotePath=false diff --no-renames --name-only -z --relative "$_c" -- . 2>/dev/null) | tr '\0' '\n' | sed '/^$/d' | sb_drop_caches | sed 's/^/T	/'
  (cd "$_p" && git -c core.quotePath=false ls-files -z --others --exclude-standard -- . 2>/dev/null) | tr '\0' '\n' | sed '/^$/d' | sb_drop_caches | sed 's/^/U	/'
}

TAB=$(printf '\t')
plan= leftover=
while IFS= read -r ctop; do
  [ -n "$ctop" ] || continue
  proj="$ctop/${prefix%/}"; proj=${proj%/}
  while IFS="$TAB" read -r kind f; do
    [ -n "$f" ] || continue
    if ! sb_match_any "$f" "$SB_CFG" red.test_paths; then
      [ "$kind" = T ] && leftover="$leftover  $f changed, and it is not a test (in $ctop)
"
    elif [ ! -f "$proj/$f" ]; then
      leftover="$leftover  $f, a test, was deleted (in $ctop)
"
    else
      plan="$plan$f	$proj	$ctop
"
    fi
  done <<EOF
$(changed_in "$ctop")
EOF
done <<EOF
$tops
EOF

remove_all() {
  [ -n "$remove" ] || return 0
  printf '%s' "$tops" | while IFS= read -r ctop; do
    [ -f "$ctop/.git/$SB_CLONE_MARK" ] && rm -rf "$ctop" && echo "red-import: removed the clone $ctop"
    rmdir "$(dirname "$ctop")" 2>/dev/null
  done
}
say_leftover() {
  [ -z "$leftover" ] || printf 'red-import: left in the clone: the red lane brings home only tests, and each finding is re-run here, where these changes are not:\n%s' "$leftover"
}

if [ -n "$quarantine" ]; then
  printf '%s' "$plan" | while IFS="$TAB" read -r f proj ctop; do
    [ -n "$f" ] || continue
    d="$quarantine/$(basename "$ctop")"
    mkdir -p "$d/$(dirname "$f")" && cp "$proj/$f" "$d/$f"
  done
  printf 'red-import: quarantined, not imported; nothing is recorded. The tests are in %s:\n%s' "$quarantine" "$(printf '%s' "$plan" | cut -f 1)"
  echo
  remove_all
  exit 0
fi

collide=$(printf '%s' "$plan" | cut -f 1 | LC_ALL=C sort | uniq -d)
if [ -n "$collide" ]; then
  printf 'red-import: the red run is void; nothing was copied. Two lanes wrote the same test file, so one would overwrite the other; give each lane its own test file names:\n%s\n' "$(printf '%s\n' "$collide" | sed 's/$/ was written by two lanes/')" >&2
  exit 1
fi
# A test the project itself changed since the cut would be overwritten unseen.
clash=$(printf '%s' "$plan" | while IFS="$TAB" read -r f proj ctop; do
  [ -n "$f" ] && [ -f "$SB_ROOT/$f" ] || continue
  cmp -s "$proj/$f" "$SB_ROOT/$f" && continue
  [ "$(git hash-object "$SB_ROOT/$f")" = "$(git rev-parse -q --verify "$was:./$f" 2>/dev/null)" ] && continue
  printf '  %s\n' "$f"
done)
if [ -n "$clash" ]; then
  printf 'red-import: nothing was copied: these test files were changed in the project after the run was cut, and the agent'"'"'s copy would overwrite them. Commit, move, or restore each, then import again (the clones are kept):\n%s\n' "$clash" >&2
  exit 3
fi
printf '%s' "$plan" | while IFS="$TAB" read -r f proj ctop; do
  [ -n "$f" ] || continue
  mkdir -p "$SB_ROOT/$(dirname "$f")"
  cp "$proj/$f" "$SB_ROOT/$f"
done
# The project's on-edit rules, as an edit of each imported test would run them.
# A rule that changes any tracked file but the imported tests (an eslint --fix
# of the whole tree, a regenerate) is refused: nothing would check that change.
nontest() {
  sb_tracked_changes | while IFS= read -r f; do
    [ -n "$f" ] || continue
    printf '%s' "$plan" | cut -f 1 | grep -qxF -- "$f" && continue
    printf '%s %s\n' "$f" "$(sb_sum "$f")"
  done
}
before=$(nontest)
nrules=$(sb_count "$SB_CFG" checks.on_edit)
fmt=$(mktemp "${TMPDIR:-/tmp}/sb-import.XXXXXX") || exit 1
printf '%s' "$plan" | cut -f 1 | while IFS= read -r f; do
  [ -n "$f" ] || continue
  r=0
  while [ "$r" -lt "$nrules" ]; do
    run=$(sb_get "$SB_CFG" "checks.on_edit.$r.run") || { r=$((r + 1)); continue; }
    name=$(sb_get "$SB_CFG" "checks.on_edit.$r.name") || name=$run
    if printf '%s\n' "$f" | sb_filter "$SB_CFG" "checks.on_edit.$r.paths" | grep -q .; then
      if ! (cd "$SB_ROOT" && SB_FILE=$f sh -c "$run") > "$fmt" 2>&1; then
        printf 'red-import: note: the on-edit rule "%s" fails on %s (the test is imported as the agent wrote it):\n%s\n' "$name" "$f" "$(tail -n 5 "$fmt" | sed 's/^/    /')"
      fi
    fi
    r=$((r + 1))
  done
done
rm -f "$fmt"
after=$(nontest)
if [ "$before" != "$after" ]; then
  printf 'red-import: an on-edit rule run on the imported tests changed other files, which nothing would check; restore them and narrow the rule to the file it is given (SB_FILE):\n%s\n' "$(printf '%s\n%s\n' "$before" "$after" | LC_ALL=C sort | uniq -u | cut -d ' ' -f 1 | LC_ALL=C sort -u | sed 's/^/  /')" >&2
  exit 1
fi
say_leftover
printf 'red-import: copied only test files.\nimported:\n%s' "$(printf '%s' "$plan" | cut -f 1)"
echo
remove_all
exit 0

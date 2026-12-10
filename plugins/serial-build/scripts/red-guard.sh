#!/bin/sh
# Where the red-breaker agent works, and which commit its run is a verdict on.
# The agent works in a clone of the repository (git clone --local), cut at the
# gate's commit in a folder outside the project, with a .git of its own. So
# nothing it does can reach the project's .git, and nothing another session does
# in the project while it runs (a branch, a worktree, an upstream, a commit on
# another branch, a commit for another project of the same repository, a test
# run that writes caches) can void its run. Nobody is kept out of the checkout:
# there is no lock. red-import.sh brings home only the tests it wrote.
#
#   snapshot  refuses unless the project's work is committed (the clone is cut
#             from the last commit, so uncommitted work would go unattacked; a
#             tool's cache the project does not ignore is not work) and
#             no earlier run is still out. Records the commit: the run is a
#             verdict on that commit and no other. --wait [seconds] is accepted
#             and waits for nothing: no file in the project is watched now.
#   clone [NAME]
#             cuts one agent's clone of the whole repository at the snapshot's
#             commit (one per lane; NAME defaults to "run") and prints the
#             project's folder inside it, which is where that agent works; asked
#             again for the same NAME, it prints the same folder. The
#             clone has no remote, so it cannot push back. It gets the untracked
#             files the tests need, by the rule Claude Code uses for a worktree:
#             every ignored file a .worktreeinclude names is copied, and every
#             folder worktree.symlinkDirectories names in .claude/settings.json
#             (the project's, and the repository top's) is linked.
#   verify    says where the project stands against the snapshot's commit, and
#             voids nothing. It looks only at files git tracks: after "moved:" it
#             lists each tracked file of the project, outside docs/ and the test
#             paths, whose content now differs from that commit (committed since,
#             or edited and not committed). Those are what the run did not
#             attack as they now are; red-file.sh files such a run as a partial
#             run. A commit that changed only docs/, or only another folder of
#             the repository, moves nothing. An untracked file, ignored or not
#             (.pytest_cache, __pycache__, node_modules, a .env), is never looked
#             at. Exit 1 only when there is no snapshot.
#   clones    lists the folders of the clones cut for the run that is out.
#   abort     drops the run that is out: its snapshot and its clones. For a run
#             that hung, or one a crashed session left behind.
#
# The clones live under the plugin's state folder in the temp directory
# (<temp>/serial-build-<uid>/<project key>/red-clones/<NAME>), never in the
# project. red-import.sh --remove deletes each after its tests are home, and
# abort deletes whatever is left.
#
# Residual gap: an agent that writes an untracked or ignored file straight into
# the project (it is told its clone's path, and the fence refuses its writes
# anywhere else, but the fence is advisory) is not seen here, by the owner's
# choice of 2026-12-10 that such files never void a run. A tracked file it
# changed there is listed under "moved:" like anyone else's edit.
# Usage: red-guard.sh snapshot | clone [NAME] | verify | clones | abort    (from the project root)
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
mode=${1:-}
refuse() { printf 'red-guard: %s\n' "$1" >&2; exit 1; }

if ! sb_load_config; then
  refuse "no usable .claude/serial-build.json in $SB_ROOT; the red lane needs its red.test_paths"
fi
if [ "$(sb_count "$SB_CFG" red.test_paths)" -eq 0 ]; then
  refuse ".claude/serial-build.json has no red.test_paths; the red lane cannot tell a test from the code under test"
fi
git -C "$SB_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || refuse "$SB_ROOT is not in a git work tree"
cd "$SB_ROOT" || exit 1
state=$(sb_state_dir)
snap="$state/red-snapshot"
clones="$state/red-clones"
common=$(cd "$(git rev-parse --git-common-dir)" && pwd -P)
top=$(git rev-parse --show-toplevel)
prefix=$(git rev-parse --show-prefix)
head_of() { git rev-parse -q --verify HEAD 2>/dev/null || echo none; }
# The lock an older version took is nothing now; one it left behind is removed.
if oldlock=$(sb_red_lock); then rm -f "$oldlock"; fi

# drop_clones: deletes every clone of the run that is out. Only a folder that
# carries the clone's marker is ever deleted.
drop_clones() {
  for _c in "$clones"/*; do
    [ -f "$_c/.git/$SB_CLONE_MARK" ] && rm -rf "$_c"
  done
  rmdir "$clones" 2>/dev/null
  return 0
}
# list_clones: the top folder of each clone of the run that is out.
list_clones() {
  for _c in "$clones"/*; do
    [ -f "$_c/.git/$SB_CLONE_MARK" ] && printf '%s\n' "$_c"
  done
  return 0
}

case "$mode" in
  snapshot)
    if [ -f "$snap" ]; then
      refuse "a red run is already out, cut from $(head -n 1 "$snap"); file it (red-file.sh) or drop it (red-guard.sh abort) before a new snapshot, or its tests would never come home"
    fi
    was=$(head_of)
    [ "$was" != none ] || refuse "the project has no commit yet; the red-breaker agent attacks a clone cut from the last commit"
    dirty=$(sb_changed_files | sb_drop_caches)
    if [ -n "$dirty" ]; then
      printf 'red-guard: commit the gate'"'"'s work first. The red-breaker agent attacks a clone cut from the last commit, so these uncommitted changes would go unattacked:\n%s\n' "$dirty" >&2
      exit 1
    fi
    drop_clones
    printf '%s\n' "$was" > "$snap"
    # Once per project: says that red tests of gates already shipped are ordinary tests now.
    sh "$SB_SCRIPTS/red-pins.sh" migrate
    echo "red-guard: snapshot at $was. The run is a verdict on that commit; cut each agent's clone with red-brief.sh (or red-guard.sh clone)."
    echo "red-guard: nobody is kept out of the project while it runs: what changes here meanwhile is named when the run is filed, never a reason to throw it away."
    ;;
  clone)
    [ -f "$snap" ] || refuse "no snapshot; run 'red-guard.sh snapshot' first, so the clone is cut at a recorded commit"
    was=$(head -n 1 "$snap")
    name=${2:-run}
    case "$name" in *[!A-Za-z0-9_.-]*|.*|'') refuse "a clone's name is letters, digits, dots, hyphens and underscores: $name" ;; esac
    dir="$clones/$name"
    there="$dir/${prefix%/}"; there=${there%/}
    # Asked again for the same name (a brief written twice), the clone already cut is named again.
    if [ -f "$dir/.git/$SB_CLONE_MARK" ] && [ -d "$there" ]; then printf '%s\n' "$there"; exit 0; fi
    [ ! -e "$dir" ] || refuse "$dir exists and is not a clone this script cut; remove it, or drop the run with red-guard.sh abort"
    mkdir -p "$clones" || refuse "cannot make $clones"
    sb_outside_project "$dir" || refuse "the clone would land inside the project or its repository ($dir); point TMPDIR outside it"
    # Cloned from the repository's own .git, so a project that is itself a
    # linked worktree is cloned the same way.
    git clone -q --local --no-checkout "$common" "$dir" 2>/dev/null || refuse "could not clone $common into $dir"
    if ! git -C "$dir" checkout -q --detach "$was" 2>/dev/null; then
      rm -rf "$dir"; refuse "the clone has no commit $was to check out"
    fi
    git -C "$dir" remote remove origin 2>/dev/null
    # What the project ignores outside its .gitignore files is ignored there too.
    [ -f "$common/info/exclude" ] && mkdir -p "$dir/.git/info" && cp "$common/info/exclude" "$dir/.git/info/exclude"
    printf '%s\n%s\n' "$(pwd -P)" "$was" > "$dir/.git/$SB_CLONE_MARK"
    # Ignored files a .worktreeinclude names, copied; never one git tracks.
    (cd "$top" && git -c core.quotePath=false ls-files -z --others --ignored --exclude-per-directory=.worktreeinclude 2>/dev/null) |
      tr '\0' '\n' | sed '/^$/d' | while IFS= read -r f; do
        (cd "$top" && git check-ignore -q -- "$f") || continue
        [ -f "$top/$f" ] && [ ! -e "$dir/$f" ] || continue
        mkdir -p "$dir/$(dirname "$f")" && cp -p "$top/$f" "$dir/$f"
      done
    # Dependency folders, linked: the project's settings, then the repository top's.
    for pair in "$SB_ROOT|$there" "$top|$dir"; do
      from=${pair%%|*} to=${pair#*|}
      [ -f "$from/.claude/settings.json" ] || continue
      links=$(sb_flatten < "$from/.claude/settings.json" 2>/dev/null) || continue
      k=0 m=$(sb_count "$links" worktree.symlinkDirectories)
      while [ "$k" -lt "$m" ]; do
        d=$(sb_get "$links" "worktree.symlinkDirectories.$k")
        if [ -n "$d" ] && [ -e "$from/$d" ] && [ ! -e "$to/$d" ] && [ ! -L "$to/$d" ]; then
          mkdir -p "$(dirname "$to/$d")" && ln -s "$from/$d" "$to/$d"
          # A link is not the folder a ".venv/" ignore rule names, so the clone ignores it by path.
          rel=${to#"$dir"}; rel=${rel#/}
          mkdir -p "$dir/.git/info" && printf '/%s\n' "${rel:+$rel/}$d" >> "$dir/.git/info/exclude"
        fi
        k=$((k + 1))
      done
      [ "$SB_ROOT" = "$top" ] && break
    done
    [ -d "$there" ] || { rm -rf "$dir"; refuse "the commit $was has no folder ${prefix:-.} for the project"; }
    printf '%s\n' "$there"
    ;;
  clones)
    list_clones
    ;;
  abort)
    drop_clones
    rm -f "$snap"
    echo "red-guard: the red run is dropped, and its clones with it; take a new snapshot before the next run."
    ;;
  verify)
    [ -f "$snap" ] || refuse "no snapshot, so no red run is out; run 'red-guard.sh snapshot' before the red-breaker agent"
    was=$(head -n 1 "$snap")
    now=$(head_of)
    git cat-file -e "$was^{commit}" 2>/dev/null || refuse "the snapshot's commit $was is not in this repository any more, so nothing can be compared with it; drop the run with red-guard.sh abort"
    all=$(sb_tracked_changes "$was" | grep -v '^docs/')
    tests=$(printf '%s\n' "$all" | sb_filter "$SB_CFG" red.test_paths)
    moved=$(printf '%s\n' "$all" | sed '/^$/d' | grep -vxF -e "${tests:-}" -e '' 2>/dev/null)
    [ -z "$tests" ] && moved=$(printf '%s\n' "$all" | sed '/^$/d')
    printf 'red-guard: the run was cut from %s; the project is at %s.\n' "$was" "$now"
    if [ -z "$moved" ]; then
      echo "red-guard: no tracked file of the project outside docs/ and the test paths differs from that commit, so the run attacked the code that is here."
    else
      printf 'red-guard: these tracked files of the project differ from that commit, so the run did not attack them as they are now (it is not void: red-file.sh files it as a partial run, and the run after it attacks them):\nmoved:\n%s\n' "$moved"
    fi
    ;;
  *)
    echo "usage: red-guard.sh snapshot | clone [NAME] | verify | clones | abort" >&2
    exit 2
    ;;
esac

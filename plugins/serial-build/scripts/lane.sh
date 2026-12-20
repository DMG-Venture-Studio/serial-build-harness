#!/bin/sh
# One gate in a clone of its own, beside the others in flight. A project that builds several
# gates at once ("lanes" in its config, lib.sh sb_lanes_on) gives each gate a lane: a clone of the
# repository's origin, outside the repository, in which the driver (advance.sh) works on that
# gate and no other, from its plan to its ship. lanes.sh starts one for every gate that is ready.
#
#   lane.sh <gate> [--plan] [--dry-run] [-- <driver arguments, such as --until <gate> --budget 10>]
#   lane.sh --where <gate>     prints the folder the gate's clone is, or would be, in
#   lane.sh --ledger <gate>    prints what this checkout's ledger makes of the gate, in one line:
#                              shipped | absent | waits <gates> | ready | one-line
#
# 1. The gate is judged first, on this checkout's ledger, and nothing is made for one that has
#    shipped, is no gate of the roadmap, or depends on a gate that has not shipped (lib.sh
#    sb_gate_unshipped: the first sentence of its "Depends on:"). --plan lets the last one start
#    all the same: its plan is drafted and reviewed ahead, and the driver then says waits where
#    the plan would be approved, as next-step.sh has it.
# 2. Its clone is <lanes>/<gate> (<lanes>/<the project's folder>/<gate> for a project in a
#    subfolder of its repository), <lanes> being SB_LANES, else "lanes.dir" in the config (from
#    the repository's top when relative), else the folder beside the repository named after it
#    with "-lanes". It is cloned from the repository's origin, so it pushes where this checkout
#    does, and it must lie outside every checkout. A file .metadata_never_index at its top keeps
#    macOS's Spotlight from indexing it (git ignores the file there). Run again for the same gate, the command goes
#    on in that clone; a folder there that is not a clone of the same origin is refused.
# 3. A new clone is set up once: with "lanes.setup" when the config names it (a command run in
#    the project's folder of the clone, for a project whose every checkout has stacks of its
#    own), else by the rule every other clone of the plugin gets (lib.sh sb_seed_checkout: the
#    ignored files a .worktreeinclude names are copied, the folders worktree.symlinkDirectories
#    names are linked).
# 4. Before the driver runs, the clone takes what origin has gained since (another lane's ship):
#    a merge, never a rebase, since the plan's marks name commits. Nothing is merged into a tree
#    with uncommitted work; a merge that conflicts is undone and stops the lane (exit 1), for a
#    person or a session to settle in the clone, unless every conflicted file is one the config
#    lists under "generated": those are taken as the lane had them, rebuilt with their entries'
#    "regenerate" commands, and the merge is committed (a failing command stops it as before).
#    What the merge changed outside docs/ makes the demo marks and the recorded pass of the
#    proofs stale, and the red verdict is recomputed, by the rules that already hold, so a lane
#    that lands second is checked again on what it lands on.
# 5. The driver runs there with SB_GATE set to the gate (next-step.sh then works on that gate,
#    whether or not it is the roadmap's first), with the arguments after "--". Without --until or
#    --max-steps among them it is given --max-steps 200. Its sessions are given this plugin with
#    --plugin-dir (added to SB_CLAUDE_ARGS), since a clone is a folder Claude Code has no
#    project-scope install for. A standing order is the owner's to give:
#    pass --until <gate> --said "<their words>" on their word, as to advance.sh.
#
# Exit 0: the gate has shipped (it has an entry in the clone's done record); the last line says
# whether origin has it yet, which is what a gate depending on it waits for. 2: the driver
# stopped for the owner. 3: nothing to run now (it waits on a gate that has not shipped, or a
# draft is being written). 1: refused, or stopped for any other reason.
# Run from the project. --dry-run says what would be made and run, and makes nothing.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
refuse() { printf 'lane: %s\n' "$1" >&2; exit "${2:-1}"; }
usage() { refuse 'usage: lane.sh <gate> [--plan] [--dry-run] [-- <driver arguments>] | --where <gate> | --ledger <gate>'; }
mode=run gate= plan= dry=
while [ $# -gt 0 ]; do
  case "$1" in
    --where|--ledger) mode=${1#--}; [ $# -ge 2 ] || usage; gate=$2; shift ;;
    --plan) plan=1 ;;
    --dry-run) dry=1 ;;
    --) shift; break ;;
    -*) usage ;;
    *) [ -z "$gate" ] || usage; gate=$1 ;;
  esac
  shift
done
[ -n "$gate" ] || usage
case "$gate" in *[!a-z0-9-]*|-*) refuse "\"$gate\" is no gate's slug: lowercase letters, digits and hyphens" ;; esac
sb_load_config || refuse "no .claude/serial-build.json here (or it is switched off, or not JSON), so this is not a serial-build project.$(sb_below_hint)"
cd "$SB_ROOT" || exit 1
SB_ROOT=$(pwd -P)

# ledger: what the ledger of the project at SB_ROOT makes of the gate.
ledger() {
  if sb_gate_shipped "$gate"; then echo shipped; return 0; fi
  sb_roadmap_gate "$gate" || { echo absent; return 0; }
  _rv=$(sb_roadmap_view)
  grep -qxF -- "### $gate" "$_rv" 2>/dev/null || { echo one-line; return 0; }
  _left=$(sb_gate_unshipped "$gate" | tr '\n' ' ' | sed 's/ $//')
  if [ -n "$_left" ]; then echo "waits $_left"; else echo ready; fi
}
if [ "$mode" = ledger ]; then ledger; exit 0; fi
# ledger_in DIR: the same, asked of the project folder DIR (a clone's), with nothing of this
# shell pointing its scripts at another project or gate.
ledger_in() { (cd "$1" && unset SB_PROJECT SB_AT SB_GATE && sh "$SB_PLUGIN/scripts/lane.sh" --ledger "$gate" 2>/dev/null); }

sb_lanes_on || refuse "this project builds one gate at a time: a lane needs \"lanes\": {} in .claude/serial-build.json, with \"ledger\": {\"layout\": \"files\"} (check-config.sh says what each switches on)"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || refuse "$SB_ROOT is not in a git work tree"
top=$(cd "$(git rev-parse --show-toplevel)" && pwd -P)
prefix=$(git rev-parse --show-prefix); prefix=${prefix%/}
lanes=${SB_LANES:-}
[ -n "$lanes" ] || lanes=$(sb_get "$SB_CFG" lanes.dir 2>/dev/null) || lanes=
[ -n "$lanes" ] || lanes="${top%/*}/${top##*/}-lanes"
case "$lanes" in /*) ;; *) lanes="$top/$lanes" ;; esac
# A relative "lanes.dir" is read from the repository's top, so ".." is how it names a folder
# outside it: resolved before the folder is compared with the checkout.
lanes=$(sb_abs_path "$lanes")
folder="$lanes${prefix:+/$prefix}/$gate"
inside="$folder${prefix:+/$prefix}"
if [ "$mode" = where ]; then printf '%s\n' "$inside"; exit 0; fi

# 1. The gate, on this checkout's ledger.
said=$(ledger)
case "$said" in
  shipped) refuse "$gate has shipped already: it has an entry in $(sb_done_file "$gate")" ;;
  absent) refuse "$gate is no gate of $(sb_roadmap_file), written out or as a Later line" ;;
  waits\ *) [ -n "$plan" ] || refuse "$gate depends on $(printf '%s' "${said#waits }" | sed 's/ /, /g'), not shipped yet, and a gate starts only when every gate its \"Depends on:\" names has shipped; --plan drafts its plan ahead meanwhile" 3 ;;
esac

# 2. Its clone.
origin=$(git -C "$top" remote get-url origin 2>/dev/null) || origin=
[ -n "$origin" ] || refuse "this repository has no origin to clone the lane from: a lane pushes where this checkout does"
case "$folder/" in "$top"/*) refuse "$folder is inside this repository; set SB_LANES, or \"lanes.dir\" in the config, to a folder outside it" ;; esac
if [ -e "$folder" ]; then
  own=$(cd "$folder" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null) || own=
  [ -n "$own" ] && [ "$(cd "$own" && pwd -P)" = "$(cd "$folder" && pwd -P)" ] && [ "$(git -C "$folder" remote get-url origin 2>/dev/null)" = "$origin" ] \
    || refuse "$folder is there and is not a clone of $origin: move it, or set SB_LANES"
  [ -n "$dry" ] || printf 'lane %s: going on in %s\n' "$gate" "$folder"
else
  above=$folder
  while [ ! -d "$above" ]; do above=${above%/*}; [ -n "$above" ] || above=/; done
  enclosing=$(git -C "$above" rev-parse --show-toplevel 2>/dev/null) || enclosing=
  [ -z "$enclosing" ] || refuse "$folder would be inside the git checkout $enclosing; set SB_LANES, or \"lanes.dir\" in the config, to a folder outside every checkout"
fi
setup=$(sb_get "$SB_CFG" lanes.setup 2>/dev/null) || setup=
# The driver's arguments: a run with no order and no limit of its own is given a limit a whole
# gate fits in (a plain advance.sh stops after 12 steps).
limit='--max-steps 200'
for a in "$@"; do case "$a" in --until|--max-steps) limit= ;; esac; done
if [ -n "$dry" ]; then
  if [ -d "$folder" ]; then printf 'lane %s: would go on in %s\n' "$gate" "$folder"
  else printf 'lane %s: would clone %s into %s and set it up with %s\n' "$gate" "$origin" "$folder" "${setup:-the files .worktreeinclude names and the folders worktree.symlinkDirectories names}"; fi
  printf 'lane %s: would run there, with SB_GATE=%s: advance.sh %s%s\n' "$gate" "$gate" "$limit" "$([ $# -eq 0 ] || printf ' %s' "$@")"
  exit 0
fi
if [ ! -e "$folder" ]; then
  mkdir -p "${folder%/*}" || refuse "could not make ${folder%/*}"
  git clone -q --reference-if-able "$top" --dissociate "$origin" "$folder" 2>/dev/null \
    || refuse "git could not clone $origin into $folder"
  # macOS's Spotlight indexes every new folder, and a clone with its dependencies is a great
  # many files: this file at the clone's top keeps it out, and git is told to ignore it there.
  : > "$folder/.metadata_never_index" && printf '/.metadata_never_index\n' >> "$folder/.git/info/exclude"
  printf 'lane %s: cloned %s into %s\n' "$gate" "$origin" "$folder"
fi
[ -d "$inside" ] && [ -f "$inside/.claude/serial-build.json" ] \
  || refuse "$folder has no serial-build project at ${prefix:-its top}, so origin does not hold this project yet: push it first"

# The variables "lanes.env_drop" names are unset for the setup and the driver, so a clone never
# inherits another checkout's database, ports or paths from the shell the lane was started in.
drop= _i=0 _n=$(sb_count "$SB_CFG" lanes.env_drop 2>/dev/null) || _n=0
while [ "$_i" -lt "${_n:-0}" ]; do
  _v=$(sb_get "$SB_CFG" "lanes.env_drop.$_i" 2>/dev/null) || _v=; _i=$((_i + 1))
  case "$_v" in ''|[0-9]*|*[!A-Za-z0-9_]*) ;; *) drop="$drop $_v" ;; esac
done

# 3. Set up once; the marker is in the clone's own git folder.
marker="$folder/.git/serial-build-lane-setup"
if [ ! -f "$marker" ]; then
  if [ -n "$setup" ]; then
    printf 'lane %s: setting the clone up: %s\n' "$gate" "$setup"
    (cd "$inside" && unset SB_PROJECT SB_AT SB_GATE $drop && sh -c "$setup") || refuse "the lane's setup (\"lanes.setup\": $setup) failed in $inside"
  else
    sb_seed_checkout "$top" "$folder" "$inside"
  fi
  : > "$marker"
fi

# 4. What origin has gained since: merged in, when the tree holds nothing uncommitted.
# regen_merge: the merge in the clone stopped on conflicts. When every conflicted file is one the
# config lists under "generated" (every ship rewrites the same index, so every lane's catch-up
# merge conflicts in it), each is taken as this lane had it, the "regenerate" command of each
# entry they match is run once in the clone's project folder (in the order listed), every tracked
# file then changed is staged, and the merge is committed. Status 1, with a line saying why, when
# a conflicted file is not a generated one, a regenerate command fails, or the commit is refused;
# the caller then undoes the merge as before.
regen_merge() {
  _rm_all=$(git -C "$folder" diff --name-only --diff-filter=U 2>/dev/null)
  _rm_files= _rm_cmds= _rm_i=0 _rm_n=$(sb_count "$SB_CFG" generated 2>/dev/null) || _rm_n=0
  [ "${_rm_n:-0}" -gt 0 ] || return 1
  for _rm_f in $_rm_all; do
    case "$_rm_f" in "${prefix:+$prefix/}"*) _rm_p=${_rm_f#"${prefix:+$prefix/}"} ;; *) return 1 ;; esac
    sb_generated "$_rm_p" || return 1
    _rm_files="$_rm_files $_rm_p"
  done
  while [ "$_rm_i" -lt "$_rm_n" ]; do
    _rm_g=$(sb_get "$SB_CFG" "generated.$_rm_i.path" 2>/dev/null) || _rm_g=
    _rm_r=$(sb_get "$SB_CFG" "generated.$_rm_i.regenerate" 2>/dev/null) || _rm_r=
    _rm_i=$((_rm_i + 1))
    [ -n "$_rm_g" ] || continue
    _rm_hit=
    for _rm_p in $_rm_files; do sb_match "$_rm_p" "$_rm_g" && _rm_hit=1; done
    [ -n "$_rm_hit" ] || continue
    [ -n "$_rm_r" ] || { printf 'lane %s: the merge conflicts only in generated files, but "%s" has no "regenerate" command to rebuild it with\n' "$gate" "$_rm_g"; return 1; }
    printf '%s\n' "$_rm_cmds" | grep -qxF -- "$_rm_r" || _rm_cmds="$_rm_cmds$_rm_r
"
  done
  # shellcheck disable=SC2086
  (cd "$inside" && git checkout -q --ours -- $_rm_files && git add -- $_rm_files) >/dev/null 2>&1 || return 1
  _rm_bad=$(printf '%s' "$_rm_cmds" | while IFS= read -r _rm_r; do
    [ -n "$_rm_r" ] || continue
    (cd "$inside" && unset SB_PROJECT SB_AT SB_GATE $drop && sh -c "$_rm_r") >/dev/null 2>&1 < /dev/null || { printf '%s\n' "$_rm_r"; exit 0; }
  done)
  if [ -n "$_rm_bad" ]; then
    printf 'lane %s: the merge conflicts only in generated files (%s), but their regenerate command failed: %s\n' "$gate" "${_rm_files# }" "$_rm_bad"; return 1
  fi
  (cd "$inside" && git add -u -- .) >/dev/null 2>&1 || return 1
  [ -z "$(git -C "$folder" diff --name-only --diff-filter=U 2>/dev/null)" ] || return 1
  if ! _rm_o=$(git -C "$folder" commit -q --no-edit 2>&1); then
    printf 'lane %s: the generated files were rebuilt, but the merge commit was refused: %s\n' "$gate" "$(printf '%s\n' "$_rm_o" | grep -v '^[[:space:]]*$' | tail -n 3 | tr '\n' ' ' | sed 's/ $//')"; return 1
  fi
  printf 'lane %s: the merge conflicted only in generated files (%s): each was taken as the lane had it and rebuilt (%s), and the merge committed\n' "$gate" "${_rm_files# }" "$(printf '%s' "$_rm_cmds" | sed '/^$/d' | tr '\n' ';' | sed 's/;$//; s/;/; /g')"
}
take_origin() {
  git -C "$folder" fetch -q origin 2>/dev/null || { printf 'lane %s: origin could not be fetched; the clone goes on as it is\n' "$gate"; return 0; }
  _up=$(git -C "$folder" rev-parse -q --verify '@{upstream}' 2>/dev/null) || return 0
  # A lane of this gate that ran on a fleet worker (lane-remote.sh) left its commits on origin as
  # serial-build/lane-<gate>: when that holds this clone's work and more, the clone moves up to it.
  _lb=$(git -C "$folder" rev-parse -q --verify "refs/remotes/origin/serial-build/lane-$gate" 2>/dev/null) || _lb=
  if [ -n "$_lb" ] && [ "$_lb" != "$(git -C "$folder" rev-parse HEAD)" ] && git -C "$folder" merge-base --is-ancestor HEAD "$_lb" 2>/dev/null \
    && [ -z "$(git -C "$folder" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    git -C "$folder" merge -q --ff-only "$_lb" >/dev/null 2>&1 \
      && printf 'lane %s: moved up to serial-build/lane-%s, which a lane on a fleet worker left on origin\n' "$gate" "$gate"
  fi
  git -C "$folder" merge-base --is-ancestor "$_up" HEAD 2>/dev/null && return 0
  if [ -n "$(git -C "$folder" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    printf 'lane %s: origin has moved, and the clone holds uncommitted work, so nothing is merged yet\n' "$gate"; return 0
  fi
  if _mo=$(git -C "$folder" merge -q --no-edit "$_up" 2>&1); then
    printf 'lane %s: merged what origin gained (%s); the checks that name a commit are made again on it\n' "$gate" "$(git -C "$folder" rev-parse --short "$_up")"
    return 0
  fi
  _c=$(git -C "$folder" diff --name-only --diff-filter=U 2>/dev/null | tr '\n' ' ' | sed 's/ $//') _gw=
  if [ -n "$_c" ] && _gw=$(regen_merge); then
    printf '%s\n' "$_gw"
    printf 'lane %s: merged what origin gained (%s); the checks that name a commit are made again on it\n' "$gate" "$(git -C "$folder" rev-parse --short "$_up")"
    return 0
  fi
  [ -z "${_gw:-}" ] || printf '%s\n' "$_gw"
  git -C "$folder" merge --abort >/dev/null 2>&1
  # A regenerate command may have changed tracked files the merge did not touch; the tree held
  # no uncommitted tracked work before the merge (checked above), so it goes back to the commit.
  git -C "$folder" reset -q --hard HEAD >/dev/null 2>&1
  # No conflicted file, yet no merge: a hook (pre-merge-commit, commit-msg) refused its commit.
  if [ -z "$_c" ]; then
    refuse "what origin gained merges into the lane of $gate with no conflict, but a hook refused the merge commit, so the merge is undone. The hook said: $(printf '%s\n' "$_mo" | grep -v '^[[:space:]]*$' | tail -n 6 | tr '\n' ' ' | sed 's/ $//'). A hook of another project folder in the repository needs that folder set up in the clone too: \"lanes.setup\" may set up every folder whose hooks run on a commit. Then run the lane again"
  fi
  refuse "what origin gained does not merge into the lane of $gate (conflicts: ${_c:-unknown}); the merge is undone. Settle it in $folder (git merge there), then run the lane again"
}
take_origin

said=$(ledger_in "$inside")
on_origin() {
  git -C "$folder" fetch -q origin 2>/dev/null
  _up=$(git -C "$folder" rev-parse -q --verify '@{upstream}' 2>/dev/null) || return 1
  git -C "$folder" merge-base --is-ancestor HEAD "$_up" 2>/dev/null
}
shipped() {
  if on_origin; then printf 'lane %s: shipped, and origin has it\n' "$gate"
  else printf 'lane %s: shipped in its clone at %s, and origin does not have it yet: a gate depending on it waits until it is pushed\n' "$gate" "$inside"; fi
  exit 0
}
case "$said" in
  shipped) shipped ;;
  absent|'') refuse "$gate is no gate of the roadmap origin holds (the clone at $inside): push the roadmap first" ;;
esac

# 5. The driver, on this gate. Claude Code records a plugin enabled at project scope per folder,
# so a new clone has none ("enabled in project settings but isn't installed"): every session of
# the lane is given this plugin with --plugin-dir, unless SB_CLAUDE_ARGS already names one.
cargs=${SB_CLAUDE_ARGS:-}
case " $cargs " in
  *" --plugin-dir "*|*" --plugin-dir="*) ;;
  *) case "$SB_PLUGIN" in
       *' '*) printf 'lane %s: the plugin is in a folder with a space in its name (%s), which SB_CLAUDE_ARGS cannot carry; the sessions find it only if Claude Code has it installed for %s\n' "$gate" "$SB_PLUGIN" "$inside" ;;
       *) cargs="${cargs:+$cargs }--plugin-dir $SB_PLUGIN" ;;
     esac ;;
esac
(cd "$inside" && unset SB_PROJECT SB_AT $drop && SB_GATE=$gate SB_CLAUDE_ARGS=$cargs && export SB_GATE SB_CLAUDE_ARGS && exec sh "$SB_PLUGIN/scripts/advance.sh" $limit "$@")
rc=$?
[ "$(ledger_in "$inside")" != shipped ] || shipped
case $rc in
  2) printf 'lane %s: the driver stopped for the owner (its last lines above say what for), in %s\n' "$gate" "$inside"; exit 2 ;;
  0) printf 'lane %s: nothing to run now (the driver'"'"'s last line above says why), in %s\n' "$gate" "$inside"; exit 3 ;;
  *) printf 'lane %s: the driver stopped (its last lines above say why), in %s\n' "$gate" "$inside"; exit 1 ;;
esac

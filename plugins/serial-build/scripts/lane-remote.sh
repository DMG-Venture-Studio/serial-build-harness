#!/bin/sh
# One gate's lane on a fleet worker ("lanes": {"runner": "fleet"} in the config): lane.sh as it
# runs here, but on one of mac-fleet's workers, through `fleet exec --remote-only`. lanes.sh starts
# it in place of lane.sh, with the same arguments; a person may run it too.
#
#   lane-remote.sh <gate> [-- <driver arguments>]
#
# What is sent: a folder of its own, holding a copy of this plugin and a short script. Nothing of
# this checkout is sent: the worker clones the repository's origin itself, with its own git login,
# runs lane.sh there on the gate (its own clone, setup, driver and ship, all as a lane here), and
# pushes where this checkout does. The worker needs Claude Code logged in and push rights on origin.
#
# Nothing a lane did is left on the worker. When the lane ends without shipping, the commits its
# clone holds beyond origin's main are pushed to origin as the branch serial-build/lane-<gate>, and
# the next remote run of the gate starts from them (a lane here does the same from its own clone);
# the branch is deleted once the gate ships. Uncommitted work in the worker's clone is not kept:
# the driver commits as it goes, and what a session left uncommitted is named in the output.
#
# Config, all optional, under "lanes": {"fleet": {...}}: "cpus" (the threads a lane takes, 4),
# "docker" (true when the lane's setup or proofs need a Docker engine), "secrets" (names from
# each worker's ~/.fleet/secrets.env the lane needs, as RAILWAY_TOKEN), "host" (one worker by
# name; else fleet places it). Environment: SB_FLEET (the fleet command, default fleet),
# SB_REMOTE_LANE_CMD (run on the worker in place of lane.sh, for a test).
#
# Exit: lane.sh's own (0 shipped, 2 stopped for the owner, 3 nothing to run now, 1 otherwise),
# and 4 when no worker ran it to its end (none could take it, the hand-off failed, or the worker
# was lost; fleet's own line says which): lanes.sh starts it again once a worker has room.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
refuse() { printf 'lane-remote: %s\n' "$1" >&2; exit 1; }
gate=${1:-}
[ -n "$gate" ] || refuse "usage: lane-remote.sh <gate> [-- <driver arguments>]"
shift
[ "${1:-}" != -- ] || shift
sb_load_config || refuse "no usable .claude/serial-build.json here, so this is not a serial-build project"
cd "$SB_ROOT" || exit 1
origin=$(git remote get-url origin 2>/dev/null) || refuse "this repository has no origin for a worker to clone"
prefix=$(git rev-parse --show-prefix 2>/dev/null); prefix=${prefix%/}
fc=${SB_FLEET:-fleet}
command -v "$fc" >/dev/null 2>&1 || refuse "no fleet command here, so no worker can take the lane"

cpus=$(sb_get "$SB_CFG" lanes.fleet.cpus 2>/dev/null) || cpus=4
docker=$(sb_get "$SB_CFG" lanes.fleet.docker 2>/dev/null) || docker=
host=$(sb_get "$SB_CFG" lanes.fleet.host 2>/dev/null) || host=
# lanes.fleet.secrets: names from each worker's ~/.fleet/secrets.env the lane needs (its driver
# and every proof in it see them), each passed as --secret; fleet places it only on a worker that
# has them all.
secrets=$(_k=0; _n=$(sb_count "$SB_CFG" lanes.fleet.secrets 2>/dev/null || echo 0); while [ "$_k" -lt "${_n:-0}" ]; do sb_get "$SB_CFG" "lanes.fleet.secrets.$_k"; _k=$((_k + 1)); done)

# A lane of this gate built here (lane.sh, the runner local) holds its work in its clone: hand it
# over through origin as serial-build/lane-<gate>, which the worker goes on from, rather than let
# the worker start the gate again. Refused when the clone has uncommitted work, or when the branch
# on origin holds commits the clone does not.
where=$(sh "$SB_PLUGIN/scripts/lane.sh" --where "$gate" 2>/dev/null) || where=
lroot=$where; [ -z "$prefix" ] || lroot=${where%/"$prefix"}
if [ -n "$where" ] && [ -d "$lroot/.git" ]; then
  git -C "$lroot" fetch -q origin 2>/dev/null
  _lup=$(git -C "$lroot" rev-parse -q --verify '@{upstream}' 2>/dev/null) || _lup=
  _lhave=0; [ -z "$_lup" ] || _lhave=$(git -C "$lroot" rev-list --count "$_lup..HEAD" 2>/dev/null || echo 0)
  if [ "${_lhave:-0}" -gt 0 ]; then
    [ -z "$(git -C "$lroot" status --porcelain --untracked-files=no 2>/dev/null)" ] \
      || refuse "the lane of $gate built here, in $lroot, holds uncommitted work beside its $_lhave commit(s): commit or settle it there first, so the worker can go on from it"
    _lrb=$(git -C "$lroot" rev-parse -q --verify "refs/remotes/origin/serial-build/lane-$gate" 2>/dev/null) || _lrb=
    if [ -n "$_lrb" ] && ! git -C "$lroot" merge-base --is-ancestor "$_lrb" HEAD 2>/dev/null; then
      git -C "$lroot" merge-base --is-ancestor HEAD "$_lrb" 2>/dev/null \
        || refuse "the lane of $gate built here, in $lroot, and serial-build/lane-$gate on origin have each gone their own way: settle which goes on before it runs on a worker"
    else
      git -C "$lroot" push -q origin "HEAD:refs/heads/serial-build/lane-$gate" 2>/dev/null \
        || refuse "the $_lhave commit(s) of the lane of $gate built here, in $lroot, could not be pushed to origin as serial-build/lane-$gate"
      printf 'lane-remote: the lane of %s built here holds %s commit(s) not on origin; pushed as serial-build/lane-%s, which the worker goes on from\n' "$gate" "$_lhave" "$gate"
    fi
  fi
fi

# The folder sent: the plugin and the script, as a repository of one commit (fleet sends a
# working tree). Made and checked before anything is sent.
stage=$(mktemp -d "${TMPDIR:-/tmp}/sb-remote-lane.XXXXXX" 2>/dev/null) && [ -n "$stage" ] && [ -d "$stage" ] \
  || refuse "no temporary folder could be made to send the lane from"
trap 'rm -rf "$stage" "$stage.out" "$stage.err"' EXIT
cp -R "$SB_PLUGIN" "$stage/plugin" || refuse "the plugin could not be copied to send"
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
args=; for a in "$@"; do args="$args $(q "$a")"; done
{
  printf '#!/bin/sh\n# The lane of %s, on a worker (lane-remote.sh).\nset -u\n' "$gate"
  printf 'ORIGIN=%s PREFIX=%s GATE=%s\n' "$(q "$origin")" "$(q "$prefix")" "$(q "$gate")"
  printf 'set --%s\n' "$args"
  # fleet sends no environment: what the worker must have is written here.
  # SB_ADMITTED_*: lanes.sh admitted this gate to the active list ("roadmap.active").
  [ "${SB_ADMITTED_GATE:-}" != "$gate" ] || printf 'SB_ADMITTED_GATE=%s SB_ADMITTED_WHY=%s; export SB_ADMITTED_GATE SB_ADMITTED_WHY\n' "$(q "$gate")" "$(q "${SB_ADMITTED_WHY:-}")"
  [ -z "${SB_REMOTE_LANE_CMD:-}" ] || printf 'SB_REMOTE_LANE_CMD=%s; export SB_REMOTE_LANE_CMD\n' "$(q "$SB_REMOTE_LANE_CMD")"
  cat <<'EOF'
# The lane's status goes out as the last line, and the script exits 0, so fleet releases the
# worker's slot whatever the lane did (it keeps the slot of a command that fails).
trap 'echo "lane-remote-status: ${rc:-1}"; rm -rf "${work:-/nonexistent}"; exit 0' EXIT
rc=1
top=$(pwd -P)
branch="serial-build/lane-$GATE"
work=$(mktemp -d "${TMPDIR:-/tmp}/sbl.XXXXXX" 2>/dev/null) && [ -n "$work" ] && [ -d "$work" ] \
  || { echo "lane-remote: the worker could make no temporary folder"; work=; exit 1; }
export SB_LANES="$work/lanes"
# A lane on a worker: run-proofs.sh runs its proofs here, never through proofs.runner (no fleet).
export SB_ON_WORKER=1
# A worker logged in to GitHub through gh has https access and may have no ssh key: an ssh origin
# that will not clone is tried as https (and is then the origin the lane pushes to).
if ! git clone -q "$ORIGIN" "$work/src" 2>"$work/clone.err"; then
  case "$ORIGIN" in
    git@github.com:*) https="https://github.com/${ORIGIN#git@github.com:}" ;;
    ssh://git@github.com/*) https="https://github.com/${ORIGIN#ssh://git@github.com/}" ;;
    *) https= ;;
  esac
  rm -rf "$work/src"
  if [ -n "$https" ] && git clone -q "$https" "$work/src" 2>>"$work/clone.err"; then
    echo "lane-remote: the worker has no ssh access to $ORIGIN, so its lane clones and pushes over $https"
    ORIGIN=$https
  else
    cat "$work/clone.err"; echo "lane-remote: the worker could not clone $ORIGIN${https:+ nor $https} (its git login?)"; exit 1
  fi
fi
cd "$work/src${PREFIX:+/$PREFIX}" || exit 1
lane() { if [ -n "${SB_REMOTE_LANE_CMD:-}" ]; then sh -c "$SB_REMOTE_LANE_CMD"' "$@"' lane "$@"; else sh "$top/plugin/scripts/lane.sh" "$@"; fi; }
where=$(sh "$top/plugin/scripts/lane.sh" --where "$GATE") || exit 1
root=$where; [ -z "$PREFIX" ] || root=${where%/"$PREFIX"}
# A lane stopped on a worker before left its commits on origin: start from them.
if git ls-remote --exit-code --heads origin "$branch" >/dev/null 2>&1; then
  mkdir -p "$(dirname "$root")" && git clone -q "$ORIGIN" "$root" \
    && git -C "$root" fetch -q origin "$branch" && git -C "$root" reset -q --hard FETCH_HEAD \
    && echo "lane-remote: $GATE goes on from $branch, which a lane stopped earlier left on origin" \
    || { echo "lane-remote: $branch could not be taken up"; exit 1; }
fi
lane "$GATE" -- "$@"; rc=$?
if [ -d "$root/.git" ]; then
  git -C "$root" fetch -q origin main 2>/dev/null
  if [ "$rc" -eq 0 ]; then
    git ls-remote --exit-code --heads origin "$branch" >/dev/null 2>&1 && git push -q origin --delete "$branch" 2>/dev/null \
      && echo "lane-remote: $GATE shipped, so $branch is deleted"
  else
    n=$(git -C "$root" rev-list --count FETCH_HEAD..HEAD 2>/dev/null || echo 0)
    if [ "${n:-0}" -gt 0 ]; then
      if git -C "$root" push -q -f origin "HEAD:refs/heads/$branch"; then
        echo "lane-remote: the lane's $n commit(s) not on origin's main are kept there as $branch; the next remote run of $GATE starts from them"
      else echo "lane-remote: the lane's $n commit(s) could not be pushed to $branch, and are lost with the worker's clone"; fi
    fi
    d=$(git -C "$root" status --porcelain 2>/dev/null | head -n 5 | tr '\n' ' ')
    [ -z "$d" ] || echo "lane-remote: uncommitted in the worker's clone, not kept: $d"
  fi
fi
exit "$rc"
EOF
} > "$stage/run.sh"
# No background maintenance after the commit: it moves objects while fleet copies the folder, and the
# copy then fails, as if no worker had taken the lane.
(cd "$stage" && git init -q && git add -A \
  && git -c maintenance.auto=false -c gc.auto=0 -c user.name=serial-build -c user.email=serial-build@localhost commit -qm "lane $gate") \
  || refuse "the folder to send could not be made a repository"

printf 'lane-remote: %s goes to a fleet worker%s (%s threads%s%s)\n' "$gate" "${host:+, $host}" "$cpus" "$([ "$docker" = true ] && echo ', with Docker')" "$([ -z "$secrets" ] || printf ', secrets: %s' "$(echo $secrets)")"
set -- exec -q --remote-only --cpus "$cpus"
[ "$docker" != true ] || set -- "$@" --docker
[ -z "$host" ] || set -- "$@" --host "$host"
for _s in $secrets; do set -- "$@" --secret "$_s"; done
(cd "$stage" && "$fc" "$@" -- sh run.sh) 2> "$stage.err" | tee "$stage.out" | grep -v '^lane-remote-status: '
cat "$stage.err" >&2
rc=$(sed -n 's/^lane-remote-status: \([0-9]*\)$/\1/p' "$stage.out" | tail -n 1)
rm -f "$stage.out"
if [ -z "$rc" ]; then
  printf 'lane-remote: no worker ran the lane of %s to its end (fleet says why above); it is started again when a worker has room\n' "$gate"
  rm -f "$stage.err"; exit 4
fi
rm -f "$stage.err"
exit "$rc"

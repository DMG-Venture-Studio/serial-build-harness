#!/bin/sh
# The scheduler over lane.sh: starts a lane for every pending gate that is ready, starts the next
# as each ships, and keeps going with nobody at the keyboard, for one project or for every
# project of a repository.
#
#   lanes.sh [--all] [--max N] [--skip <gate>]... [--said "<the owner's words>"] [--dry-run] [-- <driver arguments>]
#   lanes.sh --status          what the last run of this checkout started, and how each ended
#   lanes.sh --wait-stop       waits until a lane of a live run stops short of shipping (below)
#
# What is ready is read from what origin holds, never from this checkout's working tree, since
# a lane is a clone of origin and ships by pushing there: the scheduler keeps a clone of its own
# (<lanes>/.ledger, lane.sh's <lanes>), brings it to origin's default branch before every round,
# and asks the plugin's ledger there. In roadmap order, a written-out gate is started when every
# gate the first sentence of its "Depends on:" names has an entry in origin's done record
# (lib.sh sb_gate_unshipped) and fewer than the most lanes are running. A gate that is one line
# of a Later list is not started: it is named in the summary, to be written out through
# /serial-build:intake.
#
# But where a project sets "roadmap.active" (the active list's fixed size), a ship is followed by
# a gate joining with nobody there: after the ready written-out gates, a lane is started for each
# one-line gate the list lets in (lib.sh sb_active_list's "write" lines, best first), and that
# lane writes it out, plans it and builds it. Origin keeps one line for it until it ships, so the
# scheduler counts it as taking a place itself: any live lane on it (this run's or another's), a
# lane of it this run started, however that ended, and a lane clone (or a fleet lane's branch on
# origin) that holds it written out. Such a gate is started again like any other, and the lane is
# told it was admitted (SB_ADMITTED_GATE, SB_ADMITTED_WHY), since its own clone counts the list
# without that. Two lanes writing two gates out merge: each adds its gate's own file and leaves
# the index's lines.
#
# How many lanes at once is measured, not set: with no --max, a lane starts only while this Mac
# has room for one more, asked again before each start (room, below). Mac-fleet's own answer
# comes first: `fleet status --json`, its "main.safe_to_start" and "main.reason", which count
# this Mac's load and memory with every stack running. Where fleet gives none (not installed,
# no answer, or an older fleet), this Mac is measured here: its load per core under
# "lanes.load_per_core" (0.8 when unset) and at least "lanes.ram_gb" (6 when unset) of memory
# free for the next lane's driver and stack, and no memory pressure (macOS's pressure level at
# warning or critical, or Linux's /proc/pressure/memory) and no swap grown since the last start,
# since free and inactive pages overstate the room on a Mac that is swapping. Lanes start one at
# a time, each at least SB_LANES_WARMUP seconds (300) after the last start of any lanes.sh on this
# Mac, so the measure sees the last one's load before another starts; the first lane always
# starts. Several projects at once are best one run, --all, which shares one measure and ceiling. Where nothing can be measured, at most 3 run.
# "lanes.max" in the config is a ceiling on that, and --max sets the number outright, as before.
# Both count every lane of the repository running on this Mac, not only this run's: each lane a
# lanes.sh starts is registered, by its pid, under the repository's origin in this user's temp
# folder, so a second lanes.sh (another project's, --all beside a single project, another
# checkout of the same origin) sees the first one's lanes against --max, "lanes.max" and the
# three-lane fallback. A lane whose process has ended counts for nothing and its entry goes. A
# gate another run's lane is on is not started a second time; a run whose ready gates wait only
# because other runs' lanes fill the ceiling waits for those to end rather than ending.
# With --all the measure and the ceiling are shared by the projects, each of which may still name
# a smaller "lanes.max" of its own.
#
# Each lane runs lane.sh <gate> -- <driver arguments>, its output in a log of its own (the
# summary names it). --said gives every lane the owner's standing order for its own gate
# (advance.sh --until <gate> --said "<words>"): it is theirs to give, so pass their words.
# How a lane ended decides what follows:
#   0  shipped. Gates that depend on it start once origin has its done entry.
#   2  stopped for the owner. Not started again in this run; the other lanes go on.
#   3  nothing to run now. Started again only once origin has moved.
#   1  stopped for another reason. Not started again in this run.
# The run ends when no lane is running and none can be started. It never stops a lane.
#
# --wait-stop: a run ends only when no lane runs and none can start, so whoever started it in the
# background learns late of one lane that stopped. This, started beside it, waits until a lane of
# a live run of this repository stops for good (any status but 0 shipped, 3 and 4, which the run
# starts again or has no need to), prints a line for each and exits 0. Each stop is printed once,
# and one that came between two calls is printed at once. With no live run, or once the last one
# ends, it prints what was not printed yet, or else says that no run is live and exits 3. A new
# run drops what an ended run of the same checkout and scope left unprinted. It takes no lock,
# starts nothing, and writes only the note of what it printed. For it, each run is registered by
# its pid, naming its record, under the origin's checksum in this user's temp folder.
#
# --all: run from anywhere in a repository, schedules every project in it whose config switches
# lanes on (a folder holding .claude/serial-build.json that git tracks), as one run.
#
# Exit 0: no pending gate is left on origin. 2: a lane stopped for the owner. 1: a lane stopped
# for another reason. 3: gates are left and none can start (they wait on a gate not shipped, or
# are not written out). --dry-run prints what the first round would start and starts nothing.
# Environment: SB_LANES (lane.sh), SB_LANES_POLL (seconds between rounds, default 30),
# SB_LANES_WARMUP (seconds between starts while sizing, default 300), SB_LANES_STOP_POLL (seconds
# between --wait-stop's looks, default 5), SB_LANE_CMD (the command run in place of lane.sh, for a
# test), SB_LANES_ROOM (a command run in place of the measure, for a test: it prints why, and
# exits 0 for room, 1 for none, 2 for no measure), SB_FLEET (the fleet command), and SB_LANES_CORES, SB_LANES_LOAD, SB_LANES_FREE (GB), SB_LANES_PRESSURE (1, 2, 4) and
# SB_LANES_SWAP (MB used), which stand in for what this Mac measures (for a test).
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
refuse() { printf 'lanes: %s\n' "$1" >&2; exit "${2:-1}"; }
usage() { refuse 'usage: lanes.sh [--all] [--max N] [--skip <gate>]... [--said "<the owner'"'"'s words>"] [--dry-run] [-- <driver arguments>] | --status | --wait-stop'; }
all= max= said= dry= status= skip= waitstop=
while [ $# -gt 0 ]; do
  case "$1" in
    --all) all=1 ;;
    --dry-run) dry=1 ;;
    --status) status=1 ;;
    --wait-stop) waitstop=1 ;;
    --max) [ $# -ge 2 ] || usage; max=$2; case "$max" in ''|*[!0-9]*|0) usage ;; esac; shift ;;
    --said) [ $# -ge 2 ] || usage; said=$2; shift ;;
    --skip) [ $# -ge 2 ] || usage; case "$2" in ''|*[!a-z0-9-]*) usage ;; esac; skip="$skip $2"; shift ;;
    --) shift; break ;;
    *) usage ;;
  esac
  shift
done
TAB=$(printf '\t')
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || refuse "$(pwd) is not in a git work tree"
top=$(cd "$(git rev-parse --show-toplevel)" && pwd -P)
words() {
  case "$1" in
    '') echo "not started" ;; running) echo "running" ;; 0) echo "shipped" ;; 2) echo "stopped for the owner" ;;
    3) echo "nothing to run now" ;; 4) echo "no fleet worker took it; started again once one has room" ;; *) echo "stopped (exit $1)" ;;
  esac
}
name() { if [ "$1" = . ]; then printf '%s' "$2"; else printf '%s/%s' "$1" "$2"; fi; }
# lanes_pid PID: the process is there, and is a lanes.sh where ps can tell.
lanes_pid() {
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$1" 2>/dev/null || return 1
  _la=$(ps -p "$1" -o args= 2>/dev/null) || _la=
  case "$_la" in ''|*lanes.sh*) return 0 ;; *) return 1 ;; esac
}
# repo_dir NAME: this user's temp folder NAME for the repository, by its origin's checksum.
repo_dir() { printf '%s/serial-build-%s/%s/%s' "${TMPDIR:-/tmp}" "$(id -u)" "$1" "$(printf '%s' "$origin" | sb_hash)"; }
# stops: a line for each stop, of any registered run, not printed before. The folder made for one
# is the claim on it, so of two waiting at once only one prints it.
stops() {
  for _e in "$runs_dir"/*; do
    [ -f "$_e" ] && read -r _rec 2>/dev/null < "$_e" && [ -f "$_rec" ] || continue
    while IFS="$TAB" read -r _p _g _s _l; do
      case "$_s" in ''|running|0|3|4) continue ;; esac
      mkdir -p "$_e.told" 2>/dev/null && mkdir "$_e.told/${_l##*/}" 2>/dev/null || continue
      printf 'lanes: %s: %s (log: %s; more: tail -n 40 "%s")\n' "$(name "$_p" "$_g")" "$(words "$_s")" "$_l" "$_l"
    done < "$_rec"
  done
}
if [ -n "$waitstop" ]; then
  [ -z "$max$said$dry$status$skip" ] && [ $# -eq 0 ] || usage
  origin=$(git -C "$top" remote get-url origin 2>/dev/null) || origin=
  [ -n "$origin" ] || refuse "this repository has no origin, so no run of lanes.sh is on it"
  runs_dir=$(repo_dir lanes-runs)
  every=${SB_LANES_STOP_POLL:-5} looked=
  case "$every" in ''|*[!0-9]*) every=5 ;; esac
  while :; do
    # Whether a run is live is asked before the records are read, so an ended run's is complete.
    live=
    for _e in "$runs_dir"/*; do [ ! -f "$_e" ] || ! lanes_pid "${_e##*/}" || live=1; done
    found=$(stops)
    [ -z "$found" ] || { printf '%s\n' "$found"; exit 0; }
    # One more look before saying none is live: a run started at the same moment registers first.
    [ -n "$live" ] || [ -z "$looked" ] || { echo "lanes: no run of lanes.sh is live for this repository, and no stop is left to report."; exit 3; }
    looked=1
    sleep "$every"
  done
fi

# The projects scheduled, as folders from the repository's top ("." for one at the top).
if [ -n "$all" ]; then
  projects=$(git -C "$top" ls-files -- '.claude/serial-build.json' '*/.claude/serial-build.json' | sed 's|/*\.claude/serial-build\.json$||; s|^$|.|' | while IFS= read -r _p; do
    (SB_ROOT="$top/$_p"; sb_lanes_on) && printf '%s\n' "$_p"; done)
  [ -n "$projects" ] || refuse "no project of this repository switches lanes on (\"lanes\": {} in its .claude/serial-build.json, in the files layout)"
  home=$top
else
  sb_load_config || refuse "no .claude/serial-build.json here (or it is switched off, or not JSON), so this is not a serial-build project.$(sb_below_hint) --all schedules every project of the repository."
  cd "$SB_ROOT" || exit 1
  SB_ROOT=$(pwd -P)
  sb_lanes_on || refuse "this project builds one gate at a time: lanes need \"lanes\": {} in .claude/serial-build.json, with \"ledger\": {\"layout\": \"files\"}"
  projects=$(git rev-parse --show-prefix); projects=${projects%/}; projects=${projects:-.}
  home=$SB_ROOT
fi
# The run's record, per checkout and scope: one line per lane started,
# <project>TAB<gate>TAB<state>TAB<log>, state being running, or how it ended.
SB_ROOT=$home
state="$(sb_state_dir)/lanes${all:+-all}"
record="$state/record"
show() {
  [ -s "$record" ] || return 0
  awk -F '\t' '{ print }' "$record" | while IFS="$TAB" read -r _p _g _s _l; do
    printf '  %s: %s (log: %s)\n' "$(name "$_p" "$_g")" "$(words "$_s")" "$_l"
  done
}
if [ -n "$status" ]; then
  if [ -s "$record" ]; then printf 'lanes: the last run here:\n'; show; else echo "lanes: no run is recorded for this checkout."; fi
  exit 0
fi

origin=$(git -C "$top" remote get-url origin 2>/dev/null) || origin=
[ -n "$origin" ] || refuse "this repository has no origin: a lane is a clone of it, and ships by pushing there"
# <lanes>, as lane.sh has it; with --all only SB_LANES or the default, since each project's
# "lanes.dir" is its own.
lanes=${SB_LANES:-}
[ -n "$lanes" ] || [ -n "$all" ] || lanes=$(sb_get "$SB_CFG" lanes.dir 2>/dev/null) || lanes=
[ -n "$lanes" ] || lanes="${top%/*}/${top##*/}-lanes"
case "$lanes" in /*) ;; *) lanes="$top/$lanes" ;; esac
# A relative "lanes.dir" is read from the repository's top, so ".." is how it names a folder
# outside it: resolved before the folder is compared with the checkout.
lanes=$(sb_abs_path "$lanes")
case "$lanes/" in "$top"/*) refuse "$lanes is inside this repository; set SB_LANES, or \"lanes.dir\" in the config, to a folder outside it" ;; esac
ledger="$lanes/.ledger"

# refresh: the scheduler's own clone, at what origin's default branch holds now. Status 1 when
# origin cannot be read, and the round then works on what it last held.
refresh() {
  if [ ! -d "$ledger/.git" ]; then
    mkdir -p "$lanes" && git clone -q --reference-if-able "$top" --dissociate "$origin" "$ledger" 2>/dev/null \
      || refuse "git could not clone $origin into $ledger"
    : > "$ledger/.metadata_never_index" && printf '/.metadata_never_index\n' >> "$ledger/.git/info/exclude"
    return 0
  fi
  # Another lanes.sh (another project's, or --all) keeps the same clone: while it fetches or resets,
  # git's own lock turns this one away. That passes in a moment, so it is tried again; any other
  # failure (origin out of reach) is not.
  _try=0
  while :; do
    _err=$({ LC_ALL=C git -C "$ledger" fetch -q --prune origin && LC_ALL=C git -C "$ledger" reset -q --hard '@{upstream}'; } 2>&1) && return 0
    _try=$((_try + 1))
    [ "$_try" -lt 10 ] || return 1
    case "$_err" in *.lock*|*"cannot lock ref"*) sleep 1 ;; *) return 1 ;; esac
  done
}
# in_ledger PROJECT SCRIPT...: runs sh code with the library loaded for PROJECT's folder of the
# scheduler's clone.
in_ledger() {
  _ip=$1; shift
  (cd "$ledger/$_ip" 2>/dev/null || exit 0
   unset SB_PROJECT SB_AT SB_GATE _SB_LY _SB_LY_ROOT; SB_ROOT=$(pwd -P); sb_load_config >/dev/null 2>&1 || exit 0
   SB_ROOT=$(pwd -P); eval "$1")
}
# elsewhere PROJECT GATE: why the scheduler leaves GATE to someone else, or nothing: --skip named
# it, or the checkout the scheduler was started from holds its plan and no lane's clone does, so
# a driver or a person is on it there and a lane would be a second one on the same gate.
elsewhere() {
  case " $skip " in *" $2 "*) printf 'left out by --skip
'; return 0 ;; esac
  (cd "$top/$1" 2>/dev/null || exit 0
   unset SB_PROJECT SB_AT SB_GATE _SB_LY _SB_LY_ROOT; SB_ROOT=$(pwd -P); sb_load_config >/dev/null 2>&1 || exit 0
   SB_ROOT=$(pwd -P); [ -f "$SB_ROOT/$(sb_plan_file "$2")" ] || exit 0
   _w=$(SB_LANES=$lanes sh "$SB_PLUGIN/scripts/lane.sh" --where "$2" 2>/dev/null) || _w=
   [ -n "$_w" ] && [ -d "$_w" ] && exit 0
   printf 'in flight in this checkout (its plan is %s here), so no lane is started on it; --skip is not needed
' "$(sb_plan_file "$2")")
}
# pending PROJECT: every pending gate origin's roadmap holds, in its order, one per line:
# <gate>TAB<ready | one-line | waits <gates>>.
pending() {
  in_ledger "$1" '
    rv=$(sb_roadmap_view); [ -f "$rv" ] || exit 0
    awk '"'"'/^## Tooling fixes/ { skip = 1; next } /^## / { skip = 0; on = 0 } skip { next }
      /^### / { print substr($0, 5) "\tfull"; on = 0; next }
      { t = tolower($0); gsub(/^[ \t*]+/, "", t) }
      t ~ /^later[ \t]*(\([^)]*\))?[ \t]*:/ { on = 1; next } /^#/ { on = 0 }
      on && /^- [a-z0-9][a-z0-9-]*: / { s = substr($0, 3); sub(/:.*/, "", s); print s "\tline" }'"'"' "$rv" |
    while IFS="	" read -r g kind; do
      sb_gate_shipped "$g" && continue
      if [ "$kind" = line ]; then printf "%s\tone-line\n" "$g"; continue; fi
      left=$(sb_gate_unshipped "$g" | tr "\n" " " | sed "s/ $//")
      if [ -n "$left" ]; then printf "%s\twaits %s\n" "$g" "$left"; else printf "%s\tready\n" "$g"; fi
    done'
}
# most PROJECT: the most lanes PROJECT runs at once, by its own config; nothing when it names none.
# runner_of PROJECT: where its lanes run: "fleet" ("lanes.runner", or SB_LANES_RUNNER) on mac-fleet's
# workers through lane-remote.sh, else "local".
runner_of() {
  case "${SB_LANES_RUNNER:-}" in fleet|local) echo "$SB_LANES_RUNNER"; return ;; esac
  in_ledger "$1" 'r=$(sb_get "$SB_CFG" lanes.runner 2>/dev/null) || r=; [ "$r" = fleet ] && echo fleet || echo local'
}
# fleet_room PROJECT: whether a worker can take one more of its lanes now, with why. A worker is
# fit when it is online, has Claude Code, a free fleet lane, and the memory a lane takes free
# ("lanes.fleet.ram_gb", 8), and is "lanes.fleet.host" when that names one.
fleet_room() {
  _fr_ram=$(in_ledger "$1" 'sb_get "$SB_CFG" lanes.fleet.ram_gb 2>/dev/null || echo 8')
  _fr_host=$(in_ledger "$1" 'sb_get "$SB_CFG" lanes.fleet.host 2>/dev/null')
  _fc=${SB_FLEET:-fleet}
  command -v "$_fc" >/dev/null 2>&1 || { echo "there is no fleet command here"; return 1; }
  _fj=$("$_fc" status --json 2>/dev/null) && [ -n "$_fj" ] || { echo "the fleet gave no status"; return 1; }
  _ff=$(printf '%s\n' "$_fj" | sb_flatten 2>/dev/null) || { echo "the fleet's status could not be read"; return 1; }
  _fn=$(sb_count "$_ff" workers 2>/dev/null) || _fn=0
  _fi=0 _fit= _fwhy=
  while [ "$_fi" -lt "${_fn:-0}" ]; do
    _w=$(sb_get "$_ff" "workers.$_fi.name" 2>/dev/null) || _w=?
    _on=$(sb_get "$_ff" "workers.$_fi.online" 2>/dev/null) || _on=
    _lf=$(sb_get "$_ff" "workers.$_fi.lanes_free" 2>/dev/null) || _lf=0
    _rf=$(sb_get "$_ff" "workers.$_fi.ram_free_gb" 2>/dev/null) || _rf=0
    _tl=$(_k=0; _m=$(sb_count "$_ff" "workers.$_fi.tools" 2>/dev/null || echo 0); while [ "$_k" -lt "$_m" ]; do sb_get "$_ff" "workers.$_fi.tools.$_k"; _k=$((_k + 1)); done)
    _fi=$((_fi + 1))
    [ -z "$_fr_host" ] || [ "$_w" = "$_fr_host" ] || continue
    if [ "$_on" != true ]; then _fwhy="$_fwhy $_w offline;"; continue; fi
    printf '%s\n' "$_tl" | grep -qx claude || { _fwhy="$_fwhy $_w has no Claude Code;"; continue; }
    case "$_lf" in ''|*[!0-9]*|0) _fwhy="$_fwhy $_w has no free lane;"; continue ;; esac
    if awk -v f="$_rf" -v r="$_fr_ram" 'BEGIN { exit !(f + 0 < r + 0) }'; then _fwhy="$_fwhy $_w has $_rf GB free, under $_fr_ram;"; continue; fi
    _fit="$_w ($_lf lanes, $_rf GB free)"; break
  done
  if [ -n "$_fit" ]; then echo "a fleet worker has room: $_fit"; return 0; fi
  echo "no fleet worker has room:${_fwhy:- no workers}" | sed 's/;$//'; return 1
}
most() { in_ledger "$1" 'm=$(sb_get "$SB_CFG" lanes.max 2>/dev/null) || m=; case "$m" in ""|*[!0-9]*|0) ;; *) echo "$m" ;; esac'; }

# The active list ("roadmap.active"). active_on PROJECT: it sets one.
active_on() { [ -n "$(in_ledger "$1" 'sb_active_max')" ]; }
# held_lanes PROJECT: the gates a lane clone here, or a fleet lane's branch on origin, holds
# written out (or has shipped), whatever run started it.
held_lanes() {
  _pre=; [ "$1" = . ] || _pre=$1
  _wh=$(cd "$top/$1" 2>/dev/null && unset SB_PROJECT SB_AT SB_GATE && sh "$SB_PLUGIN/scripts/lane.sh" --where x 2>/dev/null) || _wh=
  _wh=${_wh%"${_pre:+/$_pre}"}; _wh=${_wh%/x}
  (HELD_IN=${_wh:-/nonexistent} HELD_PRE=$_pre; export HELD_IN HELD_PRE
   in_ledger "$1" '
    for c in "$HELD_IN"/*; do
      g=${c##*/}; d="$c${HELD_PRE:+/$HELD_PRE}"
      [ ! -f "$d/$(sb_roadmap_file "$g")" ] && [ ! -f "$d/$(sb_entry_file "$g")" ] || printf "%s\n" "$g"
    done
    git for-each-ref --format="%(refname)" "refs/remotes/origin/serial-build/lane-*" | while IFS= read -r r; do
      g=${r##*/lane-}
      ! git cat-file -e "$r:./$(sb_roadmap_file "$g")" 2>/dev/null || printf "%s\n" "$g"
    done')
}
# taken PROJECT: every gate of it that a lane holds, on one line; only the ones origin still has
# as one line count for anything.
taken() {
  { live_lanes | awk -v p="$1" '$2 == p { print $3 }'
    # (A dry run has started nothing: the record is the last run's.)
    [ -n "$dry" ] || awk -F '\t' -v p="$1" '$1 == p { print $2 }' "$record" 2>/dev/null
    held_lanes "$1"; } | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//'
}
# joining PROJECT TAKEN: sb_active_list with TAKEN counted: a "lane<TAB>gate" line for each taken
# gate that is one line on origin, "write<TAB>gate<TAB>why" for each that may join, best first.
joining() {
  in_ledger "$1" "export SB_ACTIVE_TAKEN='$2'; sb_active_list" | awk -F '\t' '$1 == "lane" || $1 == "write"'
}
# may_join PROJECT TAKEN GATE: GATE holds no place yet and the list lets it in now.
may_join() {
  joining "$1" "$2" | awk -F '\t' -v g="$3" '$1 == "write" && $2 == g { f = 1 } END { exit !f }'
}
# backlog PROJECT TAKEN: "<gate>TAB<why it is started>" for each one-line gate a lane may be
# started for: first those that already hold a place, then those that may join.
backlog() {
  joining "$1" "$2" | while IFS="$TAB" read -r _t _g _y; do
    if [ "$_t" = lane ]; then
      _y=$(cat "$state/$(key "$1" "$_g").why" 2>/dev/null) || _y=
      _y=${_y:-it already holds a place on the active list, a lane of it having started}
    fi
    printf '%s\t%s\n' "$_g" "$_y"
  done
}

# The record of this run. set_state PROJECT GATE STATE [LOG]; state_of PROJECT GATE.
set_state() {
  _log=${4:-$(awk -F '\t' -v p="$1" -v g="$2" '$1 == p && $2 == g { print $4 }' "$record" 2>/dev/null)}
  { awk -F '\t' -v p="$1" -v g="$2" '!($1 == p && $2 == g)' "$record" 2>/dev/null; printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$_log"; } > "$record.sb-tmp" && mv "$record.sb-tmp" "$record"
}
state_of() { awk -F '\t' -v p="$1" -v g="$2" '$1 == p && $2 == g { print $3 }' "$record" 2>/dev/null; }
# mine: the lanes this run started that are still running, by its record.
mine() { awk -F '\t' '$3 == "running" { n++ } END { print n + 0 }' "$record" 2>/dev/null; }
# The lanes of this repository running on this Mac, whatever lanes.sh started them: one file per
# lane, "<lane pid> <lanes.sh pid> <project> <gate>", under the origin's checksum.
# live_lanes: "<lanes.sh pid> <project> <gate>" for each live lane; an entry whose lane has ended
# (its pid gone, or no longer a lanes.sh where ps can tell) is removed.
live_lanes() {
  for _lf in "$live_dir"/*; do
    [ -f "$_lf" ] || continue
    read -r _lp _lr _lpj _lg < "$_lf" 2>/dev/null || { rm -f "$_lf"; continue; }
    lanes_pid "$_lp" || { rm -f "$_lf"; continue; }
    printf '%s %s %s\n' "$_lr" "$_lpj" "$_lg"
  done
}
# running [PROJECT]: the lanes of the repository (of PROJECT) running: this run's by its record (a
# lane counts until it is reaped, as always), and every other run's live lanes.
running() {
  _rm=$(awk -F '\t' -v p="${1:-}" '$3 == "running" && (p == "" || $1 == p) { n++ } END { print n + 0 }' "$record" 2>/dev/null)
  echo $(( ${_rm:-0} + $(others "${1:-}") ))
}
# others [PROJECT]: the live lanes of the repository (of PROJECT) that other runs started.
others() { live_lanes | awk -v me="$$" -v p="${1:-}" '$1 != me && (p == "" || $2 == p) { n++ } END { print n + 0 }'; }
# elsewhere_live PROJECT GATE: another run's lane is on GATE now.
elsewhere_live() { live_lanes | awk -v me="$$" -v p="$1" -v g="$2" '$1 != me && $2 == p && $3 == g { f = 1 } END { exit !f }'; }
key() { printf '%s' "$(name "$1" "$2")" | tr / _; }

# The run registers for --wait-stop before anything slow. Ended runs of this checkout and scope
# go first, their record being written over.
if [ -z "$dry" ]; then
  runs_dir=$(repo_dir lanes-runs)
  mkdir -p "$runs_dir" 2>/dev/null || true
  for _e in "$runs_dir"/*; do
    [ -f "$_e" ] && ! lanes_pid "${_e##*/}" || continue
    _rec=; read -r _rec 2>/dev/null < "$_e"
    [ -n "$_rec" ] && [ "$_rec" != "$record" ] || rm -rf "$_e" "$_e.told"
  done
  rm -rf "$runs_dir/$$.told"
  # (Not ":", whose failed redirection ends dash: a run that cannot register still runs.)
  { printf '' > "$runs_dir/$$"; } 2>/dev/null || true
fi

refresh || refuse "origin ($origin) could not be fetched into $ledger"
live_dir=$(repo_dir lanes-live)
mkdir -p "$live_dir" 2>/dev/null || true
# sized: no --max, so the number of lanes follows the measure; "lanes.max" is then a ceiling.
sized=
[ -n "$max" ] || sized=1
[ -n "$max" ] || { [ -n "$all" ] || max=$(most "$projects"); }
ceiling=$max
max=${max:-99}
# room: whether this Mac can take one more lane now, with why on stdout. 0: room; 1: none; 2:
# nothing could be measured.
# swap_mb: the swap in use, in MB (macOS vm.swapusage), or nothing.
swap_mb() { sysctl -n vm.swapusage 2>/dev/null | sed -n 's/.*used = \([0-9.]*\)M.*/\1/p' | awk '{ printf "%d", $1 }'; }
room() {
  if [ -n "${SB_LANES_ROOM:-}" ]; then sh -c "$SB_LANES_ROOM"; return $?; fi
  _fc=${SB_FLEET:-fleet}
  if command -v "$_fc" >/dev/null 2>&1 && _fj=$("$_fc" status --json 2>/dev/null) && [ -n "$_fj" ]; then
    _ff=$(printf '%s\n' "$_fj" | sb_flatten 2>/dev/null)
    # main_mac.safe/why (mac-fleet's load guard), else the older main.safe_to_start/reason.
    _fs=$(sb_get "$_ff" main_mac.safe 2>/dev/null) || _fs=$(sb_get "$_ff" main.safe_to_start 2>/dev/null) || _fs=
    _fr=$(sb_get "$_ff" main_mac.why 2>/dev/null) || _fr=$(sb_get "$_ff" main.reason 2>/dev/null) || _fr=
    case "$_fs" in
      true) printf 'the fleet says this Mac can take another%s\n' "${_fr:+ ($_fr)}"; return 0 ;;
      false) printf 'the fleet says this Mac is full%s\n' "${_fr:+ ($_fr)}"; return 1 ;;
    esac
  fi
  _cores=${SB_LANES_CORES:-}
  [ -n "$_cores" ] || _cores=$(sysctl -n hw.ncpu 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null) || _cores=
  _load=${SB_LANES_LOAD:-}
  [ -n "$_load" ] || _load=$( { sysctl -n vm.loadavg 2>/dev/null || cat /proc/loadavg 2>/dev/null; } | tr -d '{}' | awk '{ print $1; exit }')
  # Memory pressure comes first: free and inactive pages overstate the room on a Mac that is
  # swapping and compressing. macOS: kern.memorystatus_vm_pressure_level (1 normal, 2 warning, 4
  # critical); Linux: /proc/pressure/memory, "some" over 10% in the last ten seconds as warning.
  _press=${SB_LANES_PRESSURE:-}
  [ -n "$_press" ] || _press=$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null || awk '/^some/ { for (i = 1; i <= NF; i++) if ($i ~ /^avg10=/) { v = substr($i, 7); print (v + 0 > 10 ? 2 : 1) } }' /proc/pressure/memory 2>/dev/null)
  case "$_press" in 2|4) printf 'this Mac is under memory pressure (%s), so another lane would push it into swap\n' "$([ "$_press" = 4 ] && echo critical || echo warning)"; return 1 ;; esac
  # Swap that grew since the last lane started: the last lane's stack did not fit.
  _swap=${SB_LANES_SWAP:-}
  [ -n "$_swap" ] || _swap=$(swap_mb)
  [ -n "$_swap" ] || _swap=$(awk '/^SwapTotal:/ { t = $2 } /^SwapFree:/ { f = $2 } END { if (t) printf "%d", (t - f) / 1024 }' /proc/meminfo 2>/dev/null)
  if [ -n "$_swap" ] && [ -n "${swap_at_start:-}" ] && [ "$_swap" -gt $((swap_at_start + 512)) ]; then
    printf 'this Mac'"'"'s swap grew by %s MB since the last lane started, so the last one did not fit in memory\n' "$((_swap - swap_at_start))"; return 1
  fi
  if [ -n "${SB_LANES_FREE:-}" ]; then _free=$SB_LANES_FREE
  elif [ -n "$(vm_stat 2>/dev/null | head -n 1)" ]; then
    _free=$(vm_stat 2>/dev/null | awk '/page size of/ { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9]+$/) ps = $i }
      /^Pages (free|inactive|speculative):/ { gsub(/\./, "", $NF); n += $NF } END { if (ps && n) printf "%.1f", n * ps / 1073741824 }')
  else
    _free=$(awk '/^MemAvailable:/ { printf "%.1f", $2 / 1048576 }' /proc/meminfo 2>/dev/null)
  fi
  case "$_cores" in ''|*[!0-9]*|0) return 2 ;; esac
  [ -n "$_load" ] || return 2
  _lpc=$(sb_get "$SB_CFG" lanes.load_per_core 2>/dev/null) || _lpc=0.8
  _rg=$(sb_get "$SB_CFG" lanes.ram_gb 2>/dev/null) || _rg=6
  awk -v l="$_load" -v c="$_cores" -v t="$_lpc" -v f="${_free:-}" -v r="$_rg" 'BEGIN {
    lpc = l / c
    if (lpc >= t) { printf "this Mac'"'"'s load is %.2f per core, at or over %s\n", lpc, t; exit 1 }
    if (f != "" && f + 0 < r + 0) { printf "this Mac has %s GB of memory free, under the %s GB a lane needs\n", f, r; exit 1 }
    printf "this Mac'"'"'s load is %.2f per core, under %s%s\n", lpc, t, (f != "" ? ", and " f " GB of memory is free" : ""); exit 0 }'
}

mkdir -p "$state" || refuse "could not make $state"
if [ -n "$dry" ]; then
  # Other runs' live lanes take their places first.
  left=$((max - $(others))); [ "$left" -ge 0 ] || left=0
  for p in $projects; do
    pm=$(most "$p"); pm=${pm:-$max}; pn=$(others "$p")
    pending "$p" > "$state/dry"
    on=; ! active_on "$p" || on=1
    while IFS="$TAB" read -r g what; do
      case "$what" in
        ready) why=$(elsewhere "$p" "$g")
               ! elsewhere_live "$p" "$g" || why="running in another lanes.sh's lane"
               if [ -n "$why" ]; then printf 'lanes: %s is %s\n' "$(name "$p" "$g")" "$why"
               elif [ "$(runner_of "$p")" = fleet ] && [ "$left" -gt 0 ] && [ "$pn" -lt "$pm" ]; then printf 'lanes: would start %s on a fleet worker, if one has room then (%s)\n' "$(name "$p" "$g")" "$(fleet_room "$p")"; left=$((left - 1)); pn=$((pn + 1))
               elif [ -n "$sized" ] && [ "$left" -lt "$max" ] && [ "$pn" -lt "$pm" ]; then printf 'lanes: %s is ready, and starts once this Mac has room for another lane (measured before each start: %s)\n' "$(name "$p" "$g")" "$(room)"
               elif [ "$left" -gt 0 ] && [ "$pn" -lt "$pm" ]; then printf 'lanes: would start %s\n' "$(name "$p" "$g")"; left=$((left - 1)); pn=$((pn + 1))
               else printf 'lanes: %s is ready, and waits for a free lane (at most %s at once)\n' "$(name "$p" "$g")" "$([ "$pn" -lt "$pm" ] && echo "$max" || echo "$pm")"; fi ;;
        one-line) [ -n "$on" ] || printf 'lanes: %s is one line of a Later list: written out through /serial-build:intake before it can start\n' "$(name "$p" "$g")" ;;
        *) printf 'lanes: %s %s, not shipped on origin yet\n' "$(name "$p" "$g")" "$(printf '%s' "$what" | sed 's/^waits /waits for /')" ;;
      esac
    done < "$state/dry"
    if [ -n "$on" ]; then
      tk=$(taken "$p") said_of=' '
      backlog "$p" "$tk" > "$state/dry.join"
      while IFS="$TAB" read -r g why; do
        case "$said_of" in *" $g "*) continue ;; esac
        # One that holds no place yet must still be let in, after those named above it.
        case " $tk " in *" $g "*) ;; *) may_join "$p" "$tk" "$g" || continue ;; esac
        said_of="$said_of$g "
        other=$(elsewhere "$p" "$g")
        ! elsewhere_live "$p" "$g" || other="running in another lanes.sh's lane"
        if [ -n "$other" ]; then printf 'lanes: %s is %s\n' "$(name "$p" "$g")" "$other"; continue; fi
        if [ "$left" -gt 0 ] && [ "$pn" -lt "$pm" ]; then
          printf 'lanes: would start %s from the backlog%s: %s\n' "$(name "$p" "$g")" "$([ "$(runner_of "$p")" != fleet ] || printf ' on a fleet worker, if one has room then (%s)' "$(fleet_room "$p")")$([ -z "$sized" ] || [ "$left" -ge "$max" ] || printf ', once this Mac has room')" "$why"
          left=$((left - 1)); pn=$((pn + 1))
        else printf 'lanes: %s joins the active list, and waits for a free lane\n' "$(name "$p" "$g")"; fi
        tk="$tk $g"
      done < "$state/dry.join"
      awk -F '\t' '$2 == "one-line" { print $1 }' "$state/dry" | while IFS= read -r g; do
        case "$said_of" in *" $g "*) ;; *) printf 'lanes: %s waits in the backlog: a lane writes it out once it may join the active list\n' "$(name "$p" "$g")" ;; esac
      done
      rm -f "$state/dry.join"
    fi
    rm -f "$state/dry"
  done
  exit 0
fi

: > "$record"
{ printf '%s\n' "$record" > "$runs_dir/$$"; } 2>/dev/null || true
stamp=$(date +%Y%m%d-%H%M%S)
# start PROJECT GATE [driver arguments]: one lane, in the background; its exit status is left in
# a file beside its log when it ends.
start() {
  _p=$1 _g=$2; shift 2
  _k=$(key "$_p" "$_g"); _log="$state/$stamp-$_k.log"
  rm -f "$state/$_k.rc"
  set_state "$_p" "$_g" running "$_log"
  if [ -n "$said" ]; then set -- --until "$_g" --said "$said" "$@"; fi
  [ -z "$admit" ] || printf '%s\n' "$admit" > "$state/$_k.why"
  (cd "$top/$_p" && unset SB_PROJECT SB_AT SB_GATE SB_ADMITTED_GATE SB_ADMITTED_WHY
   [ -z "$admit" ] || { SB_ADMITTED_GATE=$_g SB_ADMITTED_WHY=$admit; export SB_ADMITTED_GATE SB_ADMITTED_WHY; }
   if [ -n "${SB_LANE_CMD:-}" ]; then sh -c "$SB_LANE_CMD"' "$@"' lane "$_g" -- "$@"
   elif [ "$(runner_of "$_p")" = fleet ]; then sh "$SB_PLUGIN/scripts/lane-remote.sh" "$_g" -- "$@"
   else sh "$SB_PLUGIN/scripts/lane.sh" "$_g" -- "$@"; fi > "$_log" 2>&1 < /dev/null
   echo $? > "$state/$_k.rc.sb-tmp"; mv "$state/$_k.rc.sb-tmp" "$state/$_k.rc"; rm -f "$live_dir/$$-$_k") &
  printf '%s %s %s %s\n' "$!" "$$" "$_p" "$_g" > "$live_dir/$$-$_k" 2>/dev/null
  printf 'lanes: started %s (log: %s)\n' "$(name "$_p" "$_g")" "$_log"
  [ -z "$admit" ] || printf 'lanes: %s is started from the backlog: %s\n' "$(name "$_p" "$_g")" "$admit"
}
# reap: every running lane whose status file is there has ended.
reap() {
  awk -F '\t' '$3 == "running" { print $1 "\t" $2 }' "$record" | while IFS="$TAB" read -r _p _g; do
    _k=$(key "$_p" "$_g"); [ -f "$state/$_k.rc" ] || continue
    _rc=$(cat "$state/$_k.rc"); case "$_rc" in ''|*[!0-9]*) _rc=1 ;; esac
    set_state "$_p" "$_g" "$_rc"
    # A lane with nothing to run is tried again only once origin has moved from here.
    [ "$_rc" != 3 ] || git -C "$ledger" rev-parse HEAD > "$state/$_k.at" 2>/dev/null
    printf 'lanes: %s: %s%s\n' "$(name "$_p" "$_g")" "$(words "$_rc")" "$(tail -n 1 "$(awk -F '\t' -v p="$_p" -v g="$_g" '$1 == p && $2 == g { print $4 }' "$record")" 2>/dev/null | sed 's/^/: /')"
  done
}
# may_start PROJECT GATE: the gate was not started in this run, or ended with nothing to run and
# origin has moved since.
may_start() {
  case "$(state_of "$1" "$2")" in
    ''|4) return 0 ;;
    3) [ "$(cat "$state/$(key "$1" "$2").at" 2>/dev/null)" != "$(git -C "$ledger" rev-parse HEAD 2>/dev/null)" ] ;;
    *) return 1 ;;
  esac
}
poll=${SB_LANES_POLL:-30} told=
case "$poll" in ''|*[!0-9]*) poll=30 ;; esac
if [ -n "$sized" ]; then
  howmany="as many lanes at once as this Mac has room for, measured before each start${ceiling:+, and at most $ceiling (lanes.max)}"
else howmany="at most $max lane(s) at once"; fi
printf 'lanes: scheduling %s, %s; clones under %s\n' "$(printf '%s' "$projects" | tr '\n' ' ' | sed 's/ $//; s/^\.$/this project/')" "$howmany" "$lanes"
warm=${SB_LANES_WARMUP:-300}
case "$warm" in ''|*[!0-9]*) warm=300 ;; esac
last=0 saidroom= swap_at_start= fleet_last=0
fleet_warm=${SB_LANES_FLEET_WARMUP:-90}
case "$fleet_warm" in ''|*[!0-9]*) fleet_warm=90 ;; esac
# The last start of any scheduler on this Mac (several projects' lanes.sh, each its own run): each
# waits out the others' warm-up too, so two never start lanes inside each other's.
shared_last="${TMPDIR:-/tmp}/serial-build-$(id -u)/lanes-last-start"
mkdir -p "${shared_last%/*}" 2>/dev/null || true
while :; do
  reap
  refresh || printf 'lanes: origin could not be fetched this round; working on what it last held\n'
  started=0 capped=
  for p in $projects; do
    pm=$(most "$p"); pm=${pm:-$max}
    ready=$(pending "$p" | awk -F '\t' '$2 == "ready" { print $1 }')
    joins=; ! active_on "$p" || joins=$(backlog "$p" "$(taken "$p")")
    for g in $ready $(printf '%s\n' "$joins" | awk -F '\t' 'NF && !s[$1]++ { print $1 }'); do
      may_start "$p" "$g" || continue
      admit=$(printf '%s\n' "$joins" | awk -F '\t' -v g="$g" '$1 == g { print $2; exit }')
      # A backlog gate that holds no place yet: the list, counted again now, must still let it in.
      if [ -n "$admit" ]; then
        tk=$(taken "$p")
        case " $tk " in *" $g "*) ;; *) may_join "$p" "$tk" "$g" || continue ;; esac
      fi
      # Another run's lane is on it: not a second one.
      if elsewhere_live "$p" "$g"; then
        case " $told " in *" $p/$g "*) ;; *) told="$told $p/$g"; printf 'lanes: %s is running in another lanes.sh'"'"'s lane, so no second is started\n' "$(name "$p" "$g")" ;; esac
        continue
      fi
      # The ceilings count every lane of the repository, this run's and the others'.
      [ "$(running)" -lt "$max" ] || { capped=1; break 2; }
      [ "$(running "$p")" -lt "$pm" ] || { capped=1; break; }
      why=$(elsewhere "$p" "$g")
      if [ -n "$why" ]; then
        case " $told " in *" $p/$g "*) ;; *) told="$told $p/$g"; printf 'lanes: %s is %s\n' "$(name "$p" "$g")" "$why" ;; esac
        continue
      fi
      # A project whose lanes run on the fleet: a worker must have room, the first lane too, and
      # starts are SB_LANES_FLEET_WARMUP seconds (90) apart, so the fleet's probe sees the last.
      if [ "$(runner_of "$p")" = fleet ]; then
        [ $(( $(date +%s) - fleet_last )) -ge "$fleet_warm" ] || break 2
        _why=$(fleet_room "$p") || {
          [ "$saidroom" = "$_why" ] || { saidroom=$_why; printf 'lanes: %s waits: %s\n' "$(name "$p" "$g")" "$_why"; }
          break 2; }
        saidroom=
        start "$p" "$g" "$@"; started=$((started + 1)); fleet_last=$(date +%s)
        printf 'lanes: %s runs on the fleet (%s)\n' "$(name "$p" "$g")" "$_why"
        break 2
      fi
      # Sized: one more lane only once the last has run long enough to be measured, and only
      # while the measure says there is room; the first lane always starts.
      if [ -n "$sized" ] && [ "$(running)" -gt 0 ]; then
        _sl=$(cat "$shared_last" 2>/dev/null); case "$_sl" in ''|*[!0-9]*) _sl=0 ;; esac
        [ "$_sl" -le "$last" ] || last=$_sl
        [ $(( $(date +%s) - last )) -ge "$warm" ] || break 2
        _why=$(room); _rc=$?
        if [ "$_rc" -eq 2 ]; then
          [ "$(running)" -lt 3 ] || break 2
        elif [ "$_rc" -ne 0 ]; then
          [ "$saidroom" = "$_why" ] || { saidroom=$_why; printf 'lanes: %s waits: %s\n' "$(name "$p" "$g")" "${_why:-no room for another lane}"; }
          break 2
        fi
        saidroom=
      fi
      start "$p" "$g" "$@"; started=$((started + 1)); last=$(date +%s)
      [ -z "$sized" ] || { printf '%s\n' "$last" > "$shared_last" 2>/dev/null
        swap_at_start=${SB_LANES_SWAP:-}; [ -n "$swap_at_start" ] || swap_at_start=$(swap_mb); }
      [ -z "$sized" ] || break 2
    done
  done
  # Go on while a lane of this run runs or one started, and while ready gates wait only for
  # other runs' lanes to leave room.
  [ "$(mine)" -gt 0 ] || [ "$started" -gt 0 ] || { [ -n "$capped" ] && [ "$(others)" -gt 0 ]; } || break
  if [ -n "$capped" ] && [ "$(mine)" -eq 0 ] && [ "$started" -eq 0 ] && [ "$saidroom" != capped ]; then
    saidroom=capped; printf 'lanes: ready gates wait for a free lane: %s lane(s) of this repository are running, from other runs of lanes.sh\n' "$(others)"
  fi
  sleep "$poll"
done

# The summary: how each lane ended, and what is left on origin.
printf 'lanes: no lane is running and none can start. This run:\n'
show
rc=0 left=
for p in $projects; do
  on=; ! active_on "$p" || on=1
  rest=$(pending "$p" | while IFS="$TAB" read -r g what; do
    case "$what" in
      (ready) if [ "$(state_of "$p" "$g")" = 0 ]; then printf '  %s: shipped in its clone, and origin does not have it yet: push it, and the gates that depend on it can start\n' "$(name "$p" "$g")"
             else printf '  %s: ready, not started again in this run (%s)\n' "$(name "$p" "$g")" "$(words "$(state_of "$p" "$g")")"; fi ;;
      (one-line) if [ -n "$on" ]; then
          if [ -n "$(state_of "$p" "$g")" ]; then printf '  %s: one line on origin, its lane %s\n' "$(name "$p" "$g")" "$(words "$(state_of "$p" "$g")")"
          else printf '  %s: in the backlog; a lane writes it out once it may join the active list\n' "$(name "$p" "$g")"; fi
          continue
        fi
        printf '  %s: one line of a Later list; write it out through /serial-build:intake\n' "$(name "$p" "$g")" ;;
      (*) printf '  %s: %s, not shipped on origin\n' "$(name "$p" "$g")" "$(printf '%s' "$what" | sed 's/^waits /waits for /')" ;;
    esac
  done)
  [ -z "$rest" ] || left="$left$rest
"
done
if [ -n "$left" ]; then printf 'lanes: still pending on origin:\n%s' "$left"; rc=3; else printf 'lanes: no pending gate is left on origin.\n'; fi
awk -F '\t' '$3 == 2 { o = 1 } $3 != 0 && $3 != 2 && $3 != 3 { f = 1 } END { exit o ? 2 : f ? 1 : 0 }' "$record"; ended=$?
[ "$ended" -eq 0 ] || rc=$ended
exit "$rc"

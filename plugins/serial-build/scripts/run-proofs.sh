#!/bin/sh
# The handoff's audit: re-runs every command in every Proof block of
# docs/done.md, from the project root, and reports each result; a Manual: entry
# is reported as "manual, not re-run". It holds the proof marker while it runs,
# because a proof may change the tree on purpose and undo the change at its end
# (a planted-violation check), and the stop hook must not run the tests on the
# half-changed tree, however many turns the run spans. A proof that leaves the
# tree changed is named, since the next stop check would test what it left.
#
#   run-proofs.sh           exit 0 when every proof passes, 1 when one fails
#                           (its output's tail is printed for ship-gate.sh
#                           --regress), 3 while another proof run is live.
#   run-proofs.sh --plan    the same, then the proofs of the gate in flight: every
#                           command ship-gate.sh would run before shipping it (the
#                           Proof block of docs/plan.md, and each red finding's
#                           reproduce command the project's suite does not already
#                           run). When all of those pass, on a commit with no tracked
#                           file changed and with no proof having left the tree
#                           changed, it records the pass (lib.sh, sb_proofs_record),
#                           and ship-gate.sh takes that record instead of running the
#                           same commands again. The record names the commit, the
#                           commands and the untracked files, so a new commit, a
#                           changed proof line or a changed tree makes it count for
#                           nothing; every run with --plan removes the old record
#                           first, so only a run that ended in a pass leaves one. A
#                           proof of the plan that fails is the gate not being done,
#                           never a regression. With no docs/plan.md it says so and
#                           runs the shipped gates' proofs alone.
#   run-proofs.sh --clear   removes a marker a run left when it died. Refuses
#                           while the run that holds it is alive.
#
# A command listed under several gates (the whole suite, an image build) runs once per run:
# its first result is reported under every gate that lists it, saying so, and a failure counts
# against each of them. A proof whose result depends on what ran before it is a broken proof
# already, and the left-the-tree-changed check below names the ones that change what the next
# command sees.
#
# Several at once: "proofs": {"jobs": "auto" | N} in .claude/serial-build.json runs up to that
# many distinct commands at the same time, for this run and for --plan alike. Absent, they run one
# at a time, as they always have: proofs may share a database, a docker stack or the tree (a
# planted-violation proof breaks every command that runs beside it), so a project opts in. Only
# the scheduling changes: every command runs once, its result is kept, and the report is printed
# when all have finished, line for line as the one-at-a-time run prints it, in the done entries'
# order, with the same exit status. The proof marker is held from the first command to the last.
# A command's "left the tree changed" warning names only the files it changed (between its start
# and its end) that still differ when the whole run ends, so another command's planted and undone
# change is not pinned on it; a command that ran beside a leaky one may be named with it.
# "proofs": {"runner": "<command>"} hands every proof to that command, the proof's own command
# after it as one argument to sh -c: "fleet exec -q --" runs each on a mac-fleet worker against
# this tree as it is (uncommitted changes too), so this Mac's cores stay free. "auto" then sizes N
# from the fleet's free lanes (totals.lanes_free), else 4. A proof run elsewhere changes no file
# here, so the left-the-tree-changed check cannot see what it does there. "--remote-only" makes a
# fleet with no worker free fail the proof; without it fleet runs the proof here instead.
# "proofs": {"local": ["<pattern>", ...]} names proofs that run here all the same (as proofs.alone
# matches), for those that need this Mac's own logins or links.
# "proofs": {"alone": ["<pattern>", ...]} names commands that run by themselves: one that holds a
# pattern as a substring, or matches it as a shell glob, runs after the parallel batch, one at a
# time with nothing beside it, in the done entries' order (a proof that plants violations into the
# tree, a pair that builds and runs one docker image).
#   "auto" sizes N from this machine as the run starts:
#     N = min(cores - ceil(1-minute load average), available memory in GiB), at least 1
#   cores: sysctl -n hw.ncpu (macOS), else getconf _NPROCESSORS_ONLN, else nproc. Load: sysctl -n
#   vm.loadavg, else /proc/loadavg; unreadable counts as 0. Memory, where readable: vm_stat's free,
#   inactive and speculative pages (macOS) or MemAvailable (/proc/meminfo), at 1 GiB per command;
#   unreadable leaves the core count alone. So the cores already busy are left to whatever keeps
#   them busy. When `fleet status --json` (SB_FLEET names another command) answers within 10
#   seconds and says "main": {"safe_to_start": false}, N is 1; a missing or failing fleet changes
#   nothing.
#
#
# A proof that exits 77 (a test runner's "skipped"; a proofs.runner that does not run it exits 77
# too) is reported "not run: <gate>: <command>": neither a pass nor a failure, so it moves no gate
# back, and a proof of the plan not run means no pass is recorded for ship-gate.sh.
#
# "proofs": {"rerun": "affected"} (default "all") re-runs a shipped gate's proof only when the gate
# in flight changed something it exercises; the project's full scheduled run (a weekly CI run)
# covers the rest. The gate's changes: what its own commits changed since the commit that added
# its plan (what a merge brought in from another branch is not its own; lib.sh, sb_own_changes),
# and every uncommitted change. What a proof exercises: each project path its command names (a
# folder, everything under it), what a named Python, JavaScript or TypeScript file imports (a
# Python import's top-level package wherever it sits, a relative import's folder; a pytest file's
# conftest.py files too) and the project paths its text names, and the patterns of its done
# entry's "Covers:" lines ("Covers: src/billing/** tests/billing/", "*" within a folder, "**"
# across folders). A proof is re-run, and says why, when one of those is changed, when it names
# the project root, and when it cannot be judged: its command names no project file (make check,
# npm test) or a file whose imports the run cannot follow (a shell script), and its entry has no
# Covers: line. Such a command still runs once per run, however many gates list it. Any other is
# reported "not affected, not re-run". The plan's own proofs always run. Every shipped proof is
# re-run, saying why, when no gate is in flight, its plan was never committed, or the gate changed
# a dependency or build file (a lock file, package.json, pyproject.toml, a Makefile, a Dockerfile,
# a test runner's config, the project's .claude/serial-build.json). A shipped proof that fails
# after its gate's change touched what it exercises is named with that change as the likely cause.
#
# Run from the project root. Let it finish: run it in the background when it
# may outlast the tool's timeout, rather than running proofs one by one.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
SB_ROOT=$(sb_project_root)
cd "$SB_ROOT" || exit 1
# The ledger, by lib.sh: the done record as a message names it, and the view read.
done=$(sb_done_file) donev=$(sb_done_view)
TAB=$(printf '\t')

if [ "${1:-}" = --clear ]; then
  pid=$(sb_proof_running); st=$?
  case $st in
    0) echo "run-proofs: a proof run (pid $pid) is still running; let it finish" >&2; exit 3 ;;
    1) echo "run-proofs: no proof marker is held"; exit 0 ;;
  esac
  rm -f "$(sb_proof_marker)"
  echo "run-proofs: cleared the marker left by proof run $pid"
  exit 0
fi

# --plan: the gate in flight and its proofs, as ship-gate.sh reads them. The old record goes
# first, whatever this run comes to.
plan=$(sb_plan_file) planned= pgate= pcmds=
if [ "${1:-}" = --plan ]; then
  rm -f "$(sb_proofs_record)"
  if [ -f "$plan" ]; then
    sb_load_config || SB_CFG=
    planned=1
    pgate=$(sb_active_gate)
    pcmds=$(sb_gate_proofs "$(sb_plan_view)")
  else
    echo "run-proofs: no $plan, so no gate is in flight; only the shipped gates' proofs are re-run"
  fi
fi

rows=
if [ -f "$donev" ]; then
  # One row per command: gate, then the command or MANUAL. A gate with neither is
  # listed with NONE, so a done entry with nothing to re-run is not passed over.
  rows=$(awk -v tab="$TAB" '
    function flush() { if (gate != "" && !any) print gate tab "NONE" }
    /^## / { flush(); gate = substr($0, 4); any = 0; on = 0; next }
    gate == "" { next }
    /^Proof:/ { on = 1; next }
    /^Manual:/ { print gate tab "MANUAL"; any = 1; on = 0; next }
    on && /^    / { print gate tab substr($0, 5); any = 1; next }
    on && NF { on = 0 }
    END { flush() }' "$donev")
  [ -n "$rows" ] || echo "run-proofs: $done holds no shipped gate"
else
  echo "run-proofs: no $done, so nothing has shipped and there is nothing to re-run"
fi
if [ -n "$planned" ] && [ -z "$pcmds" ]; then
  echo "run-proofs: the plan for $pgate has no proof command to run (no Proof block, or only a Manual: line), so no pass is recorded for it"
fi
# The plan's commands follow the shipped gates', each row marked with a gate name no done entry
# can have (a slug holds no space).
prows=$(printf '%s\n' "$pcmds" | G="plan $pgate" awk -v tab="$TAB" 'NF { print ENVIRON["G"] tab $0 }')
rows=$(printf '%s\n%s\n' "$rows" "$prows" | sed '/^$/d')
[ -n "$rows" ] || exit 0

# proofs.rerun "affected": a shipped gate's proof is re-run only when the gate in flight changed
# something it exercises (the header says how that is read). Its row becomes
# "<gate><TAB>SKIP<TAB><command>" and is reported as not re-run; the plan's own rows always run.
SKIPT="SKIP$TAB"
rerun=$(_rr=$(sb_flatten < "$SB_ROOT/.claude/serial-build.json" 2>/dev/null) && sb_get "$_rr" proofs.rerun 2>/dev/null) || rerun=
aff_on= aff_said= aff_gate= aff_changes= aff_base= aff_why=
# A gate that changes one of these (a dependency or the build and test set-up) changes what
# every proof runs on, so every shipped proof is re-run.
aff_global() {
  LC_ALL=C awk '{ n = $0; sub(/.*\//, "", n) }
    n ~ /^(package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lockb?|uv\.lock|poetry\.lock|Pipfile\.lock|Pipfile|pdm\.lock|requirements[^\/]*\.txt|Cargo\.lock|Cargo\.toml|Gemfile\.lock|Gemfile|go\.sum|go\.mod|composer\.lock|composer\.json|mix\.lock|mix\.exs|Podfile\.lock|Package\.resolved|packages\.lock\.json|gradle\.lockfile|flake\.lock|flake\.nix|package\.json|pyproject\.toml|setup\.py|setup\.cfg|tox\.ini|pytest\.ini|Makefile|GNUmakefile|makefile|Justfile|justfile|Dockerfile|docker-compose\.ya?ml|compose\.ya?ml|tsconfig[^\/]*\.json|(jest|vitest|vite|babel|webpack|rollup)\.config\.[a-z]+|\.python-version|\.tool-versions|\.nvmrc|\.node-version)$/ { print }
    $0 == ".claude/serial-build.json" || $0 == "conftest.py" { print }'
}
if [ "$rerun" = affected ]; then
  [ -n "${SB_CFG:-}" ] || sb_load_config || SB_CFG=
  if [ ! -f "$plan" ]; then
    aff_said="proofs.rerun is affected, but no gate is in flight (no $plan), so every shipped proof is re-run"
  else
    aff_gate=${pgate:-$(sb_active_gate)}
    aff_base=$(sb_plan_added)
    if [ -z "$aff_base" ]; then
      aff_said="proofs.rerun is affected, but the plan for $aff_gate has never been committed, so there is no commit the gate started from: every shipped proof is re-run"
    elif ! _own=$(sb_own_changes "$aff_base"); then
      aff_said="proofs.rerun is affected, but git could not compare $aff_base with HEAD: every shipped proof is re-run"
    else
      aff_changes=$({ printf '%s\n' "$_own" | grep -v "^MERGED$TAB" | cut -f 2; sb_changed_files; } | sed '/^$/d' | LC_ALL=C sort -u)
      _glob=$(printf '%s\n' "$aff_changes" | aff_global | head -n 3 | tr '\n' ' ' | sed 's/ $//')
      if [ -n "$_glob" ]; then
        aff_said="proofs.rerun is affected, but $aff_gate changed $_glob, which every proof may depend on: every shipped proof is re-run"
      else
        aff_on=1
      fi
    fi
  fi
fi
# aff_norm PATH: PATH from the project root, "." for the root itself, OUT when it leaves it.
aff_norm() {
  printf '%s\n' "$1" | awk -F / '{ n = 0
    for (i = 1; i <= NF; i++) { if ($i == "" || $i == ".") continue
      if ($i == "..") { if (n > 0) { n--; continue } print "OUT"; exit }
      s[++n] = $i }
    o = ""; for (i = 1; i <= n; i++) o = o (i > 1 ? "/" : "") s[i]
    print (o == "" ? "." : o) }'
}
# aff_code FILE: FILE is Python, JavaScript or TypeScript, whose imports the run follows.
aff_code() { case "$1" in *.py|*.js|*.jsx|*.ts|*.tsx|*.mjs|*.cjs|*.mts|*.cts) return 0 ;; esac; return 1; }
# aff_follow FILE [noconftest]: the patterns FILE exercises, one per line: itself, each project
# path its text names, and what it imports (Python: its top-level package anywhere in the tree, a
# relative import its folder; JavaScript and TypeScript: the folder a relative import resolves
# into); a pytest file also follows each conftest.py from its folder up to the root. "UNKNOWN
# <why>" for an import the run cannot resolve (an alias such as "@/lib/x").
aff_follow() {
  _f=$1 _d=$(dirname "$1")
  printf '%s\n' "$_f"
  # Project paths its text names (a fixture, a script it runs).
  grep -oE '[A-Za-z0-9_.@-]+(/[A-Za-z0-9_.@-]+)+' "$_f" 2>/dev/null | sort -u | while IFS= read -r _t; do
    _t=$(aff_norm "$_t"); case "$_t" in OUT|.) continue ;; esac
    if [ -d "$_t" ]; then printf '%s/**\n' "$_t"; elif [ -f "$_t" ]; then printf '%s\n' "$_t"; fi
  done
  case "$_f" in
    *.py)
      awk -v d="$_d" '{ sub(/#.*/, "") }
        /^[ \t]*from[ \t]+\./ { m = $2; up = 0; while (substr(m, 1, 1) == ".") { up++; m = substr(m, 2) }
          p = d; for (i = 1; i < up; i++) { if (p ~ /\//) sub(/\/[^\/]*$/, "", p); else p = "." }
          print (p == "." ? "ALL" : p "/**"); next }
        /^[ \t]*from[ \t]+[A-Za-z_]/ { t = $2; sub(/\..*/, "", t); print "MOD " t; next }
        /^[ \t]*import[ \t]+[A-Za-z_]/ { s = $0; sub(/^[ \t]*import[ \t]+/, "", s); n = split(s, a, ",")
          for (i = 1; i <= n; i++) { t = a[i]; gsub(/^[ \t(]+/, "", t); sub(/[ \t)].*/, "", t); sub(/\..*/, "", t); if (t ~ /^[A-Za-z_]/) print "MOD " t } }' "$_f" |
        while IFS= read -r _m; do
          case "$_m" in "MOD "*) _m=${_m#MOD }; printf '%s.py\n%s/**\n**/%s.py\n**/%s/**\n' "$_m" "$_m" "$_m" "$_m" ;; *) printf '%s\n' "$_m" ;; esac
        done
      if [ "${2:-}" != noconftest ]; then
        _c=$_d
        while :; do
          [ -f "$_c/conftest.py" ] && aff_follow "$_c/conftest.py" noconftest
          [ "$_c" != . ] || break
          case "$_c" in */*) _c=${_c%/*} ;; *) _c=. ;; esac
        done
      fi ;;
    *)
      grep -oE "(from|require\(|import\(?)[ $TAB]*['\"][^'\"]+['\"]" "$_f" 2>/dev/null | sed "s/.*['\"]\([^'\"]*\)['\"]\$/\1/" | sort -u |
        while IFS= read -r _s; do
          case "$_s" in
            .|./*|..|../*) _r=$(aff_norm "$_d/$_s")
              case "$_r" in OUT) echo "UNKNOWN $_f imports $_s, outside the project" ;; .) echo ALL ;; *)
                printf '%s\n%s.*\n%s/**\n' "$_r" "$_r" "$_r"
                case "$_r" in */*) printf '%s/**\n' "${_r%/*}" ;; esac ;;
              esac ;;
            @/*|~/*|'#'*) echo "UNKNOWN $_f imports $_s, through an alias the run cannot resolve" ;;
          esac
        done ;;
  esac
}
# aff_patterns CMD COVERS: the patterns CMD exercises, one per line, by the paths it names and
# what they import, plus COVERS (the done entry's Covers: line); "ALL" when it names the whole
# project. With no COVERS, an "UNKNOWN <why>" line when it cannot be judged: it names no path, or
# a path whose imports the run cannot follow (a shell script, a folder of them).
aff_patterns() {
  _cov=$2 _any=
  # Covers: patterns as written, never expanded by the shell (a file the gate adds must match).
  set -f
  # shellcheck disable=SC2086
  for _c in $_cov; do
    _c=${_c#./}
    if [ -d "$_c" ]; then printf '%s/**\n' "${_c%/}"; else printf '%s\n' "$_c"; fi
  done
  set +f
  _seps=$(printf ' \t;|&<>()`"=,\047')
  for _t in $(printf '%s\n' "$1" | tr -s "$_seps" '[\n*]'); do
    _t=${_t%%::*}
    case "$_t" in ''|-*|/*|*'$'*|'~'*) continue ;; esac
    case "$_t" in .|./) echo ALL; continue ;; esac
    case "$_t" in */*|*.[A-Za-z0-9]*) ;; *) continue ;; esac
    _t=$(aff_norm "$_t"); case "$_t" in OUT) continue ;; .) echo ALL; continue ;; esac
    if [ -d "$_t" ]; then
      _any=1; printf '%s/**\n' "$_t"
      _fs=$(find "$_t" \( -name node_modules -o -name .git -o -name __pycache__ \) -prune -o -type f -print 2>/dev/null)
      _fol=
      for _ff in $_fs; do
        aff_code "$_ff" && { _fol=1; aff_follow "$_ff"; }
      done
      [ -n "$_fol" ] || [ -n "$_cov" ] || echo "UNKNOWN it names the folder $_t, which holds no file whose imports the run can follow"
    elif [ -f "$_t" ]; then
      _any=1
      if aff_code "$_t"; then aff_follow "$_t"
      else printf '%s\n' "$_t"; [ -n "$_cov" ] || echo "UNKNOWN it names $_t, a file whose imports the run cannot follow"; fi
    fi
  done
  [ -n "$_any" ] || [ -n "$_cov" ] || echo "UNKNOWN it names no file of the project (and its done entry has no Covers: line)"
}
# aff_hits PATTERNS: the changed files (aff_changes) any of PATTERNS (globs from the project root:
# "*" within a folder, "**" across folders) matches, one per line.
aff_hits() {
  printf '%s\n' "$aff_changes" | SB_PATS=$1 LC_ALL=C awk '
    function re(s,   r, i, c, L) { r = ""; L = length(s)
      for (i = 1; i <= L; i++) { c = substr(s, i, 1)
        if (c == "*") { if (substr(s, i + 1, 1) == "*") { i++; if (substr(s, i + 1, 1) == "/") { i++; r = r "(.*/)?" } else r = r ".*" } else r = r "[^/]*" }
        else if (c == "?") r = r "[^/]"
        else if (index("\\.[]()+{}|^$", c) > 0) r = r "\\" c
        else r = r c }
      return "^" r "$" }
    BEGIN { n = split(ENVIRON["SB_PATS"], p, "\n"); for (i = 1; i <= n; i++) if (p[i] != "") rx[++m] = re(p[i]) }
    NF { for (i = 1; i <= m; i++) if ($0 ~ rx[i]) { print; next } }'
}
if [ -n "$aff_on" ]; then
  # Each done entry's Covers: lines, by gate.
  covers=$( [ -f "$donev" ] && awk -v tab="$TAB" '/^## / { gate = substr($0, 4); next } gate != "" && /^Covers:/ { print gate tab substr($0, 8) }' "$donev")
  rows=$(printf '%s\n' "$rows" | while IFS="$TAB" read -r gate cmd; do
    case "$gate" in ("plan "*) printf '%s\t%s\n' "$gate" "$cmd"; continue ;; esac
    case "$cmd" in (MANUAL|NONE) printf '%s\t%s\n' "$gate" "$cmd"; continue ;; esac
    cov=$(printf '%s\n' "$covers" | awk -F "$TAB" -v g="$gate" '$1 == g { print $2 }' | tr '\n' ' ')
    pats=$(aff_patterns "$cmd" "$(printf '%s' "$cov" | sed 's/^ *//; s/ *$//')")
    if printf '%s\n' "$pats" | grep -qx ALL; then
      why="it names the whole project"
    elif u=$(printf '%s\n' "$pats" | sed -n 's/^UNKNOWN //p' | head -n 1) && [ -n "$u" ]; then
      why="it cannot be judged, so it runs: $u"
    else
      hits=$(aff_hits "$(printf '%s\n' "$pats" | grep -v '^UNKNOWN ' | sort -u)")
      if [ -z "$hits" ]; then printf '%s\t%s%s\n' "$gate" "$SKIPT" "$cmd"; continue; fi
      why="$aff_gate changed what it exercises: $(printf '%s\n' "$hits" | awk 'NR <= 3 { printf "%s%s", (NR > 1 ? ", " : ""), $0 } END { if (NR > 3) printf ", and %d more", NR - 3 }')"
    fi
    # Why it runs, for the report: "#AFF<TAB><gate><TAB><why>".
    printf '#AFF\t%s\t%s\n' "$gate" "$why"
    printf '%s\t%s\n' "$gate" "$cmd"
  done)
  aff_why=$(printf '%s\n' "$rows" | sed -n "s/^#AFF$TAB//p")
  rows=$(printf '%s\n' "$rows" | grep -v "^#AFF$TAB")
fi

# How many commands run at once: proofs.jobs, read as the header says. jobs_said is the line that
# says what was decided, printed only when the key is set.
jobs=1 jobs_said=
cores() {
  _n=$(sysctl -n hw.ncpu 2>/dev/null) || _n=
  case "$_n" in ''|*[!0-9]*) _n=$(getconf _NPROCESSORS_ONLN 2>/dev/null) || _n= ;; esac
  case "$_n" in ''|*[!0-9]*) _n=$(nproc 2>/dev/null) || _n= ;; esac
  case "$_n" in ''|*[!0-9]*|0) echo 1 ;; *) echo "$_n" ;; esac
}
load1() {
  { sysctl -n vm.loadavg 2>/dev/null || cat /proc/loadavg 2>/dev/null; } | awk '{ gsub(/[{}]/, ""); if ($1 ~ /^[0-9.]+$/) { print $1; exit } }'
}
# mem_gib: whole GiB of memory available to new work; nothing when it cannot be read.
mem_gib() {
  if [ -r /proc/meminfo ]; then
    awk '$1 == "MemAvailable:" { print int($2 / 1048576); exit }' /proc/meminfo
  else
    vm_stat 2>/dev/null | awk '/page size of/ { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9]+$/) ps = $i }
      /^Pages (free|inactive|speculative):/ { v = $NF; sub(/\.$/, "", v); p += v }
      END { if (ps && p) print int(p * ps / 1073741824) }'
  fi
}
# fleet_unsafe: status 0 when the fleet answers that new work should not start now.
fleet_unsafe() {
  _fc=${SB_FLEET:-fleet}
  command -v "$_fc" >/dev/null 2>&1 || return 1
  _ff=$(mktemp "${TMPDIR:-/tmp}/sb-fleet.XXXXXX") || return 1
  "$_fc" status --json > "$_ff" 2>/dev/null < /dev/null &
  _fp=$!
  ( sleep "${SB_FLEET_WAIT:-10}"; kill "$_fp" 2>/dev/null ) > /dev/null 2>&1 &
  _fk=$!
  wait "$_fp" 2>/dev/null
  kill "$_fk" 2>/dev/null; wait "$_fk" 2>/dev/null
  _fs=$(sb_flatten < "$_ff" 2>/dev/null) || _fs=
  rm -f "$_ff"
  # lanes_for_new_caller.share and main_mac.safe (mac-fleet's load guard), else the older
  # totals.lanes_free and main.safe_to_start.
  fleet_free=$(sb_get "$_fs" lanes_for_new_caller.share 2>/dev/null) || fleet_free=$(sb_get "$_fs" totals.lanes_free 2>/dev/null) || fleet_free=
  _fsafe=$(sb_get "$_fs" main_mac.safe 2>/dev/null) || _fsafe=$(sb_get "$_fs" main.safe_to_start 2>/dev/null) || _fsafe=
  [ "$_fsafe" = false ]
}
pj=$(sb_flatten < "$SB_ROOT/.claude/serial-build.json" 2>/dev/null) && pj=$(sb_get "$pj" proofs.jobs 2>/dev/null) || pj=
# proofs.runner: a command each proof is handed to, the proof's own command after it as one
# argument to sh -c (fleet exec -q -- runs it on a mac-fleet worker, against this tree as it is).
runner=$(sb_flatten < "$SB_ROOT/.claude/serial-build.json" 2>/dev/null) && runner=$(sb_get "$runner" proofs.runner 2>/dev/null) || runner=
# On a fleet worker (a lane lane-remote.sh started: SB_ON_WORKER) the proofs run in the lane's own
# clone: the runner is this project's way off the machine it is on, and a worker has no fleet. The
# same when the runner's command is on no PATH here: run here, and say so, rather than fail all.
runner_said=
if [ -n "$runner" ]; then
  if [ -n "${SB_ON_WORKER:-}" ]; then
    runner_said="proofs.runner is not used in a lane on a fleet worker: the proofs run in the lane's clone"; runner=
  else
    _rw=${runner%% *}
    case "$_rw" in *[!A-Za-z0-9_./-]*) ;; *)
      command -v "$_rw" >/dev/null 2>&1 || { runner_said="proofs.runner's command \"$_rw\" is on no PATH here, so the proofs run here"; runner=; } ;;
    esac
  fi
fi
# proofs.local: patterns (a substring or a shell glob, as proofs.alone) of proofs that run here
# even with a runner: those that need this Mac's own logins or links (railway, a local stack).
here_pats=$(_pl=$(sb_flatten < "$SB_ROOT/.claude/serial-build.json" 2>/dev/null) && _k=0 && _n=$(sb_count "$_pl" proofs.local) && while [ "$_k" -lt "$_n" ]; do sb_get "$_pl" "proofs.local.$_k"; _k=$((_k + 1)); done)
here_cmd() {
  printf '%s\n' "$here_pats" | { while IFS= read -r _hp; do
    [ -n "$_hp" ] || continue
    case "$1" in *"$_hp"*) exit 0 ;; esac
    # shellcheck disable=SC2254
    case "$1" in $_hp) exit 0 ;; esac
  done; exit 1; }
}
# run_cmd CMD: the proof, here or through the runner.
# A runner's exit 120 with a line starting "fleet: FLEET-ERROR" is fleet giving up waiting for
# room, not the proof failing: the proof is handed over again after SB_PROOF_FLEET_BACKOFF seconds
# (60), at most SB_PROOF_FLEET_TRIES more times (3), and only then counts as failed.
run_cmd() {
  if [ -z "$runner" ] || { [ -n "$here_pats" ] && here_cmd "$1"; }; then TMPDIR=$proof_tmp sh -c "$1"; return; fi
  _rt=0
  while :; do
    _ro=$(TMPDIR=$proof_tmp mktemp 2>/dev/null) && [ -n "$_ro" ] || { sh -c "$runner"' sh -c "$1"' proof "$1"; return; }
    sh -c "$runner"' sh -c "$1"' proof "$1" > "$_ro" 2>&1; _rr=$?
    if [ "$_rr" = 120 ] && grep -q '^fleet: FLEET-ERROR' "$_ro" && [ "$_rt" -lt "${SB_PROOF_FLEET_TRIES:-3}" ]; then
      _rt=$((_rt + 1)); rm -f "$_ro"
      echo "run-proofs: the fleet gave up waiting for room (exit 120); handing the proof over again in ${SB_PROOF_FLEET_BACKOFF:-60} s (retry $_rt)"
      sleep "${SB_PROOF_FLEET_BACKOFF:-60}"; continue
    fi
    cat "$_ro"; rm -f "$_ro"; return "$_rr"
  done
}
fleet_free=
case "$pj" in
  '') ;;
  auto) if [ -n "$runner" ]; then
    # Through a runner the work is elsewhere: as many at once as the fleet has lanes free, else 4.
    fleet_unsafe; jobs=${fleet_free:-}; case "$jobs" in ''|*[!0-9]*|0) jobs=4; why="no free lanes read from the fleet, so 4" ;; *) why="the fleet's free lanes" ;; esac
    jobs_said="proofs.jobs is auto, through proofs.runner ($jobs: $why)"
  else
    c=$(cores) l=$(load1) g=$(mem_gib)
    busy=$(printf '%s\n' "${l:-0}" | awk '{ n = int($1); if (n < $1) n++; print n }')
    jobs=$((c - busy)); why="$c cores, load ${l:-unread}"
    if [ -n "$g" ]; then
      why="$why, ${g} GiB free"; [ "$g" -lt "$jobs" ] && jobs=$g
    fi
    [ "$jobs" -ge 1 ] || jobs=1
    if fleet_unsafe; then jobs=1; why="$why; the fleet says safe_to_start is false"; fi
    jobs_said="proofs.jobs is auto ($why)"
  fi ;;
  *[!0-9]*|0*) jobs_said="proofs.jobs is \"$pj\", not \"auto\" or a whole number of 1 or more (check-config.sh)" ;;
  *) jobs=$pj; jobs_said="proofs.jobs is $pj" ;;
esac

if ! sb_proof_hold run-proofs.sh; then
  echo "run-proofs: another proof run (pid $(sb_proof_running)) is live; two at once would change the tree under each other" >&2
  exit 3
fi
# Each command's result, kept for the rest of the run, under <checksum of the command>: .status
# (pass or fail, once reported), .res (pass or fail, once run), .log (its output), .gate (the gate
# it first ran for), and, from a run of several at once, .before and .after (the tree around it).
# Proofs make temporary folders and fill caches. Where they cannot (a sandboxed shell), a proof's
# `$(mktemp -d)` comes back empty, and `cd ""; rm -rf "$tmp"` then runs on the project itself: a
# proof run once deleted a whole checkout this way. So the run refuses unless it can make and
# write its own temporary folder and, where one exists, the cache folder; and every proof gets a
# TMPDIR of its own, made and checked here (SB_PROOF_CACHE_CHECK=0 skips the cache's check).
refuse_tmp() {
  echo "run-proofs: $1. Proofs need a temporary folder and caches they can write; in a sandboxed shell a proof's mktemp comes back empty and its cleanup can delete the project. Run it where both are writable (outside the sandbox)." >&2
  exit 1
}
memo=$(mktemp -d "${TMPDIR:-/tmp}/sb-proofs-memo.XXXXXX" 2>/dev/null) && [ -n "$memo" ] && [ -d "$memo" ] \
  || refuse_tmp "no temporary folder could be made under ${TMPDIR:-/tmp}"
# The proofs' TMPDIR is short (/tmp/sbp.XXXXXX): a unix socket made under it (tmux, an ssh
# ControlPath, a database's socket) must fit macOS's 104-byte limit, which a folder under the
# user's own temporary folder can pass. Where /tmp cannot take it, a folder in the run's own.
proof_tmp=$(mktemp -d /tmp/sbp.XXXXXX 2>/dev/null) && [ -n "$proof_tmp" ] && [ -d "$proof_tmp" ] || proof_tmp=
if [ -z "$proof_tmp" ]; then proof_tmp="$memo/tmp"; mkdir "$proof_tmp" 2>/dev/null || proof_tmp=; fi
[ -n "$proof_tmp" ] && (: > "$proof_tmp/.sb-write") 2>/dev/null && rm -f "$proof_tmp/.sb-write" \
  || { rm -rf "$memo"; case "$proof_tmp" in /tmp/sbp.*) rm -rf "$proof_tmp" ;; esac; refuse_tmp "no temporary folder for the proofs could be written (/tmp, nor $memo)"; }
# What a proof itself calls: a bare `mktemp -d` (on macOS it makes its folder in the user's own
# temporary folder whatever TMPDIR says).
_probe=$(TMPDIR=$proof_tmp mktemp -d 2>/dev/null) && [ -n "$_probe" ] && [ -d "$_probe" ] && rmdir "$_probe" 2>/dev/null \
  || { rm -rf "$memo"; case "$proof_tmp" in /tmp/sbp.*) rm -rf "$proof_tmp" ;; esac; refuse_tmp "a proof's \`mktemp -d\` fails here"; }
_cache=${XDG_CACHE_HOME:-${HOME:-}/.cache}
if [ "${SB_PROOF_CACHE_CHECK:-1}" != 0 ] && [ -n "$_cache" ] && [ -d "$_cache" ]; then
  (: > "$_cache/.sb-write.$$" && rm -f "$_cache/.sb-write.$$") 2>/dev/null \
    || { rm -rf "$memo"; case "$proof_tmp" in /tmp/sbp.*) rm -rf "$proof_tmp" ;; esac; refuse_tmp "the cache folder $_cache cannot be written here"; }
fi
wpids=
# The workers of a run of several at once are stopped, and waited for, before the marker goes.
trap '[ -z "$wpids" ] || { kill $wpids 2>/dev/null; wait $wpids 2>/dev/null; }; sb_proof_release; rm -rf "$memo"; case "$proof_tmp" in /tmp/sbp.*) rm -rf "$proof_tmp" ;; esac' EXIT
trap 'exit 130' INT TERM HUP

# tree: the uncommitted files and their checksums, to see what a proof left.
tree() { sb_changed_files | while IFS= read -r f; do printf '%s %s\n' "$(sb_sum "$f")" "$f"; done; }
# moved BEFORE AFTER: the files whose checksum differs between two trees, one per line.
moved() { { printf '%s\n' "$1"; printf '%s\n' "$2"; } | sed '/^$/d' | sort | uniq -u | cut -d ' ' -f 2- | sort -u; }

# Several at once: every distinct command runs first, each worker claiming the next unclaimed one
# in the done entries' order (mkdir is atomic), and the report below reads their results.
[ -z "$runner_said" ] || echo "run-proofs: $runner_said"
[ -z "$aff_said" ] || echo "run-proofs: $aff_said"
if [ -n "$aff_on" ]; then
  _ns=$(printf '%s\n' "$rows" | awk -F "$TAB" '$2 == "SKIP"' | wc -l | tr -d ' ')
  echo "run-proofs: proofs.rerun is affected: a shipped gate's proof is re-run only when $aff_gate changed what it exercises ($(printf '%s\n' "$aff_changes" | grep -c .) file(s) changed since $(git rev-parse --short "$aff_base" 2>/dev/null || echo "$aff_base")); $_ns proof command(s) are not, and the project's full scheduled run covers them"
fi
uniq_cmds=$(printf '%s\n' "$rows" | awk -F "$TAB" '$2 != "MANUAL" && $2 != "NONE" && $2 != "SKIP" && !seen[$2]++' | wc -l | tr -d ' ')
[ "$jobs" -le "$uniq_cmds" ] || jobs=$uniq_cmds
[ -z "$jobs_said" ] || {
  if [ "$jobs" -gt 1 ]; then echo "run-proofs: $jobs_said: up to $jobs proof commands at once; the results follow when all have run"
  else echo "run-proofs: $jobs_said: one proof command at a time"; fi
}
ended=
if [ "$jobs" -gt 1 ]; then
  alone=$(_pa=$(sb_flatten < "$SB_ROOT/.claude/serial-build.json" 2>/dev/null) && _k=0 && _n=$(sb_count "$_pa" proofs.alone) && while [ "$_k" -lt "$_n" ]; do sb_get "$_pa" "proofs.alone.$_k"; _k=$((_k + 1)); done)
  # alone_cmd CMD: CMD matches a pattern of proofs.alone.
  alone_cmd() {
    printf '%s\n' "$alone" | { while IFS= read -r _ap; do
      [ -n "$_ap" ] || continue
      case "$1" in *"$_ap"*) exit 0 ;; esac
      # shellcheck disable=SC2254
      case "$1" in $_ap) exit 0 ;; esac
    done; exit 1; }
  }
  : > "$memo/queue-alone"
  # A planted-violation proof beside others fails them: say so where proofs.alone does not cover it.
  printf '%s\n' "$rows" | awk -F "$TAB" '$2 != "MANUAL" && $2 != "NONE" && $2 != "SKIP" { c = $2; gsub(/\047[^\047]*\047/, "", c); gsub(/"[^"]*"/, "", c); if (tolower(c) ~ /plant/ && !seen[$2]++) print $2 }' |
    while IFS= read -r _pc; do
      { [ -n "$alone" ] && alone_cmd "$_pc"; } || echo "run-proofs: warning: \`$_pc\` looks like a proof that plants violations, and runs beside others; name it in proofs.alone so it runs by itself"
    done
  printf '%s\n' "$rows" | while IFS="$TAB" read -r gate cmd; do
    case "$cmd" in MANUAL|NONE|"$SKIPT"*) continue ;; esac
    if [ -n "$alone" ] && alone_cmd "$cmd"; then q="$memo/queue-alone"; else q="$memo/queue"; fi
    printf '%s\t%s\n' "$(printf '%s' "$cmd" | sb_hash)" "$cmd" >> "$q"
  done
  [ -f "$memo/queue" ] || : > "$memo/queue"
  worker() {
    _c=
    trap '[ -z "$_c" ] || kill "$_c" 2>/dev/null; exit 143' TERM
    while IFS="$TAB" read -r h cmd; do
      mkdir "$memo/claim-$h" 2>/dev/null || continue
      w="$memo/$h"
      tree > "$w.before"
      run_cmd "$cmd" > "$w.log" 2>&1 < /dev/null &
      _c=$!
      wait "$_c"; r=$?
      case $r in 0) r=pass ;; 77) r=notrun ;; *) r=fail ;; esac
      _c=
      tree > "$w.after"
      echo "$r" > "$w.res"
    done < "${1:-$memo/queue}"
  }
  start=$(tree)
  # No more workers than the batch has commands (proofs.alone takes some out of it), and each
  # waited for in turn: an older bash's wait on several pids can return early once one of them
  # has already ended.
  bn=$(grep -c . "$memo/queue"); [ "$jobs" -le "$bn" ] || jobs=$bn
  i=0
  while [ "$i" -lt "$jobs" ]; do worker & wpids="$wpids $!"; i=$((i + 1)); done
  for _w in $wpids; do wait "$_w"; done
  wpids=
  # Then the commands proofs.alone names, one at a time, nothing beside them.
  if [ -s "$memo/queue-alone" ]; then worker "$memo/queue-alone" & wpids=$!; wait $wpids; wpids=; fi
  ended=$(moved "$start" "$(tree)")
fi

failed= left= status=0 pfailed= notrun= pnotrun=
# notrun_for GATE: a proof of GATE was not run (exit 77): no pass of the plan is recorded.
notrun_for() { case "$1" in "plan "*) pnotrun=1 ;; *) notrun="$notrun $1" ;; esac; }
# failed_for GATE: a failure counts against GATE (the gate in flight's own, or a shipped one's).
failed_for() { case "$1" in "plan "*) pfailed=1 ;; *) failed="$failed $1" ;; esac; status=1; }
while IFS="$TAB" read -r gate cmd; do
  case "$cmd" in
    MANUAL) echo "manual, not re-run: $gate"; continue ;;
    "$SKIPT"*) echo "not affected, not re-run: $gate: ${cmd#"$SKIPT"} (it exercises none of $aff_gate's changes)"; continue ;;
    NONE) echo "no proof to re-run: $gate"; continue ;;
  esac
  m="$memo/$(printf '%s' "$cmd" | sb_hash)"
  if [ -f "$m.status" ]; then
    # Run already in this run, for another gate: its result stands for this one too.
    if [ "$(cat "$m.status")" = pass ]; then
      echo "pass: $gate: $cmd (ran once for $(cat "$m.gate"), not run again)"
    elif [ "$(cat "$m.status")" = notrun ]; then
      echo "not run: $gate: $cmd (skipped once for $(cat "$m.gate"), exit 77)"
      notrun_for "$gate"
    else
      echo "FAIL: $gate: $cmd (ran once for $(cat "$m.gate"), not run again; its output is above)"
      failed_for "$gate"
    fi
    continue
  fi
  printf '%s' "$gate" > "$m.gate"
  changed=
  if [ -f "$m.res" ]; then
    # Run already, beside the others: only what it changed that the run's end still shows.
    changed=$(moved "$(cat "$m.before")" "$(cat "$m.after")" | while IFS= read -r f; do
      printf '%s\n' "$ended" | grep -Fqx -- "$f" && printf '%s\n' "$f"; done)
  else
    before=$(tree)
    (run_cmd "$cmd") > "$m.log" 2>&1 < /dev/null; r=$?
    case $r in 0) echo pass > "$m.res" ;; 77) echo notrun > "$m.res" ;; *) echo fail > "$m.res" ;; esac
    after=$(tree)
    [ "$before" = "$after" ] || changed=$(moved "$before" "$after")
  fi
  if [ "$(cat "$m.res")" = pass ]; then
    echo pass > "$m.status"
    echo "pass: $gate: $cmd"
  elif [ "$(cat "$m.res")" = notrun ]; then
    # Exit 77: the proof, or proofs.runner, skipped it (a test runner's "skipped"); neither a pass
    # nor a failure.
    echo notrun > "$m.status"
    echo "not run: $gate: $cmd (exit 77: it, or proofs.runner, skipped it)"
    tail -n 5 "$m.log" | sed 's/^/    /'
    notrun_for "$gate"
  else
    echo fail > "$m.status"
    echo "FAIL: $gate: $cmd"
    tail -n 20 "$m.log" | sed 's/^/    /'
    failed_for "$gate"
  fi
  rm -f "$m.log"
  if [ -n "$changed" ]; then
    echo "    warning: it left the tree changed: $(printf '%s\n' "$changed" | tr '\n' ' ')"
    left="$left $gate"
  fi
done <<EOF
$rows
EOF

if [ -n "$left" ]; then
  echo "run-proofs: a proof left changes in the tree (${left# }). A proof that changes the tree must undo it before it exits, even when it fails; undo what it left, and file the fix to the proof through /serial-build:intake."
fi
if [ -n "$notrun" ]; then
  echo "run-proofs: a proof of$(printf ' %s' $(printf '%s\n' $notrun | sort -u)) was not run (exit 77, skipped): it neither passed nor failed, so run it where it can run before relying on it"
fi
if [ -n "$failed" ]; then
  for g in $(printf '%s\n' $failed | sort -u); do
    _w=$(printf '%s\n' "$aff_why" | awk -F "$TAB" -v g="$g" '$1 == g { print $2; exit }')
    case "$_w" in "$aff_gate changed"*)
      echo "run-proofs: $g fails its proof, and $_w, so that change is the likely cause: fix it in $aff_gate. Only when $g's own code is what is wrong, move it back with: ship-gate.sh --regress $g --failed \"<the failing output above>\"" ;;
    *) echo "run-proofs: $g fails its proof; move it back with: ship-gate.sh --regress $g --failed \"<the failing output above>\"" ;;
    esac
  done
fi
if [ -n "$pfailed" ]; then
  echo "run-proofs: $pgate, the gate in flight, fails a proof of its own plan (above), so it does not ship; fix the product, or the proof where the proof is what is wrong. This is not a regression: nothing is moved back."
elif [ -n "$planned" ] && [ -n "$pcmds" ] && [ -n "$pnotrun" ]; then
  echo "run-proofs: a proof of $pgate was not run (exit 77, skipped), so no pass is recorded for it; ship-gate.sh will run them itself."
elif [ -n "$planned" ] && [ -n "$pcmds" ]; then
  # The pass counts for ship-gate.sh only as a pass of this exact tree: the commit, with no
  # tracked file changed, the commands as the plan lists them now, and the untracked files as
  # they are, none of them left behind by a proof of this run.
  if [ -n "$left" ]; then
    echo "run-proofs: every proof of $pgate passed, but a proof left the tree changed, so the pass is not recorded; ship-gate.sh will run them itself."
  elif key=$(sb_proofs_key "$pcmds"); then
    rec=$(sb_proofs_record)
    printf 'pass\t%s\t%s\n' "$pgate" "$key" > "$rec.sb-tmp" && mv "$rec.sb-tmp" "$rec"
    echo "run-proofs: every proof of $pgate passed at ${key%% *}; ship-gate.sh takes this pass while the commit, the tree and the plan's proof commands stay as they are."
  else
    echo "run-proofs: every proof of $pgate passed, but a tracked file differs from the last commit (or there is no commit), so the pass is not recorded; commit first, or ship-gate.sh will run them itself."
  fi
fi
exit $status

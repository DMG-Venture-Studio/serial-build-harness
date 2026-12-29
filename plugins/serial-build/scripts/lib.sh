# Shared by every serial-build script and hook. POSIX sh; needs only awk,
# cksum, find, and git (git only where a script says so).
# The caller sets SB_PLUGIN to the plugin root before sourcing this file.

SB_SCRIPTS="$SB_PLUGIN/scripts"
# SB_PROJECT, a project folder named by the caller, is made absolute once, so a script this one
# runs from another folder still finds it.
if [ -n "${SB_PROJECT:-}" ]; then
  case "$SB_PROJECT" in /*) ;; *) SB_PROJECT=$(cd "$SB_PROJECT" 2>/dev/null && pwd) || SB_PROJECT="$(pwd)/$SB_PROJECT" ;; esac
  export SB_PROJECT
fi

# Flattens JSON on stdin to "path<TAB>value" lines; $1 optionally limits the paths.
sb_flatten() {
  LC_ALL=C awk -v only="${1:-}" -f "$SB_SCRIPTS/json.awk"
}

# sb_get FLAT PATH: the decoded value, or status 1 when absent.
# sb_today: today's date, YYYY-MM-DD; SB_TODAY fixes it (a test run that crosses midnight).
sb_today() { printf '%s\n' "${SB_TODAY:-$(date +%Y-%m-%d)}"; }
sb_get() {
  printf '%s\n' "$1" | LC_ALL=C awk -v k="$2" -f "$SB_SCRIPTS/json-decode.awk" -f "$SB_SCRIPTS/json-get.awk"
}

# sb_count FLAT PATH: the length of the array at PATH, 0 when absent.
sb_count() {
  sb_get "$1" "$2.#" || echo 0
}

# A project is a folder holding .claude/serial-build.json. A repository may hold several, at any
# depth (a monorepo), and a session may start above them all, at the repository's root. So the
# project is found from the path being worked on, never assumed to be where the session started.

# sb_find_root PATH: the project PATH (a file or folder, absolute or relative to the working
# folder) is in: the nearest folder at or above it holding .claude/serial-build.json, looking no
# higher than the top of its git checkout (the first folder holding .git). Status 1 for none.
sb_find_root() {
  _sb_d=$1
  case "$_sb_d" in '') return 1 ;; /*) ;; *) _sb_d="$(pwd)/$_sb_d" ;; esac
  while :; do
    case "$_sb_d" in */) [ "$_sb_d" = / ] || { _sb_d=${_sb_d%/}; continue; } ;; esac
    [ -f "$_sb_d/.claude/serial-build.json" ] && { printf '%s\n' "$_sb_d"; return 0; }
    [ -e "$_sb_d/.git" ] && return 1
    [ "$_sb_d" = / ] && return 1
    _sb_d=${_sb_d%/*}; [ -n "$_sb_d" ] || _sb_d=/
  done
}
# sb_checkout_top PATH: the nearest folder at or above PATH holding .git. Status 1 for none.
sb_checkout_top() {
  _sb_d=$1
  until [ -e "$_sb_d/.git" ]; do
    case "$_sb_d" in /|'') return 1 ;; esac
    _sb_d=${_sb_d%/*}; [ -n "$_sb_d" ] || _sb_d=/
  done
  printf '%s\n' "$_sb_d"
}
# sb_root_of PATH: as sb_find_root, except for a file in an agent's worktree
# (<folder>/.claude/worktrees/<name>/..., where Claude Code puts a subagent's isolated checkout,
# such as the red-breaker's). That file belongs to the project of the same path in the checkout
# holding the worktree, so a hook acts for that project. A session that
# itself runs in the worktree (claude --worktree) keeps the worktree's own copy.
sb_root_of() {
  _sb_p=$1
  case "$_sb_p" in '') return 1 ;; /*) ;; *) _sb_p="$(pwd)/$_sb_p" ;; esac
  case "$_sb_p/" in */.claude/worktrees/*/*)
    _sb_x=${_sb_p%%/.claude/worktrees/*}
    _sb_r=${_sb_p#"$_sb_x"/.claude/worktrees/}; _sb_n=${_sb_r%%/*}; _sb_r=${_sb_r#"$_sb_n"}
    case "${CLAUDE_PROJECT_DIR:-$(pwd)}/" in "$_sb_x/.claude/worktrees/$_sb_n"/*) ;; *)
      if _sb_t=$(sb_checkout_top "$_sb_x"); then sb_find_root "${_sb_t%/}$_sb_r"; return; fi ;;
    esac ;;
  esac
  sb_find_root "$_sb_p"
}
# sb_hook_root [PATH]: the project a hook acts for: the one PATH (the file a tool touches, or a
# command's working folder) is in; else the one the session started in (CLAUDE_PROJECT_DIR, or
# a folder below it). Empty, status 1, when neither is in a project: a session started above
# every project, or in a repository with none.
sb_hook_root() {
  [ -n "${1:-}" ] && sb_root_of "$1" && return 0
  sb_find_root "${CLAUDE_PROJECT_DIR:-$(pwd)}"
}
# sb_projects DIR: every project at or below DIR in its git checkout, one absolute path per line;
# none outside git. Agents' worktrees are not projects of their own.
sb_projects() {
  git -C "$1" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
  (cd "$1" && git -c core.quotePath=false ls-files --cached --others --exclude-standard -- \
    .claude/serial-build.json '*/.claude/serial-build.json' 2>/dev/null) | grep -v '\.claude/worktrees/' |
    LC_ALL=C sort -u | while IFS= read -r _sb_f; do
      _sb_f=${_sb_f%.claude/serial-build.json}; _sb_f=${_sb_f%/}
      if [ -n "$_sb_f" ]; then printf '%s/%s\n' "${1%/}" "$_sb_f"; else printf '%s\n' "$1"; fi
    done
}
# sb_session_projects: the projects a Stop or SessionStart hook acts for: the one the session
# started in; or, for a session started above them, every project below its folder.
sb_session_projects() {
  _sb_h=${CLAUDE_PROJECT_DIR:-$(pwd)}
  sb_find_root "$_sb_h" || sb_projects "$_sb_h"
}
# sb_label ROOT: the tag a hook's message carries for ROOT: "serial-build:" when the session
# started in that project, "serial-build [<folder>]:" when it started above it.
sb_label() {
  _sb_h=${CLAUDE_PROJECT_DIR:-$(pwd)}
  case "$1" in "$_sb_h") echo 'serial-build:' ;; "$_sb_h"/*) echo "serial-build [${1#"$_sb_h"/}]:" ;; *)
    if [ "$(sb_find_root "$_sb_h")" = "$1" ]; then echo 'serial-build:'; else echo "serial-build [$1]:"; fi ;;
  esac
}

# The project a script acts for: SB_AT when a hook has resolved it; else SB_PROJECT (a folder the
# caller names, for a run from above the project); else the project the working folder is in;
# else the one CLAUDE_PROJECT_DIR is in; else that folder, or the working folder, as it is.
sb_project_root() {
  if [ -n "${SB_AT:-}" ]; then printf '%s\n' "$SB_AT"; return 0; fi
  if [ -n "${SB_PROJECT:-}" ]; then printf '%s\n' "$SB_PROJECT"; return 0; fi
  sb_find_root "$(pwd)" && return 0
  [ -n "${CLAUDE_PROJECT_DIR:-}" ] && sb_find_root "$CLAUDE_PROJECT_DIR" && return 0
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then printf '%s\n' "$CLAUDE_PROJECT_DIR"; else pwd; fi
}
# sb_below_hint: for a script run above its project, one sentence naming the projects below the
# working folder and how to pick one; nothing when there are none.
sb_below_hint() {
  _sb_l=$(sb_projects "$(pwd)" | awk -v p="$(pwd)/" '{ if (index($0, p) == 1) $0 = substr($0, length(p) + 1); printf "%s%s", (NR > 1 ? ", " : ""), $0 }')
  [ -n "$_sb_l" ] && printf ' This folder is above the projects %s: cd into one, or name it with SB_PROJECT=<folder>.' "$_sb_l"
  return 0
}
# sb_load_at ROOT: sb_load_config for the project at ROOT, as a hook resolved it. Status 1 for an
# empty ROOT, so a hook outside every project does nothing.
sb_load_at() {
  [ -n "$1" ] || { SB_CONFIG_ERROR=; return 1; }
  SB_AT=$1
  sb_load_config
}

# The branch name for a piece of the project's work kept on a branch of its own (NAME, such as
# draft-<gate> or tooling-fix): serial-build/NAME for a project at the top of its repository,
# serial-build/<folder, its slashes as hyphens>/NAME for one in a subfolder, so two projects of
# one repository never share a branch. Needs SB_ROOT, and git.
sb_branch() {
  _sb_x=$(git -C "$SB_ROOT" rev-parse --show-prefix 2>/dev/null); _sb_x=${_sb_x%/}
  if [ -n "$_sb_x" ]; then printf 'serial-build/%s/%s\n' "$(printf '%s' "$_sb_x" | tr / -)" "$1"; else printf 'serial-build/%s\n' "$1"; fi
}

# Loads .claude/serial-build.json into SB_CFG. Status 1 when the project is not
# set up (no file), switched off ("enabled": false), or the file is not JSON
# (SB_CONFIG_ERROR holds the parser's message then). Every hook exits 0 on 1.
sb_load_config() {
  SB_ROOT=$(sb_project_root)
  SB_CONFIG="$SB_ROOT/.claude/serial-build.json"
  SB_CONFIG_ERROR=
  [ -f "$SB_CONFIG" ] || return 1
  if ! SB_CFG=$(sb_flatten < "$SB_CONFIG" 2>&1); then
    SB_CONFIG_ERROR=$SB_CFG
    SB_CFG=
    return 1
  fi
  [ "$(sb_get "$SB_CFG" enabled)" = false ] && return 1
  return 0
}

# Reads hook input JSON from stdin, keeping only the named paths.
sb_read_input() {
  sb_flatten "$1" 2>/dev/null
}

# sb_rel PATH: PATH relative to SB_ROOT; unchanged when outside it.
sb_rel() {
  case "$1" in
    "$SB_ROOT"/*) printf '%s\n' "${1#"$SB_ROOT"/}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# sb_rel_project PATH: like sb_rel, but a path inside another git worktree of the
# same repository (the red lane's isolated copy) is made relative to this
# project's place in that worktree, so tests/x.py there reads as tests/x.py.
# Claude Code puts an agent's worktree inside the project, at
# .claude/worktrees/<name>/, so that case is checked before the plain one.
sb_rel_project() {
  case "$1" in
    "$SB_ROOT"/.claude/worktrees/*/*) ;;
    "$SB_ROOT"/*) printf '%s\n' "${1#"$SB_ROOT"/}"; return 0 ;;
    /*) ;;
    *) printf '%s\n' "$1"; return 0 ;;
  esac
  _sb_d=$(dirname "$1")
  while [ ! -d "$_sb_d" ]; do _sb_d=$(dirname "$_sb_d"); done
  _sb_real="$(cd "$_sb_d" && pwd -P)${1#"$_sb_d"}"
  _sb_top=$(git -C "$_sb_d" rev-parse --show-toplevel 2>/dev/null) || { printf '%s\n' "$1"; return 0; }
  _sb_theirs=$(cd "$_sb_d" && cd "$(git rev-parse --git-common-dir)" 2>/dev/null && pwd -P)
  _sb_ours=$(cd "$SB_ROOT" && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P)
  if [ -z "$_sb_ours" ] || [ "$_sb_theirs" != "$_sb_ours" ]; then printf '%s\n' "$1"; return 0; fi
  _sb_prefix=$(git -C "$SB_ROOT" rev-parse --show-prefix 2>/dev/null)
  _sb_base="$_sb_top/${_sb_prefix%/}"
  _sb_base=${_sb_base%/}
  case "$_sb_real" in
    "$_sb_base"/*) printf '%s\n' "${_sb_real#"$_sb_base"/}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# sb_match PATH PATTERN: shell case-pattern match where * also crosses "/", and
# ** and **/ mean the same as *. So src/** and src/**/*.ts both match src/a/b.ts.
# Only * is a wildcard: [, ], ?, and \ in a pattern match themselves, so a
# path such as app/[id].ts can be listed as it is.
sb_match() {
  _sb_p=$(printf '%s\n' "$2" | sed 's/[][?\\]/\\&/g; s#\*\*/#*#g; s#\*\*#*#g')
  # shellcheck disable=SC2254
  case $1 in $_sb_p) return 0 ;; esac
  return 1
}

# sb_match_any PATH FLAT PREFIX: PATH matches one of the patterns in the array
# at PREFIX. An absent array matches everything.
sb_match_any() {
  _sb_n=$(sb_count "$2" "$3")
  [ "$_sb_n" -eq 0 ] && ! sb_get "$2" "$3.#" >/dev/null && return 0
  _sb_i=0
  while [ "$_sb_i" -lt "$_sb_n" ]; do
    if sb_match "$1" "$(sb_get "$2" "$3.$_sb_i")"; then return 0; fi
    _sb_i=$((_sb_i + 1))
  done
  return 1
}

# The ledger: the roadmap (gates pending), the plan (a gate in flight), the done record (gates
# shipped) and the open questions. Every script and hook reads and writes it through the
# functions below and names no ledger path of its own, so where those four live is decided in
# one place. Every path printed is relative to the project root, where each script works.
#
# There are two layouts (gate-items.sh describes both at its top, and assembles the second).
# "single", the default: docs/roadmap.md, docs/plan.md, docs/done.md and docs/open.md.
# "files", for a project whose config says "ledger": {"layout": "files"}: one file per gate and
# per question (docs/roadmap/<gate>.md, docs/plan/<gate>.md with <gate>.demo.md and
# <gate>.red.md beside it, docs/done/<gate>.md, docs/open/<slug>.md), docs/roadmap.md being the
# index of one line per pending gate. ledger-migrate.sh moves a project from the first to the second.
#
# Two kinds of path. A "file" is where a script writes (and what a message names). A "view" is
# what a script reads: a file holding the text in the single-file form every reader parses
# ("### <gate>" sections and Later lines for the roadmap, "## <slug>" entries for the done
# record and the open questions, the plan with its "## Demo brief", "## Agent demo" and "## Red"
# sections). In the single layout a view is the file itself; in the files layout it is put
# together in the state folder each time it is asked for, so ask for it again after a write.
#
# sb_layout: "single" or "files", read from the config with the pattern gate-items.sh uses (it
# runs without this file), so the two never disagree; check-config.sh warns when the pattern
# and the config's "ledger.layout" do.
# The config is read once per shell and project root: a script that asks for several paths
# calls "sb_layout >/dev/null" first, so the functions it then runs in $( ) find it read.
sb_layout() { if sb_files_layout; then echo files; else echo single; fi; }
# sb_files_layout: true in the files layout.
sb_files_layout() {
  if [ "${_SB_LY_ROOT-}" != "${SB_ROOT:-.}" ] || [ -z "${_SB_LY-}" ]; then
    _SB_LY_ROOT=${SB_ROOT:-.}
    _SB_LY=$(sed -n 's/.*"layout"[[:space:]]*:[[:space:]]*"\([a-z]*\)".*/\1/p' "$_SB_LY_ROOT/.claude/serial-build.json" 2>/dev/null | head -n 1)
    [ "$_SB_LY" = files ] || _SB_LY=single
  fi
  [ "$_SB_LY" = files ]
}
# sb_roadmap_file [GATE]: the roadmap (in the files layout, its index); with GATE, where that
# gate is written out.
sb_roadmap_file() {
  if [ -n "${1:-}" ] && sb_files_layout; then printf 'docs/roadmap/%s.md\n' "$1"; else echo docs/roadmap.md; fi
}
# sb_done_file [GATE]: the done record, as a message names it; with GATE, where its entry is
# written, or where it is when the done record already holds it.
sb_done_file() {
  if ! sb_files_layout; then echo docs/done.md
  elif [ -z "${1:-}" ]; then echo docs/done/
  elif [ ! -f "${SB_ROOT:-.}/docs/done/$1.md" ] && grep -qx "## $1" "${SB_ROOT:-.}/docs/done.md" 2>/dev/null; then echo docs/done.md
  else printf 'docs/done/%s.md\n' "$1"; fi
}
# sb_entry_file GATE: where a new done entry for GATE is written (ship-gate.sh).
# sb_done_head, sb_open_head: the file that heads the done record and the open questions: all of
# either in the single layout; in the files layout its header, and whatever a branch cut before
# the migration added the old way. sb_done_order: the file listing the entries the migration
# moved, in the order they had.
sb_entry_file() { if sb_files_layout; then printf 'docs/done/%s.md\n' "$1"; else echo docs/done.md; fi; }
sb_done_head() { echo docs/done.md; }
sb_open_head() { echo docs/open.md; }
sb_done_order() { echo docs/done/ORDER; }
# sb_layout_words LAYOUT: a layout in words, for a message.
sb_layout_words() {
  case "$1" in
    files) echo "one file per gate and per question: a gate written out is docs/roadmap/<gate>.md (docs/roadmap.md is the index, one line per pending gate), a plan is docs/plan/<gate>.md with its demo sections in <gate>.demo.md and its red record in <gate>.red.md beside it, a done entry is docs/done/<gate>.md, an open question is docs/open/<slug>.md" ;;
    *) echo "docs/roadmap.md, docs/plan.md, docs/done.md and docs/open.md, one file each" ;;
  esac
}
# sb_open_file [SLUG]: the open questions, as a message names them; with SLUG, where that
# question is written.
sb_open_file() {
  if ! sb_files_layout; then echo docs/open.md
  elif [ -z "${1:-}" ]; then echo docs/open/
  else printf 'docs/open/%s.md\n' "$1"; fi
}
# sb_plans: the gates in flight, one per line: each gate with a plan.
sb_plans() {
  if ! sb_files_layout; then
    [ -f "${SB_ROOT:-.}/docs/plan.md" ] && awk '/^# / { print substr($0, 3); exit }' "${SB_ROOT:-.}/docs/plan.md"
    return 0
  fi
  for _sb_pf in "${SB_ROOT:-.}"/docs/plan/*.md; do
    [ -f "$_sb_pf" ] || continue
    case "$_sb_pf" in *.demo.md|*.red.md) continue ;; esac
    _sb_pf=${_sb_pf##*/}; printf '%s\n' "${_sb_pf%.md}"
  done
}
# sb_active_gate: the gate in flight that this checkout works on: the one SB_GATE names when it
# has a plan, else the only gate with a plan. Status 1, printing nothing, when no gate is in
# flight; status 2 when several are and SB_GATE names none of them.
sb_active_gate() {
  _sb_ps=$(sb_plans)
  [ -n "$_sb_ps" ] || return 1
  if [ -n "${SB_GATE:-}" ] && sb_files_layout; then
    printf '%s\n' "$_sb_ps" | grep -qxF -- "$SB_GATE" || return 2
    printf '%s\n' "$SB_GATE"; return 0
  fi
  [ "$(printf '%s\n' "$_sb_ps" | grep -c .)" -eq 1 ] || return 2
  printf '%s\n' "$_sb_ps"
}
# sb_plan_file [GATE]: the plan of GATE (default: the gate in flight), which holds its top block:
# the title, acceptance, tasks, proof, attack list and questions. It exists while the gate is in
# flight; with no gate in flight the files layout names docs/plan/<gate>.md, which never exists.
# sb_demo_file and sb_red_file: where that plan's demo sections ("## Demo brief", "## Agent
# demo") and its red record ("## Red") are written: the plan itself in the single layout, files
# of their own beside it in the files layout, so the plan the owner approved stays small and
# what scripts add to it grows elsewhere. sb_plan_paths: every file the plan is kept in, one per
# line, for git (add, log) and for removing it.
sb_plan_file() { _sb_plan_part "" "${1:-}"; }
sb_demo_file() { _sb_plan_part .demo "${1:-}"; }
sb_red_file() { _sb_plan_part .red "${1:-}"; }
_sb_plan_part() {
  if ! sb_files_layout; then echo docs/plan.md; return 0; fi
  _sb_pg=$2; [ -n "$_sb_pg" ] || _sb_pg=$(sb_active_gate) || _sb_pg='<gate>'
  printf 'docs/plan/%s%s.md\n' "$_sb_pg" "$1"
}
sb_plan_paths() {
  if ! sb_files_layout; then echo docs/plan.md; return 0; fi
  # The gate is found once: a caller that removes the files as it reads them must still get all three.
  _sb_pp=${1:-}; [ -n "$_sb_pp" ] || _sb_pp=$(sb_active_gate) || _sb_pp='<gate>'
  printf 'docs/plan/%s.md\ndocs/plan/%s.demo.md\ndocs/plan/%s.red.md\n' "$_sb_pp" "$_sb_pp" "$_sb_pp"
}
# sb_plan_text [GATE]: the whole plan, as the single layout keeps it: its top block, then its
# demo sections, then its red record. Status 1, printing nothing, when the gate has no plan.
sb_plan_text() {
  _sb_pt=$(sb_in_root "$(sb_plan_file "$@")")
  [ -f "$_sb_pt" ] || return 1
  cat "$_sb_pt"
  sb_files_layout || return 0
  for _sb_px in "$(sb_in_root "$(sb_demo_file "$@")")" "$(sb_in_root "$(sb_red_file "$@")")"; do
    [ -f "$_sb_px" ] && { echo; cat "$_sb_px"; }
  done
  return 0
}
# The views (above): a file to read, which need not exist.
# _sb_view NAME: the view's path in the state folder, and (on stdin) its text, written whole.
_sb_view() {
  _sb_vd="$(sb_state_dir)/ledger"
  mkdir -p "$_sb_vd" 2>/dev/null
  cat > "$_sb_vd/$1.$$" && mv "$_sb_vd/$1.$$" "$_sb_vd/$1"
  printf '%s\n' "$_sb_vd/$1"
}
_sb_stream() { (cd "${SB_ROOT:-.}" && sh "$SB_SCRIPTS/gate-items.sh" --stream "$1" .); }
sb_roadmap_view() {
  if ! sb_files_layout || [ ! -f "${SB_ROOT:-.}/docs/roadmap.md" ]; then echo docs/roadmap.md; return 0; fi
  _sb_stream roadmap | _sb_view roadmap.md
}
sb_done_view() {
  if ! sb_files_layout; then echo docs/done.md; return 0; fi
  [ -f "${SB_ROOT:-.}/docs/done.md" ] || [ -d "${SB_ROOT:-.}/docs/done" ] || { echo docs/done.md; return 0; }
  _sb_stream done | _sb_view done.md
}
sb_open_view() {
  if ! sb_files_layout; then echo docs/open.md; return 0; fi
  [ -f "${SB_ROOT:-.}/docs/open.md" ] || [ -d "${SB_ROOT:-.}/docs/open" ] || { echo docs/open.md; return 0; }
  _sb_stream open | _sb_view open.md
}
sb_plan_view() {
  if ! sb_files_layout; then echo docs/plan.md; return 0; fi
  _sb_pv=$(sb_plan_file "$@")
  [ -f "$(sb_in_root "$_sb_pv")" ] || { printf '%s\n' "$_sb_pv"; return 0; }
  _sb_pv=${_sb_pv##*/}
  sb_plan_text "$@" | _sb_view "plan-$_sb_pv"
}
# sb_plan_at COMMIT [GATE]: the whole plan of GATE (default: the gate in flight) as COMMIT held
# it, in the form sb_plan_text gives; status 1, printing nothing, when COMMIT held none.
# sb_plans_at COMMIT: the gates in flight at COMMIT, one per line, under whichever layout it
# had; status 1 when it held no plan. Run from the project root, as are the two below.
sb_plans_at() {
  _sb_pa=$( { git show "$1:./docs/plan.md" 2>/dev/null | awk '/^# / { print substr($0, 3); f = 1; exit } END { if (NR && !f) print "a gate" }'
    git ls-tree --name-only "$1" docs/plan/ 2>/dev/null | sed -n 's|^docs/plan/\([a-z0-9][a-z0-9-]*\)\.md$|\1|p'; } )
  [ -n "$_sb_pa" ] || return 1
  printf '%s\n' "$_sb_pa"
}
sb_plan_at() {
  if ! sb_files_layout; then git show "$1:./docs/plan.md" 2>/dev/null; return; fi
  _sb_ag=${2:-}; [ -n "$_sb_ag" ] || _sb_ag=$(sb_active_gate) || return 1
  git show "$1:./docs/plan/$_sb_ag.md" 2>/dev/null || return 1
  for _sb_ax in demo red; do
    if git cat-file -e "$1:./docs/plan/$_sb_ag.$_sb_ax.md" 2>/dev/null; then echo; git show "$1:./docs/plan/$_sb_ag.$_sb_ax.md"; fi
  done
  return 0
}
# sb_roadmap_at COMMIT [GATE]: the roadmap as COMMIT held it, in the form a view has, or (the
# files layout, which needs GATE) only the part that writes GATE out, as its "### GATE" section.
# Status 1, printing nothing, when COMMIT held none.
sb_roadmap_at() {
  if ! sb_files_layout || [ -z "${2:-}" ]; then git show "$1:./docs/roadmap.md" 2>/dev/null; return; fi
  git cat-file -e "$1:./docs/roadmap/$2.md" 2>/dev/null || { git show "$1:./docs/roadmap.md" 2>/dev/null; return; }
  printf '### %s\n' "$2"
  git show "$1:./docs/roadmap/$2.md" | awk 'NR == 1 && /^# / { next } /^Stage: regressions[ \t\r]*$/ { drop = 1; next } drop && /^[ \t\r]*$/ { drop = 0; next } { drop = 0; print }'
}
# sb_plan_added [GATE]: the commit that added the plan in flight; empty when it was never committed.
sb_plan_added() { git log --diff-filter=A --format=%H -1 -- "$(sb_plan_file "$@")" 2>/dev/null; }
# sb_supersedes FILE: the slugs a decision record's "Supersedes:" lines name, one per line (a
# dated file name or a backticked slug is read as the slug). Under "intake": {"records":
# "supersede"} a decision that replaces another is one new record naming it there, and the
# older record is never edited, so what is current is read forward from these lines.
sb_supersedes() {
  sed -n 's/^Supersedes:[ 	]*//p' "$1" 2>/dev/null | tr ',' '\n' |
    sed 's/[`* 	]//g; s/\.md$//; s/^[0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}-//' | sed '/^$/d'
}
# sb_superseded_by SLUG: the slugs of the decision records (docs/decisions/*.md under SB_ROOT)
# whose "Supersedes:" line names SLUG, one per line.
sb_superseded_by() {
  for _sb_df in "${SB_ROOT:-.}"/docs/decisions/*.md; do
    [ -f "$_sb_df" ] || continue
    sb_supersedes "$_sb_df" | grep -qxF -- "$1" || continue
    _sb_ds=${_sb_df##*/}; printf '%s\n' "${_sb_ds%.md}" | sed 's/^[0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}-//'
  done
}
# sb_is_done_path REL: REL, a path from the project root, is one only ship-gate.sh writes: the
# done record, and in the files layout each entry's file and their order.
sb_is_done_path() {
  [ "$1" = docs/done.md ] && return 0
  sb_files_layout || return 1
  case "$1" in docs/done/*) return 0 ;; esac
  return 1
}
# sb_owner_files: the ledger files only the owner (through intake) changes, one per line: the
# roadmap and the open questions, as files that exist.
sb_owner_files() {
  for _sb_of in docs/open.md docs/roadmap.md; do [ -f "${SB_ROOT:-.}/$_sb_of" ] && printf '%s\n' "$_sb_of"; done
  sb_files_layout || return 0
  (cd "${SB_ROOT:-.}" && find docs/open docs/roadmap -type f 2>/dev/null) | LC_ALL=C sort
}
# sb_open_slug REL: the slug of the open question REL is the own file of (the files layout);
# status 1 for any other path.
sb_open_slug() {
  sb_files_layout || return 1
  case "$1" in docs/open/*/*) return 1 ;; docs/open/*.md) _sb_os=${1#docs/open/}; printf '%s\n' "${_sb_os%.md}" ;; *) return 1 ;; esac
}
# sb_in_root PATH: a ledger path (relative to the project root, or absolute) as an absolute one,
# for a function that may run from another folder.
sb_in_root() { case "$1" in /*) printf '%s\n' "$1" ;; *) printf '%s/%s\n' "${SB_ROOT:-.}" "$1" ;; esac; }
# sb_gate_bytes: the most bytes a written-out gate or a plan may hold in the files layout:
# "ledger.gate_bytes" in the config, else 12000.
sb_gate_bytes() {
  _sb_gb=$(sb_flatten < "${SB_ROOT:-.}/.claude/serial-build.json" 2>/dev/null) && _sb_gb=$(sb_get "$_sb_gb" ledger.gate_bytes 2>/dev/null) || _sb_gb=
  case "$_sb_gb" in ''|*[!0-9]*) echo 12000 ;; *) echo "$_sb_gb" ;; esac
}

# Several gates in flight. A project that says "lanes": {...} in its config builds more than one
# gate at a time, each in a clone of its own (lane.sh); one that does not builds one gate at a
# time, and nothing below changes anything for it.
# sb_lanes_on: the config holds a "lanes" object and the ledger is in the files layout, where a
# ship edits no file two gates share. Read with the pattern release-check.sh uses (it runs
# without this file); check-config.sh says when the pattern and the config disagree.
sb_lanes_on() {
  sb_files_layout || return 1
  grep -q '"lanes"[[:space:]]*:[[:space:]]*{' "${SB_ROOT:-.}/.claude/serial-build.json" 2>/dev/null
}
# sb_gate_deps GATE: the gates GATE depends on, one per line, read strictly from the "Depends on:"
# paragraph of its written-out section: only its first sentence (to the first full stop outside
# parentheses and backticks), with what stands in parentheses dropped, and of the words left only
# those that are gates of this project (in the roadmap or the done record). So
#   Depends on: `place-reads` (the read service, `place.resolve`), and through it
#   `releases-durable`. Not `dated-captures`. From `sanborn-lookup` it takes only its tables.
# names place-reads and releases-durable, and neither gate of the sentences after. "none" names
# nothing; a gate not written out yet (a line of a Later list) has no paragraph, so names nothing.
# sb_gate_deps_later GATE: the gates the paragraph names after its first sentence, which are
# read as prose and not as what the gate depends on (check-canon.sh notes each).
sb_gate_deps() { _sb_deps "$1" first; }
sb_gate_deps_later() { _sb_deps "$1" later; }
_sb_deps() {
  _sb_dr=$(sb_in_root "$(sb_roadmap_view)") _sb_dd=$(sb_in_root "$(sb_done_view)")
  [ -f "$_sb_dr" ] || return 0
  [ -f "$_sb_dd" ] || _sb_dd=/dev/null
  LC_ALL=C awk -v g="$1" -v part="$2" -v donef="$_sb_dd" '
    function is_later(line,   t) { t = tolower(line); gsub(/^[ \t*]+/, "", t); return t ~ /^later[ \t]*(\([^)]*\))?[ \t]*:/ }
    # names TEXT: prints each word of TEXT that is a gate, once, in the order met.
    function names(text,   n, w, i) {
      n = split(text, w, /[^a-z0-9-]+/)
      for (i = 1; i <= n; i++) if (w[i] != g && (w[i] in known) && !(w[i] in said)) { said[w[i]] = 1; print w[i] }
    }
    BEGIN { while ((getline l < donef) > 0) if (l ~ /^## /) known[substr(l, 4)] = 1 }
    /^(```|~~~)/ { fence = !fence } fence { next }
    /^## / { skip = ($0 ~ /^## Tooling fixes/); later = 0; on = 0; inp = 0; next }
    skip { next }
    /^### / { s = substr($0, 5); known[s] = 1; later = 0; on = (s == g); inp = 0; next }
    /^#/ { later = 0; on = 0; inp = 0; next }
    is_later($0) { later = 1; on = 0; inp = 0; next }
    later && /^- [a-z0-9][a-z0-9-]*: / { s = substr($0, 3); sub(/:.*/, "", s); known[s] = 1; next }
    on && !got && index($0, "Depends on:") == 1 { p = substr($0, 12); inp = 1; got = 1; next }
    inp && /[^ \t\r]/ { p = p " " $0; next }
    inp { inp = 0 }
    END {
      gsub(/\r/, "", p)
      # The first sentence ends at a full stop outside parentheses and backticks that the text
      # or a space follows; what parentheses hold is dropped from both parts.
      depth = 0; tick = 0; first = ""; rest = ""; ended = 0; n = length(p)
      for (i = 1; i <= n; i++) {
        c = substr(p, i, 1)
        if (c == "`") { tick = !tick; c = " " }
        else if (!tick && c == "(") { depth++; continue }
        else if (!tick && c == ")") { if (depth > 0) depth--; continue }
        if (depth > 0) continue
        if (!ended && !tick && c == "." && (i == n || substr(p, i + 1, 1) ~ /[ \t]/)) { ended = 1; continue }
        if (ended) rest = rest c; else first = first c
      }
      t = first; gsub(/^[ \t*]+/, "", t)
      if (part == "first") { if (tolower(t) !~ /^none([^a-z0-9-]|$)/) names(first) }
      else { if (tolower(t) !~ /^none([^a-z0-9-]|$)/) { n0 = split(first, w0, /[^a-z0-9-]+/); for (j = 1; j <= n0; j++) said[w0[j]] = 1 } names(rest) }
    }' "$_sb_dr"
}
# sb_gate_shipped GATE: GATE has an entry in the done record of this checkout.
sb_gate_shipped() {
  _sb_sv=$(sb_in_root "$(sb_done_view)")
  [ -f "$_sb_sv" ] && grep -qxF -- "## $1" "$_sb_sv"
}
# sb_gate_unshipped GATE: the gates GATE depends on that have not shipped, one per line. A gate
# starts only when this is empty: one still in flight does not count as shipped, since its work
# is not accepted and may change under its own red lane.
sb_gate_unshipped() {
  sb_gate_deps "$1" | while IFS= read -r _sb_ud; do
    [ -n "$_sb_ud" ] || continue
    sb_gate_shipped "$_sb_ud" || printf '%s\n' "$_sb_ud"
  done
}

# sb_ready_rows [run|waits]: every pending gate of every project of this repository, written out or one
# line of a Later list, and the one thing that is true of it now, as tab-separated rows in roadmap
# order: <project, from the repository's top, "." for one there> <gate> <full|line> <state> <detail>.
# The states:
#   running   a lane, a driver or a worktree is on it (only when "run" is asked for)
#   ready     nothing it names is left to wait for
#   gate      it waits on the gates named, which have not shipped, in this project or another
#   owner     it waits on an open question only the owner settles: marked "Owner only" or an owner
#             task, or with no recommendation; or on the question its plan opens with
#   question  it waits on an open question that carries a recommendation
#   unclear   its text names nothing that can be read, so nobody is told it is ready
#   held      its line opens with "Paused", its text with "Held", or its stage is one the config
#             lists under "idle.held_stages" (a line there that "waits on nothing" is ready)
# What a gate waits for is read from its text: a written-out gate's "Depends on:", first sentence,
# as sb_gate_deps reads it; a line's sentences with "Depends on", "waits on", "cannot start until"
# or "once the open question" (ready.awk).
# A gate is seen running by: a lane.sh or lane-remote.sh process naming it; a live driver in the
# project whose gate in flight it is; or a worktree of this repository, other than this checkout,
# whose branch is named for it and where something changed in the last SB_READY_QUIET minutes (90).
# What is not seen: work in a clone or branch that is not named for the gate, or on another machine.
# "waits": two more columns, for sb_active_list: 1 where the gate's stage is held (else 0), and the
# gates it waits on as a whole, comma-separated.
sb_ready_rows() {
  _sb_rr=$(cd "${SB_ROOT:-.}" && pwd -P)
  _sb_rt=$(git -C "$_sb_rr" rev-parse --show-toplevel 2>/dev/null) && _sb_rt=$(cd "$_sb_rt" && pwd -P) || _sb_rt=$_sb_rr
  { sb_projects "$_sb_rt"; printf '%s\n' "$_sb_rr"; } | awk 'NF && !s[$0]++' | while IFS= read -r _sb_rp; do
    (
      unset SB_PROJECT SB_GATE _SB_LY _SB_LY_ROOT; SB_AT=$_sb_rp
      sb_load_config || exit 0
      _n=${_sb_rp#"$_sb_rt"}; _n=${_n#/}
      printf '\001P %s\n' "${_n:-.}"
      printf '%s\n' "$SB_CFG" | awk -F '\t' '$1 ~ /^idle\.held_stages\.[0-9]+$/ { print "\001H " $2 }'
      _d=; [ "${1:-}" != run ] || _d=$(sb_driver_pid) || _d=
      _active=$(sb_active_gate) || _active=
      sb_plans | while IFS= read -r _g; do
        _pf=$(sb_in_root "$(sb_plan_file "$_g")")
        printf '\001X %s\tplan\t\n' "$_g"
        [ -z "$_d" ] || [ "$_g" != "$_active" ] || printf '\001X %s\trun\ta driver is on it (pid %s)\n' "$_g" "$_d"
        ! awk '/^## / { exit } { s = tolower($0); gsub(/^[ \t*]+/, "", s) } s ~ /^ask first([:*]|$)/ { f = 1; exit } END { exit !f }' "$_pf" || printf '\001X %s\task\t\n' "$_g"
        sb_blocking_items < "$_pf" | awk -F '\t' -v g="$_g" '$1 == "ITEM" && $3 != "-" { print "\001X " g "\tblock\t" $3 }'
      done
      [ "${1:-}" != run ] || _sb_ready_seen "$_sb_rt"
      for _k in D:done O:open R:roadmap; do
        printf '\001%s\n' "${_k%%:*}"
        _v=$(sb_in_root "$(sb_"${_k#*:}"_view)"); [ ! -f "$_v" ] || { cat "$_v"; echo; }
      done
    )
  done | LC_ALL=C awk -v waits="$([ "${1:-}" != waits ] || echo 1)" -f "$SB_SCRIPTS/ready.awk"
}
# _sb_ready_seen TOP: the marks of this project's pending gates that a lane or a worktree is on.
_sb_ready_seen() {
  _sb_dn=$(sb_in_root "$(sb_done_view)"); [ -f "$_sb_dn" ] || _sb_dn=/dev/null
  _sb_pend=$(_sb_pending_names "$_sb_dn"); [ -n "$_sb_pend" ] || return 0
  ps -axo args= 2>/dev/null | sed -n 's/^[^ ]*sh [^ ]*lane\(-remote\)\{0,1\}\.sh \([a-z0-9][a-z0-9-]*\).*/\2/p' | sort -u | while IFS= read -r _g; do
    ! printf '%s\n' "$_sb_pend" | grep -qxF -- "$_g" || printf '\001X %s\trun\ta lane is on it\n' "$_g"
  done
  git -C "$1" worktree list --porcelain 2>/dev/null | awk '/^worktree / { w = substr($0, 10) } /^branch / { b = $2; sub(/.*\//, "", b); print b "\t" w }' |
  while IFS="$(printf '\t')" read -r _b _w; do
    [ "$_w" != "$1" ] && [ -d "$_w" ] || continue
    # The longest gate, shipped ones too, that the branch's last part is, or begins with: "sign-in"
    # is not being built by a branch of the shipped gate "sign-in-by-email".
    _b=${_b#draft-}; _b=${_b#intake-}
    _g=$({ printf '%s\n' "$_sb_pend"; sed -n 's/^## //p' "$_sb_dn"; } | awk -v b="$_b" '(b == $0 || index(b, $0 "-") == 1) && length($0) > length(m) { m = $0 } END { print m }')
    [ -n "$_g" ] && printf '%s\n' "$_sb_pend" | grep -qxF -- "$_g" || continue
    _gd=$(git -C "$_w" rev-parse --absolute-git-dir 2>/dev/null) || continue
    if { printf '%s\n' "$_gd/logs/HEAD"; git -C "$_w" --no-optional-locks -c core.quotePath=false status --porcelain -uall 2>/dev/null | sed "s|^...|$_w/|; s|.* -> |$_w/|"; } |
       while IFS= read -r _f; do [ -e "$_f" ] && find "$_f" -prune -mmin "-${SB_READY_QUIET:-90}"; done 2>/dev/null | grep -q .; then
      printf '\001X %s\trun\ta session is on it in %s\n' "$_g" "$_w"
    else
      printf '\001X %s\tquiet\tbegun in %s, where nothing has changed for %s minutes\n' "$_g" "$_w" "${SB_READY_QUIET:-90}"
    fi
  done
}
# _sb_pending_names DONE: _sb_pending_gates in one pass, given the done record's view.
_sb_pending_names() {
  _sb_pn=$(sb_in_root "$(sb_roadmap_view)"); [ -f "$_sb_pn" ] || return 0
  awk -v donef="$1" 'BEGIN { while ((getline l < donef) > 0) if (l ~ /^## /) done[substr(l, 4)] = 1 }
    /^## Tooling fixes/ { s = 1; next } /^## / { s = 0 } s { next }
    /^### / { g = substr($0, 5); if (!(g in done)) print g; next }
    /^- [a-z0-9][a-z0-9-]*: / { g = substr($0, 3); sub(/:.*/, "", g); if (!(g in done)) print g }' "$_sb_pn"
}
# sb_ready_head: the rows on stdin as one line a person can read.
sb_ready_head() {
  awk -F '\t' '{ n[$4]++ } END {
    printf "%d running, %d ready, %d waiting on gates, %d on the owner", n["running"], n["ready"], n["gate"], n["owner"]
    if (n["question"]) printf ", %d on open questions that carry a recommendation", n["question"]
    if (n["unclear"]) printf ", %d not saying what they wait for", n["unclear"]
    if (n["held"]) printf ", %d held", n["held"]
    print "" }'
}
# sb_ready_list: the rows on stdin in words, one gate a line, grouped by state, the held ones named
# together.
sb_ready_list() {
  awk -F '\t' '
    # A project is named by its last folder, or its whole path where two share one.
    function name(   b) { if ($1 == ".") return $2; b = $1; sub(/.*\//, "", b); return (last[b] > 1 ? $1 : b) "/" $2 }
    { r[NR] = $0; b = $1; sub(/.*\//, "", b); if (!($1 in seen)) { seen[$1] = 1; last[b]++ } }
    END { for (i = 1; i <= NR; i++) { $0 = r[i]; one() }
      m = split("running ready gate owner question unclear", k, " ")
      for (i = 1; i <= m; i++) printf "%s", t[k[i]]
      for (i = 1; i <= no; i++) printf "  held, %s: %s\n", o[i], h[o[i]] }
    function one(   w) {
      if ($4 == "held") { h[$5] = h[$5] (h[$5] == "" ? "" : ", ") name(); if (!($5 in s)) { s[$5] = 1; o[++no] = $5 }; return }
      w = $4 == "gate" ? "waits on " $5 : $4 == "owner" || $4 == "question" ? "waits on the question " $5 : $4 == "unclear" ? $5 : $4 ($5 == "" ? "" : ", " $5)
      if ($4 == "ready") w = "ready" ($3 == "line" ? ", one line" : ", written out") ($5 == "" ? "" : "; " $5)
      t[$4] = t[$4] "  " name() ": " w "\n"
    }'
}
# sb_later_order: this project's one-line gates in the order to take them: those ready, or whose
# line does not say, in roadmap order; then those that wait on something. Held ones are left out.
# As <gate>TAB<state>TAB<detail>. sb_later_pick: the first of them, and what was passed over for it,
# as <gate>TAB<words>.
# _sb_here: this project as sb_ready_rows names it.
_sb_here() {
  _sb_lo=$(cd "${SB_ROOT:-.}" && pwd -P); _sb_lt=$(git -C "$_sb_lo" rev-parse --show-toplevel 2>/dev/null) && _sb_lt=$(cd "$_sb_lt" && pwd -P) || _sb_lt=$_sb_lo
  _sb_lo=${_sb_lo#"$_sb_lt"}; _sb_lo=${_sb_lo#/}
  printf '%s\n' "${_sb_lo:-.}"
}
sb_later_order() {
  sb_ready_rows | awk -F '\t' -v p="$(_sb_here)" '$1 != p || $3 != "line" || $4 == "held" { next }
    $4 == "ready" || $4 == "unclear" { print $2 "\t" $4 "\t" $5; next }
    { w[++n] = $2 "\t" $4 "\t" $5 } END { for (i = 1; i <= n; i++) print w[i] }'
}
sb_later_pick() {
  _sb_lr=$(sb_later_order); [ -n "$_sb_lr" ] || return 0
  _sb_lg=$(printf '%s\n' "$_sb_lr" | awk -F '\t' '{ print $1; exit }')
  # Passed over: the lines that stand before it in the roadmap and wait on something.
  _sb_ld=$(sb_in_root "$(sb_done_view)"); [ -f "$_sb_ld" ] || _sb_ld=/dev/null
  # ENVIRON, not -v: some awks refuse a newline there.
  _sb_pending_names "$_sb_ld" | R=$_sb_lr awk -F '\t' -v g="$_sb_lg" '
    BEGIN { m = split(ENVIRON["R"], r, "\n"); for (i = 1; i <= m; i++) { split(r[i], x, "\t"); st[x[1]] = x[2]; d[x[1]] = x[3] } }
    $0 == g { exit }
    ($0 in st) { out = out (out == "" ? "" : "; ") $0 " (waits on " (st[$0] == "gate" ? "" : "the question ") d[$0] ")" }
    END { print g "\t" (out == "" ? "" : "passed over: " out) }'
}

# The active list ("roadmap": {"active": N}): at most N gates written out and not shipped. New work
# waits as a one-line Later gate (the backlog), and one joins only when a place is free.
# sb_active_max: N; status 1 when the key is absent, or is no whole number of 1 or more
# (check-config.sh refuses that), and then nothing anywhere changes.
sb_active_max() {
  _sb_am=$(sb_flatten < "${SB_ROOT:-.}/.claude/serial-build.json" 2>/dev/null) && _sb_am=$(sb_get "$_sb_am" roadmap.active 2>/dev/null) || return 1
  case "$_sb_am" in ''|*[!0-9]*|0*) return 1 ;; esac
  printf '%s\n' "$_sb_am"
}
# sb_active_list: the one place the list is counted, from sb_ready_rows. Nothing when off. Else
# tab-separated lines:
#   max N, active A (written out, not shipped, not held), free F, backlog B (one-line, not held)
#   pick <gate> <how many pending gates wait on it>   each backlog gate that can be picked now (its
#                                   stage not held, nothing it names left to wait for), in roadmap order
#   next <gate> <why it>            the one that joins next: the most waited on, then roadmap order
#   write <gate> <why it>           each that may be written out now, best first: the picks while a
#                                   place is free; with none free, only those every active gate is
#                                   stuck behind, or the list would never move
#   open <gate>                     the written-out gate to take next: the first that waits on no gate
# SB_ACTIVE_TAKEN: one-line gates, space-separated, that a lane holds (lanes.sh): written out in a
# clone, or about to be, while origin still has one line. Each takes a place like a written-out gate,
# and is printed as "lane <gate>" (a held stage's is neither).
sb_active_list() {
  _sb_an=$(sb_active_max) || return 0
  _sb_al=; ! sb_lanes_on || _sb_al=1
  sb_ready_rows waits | PLANS=$(sb_plans) awk -F '\t' -v p="$(_sb_here)" -v max="$_sb_an" -v lanes="$_sb_al" '
    BEGIN { m = split(ENVIRON["PLANS"], x, "\n"); for (i = 1; i <= m; i++) plan[x[i]] = 1
      m = split(ENVIRON["SB_ACTIVE_TAKEN"], x, " "); for (i = 1; i <= m; i++) taken[x[i]] = 1 }
    $1 != p { next }
    { ord[++k] = $2; form[$2] = $3; st[$2] = $4; said[$2] = $5; held[$2] = ($6 == 1 || $4 == "held"); on[$2] = $7 }
    function why(g) {
      if (n[g]) return n[g] " pending gate(s) wait on it, the most of any that can be picked (roadmap order breaks a tie)"
      return "no pending gate waits on any that can be picked, and it is the first of those in roadmap order"
    }
    # best SET: the most waited on of SET not listed yet, then roadmap order.
    function best(set,   i, g, b) {
      for (i = 1; i <= k; i++) { g = ord[i]; if ((g in set) && !(g in listed) && (b == "" || n[g] > n[b])) b = g }
      return b
    }
    END {
      for (i = 1; i <= k; i++) { g = ord[i]; m = split(on[g], x, ", "); for (j = 1; j <= m; j++) n[x[j]]++ }
      for (i = 1; i <= k; i++) {
        g = ord[i]
        if (held[g]) continue
        if (form[g] == "line" && (g in taken)) { act[g] = 1; a++; lane[g] = 1; continue }
        if (form[g] == "full") { act[g] = 1; a++; if (first == "") first = g; if (open == "" && st[g] != "gate") open = g; continue }
        b++
        # A line that says nothing of what it waits for is taken as before (sb_later_order).
        if (st[g] == "ready" || (st[g] == "unclear" && said[g] == "says nothing of what it waits for")) pick[g] = 1
      }
      free = max - a; if (free < 0) free = 0
      printf "max\t%d\nactive\t%d\nfree\t%d\nbacklog\t%d\n", max, a, free, b
      for (i = 1; i <= k; i++) if (ord[i] in pick) printf "pick\t%s\t%d\n", ord[i], n[ord[i]]
      if (open == "") open = first
      if (open != "") printf "open\t%s\n", open
      for (i = 1; i <= k; i++) if (ord[i] in lane) printf "lane\t%s\n", ord[i]
      # Stuck: every active gate waits, itself or through other active gates, on a backlog gate.
      # Without lanes a gate already planned is built whatever it names.
      if (a && !free) {
        do { more = 0
          for (g in act) {
            if ((g in stuck) || (g in lane) || (!lanes && (g in plan))) continue
            m = split(on[g], x, ", ")
            for (j = 1; j <= m; j++) if (form[x[j]] == "line" || (x[j] in stuck)) { stuck[g] = 1; more = 1; break }
          }
        } while (more)
        all = 1; for (g in act) if (!(g in stuck)) all = 0
        if (all) {
          for (g in act) seen[g] = 1
          do { more = 0
            for (g in seen) { m = split(on[g], x, ", "); for (j = 1; j <= m; j++) if ((x[j] in form) && !(x[j] in seen)) { seen[x[j]] = 1; more = 1 } }
          } while (more)
          for (g in seen) if (g in pick) forced[g] = 1
        }
      }
      while ((g = best(forced)) != "") {
        listed[g] = 1; w = "every active gate waits on a gate in the backlog, so it joins although the list is full; " why(g)
        if (!nx++) printf "next\t%s\t%s\n", g, w
        printf "write\t%s\t%s\n", g, w
      }
      while ((g = best(pick)) != "") {
        listed[g] = 1
        if (!nx++) printf "next\t%s\t%s\n", g, why(g)
        if (free) printf "write\t%s\t%s\n", g, why(g)
      }
    }'
}
# sb_active_get KEY: the first KEY line of sb_active_list's lines on stdin, without the key.
sb_active_get() { awk -F '\t' -v k="$1" '$1 == k { sub(/^[^\t]*\t/, ""); print; exit }'; }
# sb_active_line: the active list in one line; nothing when off.
sb_active_line() {
  sb_active_list | awk -F '\t' '{ n[$1]++; if (n[$1] == 1) v[$1] = $2 }
    END { if (!NR) exit
      printf "Active list: %d of %d; %d in the backlog.", v["active"], v["max"], v["backlog"]
      if (v["next"] != "") printf " The next to join is %s.", v["next"]
      else if (v["backlog"] + 0) printf " None of them can be picked yet."
      if (n["write"] && !(v["free"] + 0)) printf " It joins now, over the limit: every active gate waits on the backlog."
      print "" }'
}

# A per-user, per-project scratch directory for markers and stamps. It lives in
# the temp directory, never in the project, so nothing needs gitignoring and a
# reboot only costs one re-run of the checks.
sb_state_dir() {
  _sb_key=$(printf '%s' "$SB_ROOT" | cksum | awk '{print $1}')
  _sb_dir="${TMPDIR:-/tmp}"
  _sb_dir="${_sb_dir%/}/serial-build-$(id -u)/$_sb_key"
  mkdir -p "$_sb_dir" 2>/dev/null
  printf '%s\n' "$_sb_dir"
}

# sb_session_file SESSION: the projects whose inbox the session touched, one folder per line, so
# the stop hook checks each whichever folder the session started in. Per user, outside every project.
sb_session_file() {
  _sb_dir="${TMPDIR:-/tmp}"
  printf '%s/serial-build-%s/session-%s\n' "${_sb_dir%/}" "$(id -u)" "$1"
}

# The path the red lock's marker had up to 0.18.0. Nothing takes that lock now (the red-breaker
# works in a clone outside the project, so nobody has to be kept out of the checkout), and
# red-guard.sh removes a marker an older version left. The path stays because the review hold,
# the standing order, the spend record and the proof marker are kept beside it, under the same
# key: the repository's shared .git (kept across reboots, and one per project whichever
# worktree asks), keyed by the project's physical path. Status 1 outside git.
sb_red_lock() {
  _sb_c=$(cd "$SB_ROOT" 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P) || return 1
  [ -n "$_sb_c" ] || return 1
  _sb_k=$(cd "$SB_ROOT" && pwd -P | cksum | awk '{print $1}')
  printf '%s/serial-build/red-lock-%s\n' "$_sb_c" "$_sb_k"
}

# sb_review_hold: the file advance.sh writes when a build session changed what only the owner
# decides, naming each change; while it stands nothing ships (ship-gate.sh refuses), and only
# advance.sh --reviewed, on the owner's word, removes it. Beside the red lock where there is a
# repository (shared by every worktree, kept across reboots), else in the temp folder.
sb_review_hold() {
  if _sb_l=$(sb_red_lock); then printf '%s/advance-unreviewed-%s\n' "${_sb_l%/*}" "${_sb_l##*/red-lock-}"
  else printf '%s/advance-unreviewed\n' "$(sb_state_dir)"; fi
}
# sb_hold_hard FILE: the hold names a change that stops everything, not only acceptance: one
# advance.sh marked hard, or (as 0.16.0 and 0.17.0 wrote it) any line naming docs/plan.md's
# top block or the red lane's record.
sb_hold_hard() { awk -F '\t' '$1 == "hard" || $NF ~ /^docs\/plan\.md \(/ { f = 1 } END { exit !f }' "$1"; }

# sb_standing: the owner's standing approvals in the loaded config (SB_CFG), one "- <approval>" line
# each, then the spend allowance when standing.spend_usd is set. Empty when there are none. An
# approval that lasts "until <gate> ships" (or "has shipped", "is shipped") is left out once that
# gate has shipped: it has run out, and a session told it would act on it.
sb_standing() {
  _sb_n=$(sb_count "$SB_CFG" standing.approvals); _sb_i=0
  while [ "$_sb_i" -lt "$_sb_n" ]; do
    _sb_a=$(sb_get "$SB_CFG" "standing.approvals.$_sb_i"); _sb_i=$((_sb_i + 1))
    _sb_g=$(printf '%s\n' "$_sb_a" | sed -nE 's/.*[Uu]ntil `*([a-z0-9][a-z0-9-]*)`* (ships|has shipped|is shipped).*/\1/p' | head -n 1)
    [ -n "$_sb_g" ] && sb_gate_shipped "$_sb_g" && continue
    printf -- '- %s\n' "$_sb_a"
  done
  if _sb_s=$(sb_get "$SB_CFG" standing.spend_usd) && [ -n "$(sb_spend_allowance "$_sb_s")" ]; then
    printf -- '- spend up to $%s per task on third-party spend: money a third party bills, such as infrastructure and services you create (a Railway service, a database, a domain) and paid APIs you call, recurring ones included. Claude Code sessions are not spend: they run on the owner'"'"'s Claude login and bill nothing, so never count, estimate or limit them. Before creating anything a third party bills, estimate its cost and record it with: sh "%s/scripts/next-step.sh" spend <dollars> "<what>" [--per-day] (it refuses a spend the budget cannot cover; then park the question instead); record --stopped "<what>" when you tear it down. The allowance is a total, and a recurring item counts for every day it runs; one billing more than $1 a day is reported to the owner as soon as it starts, the rest afterwards\n' "$_sb_s" "$SB_PLUGIN"
  fi
}

# sb_spend_allowance DOLLARS: DOLLARS when it allows any spend, else nothing. A budget or
# standing.spend_usd of 0 (0, 0.0, 0.00) pre-approves nothing, the same as leaving it out: it
# is not a budget already reached.
sb_spend_allowance() {
  case "${1:-}" in *[1-9]*) printf '%s\n' "$1" ;; *) : ;; esac
}

# The project's spend record: the third-party spend sessions recorded (a Railway service, a
# database, a domain, a paid API; never a Claude session, which bills nothing), beside the red lock for the same reasons as the order. One line each:
# <epoch>TAB<YYYY-MM-DD>TAB<dollars>TAB<once|per-day|stopped>TAB<what>.
sb_spend_file() {
  if _sb_o=$(sb_red_lock); then printf '%s/spend-%s\n' "${_sb_o%/*}" "${_sb_o##*/red-lock-}"; else printf '%s/spend\n' "$(sb_state_dir)"; fi
}
# sb_spend_total [SINCE]: dollars recorded since the epoch SINCE (default 0, everything): a one-off
# amount once, a per-day amount for every day begun between its recording and its "stopped" line
# (or now), so a recurring service keeps counting until it is torn down.
sb_spend_total() {
  _sb_f=$(sb_spend_file); [ -f "$_sb_f" ] || { echo 0; return; }
  awk -F '\t' -v since="${1:-0}" -v now="$(date +%s)" '
    $4 == "stopped" { stop[$5] = $1; next }
    $1 + 0 >= since + 0 { n++; at[n] = $1; amt[n] = $3; kind[n] = $4; what[n] = $5 }
    END {
      for (i = 1; i <= n; i++) {
        if (kind[i] != "per-day") { t += amt[i]; continue }
        end = (what[i] in stop && stop[what[i]] >= at[i]) ? stop[what[i]] : now
        t += amt[i] * (int((end - at[i]) / 86400) + 1)
      }
      printf "%.2f\n", t + 0
    }' "$_sb_f"
}
# sb_spend_running: the recurring things recorded and not yet torn down, one "<what> ($N/day since
# <date>)" line each.
sb_spend_running() {
  _sb_f=$(sb_spend_file); [ -f "$_sb_f" ] || return 0
  awk -F '\t' '$4 == "stopped" { delete run[$5]; next } $4 == "per-day" { run[$5] = $5 " ($" $3 "/day since " $2 ")" } END { for (k in run) print run[k] }' "$_sb_f" | LC_ALL=C sort
}

# The owner's standing order ("build until <gate>"), for SB_ROOT, beside the red lock for the same
# reasons: one per project whichever worktree asks, and kept across a reboot. Outside git, in the
# state folder. Lines: gate=<slug>, date=<YYYY-MM-DD>, words=<what the owner said>.
sb_order_file() {
  if _sb_o=$(sb_red_lock); then printf '%s/order-%s\n' "${_sb_o%/*}" "${_sb_o##*/red-lock-}"; else printf '%s/order\n' "$(sb_state_dir)"; fi
}
# sb_order_live: true while a standing order exists and its gate is still a gate of the roadmap,
# written out or as a Later line, outside the tooling fixes. A gate that shipped, or left the
# roadmap any other way (split in two, renamed, dropped), ends the order. Sets SB_ORDER_GATE,
# SB_ORDER_DATE, SB_ORDER_WORDS and SB_ORDER_AGENT_DEMOS (the gates the owner's confirmed order
# brief lists as "Demo by: agent", space-separated).
sb_order_live() {
  _sb_f=$(sb_order_file); [ -f "$_sb_f" ] || return 1
  SB_ORDER_GATE=$(sed -n 's/^gate=//p' "$_sb_f" | head -n 1)
  SB_ORDER_DATE=$(sed -n 's/^date=//p' "$_sb_f" | head -n 1)
  SB_ORDER_WORDS=$(sed -n 's/^words=//p' "$_sb_f" | head -n 1)
  SB_ORDER_AGENT_DEMOS=$(sed -n 's/^agent_demos=//p' "$_sb_f" | head -n 1)
  [ -n "$SB_ORDER_GATE" ] || return 1
  if [ -n "${SB_NEXT:-}" ]; then [ "$(sb_next_gate "$SB_ORDER_GATE")" = pending ]; else sb_roadmap_gate "$SB_ORDER_GATE"; fi
}
# A project that keeps its own roadmap and commands names, as "driver.next", the command that
# says what is next in place of next-step.sh; advance.sh sets SB_NEXT to it. sb_next_gate SLUG
# asks that command "gate SLUG" and prints "pending" or "shipped"; status 1 when it is no gate.
sb_next_gate() {
  (cd "$SB_ROOT" && sh -c "$SB_NEXT"' "$@"' sb gate "$1" 2>/dev/null) | sed -n 's/^status: //p' | head -n 1 | grep -Ex 'pending|shipped'
}
# sb_hooks_on: false when the project switched the plugin's hooks off ("hooks": false) and keeps
# only its scripts, as a project with its own hooks and commands does. Needs SB_CFG.
sb_hooks_on() {
  [ "$(sb_get "$SB_CFG" hooks 2>/dev/null)" != false ]
}
# sb_roadmap_gate SLUG: true when SLUG is a gate of docs/roadmap.md, as a "### SLUG" section or a
# "- SLUG: " Later line, outside "## Tooling fixes". Compared as text, never as a pattern.
sb_roadmap_gate() {
  _sb_rv=$(sb_in_root "$(sb_roadmap_view)")
  [ -f "$_sb_rv" ] && awk -v g="$1" '
    /^## Tooling fixes/ { s = 1; next } /^## / { s = 0 }
    !s && ($0 == "### " g || index($0, "- " g ": ") == 1) { f = 1 }
    END { exit !f }' "$_sb_rv"
}

# What the owner settled for every gate of the project, in its config ("autonomy"), so that no
# driver stops for it gate by gate. Read from the file each time, like the layout, so a script
# that has not loaded the config can ask.
# sb_auto_plans: "autonomy": {"plans": "reviewed"}: a plan draft that is saved, so reviewed, is
# approved without the owner and without a standing order, by the rule an order approves one by
# (every question it raises carries a recommendation, none marked "Owner only", no "Ask first").
# sb_auto_demos: "autonomy": {"demos": "agent"}: every gate is accepted on its proofs once its
# red record is clear, with no demo of the owner's and no order brief listing it; the owner
# demos a finished stage.
sb_auto_plans() { [ "$(_sb_auto plans)" = reviewed ]; }
sb_auto_demos() { case "$(_sb_auto demos)" in agent|run) true ;; *) false ;; esac; }
# sb_demos_run: "autonomy.demos": "run", where the demo-runner agent runs each gate's whole demo
# in the owner's place (every step, judgement and break step included) and a pass accepts the gate.
sb_demos_run() { [ "$(_sb_auto demos)" = run ]; }
_sb_auto() { _sb_au=$(sb_flatten < "${SB_ROOT:-.}/.claude/serial-build.json" 2>/dev/null) && sb_get "$_sb_au" "autonomy.$1" 2>/dev/null; }
# sb_auto_hold: the files of the project that match a pattern under "autonomy": {"hold": [...]},
# one per line. A build's or commit's change to one stops the driver until the owner has read
# it, whatever "autonomy" or a standing order lets through: the project's spec, its glossary,
# its rules. Tracked and untracked files, less what git ignores; patterns as "red.test_paths".
sb_auto_hold() {
  _sb_ah=$(sb_flatten < "${SB_ROOT:-.}/.claude/serial-build.json" 2>/dev/null) || return 0
  _sb_ahp=$(_sb_ahi=0 _sb_ahn=$(sb_count "$_sb_ah" autonomy.hold)
    while [ "$_sb_ahi" -lt "$_sb_ahn" ]; do sb_get "$_sb_ah" "autonomy.hold.$_sb_ahi"; _sb_ahi=$((_sb_ahi + 1)); done)
  [ -n "$_sb_ahp" ] || return 0
  (cd "${SB_ROOT:-.}" && { git ls-files -co --exclude-standard 2>/dev/null || find . -type f | sed 's#^\./##'; }) |
  P=$_sb_ahp awk 'BEGIN {
      n = split(ENVIRON["P"], p, "\n")
      for (i = 1; i <= n; i++) { r = p[i]; gsub(/[][\\.?+(){}|^$]/, "\\\\&", r); gsub(/\*+\/?/, ".*", r); re[i] = "^" r "$" }
    }
    { for (i = 1; i <= n; i++) if (p[i] != "" && $0 ~ re[i]) { print; next } }' | LC_ALL=C sort -u
}
# sb_auto_held PATH: PATH matches a pattern under "autonomy.hold".
sb_auto_held() {
  _sb_ah=$(sb_flatten < "${SB_ROOT:-.}/.claude/serial-build.json" 2>/dev/null) || return 1
  sb_get "$_sb_ah" 'autonomy.hold.#' >/dev/null 2>&1 || return 1
  [ "$(sb_count "$_sb_ah" autonomy.hold)" -gt 0 ] && sb_match_any "$1" "$_sb_ah" autonomy.hold
}
# The words that open an acceptance made by that setting (next-step.sh writes them, ship-gate.sh
# knows them).
SB_AUTO_ACCEPT='Project setting autonomy.demos = agent'
SB_RUN_ACCEPT='Project setting autonomy.demos = run'

# The proof marker's path, for SB_ROOT, beside the red lock for the same reason.
# A script that re-runs proofs holds it, because a proof may change the tree on
# purpose and undo the change at its end (a planted-violation check), and the
# stop hook must not test the half-changed tree. Status 1 outside git.
sb_proof_marker() {
  _sb_l=$(sb_red_lock) || return 1
  printf '%s/proofs-%s\n' "${_sb_l%/*}" "${_sb_l##*/red-lock-}"
}

# sb_proof_hold NAME: takes the proof marker for this script (pid $$, NAME being
# the script's file name). Status 1, taking nothing, while a live run holds it.
# The caller releases it with sb_proof_release in its EXIT trap, and turns
# INT, TERM and HUP into an exit so the trap runs.
sb_proof_hold() {
  _sb_m=$(sb_proof_marker) || return 0
  sb_proof_running >/dev/null && return 1
  mkdir -p "${_sb_m%/*}" && printf '%s %s\n' "$$" "$1" > "$_sb_m"
}
sb_proof_release() {
  _sb_m=$(sb_proof_marker) || return 0
  [ "$(cut -d ' ' -f 1 "$_sb_m" 2>/dev/null)" = "$$" ] && rm -f "$_sb_m"
  return 0
}

# sb_proof_running: the proof marker's holder, as sb_marker_live reports it
# (2 is a stale marker, left by a run that died).
sb_proof_running() {
  _sb_m=$(sb_proof_marker) || return 1
  sb_marker_live "$_sb_m"
}

# What a plan says, read one way everywhere. Only the plan's top block, before its first "## "
# section, counts: a line in the demo brief or the red record that happens to look the same is not one.
# sb_demo_by: who the plan on stdin says runs its demo, "agent" or "owner", read loosely
# ("Demo by: agent (why)", "**Demo by:** owner"); nothing when it has no such line.
# A plan in the short lane is written "Demo by: agent (short lane)": it has no demo because its
# lane says so. Once the gate has left the short lane (sb_lane below) that line no longer holds,
# and the owner demos it.
sb_demo_by() {
  awk '/^## / { exit } { t = tolower($0); gsub(/^[ \t*]+/, "", t) }
    t ~ /^lane[*]*:/ && lane == "" { sub(/^lane[*]*:[* \t]*/, "", t); split(t, w, /[^a-z]/); lane = w[1] }
    t ~ /^demo by[*]*:/ && by == "" { sub(/^demo by[*]*:[* \t]*/, "", t); split(t, w, /[^a-z]/); by = w[1]; shortby = (t ~ /\(short lane\)/) }
    END { if (by == "") exit; if (by == "agent" && shortby && lane != "short") by = "owner"; print by }'
}
# sb_lane: the lane the plan on stdin is in, "short" or "full", from the "Lane:" line of its top
# block (read as loosely as Demo by). A plan with no such line is full. sb_lane_line: that line.
sb_lane() {
  awk '/^## / { exit } { t = tolower($0); gsub(/^[ \t*]+/, "", t) }
    t ~ /^lane[*]*:/ { sub(/^lane[*]*:[* \t]*/, "", t); split(t, w, /[^a-z]/); if (w[1] == "short") s = 1; exit }
    END { print (s ? "short" : "full") }'
}
sb_lane_line() { awk '/^## / { exit } { t = tolower($0); gsub(/^[ \t*]+/, "", t) } t ~ /^lane[*]*:/ { print; exit }'; }
# sb_lane_words: that line for a message, or that the plan has none.
sb_lane_words() { _sb_l=$(sb_lane_line); printf '%s\n' "${_sb_l:-its plan has no Lane: line}"; }
# sb_plan_proofs: the commands of the Proof block of the plan on stdin (the indented lines under
# a line starting "Proof"), one per line.
sb_plan_proofs() {
  awk '/^## / { exit } /^Proof/ { on = 1; next } on && /^(    |\t)/ { sub(/^(    |\t)/, ""); print; next } on && NF { on = 0 }'
}

# sb_suite_runs CMD TEST: CMD, a red finding's reproduce command, only runs the finding's own
# test file TEST with the project's single-file test command: "red.test_command" in SB_CFG with
# TEST (or TEST::<one test in it>) where {file} stands, TEST being under "red.test_paths". The
# project's suite runs every file there, so such a command proves nothing the suite does not:
# ship-gate.sh leaves it out of the done entry. A project with no "red.test_command", a command
# with anything more in it (a variable in front, a second command), or a test outside the test
# paths never matches, so its reproduce command is kept. Needs SB_CFG.
sb_suite_runs() {
  [ -n "${2:-}" ] && [ "$2" != - ] || return 1
  _sb_tc=$(sb_get "${SB_CFG:-}" red.test_command 2>/dev/null) || return 1
  [ "$(sb_count "$SB_CFG" red.test_paths)" -gt 0 ] || return 1
  printf '%s\n' "$2" | sb_filter "$SB_CFG" red.test_paths | grep -q . || return 1
  SB_C=$1 SB_TC=$_sb_tc SB_F=$2 LC_ALL=C awk 'BEGIN {
    tc = ENVIRON["SB_TC"]; c = ENVIRON["SB_C"]; f = ENVIRON["SB_F"]
    i = index(tc, "{file}"); if (!i) exit 1
    pre = substr(tc, 1, i - 1); suf = substr(tc, i + 6)
    if (length(c) < length(pre) + length(suf) || substr(c, 1, length(pre)) != pre) exit 1
    c = substr(c, length(pre) + 1)
    if (substr(c, length(c) - length(suf) + 1) != suf) exit 1
    mid = substr(c, 1, length(c) - length(suf))
    if (mid == f) exit 0
    if (substr(mid, 1, length(f) + 2) != f "::") exit 1
    gsub(/\[/, "", mid); gsub(/\]/, "", mid)
    exit (mid ~ "[^A-Za-z0-9_.:/=,+@%-]")
  }'
}
# sb_red_repros PLAN: the reproduce command of each red finding in PLAN the owner did not demote,
# in the order first found, the latest command of a finding found twice: one
# "<red-slug><TAB>suite|proof<TAB><command>" line each, "suite" where sb_suite_runs says the
# project's suite runs it (by the test the finding recorded, or the one it was re-pinned to),
# "proof" where it must be kept as a proof of its own. A finding with no command is left out.
sb_red_repros() {
  LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$1" | awk -F '\t' '
    $1 == "DEMOTE" { dem[$2] = 1 }
    $1 == "REPIN" { rp[$2] = $3 }
    $1 == "FIND" { t[$3] = $4; c[$3] = $5; if (!($3 in seen)) { seen[$3] = 1; order[++n] = $3 } }
    END { for (i = 1; i <= n; i++) { s = order[i]; if (!(s in dem) && c[s] != "-" && c[s] != "")
      printf "%s\t%s\t%s\t%s\n", s, t[s], ((s in rp) ? rp[s] : "-"), c[s] } }' |
  while IFS="$(printf '\t')" read -r _sb_s _sb_t _sb_r _sb_c; do
    if sb_suite_runs "$_sb_c" "${_sb_t%@*}" || sb_suite_runs "$_sb_c" "${_sb_r%@*}"; then _sb_k=suite; else _sb_k=proof; fi
    printf '%s\t%s\t%s\n' "$_sb_s" "$_sb_k" "$_sb_c"
  done
}
# sb_elsewhere_missing PLAN: the kinds of finding with no record of where else in the repository the
# same fault was looked for, as "<kind><TAB><red-slug>, <red-slug>", one per line. The record is a
# line in the body of a commit made since the plan was added, naming any finding of the kind:
#   Elsewhere (red-<slug>, red-<slug>): <what was searched>; <each file:line and what is wrong, or nothing>
# Only that it is there and says something is checked, never what it says. Only findings of runs
# whose line says "Elsewhere due." count (red-file.sh writes it since 0.42.0), so a
# run filed before then owes nothing; nor does a demoted finding.
sb_elsewhere_missing() {
  _sb_ea=$(sb_plan_added)
  [ -n "$_sb_ea" ] || return 0
  _sb_es=$(git log --format='%n%B' "$_sb_ea..HEAD" 2>/dev/null | LC_ALL=C awk '
    function flush(   i, s, n, w, k) {
      i = index(cur, ")"); s = substr(cur, i + 1); sub(/^[ \t]*:/, "", s)
      if (i && s ~ /[^ \t.;:]/) { n = split(substr(cur, 1, i - 1), w, /[^a-z0-9-]+/); for (k = 1; k <= n; k++) if (w[k] != "") print w[k] }
      cur = ""
    }
    /^[ \t]*Elsewhere \(/ { flush(); cur = $0; sub(/^[^(]*\(/, "", cur); next }
    /^[ \t]*$/ || /^[A-Z][a-z]*-[A-Za-z-]*: / || /^Closes: / { flush(); next }  # a blank line or a trailer ends it
    cur != "" { cur = cur " " $0 }
    END { flush() }')
  LC_ALL=C awk -f "$SB_SCRIPTS/red-record.awk" "$1" | SAID=$_sb_es awk -F '\t' '
    BEGIN { n = split(ENVIRON["SAID"], w, "\n"); for (i = 1; i <= n; i++) said[w[i]] = 1 }
    $1 == "DEMOTE" { dem[$2] = 1 }
    $1 == "FIND" { f++; r[f] = $2; s[f] = $3; k[f] = $3; if (match($6, /Kind: `[^`]*`/)) k[f] = substr($6, RSTART + 7, RLENGTH - 8) }
    $1 == "RUN" && $9 ~ / Elsewhere due\./ { due[$2] = 1 }
    END {
      for (i = 1; i <= f; i++) {
        if (!(r[i] in due) || (s[i] in dem)) continue
        if (!(k[i] in slugs)) { order[++m] = k[i]; slugs[k[i]] = s[i] } else slugs[k[i]] = slugs[k[i]] ", " s[i]
        if (s[i] in said) ok[k[i]] = 1
      }
      for (i = 1; i <= m; i++) if (!(order[i] in ok)) printf "%s\t%s\n", order[i], slugs[order[i]]
    }'
}
# sb_gate_proofs PLAN: every command that must pass before the gate of PLAN ships, one per line:
# its Proof block's, then each red finding's reproduce command that is a proof of its own
# (sb_red_repros). ship-gate.sh runs exactly these, and run-proofs.sh --plan records a pass of
# exactly these, so the two never disagree on what "every proof" is.
sb_gate_proofs() {
  { sb_plan_proofs < "$1"; sb_red_repros "$1" | awk -F '\t' '$2 == "proof" { print $3 }'; } | sed '/^$/d; /^-$/d'
}

# The record run-proofs.sh --plan leaves when every proof of the gate in flight passed, so
# ship-gate.sh need not run them a second time on the same commit. It is one line,
# "pass<TAB><gate><TAB><key>", in the state folder beside red-status.sh's remembered verdicts.
# It is only ever a pass: a run removes it before it starts and writes it only at its end, so a
# run that failed, died, or was made while a service was still starting leaves nothing behind
# to be believed later (the fault of a verdict remembered from a bad moment).
sb_proofs_record() { printf '%s/proofs-passed\n' "$(sb_state_dir)"; }
# sb_proofs_key CMDS: what a pass of the commands CMDS stands for, as
# "<commit> <checksum of CMDS> <checksum of every file git does not track and does not ignore>".
# Status 1, printing nothing, where no pass can be recorded or believed: outside git, with no
# commit, or while any tracked file in the checkout differs from the commit (staged or not, in
# this project or beside it), since that tree is one no commit names. A new commit, a proof
# command added, dropped, reordered or reworded, and a file that appeared, changed or went all
# give another key. What git ignores (a dependency folder, a database's files) is not seen: after
# a change there, run the proofs again.
sb_proofs_key() {
  _sb_top=$(git -C "$SB_ROOT" rev-parse --show-toplevel 2>/dev/null) || return 1
  _sb_h=$(git -C "$SB_ROOT" rev-parse -q --verify HEAD 2>/dev/null) || return 1
  [ -z "$(git -C "$_sb_top" status --porcelain --untracked-files=no 2>/dev/null | head -n 1)" ] || return 1
  _sb_u=$(cd "$_sb_top" && git -c core.quotePath=false ls-files --others --exclude-standard 2>/dev/null |
    grep -v -e '\.claude/worktrees/' -e '\.claude/settings\.local\.json$' -e '^\.DS_Store$' -e '/\.DS_Store$' | LC_ALL=C sort |
    while IFS= read -r _sb_f; do printf '%s %s\n' "$(sb_sum "$_sb_f")" "$_sb_f"; done | sb_hash)
  printf '%s %s %s\n' "$_sb_h" "$(printf '%s\n' "$1" | sb_hash)" "$_sb_u"
}

# Stages. The roadmap groups its gates under "## Stage: <name>" headings. When ship-gate.sh ships
# the last gate of a stage (no gate left under the heading, written out or on a Later line), the
# gate's done entry carries "Stage demo owed: <name>": the owner runs one demo of the whole stage
# on the running product, and ship-gate.sh --stage-demo records it as an entry carrying
# "Stage demo: <name>". The "regressions" stage, which only holds gates moved back, has none.
# sb_stage_open NAME [EXCEPT]: the roadmap still holds a gate of the stage NAME, other than the
# gate EXCEPT.
sb_stage_open() {
  _sb_rv=$(sb_in_root "$(sb_roadmap_view)")
  [ -f "$_sb_rv" ] && awk -v h="## Stage: $1" -v x="${2:-}" '
    /^(```|~~~)/ { fence = !fence } fence { next }
    /^## / { on = ($0 == h); later = 0; next }
    !on { next }
    /^### / { later = 0; if (substr($0, 5) != x) f = 1; next }
    { t = tolower($0); gsub(/^[ \t*]+/, "", t) }
    t ~ /^later[ \t]*(\([^)]*\))?[ \t]*:/ { later = 1; next } /^#/ { later = 0 }
    later && /^- [a-z0-9][a-z0-9-]*: / { s = substr($0, 3); sub(/:.*/, "", s); if (s != x) f = 1 }
    END { exit !f }' "$_sb_rv"
}
# sb_stages_owed: the stages whose demo the owner owes, one name per line, in the order their
# last gates shipped: marked owed in docs/done.md with no demo of the stage recorded after it,
# and no gate back in the roadmap under the stage (a stage given a new gate waits for that one).
sb_stages_owed() {
  _sb_dv=$(sb_in_root "$(sb_done_view)")
  [ -f "$_sb_dv" ] || return 0
  awk '/^Stage demo owed: / { n = substr($0, 18); if (!(n in o)) ord[++k] = n; o[n] = 1 }
    /^Stage demo: / { o[substr($0, 13)] = 0 }
    END { for (i = 1; i <= k; i++) if (o[ord[i]]) print ord[i] }' "$_sb_dv" |
  while IFS= read -r _sb_s; do sb_stage_open "$_sb_s" || printf '%s\n' "$_sb_s"; done
}

# The marker stop-checks.sh holds while it runs a checks.on_stop rule, so a
# script can wait on the suite by its pid, which no process-list pattern can
# match by mistake (the waiter's own command among them). Nothing waits on it
# now: the red snapshot did, while a cache the suite wrote could void a red run.
sb_suite_marker() { printf '%s/stop-suite\n' "$(sb_state_dir)"; }
sb_suite_running() { sb_marker_live "$(sb_suite_marker)"; }

# sb_marker_live FILE: FILE holds "<pid> <script name>". Prints the pid. Status 0
# while that process is alive and, where ps can tell, still that script (so a
# reused pid does not count); 2 when the marker is stale; 1 when there is none.
sb_marker_live() {
  _sb_m=$1
  [ -f "$_sb_m" ] || return 1
  read -r _sb_pid _sb_name < "$_sb_m" 2>/dev/null
  printf '%s\n' "${_sb_pid:-?}"
  case "$_sb_pid" in '' | *[!0-9]*) return 2 ;; esac
  kill -0 "$_sb_pid" 2>/dev/null || return 2
  if _sb_args=$(ps -p "$_sb_pid" -o args= 2>/dev/null) && [ -n "$_sb_args" ]; then
    case "$_sb_args" in *"${_sb_name:-?}"*) ;; *) return 2 ;; esac
  fi
  return 0
}

# sb_outside_project PATH: PATH is absolute and lies outside SB_ROOT, the
# repository's top, and its shared .git, so writing it changes nothing in the project.
sb_outside_project() {
  case "$1" in /*) ;; *) return 1 ;; esac
  # A symlink is judged by where it points, which the caller cannot see here.
  [ -L "$1" ] && return 1
  case "$1" in *..*) return 1 ;; esac
  _sb_d=$(dirname "$1")
  while [ ! -d "$_sb_d" ]; do _sb_d=$(dirname "$_sb_d"); done
  _sb_p="$(cd "$_sb_d" && pwd -P)/${1#"$_sb_d"/}"
  # Some shells keep a leading // from pwd -P; compare with single slashes.
  _sb_p=$(printf '%s' "$_sb_p" | sed 's#//*#/#g')
  _sb_q=$(printf '%s' "$1" | sed 's#//*#/#g')
  for _sb_r in "$SB_ROOT" "$(cd "$SB_ROOT" && pwd -P)" "$(git -C "$SB_ROOT" rev-parse --show-toplevel 2>/dev/null)" \
      "$(cd "$SB_ROOT" && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P)"; do
    [ -n "$_sb_r" ] || continue
    _sb_r=$(printf '%s' "$_sb_r" | sed 's#//*#/#g')
    case "$_sb_q/" in "$_sb_r"/*) return 1 ;; esac
    case "$_sb_p/" in "$_sb_r"/*) return 1 ;; esac
  done
  return 0
}

# sb_threat_model VALUE: prints the project's threat model, the doc section that
# says which actors and setups its checks defend against and which they do not.
# VALUE is the config's "threat_model": "<path>" (the whole file) or
# "<path>#<anchor>" (the section under the heading with that anchor, written as
# GitHub writes one: lowercase, punctuation dropped, spaces as hyphens, up to
# the next heading of the same or a higher level; fenced code is never read as
# a heading). The path is relative to SB_ROOT. Status 1, with the reason as the
# output, when the path is not a file inside the project, the anchor names no
# heading, or the text is empty.
sb_threat_model() {
  _sb_tp=${1%%#*} _sb_ta=
  case "$1" in *#*) _sb_ta=${1#*#} ;; esac
  case "$_sb_tp" in
    ''|/*|*..*) printf '"threat_model" must name a file inside the project, as <path> or <path>#<anchor>: %s\n' "$1"; return 1 ;;
  esac
  [ -f "$SB_ROOT/$_sb_tp" ] || { printf '"threat_model" names %s, which does not exist\n' "$_sb_tp"; return 1; }
  if ! _sb_tt=$(LC_ALL=C awk -v a="$_sb_ta" '
      function slug(s) { s = tolower(s); gsub(/[^a-z0-9 _-]/, "", s); gsub(/ /, "-", s); return s }
      /^(```|~~~)/ { fence = !fence }
      !fence && /^#+[ \t]/ {
        lvl = match($0, /[^#]/) - 1
        if (on && lvl <= level) exit
        if (!on && a != "") { t = $0; sub(/^#+[ \t]+/, "", t); sub(/[ \t#]+$/, "", t); if (slug(t) == tolower(a)) { on = 1; level = lvl; next } }
      }
      a == "" || on { print }
      END { if (a != "" && !on) exit 2 }' "$SB_ROOT/$_sb_tp"); then
    printf '"threat_model" names the heading #%s, and %s has no heading with that anchor\n' "$_sb_ta" "$_sb_tp"; return 1
  fi
  printf '%s\n' "$_sb_tt" | grep -q '[^[:space:]]' || { printf '"threat_model" names %s, which is empty\n' "$1"; return 1; }
  printf '%s\n' "$_sb_tt" | sed '/[^[:space:]]/,$!d'
}

# The plan's task lines, read one way everywhere. A task is a list item ("-", "*", "+", "1.",
# "1)"), indented or not, opening with a checkbox: "[ ]" (any spaces inside, or none) is open,
# "[x]" or "[X]" is done. Only the plan's top block, before its first "## " section, holds tasks.
SB_TASK_RE='^[ \t]*([-*+]|[0-9]+[.)])[ \t]+\[[ \txX]*\]'
# sb_unticked: the text of each open task in the plan on stdin, after its checkbox.
sb_unticked() {
  SB_TASK_RE=$SB_TASK_RE awk 'BEGIN { re = ENVIRON["SB_TASK_RE"] } /^## / { exit }
    match($0, re) { box = substr($0, 1, RLENGTH); if (box !~ /[xX]\]$/) { t = substr($0, RLENGTH + 1); sub(/^[ \t]+/, "", t); print t } }'
}
# sb_task_shapes: top-block lines that look like a task but are not one the scripts read (a
# checkbox with no list marker, or no space after the marker), each as "line<TAB>text".
sb_task_shapes() {
  SB_TASK_RE=$SB_TASK_RE awk 'BEGIN { re = ENVIRON["SB_TASK_RE"] } /^## / { exit }
    /^[ \t]*([-*+]|[0-9]+[.)])?[ \t]*\[[ \txX]*\]/ && !match($0, re) { print NR "\t" $0 }'
}

# _sb_pending_gates: every gate of the roadmap that has not shipped, written out or a one-line
# Later gate, one per line.
_sb_pending_gates() {
  _sb_pg=$(sb_in_root "$(sb_roadmap_view)"); [ -f "$_sb_pg" ] || return 0
  awk '/^## Tooling fixes/ { s = 1; next } /^## / { s = 0 } s { next }
    /^### / { print substr($0, 5); next }
    /^- [a-z0-9][a-z0-9-]*: / { g = substr($0, 3); sub(/:.*/, "", g); print g }' "$_sb_pg" |
  while IFS= read -r _sb_pgg; do sb_gate_shipped "$_sb_pgg" || printf '%s\n' "$_sb_pgg"; done
}

# sb_abs_path PATH: PATH with its ".." and links resolved, for a folder that may not be there
# yet: the nearest folder that exists is resolved, and the rest is kept as written.
sb_abs_path() {
  _sb_ap=${1%/} _sb_at=
  while [ -n "$_sb_ap" ] && [ ! -d "$_sb_ap" ]; do _sb_at="/${_sb_ap##*/}$_sb_at"; case "$_sb_ap" in */*) _sb_ap=${_sb_ap%/*} ;; *) _sb_ap=. ;; esac; done
  printf '%s%s\n' "$(cd "${_sb_ap:-/}" && pwd -P)" "$_sb_at"
}

# sb_blocking_items: reads a plan's top block (stdin) for its "Blocking open questions:" list, the
# one reading next-step.sh, advance.sh, plan-draft.sh and sb_plan_questions share. The list runs
# from that line to the next blank line, "## " heading, or unindented line that opens another
# field ("Ask first:", "New open questions ...", "Demo by:"; not "Recommendation:"), however its
# lines are indented. It is written inline ("slug, what it is; slug, ...") or as bullets
# ("- slug: the question. Recommendation: ..."), or both. Rows, tab-separated:
#   LIST                              the line is there
#   NONE                              it says none (and holds no bullet)
#   ITEM  inline|bullet  <slug or ->  <text>   an inline piece that starts with a slug, or a bullet
#   SPAN  <first line>  <last line>   the lines the list takes, for a rewrite
sb_blocking_items() {
  LC_ALL=C awk '
    function clean(s) { gsub(/[*`]/, "", s); gsub(/\t/, " ", s); sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function flushb(   g) {
      if (cur == "") return
      g = "-"; if (match(cur, /^[a-z0-9][a-z0-9-]*/)) g = substr(cur, 1, RLENGTH)
      printf "ITEM\tbullet\t%s\t%s\n", g, cur; nb++; cur = ""
    }
    function close_(   n, i, x, item) {
      flushb(); on = 0
      if (nb == 0 && tolower(inl) ~ /^none([^a-z0-9-]|$)/) print "NONE"
      else if (tolower(inl) !~ /^none([^a-z0-9-]|$)/) {
        n = split(inl, item, /[,;]/)
        for (i = 1; i <= n; i++) { x = item[i]; sub(/^[ \t]+/, "", x); sub(/[ \t]+$/, "", x)
          if (match(x, /^[a-z0-9][a-z0-9-]*/)) printf "ITEM\tinline\t%s\t%s\n", substr(x, 1, RLENGTH), x }
      }
      printf "SPAN\t%d\t%d\n", first, last
    }
    /^## / { if (on) close_(); body = 1 }
    body { next }
    { t = clean($0) }
    on {
      if (!NF) close_()
      else if ($0 ~ /^[ \t]*[-+*][ \t]+/) { flushb(); cur = t; sub(/^[-+*][ \t]+/, "", cur); last = NR; next }
      else if ($0 ~ /^[^ \t]/ && t ~ /^[A-Z][A-Za-z ]*:/ && tolower(t) !~ /^recommendation:/) close_()
      else if (tolower(t) ~ /^(ask first|new open questions)/) close_()
      else { if (cur != "") cur = cur " " t; else inl = inl " " t; last = NR; next }
    }
    !seen && t ~ /^Blocking open questions:/ { seen = 1; on = 1; first = NR; last = NR; inl = t; sub(/^[^:]*:[ \t]*/, "", inl); print "LIST"; next }
    END { if (on) close_() }'
}

# sb_plan_questions [OPENFILE [GATE]]: the questions a plan or a plan draft (stdin) puts to the owner in
# its top block, as tab-separated rows, so the script that decides whether a standing order may
# approve a draft (next-step.sh) and the one that records what was taken (advance.sh) read them
# the same way. OPENFILE is the project's docs/open.md, where a blocking question's text lives.
#
#   LIST  blocking|new                        the list is there ("Blocking open questions:",
#                                             "New open questions ...")
#   ASK                                       an "Ask first" line
#   Q     blocking|new  <slug or ->  take|stop  <why it stops, or ->  <its recommendation, or ->
#
# A question is "take" only on positive proof: its slug can be read, its text (the bullet for a
# new question, its docs/open.md section for a blocking one) carries "Recommendation:" followed
# by words, and nowhere says "Owner only (" or "Owner only:", the marker for a question no
# recommendation settles (spend beyond the budget, something destroyed or not undoable, a floor).
# A list that is there but says neither "none" nor a question that can be read is a "stop" row.
#
# GATE, the gate whose plan this is, lets a marker name the gate it holds:
# "Owner only (spend), gate <slug>: <why>". Such a marker does not hold the plan of another gate,
# so a draft that split the spend off into its own gate is not stopped by it; the question is
# then read as any other (take on a recommendation). It holds as an unscoped marker does when
# GATE is not given, when it names GATE itself, or when the gate it names is not a gate of the
# roadmap that has yet to ship: nothing is let through on a slug that names nothing to stop at.
sb_plan_questions() {
  # The plan is read from stdin, never named: a plan given as the first argument (where the open
  # questions file goes) would leave awk waiting on stdin for ever, as a session once found.
  case "${1:-}" in *plan.md|*/plans/*.md)
    printf 'sb_plan_questions: %s is a plan; give the plan on stdin (sb_plan_questions [OPEN [GATE]] < PLAN)\n' "$1" >&2; return 2 ;;
  esac
  _sb_pq_others=
  [ -z "${2:-}" ] || _sb_pq_others=$(_sb_pending_gates | grep -vxF -- "$2")
  _sb_pq_floor=; [ "$(_sb_auto floor_changes)" = agent ] && _sb_pq_floor=1
  # The owner reasons, one per line: a floor mark whose question names one still holds.
  _sb_pq_reasons=$(_n=$(_sb_auto 'owner_reasons.#') && _i=0 && while [ "$_i" -lt "${_n:-0}" ]; do _sb_auto "owner_reasons.$_i"; _i=$((_i + 1)); done)
  # The plan is read twice, once for its blocking list (sb_blocking_items), so it is kept.
  _sb_pq_plan=$(cat)
  _sb_pq_blk=$(printf '%s\n' "$_sb_pq_plan" | sb_blocking_items)
  printf '%s\n' "$_sb_pq_plan" | SB_PQ_BLK=$_sb_pq_blk SB_PQ_REASONS=$_sb_pq_reasons SB_PQ_OTHERS=$_sb_pq_others awk -v openf="${1:-}" -v oname="$(sb_open_file)" -v flooragent="$_sb_pq_floor" '
    function asked(s) { s = tolower(s); gsub(/^[ \t*]+/, "", s); return s ~ /^ask first([:*]|$)/ }
    function clean(s) { gsub(/[*`]/, "", s); gsub(/\t/, " ", s); sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function isnone(v) { return tolower(v) ~ /^none([^a-z0-9-]|$)/ }
    # rec TEXT: the recommendation TEXT carries, to the end of its paragraph; empty for none.
    function rec(s,   r, i) {
      if (!match(tolower(s), /recommendation:/)) return ""
      r = substr(s, RSTART + RLENGTH); i = index(r, "\n\n"); if (i) r = substr(r, 1, i - 1)
      gsub(/\n/, " ", r); sub(/^[ \t]+/, "", r); sub(/[ \t]+$/, "", r); return r
    }
    # held TEXT: TEXT carries an "Owner only" marker that holds this plan: any marker but one
    # that names another gate of the roadmap, still to ship, as the gate it holds, and, under
    # "autonomy": {"floor_changes": "agent"}, one whose reason is "floor" (read as any question),
    # unless the question names one of autonomy.owner_reasons or a new noun, adapter, surface or
    # external: those stay with the owner under the setting too, however they were marked.
    function owners(s,   l, i, n, r) {
      l = tolower(s); gsub(/[ \t\n]+/, " ", l)
      if (l ~ /new (noun|adapter|surface|external)/) return 1
      # A reason is named by any of its telling words, read by their first seven letters
      # ("overclaiming" is named by "overclaim", "owner privacy" by "privacy"): a floor mark is
      # let through only when it names none, so a near miss holds rather than passes.
      n = split(tolower(ENVIRON["SB_PQ_REASONS"]), r, /[^a-z]+/)
      for (i = 1; i <= n; i++) {
        if (length(r[i]) < 7 || r[i] ~ /^(include|without|whether|because|another|through)/) continue
        if (index(l, substr(r[i], 1, 7))) return 1
      }
      return 0
    }
    function held(s,   t, g) {
      t = tolower(s)
      while (match(t, /owner only[ \t]*[(:]/)) {
        t = substr(t, RSTART)
        if (flooragent && !owners(s) && match(t, /^owner only[ \t]*\([ \t]*floor[ \t]*\)/)) { t = substr(t, RLENGTH + 1); continue }
        if (!match(t, /^owner only[ \t]*\([^)]*\)[ \t]*,?[ \t]*gate[ \t]+[a-z0-9][a-z0-9-]*/)) return 1
        g = substr(t, 1, RLENGTH); sub(/.*[ \t]/, "", g)
        if (!(g in other)) return 1
        t = substr(t, RLENGTH + 1)
      }
      return 0
    }
    function row(kind, slug, text,   r, why) {
      r = rec(text)
      if (held(text)) why = "it is marked Owner only"
      else if (r == "") why = "it carries no recommendation"
      else if (slug == "-") why = "its slug cannot be read"
      printf "Q\t%s\t%s\t%s\t%s\t%s\n", kind, slug, (why == "" ? "take" : "stop"), (why == "" ? "-" : why), (r == "" ? "-" : r)
    }
    # newhead V: the "New open questions" heading V, read to its colon, opens the list.
    function newhead(v) {
      innew = 1
      if (v ~ /:/) sub(/^[^:]*:[ \t]*/, "", v); else v = ""
      if (isnone(v)) read = 1; else if (v != "") { cur = v; flush() }
    }
    function flush(   slug) {
      if (cur == "") return
      slug = "-"; if (match(cur, /^[a-z0-9][a-z0-9-]*:/)) slug = substr(cur, 1, RLENGTH - 1)
      row("new", slug, cur); cur = ""; read = 1
    }
    BEGIN {
      no = split(ENVIRON["SB_PQ_OTHERS"], og, "\n"); for (i = 1; i <= no; i++) if (og[i] != "") other[og[i]] = 1
      if (openf != "") while ((getline l < openf) > 0) {
        if (l ~ /^## /) { s = substr(l, 4); isopen[s] = 1; continue }
        if (s != "") { gsub(/[*`\t]/, " ", l); sub(/[ \t]+$/, "", l); otext[s] = otext[s] l "\n" }
      }
    }
    /^## / { body = 1 }
    body { next }
    { t = clean($0) }
    # A heading that wraps before its colon goes on until the line that has one; a blank line
    # or a bullet ends it as it stands.
    inhead && NF && $0 !~ /^[ \t]*[-+*][ \t]+/ { hv = hv " " t; if (hv ~ /:/) { inhead = 0; newhead(hv) } next }
    inhead { inhead = 0; newhead(hv) }
    innew && !NF { next }
    innew && /^[ \t]*[-+*][ \t]+/ { flush(); cur = $0; sub(/^[ \t]*[-+*][ \t]+/, "", cur); cur = clean(cur); if (isnone(cur)) { cur = ""; read = 1 } next }
    innew && /^[ \t]/ && cur != "" { cur = cur " " t; next }
    innew { flush(); innew = 0 }
    t ~ /^New open questions/ {
      haven = 1
      if (t ~ /:/) newhead(t); else { inhead = 1; hv = t }
      next
    }
    asked($0) { ask = 1 }
    END {
      if (inhead) newhead(hv)
      flush()
      # The blocking list, as sb_blocking_items read it. A bullet whose slug is no open question
      # is a stop of its own: a question raised in this plan goes under "New open questions".
      nbk = split(ENVIRON["SB_PQ_BLK"], bk, "\n"); haveb = 0; bnone = 0
      for (i = 1; i <= nbk; i++) { split(bk[i], f, "\t"); if (f[1] == "LIST") haveb = 1; else if (f[1] == "NONE") bnone = 1 }
      if (haveb) {
        print "LIST\tblocking"
        if (!bnone) {
          for (i = 1; i <= nbk; i++) {
            if (split(bk[i], f, "\t") < 4 || f[1] != "ITEM") continue
            x = f[3]
            if (x in isopen) { if (!(x in done)) { done[x] = 1; found++; row("blocking", x, otext[x] (f[2] == "bullet" ? "\n\n" f[4] : "")) } }
            else if (f[2] == "bullet") { bad++; printf "Q\tblocking\t%s\tstop\tit is not a question that is open in %s: answer it there, or raise it under New open questions\t-\n", x, oname }
          }
          if (!found && !bad) print "Q\tblocking\t-\tstop\tit names no question that is open in " oname "\t-"
        }
      }
      if (haven) {
        print "LIST\tnew"
        if (!read) print "Q\tnew\t-\tstop\tthe list says neither none nor a question that can be read\t-"
      }
      if (ask) print "ASK"
    }'
}

# sb_red_uncovered: reads red-record.awk's rows on stdin and prints, one "<n><TAB><text>" line
# each, the attacks of the plan's "Tried to break" list that the red record has not covered, in
# list order; nothing when every one is covered. Once any run names a listed attack ([T3]),
# coverage is by attack: a run covers what its findings and attempts name, a partial run counts
# with the run after it, and a top-up run ("Top-up run.") and a delta run add to the run before
# them. A record in which no run names one is counted the old way, by its declared attempts:
# every attack is covered when a run (or a partial run with the run after it) declares at least
# as many attempts as the list has, and none is otherwise, since nothing says which were tried.
sb_red_uncovered() {
  awk -F '\t' '
    $1 == "TRIED" { T = $2 + 0 } $1 == "TITEM" { item[$2] = $3 }
    $1 == "RUN" { nr++; kind[nr] = ($9 ~ / Partial run\./ ? "p" : $9 ~ / Top-up run\./ ? "t" : $9 ~ / Delta run\./ ? "d" : "f"); decl[nr] = ($3 ~ /^[0-9]+$/ ? $3 + 0 : 0) }
    $1 == "COVER" { tagged = 1; n = split($3, w, " "); for (i = 1; i <= n; i++) cov[$2, w[i]] = 1 }
    END {
      if (!tagged) {
        most = 0; prev = 0
        for (r = 1; r <= nr; r++) if (kind[r] == "p") prev = decl[r]; else { if (decl[r] > most) most = decl[r]; if (prev + decl[r] > most) most = prev + decl[r]; prev = 0 }
        if (most < T) for (i = 1; i <= T; i++) printf "%d\t%s\n", i, item[i]
        exit
      }
      done = 0; started = 0
      for (r = 1; r <= nr; r++) {
        if (kind[r] == "p") { for (i = 1; i <= T; i++) pend[i] = ((r, i) in cov); havepend = 1; continue }
        if (kind[r] == "f" || (kind[r] == "d" && havepend) || !started) { for (i = 1; i <= T; i++) cur[i] = (havepend && pend[i]) || ((r, i) in cov) }
        else for (i = 1; i <= T; i++) if ((r, i) in cov) cur[i] = 1
        started = 1; havepend = 0
        all = 1; for (i = 1; i <= T; i++) if (!cur[i]) all = 0
        if (all) done = 1
      }
      if (done) exit
      for (i = 1; i <= T; i++) if (!cur[i]) printf "%d\t%s\n", i, item[i]
    }'
}

# sb_hash: a short checksum of stdin.
sb_hash() {
  cksum | awk '{print $1 "-" $2}'
}

# The inbox directory, relative to the root, or nothing when the inbox is off.
sb_inbox() {
  sb_get "$SB_CFG" inbox 2>/dev/null
}

# sb_inbox_items DIR: each item waiting in the inbox other than its README.
sb_inbox_items() {
  [ -d "$SB_ROOT/$1" ] || return 0
  (cd "$SB_ROOT/$1" && find . -mindepth 1 -maxdepth 1 ! -name README.md ! -name .DS_Store | sed 's|^\./||' | sort)
}

# sb_run_rule CMD FILE: runs CMD with sh from the project root, output to FILE.
sb_run_rule() {
  (cd "$SB_ROOT" && sh -c "$1") > "$2" 2>&1
}

# Which session made a change, for the end-of-turn check: a session that ends its turn on failing
# tests is kept working only when it made at least one of the failing changes, since another
# session (a driver's build, say) may be mid-task in the same checkout.
# sb_started_file SESSION: the marker the session-start hook leaves when SESSION starts (per user).
sb_started_file() {
  _sb_dir="${TMPDIR:-/tmp}"
  printf '%s/serial-build-%s/started-%s\n' "${_sb_dir%/}" "$(id -u)" "$1"
}
# sb_touched_file SESSION: the files of SB_ROOT that SESSION's edit tools (Edit, Write, MultiEdit,
# NotebookEdit) wrote, one path from the project root per line (hooks/scripts/touch-record.sh).
sb_touched_file() { printf '%s/touched-%s\n' "$(sb_state_dir)" "$1"; }
# sb_mine SESSION: of the files on stdin (paths from SB_ROOT), those SESSION made: one its edit
# tools wrote, or one changed on disk since it started (by a command it ran, say) that no other
# session's edit tools wrote since. A file that is gone counts as its own. Without a session, or
# with no marker of its start (a session from before this check knew of sessions), every file is
# its own, as the check always took them.
sb_mine() {
  _sb_st=$(sb_started_file "${1:-}")
  if [ -z "${1:-}" ] || [ ! -f "$_sb_st" ]; then cat; return 0; fi
  _sb_me=$(sb_touched_file "$1")
  _sb_ot=$(find "$(sb_state_dir)" -name 'touched-*' ! -name "touched-$1" -newer "$_sb_st" 2>/dev/null)
  while IFS= read -r _sb_f; do
    [ -n "$_sb_f" ] || continue
    if [ -f "$_sb_me" ] && grep -qxF -- "$_sb_f" "$_sb_me"; then printf '%s\n' "$_sb_f"; continue; fi
    if [ ! -e "$SB_ROOT/$_sb_f" ]; then printf '%s\n' "$_sb_f"; continue; fi
    [ -n "$(find "$SB_ROOT/$_sb_f" -prune -newer "$_sb_st" 2>/dev/null)" ] || continue
    if [ -n "$_sb_ot" ] && printf '%s\n' "$_sb_ot" | while IFS= read -r _sb_o; do grep -qxF -- "$_sb_f" "$_sb_o" && exit 0; done; then continue; fi
    printf '%s\n' "$_sb_f"
  done
}
# sb_unpushed_files: the files of SB_ROOT changed by commits not yet on the remote's default branch
# (origin/HEAD, else origin/main or origin/master), from where they part; nothing without such a
# remote branch. For an on_stop rule with "unpushed": true (issue 74).
sb_unpushed_files() {
  _sb_ub=$(git -C "$SB_ROOT" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) || _sb_ub=
  if [ -z "$_sb_ub" ]; then
    for _sb_c in origin/main origin/master; do
      git -C "$SB_ROOT" rev-parse -q --verify "$_sb_c" >/dev/null 2>&1 && { _sb_ub=$_sb_c; break; }
    done
  fi
  [ -n "$_sb_ub" ] || return 0
  (cd "$SB_ROOT" && git -c core.quotePath=false diff --no-renames --name-only --relative "$_sb_ub...HEAD" -- . "$SB_NOT_WORKTREES" "$SB_NOT_LOCAL" 2>/dev/null) |
    sed '/^$/d' | sb_drop_local | LC_ALL=C sort -u
}

# sb_seed_checkout TOP DIR THERE: gives a new checkout of the repository whose top is TOP (DIR, its
# top; THERE, the project's folder in it) the untracked files the project's tests need, by the rule
# Claude Code uses for a worktree: every ignored file a .worktreeinclude names is copied (never one
# git tracks, and never over a file already there), and every folder worktree.symlinkDirectories
# names in .claude/settings.json (the project's at SB_ROOT, then TOP's) is linked. The red lane's
# clones and the plan drafts' worktrees are cut with it, so a test cache listed there (a
# .testmondata) makes their first run of the touched tests a short one, not the whole suite.
sb_seed_checkout() {
  (cd "$1" && git -c core.quotePath=false ls-files -z --others --ignored --exclude-per-directory=.worktreeinclude 2>/dev/null) |
    tr '\0' '\n' | sed '/^$/d' | while IFS= read -r _sb_f; do
      (cd "$1" && git check-ignore -q -- "$_sb_f") || continue
      [ -f "$1/$_sb_f" ] && [ ! -e "$2/$_sb_f" ] || continue
      mkdir -p "$2/$(dirname "$_sb_f")" && cp -p "$1/$_sb_f" "$2/$_sb_f"
    done
  for _sb_p in "$SB_ROOT|$3" "$1|$2"; do
    _sb_from=${_sb_p%%|*} _sb_to=${_sb_p#*|}
    if [ -f "$_sb_from/.claude/settings.json" ] && _sb_ln=$(sb_flatten < "$_sb_from/.claude/settings.json" 2>/dev/null); then
      _sb_k=0 _sb_m=$(sb_count "$_sb_ln" worktree.symlinkDirectories)
      while [ "$_sb_k" -lt "$_sb_m" ]; do
        _sb_d=$(sb_get "$_sb_ln" "worktree.symlinkDirectories.$_sb_k")
        if [ -n "$_sb_d" ] && [ -e "$_sb_from/$_sb_d" ] && [ ! -e "$_sb_to/$_sb_d" ] && [ ! -L "$_sb_to/$_sb_d" ]; then
          mkdir -p "$(dirname "$_sb_to/$_sb_d")" && ln -s "$_sb_from/$_sb_d" "$_sb_to/$_sb_d"
          # A link is not the folder a ".venv/" ignore rule names, so a clone ignores it by path.
          # A worktree shares its exclude file with the checkout it came from, so it is left alone.
          if [ -d "$2/.git" ]; then
            _sb_r=${_sb_to#"$2"}; _sb_r=${_sb_r#/}
            mkdir -p "$2/.git/info" && printf '/%s\n' "${_sb_r:+$_sb_r/}$_sb_d" >> "$2/.git/info/exclude"
          fi
        fi
        _sb_k=$((_sb_k + 1))
      done
    fi
    [ "$SB_ROOT" = "$1" ] && break
  done
  return 0
}

# Files with uncommitted changes under SB_ROOT, one per line, relative to it:
# modified, staged, deleted, and untracked-but-not-ignored. Works from a
# subfolder of a larger repository and in a repository with no commits yet.
# Names with a newline in them are not supported.
# Agents' worktrees (.claude/worktrees/) and Claude Code's per-user permission
# file (.claude/settings.local.json) are never part of the project's changes, and neither
# is a new file the driver left untracked by rule (sb_drop_aside).
sb_changed_files() {
  (
    cd "$SB_ROOT" || exit 0
    if git rev-parse -q --verify HEAD >/dev/null 2>&1; then
      git -c core.quotePath=false diff --no-renames --name-only -z --relative HEAD -- . "$SB_NOT_WORKTREES" "$SB_NOT_LOCAL"
    else
      git -c core.quotePath=false diff --no-renames --name-only -z --relative --cached -- . "$SB_NOT_WORKTREES" "$SB_NOT_LOCAL"
      git -c core.quotePath=false diff --no-renames --name-only -z --relative -- . "$SB_NOT_WORKTREES" "$SB_NOT_LOCAL"
    fi
    git -c core.quotePath=false ls-files -z --others --exclude-standard -- . "$SB_NOT_WORKTREES" "$SB_NOT_LOCAL"
  ) 2>/dev/null | tr '\0' '\n' | sed '/^$/d' | sb_drop_local | sb_drop_aside | LC_ALL=C sort -u
}
# The new files the driver left untracked by rule, for SB_ROOT, beside the red lock for the same
# reasons as the order: one path from the project root per line. A commit session of advance.sh
# was shown the file and did not commit it (it is not the gate's work: a tool's or a demo's own
# output, a scratch file), or it is in the inbox; so it stays where it is, is never deleted or
# ignored, and stops counting as the project's uncommitted work.
sb_aside_file() {
  if _sb_o=$(sb_red_lock); then printf '%s/left-untracked-%s\n' "${_sb_o%/*}" "${_sb_o##*/red-lock-}"; else printf '%s/left-untracked\n' "$(sb_state_dir)"; fi
}
# sb_drop_aside: drops from a path list (stdin, relative to SB_ROOT) each file that is recorded
# as left alone and is still untracked, whatever its content now (a tool's output is rewritten by
# every run). One that git now tracks, because someone added it, counts again.
sb_drop_aside() {
  _sb_a=$(sb_aside_file)
  if [ ! -s "$_sb_a" ]; then cat; return 0; fi
  # Only a path the record names is looked at, so thousands of other new files cost nothing.
  _sb_in=$(cat)
  _sb_drop=$(printf '%s\n' "$_sb_in" | grep -xF -f "$_sb_a" | while IFS= read -r _sb_p; do
    git -C "$SB_ROOT" ls-files --error-unmatch -- "$_sb_p" >/dev/null 2>&1 || printf '%s\n' "$_sb_p"
  done)
  if [ -z "$_sb_drop" ]; then printf '%s\n' "$_sb_in"; else printf '%s\n' "$_sb_in" | grep -vxF -e "$_sb_drop"; fi | sed '/^$/d'
  return 0
}
# Drops agent worktrees and the per-user permissions file from a path list; git
# pathspec exclusions miss a folder it has collapsed into one entry.
sb_drop_local() {
  grep -v -e '^\.claude/worktrees$' -e '^\.claude/worktrees/' -e '^\.claude/settings\.local\.json$'
  return 0
}
SB_NOT_WORKTREES=':(exclude).claude/worktrees'
SB_NOT_LOCAL=':(exclude).claude/settings.local.json'

# sb_tracked_changes [COMMIT]: the files git tracks under SB_ROOT whose content in the working
# tree differs from COMMIT (default HEAD), one per line, relative to SB_ROOT. An untracked file
# is never listed, ignored or not, so a tool cache or a stray file is not a change.
sb_tracked_changes() {
  (cd "$SB_ROOT" && git -c core.quotePath=false diff --no-renames --name-only -z --relative "${1:-HEAD}" -- . "$SB_NOT_WORKTREES" "$SB_NOT_LOCAL") 2>/dev/null |
    tr '\0' '\n' | sed '/^$/d' | sb_drop_local | LC_ALL=C sort -u
}
# sb_drop_caches: drops from a path list what a test run or a tool leaves behind, whether or not
# the project ignores it: Python, Node and coverage caches, virtual environments, editor litter.
sb_drop_caches() {
  LC_ALL=C awk '{
    n = split($0, part, "/")
    for (i = 1; i <= n; i++) {
      p = part[i]
      if (p ~ /^(__pycache__|node_modules|htmlcov|coverage\.xml|\.venv|\.tox|\.nox|\.DS_Store|\.hypothesis|\.nyc_output)$/) next
      if (p ~ /^\.[A-Za-z0-9_-]*cache$/ || p ~ /^\.coverage(\..*)?$/ || p ~ /\.(pyc|pyo)$/) next
    }
    print
  }'
}
# The marker red-guard.sh leaves in the .git of each clone it cuts for a red-breaker: the
# project's physical path, then the commit the clone was cut at.
SB_CLONE_MARK=serial-build-red-clone
# sb_red_clone PATH: the top of the red-breaker's clone PATH lies in. Status 1 when PATH is in no
# such clone (the project itself, a worktree of it, anywhere else).
sb_red_clone() {
  _sb_d=$1
  while [ ! -d "$_sb_d" ]; do _sb_d=$(dirname "$_sb_d"); done
  _sb_t=$(sb_checkout_top "$(cd "$_sb_d" && pwd -P)") || return 1
  [ -f "$_sb_t/.git/$SB_CLONE_MARK" ] && printf '%s\n' "$_sb_t"
}

# sb_filter FLAT PREFIX: prints the lines of stdin (paths) that match one of the
# patterns in the array at PREFIX, in one awk pass however many paths there
# are; an absent array passes every path. Same pattern rules as sb_match.
sb_filter() {
  if ! sb_get "$1" "$2.#" >/dev/null; then cat; return 0; fi
  _sb_pats=$(_sb_k=0; _sb_m=$(sb_count "$1" "$2"); while [ "$_sb_k" -lt "$_sb_m" ]; do sb_get "$1" "$2.$_sb_k"; _sb_k=$((_sb_k + 1)); done)
  SB_PATS=$_sb_pats LC_ALL=C awk '
    BEGIN {
      n = split(ENVIRON["SB_PATS"], p, "\n"); re = ""
      for (i = 1; i <= n; i++) {
        if (p[i] == "") continue
        r = ""; s = p[i]; L = length(s)
        for (j = 1; j <= L; j++) {
          c = substr(s, j, 1)
          if (c == "*") {
            k = j
            while (substr(s, j + 1, 1) == "*") j++
            if (j > k && substr(s, j + 1, 1) == "/") j++
            r = r ".*"
          } else if (index("\\.[]()+?{}|^$", c) > 0) r = r "\\" c
          else r = r c
        }
        re = re (re == "" ? "" : "|") r
      }
      re = "^(" re ")$"
    }
    re != "^()$" && $0 ~ re'
}

# sb_sum FILE: a checksum of FILE's content, or "gone".
sb_sum() {
  if [ -f "$1" ]; then cksum < "$1" | awk '{print $1 "-" $2}'; else echo gone; fi
}

# The red lane's thresholds (red.thresholds and red.delta_paths in the config): rules that spare a
# red run which could find nothing. Each is off unless the config turns it on. Every skip is
# written into the record as a "Red skipped:" line, and red-status.sh checks its reason again
# each time, so a skip stops counting once the code it rested on changes. red-skip.sh applies them.

# sb_own_pr_merges BASE [DIFF ARGS...]: the files that each merge on this branch's first-parent line
# since BASE brought in from the branch itself: GitHub's "Merge pull request #N from
# <owner>/<this branch>", the gate's own pull request merged into the default branch, which this
# branch then took back (often by a fast-forward, so the gate's own commits sit behind that
# merge's second parent). Those are the gate's own changes, not another gate's. DIFF ARGS go to
# git diff (as "--relative -- ." or "-- ':/'").
sb_own_pr_merges() {
  _sb_pb=$(git symbolic-ref -q --short HEAD 2>/dev/null) || return 0
  _sb_pr=$1; shift
  git log --first-parent --merges --format='%H %s' "$_sb_pr..HEAD" 2>/dev/null |
    while read -r _sb_pm _sb_ps; do
      case "$_sb_ps" in "Merge pull request #"*" from "*/"$_sb_pb"|"Merge pull request #"*" from $_sb_pb") ;; *) continue ;; esac
      git diff --name-only --no-renames "$_sb_pm^1" "$_sb_pm" "$@" 2>/dev/null
    done
}

# sb_own_changes BASE: "<A|M|D><TAB><path>" for each path this branch's own commits changed since
# BASE, judged by how it differs between BASE and HEAD: each commit on the first-parent line, a
# merge commit counting only for what it changed against every parent, and a merge of the
# branch's own pull request for all it brought in (sb_own_pr_merges). Then "MERGED<TAB><n>" when
# n more paths differ only through what a merge brought in from another branch. Status 1 when git
# cannot compare.
sb_own_changes() {
  _sb_net=$(git diff --name-status --no-renames --relative "$1" HEAD -- . 2>/dev/null) || return 1
  _sb_own=$(git log --first-parent --cc --no-renames --relative --format= --name-only "$1..HEAD" -- . 2>/dev/null) || return 1
  _sb_own="$_sb_own
$(sb_own_pr_merges "$1" --relative -- .)"
  printf '%s\n' "$_sb_net" | SB_OWN=$_sb_own awk -F '\t' '
    BEGIN { n = split(ENVIRON["SB_OWN"], o, "\n"); for (i = 1; i <= n; i++) if (o[i] != "") own[o[i]] = 1 }
    $0 == "" { next }
    ($2 in own) { print; next }
    { m++ }
    END { if (m) printf "MERGED\t%d\n", m }'
}

# sb_generated PATH: PATH is one of the project's generated files ("generated" in the config).
sb_generated() {
  _sb_gi=0 _sb_gn=$(sb_count "$SB_CFG" generated)
  while [ "$_sb_gi" -lt "$_sb_gn" ]; do
    _sb_gp=$(sb_get "$SB_CFG" "generated.$_sb_gi.path" 2>/dev/null) || _sb_gp=
    [ -n "$_sb_gp" ] && sb_match "$1" "$_sb_gp" && return 0
    _sb_gi=$((_sb_gi + 1))
  done
  return 1
}

# sb_product_files: the lines of stdin (paths) that are the project's product code, as the red
# lane's thresholds read it: not under docs/, not a generated file, not under red.test_paths, and,
# when every lane of red.lanes names its paths, under one of them. Needs SB_CFG.
sb_product_files() {
  _sb_in=$(sed '/^$/d' | grep -v '^docs/')
  [ -n "$_sb_in" ] || return 0
  _sb_tests=
  sb_get "$SB_CFG" red.test_paths.# >/dev/null 2>&1 && _sb_tests=$(printf '%s\n' "$_sb_in" | sb_filter "$SB_CFG" red.test_paths)
  _sb_ln=$(sb_count "$SB_CFG" red.lanes) _sb_li=0 _sb_every= _sb_inlane=
  [ "$_sb_ln" -gt 0 ] && _sb_every=1
  while [ "$_sb_li" -lt "$_sb_ln" ]; do
    if sb_get "$SB_CFG" "red.lanes.$_sb_li.paths.#" >/dev/null 2>&1; then
      _sb_inlane="$_sb_inlane$(printf '%s\n' "$_sb_in" | sb_filter "$SB_CFG" "red.lanes.$_sb_li.paths")
"
    else _sb_every=; fi
    _sb_li=$((_sb_li + 1))
  done
  _sb_pg=$(printf '%s\n' "$_sb_in" | sb_product_generated)
  printf '%s\n' "$_sb_in" | while IFS= read -r _sb_pf; do
    printf '%s\n' "$_sb_tests" | grep -qxF -- "$_sb_pf" && continue
    # A lock file, or what red.product_generated names, is product code though generated: a
    # dependency bump changes what runs, wherever its file sits.
    if printf '%s\n' "$_sb_pg" | grep -qxF -- "$_sb_pf"; then printf '%s\n' "$_sb_pf"; continue; fi
    sb_generated "$_sb_pf" && continue
    if [ -n "$_sb_every" ]; then printf '%s\n' "$_sb_inlane" | grep -qxF -- "$_sb_pf" || continue; fi
    printf '%s\n' "$_sb_pf"
  done
}

# sb_product_generated: the lines of stdin (paths) that are product code even when the project
# lists them as generated: the package managers' lock files, and what "red.product_generated"
# names. They count whatever lane they sit outside of.
sb_product_generated() {
  _sb_lk=$(LC_ALL=C awk '{ n = $0; sub(/.*\//, "", n) }
    n ~ /^(package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lockb?|uv\.lock|poetry\.lock|Pipfile\.lock|pdm\.lock|requirements[^\/]*\.txt|Cargo\.lock|Gemfile\.lock|go\.sum|composer\.lock|mix\.lock|Podfile\.lock|Package\.resolved|packages\.lock\.json|gradle\.lockfile|flake\.lock)$/ { print }')
  _sb_pn=
  sb_get "$SB_CFG" red.product_generated.# >/dev/null 2>&1 && _sb_pn=$(printf '%s\n' "$_sb_in" | sb_filter "$SB_CFG" red.product_generated)
  printf '%s\n%s\n' "$_sb_lk" "$_sb_pn" | sed '/^$/d' | LC_ALL=C sort -u
}

# sb_red_threshold NAME: red.thresholds.NAME is true in the config.
sb_red_threshold() { [ "$(sb_get "$SB_CFG" "red.thresholds.$1" 2>/dev/null)" = true ]; }

# sb_red_gate_product BASE: the product files the gate's own commits changed since BASE (what a
# merge brought in from another branch is not the gate's), committed or not.
sb_red_gate_product() {
  { { sb_own_changes "$1" | grep -v '^MERGED	' | cut -f 2; sb_changed_files; } | LC_ALL=C sort -u | sb_product_files
    sb_red_outside "$1" own; } | sed '/^$/d'
}

# sb_own_tracked COMMIT: the tracked files of the project the gate itself changed since COMMIT, one
# per line from SB_ROOT: what its own first-parent commits changed (sb_own_changes: a catch-up
# merge of another branch, origin/main say, counts only for what it changed against every parent,
# its conflict resolutions), with every tracked file edited and not committed. Another gate's
# work a merge brought in is not the gate's: it was attacked in that gate's own lane, so it never
# makes a red run of this one partial or due. When COMMIT is not an ancestor of HEAD (a rebased
# lane), what differs from it now, as sb_tracked_changes.
sb_own_tracked() {
  if ! git -C "$SB_ROOT" merge-base --is-ancestor "$1" HEAD 2>/dev/null; then sb_tracked_changes "$1"; return 0; fi
  { (cd "$SB_ROOT" && sb_own_changes "$1") | grep -v '^MERGED	' | cut -f 2; sb_tracked_changes HEAD; } |
    sed '/^$/d' | sb_drop_local | LC_ALL=C sort -u
}

# sb_red_moved COMMIT: the product files the gate's own changes moved since COMMIT, committed or
# not (sb_own_tracked): a merge that brought in only other gates' files moves nothing.
sb_red_moved() {
  if git -C "$SB_ROOT" merge-base --is-ancestor "$1" HEAD 2>/dev/null; then
    { sb_own_tracked "$1" | sb_product_files; sb_red_outside "$1" own; sb_red_outside HEAD now; } | sed '/^$/d' | LC_ALL=C sort -u
  else
    { sb_tracked_changes "$1" | sb_product_files; sb_red_outside "$1" now; } | sed '/^$/d'
  fi
}

# sb_red_outside COMMIT own|now: the files outside the project folder that "red.outside_paths"
# names (patterns relative to the project, such as "../.railway/**": a deploy definition at the
# repository's root) and that changed since COMMIT, written as the patterns are. own: the
# gate's own first-parent commits, less what a merge brought in, as sb_own_changes; now: what
# differs now, committed or not. They are product code to the red lane's thresholds.
sb_red_outside() {
  sb_get "$SB_CFG" red.outside_paths.# >/dev/null 2>&1 || return 0
  _sb_up=$(cd "$SB_ROOT" && git rev-parse --show-prefix 2>/dev/null | sed 's|[^/]*/|../|g')
  if [ "$2" = own ]; then
    _sb_on=$(cd "$SB_ROOT" && git diff --name-only --no-renames "$1" HEAD -- ':/' 2>/dev/null) || return 0
    _sb_oo=$(cd "$SB_ROOT" && git log --first-parent --cc --no-renames --format= --name-only "$1..HEAD" -- ':/' 2>/dev/null) || return 0
    _sb_oo="$_sb_oo
$(cd "$SB_ROOT" && sb_own_pr_merges "$1" -- ':/')"
    _sb_ol=$(printf '%s\n' "$_sb_on" | SB_OWN=$_sb_oo awk 'BEGIN { n = split(ENVIRON["SB_OWN"], o, "\n"); for (i = 1; i <= n; i++) if (o[i] != "") own[o[i]] = 1 } ($0 in own)')
  else
    _sb_ol=$(cd "$SB_ROOT" && git -c core.quotePath=false diff --name-only --no-renames "$1" -- ':/' 2>/dev/null)
  fi
  printf '%s\n' "$_sb_ol" | sed '/^$/d' | sed "s|^|$_sb_up|" | sb_filter "$SB_CFG" red.outside_paths
}

# sb_red_delta_due COMMIT: the product files under red.delta_paths, the shared code whose change a
# delta run is due for, that the gate's own changes moved since COMMIT (sb_own_tracked: the fixes
# are the gate's own commits; another gate's change to shared code a merge brought in was attacked
# in its own lane); nothing when the config has no red.delta_paths.
sb_red_delta_due() {
  sb_get "$SB_CFG" red.delta_paths.# >/dev/null 2>&1 || return 0
  sb_own_tracked "$1" | sb_product_files | sb_filter "$SB_CFG" red.delta_paths
}

# The plugin's own version, and the marketplace copy it was installed from, so a session can be told
# that it runs an older plugin than the one published. A plugin installed from a marketplace runs
# from <plugins>/cache/<marketplace>/<plugin>/<version>; the marketplace's clone is at
# <plugins>/marketplaces/<marketplace>, holding the plugin at the path its marketplace.json names.
# SB_MARKETPLACE_PLUGIN names that copy instead (tests). A plugin run from anywhere else (a checkout
# of this repository) has no marketplace copy, and nothing is said.
# sb_plugin_version DIR: the version DIR/.claude-plugin/plugin.json carries.
sb_plugin_version() {
  sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$1/.claude-plugin/plugin.json" 2>/dev/null | head -n 1
}
# sb_newer A B: true when version A is newer than version B, comparing dotted numbers.
sb_newer() {
  awk -v a="$1" -v b="$2" 'BEGIN { n = split(a, x, "."); m = split(b, y, "."); k = n > m ? n : m
    for (i = 1; i <= k; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 }
    exit 1 }'
}
# sb_marketplace_name: the marketplace this plugin was installed from, or nothing.
sb_marketplace_name() {
  _sb_v=${SB_PLUGIN%/}; _sb_p=${_sb_v%/*}; _sb_m=${_sb_p%/*}
  case "${_sb_m%/*}" in */cache) printf '%s\n' "${_sb_m##*/}" ;; esac
}
# sb_marketplace_plugin: the folder of this plugin in its marketplace's clone, or nothing.
sb_marketplace_plugin() {
  if [ -n "${SB_MARKETPLACE_PLUGIN:-}" ]; then printf '%s\n' "$SB_MARKETPLACE_PLUGIN"; return; fi
  _sb_mn=$(sb_marketplace_name); [ -n "$_sb_mn" ] || return 0
  _sb_v=${SB_PLUGIN%/}; _sb_p=${_sb_v%/*}; _sb_c=${_sb_p%/*}; _sb_c=${_sb_c%/*}
  _sb_clone="${_sb_c%/cache}/marketplaces/$_sb_mn"
  [ -d "$_sb_clone" ] || return 0
  # The plugin's folder in the clone: the source its marketplace.json gives it, else plugins/<name>.
  _sb_src=$(sb_flatten < "$_sb_clone/.claude-plugin/marketplace.json" 2>/dev/null | awk -F '\t' -v n="${_sb_p##*/}" '
    $1 ~ /^plugins\.[0-9]+\.name$/ && $2 == n { split($1, k, "."); want = k[2] }
    $1 ~ /^plugins\.[0-9]+\.source$/ { split($1, k, "."); src[k[2]] = $2 }
    END { if (want != "" && src[want] != "") print src[want] }')
  _sb_src=${_sb_src#./}
  printf '%s/%s\n' "$_sb_clone" "${_sb_src:-plugins/${_sb_p##*/}}"
}
# sb_autoupdate_on DIR: true when a settings file that reaches a session in DIR turns auto-update on
# for this plugin's marketplace: DIR's or its checkout top's .claude/settings.json (or
# settings.local.json), the user's, or the /plugin toggle's record.
sb_autoupdate_on() {
  _sb_mn=$(sb_marketplace_name); [ -n "$_sb_mn" ] || return 1
  _sb_top=$(sb_checkout_top "$1" 2>/dev/null) || _sb_top=$1
  _sb_cfgd=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
  for _sb_s in "$1/.claude/settings.json" "$1/.claude/settings.local.json" "$_sb_top/.claude/settings.json" \
      "$_sb_top/.claude/settings.local.json" "$_sb_cfgd/settings.json"; do
    [ -f "$_sb_s" ] || continue
    [ "$(sb_flatten < "$_sb_s" 2>/dev/null | sb_get_stdin "extraKnownMarketplaces.$_sb_mn.autoUpdate")" = true ] && return 0
  done
  [ "$(sb_flatten < "$_sb_cfgd/plugins/known_marketplaces.json" 2>/dev/null | sb_get_stdin "$_sb_mn.autoUpdate")" = true ]
}
sb_get_stdin() { LC_ALL=C awk -v k="$1" -f "$SB_SCRIPTS/json-decode.awk" -f "$SB_SCRIPTS/json-get.awk"; }
# sb_installed_version DIR: the version Claude Code has installed of this plugin for the project at
# DIR, from installed_plugins.json beside the plugin cache: the project-scope install whose folder
# is DIR or holds it (the nearest), else the user-scope one; nothing when neither is recorded.
sb_installed_version() {
  _sb_mn=$(sb_marketplace_name); [ -n "$_sb_mn" ] || return 0
  _sb_v=${SB_PLUGIN%/}; _sb_p=${_sb_v%/*}; _sb_c=${_sb_p%/*}; _sb_c=${_sb_c%/*}
  _sb_ij="${_sb_c%/cache}/installed_plugins.json"
  [ -f "$_sb_ij" ] || return 0
  _sb_d=$(cd "$1" 2>/dev/null && pwd -P) || _sb_d=$1
  sb_flatten < "$_sb_ij" 2>/dev/null | awk -F '\t' -v key="plugins.${_sb_p##*/}@$_sb_mn." -v dir="$_sb_d" '
    index($1, key) == 1 { r = substr($1, length(key) + 1); i = r; sub(/\..*/, "", i); f = r; sub(/^[^.]*\./, "", f)
      if (f == "scope") sc[i] = $2; else if (f == "projectPath") pp[i] = $2; else if (f == "version") ver[i] = $2 }
    END { best = ""; bl = -1
      for (i in ver) {
        if (sc[i] == "user" && bl < 0) { best = ver[i]; bl = 0 }
        p = pp[i]; sub(/\/+$/, "", p)
        if (sc[i] != "user" && p != "" && (dir == p || index(dir, p "/") == 1) && length(p) > bl) { best = ver[i]; bl = length(p) }
      }
      if (best != "") print best }'
}

# sb_behind_note DIR: one line when this session loaded an older plugin than the one installed for
# the project at DIR (it is told to restart), and one when the plugin is older than its
# marketplace's copy; else nothing.
sb_behind_note() {
  _sb_have=$(sb_plugin_version "$SB_PLUGIN")
  [ -n "$_sb_have" ] || return 0
  _sb_inst=$(sb_installed_version "$1")
  if [ -n "$_sb_inst" ] && sb_newer "$_sb_inst" "$_sb_have"; then
    printf 'serial-build: restart to pick up serial-build %s: this session loaded plugin %s, and %s is installed for this project. Restart the session (or run /reload-plugins) so its hooks and scripts are the installed ones; a running driver starts itself again on %s between steps.\n' "$_sb_inst" "$_sb_have" "$_sb_inst" "$_sb_inst"
  else _sb_inst=$_sb_have
  fi
  _sb_mp=$(sb_marketplace_plugin); [ -n "$_sb_mp" ] || return 0
  _sb_pub=$(sb_plugin_version "$_sb_mp")
  [ -n "$_sb_pub" ] && sb_newer "$_sb_pub" "$_sb_inst" || return 0
  _sb_mn=$(sb_marketplace_name); _sb_mn=${_sb_mn:-serial-build-harness}
  if sb_autoupdate_on "$1"; then
    printf 'serial-build: this session runs plugin %s; %s is published. Auto-update is on, so Claude Code installs it in the background, and the next session (or /reload-plugins) loads it.\n' "$_sb_have" "$_sb_pub"
  else
    printf 'serial-build: this session runs plugin %s; %s is published, and auto-update is off for the %s marketplace. Tell the owner, and update with: claude plugin marketplace update %s && claude plugin update serial-build@%s --scope project (from the project folder), then restart. To keep it current, add "autoUpdate": true to the %s entry of extraKnownMarketplaces in .claude/settings.json.\n' "$_sb_have" "$_sb_pub" "$_sb_mn" "$_sb_mn" "$_sb_mn" "$_sb_mn"
  fi
}

# sb_agent_model NAME: the model the project picks for the plugin agent NAME ("agents" in the
# config: an alias, sonnet, opus, haiku or fable, or inherit), or nothing for the agent's own.
sb_agent_model() {
  _sb_am=$(sb_get "${SB_CFG:-}" "agents.$1" 2>/dev/null) || return 0
  case "$_sb_am" in sonnet|opus|haiku|fable|inherit) printf '%s\n' "$_sb_am" ;; esac
}

# sb_driver_pid: the pid of the advance.sh driver running for this project, from the marker it
# writes in the state folder, or nothing (status 1) when none runs. A marker whose process is gone
# is stale and read as none; it is left alone (a sandboxed shell cannot see another's processes,
# so a process it cannot see is not proof the driver is gone), and the next driver overwrites it.
sb_driver_pid() {
  _sb_dp_f="$(sb_state_dir)/driver.pid"
  [ -f "$_sb_dp_f" ] || return 1
  _sb_dp=$(head -n 1 "$_sb_dp_f" 2>/dev/null)
  case "$_sb_dp" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$_sb_dp" 2>/dev/null || return 1
  printf '%s\n' "$_sb_dp"
}

# sb_ci_checks SHA: one line per CI check of commit SHA, "<ok|pend|fail><TAB><name><TAB><url><TAB>
# <conclusion>", from its check runs and its commit statuses, sorted by name, through SB_GH (gh).
# ok is success, neutral or skipped; conclusion is the raw word (success, skipped, cancelled, ...,
# or a status's state), so a caller can tell a check that ran from one skipped. Status 1 when gh
# cannot be asked. For ship-gate.sh and ci-tested.sh.
sb_ci_checks() {
  _sb_cr=$("${SB_GH:-gh}" api "repos/{owner}/{repo}/commits/$1/check-runs?per_page=100" 2>/dev/null) || return 1
  _sb_cs=$("${SB_GH:-gh}" api "repos/{owner}/{repo}/commits/$1/status" 2>/dev/null) || _sb_cs='{}'
  { printf '%s\n' "$_sb_cr" | sb_flatten; printf '%s\n' "$_sb_cs" | sb_flatten | sed 's/^/S/'; } | LC_ALL=C awk -F '\t' '
    $1 ~ /^check_runs\.[0-9]+\./ { split($1, k, "."); i = k[2]; f = k[3]; seen[i] = 1; r[i, f] = $2; next }
    $1 ~ /^Sstatuses\.[0-9]+\./ { split($1, k, "."); i = k[2]; f = k[3]; sseen[i] = 1; t[i, f] = $2; next }
    END {
      for (i in seen) {
        c = r[i, "conclusion"]
        if (r[i, "status"] != "completed") { v = "pend"; c = r[i, "status"] }
        else if (c == "success" || c == "neutral" || c == "skipped") v = "ok"
        else v = "fail"
        printf "%s\t%s\t%s\t%s\n", v, r[i, "name"], (r[i, "details_url"] != "" ? r[i, "details_url"] : r[i, "html_url"]), c
      }
      for (i in sseen) {
        s = t[i, "state"]
        v = (s == "success") ? "ok" : (s == "pending") ? "pend" : "fail"
        printf "%s\t%s\t%s\t%s\n", v, t[i, "context"], t[i, "target_url"], s
      }
    }' | LC_ALL=C sort -t "$(printf '\t')" -k 2
}

# sb_ci_local CMD: CMD matches a pattern of proofs.local (a substring or a shell glob), so the CI,
# which runs only what the repository's workflows run, does not run it. Needs SB_CFG.
sb_ci_local() {
  _sb_cl=$(_k=0; _n=$(sb_count "$SB_CFG" proofs.local); while [ "$_k" -lt "$_n" ]; do sb_get "$SB_CFG" "proofs.local.$_k"; _k=$((_k + 1)); done)
  printf '%s\n' "$_sb_cl" | { while IFS= read -r _cp; do
    [ -n "$_cp" ] || continue
    case "$1" in *"$_cp"*) exit 0 ;; esac
    # shellcheck disable=SC2254
    case "$1" in $_cp) exit 0 ;; esac
  done; exit 1; }
}
# sb_ci_suite SHA: which entries of proofs.ci_tests the CI really ran on commit SHA, one
# "<index><TAB>ran|not<TAB><words>" line each. Asks once, never waits. Status 1, printing why, when
# the commit's checks cannot be read or are not all green, by the rule ship-gate.sh ships on
# (completed with success, neutral or skipped, at least one). That rule alone does not say a test
# ran, so an entry "ran" only when its job, in its workflow, on SHA itself, and its step in that
# job each ended in success: a skipped job or step, a job of the same name in another workflow, a
# name that is not there and a job that cannot be read are all "not". Needs SB_CFG.
sb_ci_suite() {
  _sb_ck=$(sb_ci_checks "$1") || { echo "the CI's checks could not be read"; return 1; }
  [ -n "$_sb_ck" ] || { echo "no CI check on this commit"; return 1; }
  _sb_bad=$(printf '%s\n' "$_sb_ck" | awk -F '\t' '$1 != "ok" { print $2 " (" $4 ")"; exit }')
  [ -z "$_sb_bad" ] || { echo "the CI is not green on this commit: $_sb_bad"; return 1; }
  _sb_i=0; _sb_n=$(sb_count "$SB_CFG" proofs.ci_tests)
  while [ "$_sb_i" -lt "$_sb_n" ]; do
    _sb_w=$(sb_get "$SB_CFG" "proofs.ci_tests.$_sb_i.workflow"); _sb_j=$(sb_get "$SB_CFG" "proofs.ci_tests.$_sb_i.job"); _sb_st=$(sb_get "$SB_CFG" "proofs.ci_tests.$_sb_i.step")
    _sb_v=not _sb_url=
    # Every job of that name in that workflow must have run it (a workflow may run twice on a commit).
    for _sb_u in $(printf '%s\n' "$_sb_ck" | J=$_sb_j awk -F '\t' '$2 == ENVIRON["J"] { print ($3 ~ /\/job\/[0-9]+$/ ? $3 : "-") }'); do
      _sb_r=$([ "$_sb_u" = - ] || "${SB_GH:-gh}" api "repos/{owner}/{repo}/actions/jobs/${_sb_u##*/job/}" 2>/dev/null | sb_flatten 2>/dev/null |
        SHA=$1 W=$_sb_w ST=$_sb_st LC_ALL=C awk -F '\t' -f "$SB_SCRIPTS/json-decode.awk" -f "$SB_SCRIPTS/ci-job.awk")
      case "$_sb_r" in other) ;; ran) _sb_v=ran _sb_url=$_sb_u ;; *) _sb_v=not; break ;; esac
    done
    if [ "$_sb_v" = ran ]; then _sb_said="$_sb_w, $_sb_j: $_sb_url"; else _sb_said="nothing shows the CI ran \"$_sb_st\" ($_sb_w, $_sb_j) on this commit"; fi
    printf '%s\t%s\t%s\n' "$_sb_i" "$_sb_v" "$_sb_said"
    _sb_i=$((_sb_i + 1))
  done
}

#!/bin/sh
# Drafts the next gate's plan while the current gate is still in red, demo, or
# handoff, so planning leaves the critical path. There is still only ever one
# active plan (docs/plan.md); a draft is not one. It lives on its own branch,
# serial-build/draft-<gate> (serial-build/<folder>/draft-<gate> for a project in
# a subfolder of its repository, so two projects' drafts never share a branch),
# in a worktree outside the project, so nothing the
# draft session writes reaches the project. The
# owner approves it, as any plan, when /serial-build:gate takes it.
#
#   start <gate>          cuts the branch at HEAD and its worktree, copies into it the
#                         ignored files a .worktreeinclude names and links the folders
#                         worktree.symlinkDirectories names, as the red lane's clones
#                         get them, and prints the command that launches the draft
#                         session there. A draft stopped unsaved (status 4) is resumed
#                         instead: its branch and what it kept stay, its worktree is
#                         made again from the branch when it is gone, and the command
#                         printed launches a session that goes on from the kept draft.
#   save <gate> [file]    commits the draft (default: docs/plan.md in the draft
#                         worktree) on the branch, recording the commit it was
#                         reviewed against. Refuses a draft that says "Demo by:
#                         agent" with no command in its Proof block: such a gate
#                         is accepted on its proofs alone
#   keep <gate>           commits what the draft worktree holds of the draft so far (the
#                         gate's plan file and the other files under docs/ the draft
#                         session wrote) on the branch, as work in progress: the draft
#                         session runs it after each of its steps, so a session that is
#                         killed (a usage limit, a timeout) loses at most the step it
#                         was on. The draft is still "in progress" (status 2).
#   stop <gate>           the same, for a draft whose session has ended without saving:
#                         its work so far is committed and the draft is marked stopped
#                         (status 4), so the next start resumes it rather than drafting
#                         from nothing. The driver runs it when a draft session ends
#                         unsaved (advance.sh, draft-ahead.sh land); a person may too,
#                         once no session is writing the draft.
#   status <gate>         exit 0 and the base commit when a draft is saved; 1 when
#                         there is none; 2 when one is started but not saved (a session
#                         is writing it, or died with nobody running stop); 4 when one
#                         was stopped unsaved and its work is kept for start to resume
#   delta <gate>          what changed in the project since the draft's base that
#                         the draft depends on: the gate's own roadmap section, the
#                         files the draft names, and the standing docs, open
#                         questions, and decision records. Exit 0 when nothing
#                         did; 3, with the list and a diff summary, when something
#                         did and the draft needs one review pass on the change.
#                         With "review": {"sized": true} in the config it watches
#                         only the gate's own roadmap section and each gate its
#                         "Depends on:" names (that gate's done entry once it has
#                         shipped, its roadmap section before), and every decision
#                         record added or changed since whose text names the gate:
#                         a draft whose own section and dependencies read as they
#                         did when it was reviewed, and that no such record
#                         touches, goes to the owner with no review pass, whatever
#                         else moved in the project
#   take <gate>           prints the saved draft
#   drop <gate>           removes the worktree and the branch. Only when the draft is
#                         taken (the plan is written), its gate ships or leaves the
#                         roadmap, or the owner asks to start over: a draft stopped
#                         unsaved is kept for start to resume, never dropped for that.
#
# Usage: plan-draft.sh start|save|keep|stop|status|delta|take|drop <gate> [file]   (from the project root)
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
refuse() { printf 'plan-draft: %s\n' "$1" >&2; exit 1; }
mode=${1:-} gate=${2:-}
case "$mode" in start|save|keep|stop|status|delta|take|drop) ;; *) refuse "usage: plan-draft.sh start|save|keep|stop|status|delta|take|drop <gate> [file]" ;; esac
[ -n "$gate" ] || refuse "usage: plan-draft.sh $mode <gate>"
case "$gate" in *[!a-z0-9-]*) refuse "a gate slug is lowercase letters, digits, and hyphens: $gate" ;; esac
SB_ROOT=$(sb_project_root)
git -C "$SB_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || refuse "$SB_ROOT is not in a git work tree"
cd "$SB_ROOT" || exit 1
# The draft's folder is keyed by the project's path, so name the project by its
# physical path: reached through a symlink, start and save would otherwise look
# in two different folders.
SB_ROOT=$(pwd -P)
# Run from a draft worktree itself, act for the checkout it was cut from: the
# worktree that has the branch the draft branched from checked out, else the main
# one. Run from any other checkout (the project may itself be a linked
# worktree), act for that checkout.
# Where each draft came from is kept in .git/serial-build/ (shared by every
# worktree).
prefix=$(git rev-parse --show-prefix)
meta="$(cd "$(git rev-parse --git-common-dir)" && pwd -P)/serial-build"
case "$(git symbolic-ref -q --short HEAD 2>/dev/null)" in
  serial-build/draft-*|serial-build/*/draft-*)
    _b=$(git symbolic-ref -q --short HEAD)
    SB_ROOT=$(cat "$meta/${_b#serial-build/}.from" 2>/dev/null) || refuse "this draft worktree does not record which checkout it was cut from"
    cd "$SB_ROOT" || exit 1 ;;
esac
branch=$(sb_branch "draft-$gate")
# A draft a subfolder project started before its branch carried the folder keeps its old name.
if [ "$branch" != "serial-build/draft-$gate" ] && ! git show-ref -q --verify "refs/heads/$branch" &&
    git show-ref -q --verify "refs/heads/serial-build/draft-$gate" && [ "$(cat "$meta/draft-$gate.from" 2>/dev/null)" = "$SB_ROOT" ]; then
  branch="serial-build/draft-$gate"
fi
from="$meta/${branch#serial-build/}.from"
wt="$(sb_state_dir)/draft-$gate"
draftpath="${prefix}$(sb_plan_file "$gate")"
has_branch() { git show-ref -q --verify "refs/heads/$branch"; }
base_of() { git log -1 --format=%B "$branch" 2>/dev/null | sed -n 's/^Draft-base: //p' | head -n 1; }
# The commit the draft was cut at, which keep and stop carry forward on each commit of work in
# progress ("Draft-cut:"); the branch's own commit before the first of them.
cut_of() {
  _c=$(git log -1 --format=%B "$branch" 2>/dev/null | sed -n 's/^Draft-cut: //p' | head -n 1)
  [ -n "$_c" ] || _c=$(git rev-parse -q --verify "$branch^{commit}" 2>/dev/null)
  printf '%s\n' "$_c"
}
# wip_of: "live" or "stopped" when the branch's last commit is work in progress kept by keep or
# stop; nothing otherwise.
wip_of() { git log -1 --format=%B "$branch" 2>/dev/null | sed -n 's/^Draft-wip: //p' | head -n 1; }
# The draft's own files in its worktree: the gate's plan and the files under docs/ (the plan's
# parts, review notes), never the rest of the checkout.
draftdocs="${prefix}docs"
# kept_commit KIND: commits what the worktree holds of the draft as work in progress of KIND
# (live or stopped), an empty commit when nothing changed, so the last commit always says which.
kept_commit() {
  [ -d "$wt" ] || return 1
  _cut=$(cut_of)
  git -C "$wt" add -A -- "$draftdocs" 2>/dev/null
  git -C "$wt" commit -q --allow-empty -m "Draft in progress: $gate

Draft-wip: $1
Draft-cut: $_cut" >/dev/null 2>&1
}

case "$mode" in
  start)
    roadmapv=$(sb_roadmap_view) gatefile=$(sb_roadmap_file "$gate")
    [ -f "$roadmapv" ] && grep -qx "### $gate" "$roadmapv" || refuse "$(sb_roadmap_file) has no written-out gate \"### $gate\"; write it out through /serial-build:intake first"
    sb_roadmap_at HEAD "$gate" | grep -qx "### $gate" || refuse "the gate $gate is written out in $gatefile but not committed; the draft is cut from the last commit, so commit the roadmap first"
    [ "$(sb_active_gate)" = "$gate" ] && refuse "$gate is the active plan already"
    if has_branch && [ -z "$(base_of)" ] && [ "$(wip_of)" = stopped ]; then
      # A draft stopped unsaved: go on from what it kept, in its own worktree, made again from
      # the branch when it is gone.
      git worktree prune 2>/dev/null
      if [ ! -d "$wt" ]; then git worktree add -q "$wt" "$branch" 2>/dev/null || refuse "could not make the draft worktree again from $branch"; fi
      mkdir -p "${from%/*}" && pwd -P > "$from"
      there="$wt/${prefix%/}"; there=${there%/}
      sb_seed_checkout "$(git rev-parse --show-toplevel)" "$wt" "$there"
      # Marked live again, so a second start does not resume it beside this one.
      kept_commit live || refuse "could not mark the draft of $gate as resumed"
      printf 'plan-draft: resuming the draft of %s, stopped before it was saved: what it kept is in %s, on the branch %s, cut at %s.\nLaunch the draft session there; it goes on from the draft it finds:\n  cd "%s" && claude --bg --name "draft plan: %s" "/serial-build:gate --draft %s"\n' "$gate" "$there" "$branch" "$(git rev-parse --short "$(cut_of)")" "$there" "$gate" "$gate"
      exit 0
    fi
    has_branch && refuse "a draft of $gate already exists (plan-draft.sh status $gate); drop it first to start over"
    git worktree prune 2>/dev/null
    git worktree add -q -b "$branch" "$wt" HEAD || refuse "could not make the draft worktree"
    mkdir -p "${from%/*}" && pwd -P > "$from"
    there="$wt/${prefix%/}"; there=${there%/}
    # The untracked files the tests need (.worktreeinclude, worktree.symlinkDirectories), as the
    # red lane's clones get them, so a reviewer's run of the tests there starts warm.
    sb_seed_checkout "$(git rev-parse --show-toplevel)" "$wt" "$there"
    printf 'plan-draft: the draft of %s will be written in %s, on the branch %s, cut at %s.\nLaunch the draft session there:\n  cd "%s" && claude --bg --name "draft plan: %s" "/serial-build:gate --draft %s"\n' "$gate" "$there" "$branch" "$(git rev-parse --short HEAD)" "$there" "$gate" "$gate"
    ;;
  save)
    has_branch || refuse "no draft of $gate was started (plan-draft.sh start $gate)"
    file=${3:-"$wt/$draftpath"}
    [ -f "$file" ] || refuse "no draft at $file"
    [ "$(awk '/^# /{print substr($0, 3); exit}' "$file")" = "$gate" ] || refuse "$file is not a plan for $gate (its first line must be \"# $gate\")"
    # A gate nobody demos is accepted on its Proof block alone, so a draft of one must fill it.
    if [ "$(sb_demo_by < "$file")" = agent ] && [ -z "$(sb_plan_proofs < "$file")" ]; then
      refuse "$file says Demo by: agent, and its Proof block holds no command; such a gate has no demo and is accepted on its proofs, so put the commands that show its acceptance sentence on the running product in the Proof block, or make it Demo by: owner"
    fi
    # A question list nothing can read stops the driver for the owner later; refuse it now,
    # while the draft session can fix it.
    if sb_plan_questions < "$file" | grep -q "	the list says neither none nor a question that can be read	"; then
      refuse "$file has a \"New open questions\" list that says neither none nor a question that can be read: put each question on a bullet of its own (\"- slug: the question. Recommendation: ...\"), or write \"none\" after the heading's colon"
    fi
    # So is a blocking list that names no open question, or a bullet under it that is none: the
    # driver would stop for the owner on it (lib.sh sb_blocking_items reads it to the blank line).
    _bq=$(sb_plan_questions "$(sb_open_view)" "$gate" < "$file" | awk -F '\t' '$1 == "Q" && $2 == "blocking" && $4 == "stop" && ($5 ~ /^it names no question that is open/ || $5 ~ /^it is not a question that is open/) { printf "%s%s: %s", (n++ ? "; " : ""), $3, $5 }')
    [ -z "$_bq" ] || refuse "$file has a \"Blocking open questions\" list the driver cannot read: $_bq. Name each open question by its slug (inline, or one bullet each: \"- slug: ...\"), raise a new one under \"New open questions\", or write \"none\""
    base=$(base_of); [ -n "$base" ] || base=$(cut_of)
    [ "$file" = "$wt/$draftpath" ] || { mkdir -p "$(dirname "$wt/$draftpath")" && cp "$file" "$wt/$draftpath"; } || refuse "could not copy $file into the draft worktree"
    # --allow-empty: after a keep with no edit since, the file is committed already, and the save is
    # still the commit that carries Draft-base.
    git -C "$wt" add -- "$draftpath" && git -C "$wt" commit -q --allow-empty -m "Draft plan: $gate

Draft-base: $base" -- "$draftpath" || refuse "could not commit the draft"
    echo "plan-draft: the draft of $gate is saved on $branch, reviewed against $(git rev-parse --short "$base"). /serial-build:gate takes it once $gate is next."
    ;;
  keep|stop)
    has_branch || refuse "no draft of $gate was started (plan-draft.sh start $gate)"
    [ -z "$(base_of)" ] || { echo "plan-draft: the draft of $gate is saved already; nothing to keep"; exit 0; }
    # A worktree that is gone (removed by hand, a reboot's cleanup) keeps what the branch holds.
    if [ -d "$wt" ]; then kept_commit "$([ "$mode" = keep ] && echo live || echo stopped)" || refuse "could not commit the draft of $gate"
    elif [ "$mode" = stop ]; then
      git worktree prune 2>/dev/null
      _tmp=$(git commit-tree -p "$branch" -m "Draft in progress: $gate

Draft-wip: stopped
Draft-cut: $(cut_of)" "$branch^{tree}") && git update-ref "refs/heads/$branch" "$_tmp" || refuse "could not mark the draft of $gate stopped"
    else refuse "the draft worktree of $gate ($wt) is gone"; fi
    if [ "$mode" = keep ]; then echo "plan-draft: the draft of $gate so far is kept on $branch"
    else echo "plan-draft: the draft of $gate stopped before it was saved; what it wrote is kept on $branch, and plan-draft.sh start $gate resumes it"; fi
    ;;
  status)
    has_branch || { echo "plan-draft: no draft of $gate"; exit 1; }
    base=$(base_of)
    if [ -z "$base" ] && [ "$(wip_of)" = stopped ]; then
      echo "plan-draft: a draft of $gate stopped before it was saved; its work is kept on $branch, and plan-draft.sh start $gate resumes it"; exit 4
    fi
    [ -n "$base" ] || { echo "plan-draft: a draft of $gate is in progress in $wt, not yet saved"; exit 2; }
    echo "plan-draft: a draft of $gate is saved, reviewed against $(git rev-parse --short "$base")"
    ;;
  delta)
    base=$(base_of); [ -n "$base" ] || refuse "no saved draft of $gate"
    section() { awk -v h="### ${1:-$gate}" '$0 == h { on = 1; print; next } on && (/^(#|##|###) / || /^Later:/) { exit } on'; }
    problems=
    if [ "$(sb_roadmap_at "$base" "$gate" | section)" != "$(section < "$(sb_roadmap_view)")" ]; then
      problems="$(sb_roadmap_file "$gate"): the $gate section changed
"
    fi
    sb_load_config 2>/dev/null || SB_CFG=
    if [ "$(sb_get "$SB_CFG" review.sized 2>/dev/null)" = true ]; then
      # review.sized: only the gate's own section and its dependencies count. A dependency is
      # read as its done entry once shipped, else its roadmap section, at the draft's base and now.
      entry() { awk -v h="## $1" '$0 == h { on = 1; print; next } on && /^## / { exit } on'; }
      dep_at() {
        if [ -n "$1" ]; then
          _e=$(git show "$1:./$(sb_entry_file "$2")" 2>/dev/null | entry "$2")
          [ -n "$_e" ] && { printf 'done\n%s\n' "$_e"; return; }
          printf 'roadmap\n%s\n' "$(sb_roadmap_at "$1" "$2" | section "$2")"
        else
          _e=$(entry "$2" < "$(sb_in_root "$(sb_done_view)")" 2>/dev/null)
          [ -n "$_e" ] && { printf 'done\n%s\n' "$_e"; return; }
          printf 'roadmap\n%s\n' "$(section "$2" < "$(sb_roadmap_view)")"
        fi
      }
      for d in $(sb_gate_deps "$gate"); do
        _then=$(dep_at "$base" "$d") _now=$(dep_at "" "$d")
        [ "$_then" = "$_now" ] && continue
        case "$_then:$_now" in
          roadmap*:done*) problems="$problems$d, which $gate depends on, shipped since the draft was reviewed
" ;;
          *) problems="$problems$d, which $gate depends on, changed since the draft was reviewed
" ;;
        esac
      done
      # A decision record added or changed since the base (committed or not) that names the gate
      # constrains it, whatever else review.sized lets go by.
      for f in $( { git diff --name-only --relative "$base" -- docs/decisions; git ls-files --others --exclude-standard -- docs/decisions; } 2>/dev/null |
          grep -v '^docs/decisions/sources/' | grep '\.md$' | LC_ALL=C sort -u); do
        [ -f "$f" ] || continue
        G=$gate awk 'BEGIN { g = ENVIRON["G"] } $0 ~ ("(^|[^a-z0-9-])" g "([^a-z0-9-]|$)") { f = 1; exit } END { exit !f }' "$f" || continue
        if git cat-file -e "$base:./$f" 2>/dev/null; then _how=changed; else _how=added; fi
        problems="$problems$f, a decision record that names $gate, $_how since the draft was reviewed
"
      done
      if [ -z "$problems" ]; then
        echo "plan-draft: review.sized: the $gate section and the gates it depends on read as they did at $(git rev-parse --short "$base"), when the draft was reviewed; it goes to the owner as reviewed, with no review pass."
        exit 0
      fi
      printf 'plan-draft: review.sized: since %s these changed, so the draft of %s needs one review pass on the change:\n%s' "$(git rev-parse --short "$base")" "$gate" "$problems"
      exit 3
    fi
    named=$(git show "$branch:$draftpath" | grep -o '`[^` ]*[/.][^` ]*`' | tr -d '`' | sed 's/[:#].*//' | LC_ALL=C sort -u)
    watched=$( { printf '%s\n' "$named"; echo docs/design.md; echo docs/tech/architecture.md; sb_open_file
      git diff --name-only --relative "$base" -- docs/decisions | grep -v '^docs/decisions/sources/'; } | sed '/^$/d' | LC_ALL=C sort -u)
    files=$(printf '%s\n' "$watched" | while IFS= read -r f; do
      [ -e "$f" ] || git cat-file -e "$base:./$f" 2>/dev/null || continue
      git diff --quiet "$base" -- "$f" 2>/dev/null || printf '%s\n' "$f"
    done)
    [ -n "$files" ] && problems="$problems$files
"
    if [ -z "$problems" ]; then
      echo "plan-draft: nothing the draft of $gate depends on changed since $(git rev-parse --short "$base"); it can go to the owner as reviewed."
      exit 0
    fi
    printf 'plan-draft: since %s these changed, so the draft of %s needs one review pass on the change:\n%s' "$(git rev-parse --short "$base")" "$gate" "$problems"
    [ -n "$files" ] && { printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 git diff --stat "$base" --; }
    exit 3
    ;;
  take)
    base=$(base_of); [ -n "$base" ] || refuse "no saved draft of $gate"
    git show "$branch:$draftpath"
    ;;
  drop)
    [ -d "$wt" ] && git worktree remove --force "$wt"
    git worktree prune 2>/dev/null
    if has_branch; then
      git branch -D -q "$branch" || refuse "could not delete the branch $branch; the draft is not dropped"
      rm -f "$from"
    fi
    echo "plan-draft: the draft of $gate is dropped."
    ;;
esac

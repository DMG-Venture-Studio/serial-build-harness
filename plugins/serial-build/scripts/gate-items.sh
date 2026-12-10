#!/bin/sh
# gate-items.sh: prints the project's stages and gates as JSON Lines, one item per line, for a
# projector to mirror into an issue tracker (the greenfield scaffold's mirrors them into GitHub
# issues). It reads the ledger and writes nothing, so the ledger stays the only source of truth
# and nothing is ever read back from the tracker.
#
# It is self-contained (POSIX sh and awk, no other plugin file) because it is copied into each
# project: the plugin is not installed where the projector runs (GitHub Actions).
#
#   sh gate-items.sh [--production <ref>] [--releases] [project-dir]   print the items
#   sh gate-items.sh --install [project-dir]   copy this file to scripts/serial-build/gate-items.sh
#   sh gate-items.sh --version                 print the contract version
#
# Contract version 1. Every line is one object, keys always in this order:
#   v            1
#   key          "stage:<slug>" or "gate:<slug>"; stable for the life of the item
#   kind         "stage" (the parent of its gates), "gate", or "question" (an entry of
#                docs/open.md: key "question:<slug>", state "open", parent null, the
#                slug and its first sentence as the title; when it is decided its entry is
#                deleted, so its item disappears, which a projector reads as resolved)
#   title        the stage's name; for a gate "<slug>: <summary>", the summary being the first
#                sentence of its Builds, its Later line's text, or its done entry's Summary
#                line (the bare slug when it has none); for a question, its first sentence
#   state        "planned" (a one-line gate under Later), "ready" (written out),
#                "active" (the gate docs/plan.md is for), "shipped" (in docs/done.md and not back
#                in the roadmap); a stage takes the most advanced state among its open gates, or
#                "shipped" when it has none left (its gates shipped and left the roadmap)
#   parent       a stage key, or null: no stage, or a gate shipped before done entries named one
#                (null on a shipped gate means unknown, not "remove the parent")
#   depends_on   gate keys named on the gate's "Depends on:" lines that are gates of this project
#   fields       {"acceptance": the Acceptance paragraph (for a shipped gate, the words that accepted it)
#                or null, "stage": the stage slug or null, "accepted_by": who accepted a shipped
#                gate (its done entry's "Accepted by" line) or null, "accepted_on": its done
#                entry's Date or null}; on a stage whose demo the owner ran (below), their
#                words, who they are and the date of that demo, null on every other stage
#   links        [{"label", "path"}], paths relative to the project root: the plan while active,
#                the plan as shipped, and for a stage the design and architecture docs
#                Also, null where they do not apply: "step" (the active gate's: building, red,
#                or demo), "release" (a shipped gate's first v* tag), "where" ("staging" or
#                "production": a shipped gate or a release is in production when its commit is
#                an ancestor of the --production ref, else on staging; null with no ref), and
#                "gates" (a release's gate keys)
#   body         markdown: the gate's roadmap section, its Later line, its done entry, the
#                question's entry, or a release's list of gates; a stage's is its roadmap
#                text, then the entry of the owner's demo of it once there is one
# The owner's demo of a whole stage is recorded in docs/done.md as an entry of its own, carrying
# a "Stage demo: <name>" line (ship-gate.sh --stage-demo). It is not a gate: it makes no item,
# is in no release's gates, and is shown on its stage's item (the fields and body above; the
# newest when a stage was demoed twice). A ledger with no such entry prints what it always did.
# With --releases, a "release" item (key "release:<tag>", state "shipped") is made for each v* tag
# that added shipped gates, after the questions, in version order; its body is one line per gate,
# "- <slug>: <summary>" or "- <slug>". Without it, no release item is printed, so a projector that
# does not know the kind never meets one.
# Output order is stable (roadmap order, then gates found only in docs/done.md), so a projector
# that compares before writing makes no writes on a second run over an unchanged ledger.
# No docs/roadmap.md and no docs/done.md: prints nothing and exits 0. A ledger file that exists
# but cannot be read: a message on stderr and exit 1.
set -eu

VERSION=1
prodref= releases=
while :; do
  case "${1:-}" in
    --production) [ -n "${2:-}" ] || { echo "usage: sh gate-items.sh [--production <ref>] [--releases] [project-dir]" >&2; exit 2; }; prodref=$2; shift 2 ;;
    --releases) releases=1; shift ;;
    *) break ;;
  esac
done
case "${1:-}" in
  --version) echo "$VERSION"; exit 0 ;;
  --install)
    dir=${2:-.} to=${2:-.}/scripts/serial-build/gate-items.sh
    mkdir -p "$dir/scripts/serial-build"
    cmp -s "$0" "$to" || cp "$0" "$to"
    echo "gate-items: $to is contract $VERSION; commit it so the projector can run it."
    exit 0 ;;
  -*) echo "usage: sh gate-items.sh [--production <ref>] [--releases] [project-dir] | --install [project-dir] | --version" >&2; exit 2 ;;
esac
if [ -n "${1:-}" ]; then
  cd "$1"
else
  # Run from inside the project (from docs/, say), the project is the nearest folder above that
  # has a ledger; printing nothing there would read as "no ledger" and the projector would idle.
  while [ ! -f docs/roadmap.md ] && [ ! -f docs/done.md ] && [ "$(pwd -P)" != / ]; do cd ..; done
fi
export LC_ALL=C
# A release tag is <tag_prefix>v<version>: "release.tag_prefix" in .claude/serial-build.json, empty
# (plain v* tags) when unset, as for a repository holding one project. Read with a pattern, since
# this file runs without the plugin; check-config.sh warns when that reading would miss it.
tagp=$(sed -n 's/.*"tag_prefix"[[:space:]]*:[[:space:]]*"\([A-Za-z0-9._/-]*\)".*/\1/p' .claude/serial-build.json 2>/dev/null | head -n 1)

roadmap=docs/roadmap.md done=docs/done.md plan=docs/plan.md open=docs/open.md
for f in "$roadmap" "$done" "$plan" "$open"; do
  if [ -e "$f" ] && ! [ -r "$f" ]; then echo "gate-items: $f exists but cannot be read" >&2; exit 1; fi
done
[ -f "$roadmap" ] || [ -f "$done" ] || exit 0
[ -f "$roadmap" ] || roadmap=/dev/null
[ -f "$done" ] || done=/dev/null
[ -f "$open" ] || open=/dev/null
active=
[ -f "$plan" ] && active=$(awk '/^# / { print substr($0, 3); exit }' "$plan")
# The active gate's step, read from its plan: its demo brief marked fresh, its red lane run (or
# every task ticked, so the red lane is next), or still being built.
gstep=
if [ -n "$active" ]; then
  if grep -q -e '^Refreshed' -e '^Agent demo ran at ' "$plan"; then gstep=demo
  # An open task is any list item opening with an empty checkbox (lib.sh's SB_TASK_RE, kept here
  # because this file runs without the plugin); one marked (owner) waits on a person, not the build.
  elif grep -qx '## Red' "$plan" || ! awk '/^## / { exit } match($0, /^[ \t]*([-*+]|[0-9]+[.)])[ \t]+\[[ \t]*\]/) { t = substr($0, RLENGTH + 1); if (t !~ /serial-build:red/ && t !~ /^[ \t]*\(owner\)/) f = 1 } END { exit !f }' "$plan"; then gstep=red
  else gstep=building; fi
fi
# Where each shipped gate is, and each release, from git: the commit that first added a gate's
# done entry, the first v* tag holding it, and whether production's ref holds it.
tmp=$(mktemp -d "${TMPDIR:-/tmp}/sb-items.XXXXXX")
# gates_of: the gates of the done record on stdin, one slug per line: its "## <slug>" headings,
# less the entries that record the owner's demo of a stage, which are not gates.
gates_of() { awk '/^## / { if (on && !sd) print h; h = substr($0, 4); on = 1; sd = 0; next } /^Stage demo: / { sd = 1 } END { if (on && !sd) print h }'; }
trap 'rm -rf "$tmp"' EXIT
: > "$tmp/ship"; : > "$tmp/rel"
if git rev-parse -q --verify HEAD >/dev/null 2>&1; then
  if [ -n "$prodref" ] && ! git rev-parse -q --verify "$prodref^{commit}" >/dev/null 2>&1; then
    echo "gate-items: no ref named $prodref" >&2; exit 1
  fi
  where_of() { [ -n "$prodref" ] || return 0; if git merge-base --is-ancestor "$1" "$prodref" 2>/dev/null; then echo production; else echo staging; fi; }
  if [ "$done" != /dev/null ]; then
    gates_of < "$done" | while IFS= read -r slug; do
      c=$(git log --format=%H --reverse -G"^## $slug\$" -- "$done" 2>/dev/null | head -n 1)
      [ -n "$c" ] || continue
      r=$(git tag --contains "$c" --list "${tagp}v*" --sort=v:refname 2>/dev/null | head -n 1)
      printf '%s\t%s\t%s\n' "$slug" "$r" "$(where_of "$c")"
    done > "$tmp/ship"
  fi
  prev=
  [ -n "$releases" ] && for t in $(git tag --list "${tagp}v*" --sort=v:refname); do
    git show "$t:./docs/done.md" 2>/dev/null | gates_of > "$tmp/now" || :
    if [ -n "$prev" ]; then git show "$prev:./docs/done.md" 2>/dev/null | gates_of > "$tmp/was" || :; else : > "$tmp/was"; fi
    gates=$(grep -vxF -f "$tmp/was" "$tmp/now" 2>/dev/null | tr '\n' ' ' | sed 's/ $//') || gates=
    [ -s "$tmp/was" ] || gates=$(tr '\n' ' ' < "$tmp/now" | sed 's/ $//')
    [ -n "$gates" ] && printf '%s\t%s\t%s\n' "$t" "$(where_of "$t^{commit}")" "$gates" >> "$tmp/rel"
    prev=$t
  done
fi
design= arch=
[ -f docs/design.md ] && design=docs/design.md
[ -f docs/tech/architecture.md ] && arch=docs/tech/architecture.md

awk -v active="$active" -v gstep="$gstep" -v shipf="$tmp/ship" -v relf="$tmp/rel" -v design="$design" -v arch="$arch" -v donef="$done" -v openf="$open" '
function esc(s,   out) {
  gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s)
  gsub(/\n/, "\\n", s); gsub(/\t/, "\\t", s); gsub(/\r/, "\\r", s)
  out = ""
  while (match(s, /[\001-\037]/)) { out = out substr(s, 1, RSTART - 1) sprintf("\\u%04x", ord[substr(s, RSTART, 1)]); s = substr(s, RSTART + 1) }
  return out s
}
function q(s) { return "\"" esc(s) "\"" }
function qn(s) { return s == "" ? "null" : q(s) }
function trim(s) { sub(/^[ \t\n]+/, "", s); sub(/[ \t\n]+$/, "", s); return s }
# Bytes above 0x7f are kept, so a stage named in another script keeps its own key.
function slugify(s) { s = tolower(s); gsub(/[^a-z0-9\200-\377]+/, "-", s); gsub(/^-+|-+$/, "", s); return s }
# The name of a gate section a line opens ("Depends on:", "**Acceptance:**"), or "" for any other
# line: only the sections intake writes count, so a wrapped line such as
# He can then say: "..." stays part of the paragraph it continues. Sets rest to the text after it.
function label(line,   t, n) {
  t = line; gsub(/^[ \t*]+/, "", t)
  if (!match(tolower(t), /^(builds|demo|depends on|decided|decide by proof|open|qa|input surface|tried to break|acceptance)[*]*:[*]*/)) return ""
  rest = trim(substr(t, RLENGTH + 1)); n = tolower(substr(t, 1, RLENGTH)); gsub(/[*:]/, "", n); return n
}
function is_later(line,   t) { t = tolower(line); gsub(/^[ \t*]+/, "", t); return t ~ /^later[ \t]*(\([^)]*\))?[ \t]*:/ }
function add(b, line) { return b == "" ? line : b "\n" line }
function addstage(name,   s) {
  s = slugify(name); if (s == "") return ""
  if (!(s in sname)) { sname[s] = name; sorder[++ns] = s }
  return s
}
function newgate(slug, stage, state) {
  if (!(slug in gstate)) gorder[++ng] = slug
  gstate[slug] = state; gstage[slug] = stage; gbody[slug] = ""; gdep[slug] = ""; gacc[slug] = ""; gsum[slug] = ""
  known[slug] = 1
}
function exists(f,   l, r) { r = (getline l < f); close(f); return r >= 0 }
BEGIN {
  for (i = 1; i < 32; i++) ord[sprintf("%c", i)] = i
  while ((getline l < shipf) > 0) { split(l, sa, "\t"); srel[sa[1]] = sa[2]; swhere[sa[1]] = sa[3] }
  while ((getline l < relf) > 0) { split(l, sa, "\t"); nr++; rtag[nr] = sa[1]; rwhere[nr] = sa[2]; rgates[nr] = sa[3] }
}

# A file saved with Windows line endings reads the same as one without.
{ sub(/\r$/, "") }

# docs/open.md: one question per "## <slug>" heading, read after the roadmap.
FILENAME == openf {
  if ($0 ~ /^(```|~~~)/) ofence = !ofence
  if (!ofence && $0 ~ /^## [^ ]/) { o = substr($0, 4); if (!(o in obody)) oorder[++no] = o; obody[o] = ""; next }
  if (o != "") obody[o] = add(obody[o], $0)
  next
}

# docs/done.md: one entry per "## <slug>" heading; a later entry for the same slug wins.
FILENAME == donef {
  if ($0 ~ /^## [^ ]/) {
    d = substr($0, 4); if (!(d in dbody)) dorder[++nd] = d
    dbody[d] = ""; dacc[d] = ""; dplan[d] = ""; dstage[d] = ""; dsum[d] = ""; dby[d] = ""; ddate[d] = ""; known[d] = 1; cur = d
    delete dsd[d]; next
  }
  if (cur == "") next
  if ($0 ~ /^<!-- ship-gate [^ ]+ -->$/) next
  dbody[cur] = add(dbody[cur], $0)
  if ($0 ~ /^Accepted: /) { a = substr($0, 11); gsub(/^"|"$/, "", a); dacc[cur] = a }
  if ($0 ~ /^Stage: /) dstage[cur] = substr($0, 8)
  if ($0 ~ /^Stage demo: /) dsd[cur] = 1
  if ($0 ~ /^Summary: /) dsum[cur] = substr($0, 10)
  if ($0 ~ /^Accepted by: /) dby[cur] = substr($0, 14)
  if ($0 ~ /^Date: / && ddate[cur] == "") ddate[cur] = substr($0, 7)
  if ($0 ~ /^Plan: / && match($0, /`plan-[^`]+`/)) dplan[cur] = substr($0, RSTART + 1, RLENGTH - 2)
  next
}

# docs/roadmap.md: stages are "## Stage: <name>", gates are "### <slug>" sections, one-line gates
# are "- <slug>: ..." under a Later line. The tooling-fixes section is not gates.
/^(```|~~~)/ { fence = !fence; if (g != "") gbody[g] = add(gbody[g], $0); next }
fence { if (g != "") gbody[g] = add(gbody[g], $0); next }
/^## / {
  g = ""; later = 0; cap = ""; skip = ($0 ~ /^## Tooling fixes/)
  st = ""; sbodyon = 0
  if (!skip && $0 ~ /^## Stage: /) { st = addstage(substr($0, 11)); sbodyon = 1 }
  next
}
skip { next }
/^### / {
  g = substr($0, 5); later = 0; cap = ""; sbodyon = 0
  newgate(g, st, g == active ? "active" : "ready"); next
}
/^#/ { g = ""; later = 0; cap = ""; sbodyon = 0; next }
{ if (is_later($0)) { g = ""; later = 1; lastl = ""; cap = ""; sbodyon = 0; next } }
later {
  if ($0 ~ /^- [a-z0-9][a-z0-9-]*: /) {
    s = substr($0, 3); sub(/:.*/, "", s)
    newgate(s, st, s == active ? "active" : "planned")
    b = substr($0, 3); sub(/^[^:]*: /, "", b); gbody[s] = b; gsum[s] = b; lastl = s
  } else if (lastl != "" && $0 ~ /^[ \t]+Filed as: /) {
    # A Later gate is one line, so the issue or work item it was filed as sits on an indented
    # line under it; the body of the item carries it at column 0, after a blank line so Markdown
    # keeps it a paragraph of its own, where the mirrors look for it.
    t = $0; sub(/^[ \t]+/, "", t); gbody[lastl] = gbody[lastl] "\n\n" t
  }
  next
}
sbodyon && st != "" { sbody[st] = add(sbody[st], $0); next }
g != "" {
  gbody[g] = add(gbody[g], $0)
  # A blank line ends the Acceptance paragraph once it has text; Depends on may be a list
  # under a blank line, so only the next section ends it.
  if ($0 ~ /^[ \t]*$/) { if ((cap == "acc" && gacc[g] != "") || cap == "bld") cap = ""; next }
  if ((l = label($0)) != "") {
    cap = l == "depends on" ? "dep" : l == "acceptance" ? "acc" : l == "builds" ? "bld" : ""
    if (cap == "dep") gdep[g] = rest
    if (cap == "acc") gacc[g] = rest
    if (cap == "bld") gsum[g] = rest
    next
  }
  if (cap == "bld") gsum[g] = trim(gsum[g] " " trim($0))
  if (cap == "dep") gdep[g] = gdep[g] " " $0
  if (cap == "acc") gacc[g] = trim(gacc[g] " " trim($0))
  next
}

function deps(slug,   d, n, t, i, out, seen) {
  # What is in brackets is the reason, not another gate: "import (unlike export)".
  d = gdep[slug]; gsub(/\([^)]*\)/, " ", d)
  n = split(d, t, /[^a-z0-9-]+/); out = ""
  for (i = 1; i <= n; i++)
    if (t[i] != "" && t[i] != slug && (t[i] in known) && !(t[i] in seen)) {
      seen[t[i]] = 1; out = out (out == "" ? "" : ",") q("gate:" t[i])
    }
  return "[" out "]"
}
# emit prints one item; e_step, e_rel, e_where and e_gates (a JSON array) are set by the caller
# for the items they apply to, and cleared here after each item.
function emit(key, kind, title, state, parent, dep, acc, stage, links, body, by, on,   pq) {
  pq = (parent == "") ? "null" : q("stage:" parent)
  printf("{\"v\":1,\"key\":%s,\"kind\":%s,\"title\":%s,\"state\":%s,\"parent\":%s,\"depends_on\":%s,\"fields\":{\"acceptance\":%s,\"stage\":%s,\"accepted_by\":%s,\"accepted_on\":%s,\"step\":%s,\"release\":%s,\"where\":%s,\"gates\":%s},\"links\":[%s],\"body\":%s}\n", \
    q(key), q(kind), q(title), q(state), pq, dep, qn(acc), qn(stage), qn(by), qn(on), qn(e_step), qn(e_rel), qn(e_where), (e_gates == "" ? "null" : e_gates), links, q(trim(body)))
  e_step = ""; e_rel = ""; e_where = ""; e_gates = ""
}
# headline(TEXT): its first sentence, on one line, cut at a word near 100 characters.
function headline(t) {
  t = trim(t); gsub(/[ \t\n]+/, " ", t)
  if (match(t, /[.?!]( |$)/)) t = substr(t, 1, RSTART)
  if (length(t) > 100) { t = substr(t, 1, 100); sub(/ [^ ]*$/, "", t); t = t "..." }
  return t
}
function titled(slug, text,   h) { h = headline(text); return h == "" ? slug : slug ": " h }
function link(lbl, path) { return "{\"label\":" q(lbl) ",\"path\":" q(path) "}" }
function rank(s) { return s == "active" ? 3 : s == "ready" ? 2 : s == "planned" ? 1 : 0 }
END {
  # A gate shipped and not back in the roadmap is shipped; its stage comes from its done entry.
  for (i = 1; i <= nd; i++) {
    d = dorder[i]
    # A demo of a whole stage belongs to that stage and is never a gate: the newest one is kept.
    if (d in dsd) {
      if (!(d in gstate)) delete known[d]
      if (dstage[d] != "" && (s = addstage(dstage[d])) != "") sdemo[s] = d
      continue
    }
    if (d in gstate) continue
    newgate(d, dstage[d] == "" ? "" : addstage(dstage[d]), "shipped")
  }
  for (i = 1; i <= ng; i++) {
    s = gorder[i]; if (gstage[s] == "") continue
    if (rank(gstate[s]) > rank(sstate[gstage[s]])) sstate[gstage[s]] = gstate[s]
  }
  sl = ""
  if (design != "") sl = link("Design", design)
  if (arch != "") sl = sl (sl == "" ? "" : ",") link("Architecture", arch)
  for (i = 1; i <= ns; i++) {
    s = sorder[i]
    if (s in sdemo) {
      d = sdemo[s]
      emit("stage:" s, "stage", sname[s], rank(sstate[s]) ? sstate[s] : "shipped", "", "[]", dacc[d], s, sl, trim(sbody[s]) (trim(sbody[s]) == "" ? "" : "\n\n") trim(dbody[d]), dby[d], ddate[d])
    } else emit("stage:" s, "stage", sname[s], rank(sstate[s]) ? sstate[s] : "shipped", "", "[]", "", s, sl, sbody[s])
  }
  for (i = 1; i <= ng; i++) {
    s = gorder[i]; state = gstate[s]; links = ""
    if (state == "active") { links = link("Plan", "docs/plan.md"); e_step = gstep }
    if (state == "shipped") {
      e_rel = srel[s]; e_where = swhere[s]
      p = "docs/decisions/sources/" dplan[s] ".md"
      if (dplan[s] != "" && exists(p)) links = link("Plan as shipped", p)
      emit("gate:" s, "gate", titled(s, dsum[s]), state, gstage[s], "[]", dacc[s], gstage[s], links, dbody[s], dby[s], ddate[s])
    } else {
      emit("gate:" s, "gate", titled(s, gsum[s]), state, gstage[s], deps(s), gacc[s], gstage[s], links, gbody[s])
    }
  }
  # Open questions last, in file order. The title is the slug and the first sentence, cut at a
  # word near 100 characters, so a reader of the issue list sees what is undecided.
  for (i = 1; i <= no; i++) {
    o = oorder[i]; b = trim(obody[o])
    emit("question:" o, "question", titled(o, b), "open", "", "[]", "", "", link("Open questions", "docs/open.md"), b)
  }
  # Releases last, in version order: each v* tag that added shipped gates, with where it is.
  for (i = 1; i <= nr; i++) {
    n = split(rgates[i], gs, " "); arr = ""; b = ""
    for (j = 1; j <= n; j++) {
      arr = arr (arr == "" ? "" : ",") q("gate:" gs[j])
      b = b "- " titled(gs[j], dsum[gs[j]]) "\n"
    }
    e_where = rwhere[i]; e_gates = "[" arr "]"
    emit("release:" rtag[i], "release", rtag[i], "shipped", "", "[]", "", "", "", b)
  }
}
' "$done" "$roadmap" "$open"

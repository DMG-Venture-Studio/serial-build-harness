#!/bin/sh
# gate-items.sh: prints the project's stages and gates as JSON Lines, one item per line, for a
# projector to mirror into an issue tracker (the greenfield scaffold's mirrors them into GitHub
# issues). It reads the ledger and writes nothing, so the ledger stays the only source of truth
# and nothing is ever read back from the tracker.
#
# It is self-contained (POSIX sh and awk, no other plugin file) because it is copied into each
# project: the plugin is not installed where the projector runs (GitHub Actions).
#
#   sh gate-items.sh [project-dir]             print the items
#   sh gate-items.sh --install [project-dir]   copy this file to scripts/serial-build/gate-items.sh
#   sh gate-items.sh --version                 print the contract version
#
# Contract version 1. Every line is one object, keys always in this order:
#   v            1
#   key          "stage:<slug>" or "gate:<slug>"; stable for the life of the item
#   kind         "stage" (the parent of its gates) or "gate"
#   title        the stage's name or the gate's slug
#   state        "planned" (a one-line gate under Later), "ready" (written out),
#                "active" (the gate docs/plan.md is for), "shipped" (in docs/done.md and not back
#                in the roadmap); a stage takes the most advanced state among its open gates, or
#                "shipped" when it has none left
#   parent       a stage key, or null: no stage, or a gate shipped before done entries named one
#                (null on a shipped gate means unknown, not "remove the parent")
#   depends_on   gate keys named on the gate's "Depends on:" lines that are gates of this project
#   fields       {"acceptance": the Acceptance paragraph or null, "stage": the stage slug or null}
#   links        [{"label", "path"}], paths relative to the project root: the plan while active,
#                the plan as shipped, and for a stage the design and architecture docs
#   body         markdown: the gate's roadmap section, its Later line, or its done entry
# Output order is stable (roadmap order, then gates found only in docs/done.md), so a projector
# that compares before writing makes no writes on a second run over an unchanged ledger.
# No docs/roadmap.md and no docs/done.md: prints nothing and exits 0. A ledger file that exists
# but cannot be read: a message on stderr and exit 1.
set -eu

VERSION=1
case "${1:-}" in
  --version) echo "$VERSION"; exit 0 ;;
  --install)
    dir=${2:-.}
    mkdir -p "$dir/scripts/serial-build"
    cp "$0" "$dir/scripts/serial-build/gate-items.sh"
    echo "gate-items: copied to $dir/scripts/serial-build/gate-items.sh (contract $VERSION); commit it so the projector can run it."
    exit 0 ;;
esac
cd "${1:-.}"
export LC_ALL=C

roadmap=docs/roadmap.md done=docs/done.md plan=docs/plan.md
for f in "$roadmap" "$done" "$plan"; do
  if [ -e "$f" ] && ! [ -r "$f" ]; then echo "gate-items: $f exists but cannot be read" >&2; exit 1; fi
done
[ -f "$roadmap" ] || [ -f "$done" ] || exit 0
[ -f "$roadmap" ] || roadmap=/dev/null
[ -f "$done" ] || done=/dev/null
active=
[ -f "$plan" ] && active=$(awk '/^# / { print substr($0, 3); exit }' "$plan")
design= arch=
[ -f docs/design.md ] && design=docs/design.md
[ -f docs/tech/architecture.md ] && arch=docs/tech/architecture.md

awk -v active="$active" -v design="$design" -v arch="$arch" -v donef="$done" '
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
function slugify(s) { s = tolower(s); gsub(/[^a-z0-9]+/, "-", s); gsub(/^-+|-+$/, "", s); return s }
function is_later(line,   t) { t = tolower(line); gsub(/^[ \t*]+/, "", t); return t ~ /^later[ \t]*(\([^)]*\))?[ \t]*:/ }
function add(b, line) { return b == "" ? line : b "\n" line }
function addstage(name,   s) {
  s = slugify(name); if (s == "") return ""
  if (!(s in sname)) { sname[s] = name; sorder[++ns] = s }
  return s
}
function newgate(slug, stage, state) {
  if (!(slug in gstate)) gorder[++ng] = slug
  gstate[slug] = state; gstage[slug] = stage; gbody[slug] = ""; gdep[slug] = ""; gacc[slug] = ""
  known[slug] = 1
}
function exists(f,   l, r) { r = (getline l < f); close(f); return r >= 0 }
BEGIN { for (i = 1; i < 32; i++) ord[sprintf("%c", i)] = i }

# docs/done.md: one entry per "## <slug>" heading; a later entry for the same slug wins.
FILENAME == donef {
  if ($0 ~ /^## [^ ]/) {
    d = substr($0, 4); if (!(d in dbody)) dorder[++nd] = d
    dbody[d] = ""; dacc[d] = ""; dplan[d] = ""; dstage[d] = ""; known[d] = 1; cur = d; next
  }
  if (cur == "") next
  if ($0 ~ /^<!-- ship-gate [^ ]+ -->$/) next
  dbody[cur] = add(dbody[cur], $0)
  if ($0 ~ /^Accepted: /) { a = substr($0, 11); gsub(/^"|"$/, "", a); dacc[cur] = a }
  if ($0 ~ /^Stage: /) dstage[cur] = substr($0, 8)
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
{ if (is_later($0)) { g = ""; later = 1; cap = ""; sbodyon = 0; next } }
later {
  if ($0 ~ /^- [a-z0-9][a-z0-9-]*: /) {
    s = substr($0, 3); sub(/:.*/, "", s)
    newgate(s, st, s == active ? "active" : "planned")
    b = substr($0, 3); sub(/^[^:]*: /, "", b); gbody[s] = b
  }
  next
}
sbodyon && st != "" { sbody[st] = add(sbody[st], $0); next }
g != "" {
  gbody[g] = add(gbody[g], $0)
  if ($0 ~ /^[ \t]*$/) { cap = ""; next }
  if ($0 ~ /^Depends on:/) { cap = "dep"; gdep[g] = substr($0, 12); next }
  if ($0 ~ /^Acceptance:/) { cap = "acc"; gacc[g] = trim(substr($0, 12)); next }
  if ($0 ~ /^[A-Z][A-Za-z ]*: /) { cap = ""; next }
  if (cap == "dep") gdep[g] = gdep[g] " " $0
  if (cap == "acc") gacc[g] = trim(gacc[g] " " trim($0))
  next
}

function deps(slug,   n, t, i, out, seen) {
  n = split(gdep[slug], t, /[^a-z0-9-]+/); out = ""
  for (i = 1; i <= n; i++)
    if (t[i] != "" && t[i] != slug && (t[i] in known) && !(t[i] in seen)) {
      seen[t[i]] = 1; out = out (out == "" ? "" : ",") q("gate:" t[i])
    }
  return "[" out "]"
}
function emit(key, kind, title, state, parent, dep, acc, stage, links, body,   pq) {
  pq = (parent == "") ? "null" : q("stage:" parent)
  printf("{\"v\":1,\"key\":%s,\"kind\":%s,\"title\":%s,\"state\":%s,\"parent\":%s,\"depends_on\":%s,\"fields\":{\"acceptance\":%s,\"stage\":%s},\"links\":[%s],\"body\":%s}\n", \
    q(key), q(kind), q(title), q(state), pq, dep, qn(acc), qn(stage), links, q(trim(body)))
}
function link(label, path) { return "{\"label\":" q(label) ",\"path\":" q(path) "}" }
function rank(s) { return s == "active" ? 3 : s == "ready" ? 2 : s == "planned" ? 1 : 0 }
END {
  # A gate shipped and not back in the roadmap is shipped; its stage comes from its done entry.
  for (i = 1; i <= nd; i++) {
    d = dorder[i]
    if (d in gstate) continue
    newgate(d, dstage[d] == "" ? "" : addstage(dstage[d]), "shipped")
  }
  for (i = 1; i <= ng; i++) {
    s = gorder[i]; if (gstage[s] == "") continue
    sany[gstage[s]] = 1
    if (rank(gstate[s]) > rank(sstate[gstage[s]])) sstate[gstage[s]] = gstate[s]
  }
  sl = ""
  if (design != "") sl = link("Design", design)
  if (arch != "") sl = sl (sl == "" ? "" : ",") link("Architecture", arch)
  for (i = 1; i <= ns; i++) {
    s = sorder[i]
    emit("stage:" s, "stage", sname[s], rank(sstate[s]) ? sstate[s] : (s in sany) ? "shipped" : "planned", "", "[]", "", s, sl, sbody[s])
  }
  for (i = 1; i <= ng; i++) {
    s = gorder[i]; state = gstate[s]; links = ""
    if (state == "active") links = link("Plan", "docs/plan.md")
    if (state == "shipped") {
      p = "docs/decisions/sources/" dplan[s] ".md"
      if (dplan[s] != "" && exists(p)) links = link("Plan as shipped", p)
      emit("gate:" s, "gate", s, state, gstage[s], "[]", dacc[s], gstage[s], links, dbody[s])
    } else {
      emit("gate:" s, "gate", s, state, gstage[s], deps(s), gacc[s], gstage[s], links, gbody[s])
    }
  }
}
' "$done" "$roadmap"

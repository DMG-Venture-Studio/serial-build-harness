#!/bin/sh
# ledger-migrate.sh: moves a project's ledger from the single layout (docs/roadmap.md,
# docs/done.md, docs/open.md, each holding every gate or question) to the files layout, one file
# per gate and per question, so two branches that each work on one gate never edit the same
# file. gate-items.sh describes both layouts; this is the only script that changes one into the
# other.
#
#   ledger-migrate.sh [--dry-run] [project root]
#     Writes each written-out gate of docs/roadmap.md to docs/roadmap/<gate>.md and leaves one
#     line for it in the roadmap, which becomes the index; each entry of docs/done.md to
#     docs/done/<slug>.md; each question of docs/open.md to docs/open/<slug>.md; the order the
#     entries and questions had to docs/done/ORDER and docs/open/ORDER; sets "ledger":
#     {"layout": "files"} in .claude/serial-build.json; and commits exactly that, as one commit.
#     docs/done.md and docs/open.md stay, holding their headers, so their history and every
#     link to them stay good.
#
#     It cannot finish unless gate-items.sh prints the same bytes before and after, with and
#     without --releases, and with --production where "release.production" is set: the mirrors
#     that project the ledger into an issue tracker then have nothing to rewrite. On any
#     difference it puts docs/ and the config back as they were, names the first item that
#     differs, and exits 1.
#
#     It refuses, changing nothing, while: a gate is in flight (the red lane's record is
#     checked against the history of the plan's path, which a move would cut; ship the gate
#     first); docs/ or the config has uncommitted changes; check-canon.sh fails; or the
#     project's own copy of gate-items.sh or release-check.sh (scripts/serial-build/) differs
#     from this plugin's, since an older copy reads a migrated ledger as one-line gates with no
#     questions and nothing shipped, and the mirrors would rewrite every issue (refresh each
#     with its --install and commit that first).
#
#     Run again on a migrated ledger it says so and changes nothing. On a ledger that is partly
#     migrated (a branch cut before the migration added a gate, an entry or a question the old
#     way and was merged since) it moves only what is still in the three files.
#
#     --dry-run does all of it, reports what it would move and that the items are identical,
#     and puts everything back.
#
#   ledger-migrate.sh --prune [project root]
#     Removes from the roadmap's index the line of each gate that has shipped. ship-gate.sh
#     leaves that line where it is, because the index is the one file every gate shares and a
#     ship must not edit it; readers pass over it meanwhile. Run it on the default branch (the
#     handoff does). It changes the index only, checks the items are the same bytes after, and
#     commits nothing.
#
# Exit 0: migrated, pruned, or nothing to do. 1: refused, the reason on stderr.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
dry= prune=
while :; do
  case "${1:-}" in
    --dry-run) dry=1; shift ;;
    --prune) prune=1; shift ;;
    -*) echo "usage: ledger-migrate.sh [--dry-run] [project root] | --prune [project root]" >&2; exit 1 ;;
    *) break ;;
  esac
done
SB_ROOT=${1:-$(sb_project_root)}
cd "$SB_ROOT" || exit 1
SB_ROOT=$(pwd)
refuse() { printf 'ledger-migrate: %s\n' "$1" >&2; exit 1; }
GI="$SB_SCRIPTS/gate-items.sh"
cfg=.claude/serial-build.json
[ -f "$cfg" ] || refuse "no $cfg here, so this is not a serial-build project"
git rev-parse -q --verify HEAD >/dev/null 2>&1 || refuse "not a git repository with a commit; the migration is one commit, and what it changes is put back from the last one when it fails"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/sb-migrate.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
SLUG='^[a-z0-9][a-z0-9-]*$'
# items N: gate-items.sh's output under each set of flags it has, as files $tmp/N.1 to N.4.
flat=$(sb_flatten < "$cfg" 2>/dev/null) || flat=
prodref=$(sb_get "$flat" release.production 2>/dev/null) || prodref=
git rev-parse -q --verify "${prodref:-HEAD}^{commit}" >/dev/null 2>&1 || prodref=
items() {
  sh "$GI" . > "$tmp/$1.1" 2> "$tmp/err" || return 1
  sh "$GI" --releases . > "$tmp/$1.2" 2> "$tmp/err" || return 1
  : > "$tmp/$1.3"; : > "$tmp/$1.4"
  [ -z "$prodref" ] && return 0
  sh "$GI" --production "$prodref" . > "$tmp/$1.3" 2> "$tmp/err" || return 1
  sh "$GI" --production "$prodref" --releases . > "$tmp/$1.4" 2> "$tmp/err"
}
# differs A B: true when any output of the run A differs from B's; names the first item that does.
differs() {
  for k in 1 2 3 4; do
    cmp -s "$tmp/$1.$k" "$tmp/$2.$k" && continue
    awk -v other="$tmp/$2.$k" '
      function key(s) { return match(s, /"key":"[^"]*"/) ? substr(s, RSTART + 7, RLENGTH - 8) : "(no item)" }
      { r = (getline o < other); if (r <= 0) { print "the item " key($0) " is printed before and not after"; f = 1; exit } if (o != $0) { print "the item " key($0) " differs (after: " key(o) ")"; f = 1; exit } }
      END { if (!f) { if ((getline o < other) > 0) print "the item " key(o) " is printed after and not before" } }' "$tmp/$1.$k"
    return 0
  done
  return 1
}
is_later='function is_later(line,   t) { t = tolower(line); gsub(/^[ \t*]+/, "", t); return t ~ /^later[ \t]*(\([^)]*\))?[ \t]*:/ }'

if [ -n "$prune" ]; then
  [ "$(sb_layout)" = files ] || refuse "this ledger is in the single layout, where ship-gate.sh removes a shipped gate from docs/roadmap.md itself; there is no index to prune"
  [ -f docs/roadmap.md ] || refuse "no docs/roadmap.md"
  items before || refuse "gate-items.sh fails on this ledger: $(cat "$tmp/err")"
  shipped=$(ls docs/done 2>/dev/null | sed -n 's/^\([a-z0-9][a-z0-9-]*\)\.md$/\1/p' | tr '\n' ' ')
  written=$(ls docs/roadmap 2>/dev/null | sed -n 's/^\([a-z0-9][a-z0-9-]*\)\.md$/\1/p' | tr '\n' ' ')
  cp docs/roadmap.md "$tmp/roadmap.was"
  awk -v shipped="$shipped" -v written="$written" -v out="$tmp/pruned" "$is_later"'
    BEGIN { n = split(shipped, x, " "); for (i = 1; i <= n; i++) s[x[i]] = 1; n = split(written, x, " "); for (i = 1; i <= n; i++) w[x[i]] = 1; printf "" > out }
    { t = $0; sub(/\r$/, "", t) }
    t ~ /^(```|~~~)/ { fence = !fence; print; next }
    fence { print; next }
    t ~ /^## / { later = 0; gone = 0; skip = (t ~ /^## Tooling fixes/); print; next }
    skip { print; next }
    t ~ /^#/ { later = 0; gone = 0; print; next }
    is_later(t) { later = 1; gone = 0; print; next }
    later && t ~ /^- [a-z0-9][a-z0-9-]*: / {
      u = substr(t, 3); sub(/:.*/, "", u)
      if ((u in s) && !(u in w)) { gone = 1; print u >> out; next }
      gone = 0; print; next
    }
    later && gone && t ~ /^[ \t]+Filed as: / { next }
    { gone = 0; print }' "$tmp/roadmap.was" > docs/roadmap.md
  if ! items after || differs before after > "$tmp/why"; then
    cp "$tmp/roadmap.was" docs/roadmap.md
    refuse "pruning would change what gate-items.sh prints ($(cat "$tmp/why" 2>/dev/null)), so docs/roadmap.md is left as it was"
  fi
  if [ -s "$tmp/pruned" ]; then
    printf 'ledger-migrate: pruned from the index of docs/roadmap.md the line of each shipped gate: %s. Not committed; it goes with your next commit of docs/.\n' "$(tr '\n' ' ' < "$tmp/pruned" | sed 's/ $//')"
  else
    echo "ledger-migrate: the index of docs/roadmap.md holds no line of a shipped gate; nothing to prune."
  fi
  exit 0
fi

# What is still in the three single files.
ngates=0 nentries=0 nquestions=0
[ -f docs/roadmap.md ] && ngates=$(awk '{ sub(/\r$/, "") } /^(```|~~~)/ { fence = !fence; next } fence { next } /^## / { skip = /^## Tooling fixes/; next } !skip && /^### / { n++ } END { print n + 0 }' docs/roadmap.md)
[ -f docs/done.md ] && nentries=$(awk '{ sub(/\r$/, "") } /^## [^ ]/ { n++ } END { print n + 0 }' docs/done.md)
[ -f docs/open.md ] && nquestions=$(awk '{ sub(/\r$/, "") } /^(```|~~~)/ { fence = !fence } !fence && /^## [^ ]/ { n++ } END { print n + 0 }' docs/open.md)
if [ "$(sb_layout)" = files ] && [ "$((ngates + nentries + nquestions))" -eq 0 ]; then
  echo "ledger-migrate: this ledger is already in the files layout (one file per gate and question); nothing to move."
  exit 0
fi

# The refusals, each before anything is written.
plans=$( { [ -f docs/plan.md ] && awk '/^# / { print substr($0, 3); exit }' docs/plan.md
  for f in docs/plan/*.md; do [ -f "$f" ] || continue; case "$f" in (*.demo.md|*.red.md) continue ;; esac; f=${f##*/}; printf '%s\n' "${f%.md}"; done; } | tr '\n' ' ' | sed 's/ $//')
if [ -f docs/plan.md ] || [ -n "$plans" ]; then
  refuse "a gate is in flight (${plans:-docs/plan.md}), and the ledger is not migrated under it: the red lane's record is checked against the history of the plan's path, which a move would cut. Ship the gate on the layout it was planned on, then run this again."
fi
dirty=$(git status --porcelain -- docs "$cfg" 2>/dev/null | head -n 5)
[ -z "$dirty" ] || refuse "docs/ or $cfg has changes that are not committed, and a failed migration is undone by putting both back from the last commit; commit or drop them first:
$dirty"
for c in gate-items.sh release-check.sh; do
  if [ -f "scripts/serial-build/$c" ] && ! cmp -s "$SB_SCRIPTS/$c" "scripts/serial-build/$c"; then
    refuse "this project's copy scripts/serial-build/$c differs from the plugin's. Where the copy runs (a mirror or a release workflow in CI) an older one reads a migrated ledger as one-line gates with no questions and nothing shipped, and would rewrite every mirrored issue. Refresh it and commit that first: sh \"$SB_SCRIPTS/$c\" --install ."
  fi
done
if ! canon=$(sh "$SB_SCRIPTS/check-canon.sh" . 2>&1); then
  refuse "the canon check fails on the ledger as it stands, and a ledger that fails it is not moved (a slug in two places would become one file). Fix what it names first:
$(printf '%s\n' "$canon" | grep -A3 '^FAIL')"
fi
bad=$( { [ -f docs/roadmap.md ] && awk '{ sub(/\r$/, "") } /^(```|~~~)/ { fence = !fence; next } fence { next } /^## / { skip = /^## Tooling fixes/; next } !skip && /^### / { print substr($0, 5) }' docs/roadmap.md
  [ -f docs/done.md ] && awk '{ sub(/\r$/, "") } /^## [^ ]/ { print substr($0, 4) }' docs/done.md
  [ -f docs/open.md ] && awk '{ sub(/\r$/, "") } /^(```|~~~)/ { fence = !fence } !fence && /^## [^ ]/ { print substr($0, 4) }' docs/open.md
  } | grep -v -E "$SLUG" | head -n 5)
[ -z "$bad" ] || refuse "these headings are not slugs (lower-case letters, digits and dashes), so no file can be named after them; rename each first:
$bad"
for d in roadmap done open; do
  [ ! -e "docs/$d" ] || [ -d "docs/$d" ] || refuse "docs/$d exists and is not a folder"
done
items before || refuse "gate-items.sh fails on this ledger as it stands: $(cat "$tmp/err")"

restore() {
  git reset -q -- docs "$cfg" 2>/dev/null
  git checkout -q -- docs "$cfg" 2>/dev/null
  git clean -fdq -- docs/roadmap docs/done docs/open 2>/dev/null
}
trap 'restore; rm -rf "$tmp"; exit 130' INT TERM HUP

# trimmed FILE: FILE without its trailing blank lines.
trimmed() { awk '{ line[NR] = $0 } /[^ \t\r]/ { last = NR } END { for (i = 1; i <= last; i++) print line[i] }' "$1"; }

# 1. The roadmap: each written-out gate to a file of its own, a line for it in the index.
if [ "$ngates" -gt 0 ]; then
  mkdir -p docs/roadmap "$tmp/gates"
  awk -v dir="$tmp/gates" "$is_later"'
    # sentence SLUG: the first sentence of the Builds paragraph of the gate collected in body[].
    function sentence(   i, t, b, inb) {
      b = ""
      for (i = 1; i <= nb; i++) {
        t = body[i]; sub(/\r$/, "", t)
        if (!inb) { gsub(/^[ \t*]+/, "", t); if (tolower(t) ~ /^builds[*]*:/) { sub(/^[^:]*:[* \t]*/, "", t); b = t; inb = 1 } continue }
        if (t ~ /[^ \t]/) b = b " " t; else break
      }
      gsub(/[ \t]+/, " ", b); sub(/^ /, "", b)
      if (match(b, /[.?!]( |$)/)) b = substr(b, 1, RSTART)
      return b == "" ? "written out, not yet planned." : b
    }
    function close_gate(   i, f) {
      if (g == "") return
      f = dir "/" g ".md"
      print "# " g > f
      for (i = 1; i <= nb; i++) print body[i] > f
      close(f)
      # The index line stands where the section stood, under the Later line of its stage.
      if (!later) { print (opener != "" ? opener : "Later:"); later = 1; if (opener != "") used = 1 }
      print "- " g ": " sentence()
      g = ""; nb = 0
    }
    # The Later line a stage already has opens its list, wherever in the stage it stood.
    NR == FNR {
      t = $0; sub(/\r$/, "", t)
      if (t ~ /^(```|~~~)/) { f1 = !f1; next }
      if (f1) next
      if (t ~ /^## /) { stage1++; next }
      if (is_later(t) && !(stage1 in open1)) open1[stage1] = $0
      next
    }
    { t = $0; sub(/\r$/, "", t) }
    t ~ /^(```|~~~)/ { fence = !fence; if (g != "") body[++nb] = $0; else print; next }
    fence { if (g != "") body[++nb] = $0; else print; next }
    t ~ /^## / {
      close_gate(); stage++; later = 0; used = 0; opener = (stage in open1) ? open1[stage] : ""
      skip = (t ~ /^## Tooling fixes/); print; next
    }
    skip { print; next }
    t ~ /^### / { close_gate(); g = substr(t, 5); nb = 0; next }
    is_later(t) {
      close_gate()
      # Its own Later line, already written above the gates that stood before it.
      if (later && used && $0 == opener) { used = 0; next }
      later = 1; print; next
    }
    g != "" { body[++nb] = $0; next }
    t ~ /^#/ { later = 0 }
    { print }
    END { close_gate() }' docs/roadmap.md docs/roadmap.md > "$tmp/index.raw" || { restore; refuse "could not split docs/roadmap.md"; }
  # A gate took the blank line under it into its file; a heading keeps one above it.
  awk '/^(```|~~~)/ { fence = !fence } !fence && /^#/ && NR > 1 && prev ~ /[^ \t\r]/ { print "" } { print; prev = $0 }' "$tmp/index.raw" > "$tmp/index"
  for f in "$tmp/gates"/*.md; do
    [ -f "$f" ] || continue
    s=${f##*/}
    [ ! -e "docs/roadmap/$s" ] || { restore; refuse "docs/roadmap/$s already exists, and docs/roadmap.md still writes that gate out; one of the two is stale"; }
    trimmed "$f" > "docs/roadmap/$s"
  done
  cat "$tmp/index" > docs/roadmap.md
fi

# split FILE DIR FENCES TITLE: each "## <slug>" entry of FILE to DIR/<slug>.md (opening with
# TITLE and the slug), the slugs in order to DIR/ORDER.new, and what stands above the first
# entry back to FILE. FENCES is 1 where a heading inside a code fence is no heading.
split() {
  mkdir -p "$2" "$tmp/split"
  rm -f "$tmp/split"/*
  awk -v dir="$tmp/split" -v fences="$3" -v title="$4" '
    { t = $0; sub(/\r$/, "", t) }
    fences && t ~ /^(```|~~~)/ { fence = !fence }
    !fence && t ~ /^## [^ ]/ {
      if (f != "") close(f)
      s = substr(t, 4); f = dir "/" s ".md"; print s > (dir "/ORDER")
      print title s > f; next
    }
    f != "" { print > f; next }
    { print > (dir "/HEAD") }' "$1"
  while IFS= read -r s; do
    [ ! -e "$2/$s.md" ] || { restore; refuse "$2/$s.md already exists, and $1 still holds an entry \"## $s\"; one of the two is stale"; }
    trimmed "$tmp/split/$s.md" > "$2/$s.md"
  done < "$tmp/split/ORDER"
  # The entries still in the file came before every file there was, so they lead the order.
  { cat "$tmp/split/ORDER"; [ -f "$2/ORDER" ] && cat "$2/ORDER"; } | awk '!seen[$0]++' > "$tmp/order.new"
  cat "$tmp/order.new" > "$2/ORDER"
  if [ -f "$tmp/split/HEAD" ]; then trimmed "$tmp/split/HEAD" > "$1"; else : > "$1"; fi
}
# 2. The done record, each entry as ship-gate.sh wrote it, so its checksum still holds.
[ "$nentries" -eq 0 ] || split docs/done.md docs/done 0 "## "
# 3. The open questions.
[ "$nquestions" -eq 0 ] || split docs/open.md docs/open 1 "# "

# 4. The config names the layout, which is what switches every reader over.
if [ "$(sb_layout)" != files ]; then
  if grep -q '"ledger"[[:space:]]*:' "$cfg"; then
    if grep -q '"layout"[[:space:]]*:' "$cfg"; then
      sed 's/\("layout"[[:space:]]*:[[:space:]]*\)"[a-z]*"/\1"files"/' "$cfg" > "$tmp/cfg"
    else
      sed 's/\("ledger"[[:space:]]*:[[:space:]]*{\)/\1"layout": "files", /' "$cfg" > "$tmp/cfg"
    fi
  else
    awk '!put && /\{/ { i = index($0, "{"); print substr($0, 1, i); print "  \"ledger\": {\"layout\": \"files\"},"; r = substr($0, i + 1); if (r ~ /[^ \t\r]/) print r; put = 1; next } { print }' "$cfg" > "$tmp/cfg"
  fi
  cat "$tmp/cfg" > "$cfg"
  flat=$(sb_flatten < "$cfg" 2>/dev/null) && [ "$(sb_get "$flat" ledger.layout 2>/dev/null)" = files ] && [ "$(sb_layout)" = files ] \
    || { restore; refuse "could not write \"ledger\": {\"layout\": \"files\"} into $cfg and keep it valid JSON; add it by hand is not enough, since the move and the switch are one commit: fix the file's shape (an object opening with \"{\") and run this again"; }
fi

# 5. The same items, byte for byte, or nothing changes.
if ! items after; then
  why=$(cat "$tmp/err"); restore
  refuse "gate-items.sh fails on the migrated ledger ($why), so everything is put back as it was"
fi
if why=$(differs before after); then
  restore
  refuse "the migrated ledger does not print the same items: $why. Everything is put back as it was; nothing is migrated until the output is identical."
fi
if ! canon=$(sh "$SB_SCRIPTS/check-canon.sh" . 2>&1); then
  restore
  refuse "the canon check fails on the migrated ledger, so everything is put back as it was:
$(printf '%s\n' "$canon" | grep -A3 '^FAIL')"
fi
count=$(grep -c . "$tmp/after.1")
sum=$(cksum < "$tmp/after.1" | awk '{ print $1 "-" $2 }')
what="$ngates written-out gate(s) to docs/roadmap/, $nentries done entr(ies) to docs/done/, $nquestions open question(s) to docs/open/"
if [ -n "$dry" ]; then
  restore
  printf 'ledger-migrate: dry run: would move %s, and gate-items.sh prints the same %s item(s) before and after (checksum %s), under every set of flags. Everything is as it was; run it without --dry-run to migrate.\n' "$what" "$count" "$sum"
  exit 0
fi
git add -A -- docs "$cfg" >/dev/null 2>&1 && git commit -q -m "serial-build: the ledger moves to one file per gate

Moved $what, and set \"ledger\": {\"layout\": \"files\"}.
gate-items.sh prints the same $count item(s) before and after, checksum $sum, with and without
--releases${prodref:+ and with --production $prodref}. Nothing else changes in this commit." -- docs "$cfg" \
  || { restore; refuse "the migrated ledger could not be committed, so everything is put back as it was"; }
trap 'rm -rf "$tmp"' INT TERM HUP
printf 'ledger-migrate: moved %s, in one commit (%s). gate-items.sh prints the same %s item(s) before and after, checksum %s.\n' "$what" "$(git rev-parse --short HEAD)" "$count" "$sum"
printf 'ledger-migrate: what is left to you: wherever the project'"'"'s own text names docs/plan.md, or tells a session to edit docs/roadmap.md, docs/done.md or docs/open.md (CLAUDE.md, .claude/rules/, a size check on docs/), say the new paths; sh "%s/scripts/ledger.sh" paths prints them.\n' "$SB_PLUGIN"
exit 0

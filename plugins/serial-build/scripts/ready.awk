# What each pending gate of a repository's projects waits for, from the text of their ledgers.
# lib.sh's sb_ready_rows feeds it and says what it prints. Input: each project's parts in turn,
# each opened by a line that starts with a \001 byte:
#   \001P <project>          the project the parts after it belong to
#   \001H <stage>            a stage its config holds ("idle.held_stages")
#   \001X <gate>TAB<what>TAB<words>   run (being worked on now), quiet (begun, and nobody on it),
#                            plan (approved), ask (its plan holds a parked question),
#                            block (<words> is an open question its plan says blocks it)
#   \001D, \001O, \001R      the done record, the open questions and the roadmap follow
# Output, in roadmap order: <project>TAB<gate>TAB<full|line>TAB<state>TAB<detail>, the state one of
# running, ready, gate, owner, question, unclear, held. With -v waits=1 (lib.sh sb_active_list)
# each row also says whether the gate's stage is held, and the gates it waits on as a whole.
function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
function add(s, x) { return s == "" ? x : s ", " x }

BEGIN { FS = "\n" }
{ sub(/\r$/, "") }
/^\001/ {
  part = substr($0, 2, 1); rest = substr($0, 4)
  if (part == "P") { p = rest; b = p; sub(/.*\//, "", b); shared[b]++ }
  else if (part == "H") heldstage[p, rest] = 1
  else if (part == "X") { split(rest, x, "\t"); mark[p, x[1], x[2]] = (x[2] == "block" ? add(mark[p, x[1], x[2]], x[3]) : x[3] == "" ? "-" : x[3]) }
  stage = ""; skip = later = cur = fence = inq = 0
  next
}
/^(```|~~~)/ { fence = !fence }
fence { next }
part == "D" { if (/^## /) done[p, substr($0, 4)] = 1; next }
part == "O" {
  if (/^## /) { inq = substr($0, 4); open[p, inq] = 1; next }
  if (inq == "") next
  if (/Owner only[ :(]/ || tolower($0) ~ /owner task/) mine[p, inq] = 1
  if (/Recommendation[^:]*:/) advised[p, inq] = 1
  if (/^Taken at approval/) taken[p, inq] = 1
  next
}
part != "R" { next }
/^## / { skip = ($0 ~ /^## Tooling fixes/); stage = $0; sub(/^## (Stage: )?/, "", stage); later = cur = 0; next }
skip { next }
/^### / { new(substr($0, 5), "full", ""); later = 0; next }
/^#/ { later = cur = 0; next }
tolower($0) ~ /^[ \t*]*later[ \t]*(\([^)]*\))?[ \t]*:/ { later = 1; cur = 0; next }
later && /^- [a-z0-9][a-z0-9-]*: / { s = substr($0, 3); t = s; sub(/:.*/, "", s); sub(/^[^:]*: /, "", t); new(s, "line", t); next }
later && /^- [Pp]aused/ {
  t = $0; sub(/\([^)]*\)/, "", t)
  if (match(t, /[a-z0-9][a-z0-9-]*: /)) { s = substr(t, RSTART, RLENGTH - 2); new(s, "line", ""); held[cur] = "paused by its own line" }
  next
}
/^- / { if (later) cur = 0 }
!cur { next }
form[cur] == "line" { if (NF) text[cur] = text[cur] " " trim($0); else cur = 0; next }
/^Depends on:/ && !(cur in deps) { deps[cur] = substr($0, 12); inp = 1; next }
/^\**Held[ .:]/ { t = $0; gsub(/\*/, "", t); sub(/\..*/, "", t); held[cur] = "its text says \"" t "\"" }
inp { if (NF) deps[cur] = deps[cur] " " $0; else inp = 0 }

function new(s, f, t) {
  cur = ++n; gate[n] = s; proj[n] = p; form[n] = f; text[n] = t; at[n] = stage; pend[p, s] = 1; inp = 0
  if (!(p in seenp)) { seenp[p] = 1; plist[++np] = p }
}
# find KIND SLUG: the project whose gate (KIND "gate": shipped or pending) or open question SLUG
# is: the gate's own project first, then any other, one still pending before one that shipped.
function has(kind, q, s) { return kind == "pend" ? ((q, s) in pend) && !((q, s) in done) : kind == "done" ? ((q, s) in done) : ((q, s) in open) }
function find(kind, s,   j, k) {
  if (has(kind, me, s)) return me "\001"
  for (j in projects) if (has(kind, j, s)) return j "\001"
  return ""
}
# label PROJECT SLUG: how a detail names a gate: with its project's last folder (the whole path
# where two projects share one) when that is not the gate's own.
function label(q, s,   b) { b = q; sub(/.*\//, "", b); return (q == me ? s : (q == "." ? "" : (shared[b] > 1 ? q : b) "/") s) }
# take SLUG TICKED ASKED: files one name met in a sentence that says what is waited for. ASKED: the
# sentence calls it a question. Returns 1 when it is a gate or an open question.
function take(s, ticked, asked,   q, w) {
  if (s == gate[i] || (s in met)) return (s in met)
  if (!ticked && s !~ /-/ && !(form[i] == "full" && (((me, s) in pend) || ((me, s) in done)))) return 0
  if (!asked || find("open", s) == "") {
    if ((me, s) in done) { met[s] = 1; return 1 }
    if ((q = find("pend", s)) != "") {
      sub(/\001/, "", q); met[s] = 1
      w = label(q, s)
      if (part_) pgates = add(pgates, w); else gates = add(gates, w)
      return 1
    }
    if (find("done", s) != "") { met[s] = 1; return 1 }
  }
  if ((q = find("open", s)) == "") { if (ticked && !part_) strange = add(strange, s); return 0 }
  sub(/\001/, "", q); met[s] = 1
  if ((q, s) in taken) return 1
  w = label(q, s)
  if (((q, s) in mine) || !((q, s) in advised)) { w = w " (the owner's)"; if (part_) pown = add(pown, w); else own = add(own, w) }
  else { w = w " (it carries a recommendation)"; if (part_) pquest = add(pquest, w); else quest = add(quest, w) }
  return 1
}
# names TEXT: files every name in TEXT; returns how many were gates or open questions.
function names(t,   k, m, w, c, asked) {
  asked = (t ~ /question/); c = 0
  m = split(t, w, "`")
  for (k = 2; k <= m; k += 2) { if (w[k] ~ /^[a-z0-9][a-z0-9-]*$/) c += take(w[k], 1, asked); w[k] = " " }
  t = ""; for (k = 1; k <= m; k++) t = t " " w[k]
  m = split(t, w, /[^a-z0-9-]+/)
  for (k = 1; k <= m; k++) if (w[k] != "") c += take(w[k], 0, asked)
  return c
}
# plain TEXT: TEXT without what its parentheses hold, but for a note that names an open question.
function plain(t,   k, c, d, o, in_) {
  o = ""; d = 0; in_ = ""
  for (k = 1; k <= length(t); k++) {
    c = substr(t, k, 1)
    if (c == "(") { d++; continue }
    if (c == ")" && d) { if (!--d) { if (in_ ~ /open question/) o = o " " in_ " "; in_ = "" } continue }
    if (d) in_ = in_ c; else o = o c
  }
  return o
}
# read_line: what a one-line gate says it waits for, sentence by sentence. A sentence whose subject
# is not the gate itself ("It", "This gate", or none) speaks of a part of it.
function read_line(   t, m, k, s, sen, pre, low, c) {
  t = plain(text[i]); gsub(/not `[^`]*`/, "", t); gsub(/[.;]( |$)/, "&\n", t)
  m = split(t, sen, "\n")
  for (k = 1; k <= m; k++) {
    low = tolower(sen[k])
    if (!match(low, /(depends? on|waits? (also )?(on|for)|(cannot|can not) start (until|before)|once the open questions?)( |$)/)) continue
    pre = trim(substr(low, 1, RSTART - 1)); s = substr(sen[k], RSTART + RLENGTH - 1)
    if (pre ~ /(^| )(not|never|nothing|none|no longer|nobody)$/) continue
    if (substr(low, RSTART, 4) == "once") { s = "question " s; pre = "" }
    part_ = !(pre == "" || pre ~ /(^|[ ,])(it|this gate|the gate|this|gate)( also)?$/)
    if (trim(s) ~ /^(nothing|none|no gate)([^a-z0-9-]|$)/) { if (!part_) free = 1; continue }
    c = names(s)
    if (part_) continue
    if (c) said = 1
    else if (quote == "") { quote = trim(s); sub(/[.;, ]+$/, "", quote); if (length(quote) > 90) quote = substr(quote, 1, 87) "..." }
  }
}
function read_deps(   t, k) {
  part_ = 0
  t = plain(deps[i])
  if (match(t, /\.([ \t]|$)/)) t = substr(t, 1, RSTART - 1)
  t = trim(t)
  if (tolower(t) ~ /^[*]*(none|nothing)([^a-z0-9-]|$)/) { free = 1; return }
  if (names(t)) said = 1; else quote = substr(t, 1, 90)
}
function out(state, detail) {
  gsub(/\t/, " ", detail); printf "%s\t%s\t%s\t%s\t%s", me, gate[i], form[i], state, detail
  if (waits) printf "\t%d\t%s", ((me, at[i]) in heldstage), gates
  printf "\n"
}

END {
  for (i = 1; i <= np; i++) projects[plist[i]] = 1
  for (j in done) { split(j, x, SUBSEP); projects[x[1]] = 1 }
  for (j in open) { split(j, x, SUBSEP); projects[x[1]] = 1 }
  for (i = 1; i <= n; i++) {
    me = proj[i]; g = gate[i]
    if (((me, g) in done) || ((me, g) in printed)) continue
    printed[me, g] = 1
    gates = own = quest = pgates = pown = pquest = strange = quote = ""; said = free = part_ = 0
    split("", met)
    if ((me, g, "run") in mark) { out("running", mark[me, g, "run"]); continue }
    if (form[i] == "full") read_deps(); else read_line()
    if (i in held) { out("held", held[i]); continue }
    # A held stage holds its gates, but for a line that says of itself that it waits on nothing.
    if (((me, at[i]) in heldstage) && !(form[i] == "line" && free)) { out("held", "its stage, " at[i] ", is held"); continue }
    if ((me, g, "ask") in mark) own = add(own, "its plan opens with (the owner's)")
    if ((me, g, "block") in mark) { m0 = split(mark[me, g, "block"], y, ", "); part_ = 0; for (k0 = 1; k0 <= m0; k0++) take(y[k0], 1, 1) }
    w = own; if (quest != "") w = add(w, quest)
    if (gates != "") { out("gate", gates (w == "" ? "" : "; then on the question " w)); continue }
    if (own != "") { out("owner", w); continue }
    if (quest != "") { out("question", quest); continue }
    pw = pgates; if (pown != "") pw = add(pw, pown); if (pquest != "") pw = add(pw, pquest)
    if (strange != "" && said) { out("unclear", "it names " strange ", which is no gate and no open question here"); continue }
    if (!said && !free) {
      if (quote != "") out("unclear", "it waits on something that is no gate or open question: " quote)
      else if (pw != "") out(pgates != "" ? "gate" : pown != "" ? "owner" : "question", pw " (a part of it; its line says nothing of the rest)")
      else out("unclear", "says nothing of what it waits for")
      continue
    }
    note = ((me, g, "plan") in mark) ? "its plan is approved" : ""
    if ((me, g, "quiet") in mark) note = (note == "" ? "" : note "; ") mark[me, g, "quiet"]
    if (pw != "") note = (note == "" ? "" : note "; ") "all but a part of it, which waits on " pw ": split that part off"
    out("ready", note)
  }
}

# Reads a plan (docs/plan.md, or an old version of it from git) and prints its
# red-lane record as tab-separated rows, one per thing, so every script reads the
# record the same way. Empty fields print as "-".
#
#   TRIED   <bullets on the plan's "Tried to break" list>
#   TITEM   <its number, n of Tn> <the bullet's text, wrapped lines joined>
#   COVER   <run n> <the listed attacks its findings and attempts name, "1 4 7" for [T1], [T4, T7]>
#   RUN     <n> <declared attempts> <declared findings> <source> <has attempts list> <fruitless attempts> <findings> <run line>
#   FIND    <run n> <red-slug> <test path@blob> <reproduce command> <the whole bullet, continuation lines joined>
#   DEMOTE  <red-slug> <line>
#   REPIN   <red-slug> <test path@blob> <line>
#   ORPHAN  <findings above the first run line>
#   COST    <run n> <what the run cost, from "Cost: ..." on its run line>
#   VOID    <the "Voided red run:" line>   (a run red-guard or red-import threw away)
#   SKIP    <the runs above it> <the "Red skipped:" line>   (a run a threshold spared, red-skip.sh)
#
# A finding bullet may wrap: indented lines after it belong to it.

function field(s, re, pre,   t) {
  if (!match(s, re)) return "-"
  t = substr(s, RSTART, RLENGTH); sub(pre, "", t); sub("`$", "", t)
  return t == "" ? "-" : t
}
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
# tags S: records, for the current run, each listed attack S names as [T3] or [T3, T7].
function tags(s,   t, n, i, w) {
  while (match(s, /\[ *T[0-9]+( *[,;&] *(and +)?T?[0-9]+)* *\]/)) {
    t = substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, RSTART + RLENGTH)
    gsub(/[^0-9]+/, " ", t); n = split(t, w, " ")
    for (i = 1; i <= n; i++) if (w[i] != "") COV[run, w[i] + 0] = 1
  }
}
function flush(   slug) {
  if (bullet == "") return
  slug = bullet; sub(/^- /, "", slug); sub(/:.*/, "", slug)
  F[run]++; tags(bullet)
  printf "FIND\t%d\t%s\t%s\t%s\t%s\n", run, slug, field(bullet, "Test: `[^`]*`", "^Test: `"), field(bullet, "Reproduce: `[^`]*`", "^Reproduce: `"), bullet
  bullet = ""
}

/^## / { body = 1 }
/^Tried to break/ && !body { tried = 1; next }
tried && /^- / { T++; TI[T] = trim(substr($0, 3)); next }
tried && /^[ \t]+[^ \t]/ { TI[T] = TI[T] " " trim($0); next }  # a wrapped bullet's next line, not the list's end
tried { tried = 0 }

/^## Red[[:space:]]*$/ { inred = 1; next }
/^## / { flush(); inred = 0 }
!inred { next }

bullet != "" && /^[ \t]+[^ \t]/ { bullet = bullet " " trim($0); next }
{ flush() }

/^Red run:/ {
  run++; inatt = 0; line[run] = $0
  N[run] = field($0, "[0-9]+ attempts?", " attempts?$")
  D[run] = field($0, "[0-9]+ findings?", " findings?$")
  S[run] = field($0, "Source: `[^`]*`", "^Source: `")
  if (match($0, /Cost: .*$/)) { c = substr($0, RSTART + 6); sub(/\.$/, "", c); C[run] = c }
  next
}
/^Red skipped:/ { inatt = 0; printf "SKIP\t%d\t%s\n", run, $0; next }
/^Voided red run:/ { inatt = 0; V[++nv] = $0; next }
/^Attempts that found nothing:/ { H[run] = 1; inatt = 1; next }
/^- red-/ { inatt = 0; bullet = trim($0); next }
/^- / && inatt { if ($0 !~ /^- none\.?$/) { A[run]++; tags($0) } next }
/^Demoted red-/ { s = $2; sub(/:$/, "", s); printf "DEMOTE\t%s\t%s\n", s, $0; next }
/^Re-pinned red-/ { s = $2; sub(/:$/, "", s); printf "REPIN\t%s\t%s\t%s\n", s, field($0, "Test: `[^`]*`", "^Test: `"), $0; next }
NF { inatt = 0 }

END {
  flush()
  printf "TRIED\t%d\n", T
  for (i = 1; i <= T; i++) printf "TITEM\t%d\t%s\n", i, TI[i]
  for (r = 1; r <= run; r++) {
    printf "RUN\t%d\t%s\t%s\t%s\t%d\t%d\t%d\t%s\n", r, (N[r] == "" ? "-" : N[r]), (D[r] == "" ? "-" : D[r]), (S[r] == "" ? "-" : S[r]), H[r] + 0, A[r] + 0, F[r] + 0, line[r]
  }
  if (F[0] > 0) printf "ORPHAN\t%d\n", F[0]
  for (r = 1; r <= run; r++) { c = ""; for (i = 1; i <= T; i++) if ((r, i) in COV) c = c (c == "" ? "" : " ") i; if (c != "") printf "COVER\t%d\t%s\n", r, c }
  for (r = 1; r <= run; r++) if (C[r] != "") printf "COST\t%d\t%s\n", r, C[r]
  for (i = 1; i <= nv; i++) printf "VOID\t%s\n", V[i]
}

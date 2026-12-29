#!/bin/sh
# time-report.sh: where the drivers' time went, in about twenty plain lines for the owner. It reads
# every usage.tsv the driver (advance.sh) wrote for this project, the main checkout's and each
# lane's (lane.sh's clones), over a period, and says:
#   - the drivers' total time and tokens, and the change against the period before;
#   - the time by kind of step, largest first, each with its share;
#   - the gates that took longest;
#   - where the drivers stopped for the owner, and how long each stop sat before a driver ran
#     again in that checkout (recorded in stops.tsv beside the logs by drivers as new as this
#     report; older ones never wrote their stops down, and the report says so);
#   - the red lane's runs dated in the period and what they cost, from the "Red run:" lines of
#     the plans and the plans filed as decision sources (each run once; a done entry's "red lane
#     cost" is the same runs' costs), and the driver's own red steps;
#   - the one biggest cost, and one sentence on what would cut it most, picked by fixed rules
#     from the numbers and the config.
#
#   time-report.sh [--days N] [--json | --brief] [project root]
#
# --days N    the period: the last N days (default 7), against the N days before it.
# --json      the same figures as one JSON object, for machines.
# --brief     one paragraph, as advance.sh prints when it stops; nothing at all when no step was
#             recorded in the period.
#
# Where the numbers come from: advance.sh appends one row per model per step to usage.tsv in
# its logs folder, <temp folder>/serial-build-<uid>/<checksum of the project's path>/advance/:
# epoch at the step's end, date, gate, step, model, turns, seconds, then tokens (uncached in,
# cache writes, cache reads, out). A step's turns and seconds repeat on each of its model rows,
# so they are counted once per step. The seconds are the step's wall time, by the driver's clock.
# Rows written by earlier versions hold the session's own reported duration instead, which is
# shorter when the session was resumed by background work, so a period that spans the upgrade is
# not like for like with the one before. A session that printed no result (stopped, killed,
# crashed) has one row with model "-", no turns and no tokens.
# The temp folder is the one TMPDIR names, so the report run under another TMPDIR (a sandboxed
# shell, say) finds no logs and says so.
# A lane's logs are found under its clone's path: <lanes>/<gate> as lane.sh has it (SB_LANES,
# else "lanes.dir" in the config, else the folder beside the repository named after it with
# "-lanes").
# Exit 0, data or none; 1 when this is no serial-build project or an argument is wrong.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
usage() { printf 'time-report: usage: time-report.sh [--days N] [--json | --brief] [project root]\n' >&2; exit 1; }
days=7 mode=text
while [ $# -gt 0 ]; do
  case "$1" in
    --days) [ $# -ge 2 ] || usage; days=$2; shift
            case "$days" in ''|*[!0-9]*|0) usage ;; esac ;;
    --json) mode=json ;;
    --brief) mode=brief ;;
    -*) usage ;;
    *) cd "$1" 2>/dev/null || { printf 'time-report: no folder %s\n' "$1" >&2; exit 1; } ;;
  esac
  shift
done
sb_load_config || { printf 'time-report: not a serial-build project (no .claude/serial-build.json here).%s\n' "$(sb_below_hint)" >&2; exit 1; }
cd "$SB_ROOT" || exit 1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/sb-time.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
TAB=$(printf '\t')

# The checkouts a driver may have run in, "<path><TAB><label>": the project as reached and as it
# physically is (the logs are keyed by the path the driver was started with), then each lane.
{
  printf '%s\tmain\n' "$SB_ROOT"
  printf '%s\tmain\n' "$(pwd -P)"
  if top=$(git rev-parse --show-toplevel 2>/dev/null) && top=$(cd "$top" && pwd -P); then
    prefix=$(git rev-parse --show-prefix 2>/dev/null); prefix=${prefix%/}
    lanes=${SB_LANES:-}
    [ -n "$lanes" ] || lanes=$(sb_get "$SB_CFG" lanes.dir 2>/dev/null) || lanes=
    [ -n "$lanes" ] || lanes="${top%/*}/${top##*/}-lanes"
    case "$lanes" in /*) ;; *) lanes="$top/$lanes" ;; esac
    lanes=$(sb_abs_path "$lanes")
    for d in "$lanes${prefix:+/$prefix}"/*/; do
      [ -d "$d" ] || continue
      d=${d%/}
      printf '%s\tlane %s\n' "$d${prefix:+/$prefix}" "${d##*/}"
    done
  fi
} > "$tmp/roots"

# Each checkout's logs folder, once (two paths of one checkout may share it), as advance.sh
# names it (lib.sh sb_state_dir, without making it).
base="${TMPDIR:-/tmp}"; base="${base%/}/serial-build-$(id -u)"
n=0 nroots=0 nlanes=0 seen='|'
while IFS="$TAB" read -r path label; do
  [ -d "$path" ] || continue
  key=$(printf '%s' "$path" | cksum | awk '{print $1}')
  case "$seen" in *"|$key|"*) continue ;; esac
  seen="$seen$key|"
  logs="$base/$key/advance"
  case "$label" in main) ;; *) nlanes=$((nlanes + 1)) ;; esac
  n=$((n + 1))
  [ -f "$logs/usage.tsv" ] && awk -v id="$n" -v l="$label" 'BEGIN { FS = OFS = "\t" } NF >= 11 { print "U", id, l, $0 }' "$logs/usage.tsv"
  [ -f "$logs/stops.tsv" ] && { printf 'H\t%s\t%s\n' "$n" "$label"; awk -v id="$n" -v l="$label" 'BEGIN { FS = OFS = "\t" } NF >= 4 { print "S", id, l, $0 }' "$logs/stops.tsv"; }
done < "$tmp/roots" > "$tmp/rows"

# The red lane's runs, each once, from every checkout's docs.
cut -f 1 "$tmp/roots" | while IFS= read -r path; do
  [ -d "$path/docs" ] || continue
  find "$path/docs" -type f -name '*.md' -exec grep -h -e '^Red run: ' -e '^Voided red run: ' {} + 2>/dev/null
done | LC_ALL=C sort -u | sed 's/^/R	/' >> "$tmp/rows"

flat=$(printf '%s\n' "$SB_CFG")
touched=0; sb_get "$flat" driver.touched_tests >/dev/null 2>&1 && touched=1
thresholds=0; printf '%s\n' "$flat" | grep -q '^red\.thresholds\.' && thresholds=1

now=$(date +%s)
# The period's first day and today, as local dates, for the red runs' dated lines.
today=$(sb_today)
cutdate=$(date -v-"$days"d +%Y-%m-%d 2>/dev/null || date -d "$days days ago" +%Y-%m-%d 2>/dev/null) || cutdate=
LC_ALL=C awk -F '\t' -v now="$now" -v days="$days" -v mode="$mode" -v nlanes="$nlanes" \
  -v touched="$touched" -v thresholds="$thresholds" -v script="$SB_PLUGIN/scripts/time-report.sh" \
  -v logsdir="$base" -v today="$today" -v cutdate="$cutdate" '
function dur(s) { s += 0; if (s < 3600) return sprintf("%d min", int((s + 30) / 60)); return sprintf("%.1f h", s / 3600) }
function tok(t) { t += 0; if (t >= 1e9) return sprintf("%.1fB", t / 1e9); if (t >= 1e6) return sprintf("%.1fM", t / 1e6); if (t >= 1e3) return sprintf("%.0fk", t / 1e3); return sprintf("%d", t) }
function pct(a, b) { return b > 0 ? int(100 * a / b + 0.5) : 0 }
function esc(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); gsub(/\t/, " ", s); return s }
# civil: the date (UTC) of a day count since 1970-01-01.
function civil(z,   era, doe, yoe, y, doy, mp, d, m) {
  z += 719468; era = int(z / 146097); doe = z - era * 146097
  yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
  y = yoe + era * 400; doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100)); mp = int((5 * doy + 2) / 153)
  d = doy - int((153 * mp + 2) / 5) + 1; m = mp < 10 ? mp + 3 : mp - 9; if (m <= 2) y++
  return sprintf("%04d-%02d-%02d", y, m, d)
}
function label(s) {
  if (s == "build") return "building"
  if (s == "commit") return "committing"
  if (s == "red" || s == "red-commit") return "red lane attacks"
  if (s == "draft") return "drafting plans"
  if (s == "approve") return "approving plans"
  if (s == "accept" || s == "order-accept") return "accepting on proofs"
  if (s == "demo-brief") return "demo briefs"
  if (s == "agent-demo") return "agent demos"
  if (s == "tooling-fix") return "tooling fixes"
  if (s == "hold-review") return "hold reviews"
  if (s == "intake") return "intake"
  if (s == "scope") return "scoping"
  return s
}
function stoplabel(s) {
  if (s == "approve") return "approve a plan"
  if (s == "demo") return "your demo"
  if (s == "stage-demo") return "a stage demo"
  if (s == "ask") return "a question"
  if (s == "unread") return "read a change"
  if (s == "owner-task") return "an owner task"
  if (s == "proof-missing") return "a missing proof"
  if (s == "red-stop") return "red lane stuck"
  if (s == "agent-demo-failed") return "a failed agent demo"
  if (s == "blocked") return "a blocked gate"
  if (s == "-" || s == "") return "other"
  return s
}
# costs TEXT: adds the minutes and tokens a cost text names to cmin and ctok; 1 when it named any.
function costs(c,   v, u, got) {
  got = 0
  while (match(c, /[0-9][0-9.]* *(h|hours?|hrs?|min|minutes?|mins?)([^a-z]|$)/)) {
    v = substr(c, RSTART, RLENGTH); c = substr(c, RSTART + RLENGTH); u = v; sub(/^[0-9.]+ */, "", u)
    v += 0; if (u ~ /^h/) v *= 60; cmin += v; got = 1
  }
  return got
}
function tokens(c,   v, u, got) {
  got = 0
  while (match(c, /[0-9][0-9.]* *[kKmMbB]? *tokens/)) {
    v = substr(c, RSTART, RLENGTH); c = substr(c, RSTART + RLENGTH); u = v; sub(/^[0-9.]+ */, "", u)
    v += 0; if (u ~ /^[kK]/) v *= 1e3; else if (u ~ /^[mM]/) v *= 1e6; else if (u ~ /^[bB]/) v *= 1e9; ctok += v; got = 1
  }
  return got
}
BEGIN { span = days * 86400; from = now - span; pfrom = from - span
  if (cutdate == "") cutdate = civil(int(from / 86400)); if (today == "") today = civil(int(now / 86400)) }
$1 == "H" { recorded = 1; next }
$1 == "U" {
  e = $4 + 0; k = $2 SUBSEP e SUBSEP $6 SUBSEP $7
  if (!(k in sk)) { sk[k] = 1; ns++; S_id[ns] = $2; S_lab[ns] = $3; S_e[ns] = e; S_g[ns] = $6; S_s[ns] = $7; S_sec[ns] = $10 + 0; S_turn[ns] = $9 + 0; at[k] = ns }
  i = at[k]; S_new[i] += $11 + $12 + $14; S_cr[i] += $13; next
}
$1 == "S" { nst++; T_id[nst] = $2; T_e[nst] = $4 + 0; T_g[nst] = $6; T_s[nst] = $7; next }
$1 == "R" {
  line = substr($0, 3); void = line ~ /^Voided/
  d = line; sub(/^(Voided )?[Rr]ed run: */, "", d); d = substr(d, 1, 10)
  if (d < cutdate || d > today) next
  rruns++; if (void) rvoid++
  c = line
  if (void) { sub(/^Voided red run: [0-9-]*,? */, "", c); sub(/ Why: .*/, "", c) }
  else if (match(c, /Cost: .*$/)) c = substr(c, RSTART + 6); else c = ""
  if (costs(c) + tokens(c) > 0) rcost++
  next
}
END {
  # The steps, in the period and the one before.
  for (i = 1; i <= ns; i++) {
    if (S_e[i] > from && S_e[i] <= now) {
      tsec += S_sec[i]; tturn += S_turn[i]; tnew += S_new[i]; tcr += S_cr[i]; tn++
      s = label(S_s[i]); if (!(s in ks)) { kn++; kname[kn] = s } ks[s] += S_sec[i]; kc[s]++
      if (S_s[i] == "build") { builds++; bgate[S_g[i]] = 1 }
      if (S_s[i] == "red" || S_s[i] == "red-commit") { redsec += S_sec[i]; redtok += S_new[i] + S_cr[i]; redn++ }
      g = S_g[i]; if (!(g in gs)) { gn++; gname[gn] = g } gs[g] += S_sec[i]; gc[g]++; if (S_lab[i] != "main") glane[g] = 1
      if (!(S_lab[i] in where)) { where[S_lab[i]] = 1 }
    } else if (S_e[i] > pfrom && S_e[i] <= from) { psec += S_sec[i]; pn++; ptok += S_new[i] + S_cr[i] }
  }
  nbg = 0; for (g in bgate) nbg++
  # The stops: each waited until the next step started in the same checkout. A stop repeated
  # with no step between (the driver started again before the owner acted) is the same stop.
  for (j = 1; j <= nst; j++) {
    nextrun = 0
    for (i = 1; i <= ns; i++) if (S_id[i] == T_id[j]) { st = S_e[i] - S_sec[i]; if (st >= T_e[j] && (nextrun == 0 || st < nextrun)) nextrun = st }
    T_next[j] = nextrun
  }
  for (j = 1; j <= nst; j++) {
    dup = 0
    for (q = 1; q < j; q++) if (T_id[q] == T_id[j] && T_g[q] == T_g[j] && T_s[q] == T_s[j] && T_next[q] == T_next[j] && T_e[q] <= T_e[j]) dup = 1
    if (dup || T_e[j] <= from || T_e[j] > now) continue
    sn++; w = (T_next[j] ? T_next[j] : now) - T_e[j]; if (w < 0) w = 0
    if (!T_next[j]) { sopen++; sopenw += w } else swait += w
    l = stoplabel(T_s[j]); if (!(l in sk2)) { skn++; skname[skn] = l } sk2[l]++; skw[l] += w
    if (w > slong) { slong = w; slongg = T_g[j]; slongl = l }
    stop_g[sn] = T_g[j]; stop_s[sn] = T_s[j]; stop_e[sn] = T_e[j]; stop_w[sn] = w; stop_o[sn] = T_next[j] ? 0 : 1
  }
  # Largest first.
  for (a = 1; a <= kn; a++) for (b = a + 1; b <= kn; b++) if (ks[kname[b]] > ks[kname[a]]) { t = kname[a]; kname[a] = kname[b]; kname[b] = t }
  for (a = 1; a <= gn; a++) for (b = a + 1; b <= gn; b++) if (gs[gname[b]] > gs[gname[a]]) { t = gname[a]; gname[a] = gname[b]; gname[b] = t }
  for (a = 1; a <= skn; a++) for (b = a + 1; b <= skn; b++) if (skw[skname[b]] > skw[skname[a]]) { t = skname[a]; skname[a] = skname[b]; skname[b] = t }
  ttok = tnew + tcr
  # The biggest cost, and what would cut it most, by fixed rules.
  top = kname[1]; topsec = ks[top]; topsh = pct(topsec, tsec)
  waitall = swait + sopenw
  if (recorded && waitall > tsec && waitall > topsec) {
    big = sprintf("waiting for you, %s in all, longer than the drivers worked (%s)", dur(waitall), dur(tsec))
    wl = skname[1]
    if (wl == "approve a plan") cut = "Most of that wait was on plan approvals: a standing order (advance.sh --until <gate>) approves a reviewed plan that raises no question without stopping."
    else if (wl == "your demo") cut = "Most of that wait was on your demos: a gate whose plan says \"Demo by: agent\" ships on its proofs, with no demo of yours."
    else if (wl == "read a change") cut = "Most of that wait was on changes for you to read: reading them and starting the driver with --reviewed sooner cuts it most."
    else cut = sprintf("Most of that wait was on %s (%s): answering those sooner cuts it most.", wl, dur(skw[wl]))
  } else if (tn > 0) {
    big = sprintf("%s, %s (%d%% of driver time over %d step(s))", top, dur(topsec), topsh, kc[top])
    if (top == "building" && !touched) cut = "Set driver.touched_tests in the config so a build runs only the tests of what it touched after each task, and the whole suite once."
    else if (top == "building") cut = sprintf("Builds average %s each and %.1f per gate; smaller gates, with fewer tasks each, cut it most.", dur(ks[top] / kc[top]), (nbg ? builds / nbg : builds))
    else if (top == "red lane attacks" && !thresholds) cut = "Turn on red.thresholds in the config (red-skip.sh): it spares the red runs that could find nothing."
    else if (top == "red lane attacks") cut = sprintf("red.thresholds already spares runs that could find nothing; each fix round brings another run, so the %d red steps come down with fewer findings per gate.", kc[top])
    else if (top == "accepting on proofs") cut = sprintf("Accept sessions average %s each; their proofs are the slow part, so the slowest proof commands cut it most.", dur(ks[top] / kc[top]))
    else if (top == "committing") cut = "Commit sessions run when a build leaves work uncommitted: a build prompt that commits each task as it goes (the default) cuts them; check the build logs for sessions that stopped early."
    else cut = sprintf("%s averages %s a step; its logs, in the temp folder beside usage.tsv, show where that goes.", top, dur(ks[top] / kc[top]))
  }
  if (mode == "json") {
    printf "{\"days\":%d,\"from\":%d,\"to\":%d,\"lanes\":%d,", days, from, now, nlanes
    printf "\"total\":{\"steps\":%d,\"seconds\":%d,\"turns\":%d,\"tokens\":%d,\"tokens_cache_read\":%d},", tn, tsec, tturn, ttok, tcr
    printf "\"previous\":{\"steps\":%d,\"seconds\":%d,\"tokens\":%d},", pn, psec, ptok
    printf "\"by_step\":["; for (a = 1; a <= kn; a++) printf "%s{\"step\":\"%s\",\"seconds\":%d,\"share\":%d,\"steps\":%d}", (a > 1 ? "," : ""), esc(kname[a]), ks[kname[a]], pct(ks[kname[a]], tsec), kc[kname[a]]; printf "],"
    printf "\"by_gate\":["; for (a = 1; a <= gn; a++) printf "%s{\"gate\":\"%s\",\"seconds\":%d,\"steps\":%d,\"lane\":%s}", (a > 1 ? "," : ""), esc(gname[a]), gs[gname[a]], gc[gname[a]], (gname[a] in glane ? "true" : "false"); printf "],"
    printf "\"stops\":{\"recorded\":%s,\"count\":%d,\"waited_seconds\":%d,\"still_waiting\":%d,\"list\":[", (recorded ? "true" : "false"), sn, waitall, sopen
    for (a = 1; a <= sn; a++) printf "%s{\"gate\":\"%s\",\"step\":\"%s\",\"at\":%d,\"waited_seconds\":%d,\"still_waiting\":%s}", (a > 1 ? "," : ""), esc(stop_g[a]), esc(stop_s[a]), stop_e[a], stop_w[a], (stop_o[a] ? "true" : "false")
    printf "]},"
    printf "\"red\":{\"runs\":%d,\"voided\":%d,\"runs_with_cost\":%d,\"cost_minutes\":%d,\"cost_tokens\":%d,\"driver_steps\":%d,\"driver_seconds\":%d,\"driver_tokens\":%d},", rruns, rvoid, rcost, cmin, ctok, redn, redsec, redtok
    printf "\"biggest\":\"%s\",\"cut\":\"%s\"}\n", esc(big), esc(cut)
    exit 0
  }
  if (tn == 0) {
    if (mode == "brief") exit 0
    printf "No driver step was recorded in the last %d day(s) for this project (its checkout%s). The driver (advance.sh) records each step in usage.tsv beside its logs, under %s, where this shell'"'"'s temp folder points; a driver run under another temp folder is not seen here.\n", days, (nlanes ? sprintf(" and %d lane(s)", nlanes) : ""), logsdir
    if (rruns) printf "The red lane has %d run(s) dated in the period in the plans.\n", rruns
    exit 0
  }
  chg = ""
  if (psec > 0) { p = int(100 * (tsec - psec) / psec + (tsec >= psec ? 0.5 : -0.5)); chg = p >= 0 ? sprintf("up %d%%", p) : sprintf("down %d%%", -p) }
  if (mode == "brief") {
    printf "Where the drivers'"'"' time went in the last %d days: %s over %d step(s), %s tokens", days, dur(tsec), tn, tok(ttok)
    if (chg != "") printf ", %s on the %d days before", chg, days; else printf ", with nothing recorded the %d days before", days
    printf ". Most went to %s (%d%%)", top, topsh
    if (kn > 1) printf ", then %s (%d%%)", kname[2], pct(ks[kname[2]], tsec)
    printf "; the longest gate was %s (%s).", gname[1], dur(gs[gname[1]])
    if (recorded && sn) printf " They stopped for you %d time(s) and waited %s in all.", sn, dur(waitall)
    printf " Biggest cost: %s. %s Full report: sh \"%s\".\n", big, cut, script
    exit 0
  }
  printf "Where the drivers'"'"' time went, %s to %s (the last %d days; the main checkout%s):\n", cutdate, today, days, (nlanes ? sprintf(" and %d lane(s)", nlanes) : "")
  printf "  Driver time: %s over %d step(s) and %d turns, %s tokens (%d%% of them re-read from cache).\n", dur(tsec), tn, tturn, tok(ttok), pct(tcr, ttok)
  if (psec > 0) printf "  The %d days before: %s over %d step(s), so %s.\n", days, dur(psec), pn, chg
  else printf "  The %d days before: nothing recorded, so no comparison.\n", days
  printf "By kind of step, largest first:\n"
  for (a = 1; a <= kn && a <= 6; a++) printf "  %-22s %9s %4d%%  %d step(s)\n", kname[a], dur(ks[kname[a]]), pct(ks[kname[a]], tsec), kc[kname[a]]
  if (kn > 6) { o = 0; oc = 0; for (a = 7; a <= kn; a++) { o += ks[kname[a]]; oc += kc[kname[a]] } printf "  %-22s %9s %4d%%  %d step(s)\n", "the rest", dur(o), pct(o, tsec), oc }
  printf "Gates that took longest:\n"
  for (a = 1; a <= gn && a <= 4; a++) printf "  %-22s %9s  %d step(s)%s\n", (gname[a] == "-" ? "(no gate)" : gname[a]), dur(gs[gname[a]]), gc[gname[a]], (gname[a] in glane ? ", in a lane" : "")
  if (gn > 4) printf "  and %d more gate(s)\n", gn - 4
  if (!recorded) printf "Stops for you: not known here. Drivers older than this report did not write their stops down; a driver run now records each one, and how long it sat before the next run.\n"
  else if (!sn) printf "Stops for you: none in the period.\n"
  else {
    printf "Stops for you: %d (", sn
    for (a = 1; a <= skn; a++) printf "%s%s %d", (a > 1 ? ", " : ""), skname[a], sk2[skname[a]]
    printf "); they waited %s in all, each until a driver next ran there (or until now), the longest %s (%s, %s)", dur(waitall), dur(slong), slongg, slongl
    if (sopen) printf "; %d still waiting, %s so far", sopen, dur(sopenw)
    printf ".\n"
  }
  if (rruns || redn) {
    printf "Red lane: %d run(s) dated in the period in the plans", rruns
    if (rvoid) printf " (%d voided)", rvoid
    if (rcost) printf ", costing %s and %s tokens by their own records (%d of %d give a cost)", dur(cmin * 60), tok(ctok), rcost, rruns
    else if (rruns) printf ", none with a recorded cost"
    if (redn) printf "; the driver'"'"'s red steps took %s and %s tokens over %d step(s)", dur(redsec), tok(redtok), redn
    printf ".\n"
  } else printf "Red lane: no runs in the period.\n"
  printf "Biggest cost: %s.\n", big
  printf "What would cut it most: %s\n", cut
}' "$tmp/rows"

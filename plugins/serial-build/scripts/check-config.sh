#!/bin/sh
# Validates a serial-build config and says, in plain words, what each hook will
# do with it. A config the hooks cannot read switches them all off, so this is
# the command to run when a guard seems not to fire.
# Usage: check-config.sh [config file, default: .claude/serial-build.json under the working directory]
# Exit 1 on an error (the hooks would misbehave); warnings alone exit 0.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
file=${1:-$(sb_project_root)/.claude/serial-build.json}
errors=0
err() { printf 'ERROR %s\n' "$1"; errors=$((errors + 1)); }
warn() { printf 'WARN  %s\n' "$1"; }
say() { printf '      %s\n' "$1"; }

[ -f "$file" ] || { err "$file does not exist; every serial-build hook is off for this project (run /serial-build:scope).$(sb_below_hint)"; exit 1; }
if ! cfg=$(sb_flatten < "$file" 2>&1); then
  err "$file is not valid JSON ($cfg); every serial-build hook is off until it parses"
  exit 1
fi

known="version enabled hooks driver owner inbox generated checks red threat_model standing release ledger short_lane score lanes autonomy review intake proofs agents idle roadmap"
for key in $(printf '%s\n' "$cfg" | cut -f 1 | cut -d . -f 1 | sort -u); do
  case " $known " in *" $key "*) ;; *) warn "unknown key \"$key\" is ignored" ;; esac
done

[ "$(sb_get "$cfg" version)" = 1 ] || err "\"version\" must be 1"
if [ "$(sb_get "$cfg" enabled)" = false ]; then
  warn "\"enabled\" is false: every hook is off for this project"
fi
[ "$(sb_get "$cfg" hooks)" = false ] && say "hooks: off, save the red lane's two guards, which act only while the plugin's own red lane runs; the scripts and the driver still read this file"
dn=$(sb_get "$cfg" driver.next) || dn=
[ -n "$dn" ] && say "driver: asks \`$dn\` what is next, in place of next-step.sh, and gives each session only the run line it prints"
# The driver's per-step model, its sessions' MCP servers, and the build's touched-tests command.
for k in $(printf '%s\n' "$cfg" | sed -n 's/^driver\.\([A-Za-z_]*\).*/\1/p' | sort -u); do
  case "$k" in next|models|mcp_config|touched_tests|draft_ahead|autostart) ;; *) warn "\"driver\" has an unknown key \"$k\" (next, models, mcp_config, touched_tests, draft_ahead, autostart), which is ignored" ;; esac
done
if printf '%s\n' "$cfg" | grep -q '^driver\.models'; then
  if sb_get "$cfg" driver.models >/dev/null 2>&1 || printf '%s\n' "$cfg" | grep -q '^driver\.models\.[0-9#]'; then
    err "\"driver.models\" is an object keyed by step name (\"build\": \"claude-opus-5-5\"), with \"default\" for the rest"
  else
    # Read from a here-document, not a pipe, so an error counts in this shell.
    ms=$(printf '%s\n' "$cfg" | awk -F '\t' '$1 ~ /^driver\.models\./ { print substr($1, 15) "\t" $2 }')
    while IFS="$(printf '\t')" read -r st md; do
      [ -n "$st" ] || continue
      case "$st" in *.*) err "driver.models.$st: each step names one model, a string"; continue ;; esac
      case "$md" in
        ''|*[[:space:]]*) err "driver.models.$st names no model, or one with a space in it: \"$md\"" ;;
        *) if [ "$st" = default ]; then say "driver: every step not named under driver.models runs on $md"; else say "driver: the $st step runs on $md"; fi ;;
      esac
    done <<MODELS
$ms
MODELS
  fi
fi
if mc=$(sb_get "$cfg" driver.mcp_config); then
  if [ -z "$mc" ]; then say "driver: its sessions load no MCP server (driver.mcp_config is \"\")"
  else
    case "$mc" in /*) mf=$mc ;; *) mf="$(dirname "$(dirname "$file")")/$mc" ;; esac
    if [ ! -f "$mf" ]; then err "\"driver.mcp_config\" names $mc, which does not exist; the driver's sessions would load every MCP server"
    elif ! mflat=$(sb_flatten < "$mf" 2>/dev/null); then err "\"driver.mcp_config\" names $mc, which is not valid JSON"
    elif ! printf '%s\n' "$mflat" | grep -q '^mcpServers'; then err "\"driver.mcp_config\" names $mc, which has no \"mcpServers\" object (the shape claude --mcp-config takes)"
    else say "driver: its sessions load only the MCP servers in $mc: $(printf '%s\n' "$mflat" | sed -n 's/^mcpServers\.\([^.	]*\)[.	].*/\1/p' | sort -u | tr '\n' ' ' | sed 's/ $//'); not the project's .mcp.json, the plugins' or the claude.ai connectors"
    fi
  fi
fi
# How many plans the driver drafts ahead at once: measured, under a ceiling when one is set.
case "$(sb_get "$cfg" driver.autostart 2>/dev/null)" in
  false) say "driver: not started by itself; the owner starts it with /serial-build:advance (driver.autostart is false)" ;;
  ''|true) say "driver: started unattended, detached, by the session that approves a plan (autostart.sh, once this Mac has room), with the half-hourly /serial-build:check-in scheduled beside it" ;;
  *) err "\"driver.autostart\" is true or false, or leave it out (true)" ;;
esac
if da=$(sb_get "$cfg" driver.draft_ahead); then
  case "$da" in
    0) say "driver: drafts no plan ahead (driver.draft_ahead is 0); a gate is drafted when it is next, or by the red lane's and the handoff's own draft of the next gate" ;;
    auto) say "driver: drafts the plans of the next gates ahead in the background, as many at once as this machine's cores, its load and the fleet (main.safe_to_start) leave room for" ;;
    *[!0-9]*|'') err "\"driver.draft_ahead\" is the most plans drafted ahead at once, a whole number (0 for none), or \"auto\"; it is \"$da\"" ;;
    *) say "driver: drafts the plans of the next gates ahead in the background, at most $da at once, fewer when this machine's cores, its load or the fleet (main.safe_to_start) leave less room" ;;
  esac
fi
if tt=$(sb_get "$cfg" driver.touched_tests); then
  case "$tt" in *[![:space:]]*) say "driver: a build session runs \`$tt\` after each task, and the full suite once when every task is ticked" ;;
    *) err "\"driver.touched_tests\" is empty: the command that runs only the tests of what changed, or remove the key" ;; esac
fi
owner=$(sb_get "$cfg" owner.name) || owner=
[ -n "$owner" ] || err "\"owner.name\" is missing; the skills address the product owner by it"
[ -n "$owner" ] && say "product owner: $owner"

inbox=$(sb_get "$cfg" inbox) || inbox=
if [ -n "$inbox" ]; then
  case "$inbox" in /*|*..*) err "\"inbox\" must be a folder inside the project: $inbox" ;; esac
  say "inbox: $inbox/ is listed at session start, and a session that touched it cannot stop while it holds items"
else
  say "inbox: off"
fi

# Standing approvals: what the owner decided once so no session asks again.
sp=$(sb_get "$cfg" standing.spend_usd) || sp=
if [ -n "$sp" ]; then
  case "$sp" in *[!0-9.]*|.*|*.*.*) err "\"standing.spend_usd\" must be a number of dollars, such as 10" ;;
    *) if [ -z "$(sb_spend_allowance "$sp")" ]; then say "standing spend: \$$sp, which pre-approves no third-party spend, the same as leaving the key out: a session asks the owner before anything billed, and the driver never stops on it"
       else say "standing spend: up to \$$sp per task of third-party spend (services, infrastructure, paid APIs) without asking, and the driver's default budget for it; Claude sessions bill nothing and are never counted"; fi ;; esac
fi
na=$(sb_count "$cfg" standing.approvals)
i=0
while [ "$i" -lt "$na" ]; do
  a=$(sb_get "$cfg" "standing.approvals.$i") || a=
  [ -n "$a" ] || err "\"standing.approvals\" item $i is empty; each is one sentence saying what is approved"
  i=$((i + 1))
done
[ "$na" -gt 0 ] && say "standing approvals: $na, acted on without asking and listed at session start"

# The release tags' prefix: kept to a safe set, and written so the release scripts' copies in the
# project (which run without the plugin, reading it with a one-line pattern) see it.
if tp=$(sb_get "$cfg" release.tag_prefix); then
  case "$tp" in *[!A-Za-z0-9._/-]*) err "\"release.tag_prefix\" may hold only letters, digits, \".\", \"_\", \"/\" and \"-\": $tp" ;; *)
    seen=$(sed -n 's/.*"tag_prefix"[[:space:]]*:[[:space:]]*"\([A-Za-z0-9._/-]*\)".*/\1/p' "$file" | head -n 1)
    if ! grep -q '"tag_prefix"[[:space:]]*:[[:space:]]*"' "$file" || [ "$seen" != "$tp" ]; then
      err "write \"tag_prefix\": \"$tp\" on one line: the release scripts in scripts/serial-build/ read it with a one-line pattern"
    else
      say "release tags: ${tp}v<version>"
    fi ;;
  esac
fi
# The end-of-turn check on idle work (hooks/scripts/idle-stop.sh) and the stages held back.
for k in $(printf '%s\n' "$cfg" | sed -n 's/^idle\.\([A-Za-z_]*\).*/\1/p' | sort -u); do
  case "$k" in stop|check_in|held_stages) ;; *) warn "\"idle\" has an unknown key \"$k\" (stop, check_in, held_stages), which is ignored" ;; esac
done
case "$(sb_get "$cfg" idle.stop 2>/dev/null)" in
  true) ic=$(sb_get "$cfg" idle.check_in 2>/dev/null) || ic=check-in
        say "idle work: a session that runs the check-in (/$ic) may not end a turn unknowingly while nothing is running and a gate is ready: it is shown the list once" ;;
  ''|false) ;;
  *) err "\"idle.stop\" is true or false, or leave it out (false)" ;;
esac
ih=$(printf '%s\n' "$cfg" | awk -F '\t' '$1 ~ /^idle\.held_stages\.[0-9]+$/ { print $2 }')
if sb_get "$cfg" idle.held_stages >/dev/null 2>&1; then err "\"idle.held_stages\" is a list of stage names"; fi
if [ -n "$ih" ]; then
  say "held stages, whose gates are never the next one: $(printf '%s' "$ih" | tr '\n' ',' | sed 's/,/, /g')"
  irf="$(dirname "$(dirname "$file")")/$(sb_roadmap_file)"
  [ ! -f "$irf" ] || printf '%s\n' "$ih" | while IFS= read -r st; do
    grep -qxF -- "## Stage: $st" "$irf" || printf 'WARN  "idle.held_stages" names "%s", which is no stage of the roadmap, so it holds nothing\n' "$st"; done
fi
# The active list (lib.sh sb_active_list): how many gates may be written out at once.
for k in $(printf '%s\n' "$cfg" | sed -n 's/^roadmap\.\([A-Za-z_]*\).*/\1/p' | sort -u); do
  case "$k" in active) ;; *) warn "\"roadmap\" has an unknown key \"$k\" (active), which is ignored" ;; esac
done
if printf '%s\n' "$cfg" | cut -f 1 | grep -q '^roadmap$'; then err "\"roadmap\" is an object, such as {\"active\": 12}"; fi
if printf '%s\n' "$cfg" | cut -f 1 | grep -Eq '^roadmap\.active($|\.)'; then
  ra=$(sb_get "$cfg" roadmap.active 2>/dev/null) || ra=
  case "$ra" in
    ''|*[!0-9]*|0*) err "\"roadmap.active\" is \"$ra\": the most gates written out and not yet shipped at once, a whole number of 1 or more; leave it out for no limit" ;;
    *) say "active list: at most $ra gate(s) written out at once; new work waits as a one-line Later gate, and one is written out only when a place is free" ;;
  esac
fi
# How a release reaches production: the ref production deploys from, the command that moves it,
# and the one that shows production healthy. Read by /serial-build:release and status.sh.
# The ledger's layout is read with a one-line pattern too (gate-items.sh and release-check.sh run
# without the plugin), and it decides where every script reads and writes, so the two must agree.
ly=$(sb_get "$cfg" ledger.layout) || ly=
seenly=$(sed -n 's/.*"layout"[[:space:]]*:[[:space:]]*"\([a-z]*\)".*/\1/p' "$file" | head -n 1)
case "$ly" in
  ''|single|files) ;;
  *) err "\"ledger.layout\" is \"single\" (the default: $(sb_layout_words single)) or \"files\" (one file per gate and per question), not \"$ly\"" ;;
esac
if [ "${ly:-single}" != "${seenly:-single}" ]; then
  err "write \"layout\": \"${ly:-single}\" on one line, and name no other key \"layout\" before it: the scripts read the ledger's layout with a one-line pattern, which finds \"${seenly:-nothing}\" here"
fi
if gb=$(sb_get "$cfg" ledger.gate_bytes); then
  case "$gb" in ''|*[!0-9]*|0*) err "\"ledger.gate_bytes\" is a whole number of bytes above zero, the most a written-out gate or a plan may hold: $gb" ;; esac
fi
if [ "$ly" = files ]; then
  say "ledger: $(sb_layout_words files); a written-out gate or a plan may hold ${gb:-12000} bytes (check-canon.sh)"
fi
rp=$(sb_get "$cfg" release.production) || rp=
if [ -n "$rp" ]; then
  say "release: production deploys from $rp$( (sb_get "$cfg" release.promote >/dev/null && printf ', moved by the promote command') || printf ', with no promote command (production follows it as it moves)')"
elif sb_get "$cfg" release.promote >/dev/null || sb_get "$cfg" release.verify >/dev/null; then
  err "\"release.promote\" or \"release.verify\" is set without \"release.production\", the git ref production deploys from (such as origin/production or origin/main)"
else
  say "release: not set; status.sh cannot tell staging from production, and /serial-build:release only tags"
fi

# The threat model: which actors and setups the checks defend against. No hook
# reads it, but red-brief.sh refuses while it names nothing it can read, and the
# reviewing agents score findings against it.
SB_ROOT=$(sb_project_root)
if printf '%s\n' "$cfg" | cut -f 1 | grep -q '^threat_model\.'; then
  err "\"threat_model\" must be a string, \"<path>\" or \"<path>#<anchor>\", naming the section that says which actors and setups the checks defend against"
elif tm=$(sb_get "$cfg" threat_model) && [ -n "$tm" ]; then
  if why=$(sb_threat_model "$tm"); then
    say "threat model: $tm; the adversarial reviewer, the red-breaker and the red-fixer read it, and every red brief carries it: a finding that needs a setup outside it is listed for intake, unscored, never folded or filed"
  else
    err "$why; red-brief.sh refuses until it names a section it can read"
  fi
else
  say "threat model: none declared (\"threat_model\"); reviewers and red-breakers judge for themselves which setups are contrived"
fi

n=$(sb_count "$cfg" generated)
[ "$n" -eq 0 ] && say "generated files: none; nothing is guarded"
i=0
while [ "$i" -lt "$n" ]; do
  p=$(sb_get "$cfg" "generated.$i.path") || { err "generated[$i] has no \"path\""; p=?; }
  r=$(sb_get "$cfg" "generated.$i.regenerate") || { err "generated[$i] has no \"regenerate\" command to name when it refuses an edit"; r=?; }
  say "generated: an edit to $p is refused, naming: $r"
  i=$((i + 1))
done

for event in on_edit on_stop; do
  n=$(sb_count "$cfg" "checks.$event")
  i=0
  while [ "$i" -lt "$n" ]; do
    rule="checks.$event.$i"
    run=$(sb_get "$cfg" "$rule.run") || { err "checks.$event[$i] has no \"run\" command"; run=?; }
    name=$(sb_get "$cfg" "$rule.name") || name="checks.$event[$i]"
    if sb_get "$cfg" "$rule.paths.#" >/dev/null; then
      paths=$(k=0; m=$(sb_count "$cfg" "$rule.paths"); while [ "$k" -lt "$m" ]; do printf '%s ' "$(sb_get "$cfg" "$rule.paths.$k")"; k=$((k + 1)); done)
      [ -n "$paths" ] || warn "checks.$event[$i] ($name) has an empty \"paths\" list, so it never runs"
    else
      paths="(every file)"
    fi
    if [ "$event" = on_edit ]; then
      say "after each edit to $paths: $name runs \`$run\`; a failure is fed back to the session"
    else
      up=; [ "$(sb_get "$cfg" "$rule.unpushed")" = true ] && up=" or commits not yet pushed"
      say "at stop, when $paths has uncommitted changes$up not yet passed: $name runs \`$run\`; a failure keeps the session working when it made one of the failing changes"
    fi
    i=$((i + 1))
  done
done
[ "$(sb_count "$cfg" checks.on_edit)" -eq 0 ] && [ "$(sb_count "$cfg" checks.on_stop)" -eq 0 ] && warn "no checks configured: nothing lints on edit or tests at stop"

n=$(sb_count "$cfg" red.test_paths)
if [ "$n" -eq 0 ]; then
  warn "\"red.test_paths\" is missing: /serial-build:red refuses to run, and no gate can hand off"
else
  paths=$(k=0; while [ "$k" -lt "$n" ]; do printf '%s ' "$(sb_get "$cfg" "red.test_paths.$k")"; k=$((k + 1)); done)
  say "red lane: the red-breaker agent may write only $paths"
fi
tc=$(sb_get "$cfg" red.test_command) || tc=
if [ -n "$tc" ]; then
  case "$tc" in *"{file}"*) say "red lane: the breaker runs one test file with \`$tc\`" ;;
    *) warn "\"red.test_command\" has no {file}, so the breaker cannot run a single test file with it: $tc" ;; esac
else
  say "red lane: no \"red.test_command\"; the breaker is given the test commands from CLAUDE.md"
fi
cc=$(sb_get "$cfg" red.check_command) || cc=
if [ -n "$cc" ]; then
  case "$cc" in *"{file}"*) say "red lane: each red test is checked with \`$cc\` before it is pinned" ;;
    *) warn "\"red.check_command\" has no {file}, so it would check the whole project for each red test, not the test: $cc" ;; esac
fi

n=$(sb_count "$cfg" red.lanes)
if [ "$n" -gt 0 ]; then
  [ "$n" -gt 3 ] && warn "\"red.lanes\" has $n lanes; past three, parallel breakers mostly re-find each other's bugs and load the machine"
  i=0
  while [ "$i" -lt "$n" ]; do
    ln=$(sb_get "$cfg" "red.lanes.$i.name") || { err "red.lanes[$i] has no \"name\""; ln=?; }
    lf=$(sb_get "$cfg" "red.lanes.$i.focus") || { err "red.lanes[$i] ($ln) has no \"focus\": the slice of the gate it attacks, in words"; lf=?; }
    [ "$i" -eq 0 ] && lf="$lf; also every subprocess and timing attack"
    say "red lane $ln: $lf"
    i=$((i + 1))
  done
else
  say "red lane: one breaker per run (no \"red.lanes\")"
fi
# The red lane's thresholds (red-skip.sh): each spares a run that could find nothing, and is off
# unless it is true here.
for k in $(printf '%s\n' "$cfg" | sed -n 's/^red\.thresholds\.\([A-Za-z_]*\).*/\1/p' | sort -u); do
  case "$k" in
    no_product_change|clean_run_ends|untouched_lanes|class_fix_ends)
      case "$(sb_get "$cfg" "red.thresholds.$k")" in
        true) case "$k" in
            no_product_change) say "red threshold: a gate whose own commits touch no product code (only docs, tests or generated files$( _l=$(sb_count "$cfg" red.lanes); _i=0; _a=$([ "$_l" -gt 0 ] && echo 1); while [ "$_i" -lt "$_l" ]; do sb_get "$cfg" "red.lanes.$_i.paths.#" >/dev/null 2>&1 || _a=; _i=$((_i + 1)); done; [ -z "$_a" ] || echo ", or code outside every red lane's paths")) gets no red run, and no red session: next-step.sh records the skip itself" ;;
            clean_run_ends) say "red threshold: a run that found nothing ends the red lane while no product code changes after it; when some does, only a delta run on what moved" ;;
            class_fix_ends) say "red threshold: once every kind a run found is fixed across the repository, its Elsewhere line saying where, the red loop ends with no delta run" ;;
            untouched_lanes) say "red threshold: a lane of red.lanes, after the first, whose paths the gate does not touch is skipped" ;;
          esac ;;
        false) ;;
        *) err "\"red.thresholds.$k\" is \"$(sb_get "$cfg" "red.thresholds.$k")\": true or false" ;;
      esac ;;
    *) err "\"red.thresholds\" has an unknown key \"$k\" (no_product_change, clean_run_ends, untouched_lanes, class_fix_ends)" ;;
  esac
done
if sb_get "$cfg" red.outside_paths >/dev/null 2>&1 && ! sb_get "$cfg" red.outside_paths.# >/dev/null 2>&1; then
  err "\"red.outside_paths\" must be a list of path patterns"
elif [ "$(sb_count "$cfg" red.outside_paths)" -gt 0 ]; then
  _oi=0 _on=$(sb_count "$cfg" red.outside_paths)
  while [ "$_oi" -lt "$_on" ]; do
    _ov=$(sb_get "$cfg" "red.outside_paths.$_oi" 2>/dev/null) || _ov=
    case "$_ov" in ../*) ;; *) err "\"red.outside_paths\" names \"$_ov\": each is a pattern outside the project folder, relative to it, starting with ../ (such as \"../.railway/**\")" ;; esac
    _oi=$((_oi + 1))
  done
  say "red threshold: files outside the project folder that count as its product code: $(k=0; while [ "$k" -lt "$_on" ]; do printf '%s ' "$(sb_get "$cfg" "red.outside_paths.$k")"; k=$((k + 1)); done)"
fi
if sb_get "$cfg" red.product_generated >/dev/null 2>&1 && ! sb_get "$cfg" red.product_generated.# >/dev/null 2>&1; then
  err "\"red.product_generated\" must be a list of path patterns"
elif [ "$(sb_count "$cfg" red.product_generated)" -gt 0 ]; then
  say "red threshold: generated files that still count as product code: $(k=0; n=$(sb_count "$cfg" red.product_generated); while [ "$k" -lt "$n" ]; do printf '%s ' "$(sb_get "$cfg" "red.product_generated.$k")"; k=$((k + 1)); done)(lock files always do)"
fi
if sb_get "$cfg" red.delta_paths.# >/dev/null 2>&1; then
  n=$(sb_count "$cfg" red.delta_paths)
  if [ "$n" -eq 0 ]; then err "\"red.delta_paths\" is empty: list the shared code whose change a delta run is due for, or leave it out"
  else
    paths=$(k=0; while [ "$k" -lt "$n" ]; do printf '%s ' "$(sb_get "$cfg" "red.delta_paths.$k")"; k=$((k + 1)); done)
    say "red threshold: after a run with findings, a delta run is due only when the fixes touch $paths"
  fi
elif sb_get "$cfg" red.delta_paths >/dev/null 2>&1; then
  err "\"red.delta_paths\" must be a list of path patterns"
fi

# The short lane: which paths a gate may add or change and still skip the demo and all but one
# red run (short-lane.sh decides, from the plan's list of files and then from the diff). Absent,
# every gate takes the full loop.
if printf '%s\n' "$cfg" | grep -q '^short_lane'; then
  na=$(sb_count "$cfg" short_lane.allow) nfl=$(sb_count "$cfg" short_lane.full)
  [ "$na" -gt 0 ] || err "\"short_lane\" has no \"allow\" list, so no gate could take the short lane; list what a short gate may add ({\"class\": \"<what it is>\", \"paths\": [...], \"when\": \"new\"}), or remove the key"
  for part in allow full; do
    i=0 n=$(sb_count "$cfg" "short_lane.$part")
    while [ "$i" -lt "$n" ]; do
      [ "$(sb_count "$cfg" "short_lane.$part.$i.paths")" -gt 0 ] || err "short_lane.$part[$i] has no \"paths\": the patterns of the files it covers"
      if w=$(sb_get "$cfg" "short_lane.$part.$i.when"); then
        case "$w" in new|existing) ;; *) err "short_lane.$part[$i] has \"when\": \"$w\"; it is \"new\" (only a file the gate adds), \"existing\" (only a file already there), or left out (either)" ;; esac
      fi
      for k in $(printf '%s\n' "$cfg" | sed -n "s/^short_lane\\.$part\\.$i\\.\\([a-z_]*\\).*/\\1/p" | sort -u); do
        case "$k" in paths|when|class) ;; *) err "short_lane.$part[$i] has an unknown key \"$k\" (paths, when, class)" ;; esac
      done
      i=$((i + 1))
    done
  done
  if rl=$(sb_get "$cfg" short_lane.red_lane); then
    i=0 n=$(sb_count "$cfg" red.lanes) found=
    while [ "$i" -lt "$n" ]; do [ "$(sb_get "$cfg" "red.lanes.$i.name")" = "$rl" ] && found=1; i=$((i + 1)); done
    [ -n "$found" ] || err "\"short_lane.red_lane\" names \"$rl\", which is no lane under \"red.lanes\""
  fi
  [ "$errors" -gt 0 ] || say "short lane: a gate that only adds or changes what $na \"allow\" entr$([ "$na" -eq 1 ] && printf y || printf ies) cover, and nothing $nfl \"full\" entr$([ "$nfl" -eq 1 ] && printf y || printf ies) cover, gets one red run${rl:+ (the lane $rl)} and no demo (short-lane.sh decides)"
fi

# The score: a command ship-gate.sh runs at every ship, whose number goes into the done entry and
# may only improve. Absent, no ship is scored.
if printf '%s\n' "$cfg" | grep -q '^score'; then
  sc=$(sb_get "$cfg" score.command) || sc=
  case "$sc" in
    *[![:space:]]*) say "score: every ship runs \`$sc\` and records the number it prints in the done entry; a ship that would record a lower one than the last is refused unless the owner's words allow it (ship-gate.sh)" ;;
    *) err "\"score\" has no \"command\": the command, run from the project root at every ship, whose last line of output opens with the score, a number where higher is better; or remove the key" ;;
  esac
  for k in $(printf '%s\n' "$cfg" | sed -n 's/^score\.\([A-Za-z_]*\).*/\1/p' | sort -u); do
    [ "$k" = command ] || err "\"score\" has an unknown key \"$k\" (command)"
  done
fi

# Several gates in flight: "lanes" is an object, and switches it on by being there. Scripts that
# run without the plugin (release-check.sh) find it with a one-line pattern, as lib.sh does, so
# the pattern and the config must agree; "lanes" under "red" is a list, which the pattern passes over.
lanes_seen=; grep -q '"lanes"[[:space:]]*:[[:space:]]*{' "$file" && lanes_seen=1
if printf '%s\n' "$cfg" | grep -q '^lanes\.' && [ -z "$lanes_seen" ]; then
  err "write \"lanes\": { on one line: the scripts find the key with a one-line pattern, which does not see it here, so several gates in flight stay off"
fi
if [ -n "$lanes_seen" ]; then
  if [ "$ly" != files ]; then
    err "\"lanes\" (several gates in flight) needs \"ledger\": {\"layout\": \"files\"}: only there does a ship edit no file two gates share (ledger-migrate.sh moves a project to it)"
  else
    say "lanes: several gates may be in flight at once; a gate starts (its plan approved, its tasks built) only when every gate the first sentence of its \"Depends on:\" names has shipped, and next-step.sh says waits until then"
    for k in $(printf '%s\n' "$cfg" | sed -n 's/^lanes\.\([A-Za-z_]*\).*/\1/p' | sort -u); do
      case "$k" in dir|setup|max|env_drop|load_per_core|ram_gb|runner|fleet) ;; *) err "\"lanes\" has an unknown key \"$k\" (dir, setup, max, env_drop, load_per_core, ram_gb, runner, fleet)" ;; esac
    done
    _lm=$(sb_get "$cfg" lanes.max 2>/dev/null) || _lm=
    case "$_lm" in '') ;; *[!0-9]*|0) err "\"lanes.max\" is \"$_lm\": the most lanes lanes.sh runs at once, a whole number of 1 or more" ;; esac
    for _lk in load_per_core ram_gb; do
      _lv=$(sb_get "$cfg" "lanes.$_lk" 2>/dev/null) || continue
      printf '%s' "$_lv" | grep -Eq '^[0-9]+(\.[0-9]+)?$' && awk -v v="$_lv" 'BEGIN { exit !(v > 0) }' \
        || err "\"lanes.$_lk\" is \"$_lv\": a number above 0"
    done
    _lr=$(sb_get "$cfg" lanes.runner 2>/dev/null) || _lr=
    case "$_lr" in ''|local) ;;
      fleet) say "lanes.runner: fleet: each lane runs on a mac-fleet worker (lane-remote.sh), which clones origin with its own git login and needs Claude Code; lanes start while a worker is online with a free lane and $(sb_get "$cfg" lanes.fleet.ram_gb 2>/dev/null || echo 8) GB free" ;;
      *) err "\"lanes.runner\" is \"$_lr\": local (this Mac, the default) or fleet (mac-fleet's workers)" ;; esac
    for k in $(printf '%s\n' "$cfg" | sed -n 's/^lanes\.fleet\.\([A-Za-z_]*\).*/\1/p' | sort -u); do
      _fv=$(sb_get "$cfg" "lanes.fleet.$k" 2>/dev/null) || _fv=
      case "$k" in
        cpus) case "$_fv" in ''|*[!0-9]*|0) err "\"lanes.fleet.cpus\" is \"$_fv\": the threads a lane takes on a worker, a whole number of 1 or more" ;; esac ;;
        ram_gb) printf '%s' "$_fv" | grep -Eq '^[0-9]+(\.[0-9]+)?$' || err "\"lanes.fleet.ram_gb\" is \"$_fv\": a number of GB" ;;
        docker) case "$_fv" in true|false) ;; *) err "\"lanes.fleet.docker\" is \"$_fv\": true or false" ;; esac ;;
        host) ;;
        secrets) _si=0 _sn=$(sb_count "$cfg" lanes.fleet.secrets 2>/dev/null) || _sn=0
          while [ "$_si" -lt "${_sn:-0}" ]; do
            _sv=$(sb_get "$cfg" "lanes.fleet.secrets.$_si" 2>/dev/null) || _sv=; _si=$((_si + 1))
            case "$_sv" in ''|[0-9]*|*[!A-Za-z0-9_]*) err "\"lanes.fleet.secrets\" names \"$_sv\", which is no name of an environment variable" ;; esac
          done ;;
        *) err "\"lanes.fleet\" has an unknown key \"$k\" (cpus, ram_gb, docker, host, secrets)" ;;
      esac
    done
    _ls=$(sb_get "$cfg" lanes.setup 2>/dev/null) || _ls=
    _i=0 _n=$(sb_count "$cfg" lanes.env_drop 2>/dev/null) || _n=0
    while [ "$_i" -lt "${_n:-0}" ]; do
      _v=$(sb_get "$cfg" "lanes.env_drop.$_i" 2>/dev/null) || _v=; _i=$((_i + 1))
      case "$_v" in ''|[0-9]*|*[!A-Za-z0-9_]*) err "\"lanes.env_drop\" names \"$_v\", which is no name of an environment variable" ;; esac
    done
    [ "${_n:-0}" -eq 0 ] || say "lanes.env_drop: a lane's setup and driver run with $_n variable(s) of the starting shell unset, so a clone does not reach another checkout's database or ports"
    say "lanes.sh starts a lane (lane.sh: the gate in a clone of origin, the driver on that gate alone) for every written-out gate that is ready, at most ${_lm:-3} at once; clones go under $(sb_get "$cfg" lanes.dir 2>/dev/null || echo 'the folder beside the repository named after it with -lanes'); lanes.setup: $([ -n "$_ls" ] && printf 'a new clone is set up with: %s' "$_ls" || echo 'not set, so a new clone gets the files .worktreeinclude names and the folders worktree.symlinkDirectories names')"
  fi
fi

# How many proof commands run-proofs.sh runs at once: "proofs.jobs", "auto" or a whole number.
if printf '%s\n' "$cfg" | grep -q '^proofs'; then
  for k in $(printf '%s\n' "$cfg" | sed -n 's/^proofs\.\([A-Za-z_]*\).*/\1/p' | sort -u); do
    case "$k" in jobs|alone|runner|local|rerun|source|docs_only|head_checks|ci_tests) ;; *) err "\"proofs\" has an unknown key \"$k\" (jobs, alone, runner, local, rerun, source, docs_only, head_checks, ci_tests)" ;; esac
  done
  _prn=$(sb_get "$cfg" proofs.runner 2>/dev/null) || _prn=
  if printf '%s\n' "$cfg" | grep -q '^proofs\.runner' && [ -z "$_prn" ]; then err "\"proofs.runner\" is empty: a command each proof is handed to, such as \"fleet exec -q --\""; fi
  _plo=$(_k=0; _n=$(sb_count "$cfg" proofs.local); while [ "$_k" -lt "$_n" ]; do sb_get "$cfg" "proofs.local.$_k"; _k=$((_k + 1)); done)
  [ -z "$_plo" ] || say "proofs.local: a proof command holding or matching one of these runs on this machine$([ -n "$_prn" ] || echo ', as every proof does without proofs.runner'): $(printf '%s\n' "$_plo" | sed 's/.*/"&"/' | tr '\n' ' ' | sed 's/ $//')"
  [ -z "$_prn" ] || say "proofs.runner: each proof command runs as: $_prn sh -c '<the proof>'$(case "$_prn" in (*fleet*) echo ", on a mac-fleet worker, against this tree as it is" ;; esac)"
  _pso=$(sb_get "$cfg" proofs.source 2>/dev/null) || _pso=
  if printf '%s\n' "$cfg" | grep -q '^proofs\.source'; then
    case "$_pso" in
      local) say "proofs.source: local, so the proofs run on this machine before a gate ships, as without the key" ;;
      ci) say "proofs.source: ci, so no proof runs here before a gate ships: ship-gate.sh pushes the gate's branch, opens or finds its pull request into the default branch, and takes a green CI run on the exact head commit as the proof pass (a failed or cancelled check is a proof failing); a plan proof proofs.local names reads not run. The repository's CI must run on pull requests into the default branch, and gh must be logged in" ;;
      *) err "\"proofs.source\" is \"$_pso\": \"local\" (the proofs run here, the default) or \"ci\" (a green CI run on the pushed head commit is the proof pass)" ;;
    esac
  fi
  _pdo=$(_k=0; _n=$(sb_count "$cfg" proofs.docs_only); while [ "$_k" -lt "$_n" ]; do sb_get "$cfg" "proofs.docs_only.$_k"; _k=$((_k + 1)); done)
  if [ -n "$_pdo" ]; then
    [ "$_pso" = ci ] || warn "\"proofs.docs_only\" is read only under \"proofs.source\": \"ci\", which this config does not set"
    say "proofs.docs_only: a head that changed only files matching $(printf '%s\n' "$_pdo" | sed 's/.*/"&"/' | tr '\n' ' ' | sed 's/ $//') since a commit whose CI run was green (and really ran) takes that run, with no second full run (ci-tested.sh); keep it to files no test or build reads"
  fi
  _phc=$(_k=0; _n=$(sb_count "$cfg" proofs.head_checks); while [ "$_k" -lt "$_n" ]; do sb_get "$cfg" "proofs.head_checks.$_k"; _k=$((_k + 1)); done)
  if [ -n "$_phc" ]; then
    [ -n "$_pdo" ] || warn "\"proofs.head_checks\" is read only with \"proofs.docs_only\", which this config does not set"
    say "proofs.head_checks: on a docs-only head these checks must still pass on the head itself: $(printf '%s\n' "$_phc" | sed 's/.*/"&"/' | tr '\n' ' ' | sed 's/ $//')"
  fi
  # Which CI job and step run which tests, so a red finding's test is not run again at the ship.
  if printf '%s\n' "$cfg" | grep -q '^proofs\.ci_tests'; then
    _pcn=$(sb_count "$cfg" proofs.ci_tests)
    [ "$_pcn" -gt 0 ] || err "\"proofs.ci_tests\" is not a list of {\"paths\", \"workflow\", \"job\", \"step\"} objects"
    [ "$_pso" = ci ] || warn "\"proofs.ci_tests\" is read only under \"proofs.source\": \"ci\", which this config does not set"
    [ -n "$(sb_get "$cfg" red.test_command 2>/dev/null)" ] || warn "\"proofs.ci_tests\" spares only a finding whose command is \"red.test_command\" on its test file, which this config does not set"
    _k=0; while [ "$_k" -lt "$_pcn" ]; do
      [ "$(sb_count "$cfg" "proofs.ci_tests.$_k.paths")" -gt 0 ] || err "proofs.ci_tests[$_k] has no \"paths\": the test files the step runs, as patterns from the project root"
      for _f in workflow job step; do [ -n "$(sb_get "$cfg" "proofs.ci_tests.$_k.$_f" 2>/dev/null)" ] || err "proofs.ci_tests[$_k] has no \"$_f\" (its name as GitHub shows it)"; done
      _k=$((_k + 1)); done
    say "proofs.ci_tests: a red finding whose recorded test one of these $_pcn job(s) ran on the exact head commit, all of it green, is not run again at the ship (red-status.sh); each step must really run every test its paths cover"
  fi
  _prr=$(sb_get "$cfg" proofs.rerun 2>/dev/null) || _prr=
  if printf '%s\n' "$cfg" | grep -q '^proofs\.rerun'; then
    case "$_prr" in
      all) say "proofs.rerun: all, so the handoff re-runs every shipped gate's proof at each ship, as without the key" ;;
      affected) say "proofs.rerun: affected, so the handoff re-runs a shipped gate's proof only when the gate in flight changed what it exercises (the paths its command names, what those files import, its done entry's Covers: lines); a proof that cannot be judged (make check) still runs, once. The rest are left to the project's full scheduled run (a weekly CI run), which must exist" ;;
      *) err "\"proofs.rerun\" is \"$_prr\": \"all\" (every shipped proof at each ship, the default) or \"affected\" (only those the gate's changes reach)" ;;
    esac
  fi
  _pj=$(sb_get "$cfg" proofs.jobs 2>/dev/null) || _pj=
  _pal=$(_k=0; _n=$(sb_count "$cfg" proofs.alone); while [ "$_k" -lt "$_n" ]; do sb_get "$cfg" "proofs.alone.$_k"; _k=$((_k + 1)); done)
  if printf '%s\n' "$cfg" | grep -q '^proofs\.alone' && [ -z "$_pal" ]; then err "\"proofs.alone\" is a list of patterns (a substring or a shell glob of a proof command), such as [\"make plants\", \"docker run*\"]"; fi
  [ -z "$_pal" ] || say "proofs.alone: a proof command holding or matching one of these runs by itself after the others: $(printf '%s\n' "$_pal" | sed 's/.*/"&"/' | tr '\n' ' ' | sed 's/ $//')"
  # A proof that plants violations, beside others, fails them.
  case "$_pj" in ''|1) ;; *)
    _dv=$(sb_done_view 2>/dev/null)
    [ -n "$_dv" ] && [ -f "$_dv" ] && awk '/^Proof:/ { on = 1; next } on && /^    / { print substr($0, 5); next } on && NF { on = 0 }' "$_dv" | awk '{ c = $0; gsub(/\047[^\047]*\047/, "", c); gsub(/"[^"]*"/, "", c) } tolower(c) ~ /plant/ && !seen[$0]++' |
      while IFS= read -r _pc; do
        _cov=; printf '%s\n' "$_pal" | { while IFS= read -r _ap; do [ -n "$_ap" ] || continue; case "$_pc" in *"$_ap"*|$_ap) exit 0 ;; esac; done; exit 1; } && _cov=1
        [ -n "$_cov" ] || say "warning: proofs.jobs runs several proofs at once, and \`$_pc\` looks like one that plants violations into the tree, which fails whatever runs beside it; name it in proofs.alone"
      done ;;
  esac
  [ -n "$_pj" ] || printf '%s\n' "$cfg" | grep -q '^proofs\.jobs' || _pj=-
  case "$_pj" in
    -) ;;
    auto) [ -n "$_prn" ] && say "proofs.jobs: run-proofs.sh (and --plan) hands several proof commands to proofs.runner at once, as many as the fleet has lanes free (else 4), and reports them in the usual order" || say "proofs.jobs: run-proofs.sh (and --plan) runs several distinct proof commands at once, as many as this machine's idle cores and free memory allow when it starts (one per idle core, one per free GiB, at least 1; one at a time when the fleet says safe_to_start is false), and reports them in the usual order. Only for proofs that share no database, stack or tree change" ;;
    ''|*[!0-9]*|0*) err "\"proofs.jobs\" is \"$_pj\": \"auto\" (sized from this machine's idle cores and free memory) or a whole number of 1 or more; leave it out to run proofs one at a time" ;;
    1) say "proofs.jobs: 1, so run-proofs.sh runs one proof command at a time, as without the key" ;;
    *) say "proofs.jobs: run-proofs.sh (and --plan) runs up to $_pj distinct proof commands at once, and reports them in the usual order. Only for proofs that share no database, stack or tree change" ;;
  esac
fi
# How many adversarial passes a plan draft gets at most: "review.passes" (2 when unset).
_rp=$(sb_get "$cfg" review.passes 2>/dev/null) || _rp=
case "$_rp" in
  '') ;;
  *[!0-9]*|0) err "\"review.passes\" is \"$_rp\": the most adversarial review passes a plan draft gets, a whole number of 1 or more" ;;
  *) say "review.passes: a plan draft gets at most $_rp adversarial review pass(es) (2 when unset), and stops sooner on a pass with no major finding" ;;
esac
# How many reviewers run the first pass at once: "review.reviewers" (3 when unset).
_rr=$(sb_get "$cfg" review.reviewers 2>/dev/null) || _rr=
case "$_rr" in
  '') ;;
  *[!0-9]*|0) err "\"review.reviewers\" is \"$_rr\": how many adversarial reviewers run a plan draft's first pass at once, a whole number of 1 or more" ;;
  *) say "review.reviewers: a plan draft's first pass runs as $_rr reviewer(s) at once, each with its share of the attack questions (3 when unset); later passes review only what the fold changed" ;;
esac
for k in $(printf '%s\n' "$cfg" | sed -n 's/^review\.\([A-Za-z_]*\).*/\1/p' | sort -u); do
  case "$k" in passes|reviewers|sized) ;; *) err "\"review\" has an unknown key \"$k\" (passes, reviewers, sized)" ;; esac
done
# Reviews sized to the change: "review.sized" (true, or leave it out).
_rs=$(sb_get "$cfg" review.sized 2>/dev/null) || _rs=
case "$_rs" in
  ''|false) ;;
  true) say "review.sized: a review is sized to the change: under autonomy.hold_review a build's change to its own plan that keeps the plan's structure (the acceptance, Demo by, each task's text, the proof, the attack list, Depends on, Decided, Covers, Lane and every recorded answer) is cleared with no hold review, listed in hold-reviews.tsv (without autonomy.hold_review the owner still reads it)"
       say "review.sized: a saved plan draft goes to the owner with no further review pass while its own roadmap section and the gates it depends on read as they did when it was reviewed and no decision record naming the gate was added or changed since (plan-draft.sh delta); and intake skips its source review when the source is one sentence of the owner's, quoted verbatim" ;;
  *) err "\"review.sized\" is \"$_rs\": true or false" ;;
esac
# How intake records a decision that replaces another: "intake.records", "amend" (unset) or "supersede".
for k in $(printf '%s\n' "$cfg" | sed -n 's/^intake\.\([A-Za-z_]*\).*/\1/p' | sort -u); do
  case "$k" in records) ;; *) err "\"intake\" has an unknown key \"$k\" (records)" ;; esac
done
_ir=$(sb_get "$cfg" intake.records 2>/dev/null) || _ir=
case "$_ir" in
  ''|amend) ;;
  supersede) say "intake.records: supersede: a decision that replaces another is one new record naming what it replaces on a Supersedes: line; older records are never edited" ;;
  *) err "\"intake.records\" is \"$_ir\": \"supersede\" (one new record names what it replaces), or \"amend\"; leave it out for amend" ;;
esac
# What the owner settled for every gate: "autonomy".
if printf '%s\n' "$cfg" | grep -q '^autonomy\.'; then
  for k in $(printf '%s\n' "$cfg" | sed -n 's/^autonomy\.\([A-Za-z_]*\).*/\1/p' | sort -u); do
    case "$k" in plans|demos|hold|hold_review|owner_reasons|floor_changes|hold_new_records) ;; *) err "\"autonomy\" has an unknown key \"$k\" (plans, demos, hold, hold_review, owner_reasons, floor_changes, hold_new_records)" ;; esac
  done
  _ap=$(sb_get "$cfg" autonomy.plans 2>/dev/null) || _ap=
  _ah=$(_i=0 _n=$(sb_count "$cfg" autonomy.hold); while [ "$_i" -lt "$_n" ]; do sb_get "$cfg" "autonomy.hold.$_i"; _i=$((_i + 1)); done | tr '\n' ' ' | sed 's/ $//')
  if [ -z "$_ah" ] && printf '%s\n' "$cfg" | grep -q '^autonomy\.hold[^_]'; then err "\"autonomy.hold\" is a list of path patterns, such as [\"project-spec.toml\", \".claude/rules/**\"]"; fi
  [ -z "$_ah" ] || say "autonomy.hold: a build's or commit's change to a file matching one of these stops the driver until the owner has read it, whatever a standing order or the keys above let through: $_ah"
  _ad=$(sb_get "$cfg" autonomy.demos 2>/dev/null) || _ad=
  _ar=$(sb_get "$cfg" autonomy.hold_review 2>/dev/null) || _ar=
  case "$_ar" in
    '') ;;
    agent) say "autonomy.hold_review: a driver session's change to what only the owner decides is put to the adversarial reviewer, which clears the hold on Approve as is or a committed Fold and approve; it still stops for the owner on spend, an irreversible deletion, a floor or Owner only question, a new noun, adapter, surface or external, or a loosened rule, check or list that limits what the product may do, say or collect (and any that serves autonomy.owner_reasons), and never clears a change to the red lane's record or a recorded answer (but, under autonomy.plans reviewed, a change that only adds Taken: lines taking the plan's own recommendation on a question raised during the build is put to the reviewer, unless the question is Owner only or names an owner reason). Every clearing is listed in the driver's hold-reviews.tsv" ;;
    *) err "\"autonomy.hold_review\" is \"$_ar\": \"agent\", or leave it out (the owner reads a held change and clears it with --reviewed)" ;;
  esac
  _an=$(sb_get "$cfg" autonomy.hold_new_records 2>/dev/null) || _an=
  case "$_an" in
    ''|true) ;;
    false) say "autonomy.hold_new_records: false, so a new decision record a task of the approved plan names (by path or slug) is cleared with no hold review under autonomy.hold_review, listed in hold-reviews.tsv; a new record no task names still holds" ;;
    *) err "\"autonomy.hold_new_records\" is \"$_an\": true or false (true when unset: every new decision record holds)" ;;
  esac
  _af=$(sb_get "$cfg" autonomy.floor_changes 2>/dev/null) || _af=
  case "$_af" in
    '') ;;
    agent) say "autonomy.floor_changes: a change that touches a floor is settled by the agent: an Owner only (floor) question is taken on its recommendation, the hold reviewer clears a scoped exception or a test update that weakens nothing, and the adversarial reviewer's third-round finding on one check code is the agent's choice; the owner still decides a loosened autonomy.owner_reasons rule, spend beyond the approvals, what cannot be undone, and steps only a person can take" ;;
    owner) say "autonomy.floor_changes: owner, as without the key: a change that touches a floor waits for the owner" ;;
    *) err "\"autonomy.floor_changes\" is \"$_af\": \"agent\" (the agent settles floor changes) or \"owner\"; leave it out for owner" ;;
  esac
  # Under floor_changes agent a (floor) mark is taken: say where one stands, to be marked by kind.
  if [ "$_af" = agent ]; then
    _fp=$(sb_plan_file x); if sb_files_layout; then _fp=${_fp%/*}; fi
    _fl=$(cd "${SB_ROOT:-.}" 2>/dev/null && grep -ril 'owner only[[:space:]]*([[:space:]]*floor[[:space:]]*)' "$(sb_open_file)" "$_fp" 2>/dev/null | sort -u | tr '\n' ' ')
    [ -z "$_fl" ] || say "warning: autonomy.floor_changes is agent, and \"Owner only (floor)\" marks stand in: ${_fl% }. Such a question is taken without the owner unless it names an owner reason or a new noun; mark it by kind instead (owner reason, spend, destructive, new noun, person), and keep floor only for a hard rule none of those covers"
  fi
  _on=$(sb_count "$cfg" autonomy.owner_reasons)
  if printf '%s\n' "$cfg" | grep -q '^autonomy\.owner_reasons'; then
    _oi=0 _ok=1
    while [ "$_oi" -lt "$_on" ]; do [ -n "$(sb_get "$cfg" "autonomy.owner_reasons.$_oi" 2>/dev/null)" ] || _ok=; _oi=$((_oi + 1)); done
    if [ "$_on" -eq 0 ] || [ -z "$_ok" ]; then err "\"autonomy.owner_reasons\" is a list of the reasons, in words, that only the owner may loosen a rule for (such as [\"owner privacy\", \"a source's own terms\"])"
    else say "autonomy.owner_reasons: a change that loosens a rule, check or list serving one of these $_on reason(s) goes back to the owner under hold_review, floor or not"; fi
  fi
  case "$_ap" in
    '') ;;
    reviewed) say "autonomy.plans: a plan draft that is saved, so adversarially reviewed, is approved without the owner and without a standing order when every question it raises carries a recommendation and none is marked \"Owner only\"; each is taken and recorded as taken (advance.sh --taken), for the owner to overrule through intake" ;;
    *) err "\"autonomy.plans\" is \"$_ap\": \"reviewed\", or leave it out (the owner approves each plan, or gives a standing order)" ;;
  esac
  case "$_ad" in
    '') ;;
    agent) say "autonomy.demos: every gate whose plan says Demo by: agent is approved and shipped on its proofs once its red record is clear, with no brief listing it and past a build's change to the docs the owner has not read (its done entry lists them); the owner demos a finished stage. A question marked \"Owner only\", a parked question, an (owner) task, the red lane's stop after two fix rounds, spend past the allowance and a change to what an approved plan decides still stop the driver" ;;
    run) say "autonomy.demos: run: the demo-runner agent runs each gate's whole demo in the owner's place (every step of the brief, the break step included), and a passed run accepts the gate, whatever its Demo by line says; a gate in the short lane still ships on its proofs, and a failed agent demo, an (owner) task and a change to what only the owner decides still stop the driver. The owner demos a finished stage" ;;
    *) err "\"autonomy.demos\" is \"$_ad\": \"agent\" or \"run\", or leave it out (the owner demos each gate whose plan does not say Demo by: agent)" ;;
  esac
fi

# The model each of the plugin's agents runs on: "agents", one alias per agent.
for k in $(printf '%s\n' "$cfg" | cut -f 1 | sed -n 's/^agents\.\([^.]*\).*/\1/p' | sort -u); do
  _am=$(sb_get "$cfg" "agents.$k" 2>/dev/null) || _am=
  case "$k" in
    adversarial-reviewer|demo-runner|red-breaker|red-fixer) ;;
    *) err "\"agents\" names \"$k\", which is none of the plugin's agents (adversarial-reviewer, demo-runner, red-breaker, red-fixer)"; continue ;;
  esac
  case "$_am" in
    sonnet|opus|haiku|fable) say "agents.$k: the $k agent runs on $_am, whatever model the session runs on" ;;
    inherit) say "agents.$k: the $k agent runs on the session's own model" ;;
    *) err "\"agents.$k\" is \"$_am\": sonnet, opus, haiku, fable or inherit" ;;
  esac
done

[ "$errors" -eq 0 ] && printf 'OK    %s\n' "$file"
[ "$errors" -eq 0 ]

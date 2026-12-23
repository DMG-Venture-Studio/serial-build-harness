#!/bin/sh
# One check of everything a project needs for the plugin to work in it, each problem with its fix:
# the config (check-config.sh), the plugin switched on for the project, the installed version
# against the one its marketplace publishes, auto-update, the copies of the plugin's scripts the
# project's CI runs, and what the config asks of this machine (the fleet for lanes or proofs).
# A folder above several projects (a monorepo's root) is checked project by project.
# Usage: doctor.sh [project folder, default: the project of the working folder, or every project below it]
# Exit 1 when any check is an ERROR; warnings alone exit 0.
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
start=${1:-$(pwd)}
start=$(cd "$start" 2>/dev/null && pwd) || { echo "doctor: no folder $1" >&2; exit 1; }
errors=0
err() { printf 'ERROR %s\n' "$1"; errors=$((errors + 1)); }
warn() { printf 'WARN  %s\n' "$1"; }
ok() { printf 'OK    %s\n' "$1"; }

# Once, for the machine: the plugin's version and how it is kept current.
have=$(sb_plugin_version "$SB_PLUGIN"); mn=$(sb_marketplace_name); mp=$(sb_marketplace_plugin)
if [ -z "$mn" ]; then
  ok "serial-build ${have:-?} runs from $SB_PLUGIN, outside a plugin cache (a checkout), so no marketplace version applies"
elif [ -n "$mp" ] && pub=$(sb_plugin_version "$mp") && [ -n "$pub" ] && sb_newer "$pub" "$have"; then
  err "serial-build $have is installed, and the $mn marketplace publishes $pub. Fix: claude plugin marketplace update $mn && claude plugin update serial-build@$mn --scope project (from the project folder), then restart the session"
else
  ok "serial-build $have, the version the $mn marketplace's copy on this Mac carries (claude plugin marketplace update $mn fetches a newer one, if any)"
fi

roots=$(sb_find_root "$start") || roots=$(sb_projects "$start")
[ -n "$roots" ] || { err "no project at or below $start (a folder holding .claude/serial-build.json); set one up with /serial-build:scope$(sb_below_hint)"; exit 1; }

printf '%s\n' "$roots" | {
while IFS= read -r root; do
  echo
  echo "== $root"
  out=$(cd "$root" && sh "$SB_PLUGIN/scripts/check-config.sh" "$root/.claude/serial-build.json" 2>&1); rc=$?
  printf '%s\n' "$out" | grep -E '^(ERROR|WARN)' || true
  if [ "$rc" -ne 0 ]; then err "the config has errors (above); every hook may be off. Full report: sh \"$SB_PLUGIN/scripts/check-config.sh\" \"$root/.claude/serial-build.json\""
  else ok "the config parses and passes check-config"; fi
  SB_AT=$root; export SB_AT
  if sb_load_config 2>/dev/null; then
    sb_hooks_on && ok "the plugin's hooks are on" || warn "\"hooks\" is false: the plugin's hooks are off here, by the config's choice"
  fi
  top=$(sb_checkout_top "$root" 2>/dev/null) || top=$root
  # Switched on: a settings file a session here reads names the plugin as enabled.
  cfgd=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
  on= off=
  for s in "$root/.claude/settings.local.json" "$root/.claude/settings.json" "$top/.claude/settings.local.json" "$top/.claude/settings.json" "$cfgd/settings.json"; do
    [ -f "$s" ] || continue
    v=$(sb_flatten < "$s" 2>/dev/null | awk -F '\t' '$1 ~ /^enabledPlugins\.serial-build@/ { print $2; exit }')
    case "$v" in true) on=$s; break ;; false) off=$s; break ;; esac
  done
  if [ -n "$on" ]; then ok "the plugin is switched on for sessions here ($on)"
  elif [ -n "$off" ]; then err "the plugin is switched off in $off, so no hook guards this project. Fix: claude plugin enable serial-build@${mn:-serial-build-harness} from $root"
  else warn "no settings file a session here reads names serial-build in enabledPlugins; a teammate's clone gets no plugin. Fix: add \"enabledPlugins\": {\"serial-build@${mn:-serial-build-harness}\": true} to $top/.claude/settings.json and commit it"; fi
  # Kept current.
  if [ -n "$mn" ]; then
    if sb_autoupdate_on "$root"; then ok "auto-update is on for the $mn marketplace"
    else warn "auto-update is off for the $mn marketplace, so this Mac keeps $have until someone updates by hand. Fix: add \"autoUpdate\": true to the \"$mn\" entry of extraKnownMarketplaces in $top/.claude/settings.json (or toggle it in /plugin)"; fi
  fi
  # The copies CI runs.
  for _s in gate-items release-check; do
    c="$root/scripts/serial-build/$_s.sh"
    [ -f "$c" ] || continue
    if cmp -s "$c" "$SB_PLUGIN/scripts/$_s.sh"; then ok "scripts/serial-build/$_s.sh matches this plugin's"
    else err "scripts/serial-build/$_s.sh differs from this plugin's, so CI reads the ledger the old way. Fix: sh \"$SB_PLUGIN/scripts/$_s.sh\" --install \"$root\", then commit it"; fi
  done
  # What the config asks of this machine.
  if [ -n "${SB_CFG:-}" ]; then
    r=$(sb_get "$SB_CFG" lanes.runner 2>/dev/null) || r=
    p=$(sb_get "$SB_CFG" proofs.runner 2>/dev/null) || p=
    if [ "$r" = fleet ] || [ -n "$p" ]; then
      if command -v "${p%% *}" >/dev/null 2>&1 || { [ "$r" = fleet ] && command -v fleet >/dev/null 2>&1; }; then
        ok "the runner the config names (${r:+lanes: $r}${r:+${p:+, }}${p:+proofs: $p}) is on this Mac's PATH"
      else warn "the config sends ${r:+lanes}${r:+${p:+ and }}${p:+proofs} to ${p:-fleet}, which is not on this Mac's PATH; that work runs here instead"; fi
    fi
  fi
  unset SB_AT SB_CFG
done
[ "$errors" -eq 0 ]
} || errors=$((errors + 1))
echo
[ "$errors" -eq 0 ] && echo "doctor: nothing to fix." || echo "doctor: fix the ERROR lines above; WARN lines are worth a look."
[ "$errors" -eq 0 ]

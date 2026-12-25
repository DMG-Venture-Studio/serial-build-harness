#!/bin/sh
# Keeping a consumer project's plugin current and set up: the session-start line when the
# installed plugin is older than its marketplace's, the driver starting itself again on a newer
# installed copy between steps, the model a project picks for each of the plugin's agents, and
# doctor.sh's one check of a project's setup.
# Usage: sh tests/upkeep.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
echo "== running with: $SHELL_UNDER_TEST"

# A Claude config folder with the plugin installed from a marketplace at 0.1.0, and the
# marketplace's clone carrying 0.2.0: the layout Claude Code keeps under ~/.claude/plugins.
cfgd="$WORK/claude"
inst="$cfgd/plugins/cache/mk/serial-build/0.1.0"
clone="$cfgd/plugins/marketplaces/mk"
mkdir -p "${inst%/*}" "$clone/.claude-plugin" "$clone/plugins"
cp -R "$P" "$inst"
sed 's/"version": *"[^"]*"/"version": "0.1.0"/' "$P/.claude-plugin/plugin.json" > "$inst/.claude-plugin/plugin.json"
cp -R "$P" "$clone/plugins/serial-build"
sed 's/"version": *"[^"]*"/"version": "0.2.0"/' "$P/.claude-plugin/plugin.json" > "$clone/plugins/serial-build/.claude-plugin/plugin.json"
printf '{"name":"mk","plugins":[{"name":"serial-build","source":"./plugins/serial-build"}]}\n' > "$clone/.claude-plugin/marketplace.json"
export CLAUDE_CONFIG_DIR="$cfgd" HOME="$WORK/home"
mkdir -p "$HOME"

proj="$WORK/proj"
mkdir -p "$proj/.claude" "$proj/docs" && (cd "$proj" && git init -q)
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}\n' > "$proj/.claude/serial-build.json"
printf '# Roadmap\n' > "$proj/docs/roadmap.md"
commit "$proj" scope >/dev/null

# ihook SCRIPT JSON: a hook of the installed copy, run for the project.
ihook() {
  printf '%s' "$2" | CLAUDE_PROJECT_DIR="$proj" "$SHELL_UNDER_TEST" "$inst/hooks/scripts/$1" > "$WORK/out" 2> "$WORK/err"
  code=$?; out=$(cat "$WORK/out"); err=$(cat "$WORK/err")
}

echo "-- session start says when the plugin is older than the one published"
ihook session-start.sh '{"session_id":"u1","source":"startup"}'
check "a session on 0.1.0, with 0.2.0 in the marketplace's clone, is told both, and how to update" \
  'printf "%s" "$out" | grep -q "this session runs plugin 0.1.0; 0.2.0 is published, and auto-update is off for the mk marketplace" && printf "%s" "$out" | grep -q "claude plugin update serial-build@mk --scope project"' "$out"
check "(said once)" '[ "$(printf "%s\n" "$out" | grep -c "is published")" -eq 1 ]' "$out"
printf '{"extraKnownMarketplaces":{"mk":{"source":{"source":"github","repo":"o/r"},"autoUpdate":true}}}\n' > "$proj/.claude/settings.json"
ihook session-start.sh '{"session_id":"u2","source":"startup"}'
check "with auto-update on in the project's settings, it says the update comes on its own" \
  'printf "%s" "$out" | grep -q "Auto-update is on, so Claude Code installs it in the background"' "$out"
rm -f "$proj/.claude/settings.json"
printf '{"mk":{"source":{"source":"github","repo":"o/r"},"autoUpdate":true}}\n' > "$cfgd/plugins/known_marketplaces.json"
ihook session-start.sh '{"session_id":"u3","source":"startup"}'
check "and so it does when the /plugin toggle turned it on" 'printf "%s" "$out" | grep -q "Auto-update is on"' "$out"
rm -f "$cfgd/plugins/known_marketplaces.json"
sed 's/"version": *"[^"]*"/"version": "0.1.0"/' "$P/.claude-plugin/plugin.json" > "$clone/plugins/serial-build/.claude-plugin/plugin.json"
ihook session-start.sh '{"session_id":"u4","source":"startup"}'
check "a plugin as new as the marketplace's says nothing of versions" '! printf "%s" "$out" | grep -q "is published"' "$out"
hook "$proj" session-start.sh '{"session_id":"u5","source":"startup"}'
check "nor does a plugin run from a checkout, outside any plugin cache" '! printf "%s" "$out" | grep -q "is published"' "$out"
sed 's/"version": *"[^"]*"/"version": "0.2.0"/' "$P/.claude-plugin/plugin.json" > "$clone/plugins/serial-build/.claude-plugin/plugin.json"
echo "-- session start says restart when the session loaded an older plugin than the one installed"
ij="$cfgd/plugins/installed_plugins.json"
printf '{"version":2,"plugins":{"serial-build@mk":[{"scope":"project","projectPath":"%s","version":"0.2.0"}]}}\n' "$proj" > "$ij"
ihook session-start.sh '{"session_id":"u6","source":"compact"}'
check "a session on 0.1.0 whose project has 0.2.0 installed is told to restart to pick it up" \
  'printf "%s" "$out" | grep -q "restart to pick up serial-build 0.2.0: this session loaded plugin 0.1.0, and 0.2.0 is installed for this project"' "$out"
check "(and not told to update, since 0.2.0 is all the marketplace has)" '! printf "%s" "$out" | grep -q "is published"' "$out"
printf '{"version":2,"plugins":{"serial-build@mk":[{"scope":"project","projectPath":"%s/other","version":"0.2.0"},{"scope":"project","projectPath":"%s","version":"0.1.0"}]}}\n' "$WORK" "$proj" > "$ij"
ihook session-start.sh '{"session_id":"u7","source":"startup"}'
check "another project's newer install says nothing of a restart here" '! printf "%s" "$out" | grep -q "restart to pick up"' "$out"
check "(the update line still comes)" 'printf "%s" "$out" | grep -q "0.2.0 is published"' "$out"
printf '{"version":2,"plugins":{"serial-build@mk":[{"scope":"project","projectPath":"%s/","version":"0.2.0"}]}}\n' "$WORK" > "$ij"
ihook session-start.sh '{"session_id":"u8","source":"startup"}'
check "an install for a folder that holds the project counts for it" 'printf "%s" "$out" | grep -q "restart to pick up serial-build 0.2.0"' "$out"
printf '{"version":2,"plugins":{"serial-build@mk":[{"scope":"user","version":"0.2.0"}]}}\n' > "$ij"
ihook session-start.sh '{"session_id":"u9","source":"startup"}'
check "and so does a user-scope install" 'printf "%s" "$out" | grep -q "restart to pick up serial-build 0.2.0"' "$out"
check "(said once)" '[ "$(printf "%s\n" "$out" | grep -c "restart to pick up")" -eq 1 ]' "$out"
printf '{"version":2,"plugins":{"serial-build@mk":[{"scope":"user","version":"0.2.0"},{"scope":"project","projectPath":"%s","version":"0.1.0"}]}}\n' "$proj" > "$ij"
ihook session-start.sh '{"session_id":"u10","source":"startup"}'
check "the project's own install wins over the user-scope one" '! printf "%s" "$out" | grep -q "restart to pick up"' "$out"
rm -f "$ij"
(
  SB_PLUGIN=$P; . "$S/lib.sh"
  sb_newer 0.10.0 0.9.9 && ! sb_newer 0.9.9 0.10.0 && ! sb_newer 1.2.0 1.2.0 && sb_newer 1.0 0.99.99
) && ok "versions compare by number, part by part" || no "versions compare by number, part by part"

echo "-- the model a project picks for each of the plugin's agents"
script "$proj" agent-model.sh demo-runner
check "with no pick, nothing is printed and the agent's own model stands" '[ "$code" -eq 0 ] && [ -z "$out" ]' "$out"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"agents":{"demo-runner":"sonnet","red-fixer":"inherit"}}\n' > "$proj/.claude/serial-build.json"
script "$proj" agent-model.sh demo-runner
check "a pick is printed for the skill to pass as the Agent call's model" '[ "$out" = sonnet ]' "$out"
script "$proj" agent-model.sh serial-build:red-fixer
check "(the agent may be named with the plugin's prefix)" '[ "$out" = inherit ]' "$out"
script "$proj" check-config.sh
expect "check-config says what each pick does" 0 "agents.demo-runner: the demo-runner agent runs on sonnet"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"agents":{"red-breaker":"gpt-9","planner":"opus"}}\n' > "$proj/.claude/serial-build.json"
script "$proj" agent-model.sh red-breaker
check "a model that is no alias is never passed on" '[ -z "$out" ]' "$out"
script "$proj" check-config.sh
expect "check-config refuses a model that is no alias" 1 '"agents.red-breaker" is "gpt-9"'
check "and an agent the plugin has not got" 'printf "%s" "$out" | grep -q "\"agents\" names \"planner\""' "$out"
for f in demo-brief/SKILL.md red/SKILL.md gate/SKILL.md intake/SKILL.md tooling-fix/SKILL.md; do
  grep -q 'agent-model.sh' "$P/skills/$f" || no "the $f skill passes the project's pick" "no agent-model.sh in it"
done
ok "every skill that launches a plugin agent passes the project's pick"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}\n' > "$proj/.claude/serial-build.json"

echo "-- doctor: one check of a project's setup"
(cd "$proj" && "$SHELL_UNDER_TEST" "$inst/scripts/doctor.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "an installed plugin older than the marketplace's is an error, with its fix" 1 "serial-build 0.1.0 is installed, and the mk marketplace publishes 0.2.0"
check "a project whose settings switch no plugin on is warned, with the line to commit" 'printf "%s" "$out" | grep -q "^WARN  no settings file a session here reads names serial-build in enabledPlugins"' "$out"
check "auto-update off is warned, with where to turn it on" 'printf "%s" "$out" | grep -q "^WARN  auto-update is off for the mk marketplace"' "$out"
printf '{"enabledPlugins":{"serial-build@mk":true},"extraKnownMarketplaces":{"mk":{"source":{"source":"github","repo":"o/r"},"autoUpdate":true}}}\n' > "$proj/.claude/settings.json"
mkdir -p "$proj/scripts/serial-build"; printf 'old\n' > "$proj/scripts/serial-build/gate-items.sh"
sed 's/"version": *"[^"]*"/"version": "0.1.0"/' "$P/.claude-plugin/plugin.json" > "$clone/plugins/serial-build/.claude-plugin/plugin.json"
(cd "$proj" && "$SHELL_UNDER_TEST" "$inst/scripts/doctor.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "a copy of the item emitter CI runs that differs is an error, with its fix" 1 "scripts/serial-build/gate-items.sh differs from this plugin's"
check "the plugin switched on and auto-update on are said as OK" 'printf "%s" "$out" | grep -q "^OK    the plugin is switched on" && printf "%s" "$out" | grep -q "^OK    auto-update is on"' "$out"
cp "$inst/scripts/gate-items.sh" "$proj/scripts/serial-build/gate-items.sh"
(cd "$proj" && "$SHELL_UNDER_TEST" "$inst/scripts/doctor.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "a project set up right has nothing to fix" 0 "doctor: nothing to fix."
printf '{"enabledPlugins":{"serial-build@mk":false}}\n' > "$proj/.claude/settings.local.json"
(cd "$proj" && "$SHELL_UNDER_TEST" "$inst/scripts/doctor.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
expect "the plugin switched off for the project is an error" 1 "the plugin is switched off in $proj/.claude/settings.local.json"
rm -f "$proj/.claude/settings.local.json"
mono="$WORK/mono"; mkdir -p "$mono/a/.claude" "$mono/b/.claude" && (cd "$mono" && git init -q)
printf '{"version":1,"owner":{"name":"Ada"}}\n' > "$mono/a/.claude/serial-build.json"
printf '{"version":2}\n' > "$mono/b/.claude/serial-build.json"
commit "$mono" two >/dev/null
script "$mono" doctor.sh
expect "above several projects, each is checked, and one's config error is reported under its name" 1 "== $mono/b"
check "(the other project's own check still runs)" 'printf "%s" "$out" | grep -q "== $mono/a"' "$out"

echo "-- the driver starts itself again on a newer installed copy, between steps"
own="$WORK/own"; mkdir -p "$own/.claude" "$own/tools" && (cd "$own" && git init -q)
printf '{"version":1,"owner":{"name":"Ada"},"hooks":false,"driver":{"next":"sh tools/next.sh"}}\n' > "$own/.claude/serial-build.json"
cat > "$own/tools/next.sh" <<'NEXT'
[ "${1:-}" = owner-state ] && exit 0
n=$(cat tools/state)
[ "$n" -lt 3 ] || { printf 'gate: -\nstep: none\nwhy: nothing is pending\n'; exit 3; }
printf 'gate: g1\nstep: build\nwhy: step %s\nrun: /own-build g1\n' "$n"; exit 0
NEXT
echo 0 > "$own/tools/state"; commit "$own" scope >/dev/null
cat > "$WORK/fakeclaude" <<'EOF'
#!/bin/sh
echo "session ceiling=${CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS-unset}" >> "$FAKE_LOG"
n=$(cat tools/state); echo $((n + 1)) > tools/state; git add -A && git commit -qm "step $n"
printf '{"type":"result","total_cost_usd":0}\n'
EOF
chmod +x "$WORK/fakeclaude"; export FAKE_LOG="$WORK/fake.log"; : > "$FAKE_LOG"
new="$WORK/new"; cp -R "$P" "$new"
sed 's/"version": *"[^"]*"/"version": "99.0.0"/' "$P/.claude-plugin/plugin.json" > "$new/.claude-plugin/plugin.json"
mine=$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$P/.claude-plugin/plugin.json" | head -n 1)
(cd "$own" && SB_CLAUDE="$WORK/fakeclaude" SB_INSTALLED_PLUGIN="$new" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 5) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "after its first step it finds the newer copy and starts again on it" 'printf "%s" "$out" | grep -q "serial-build 99.0.0 is installed (this run is on $mine); the driver starts again on it, between steps" && printf "%s" "$out" | grep -q "serial-build updated from $mine to 99.0.0 mid-run; the driver goes on, on 99.0.0"' "$out"
check "the work goes on to the end, each step run once, and no second restart" '[ "$code" -eq 0 ] && [ "$(cat "$own/tools/state")" = 3 ] && [ "$(grep -c session "$FAKE_LOG")" -eq 3 ] && [ "$(printf "%s\n" "$out" | grep -c "starts again on it")" -eq 1 ]' "$code $(cat "$own/tools/state") $out"
logs=$(cd "$own" && SB_PLUGIN=$P && . "$S/lib.sh" && SB_AT=$own && sb_load_config && printf '%s/advance' "$(sb_state_dir)")
check "each step's log opens with the version it ran under" 'grep -l "^advance: serial-build $mine, step 1 " "$logs"/*.log >/dev/null && grep -l "^advance: serial-build 99.0.0, step " "$logs"/*.log >/dev/null' "$(head -n 1 "$logs"/*.log 2>/dev/null)"
echo 0 > "$own/tools/state"; commit "$own" again >/dev/null; : > "$FAKE_LOG"
(cd "$own" && SB_CLAUDE="$WORK/fakeclaude" SB_INSTALLED_PLUGIN="$new" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 2) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "each step's session waits for its background agents: the 10-minute ceiling of claude -p is off" '! grep -qv "ceiling=0$" "$FAKE_LOG"' "$(cat "$FAKE_LOG")"
check "the steps left under --max-steps carry over: two in all, across the restart" '[ "$(grep -c session "$FAKE_LOG")" -eq 2 ]' "$(cat "$FAKE_LOG") $out"
echo 0 > "$own/tools/state"; commit "$own" again >/dev/null; : > "$FAKE_LOG"
(cd "$own" && SB_CLAUDE="$WORK/fakeclaude" "$SHELL_UNDER_TEST" "$S/advance.sh" --max-steps 5) > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "a run from a checkout, outside any plugin cache, never restarts" '! printf "%s" "$out" | grep -q "starts again" && [ "$(grep -c session "$FAKE_LOG")" -eq 3 ]' "$out"


echo "-- the red-fixer runs what its fix needs, and leaves whole files to CI when CI runs them"
check "it runs the filed red tests one at a time, the tests nearest its change and the plan's proofs" 'grep -q "every red test filed in the Red section" "$P/agents/red-fixer.md" && grep -q "driver.touched_tests" "$P/agents/red-fixer.md" && grep -q "Proof block" "$P/agents/red-fixer.md"' ""
check "and whole files or the full suite only when proofs do not come from CI" 'grep -q "\"proofs\": {\"source\": \"ci\"}" "$P/agents/red-fixer.md"' ""
finish

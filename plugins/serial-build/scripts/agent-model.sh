#!/bin/sh
# Prints the model the project picks for one of the plugin's agents, under "agents" in
# .claude/serial-build.json (sonnet, opus, haiku, fable or inherit), or nothing when it picks none
# and the agent runs on the model its own file names. A skill passes what this prints as the Agent
# call's model.
# Usage: agent-model.sh adversarial-reviewer|demo-runner|red-breaker|red-fixer
set -u
SB_PLUGIN=$(cd "$(dirname "$0")/.." && pwd)
. "$SB_PLUGIN/scripts/lib.sh"
[ $# -eq 1 ] || { echo "usage: agent-model.sh <agent name>" >&2; exit 1; }
sb_load_config 2>/dev/null || exit 0
sb_agent_model "${1#serial-build:}"

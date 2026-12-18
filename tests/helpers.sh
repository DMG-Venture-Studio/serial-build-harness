# Shared by every test file in this folder: where the plugin is, a scratch folder that goes when
# the file ends, and the helpers each test is written with. A test file sources it first:
#   . "$(dirname "$0")/helpers.sh"
# and ends with the line that prints its counts and sets its exit status:
#   finish
# tests/all.sh runs every tests/*.sh but this file and itself, under sh and under dash.
# The first argument of the test file is the shell its scripts are run with (default sh).
set -u
SHELL_UNDER_TEST=${1:-sh}
REPO=$(cd "$(dirname "$0")/.." && pwd)
P="$REPO/plugins/serial-build"
H="$P/hooks/scripts"
S="$P/scripts"
FIX="$REPO/tests/fixtures"
# An empty mktemp would make WORK this folder, and the cleanup below would delete it: refuse.
WORK=$(mktemp -d "${TMPDIR:-/tmp}/sb-tests.XXXXXX") && [ -n "$WORK" ] && [ -d "$WORK" ] \
  || { echo "tests: no temporary folder could be made under ${TMPDIR:-/tmp}" >&2; exit 1; }
WORK=$(cd "$WORK" && pwd -P) && [ -n "$WORK" ] && [ "$WORK" != / ] || { echo "tests: the temporary folder cannot be entered" >&2; exit 1; }
trap '[ -n "${KEEP:-}" ] || rm -rf "$WORK"' EXIT
export TMPDIR="$WORK/tmp"
mkdir -p "$TMPDIR"
# A cache of the tests' own, so run-proofs.sh's writable-cache check holds in any shell.
export XDG_CACHE_HOME="$WORK/cache"
# One date for the whole run, so a run that crosses midnight sees one day (lib.sh sb_today).
export SB_TODAY="${SB_TODAY:-$(date +%Y-%m-%d)}"
mkdir -p "$XDG_CACHE_HOME"
# Nothing from the caller's shell reaches the scripts: SB_CLAUDE_ARGS would change every
# headless run the driver logs, and SB_PROJECT would name the project for every script.
unset CLAUDE_PROJECT_DIR CLAUDE_PLUGIN_ROOT SB_CLAUDE_ARGS SB_PROJECT SB_FLEET SB_AHEAD_CORES SB_AHEAD_LOAD
# The driver drafts plans ahead in background sessions (draft-ahead.sh). Every test file but
# tests/draft-ahead.sh, which sets it itself, runs with that off, so no background session races
# what a test checks.
export SB_DRAFT_AHEAD=0
export GIT_AUTHOR_NAME=Ada GIT_AUTHOR_EMAIL=ada@example.com GIT_COMMITTER_NAME=Ada GIT_COMMITTER_EMAIL=ada@example.com
pass=0 fail=0

ok() { pass=$((pass + 1)); printf 'ok    %s\n' "$1"; }
no() { fail=$((fail + 1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }

# hook PROJECT SCRIPT JSON: runs a hook; sets code, out, err.
hook() {
  printf '%s' "$3" | CLAUDE_PROJECT_DIR="$1" "$SHELL_UNDER_TEST" "$H/$2" > "$WORK/out" 2> "$WORK/err"
  code=$?
  out=$(cat "$WORK/out"); err=$(cat "$WORK/err")
}
# script DIR NAME ARGS...: runs a plugin script from DIR; sets code, out (stdout+stderr).
script() {
  _d=$1 _s=$2; shift 2
  (cd "$_d" && "$SHELL_UNDER_TEST" "$S/$_s" "$@") > "$WORK/out" 2>&1
  code=$?
  out=$(cat "$WORK/out"); err=
}
# expect DESCRIPTION CODE [substring expected in stdout+stderr]
expect() {
  if [ "$code" -ne "$2" ]; then no "$1" "expected exit $2, got $code; output: $out $err"; return; fi
  if [ -n "${3:-}" ]; then
    case "$out$err" in *"$3"*) ;; *) no "$1" "output lacks \"$3\": $out $err"; return ;; esac
  fi
  ok "$1"
}
silent() {
  if [ "$code" -eq 0 ] && [ -z "$out" ] && [ -z "$err" ]; then ok "$1"; else no "$1" "exit $code; stdout: $out; stderr: $err"; fi
}
check() { if eval "$2"; then ok "$1"; else no "$1" "${3:-}"; fi; }
write_input() { printf '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Write","tool_input":{"file_path":"%s","content":"x"}}' "$1"; }
red_input() { printf '{"session_id":"s1","agent_id":"a1","agent_type":"serial-build:red-breaker","tool_name":"%s","tool_input":{%s}}' "$1" "$2"; }
red_bash() { red_input Bash "\"command\":\"$1\""; }
commit() { (cd "$1" && git add -A && git commit -qm "$2"); }
# cut_clone DIR NAME VAR: cuts a red-breaker agent's clone for the project at DIR, whose snapshot
# is out, the way red-brief.sh does; VAR gets the project's folder inside it.
cut_clone() { _c=$(cd "$1" && "$SHELL_UNDER_TEST" "$S/red-guard.sh" clone "$2") || return 1; eval "$3=\$_c"; }
# to_demo DIR: bring the gate in DIR to the owner's demo the way the workflow does: everything
# committed, the demo brief refreshed and marked, and the demo-runner agent's run recorded as passed.
to_demo() {
  grep -q '^## Demo brief' "$1/docs/plan.md" || printf '\n## Demo brief\n\nWhat to do: run it.\n' >> "$1/docs/plan.md"
  commit "$1" "Demo brief, drafted" >/dev/null 2>&1
  (cd "$1" && sh "$S/next-step.sh" mark-brief) >/dev/null 2>&1; commit "$1" "Demo brief, refreshed" >/dev/null 2>&1
  if ! grep -q '^## Agent demo' "$1/docs/plan.md"; then
    if grep -q '^## Red$' "$1/docs/plan.md"; then
      awk '/^## Red$/ { print "## Agent demo"; print ""; print "Result: passed"; print "" } { print }' "$1/docs/plan.md" > "$1/docs/plan.md.t" && mv "$1/docs/plan.md.t" "$1/docs/plan.md"
    else printf '\n## Agent demo\n\nResult: passed\n' >> "$1/docs/plan.md"; fi
  fi
  (cd "$1" && sh "$S/next-step.sh" mark-agent-demo passed) >/dev/null 2>&1; commit "$1" "Agent demo, passed" >/dev/null 2>&1
}
jget() { LC_ALL=C awk -f "$S/json.awk" < "$1" | LC_ALL=C awk -v k="$2" -f "$S/json-decode.awk" -f "$S/json-get.awk"; }

# finish: the last line of a test file: its counts, and status 1 when any test failed.
finish() {
  echo
  echo "$pass passed, $fail failed ($SHELL_UNDER_TEST)"
  [ "$fail" -eq 0 ]
}

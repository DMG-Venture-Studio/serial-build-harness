#!/bin/sh
# What could be worked on now (status.sh --ready, lib.sh sb_ready_rows, ready.awk): the one state
# each pending gate is in, read from the ledger's own text in both layouts and across a
# repository's projects; that next-step.sh, session start and draft-ahead.sh pass over a one-line
# gate that waits for one that could start; and the end-of-turn check on idle work (idle-stop.sh).
#
# Usage: sh tests/ready.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
echo "== what is ready, running with: $SHELL_UNDER_TEST"

line() { printf '%s\n' "$out" | grep -F "  $1: " | head -n 1; }
said() { case "$(line "$1")" in "  $1: $2"*) return 0 ;; *) return 1 ;; esac; }
# proj DIR LAYOUT CONFIG-TAIL: a project's folder with an empty ledger.
proj() {
  mkdir -p "$1/.claude" "$1/docs"
  printf '{"version":1,"owner":{"name":"Ada"},"ledger":{"layout":"%s"}%s}\n' "$2" "${3:-}" > "$1/.claude/serial-build.json"
  printf '# Done\n' > "$1/docs/done.md"; printf '# Open questions\n' > "$1/docs/open.md"
  [ "$2" = single ] || mkdir -p "$1/docs/roadmap" "$1/docs/done" "$1/docs/open" "$1/docs/plan"
}
question() { if [ -d "$1/docs/open" ]; then printf '# %s\n\n%s\n' "$2" "$3" > "$1/docs/open/$2.md"; else printf '\n## %s\n\n%s\n' "$2" "$3" >> "$1/docs/open.md"; fi; }
shipped() { if [ -d "$1/docs/done" ]; then printf '## %s\n\nDate: 2026-10-01\n' "$2" > "$1/docs/done/$2.md"; else printf '\n## %s\n\nDate: 2026-10-01\n' "$2" >> "$1/docs/done.md"; fi; }

for layout in single files; do
  echo "-- the $layout layout"
  m="$WORK/$layout"; mkdir -p "$m"; (cd "$m" && git init -q)
  proj "$m/kitchen" "$layout" ',"idle":{"held_stages":["next-year"]}'; proj "$m/hall" "$layout"
  shipped "$m/hall" front-door; shipped "$m/kitchen" stove
  question "$m/kitchen" which-oven "Which oven. Recommendation: gas."
  question "$m/kitchen" who-pays "Who pays.

Recommendation: we do.

Owner only (spend): it costs money."
  question "$m/hall" which-lock "Which lock, and nobody has an opinion."
  question "$m/kitchen" which-tap "Which tap. Recommendation: brass.

Taken at approval of stove under the project's setting autonomy.plans, on its recommendation."
  cat > "$m/kitchen/docs/roadmap.md" <<'EOM'
# Roadmap

## Stage: now

Goal: it cooks.

Later: one line each.
- bread: loaves. It waits on `cake` and `stove`, and on a key (the open question `who-pays`).
- cake: a cake (see `front-door`). It waits on the open question `who-pays`.
- soup: soup. It waits on `stove` and on the hall's gate `front-door`; its garnish is chosen later.
- stew: stew, which does not wait for `cake`.
- pie: pie. Depends on stove and the hall's later gate `back-door`.
- roast: a roast, once the open question `which-oven` settles how.
- tea: tea. It waits on nothing.
- jam: jam. It waits on the weather.
- toast: toast. It waits on `stove`. The butter waits on `cake`.
- salad: salad. The dressing waits on `cake`.
- rinse: rinsing. It waits on the open question `which-tap` and on `stove`.
- lamb: lamb. It waits on the hall's open question `which-lock`.
- typo: a typo. It waits on `stove` and `stoove`.
- Paused (See `no-fish`): fish: fish. It waits on nothing.
- trout: trout. It also waits on the paused gate `fish`.

## Stage: next-year

Goal: none yet.

Later:
- freezer: a freezer. It waits on `stove`.
- fuse: a fuse. It waits on nothing, whatever its place in this list.

## Tooling fixes

- fix-thing: not a gate. It waits on nothing.
EOM
  printf '# Roadmap\n\n## Stage: one\n\nGoal: x.\n\nLater:\n- back-door: a door. Depends on front-door.\n' > "$m/hall/docs/roadmap.md"
  commit "$m" scope
  script "$m" status.sh --ready --all
  expect "it answers for every project of the repository" 0
  check "the first line counts them for a person" '[ "$(printf "%s\n" "$out" | head -n 1)" = "0 running, 6 ready, 4 waiting on gates, 2 on the owner, 1 on open questions that carry a recommendation, 3 not saying what they wait for, 2 held" ]' "$out"
  check "a line that waits on a gate and a question names both, the gate deciding" 'said kitchen/bread "waits on cake; then on the question who-pays (the owner'"'"'s)"' "$(line kitchen/bread)"
  check "one that waits on a question marked Owner only waits on the owner, and a record in a note is not read" 'said kitchen/cake "waits on the question who-pays (the owner"' "$(line kitchen/cake)"
  check "one whose dependencies shipped, one of them in another project, is ready" 'said kitchen/soup "ready, one line"' "$(line kitchen/soup)"
  check "one that says only what it does not wait for says nothing" 'said kitchen/stew "says nothing of what it waits for"' "$(line kitchen/stew)"
  check "a dependency pending in another project is named with it" 'said kitchen/pie "waits on hall/back-door"' "$(line kitchen/pie)"
  check "a question with a recommendation is not the owner's" 'said kitchen/roast "waits on the question which-oven (it carries a recommendation)"' "$(line kitchen/roast)"
  check "a question with none is the owner's, in another project too" 'said kitchen/lamb "waits on the question hall/which-lock (the owner"' "$(line kitchen/lamb)"
  check "waits on nothing is ready" 'said kitchen/tea "ready, one line"' "$(line kitchen/tea)"
  check "a wait on what is no gate is quoted, never guessed ready" 'said kitchen/jam "it waits on something that is no gate or open question: the weather"' "$(line kitchen/jam)"
  check "a line of which only a part waits is ready but for that part" 'said kitchen/toast "ready, one line; all but a part of it, which waits on cake"' "$(line kitchen/toast)"
  check "a line that says only what a part waits for does not read as ready" 'said kitchen/salad "waits on cake (a part of it"' "$(line kitchen/salad)"
  check "a question taken on its recommendation holds nothing" 'said kitchen/rinse "ready, one line"' "$(line kitchen/rinse)"
  check "a name that is no gate and no question is said" 'said kitchen/typo "it names stoove, which is no gate"' "$(line kitchen/typo)"
  check "a paused line is held, and what waits on it says so" 'printf "%s" "$out" | grep -q "held, paused by its own line: kitchen/fish" && said kitchen/trout "waits on fish"' "$out"
  check "a held stage holds its gates, but not a line that waits on nothing" 'printf "%s" "$out" | grep -q "held, its stage, next-year, is held: kitchen/freezer" && said kitchen/fuse "ready"' "$out"
  check "a tooling fix is no gate" '! printf "%s" "$out" | grep -q fix-thing' "$out"
  script "$m/hall" status.sh --ready
  check "without --all, the project of the working folder alone" '[ "$(printf "%s\n" "$out" | head -n 1)" = "0 running, 1 ready, 0 waiting on gates, 0 on the owner" ] && said hall/back-door "ready, one line"' "$out"
  # The head of the list is blocked and a ready one stands behind it.
  script "$m/kitchen" next-step.sh
  check "next-step.sh names the first that could start, and what it passed over and why" '[ "$code" = 0 ] && printf "%s\n" "$out" | grep -qx "gate: soup" && printf "%s\n" "$out" | grep "^why: " | grep -q "next one-line gate is soup (passed over: bread (waits on cake; then on the question who-pays (the owner.s)); cake (waits on the question who-pays"' "$out"
  hook "$m/kitchen" session-start.sh '{"session_id":"r1"}'
  expect "session start says the same" 0 "The next one-line gate is soup (passed over: bread (waits on cake"
  # Only waiting ones left: the first is still written out ahead, as before.
  printf '# Roadmap\n\n## Stage: now\n\nGoal: x.\n\nLater:\n- bread: b. It waits on `cake`.\n- cake: c. It waits on `bread`.\n' > "$m/kitchen/docs/roadmap.md"
  script "$m/kitchen" next-step.sh
  check "with none that could start, the first is named as ever" 'printf "%s\n" "$out" | grep -qx "gate: bread"' "$out"
  printf '# Roadmap\n\n## Stage: next-year\n\nGoal: x.\n\nLater:\n- bread: b.\n' > "$m/kitchen/docs/roadmap.md"
  script "$m/kitchen" next-step.sh
  check "with only held ones left there is nothing to run, and it says why" '[ "$code" = 3 ] && printf "%s\n" "$out" | grep -q "no pending gate that is not held"' "$out"
done

echo "-- written-out gates, plans and what is running"
w="$WORK/w"; mkdir -p "$w"; (cd "$w" && git init -q)
proj "$w" files ',"lanes":{},"idle":{"stop":true}'
printf '# Roadmap\n\n## Stage: one\n\nGoal: x.\n\nLater:\n- roof: r.\n- walls: w.\n- floor: f.\n- cellar: c.\n- sign-in: s. It waits on nothing.\n' > "$w/docs/roadmap.md"
full() { printf '# %s\n\nBuilds: x.\n\nDepends on: %s\n\n%s\n\nDecided: `cellar` is named here.\n' "$1" "$2" "${3:-Demo: none.}" > "$w/docs/roadmap/$1.md"; }
full roof '`walls` (and `cellar`). Not `floor`.'; full walls none.; full floor '`base`.'; full cellar 'none.' '**Held for Ada.** Not yet.'
shipped "$w" base; shipped "$w" sign-in-by-email
question "$w" which-tile "Which tile.

Owner only: taste."
commit "$w" scope
script "$w" status.sh --ready
check "the first sentence of Depends on, its notes dropped, says what a written-out gate waits for" 'said roof "waits on walls" && ! line roof | grep -q cellar && said walls "ready, written out" && said floor "ready, written out"' "$out"
check "one whose text says Held is held" 'printf "%s" "$out" | grep -q "held, its text says \"Held for Ada\": cellar"' "$out"
printf '# walls\n\nAsk first: brick or stone?\n\n- [ ] Build.\n\nBlocking open questions: none\n' > "$w/docs/plan/walls.md"
printf '# floor\n\n- [ ] Build.\n\nBlocking open questions: which-tile\n' > "$w/docs/plan/floor.md"
script "$w" status.sh --ready
check "a plan that opens with a question waits on the owner, and so does one its blocking question holds" 'said walls "waits on the question its plan opens with (the owner" && said floor "waits on the question which-tile (the owner"' "$out"
rm "$w/docs/plan/walls.md" "$w/docs/plan/floor.md"

git -C "$w" worktree add -q -b ada/floor-again "$WORK/wt-floor"; git -C "$w" worktree add -q -b ada/sign-in-by-email-fix "$WORK/wt-sign"
script "$w" status.sh --ready
check "a worktree whose branch is named for a gate, changed lately, is a session on it" 'said floor "running, a session is on it in $WORK/wt-floor"' "$out"
check "a branch named for a longer, shipped gate is not work on the shorter one" 'said sign-in "ready"' "$out"
gd=$(git -C "$WORK/wt-floor" rev-parse --absolute-git-dir); touch -t 202601010000 "$gd/logs/HEAD"
script "$w" status.sh --ready
check "one where nothing has changed for long is ready to pick up, and says where it was begun" 'said floor "ready, written out; begun in $WORK/wt-floor, where nothing has changed"' "$out"
echo 'new' > "$WORK/wt-floor/new.txt"
script "$w" status.sh --ready
check "a file changed there, not committed, is work" 'said floor "running"' "$out"
rm "$WORK/wt-floor/new.txt"

echo "-- the end of a turn on idle hands"
cron='"session_crons":[{"id":"c","prompt":"/check-in"}]'
stop() { hook "$w" idle-stop.sh "{\"session_id\":\"$1\",\"stop_hook_active\":${3:-false},$2}"; }
stop i1 "$cron,\"background_tasks\":[]"
expect "a session that runs the check-in is held when nothing runs and a gate is ready" 2 "nothing is running, and work is ready: 0 running, 3 ready"
check "with the list as its reason" 'printf "%s" "$err" | grep -q "  walls: ready" && printf "%s" "$err" | grep -q "  roof: waits on walls"' "$err"
stop i1 "$cron,\"background_tasks\":[]"; silent "once: the same list is not put to it again at the next reply"
stop i2 "$cron,\"background_tasks\":[]" true; silent "never while a stop hook is already continuing the turn"
stop i2 "$cron,\"background_tasks\":[{\"id\":\"a\",\"type\":\"subagent\",\"status\":\"running\"}]"; silent "an agent of its own at work is work running"
stop i2 "$cron,\"agent_id\":\"a1\""; silent "never in a subagent"
stop i2 '"session_crons":[],"background_tasks":[]'; silent "never in a session that does not run the check-in"
SB_GATE=walls; export SB_GATE; stop i2 "$cron"; unset SB_GATE; silent "never in a driver's session, which has its gate"
stop i2 "$cron,\"background_tasks\":[{\"id\":\"a\",\"type\":\"shell\",\"status\":\"running\"}]"
expect "a background shell may be a watcher, so it does not count as work" 2 "nothing is running"
printf '{"type":"user","message":{"content":"<command-name>/check-in</command-name>"}}\n' > "$WORK/t.jsonl"
stop i3 "\"transcript_path\":\"$WORK/t.jsonl\""; expect "the check-in run by hand counts, from the transcript" 2 "work is ready"
echo new > "$WORK/wt-floor/new.txt"; stop i4 "$cron"; silent "a gate being worked on in a worktree is work running"; rm "$WORK/wt-floor/new.txt"
printf '# Roadmap\n\n## Stage: one\n\nGoal: x.\n\nLater:\n- roof: r. It waits on the open question `which-tile`.\n' > "$w/docs/roadmap.md"; rm "$w"/docs/roadmap/*.md
stop i5 "$cron"; silent "with nothing ready there is nothing to say"
hook "$WORK/files/hall" idle-stop.sh "{\"session_id\":\"i6\",$cron}"; silent "off unless the config asks for it"

echo "-- the config"
cat > "$WORK/c.json" <<'EOM'
{"version":1,"owner":{"name":"Ada"},"idle":{"stop":true,"held_stages":["later"],"odd":1}}
EOM
script "$WORK" check-config.sh "$WORK/c.json"
check "check-config.sh says what idle does, and names a key it does not know" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "idle work: a session that runs the check-in" && printf "%s" "$out" | grep -q "held stages.*later" && printf "%s" "$out" | grep -q "unknown key \"odd\""' "$out"
printf '{"version":1,"idle":{"stop":"yes"}}\n' > "$WORK/c.json"; script "$WORK" check-config.sh "$WORK/c.json"; expect "and refuses a value that is neither" 1 "idle.stop"

finish

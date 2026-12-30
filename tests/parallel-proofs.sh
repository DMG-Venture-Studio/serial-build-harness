#!/bin/sh
# Proof commands run several at once (proofs.jobs): run-proofs.sh's scheduling, its report (the
# same lines, order and exit status as a run one at a time), "auto" sizing, and check-config.
# Usage: sh tests/parallel-proofs.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
echo "== running with: $SHELL_UNDER_TEST"

# A fleet that answers nothing, so no real fleet is asked; a test that wants one names its own.
mkdir -p "$WORK/bin"
printf '#!/bin/sh\nexit 1\n' > "$WORK/bin/no-fleet"; chmod +x "$WORK/bin/no-fleet"
export SB_FLEET="$WORK/bin/no-fleet"
# A loaded test machine can be slow to start even a fake fleet: give it longer than a real run does.
export SB_FLEET_WAIT=60

# Each slot.sh NAME marks itself running in $SLOTS (outside the project, so the tree is not
# changed), logs how many were running when it started and at its peak, waits until $PEERS are
# running at once (at most 20 seconds: overlap is proved by the markers, not by timing luck), and
# leaves.
export SLOTS="$WORK/slots" SLOT_LOG="$WORK/slot.log" PEERS=1
# cfg DIR [JOBS]: the project's config, with "proofs": {"jobs": JOBS} when JOBS is given (as JSON).
cfg() {
  _pj=; [ -z "${2:-}" ] || _pj=",\"proofs\":{\"jobs\":$2}"
  printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}%s}\n' "$_pj" > "$1/.claude/serial-build.json"
}
project() {
  rm -rf "$1"; mkdir -p "$1/.claude" "$1/docs" "$1/src" "$1/tests"
  (cd "$1" && git init -q)
  cfg "$1" "${2:-}"
  echo 'x = 1' > "$1/src/app.py"
  cat > "$1/tests/slot.sh" <<'EOF'
mkdir -p "$SLOTS"; : > "$SLOTS/$1"
echo "$1 start $(ls "$SLOTS" | wc -l | tr -d ' ')" >> "$SLOT_LOG"
i=0; while [ "$(ls "$SLOTS" | wc -l)" -lt "$PEERS" ] && [ "$i" -lt 20 ]; do sleep 1; i=$((i + 1)); done
echo "$1 peak $(ls "$SLOTS" | wc -l | tr -d ' ')" >> "$SLOT_LOG"
sleep 1
rm -f "$SLOTS/$1"
echo "$1 end" >> "$SLOT_LOG"
EOF
}
# done_slots DIR N: a done record of N commands, two gates' worth, each a slot.
done_slots() {
  { printf '# Done\n\n## one-gate\n\nDate: 2026-12-01\n\nProof:\n\n'
    k=1; while [ "$k" -le "$2" ]; do
      [ "$k" -eq $(( ($2 + 1) / 2 + 1 )) ] && printf '\nAccepted: "ok"\n\n## two-gate\n\nDate: 2026-12-02\n\nProof:\n\n'
      printf '    sh tests/slot.sh s%s\n' "$k"; k=$((k + 1)); done
    printf '\nAccepted: "ok"\n'; } > "$1/docs/done.md"
  commit "$1" "done"
}
peak() { awk '$2 == "start" || $2 == "peak" { if ($3 > m) m = $3 } END { print m + 0 }' "$SLOT_LOG"; }
reset_slots() { rm -rf "$SLOTS"; : > "$SLOT_LOG"; }

echo "-- no proofs.jobs: one at a time, as before"
p="$WORK/serial"; project "$p"; done_slots "$p" 4; reset_slots
script "$p" run-proofs.sh
expect "the run passes" 0 "pass: two-gate: sh tests/slot.sh s4"
check "never two at once: each command ends before the next starts, in the done order" '[ "$(peak)" = 1 ] && [ "$(awk "\$2 != \"peak\" { printf \"%s \", \$1 \$2 }" "$SLOT_LOG")" = "s1start s1end s2start s2end s3start s3end s4start s4end " ]' "$(cat "$SLOT_LOG")"
check "and the run says nothing of jobs" '! printf "%s" "$out" | grep -q "proofs.jobs"' "$out"

echo "-- proofs.jobs N: at most N at once"
p="$WORK/two"; project "$p" 2; done_slots "$p" 4; reset_slots; PEERS=2
script "$p" run-proofs.sh
expect "with jobs 2 the run passes and says how many run at once" 0 "proofs.jobs is 2: up to 2 proof commands at once"
# The last command may start just after its would-be partner has left, and run alone: what is
# certain is two at once at some point, and never three.
check "two ran at the same time (each saw the other running), and never three" '[ "$(peak)" = 2 ] && [ "$(grep -c " peak 2$" "$SLOT_LOG")" -ge 2 ]' "$(cat "$SLOT_LOG")"
p="$WORK/three"; project "$p" 3; done_slots "$p" 6; reset_slots; PEERS=3
script "$p" run-proofs.sh
check "with jobs 3 and six commands, three ran together and never four" '[ "$code" = 0 ] && [ "$(peak)" = 3 ]' "$out$(cat "$SLOT_LOG")"
p="$WORK/many"; project "$p" 8; done_slots "$p" 2; reset_slots; PEERS=2
script "$p" run-proofs.sh
expect "more jobs than commands: no more workers than commands" 0 "up to 2 proof commands at once"
PEERS=1

echo "-- proofs.alone: a matching command runs by itself, after the batch"
p="$WORK/alone"; project "$p"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"proofs":{"jobs":3,"alone":["s2","*slot.sh s4"]}}\n' > "$p/.claude/serial-build.json"
done_slots "$p" 4; reset_slots; PEERS=2
script "$p" run-proofs.sh
# (One of s1 and s3 seeing both is proof enough: on a loaded machine the other may look once it has left.)
check "the two that match (a substring, a glob) ran by themselves, after the others ran together" '[ "$code" = 0 ] && grep -qx "s2 start 1" "$SLOT_LOG" && grep -qx "s4 start 1" "$SLOT_LOG" && grep -q "^s[13] peak 2\$" "$SLOT_LOG" && [ "$(awk "\$2 == \"start\" { printf \"%s \", \$1 }" "$SLOT_LOG" | cut -d " " -f 3-4)" = "s2 s4" ]' "$(cat "$SLOT_LOG")"
check "and the report keeps the done order" '[ "$(printf "%s\n" "$out" | grep "^pass: " | sed "s/.*slot.sh //" | tr "\n" " ")" = "s1 s2 s3 s4 " ]' "$out"
PEERS=1
p="$WORK/plant"; project "$p" 2
printf '# Done\n\n## planted\n\nDate: 2026-12-01\n\nProof:\n\n    sh tests/slot.sh plants-a\n    sh tests/slot.sh s1\n\nAccepted: "ok"\n' > "$p/docs/done.md"; commit "$p" done; reset_slots
script "$p" run-proofs.sh
check "a command holding \"plant\" that proofs.alone does not cover is warned about" 'printf "%s" "$out" | grep -q "looks like a proof that plants violations, and runs beside others; name it in proofs.alone"' "$out"
script "$p" check-config.sh
check "and so does the config check" 'printf "%s" "$out" | grep -q "looks like one that plants violations into the tree"' "$out"
q="$WORK/quoted"; project "$q" 2
printf '# Done\n\n## read-ci\n\nDate: 2026-12-01\n\nProof:\n\n    echo "CI plants run: 4" | grep -E '"'"'CI plants run: [0-9]+'"'"'\n    sh tests/slot.sh s1\n\nAccepted: "ok"\n' > "$q/docs/done.md"; commit "$q" done; reset_slots
script "$q" run-proofs.sh
check "\"plant\" inside quotes (a grep for a CI line) plants nothing, and is not warned about" '[ "$code" = 0 ] && ! printf "%s" "$out" | grep -q "plants violations"' "$out"
script "$q" check-config.sh
check "nor by the config check" '! printf "%s" "$out" | grep -q "plants violations into the tree"' "$out"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"proofs":{"jobs":2,"alone":["plants"]}}\n' > "$p/.claude/serial-build.json"; commit "$p" alone
script "$p" check-config.sh
check "once a pattern covers it, no warning, and the check names the patterns" '! printf "%s" "$out" | grep -q "plants violations into the tree" && printf "%s" "$out" | grep -q "proofs.alone: a proof command holding or matching one of these runs by itself after the others: \"plants\""' "$out"

echo "-- the report: same lines, same order, same exit status, with a failing command"
p="$WORK/order"; project "$p"
cat > "$p/docs/done.md" <<'EOF'
# Done

## slow-gate

Date: 2026-12-01

Proof:

    sleep 2; echo slow
    echo it broke; echo second line; exit 1

Accepted: "ok"

## look-gate

Date: 2026-12-01

Manual: open it and look.

Accepted: "ok"

## twice-gate

Date: 2026-12-02

Proof:

    echo it broke; echo second line; exit 1
    true
    sleep 2; echo slow

Accepted: "ok"

## bare-gate

Date: 2026-12-02

Accepted: "ok"
EOF
commit "$p" "done"
script "$p" run-proofs.sh; serial_code=$code; serial_out=$out
cfg "$p" 4; commit "$p" "jobs 4"
script "$p" run-proofs.sh; par_code=$code; par_out=$(printf '%s\n' "$out" | sed '1{/^run-proofs: proofs.jobs is 4: up to /d;}')
check "both runs fail with exit 1, the failing gates named for --regress" '[ "$serial_code" = 1 ] && [ "$par_code" = 1 ] && printf "%s" "$par_out" | grep -q "ship-gate.sh --regress slow-gate" && printf "%s" "$par_out" | grep -q "ship-gate.sh --regress twice-gate"' "serial $serial_code, parallel $par_code: $par_out"
check "and the report of several at once is the one-at-a-time report, line for line, after its first line" '[ "$serial_out" = "$par_out" ]' "$(printf '%s\n' "$serial_out" > "$WORK/a"; printf '%s\n' "$par_out" > "$WORK/b"; diff "$WORK/a" "$WORK/b")"
check "(which lists each command in the done order, its output's tail under the failure, the repeats as run once)" 'printf "%s\n" "$par_out" | head -n 9 | tr "\n" "|" | grep -qx "pass: slow-gate: sleep 2; echo slow|FAIL: slow-gate: echo it broke; echo second line; exit 1|    it broke|    second line|manual, not re-run: look-gate|FAIL: twice-gate: echo it broke; echo second line; exit 1 (ran once for slow-gate, not run again; its output is above)|pass: twice-gate: true|pass: twice-gate: sleep 2; echo slow (ran once for slow-gate, not run again)|no proof to re-run: bare-gate|"' "$par_out"
check "the proof marker is released when the run ends" '! ls "$p"/.git/serial-build/proofs-* >/dev/null 2>&1' "$(ls "$p/.git/serial-build" 2>/dev/null)"

echo "-- what a proof left in the tree, when several run at once"
p="$WORK/plant"; project "$p" 2; PEERS=2; reset_slots
cat > "$p/docs/done.md" <<'EOF'
# Done

## plant-gate

Date: 2026-12-01

Proof:

    cp src/app.py "$TMPDIR/app.keep"; echo PLANTED >> src/app.py; sh tests/slot.sh a; cp "$TMPDIR/app.keep" src/app.py

Accepted: "ok"

## beside-gate

Date: 2026-12-01

Proof:

    sh tests/slot.sh b

Accepted: "ok"
EOF
commit "$p" "done"
script "$p" run-proofs.sh
check "a change planted and undone while another command ran is pinned on neither" '[ "$code" = 0 ] && ! printf "%s" "$out" | grep -q "left the tree changed" && [ "$(peak)" = 2 ] && [ -z "$(git -C "$p" status --porcelain)" ]' "$out$(cat "$SLOT_LOG")"
printf '\n## leaky-gate\n\nDate: 2026-12-02\n\nProof:\n\n    echo y >> src/app.py\n\nAccepted: "ok"\n' >> "$p/docs/done.md"; commit "$p" "a leaky proof"; PEERS=1
script "$p" run-proofs.sh
check "a change still there when the run ends is named under the command that made it" '[ "$code" = 0 ] && printf "%s\n" "$out" | grep -A1 -x "pass: leaky-gate: echo y >> src/app.py" | grep -q "warning: it left the tree changed: src/app.py" && printf "%s" "$out" | grep -q "a proof left changes in the tree (.*leaky-gate"' "$out"
git -C "$p" checkout -q -- src/app.py

echo "-- auto"
p="$WORK/auto"; project "$p" '"auto"'; done_slots "$p" 3; reset_slots
script "$p" run-proofs.sh
check "auto sizes the run from this machine, says how, and runs at least one at a time" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "^run-proofs: proofs.jobs is auto ([0-9][0-9]* cores, load [^,]*.*): \(up to [1-9][0-9]* proof commands at once\|one proof command at a time\)" && [ "$(peak)" -ge 1 ] && [ "$(grep -c "^pass: " "$WORK/out")" = 3 ]' "$out"
printf '#!/bin/sh\necho "{\\"main\\": {\\"safe_to_start\\": false}, \\"state\\": \\"ready\\"}"\n' > "$WORK/bin/busy-fleet"; chmod +x "$WORK/bin/busy-fleet"
SB_FLEET="$WORK/bin/busy-fleet" script "$p" run-proofs.sh
check "when the fleet says safe_to_start is false, one at a time" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "the fleet says safe_to_start is false): one proof command at a time"' "$out"
printf '#!/bin/sh\necho "{\\"main\\": {\\"safe_to_start\\": true}}"\n' > "$WORK/bin/ok-fleet"; chmod +x "$WORK/bin/ok-fleet"
SB_FLEET="$WORK/bin/ok-fleet" script "$p" run-proofs.sh
check "a fleet that says it is safe, or a fleet with no such field, changes nothing" '[ "$code" = 0 ] && ! printf "%s" "$out" | grep -q "safe_to_start"' "$out"
printf '#!/bin/sh\nsleep 30\n' > "$WORK/bin/stuck-fleet"; chmod +x "$WORK/bin/stuck-fleet"
t0=$(date +%s)
SB_FLEET="$WORK/bin/stuck-fleet" SB_FLEET_WAIT=10 script "$p" run-proofs.sh
t1=$(date +%s)
check "a fleet that does not answer is given up after 10 seconds, and the proofs run" '[ "$code" = 0 ] && [ $((t1 - t0)) -lt 25 ] && [ "$(grep -c "^pass: " "$WORK/out")" = 3 ]' "$((t1 - t0))s: $out"
SB_FLEET="$WORK/nowhere/fleet" script "$p" run-proofs.sh
check "no fleet installed: the proofs run" '[ "$code" = 0 ] && [ "$(grep -c "^pass: " "$WORK/out")" = 3 ]' "$out"
cfg "$p" '"fast"'; commit "$p" "a bad value"
script "$p" run-proofs.sh
check "a value it cannot read runs one at a time and says so" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "proofs.jobs is \"fast\", not \"auto\" or a whole number of 1 or more (check-config.sh): one proof command at a time"' "$out"

echo "-- --plan runs the gate in flight's proofs alongside the shipped gates'"
p="$WORK/plan"; project "$p" 2; done_slots "$p" 1; reset_slots; PEERS=2
printf '# Roadmap\n\n## Stage: one\n\nGoal: a gate.\n\n### thin-gate\n\nBuilds: a greeting.\n' > "$p/docs/roadmap.md"
printf '# thin-gate\n\nAcceptance: Ada runs it.\n\nDemo by: agent (a command)\n\n- [x] Print it.\n\nProof (the commands done will re-run):\n\n    sh tests/slot.sh p1\n\nBlocking open questions: none\n' > "$p/docs/plan.md"
commit "$p" "Plan: thin-gate"
script "$p" run-proofs.sh --plan
check "the plan's proof ran beside the done record's, and the pass is recorded" '[ "$code" = 0 ] && printf "%s" "$out" | grep -qx "pass: plan thin-gate: sh tests/slot.sh p1" && printf "%s" "$out" | grep -q "every proof of thin-gate passed at $(git -C "$p" rev-parse HEAD)" && [ "$(peak)" = 2 ]' "$out$(cat "$SLOT_LOG")"
PEERS=1

echo "-- a temporary folder and a cache the proofs can write, or no run"
p="$WORK/tmpchk"; project "$p"
printf '# Done\n\n## tmp-gate\n\nDate: 2026-12-01\n\nProof:\n\n    case "$TMPDIR" in /tmp/sbp.??????) test -d "$TMPDIR" ;; *) false ;; esac\n    tmp=$(cd "$(mktemp -d)" && pwd -P) && touch "$tmp/x" && rm -rf "$tmp"\n\nAccepted: "ok"\n' > "$p/docs/done.md"; commit "$p" done
script "$p" run-proofs.sh
check "each proof runs with a short TMPDIR the run made and checked (/tmp/sbp.*, so a socket under it fits macOS's 104 bytes), and a proof's mktemp and cleanup leave the project be" '[ "$code" = 0 ] && [ "$(grep -c "^pass: " "$WORK/out")" = 2 ] && [ -f "$p/docs/done.md" ]' "$out"
printf '# Done\n\n## tmp-gate\n\nDate: 2026-12-01\n\nProof:\n\n    echo "$TMPDIR" > %s/seen-tmp\n\nAccepted: "ok"\n' "$WORK" > "$p/docs/done.md"; commit "$p" "where is TMPDIR"
script "$p" run-proofs.sh
seen=$(cat "$WORK/seen-tmp" 2>/dev/null)
check "and the run removes it when it ends" '[ "$code" = 0 ] && case "$seen" in /tmp/sbp.*) [ ! -e "$seen" ] ;; *) false ;; esac' "$seen $out"
(cd "$p" && TMPDIR="$WORK/no-such-dir" "$SHELL_UNDER_TEST" "$S/run-proofs.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "no temporary folder can be made: the run refuses, runs nothing, and says why" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "no temporary folder could be made under $WORK/no-such-dir" && ! printf "%s" "$out" | grep -q "^pass: " && [ -f "$p/docs/done.md" ]' "$out"
mkdir -p "$WORK/badbin"; real_mktemp=$(command -v mktemp)
printf '#!/bin/sh\n[ "$#" -eq 1 ] && [ "$1" = -d ] && exit 1\nexec %s "$@"\n' "$real_mktemp" > "$WORK/badbin/mktemp"; chmod +x "$WORK/badbin/mktemp"
(cd "$p" && PATH="$WORK/badbin:$PATH" "$SHELL_UNDER_TEST" "$S/run-proofs.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
check "where a proof's own mktemp -d fails (the sandbox that once let a proof delete its checkout), the run refuses" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "mktemp -d. fails here" && ! printf "%s" "$out" | grep -q "^pass: " && [ -f "$p/docs/done.md" ]' "$out"
mkdir -p "$WORK/ro-cache"; chmod 500 "$WORK/ro-cache"
if (: > "$WORK/ro-cache/probe") 2>/dev/null; then rm -f "$WORK/ro-cache/probe"; ok "(the cache check: skipped, this user writes read-only folders)"
else
  (cd "$p" && XDG_CACHE_HOME="$WORK/ro-cache" "$SHELL_UNDER_TEST" "$S/run-proofs.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
  check "a cache folder it cannot write: the run refuses, as in a sandbox" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "the cache folder $WORK/ro-cache cannot be written here" && ! printf "%s" "$out" | grep -q "^pass: "' "$out"
  (cd "$p" && XDG_CACHE_HOME="$WORK/ro-cache" SB_PROOF_CACHE_CHECK=0 "$SHELL_UNDER_TEST" "$S/run-proofs.sh") > "$WORK/out" 2>&1; code=$?; out=$(cat "$WORK/out")
  check "SB_PROOF_CACHE_CHECK=0 skips that check" '[ "$code" = 0 ]' "$out"
fi
chmod 700 "$WORK/ro-cache"

echo "-- proofs.runner: each proof is handed to a command (a fleet worker), and auto sizes from the fleet"
p="$WORK/runner"; project "$p"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"proofs":{"jobs":"auto","runner":"sh %s/runner.sh --"}}\n' "$WORK" > "$p/.claude/serial-build.json"
# The runner: logs what it was handed, then runs it, as fleet exec runs the command after "--".
printf 'shift; echo "handed: $*" >> "%s/runner.log"; exec "$@"\n' "$WORK" > "$WORK/runner.sh"
printf '#!/bin/sh\necho "{\\"totals\\": {\\"lanes_free\\": 3}}"\n' > "$WORK/bin/free3"; chmod +x "$WORK/bin/free3"
done_slots "$p" 4; reset_slots; PEERS=3; : > "$WORK/runner.log"
SB_FLEET="$WORK/bin/free3" script "$p" run-proofs.sh
expect "the run passes, through the runner" 0 "pass: two-gate: sh tests/slot.sh s4"
check "every proof was handed to the runner as sh -c and its command" '[ "$(grep -c "^handed: sh -c sh tests/slot.sh s" "$WORK/runner.log")" = 4 ]' "$(cat "$WORK/runner.log")"
check "auto runs as many at once as the fleet has lanes free, not this Mac's idle cores" 'printf "%s" "$out" | grep -q "proofs.jobs is auto, through proofs.runner (3: the fleet.s free lanes)" && [ "$(peak)" = 3 ]' "$out $(cat "$SLOT_LOG")"
script "$p" check-config.sh
check "check-config names the runner" 'printf "%s" "$out" | grep -q "proofs.runner: each proof command runs as: sh $WORK/runner.sh -- sh -c"' "$out"

echo "-- proofs.runner: fleet giving up waiting for room is retried, not a failed proof"
p="$WORK/retry"; project "$p"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"proofs":{"jobs":"auto","runner":"sh %s/busy.sh --"}}\n' "$WORK" > "$p/.claude/serial-build.json"
# The runner gives up once (exit 120, fleet's error line), then runs the proof.
printf 'shift; if [ ! -f "%s/gave-up" ]; then : > "%s/gave-up"; echo "fleet: FLEET-ERROR 120 no-room: gave up waiting" >&2; exit 120; fi; exec "$@"\n' "$WORK" "$WORK" > "$WORK/busy.sh"
printf '#!/bin/sh\necho "{\\"lanes_for_new_caller\\": {\\"share\\": 2}, \\"totals\\": {\\"lanes_free\\": 9}}"\n' > "$WORK/bin/share2"; chmod +x "$WORK/bin/share2"
done_slots "$p" 2; reset_slots; PEERS=1; rm -f "$WORK/gave-up"
SB_PROOF_FLEET_BACKOFF=0 SB_FLEET="$WORK/bin/share2" script "$p" run-proofs.sh
expect "the run passes after the retry" 0 "pass: two-gate: sh tests/slot.sh s2"
check "the runner gave up first, and the proof passed all the same: it was handed over again" '[ -f "$WORK/gave-up" ] && [ "$code" = 0 ]' "$out"
check "auto takes the fleet's share for a new caller over its free lanes" 'printf "%s" "$out" | grep -q "through proofs.runner (2: the fleet.s free lanes)"' "$out"
printf 'shift; echo "fleet: FLEET-ERROR 120 no-room: gave up waiting" >&2; exit 120\n' > "$WORK/busy.sh"
SB_PROOF_FLEET_TRIES=1 SB_PROOF_FLEET_BACKOFF=0 SB_FLEET="$WORK/bin/share2" script "$p" run-proofs.sh
check "a fleet that keeps giving up fails the proof once the retries are spent" '[ "$code" = 1 ] && printf "%s" "$out" | grep -q "FAIL: one-gate: sh tests/slot.sh s1"' "$out"

echo "-- proofs.local: a proof that needs this Mac's own logins runs here, runner or not"
p="$WORK/local"; project "$p"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"proofs":{"runner":"sh %s/runner.sh --","local":["slot.sh s2"]}}\n' "$WORK" > "$p/.claude/serial-build.json"
done_slots "$p" 2; reset_slots; PEERS=1; : > "$WORK/runner.log"
script "$p" run-proofs.sh
expect "the run passes" 0 "pass: two-gate: sh tests/slot.sh s2"
check "the proof proofs.local names ran here, the other through the runner" 'grep -q "slot.sh s1" "$WORK/runner.log" && ! grep -q "slot.sh s2" "$WORK/runner.log"' "$(cat "$WORK/runner.log")"

echo "-- proofs.runner is not used in a lane on a fleet worker, nor when its command is missing"
p="$WORK/onworker"; project "$p"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"proofs":{"runner":"sh %s/runner.sh --"}}\n' "$WORK" > "$p/.claude/serial-build.json"
done_slots "$p" 2; reset_slots; PEERS=1; : > "$WORK/runner.log"
export SB_ON_WORKER=1; script "$p" run-proofs.sh; unset SB_ON_WORKER
expect "in a lane on a worker the proofs pass, run here" 0 "proofs.runner is not used in a lane on a fleet worker"
check "and nothing was handed to the runner" '[ ! -s "$WORK/runner.log" ]' "$(cat "$WORK/runner.log")"
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"proofs":{"runner":"no-such-fleet exec -q --"}}\n' > "$p/.claude/serial-build.json"
reset_slots; script "$p" run-proofs.sh
expect "a runner whose command is on no PATH: the proofs run here and pass, and the run says why" 0 "proofs.runner's command \"no-such-fleet\" is on no PATH here, so the proofs run here"

echo "-- check-config"
p="$WORK/auto"
cfg "$p" '"auto"'; script "$p" check-config.sh
check "auto is known and described" '[ "$code" = 0 ] && printf "%s" "$out" | grep -q "proofs.jobs: run-proofs.sh (and --plan) runs several distinct proof commands at once" && ! printf "%s" "$out" | grep -q "unknown key"' "$out"
cfg "$p" 4; script "$p" check-config.sh
expect "a whole number is known and described" 0 "runs up to 4 distinct proof commands at once"
for bad in 0 '"fast"' -2 1.5 '"03"'; do
  cfg "$p" "$bad"; script "$p" check-config.sh
  expect "proofs.jobs $bad is refused" 1 "\"proofs.jobs\" is "
done
printf '{"version":1,"owner":{"name":"Ada"},"proofs":{"jobs":2,"speed":"max"}}\n' > "$p/.claude/serial-build.json"; script "$p" check-config.sh
expect "an unknown key under proofs is refused" 1 "\"proofs\" has an unknown key \"speed\" (jobs, alone, runner, local, rerun, source, docs_only, head_checks, ci_tests)"

finish

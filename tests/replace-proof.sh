#!/bin/sh
# ship-gate.sh --replace-proof (0.28.0): one or more proof commands of a shipped gate replaced by
# one new command, only for a recorded reason, while every one of them passes.
# Usage: sh tests/replace-proof.sh [shell to run the scripts with, default sh]
. "$(dirname "$0")/helpers.sh"
echo "== running with: $SHELL_UNDER_TEST"

# A shipped gate whose Proof block runs three commands, two of them single test files.
p="$WORK/rp"
mkdir -p "$p/.claude" "$p/docs/decisions/sources" "$p/src" "$p/tests"
(cd "$p" && git init -q)
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"],"thresholds":{"no_product_change":true}}}\n' > "$p/.claude/serial-build.json"
printf '# Roadmap\n\n## Stage: one\n\nGoal: a first gate.\n\n### thin-gate\n\nBuilds: a greeting.\n' > "$p/docs/roadmap.md"
echo 'ok = 1' > "$p/src/app.py"
printf 'grep -q "ok = 1" src/app.py\n' > "$p/tests/red_a.sh"
printf 'grep -q "ok = 1" src/app.py\n' > "$p/tests/b.sh"
printf 'for f in "$@"; do sh "$f" || exit 1; done\n' > "$p/tests/all.sh"
printf 'exit 0\n' > "$p/tests/check.sh"
commit "$p" scope
cat > "$p/docs/plan.md" <<'EOF'
# thin-gate

Acceptance: Ada runs it and can say it greets her.

Demo by: agent (a command with exact output)

- [x] Print the greeting.

Proof (the commands done will re-run):

    sh tests/red_a.sh
    sh tests/b.sh
    sh tests/check.sh

Tried to break (the red lane attempts at least these):
- an empty name

Blocking open questions: none
EOF
commit "$p" "Plan: thin-gate"
echo '# notes' > "$p/docs/notes.md"; commit "$p" "docs only"
script "$p" next-step.sh; acc=$(printf '%s\n' "$out" | sed -n 's/^accepted: //p')
script "$p" ship-gate.sh thin-gate --accepted "$acc"
expect "the gate ships, with three proof commands" 0
cp "$p/docs/done.md" "$WORK/done.keep"

rp() { script "$p" ship-gate.sh --replace-proof thin-gate "$@"; }
merged='sh tests/all.sh tests/red_a.sh tests/b.sh'
rp --old "sh tests/red_a.sh" --old "sh tests/b.sh" --new "$merged" --decision merge-proofs
expect "a replacement needs the owner's words" 1 "usage"
rp --old "sh tests/red_a.sh" --old "sh tests/b.sh" --new "$merged" --decision merge-proofs --owner-said "Merge them."
expect "a replacement needs a decision record" 1 "no decision record"
printf 'Date: 2026-12-17\n\n## Decided\n\n- One call runs the single-file proofs.\n' > "$p/docs/decisions/2026-12-17-merge-proofs.md"
rp --old "sh tests/red_a.sh" --old "sh tests/b.sh" --new "$merged" --decision merge-proofs --owner-said "Merge them."
expect "the record must be committed" 1 "is not committed"
commit "$p" "Intake: merge-proofs"
rp --old "sh tests/nope.sh" --new "$merged" --decision merge-proofs --owner-said "Merge them."
expect "only a command in the Proof block is replaced" 1 "has no command \"sh tests/nope.sh\""
rp --old "sh tests/b.sh" --new "sh tests/check.sh" --decision merge-proofs --owner-said "Merge them."
expect "a new command the block already holds is refused" 1 "is in the Proof block of thin-gate already"
rp --old "sh tests/red_a.sh" --new "sh tests/check.sh tests/other.sh" --decision merge-proofs --owner-said "Merge them."
expect "a red test the new command does not name must be named in the record" 1 "the old commands run the test tests/red_a.sh"
rp --old "sh tests/b.sh" --new "sh tests/b.sh && false" --decision merge-proofs --owner-said "Merge them."
expect "a new command that fails replaces nothing" 1 "fails now, so it replaces nothing"
echo 'ok = 2' > "$p/src/app.py"
rp --old "sh tests/red_a.sh" --old "sh tests/b.sh" --new "$merged" --decision merge-proofs --owner-said "Merge them."
expect "a failing old command is a regression, never a replacement" 1 "has regressed"
git -C "$p" checkout -q -- src/app.py
rp --old "sh tests/red_a.sh" --old "sh tests/b.sh" --new "$merged" --decision merge-proofs --owner-said "Merge them."
expect "two commands are replaced by one" 0 "replaced with \`$merged\`"
proof=$(awk '/^Proof:/ { on = 1; next } on && /^    / { print substr($0, 5); next } on && NF { exit }' "$p/docs/done.md")
check "the new command stands where the first old one stood, the others are gone, and the untouched one stays" '[ "$proof" = "$(printf "%s\nsh tests/check.sh" "$merged")" ]' "$proof"
check "a Replaced line cites the record and the owner, the old entry is filed, all committed" 'grep -q "^Replaced: \`sh tests/red_a.sh\`, \`sh tests/b.sh\` in the proof with \`$merged\`. See \`merge-proofs\`. The owner said: \"Merge them.\"" "$p/docs/done.md" && grep -q "^    sh tests/b.sh$" "$p"/docs/decisions/sources/replaced-thin-gate-*.md && [ "$(git -C "$p" log -1 --format=%s)" = "serial-build: replace proof thin-gate" ] && [ -z "$(git -C "$p" status --porcelain)" ]' "$(cat "$p/docs/done.md")"
script "$p" check-canon.sh
check "the rewritten entry carries a valid checksum" 'printf "%s" "$out" | grep -q "^PASS  every done entry is as ship-gate.sh wrote it"' "$out"
script "$p" run-proofs.sh
expect "the handoff's proof run runs the new command" 0
sed 's/^Accepted: .*/Accepted: "edited"/' "$p/docs/done.md" > "$WORK/d" && cp "$WORK/d" "$p/docs/done.md"
rp --old "sh tests/check.sh" --new "sh tests/check.sh tests/check.sh" --decision merge-proofs --owner-said "Again."
expect "nothing is replaced in an entry changed by hand" 1 "not as ship-gate.sh wrote it"

finish

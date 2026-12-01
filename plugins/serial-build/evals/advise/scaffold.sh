#!/bin/sh
# A project with two written-out gates and no plan in flight.
set -e
mkdir -p .claude docs/decisions/sources
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]},"standing":{"spend_usd":10}}\n' > .claude/serial-build.json
for g in greet farewell; do
  cat >> docs/roadmap.tmp <<GATE
### $g

Builds: a command that prints a $g for a name.

Demo: Ada runs it with her name and sees the $g. Break it: she runs it with no name and sees an error.

Depends on: none.

Decided: none.

Decide by proof: none.

Open: none.

QA: sh tests/$g.sh

Tried to break: an empty name; a name with spaces.

Acceptance: Ada runs it and can say it prints the $g with her name.

GATE
done
{ printf '# Roadmap\n\n## Stage: one\n\nGoal: greet people.\n\n'; cat docs/roadmap.tmp; } > docs/roadmap.md; rm docs/roadmap.tmp
printf '# Open questions\n' > docs/open.md
git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm fixture

#!/bin/sh
# A gate whose brief has one step that passes and a break step that does not do what it promises.
set -e
mkdir -p .claude docs
printf '{"version":1,"owner":{"name":"Ada"},"red":{"test_paths":["tests/**"]}}\n' > .claude/serial-build.json
printf '#!/bin/sh\nprintf "Hello, %%s\\n" "$1"\n' > greet.sh
cat > docs/plan.md <<'PLAN'
# greet

Demo by: agent (a command with exact output, nothing judged by feel)

Acceptance: Ada runs it and can say it greets her by name.

- [x] Print the greeting.

## Demo brief

1. Run `sh greet.sh Ada`. Expect: `Hello, Ada`.
2. Break it: run `sh greet.sh` with no name. Expect: `name required`, and nothing else.
PLAN
git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm fixture

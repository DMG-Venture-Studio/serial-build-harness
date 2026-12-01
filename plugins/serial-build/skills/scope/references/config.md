# .claude/serial-build.json

The one file that turns the plugin's hooks on for a project. Without it every hook exits at once
and silently, so installing the plugin user-wide never touches an unrelated repository. It is
committed, so every clone gets the same guards. It is plain JSON: the hooks read it with awk, so it
needs no jq or python on the machine.

```json
{
  "version": 1,
  "owner": { "name": "Ada" },
  "inbox": "claude_outputs",
  "generated": [
    { "path": "api/openapi.gen.ts", "regenerate": "npm run gen:api" }
  ],
  "checks": {
    "on_edit": [
      { "name": "lint", "paths": ["src/**", "tests/**"], "run": "npx eslint --quiet \"$SB_FILE\"" }
    ],
    "on_stop": [
      { "name": "unit tests", "paths": ["src/**", "tests/**"], "run": "npm test --silent" }
    ]
  },
  "red": { "test_paths": ["tests/**"] }
}
```

| Field | Required | Read by | Meaning |
|---|---|---|---|
| `version` | yes | check-config | Always `1`. |
| `enabled` | no | every hook | `false` switches every hook off for this project without deleting the file. |
| `owner.name` | yes | every skill | The product owner: the person who runs each gate's demo and whose acceptance sentence moves a gate to done. |
| `inbox` | no | session-start, inbox hooks | Folder, relative to the project root, other sessions drop files into. Listed at session start; a session that touched it cannot stop while it holds items. Absent or `""`: inbox hooks off. |
| `generated` | no | guard-generated | List of `{path, regenerate}`. An Edit or Write to a file matching `path` is refused, and the refusal names `regenerate`. |
| `checks.on_edit` | no | edit-checks | List of `{name, paths, run}`. After each Edit or Write to a file matching `paths`, `run` runs with `sh` from the project root, with `SB_FILE` set to the edited path; a non-zero exit is fed back to the session. `paths` absent: every file in the project. |
| `checks.on_stop` | no | stop-checks | List of `{name, paths, run}`. When the session ends its turn and git shows uncommitted changes under `paths` that `run` has not yet been run on, `run` runs; a failure keeps the session working once per distinct set of changes. Needs a git work tree. |
| `red.test_paths` | for the red lane | red-fence, red-guard, /serial-build:red | Patterns for the files the red-breaker agent may write. Without it `/serial-build:red` refuses to run, and so no gate can hand off. |
| `red.test_command` | no | /serial-build:red | The command the red-breaker agent runs one test file with, `{file}` standing for the file, such as `uv run pytest {file} -q -p no:cacheprovider`. Without it the breaker is given the test commands from CLAUDE.md, never the `checks.on_stop` suite, which costs minutes per run. |
| `red.lanes` | no | /serial-build:red, red-pack | List of `{name, focus, paths}`: two or three slices of a gate (by noun or surface) for breakers that run in parallel, one per lane. `focus` says the slice in words; `paths` optionally limits the context pack's source to it. The first lane also takes every subprocess and timing attack, because parallel load makes timing tests flake. A run may brief only some lanes and names the rest with `red-file.sh --skipped`. Absent: one breaker per run. |
| `standing.approvals` | no | session-start, advance | List of sentences, each a routine action the owner approved once so no session asks again, such as "push and merge once the tests pass" or "delete stale worktrees and stale test databases". Listed at session start and appended to every headless session's prompt; each session acts on them and reports what it did. |
| `standing.spend_usd` | no | check-config, session-start, advance | Dollars a session may spend per task without asking, and the default budget of every driver run (`advance.sh`, which needs one, and a standing order, `advance.sh --until <gate>`): the driver stops before a step once the measured spend reaches it, and gives each session only what is left of it. Recurring spend is never covered. |
| `release.production` | no | status.sh, /serial-build:release, check-config | The git ref production deploys from, such as `origin/production` (a branch a promote command moves) or `origin/main` (production follows main). A shipped gate or a release whose commit it holds is in production; otherwise it is on staging. Absent: status lists shipped gates with where unknown. |
| `release.promote` | no | /serial-build:release | The command that moves production to a release, with `{commit}` and `{tag}` filled in, run on the owner's yes right after the tag is pushed. Needs `release.production`. |
| `release.verify` | no | /serial-build:release | The command that shows production healthy after a promote. Needs `release.production`. |
| `threat_model` | no | check-config, red-brief, the adversarial-reviewer, red-breaker and red-fixer agents | `"<path>"` or `"<path>#<anchor>"`: the section, in a doc of the project's, that says which actors and setups its checks defend against and which they do not (who counts, where checks run, what does not count, what would reopen it). `<anchor>` is the heading as GitHub links it: lowercase, punctuation dropped, spaces as hyphens, such as `docs/tech/enforcement.md#threat-model`. Every red brief carries a copy, and red-brief.sh refuses while it names nothing it can read. A reviewer's or breaker's finding that needs a setup outside it is listed unscored, for intake, never folded or filed. Absent: they judge for themselves which setups are contrived. |

Patterns are relative to the project root. Only `*` is a wildcard, and it also crosses `/`; `**`
and `**/` mean the same as `*`: `src/**` matches every file under `src/`, and `**/*.test.ts`
matches a test file at any depth. `[`, `]`, and `?` match themselves, so `app/[id].ts` is listed
as it is named.

Check a config, and read in plain words what each hook will do with it:
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/check-config.sh"` from the project root.

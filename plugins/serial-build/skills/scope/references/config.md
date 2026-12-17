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
| `hooks` | no | every hook | `false` switches the plugin's hooks off while its scripts and the driver still read this file, for a project that keeps its own hooks and commands. The red lane's fence (red-fence) stays on: it acts only on the plugin's own red-breaker agent, and is silent otherwise. (`enabled: false` switches everything off, the driver's reading of this file included.) |
| `driver.next` | no | advance | A command, run with `sh` from the project root, that the driver asks what is next in place of `next-step.sh`, for a project that keeps its own roadmap layout and gate commands. See "A project's own step command" below. |
| `driver.models` | no | advance, check-config | An object naming the model each step's headless session runs on, keyed by the step's name as `next-step.sh` prints it (`draft`, `approve`, `build`, `commit`, `red`, `demo-brief`, `agent-demo`, `accept`, `tooling-fix`, `intake`, or a project's own step names under `driver.next`), with `default` for every step not named; each value is what `claude --model` takes (`claude-opus-5-5`, or an alias such as `sonnet`). The driver passes it after the prompt, so an owner's own `--model` in `SB_CLAUDE_ARGS` decides instead. Planning on one model, building on another and attacking on a third also means a usage limit reached on one model stops only its steps. Absent: every session runs on the CLI's default model, as before. |
| `driver.mcp_config` | no | advance, check-config | A file, relative to the project root, in the shape `claude --mcp-config` takes (`{"mcpServers": {...}}`): every headless session of the driver loads exactly the MCP servers it lists (`--strict-mcp-config`), and no others: not the project's `.mcp.json`, not the plugins' servers and not the claude.ai connectors. Each server's tool list is carried in every turn of every session, so a project lists only what its steps use (Prove Land: its databases and Railway, whose server must then be listed here too, since a plugin's server is dropped). `""` loads none. Absent: sessions load every server, as before. |
| `driver.touched_tests` | no | advance, check-config | A command that runs only the tests of what changed (such as `make test-touched`). The build session is told to run it after each task, and the full suite once when every task is ticked. Pair it with a test cache listed in `.worktreeinclude` (such as `.testmondata`), which the plan drafts' worktrees and the red lane's clones are given, so their first run is a short one too. Absent: the build prompt says nothing of tests, as before. |
| `owner.name` | yes | every skill | The product owner: the person who runs each gate's demo and whose acceptance sentence moves a gate to done. |
| `inbox` | no | session-start, inbox hooks, advance | Folder, relative to the project root, other sessions drop files into. Listed at session start; a session that touched it cannot stop while it holds items. A new file in it that git does not ignore is left untracked by the driver's rule for new files, with no session asked about it. Absent or `""`: inbox hooks off. |
| `generated` | no | guard-generated | List of `{path, regenerate}`. An Edit or Write to a file matching `path` is refused, and the refusal names `regenerate`. |
| `checks.on_edit` | no | edit-checks | List of `{name, paths, run}`. After each Edit or Write to a file matching `paths`, `run` runs with `sh` from the project root, with `SB_FILE` set to the edited path; a non-zero exit is fed back to the session. `paths` absent: every file in the project. |
| `checks.on_stop` | no | stop-checks | List of `{name, paths, run}`, and optionally `"unpushed": true`. When the session ends its turn and git shows uncommitted changes under `paths` that `run` has not yet been run on, `run` runs; a failure keeps the session working once per distinct set of changes, and only when the session made at least one of the failing changes (its edit tools wrote the file, or the file changed since it started and no other session's edit tools wrote it): another session may be mid-task in the same checkout, so a failure on its changes alone is reported and the turn may end. With `"unpushed": true` the rule also counts files changed by commits not yet on the remote's default branch (`origin/HEAD`, else `origin/main` or `origin/master`), and runs again after each new commit, so a turn whose work is committed is still checked before it is pushed. Needs a git work tree. |
| `red.test_paths` | for the red lane | red-fence, red-guard, /serial-build:red | Patterns for the files the red-breaker agent may write. Without it `/serial-build:red` refuses to run, and so no gate can hand off. |
| `red.test_command` | no | /serial-build:red | The command the red-breaker agent runs one test file with, `{file}` standing for the file, such as `uv run pytest {file} -q -p no:cacheprovider`. Without it the breaker is given the test commands from CLAUDE.md, never the `checks.on_stop` suite, which costs minutes per run. It also tells `ship-gate.sh` which red findings the suite already guards: a finding whose reproduce command is exactly this command on its own test file (a file under `red.test_paths`, optionally `{file}::<one test>`) is not written into the done entry as a proof, so the handoff does not run it a second time; without this field every reproduce command is written, as before. |
| `red.lanes` | no | /serial-build:red, red-pack | List of `{name, focus, paths}`: two or three slices of a gate (by noun or surface) for breakers that run in parallel, one per lane. `focus` says the slice in words; `paths` optionally limits the context pack's source to it. The first lane also takes every subprocess and timing attack, because parallel load makes timing tests flake. A run may brief only some lanes and names the rest with `red-file.sh --skipped`. Absent: one breaker per run. |
| `standing.approvals` | no | session-start, advance | List of sentences, each a routine action the owner approved once so no session asks again, such as "push and merge once the tests pass" or "delete stale worktrees and stale test databases". Listed at session start and appended to every headless session's prompt; each session acts on them and reports what it did. |
| `standing.spend_usd` | no | check-config, session-start, advance | Dollars of third-party spend a session may make per task without asking: money a third party bills, such as infrastructure and services it creates (a Railway service, a database, a domain) and paid APIs it calls, each recorded with `next-step.sh spend` before it is made. It is also the default budget of a driver run (`advance.sh`, and a standing order, `advance.sh --until <gate>`): the driver stops before a step once the recorded spend reaches it. Claude Code sessions are never spend: headless or not, they run on the owner's Claude login and bill nothing, so nothing counts, caps or stops them. Absent, or `0`: no third-party spend is pre-approved, and a session asks first; a budget of 0 never stops the driver. |
| `red.thresholds` | no | red-skip.sh, red-status, next-step, red-file, red-brief, ship-gate, check-config | An object of switches, each `true` or `false` and off when absent, that spare a red run which could find nothing. "Product code" is a file outside `docs/`, the generated files and `red.test_paths`, under one lane's `paths` when every lane of `red.lanes` names them. `no_product_change`: a gate whose own commits since its plan (read as `short-lane.sh --diff` reads them) touch no product code gets no red run. `clean_run_ends`: a run that found nothing ends the red lane while no product code changes after the commit it was cut from, even when the project moving under it filed it as a partial run; when some does, the next run is a delta on what moved, owing only the listed attacks the clean run did not name. `untouched_lanes`: `red-skip.sh lanes` names each lane after the first whose `paths` the gate does not touch, for `red-file.sh --skipped`. `next-step.sh` applies the first two itself: it writes the skip into the record as a `Red skipped:` line, commits it as "serial-build: red skipped", and names the step after the red lane. `red-status.sh` checks the reason of every such line again each time, so a skip stops counting once product code changes; the done entry lists it. |
| `red.delta_paths` | no | red-skip.sh, red-status, check-config | Path patterns for the shared code other gates run through (`kernel/**`, `boot.py`). With it, the fixes after a run with findings get a delta run only when they touch one of these; otherwise `red-skip.sh delta --write` records that none is due, and `red-status.sh` stops counting that skip if one of them changes later. Absent: every fix round is followed by a delta run, as before. |
| `ledger.layout` | no | every script and hook (lib.sh), gate-items.sh, release-check.sh, check-config | `"single"` (the default): the ledger is `docs/roadmap.md`, `docs/plan.md`, `docs/done.md` and `docs/open.md`. `"files"`: one file per gate and per question (`docs/roadmap/<gate>.md`, `docs/plan/<gate>.md` with `<gate>.demo.md` and `<gate>.red.md` beside it, `docs/done/<gate>.md`, `docs/open/<slug>.md`), `docs/roadmap.md` being the index of one line per pending gate. Never set by hand on a project that has a ledger: `ledger-migrate.sh` moves the files and sets it in the same commit. Written on one line, since the copied scripts read it with a pattern. |
| `ledger.gate_bytes` | no | check-canon | In the files layout, the most bytes a written-out gate (`docs/roadmap/<gate>.md`) or a plan (`docs/plan/<gate>.md`) may hold; 12000 when unset. The canon check fails one that is new, or larger than the default branch has it, and only reports one that was already over. A plan's demo sections, its red record and a done entry are reported, never refused. |
| `short_lane.allow` | no | short-lane.sh, next-step.sh, red-brief.sh, check-canon, check-config | The short lane: what a gate may add or change and still get one red run and no demo. A list of entries, each `{"class": "<what it is, in a word>", "paths": [patterns], "when": "new" \| "existing"}`; `when` limits the entry to files the gate adds (`new`: not in the commit the gate started from) or to files already there, and is left out for either. A gate is short only when every file it touches outside `docs/` and the generated files fits an entry, none fits `short_lane.full`, none is deleted, and at least one counted. Absent or empty: every gate takes the full loop. The plan's `Lane:` line records the script's answer and the owner approves it; `next-step.sh` re-reads the diff before the red lane and before acceptance and moves a gate that is no longer short to the full lane. |
| `short_lane.full` | no | short-lane.sh | What always takes the full loop, checked before `allow`: entries of the same shape (`paths`, optional `when`). Name the code other gates run through (a kernel, shared flows, the start-up file) and, with `"when": "existing"`, files that may be added but never edited (a migration, a store). |
| `short_lane.red_lane` | no | red-brief.sh --short, check-config | The lane of `red.lanes` whose `focus` the short lane's one breaker is given. Unset: the brief names no slice. |
| `score.command` | no | ship-gate.sh, check-config | A command that measures the running product, run from the project root at every ship once the red record, the proofs and the acceptance all say the gate ships (`SB_SCORE_GATE` holds the gate's slug). The last line it prints must open with a number, the score, higher being better; the rest of that line may say what it is (`87.5 of 100 places answered`). The done entry records it as a `Score:` line, and the score only improves: a ship that would record a lower number than the newest entry carrying one is refused, with nothing written, unless the owner allows that ship in their own words (`ship-gate.sh <gate> --accepted "..." --lower-score "<their words>"`), which the entry quotes. A command that fails or prints no number refuses the ship too. The scored run itself is the project's: the plugin only runs the command and keeps the record. Absent: no ship is scored and nothing is compared. |
| `lanes` | no | next-step.sh, lane.sh, lanes.sh, check-canon, check-config (lib.sh `sb_lanes_on`) | An object; being there switches on several gates in flight at once, which needs `ledger.layout` `"files"`. Write `"lanes": {` on one line: scripts that run without the plugin find the key with a one-line pattern (`lanes` under `red` is a list, which the pattern passes over). With it, a gate starts only when every gate the first sentence of its `Depends on:` names has shipped, and `next-step.sh` says `waits` until then. Absent: one gate at a time, the roadmap's first, whatever it depends on. |
| `lanes.dir` | no | lane.sh, lanes.sh | Where the lanes' clones go, from the repository's top when relative; it must lie outside every checkout. `SB_LANES` in the environment comes first. Unset: the folder beside the repository named after it with `-lanes`. |
| `lanes.setup` | no | lane.sh | A command run once in a new clone, in the project's folder, before the driver first runs there: for a project whose every checkout sets up stacks of its own (`make setup`). Unset: the clone gets the ignored files `.worktreeinclude` names and the folders `worktree.symlinkDirectories` names, as the red lane's clones do. |
| `lanes.max` | no | lanes.sh | The most lanes the scheduler runs at once for this project; `--max` comes first. Unset: 3. |
| `lanes.env_drop` | no | lane.sh, check-config | List of environment variable names a lane unsets before its setup and its driver, so a clone never inherits another checkout's database, ports or paths from the shell it was started in. |
| `autonomy.hold` | no | advance.sh, check-config | List of path patterns (as `red.test_paths`) for the files only the owner changes: the project's spec, its glossary, its rules. A change to one by any step the driver runs stops the driver until the owner has read it (`advance.sh --reviewed`), whatever a standing order, `autonomy.plans` or `autonomy.demos` lets through. |
| `autonomy.hold_review` | no | advance.sh, check-config | `"agent"`: a driver session's change to what only the owner decides (a decision record, the glossary, a file under `autonomy.hold`, the plan's acceptance) is put to the adversarial reviewer in a session of its own, which clears the hold on "Approve as is" or a committed "Fold and approve". It still stops for the owner when the review names spend beyond the standing approvals, an irreversible deletion, a floor or Owner only question, or a new noun, adapter, surface or external; it never clears a change to the red lane's record or a recorded answer. Each clearing is listed in the driver's `hold-reviews.tsv`. Unset, the owner reads the change and clears it with `advance.sh --reviewed`. |
| `review.passes` | no | /serial-build:gate, check-config | The most adversarial review passes a plan draft gets (2 when unset); it stops sooner on a pass with no major finding or an approving verdict. |
| `autonomy.plans` | no | next-step.sh, advance.sh, /serial-build:gate, check-config | `"reviewed"`: a plan draft that is saved (so adversarially reviewed) is approved without the owner and without a standing order, for every gate, when it has no "Ask first" line and every question it raises carries a recommendation and none is marked `Owner only`. Each question is taken on its recommendation and recorded by the driver as a `Taken:` line in the plan and in `advance.sh --taken`; the owner overrules one through `/serial-build:intake`. A question with no recommendation or marked `Owner only` still stops the driver. Absent: the owner approves each plan, or gives a standing order (`advance.sh --until`). |
| `autonomy.demos` | no | next-step.sh, ship-gate.sh, advance.sh, /serial-build:gate, the adversarial-reviewer, check-config | `"agent"`: the owner demos a finished stage, not a gate. Drafts say `Demo by: agent` and the reviewer does not score that as the owner's choice; such a draft is approved for any gate (an order brief need not list it), and the gate ships on a clear red record and a passing Proof block, past a build's change to the docs the owner has not read (its done entry lists them under "Unread when accepted"). The done entry's accepting words name the setting. Still the owner's: a parked question, an `(owner)` task, the red lane's stop after two fix rounds, a plan with no proof command, a change to what an approved plan decides, spend past the allowance. Absent: a `Demo by: agent` draft is the owner's to approve unless a standing order's confirmed brief lists the gate. |
| `release.tag_prefix` | no | /serial-build:release, release-check.sh, gate-items.sh, check-config | What this project's release tags start with, before `v<version>`: `"web-"` makes tags such as `web-v1.2.0`. Unset or `""`, tags are plain `v1.2.0`, right for a repository holding one project. In a repository holding several, `/serial-build:release` asks the owner for it before the first release and records the answer, so each project's versions count on their own. Letters, digits, `.`, `_`, `/` and `-` only, written on one line. |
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

## A project's own step command

A project whose roadmap, plan and done files are not in the plugin's layout, or whose gates are
planned, attacked and handed off by its own commands, can still use the driver (`advance.sh`):
it names, as `driver.next`, one command that says what is next. The driver then reads none of
the project's files to decide a step, and the plugin needs no knowledge of their shape; the
project keeps that command in step with its own files. Without `driver.next` nothing changes.

The command is run with `sh -c` from the project root, and answers two questions:

- **What is next** (no arguments): one `field: value` line each, as `next-step.sh` prints them.
  `gate:` the gate's name; `step:` a short name for the step; `why:` one sentence; `run:` the
  whole prompt for the headless session that takes the step (such as the project's own command,
  `/red leveled-lines`), or, when the owner is needed, how they take it; `ask:` what to ask the
  owner. Exit 0: run the step. Exit 2: stop for the owner (the driver prints `why`, `ask` and
  `run`, and notifies per `SB_NOTIFY`). Exit 3: nothing to run now. Any other exit: an error,
  printed as it is.
- **What only the owner decides** (`owner-state` appended), optional: one line per thing in the
  project's own files that no unattended session may change, each its name, a tab, and a
  checksum of it, such as the Demo and Acceptance of each gate in a stage file, leaving out the
  section the project's attack step writes. The driver compares these lines before and after
  every step, and stops for the owner, naming each one, when one changed, appeared or went. A
  command that does not answer (a failing exit, no tabbed lines) adds nothing to the check.
- **Is this a gate** (`gate <slug>` appended): `status: pending` for a gate not yet shipped,
  `status: shipped` for one that has. Any other answer, or a failing exit, means no such gate.
  A standing order (`--until <gate>`) is given only for a pending gate, ends when its gate is
  shipped, and ends, stopping for the owner, when the gate is neither.

Under it the driver keeps what is generic: one headless session per step, the budget for
third-party spend, the step timeout, the stop on a step that ran and moved nothing, the
notifications, and the stop when a session changes what only the owner decides (a decision
record, `docs/open.md`, `docs/glossary.md`, `docs/design.md`, `docs/roadmap.md`, or the top
block of `docs/plan.md` beyond ticks, and whatever `owner-state` reports), now after every step, since the step names are the
project's. It never calls `next-step.sh`, `plan-draft.sh` or `release-check.sh`, so it never
approves a plan or accepts a gate on its own, under a standing order or not: every such step is
the project's command's to call, and an owner stop is its to return. `/serial-build:advance
advise` still reads the plugin's own layout.


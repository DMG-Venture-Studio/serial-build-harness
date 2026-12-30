# serial-build

**New here, or the product owner?** Read the one-page [Owner's guide](OWNER-GUIDE.md): your two
stops per gate and the commands you type. This README is the reference for how it all works.

A Claude Code plugin for building a product one small, demonstrable slice at a time. A slice
counts as done only when the product owner has run it themselves, and only after a separate agent
has tried to break it.

Without a harness like this, an agent building a product tends to drift. Plans get edited mid
flight, findings get patched straight into whatever doc is open, "done" means "the tests the
builder wrote pass", and the next session re-derives where things stand from a long chat. This
plugin makes those failure modes hard to fall into:

- **Work moves through one ledger of gates.** A gate is one slice the owner can run and judge. It
  names what it builds, the demo that shows it, what an attacker must try in order to break it,
  and the sentence the owner can say once it works. Gates wait in a roadmap, one is in flight in a
  plan, and shipped ones sit in a done file with commands that prove they still work.
- **Only the owner accepts a gate, and code records it.** No report, test, or green check moves a
  gate to done. The owner runs the demo, including one step where they try to break it, and says
  the sentence. A script then writes the done entry, and refuses to if any proof fails or the
  attacker's findings are not fixed. A hook refuses the agent's Edit and Write calls on the done
  file, and each entry carries a checksum the docs check verifies, so an entry changed any other
  way is reported.
- **Every gate is attacked before it ships.** A fresh agent that did not build the gate tries to
  make it fail from its own isolated copy of the repository. Only tests come back from that copy,
  and a gate with a failure it reproduced cannot ship until that exact test passes.
- **Nothing is edited ad hoc.** New findings go through an intake step that files them as a gate,
  an open question, or a dated decision, and checks the docs mechanically before asking the owner.

It came out of a real project that built its process as it went. This is that process with the
project's domain stripped out, so a new project can start with it on day one.

## Install

From GitHub, in Claude Code:

```
/plugin marketplace add DMG-Venture-Studio/serial-build-harness
/plugin install serial-build@serial-build-harness
```

From a local clone (before it is pushed, or to try a change):

```
/plugin marketplace add /path/to/serial-build-harness
/plugin install serial-build@serial-build-harness
```

The same commands work from a shell as `claude plugin marketplace add ...` and
`claude plugin install ...`. Add `--scope project` to install for one repository only.

**Keep it current.** Claude Code updates a plugin from a GitHub marketplace only when that
marketplace has auto-update on, and it is off by default. Turn it on once in the repository's
committed `.claude/settings.json`, so every clone gets it:

```json
{
  "extraKnownMarketplaces": {
    "serial-build-harness": {
      "source": { "source": "github", "repo": "DMG-Venture-Studio/serial-build-harness" },
      "autoUpdate": true
    }
  },
  "enabledPlugins": { "serial-build@serial-build-harness": true }
}
```

A session then installs a new release in the background, and the next session loads it. A
session that runs an older plugin than the marketplace publishes is told so at its start, with
the update command when auto-update is off. The driver (`advance.sh`) records the version each
step ran under, in each step's log and in `usage.tsv` and `stops.tsv`. When a newer copy is
installed while it runs, it starts itself again on that copy between two steps, so a long run
never mixes versions; the steps left under `--max-steps`, the budget and the standing order carry
over. `/serial-build:doctor` checks the whole setup on a Mac: the config, the plugin switched on,
the version, auto-update, and the copies of the plugin's scripts the project's CI runs.

Installing it user-wide is safe for other repositories. For any file outside a folder holding a
`.claude/serial-build.json` file (the per-project config, described below), every hook exits at
once and silently. The one exception is the fence around the plugin's own red-breaker agent,
which acts on nothing else.

Then, in a new or existing repository, run `/serial-build:scope`. The short names (`/scope`,
`/gate`, and so on) also work, but only while no other plugin or project uses the same name.
Several other plugins ship a skill called `handoff`, so when names collide use the full
`/serial-build:handoff`.

## The loop

```
/scope  ->  /gate  ->  build  ->  /red  ->  owner runs the demo  ->  /handoff
                ^                                                       |
                +--------------------- next gate ----------------------+

/intake  any time something new turns up
```

1. **Scope** (`/serial-build:scope`, once): an interview that turns the owner's intent into a
   project. It covers what the product is, who uses it and what they do today instead, what
   failure would look like, the first demo, the hard constraints, the stack, and where things
   live. It reads the vision back for the owner to confirm, then writes the docs, the rules, and
   the config.
2. **Gate** (`/serial-build:gate`): plans the first roadmap gate on Claude Code's plan mode. An
   adversarial reviewer attacks every draft before the owner sees it.
3. **Build**: the session works through the plan. Hooks refuse edits to generated files, lint
   each edit, and run the tests before the session can end its turn on new, uncommitted changes.
   The plan's last build task runs the demo end to end and drafts its brief, so the bugs that
   stop a demo are fixed before the red lane, not after.
4. **Red** (`/serial-build:red`, from a fresh session): a fresh agent tries to break the gate.
   What it breaks comes back as a failing test, and the builder fixes the code until it passes.
   A delta run then attacks the fixes and their neighbours.
5. **Demo** (`/serial-build:demo-brief`, then the owner): the brief's facts are refreshed by
   re-running its commands, then a newcomer agent (`demo-runner`, given only the brief) runs its
   mechanical steps: each a command or action with an exact output to check. The owner runs only
   the steps that need a person's judgement (a screen, wording, a flow's feel, talking to an
   agent), tries to break it, and says the acceptance sentence, or does not. A gate whose
   approved plan says `Demo by: agent` (an early or programmatic one, with nothing to judge by
   feel) skips this step: it has no demo brief and no demo-runner run. Its plan's Proof block
   carries the live commands, the ones that show the acceptance sentence on the running product,
   and the gate is accepted by script once the red lane's record is clear and every one of them
   passes; its done entry says so, and that the owner did not run it.
6. **Handoff** (`/serial-build:handoff`): re-runs every proof in done, then ships the accepted
   gate through the ship-gate script, which refuses while a red finding is open or a proof fails.
7. **One demo per stage** (`/serial-build:demo-brief stage <name>`, then the owner): when the
   last gate of a roadmap stage ships, the owner owes one demo of the whole stage on the running
   product, since gates accepted on their proofs were never run by a person. It holds no gate:
   the next stage is planned and built meanwhile, a standing order drives on, and every step
   names the demo as owed until `ship-gate.sh --stage-demo` records the owner's words as the
   stage's entry in done.

**Intake** (`/serial-build:intake <finding>`) runs whenever a bug, idea, review, or handoff from
another session arrives. It never edits the active plan; findings queue behind it.

Each step runs in a fresh session. The ledger holds everything a cold start needs, and a
session that carries a whole gate's context pays for all of it on every call. Two hand-offs do
not start fresh, because the session is small and nothing is gained: a clean red run goes
straight on to the demo brief's refresh, and the demo goes straight on to the handoff, which
ships on the owner's words said in that session.

**The owner decides; nobody types `/clear`.** Most of the waiting in this loop used to be the
owner clearing the context and typing the next command, not deciding anything. So the steps
that need no owner can be run by a driver, started with `/serial-build:advance`:

```
/serial-build:advance   ->  writes out the next gate, drafts its plan      ->  stops: approve the plan
/serial-build:advance   ->  builds, red lane, brief, agent runs the demo   ->  stops: accept the demo
/serial-build:advance   ->  builds, red lane, proofs (Demo by: agent)      ->  ships, goes on to the next gate
```

**Build until a gate.** Before it runs, `/serial-build:advance until <gate>` writes an order
brief for every gate up to that one: the finished output expected (product, technical,
architecture), who runs each demo and why, each decision fork it can already see with its
recommendation (put to the owner then, so the run need not stop for it), and any third-party
spend it expects. The owner confirms the brief, and that confirmation is their per-gate yes for every
`Demo by: agent` it lists. `/serial-build:advance advise` writes the same brief across the
roadmap with a recommendation of how far to drive autonomously, and gives no order. It commits
that document and ends it, and its reply, with the one command that takes the advice: `until
<gate> --brief <that brief>` when it recommends an order, a plain run's `--max-steps`
when an order would buy nothing (written then as an advice record, not an order brief). The confirmed
order (`advance.sh --until <gate> --brief <path>`) is the
owner's standing order: the driver takes the sticks until that gate has shipped, through every
gate before it, with no step limit unless `--max-steps` is given. On the way it also takes a step that otherwise waits for the owner. It approves
a reviewed plan draft that raises no question for them (no blocking or new open question, no
"Ask first"), or whose every blocking and new open question carries a recommendation (the word
`Recommendation:` and what is recommended, in the draft's bullet or the question's
`docs/open.md` section): each is taken as recommended, and the driver records it as a `Taken:`
line at the top of the plan, saying it was taken under the standing order of that date and not
answered by the owner, in a commit of its own and in the list `advance.sh --taken` prints, so
the owner finds each one and overrules it through `/serial-build:intake`. A question with no
recommendation still stops it, and so does one marked `Owner only (<spend | destructive |
floor>)`, whatever it recommends: the drafter marks, and the plan's reviewer checks, a question
whose answer spends beyond the budget, destroys something or cannot be undone, or touches a
floor; the script only reads the marker. A marker may name the gate it holds, `Owner only (spend), gate <slug>: <why>`: it then does not hold the plan of another gate, so a plan that leaves the spend to a gate of its own is not stopped by it. It holds as any marker does when the gate it names is the one being planned, is no gate of the roadmap, or has shipped. It approves a draft that says `Demo by: agent` only when the confirmed brief
says so for that gate and its Proof block holds a command (any other such draft stops for the
owner). A `Demo by: agent` gate is accepted on its proofs with or without an order; under one
whose brief lists it, the done entry names the order, and says no demo was run and that the
owner did not run it. Everything else still stops it: a question a builder parked, a
red-lane choice (a technical fork), a failed agent demo, a demo that needs the owner's
judgement, a build that changed what only the owner decides. The order outlives the run that gave it, until its gate ships;
`--order` shows it and `--stop-order` withdraws it.

**Standing approvals.** What the owner decided once, so no session asks again:
`standing.approvals` in the config, one sentence each (push and merge once the tests pass, create
throwaway repositories, delete stale worktrees and test databases), and `standing.spend_usd`.
Session start lists them, the driver appends them to every headless session's prompt, and
`/serial-build:scope` asks for them up front.

**Spend means third-party spend, never Claude.** Claude Code sessions, headless ones included,
run on the owner's Claude login and bill nothing, so the driver never counts, caps or stops on
them, whatever dollar figure the CLI prints. What the budget covers is money a third party bills:
infrastructure and services a session creates (a Railway service, a database, a domain,
recurring ones included) and paid APIs it calls. A session estimates each before creating it and
records it with `next-step.sh spend <dollars> "<what>" [--per-day]`. That refuses a spend the
budget cannot cover (what is left of the order's budget, else `standing.spend_usd` for one item),
so the session parks the question instead. A per-day item counts for every day it runs until
`spend --stopped "<what>"` records its teardown. The budget is optional (`--budget`, else
`standing.spend_usd`); with none, nothing billed is pre-approved and every such spend is asked
about. The driver stops before a step once the recorded spend reaches the budget, and its last
line, `--order` and every session start name what still bills, so the owner hears of it
afterwards.

The driver runs each step as its own headless Claude Code process (`claude -p`), so each still
starts with a fresh context. (A red-lane session may also start the next plan's draft in the
background, as it does when run by hand.) Planning is pulled forward too: around every step, and
before it stops, the driver starts the plans of the next gates drafting at once, each in its own
drafting worktree and background session (`draft-ahead.sh`), as many as this Mac has room for:
a core each, two kept for the driver's own step, no more than the cores idle under the current
load, no more than the fleet's `main.safe_to_start` when `fleet status --json` gives it, and no
more than `driver.draft_ahead` when the config sets one (`0` is off). It takes the next gates in
roadmap order that have no plan and no draft (with lanes on, those whose dependencies will be
met soonest). When none is left it writes the next one-line Later gate out ahead the same way,
one at a time, since writing a gate out changes the roadmap every checkout shares, and brings
its commit into the project between steps. None of this approves anything: a draft made ahead
goes to the owner (or their standing order, or `autonomy.plans`) as any draft does, with one
review pass on what changed since it was cut, and a gate whose `Depends on:` has not shipped
still waits. Before every step it asks `next-step.sh`, which reads the ledger
and says what is next and whether the owner is needed. It stops for a plan to approve, a demo
to run, or a question a builder parked because only the owner can answer it. A builder is
told to park such a question and never to guess; that is an instruction, so the driver also
checks after every build, and holds for the owner if the session changed the approved plan
beyond ticking tasks or wrote a decision record, an open question, the glossary, the design, or
the roadmap, or the red lane's record. It compares with what was on disk when the session
started, and checks a session that failed as well as one that ended well. A change to what the
approved plan decides (its acceptance sentence, its `Demo by:` line or a recorded answer changed;
an attack, a proof, a task or an `(owner)` task fewer) or to the red lane's record stops everything
until the owner has read it. A change to the docs, or a build adjusting its own plan's means (a
task reworded or added, a figure recorded, a proof command replaced), holds only acceptance, like
a task marked `(owner)`: the build, the red lane
and its fixer, the demo brief and the agent demo go on while the owner is away, the driver stops
at the owner's demo, and `ship-gate.sh` refuses the owner's acceptance until they have read it
(a `Demo by: agent` gate with no order waits for them at the step `unread`). A
standing order whose brief lists a `Demo by: agent` gate ships it on its proofs anyway, and its done entry
lists those changes under "Unread when accepted", for the owner to read after the ship. The hold lists the changes the approved plan
did not order first (a new decision record whose slug the plan names, and open questions removed
that the plan names, are listed apart). Either way only a run started with `--reviewed` clears it
(a dry run never counts as that; `--reviewed --max-steps 0` clears it and runs nothing). A choice made only in
code is not seen by that check: the demo brief lists the choices the build made, so the owner
reads them before accepting. A step that moved nothing (no new commit, no task ticked) is not
paid for twice in one run, though a build that made progress may be followed by another, as a big
gate needs. A session that runs past `SB_STEP_TIMEOUT` seconds (default 7200) is stopped, and the
driver says that is why. And
when the red lane's own rule says the owner must choose (two fix rounds that still found
failures), the driver stops there instead of buying another run. Each step still names the
next command, so the loop works by hand exactly as before.

`roadmap.active` in the config (off unless set) caps how many gates are written out at once: new
work waits as a one-line gate, and one is written out only when a place is free.

## What is in the plugin

### Skills (slash commands)

| Skill | What it does | What breaks without it |
|---|---|---|
| `/serial-build:scope` | Detects whether the repository is empty, already has work, or is already set up. Asks one open round in the owner's own words, then multiple-choice rounds it drafts from the pitch. Reads the vision back in five lines for confirmation, and drafts the first gate in full plus three to six later ones in a line each. Shows the file tree it would write, each file marked new, same, append, or kept, and writes only after a yes. It never replaces an existing file the owner did not name. An existing CLAUDE.md gains a marked section once. Re-running it fills missing files from the saved answers without asking again. | A new project starts with no shared definition of done, no first demo, and a layout decided by whichever session got there first. |
| `/serial-build:gate` | Plans one gate. It reads only the decision records and open questions the gate names, and drafts tasks, a Proof block, and a "tried to break" list. It runs the adversarial reviewer on every draft (at least twice) and writes `docs/plan.md` and any new open questions on approval. With `--draft <gate>` it drafts the next gate ahead, while the current one is still in red, demo, or handoff, from a worktree outside the project (the driver starts several such drafts at once, as capacity allows); taking that draft later costs one review pass on whatever changed since, or none. The reviewer asks of every item the gate builds whether the demo or the acceptance sentence needs it; one that neither needs moves to a later gate or is kept as Supporting, with a reason, and the red lane attacks it last. | Plans carry opinions and estimates instead of tasks, contradict earlier decisions, and reach the owner with build-stopping problems a reviewer would have caught. |
| `/serial-build:intake` | Files a finding as exactly one thing: a new gate, an open question, a dated decision record, a regression, or the full write-up of the next one-line gate. A cleanup-only finding (it only repairs a shipped gate and shows the owner nothing new) is folded into the next product gate instead of paying a whole gate's fixed cost, unless it repairs the project's own check tooling: that is queued under "Tooling fixes" in the roadmap for `/serial-build:tooling-fix`, so the check code does not go back under a product gate's red lane. Long inputs are kept verbatim as decision sources. A packet (a long document already cut into verbatim parts and proposed items, from the inbox or filed into Plane) is taken in whole: its parts are checked against their hashes and filed once, each item is slotted by its target project and class, an owner-decided item becomes a decision record quoting their words without asking again, and its Plane intake items are accepted before the commit reaches main. A record written from a GitHub issue or Plane work item names it on one `Filed as:` line, the only text the mirrors take over. The formats it writes, and what a packet must hold, are in `skills/intake/references/formats.md`, which a drafting tool outside the plugin reads too. It runs the mechanical canon checks and a reviewer against the source, commits, and then gives the owner a summary of ten lines or fewer instead of a diff. It waits for the owner before committing only for a new glossary entry or a contradiction of what the owner stated. | Findings get patched into whatever doc is open, facts drift between copies, and the owner is asked to approve diffs nobody can read. |
| `/serial-build:red` | Records the gate's commit, sends the red-breaker agent at the active gate in its own clone of the repository, outside the project, with only what is on disk, and locks nothing meanwhile. Brings back only test files, names any code that moved in the project while it ran, files the agent's raw output, re-runs each finding itself, and records the findings in the plan. Then it chains the loop through fresh agents: the red-fixer fixes each kind of bug once, a delta run attacks only what the fixes changed, and the session stops for the owner only for a finding that may be wrong, a second delta run with findings (as a one-line choice: a structural change that removes the whole class, or accepting the risk), or a clean run. A partial run on finished slices can use a wait outside the repository. A run may brief only some lanes: a lane whose paths are only check tooling is skipped when the gate's last pre-push adversarial report on them approved, and the record names the skip. | Gates are proven green by the session that built them, which covers only the scenario it wrote the checks for. |
| `/serial-build:tooling-fix` | Fixes the check-tooling repairs intake queued under "Tooling fixes" in the roadmap, in one pass of their own: the red-fixer fixes each kind once in a worktree outside the project, the adversarial reviewer reviews the change (two rounds, then the owner's one-line choice), and it merges while no gate is active, or during a gate only on the owner's recorded words (`tooling-merge.sh`), after which every shipped gate's proof is re-run. | Folded into the next product gate, tooling repairs put the check code back under that gate's red lane and let a repair that keeps failing block an unrelated ship: in the source project, eleven of them were about to ride with a gate on run fencing. |
| `/serial-build:demo-brief` | Writes the owner's instructions for running the demo: what to do, what to look for, how to try to break it, and what to report back. Every fact comes from running something now, not from memory. | The owner runs the wrong thing or is told to expect the wrong result, and a pass means nothing. |
| `/serial-build:status` | Says where the project stands from `status.sh`, and on request writes a roadmap update (backlog, in flight, staged and why, in production) or a product update for users, drafted as an email only when asked. | Saying what is in production, what is waiting on staging and why, and what is being built should take one command, not an afternoon of reading. |
| `/serial-build:release` | Leads a release, agent-led: checks staging served the commit, proposes to the owner the version, the commit (the newest with no gate in flight), the gates it carries with their acceptance as release notes, and what it leaves out because it is still being built. Tags and pushes only on the owner's yes in that session; the pushed tag starts the project's release workflow, which re-checks the commit. The driver says when a release is ready after a gate ships, and never tags. | The tip of main usually holds a gate nobody has accepted yet, so "release main" would ship it. |
| `/serial-build:advance` | Starts the driver in the background and reports where it stopped. The driver runs every step that needs no owner (writing out the next gate, drafting its plan, building, the red lane, the demo brief's refresh), each in a fresh headless session, and stops for a plan to approve, a demo to run, or a question a builder parked. With `until <gate>` it takes the sticks until that gate ships, approving clean plan drafts on the way, within a budget; a gate whose approved plan says `Demo by: agent` it ships on its proofs, with or without an order. Only the owner can start it; a session never does on its own judgement. | The owner clears the context and types the next command at every step, and waits on that, not on a decision. |
| `/serial-build:doctor` | Checks a project's setup on this Mac (the config, the plugin switched on, the installed version against the published one, auto-update, the copies of the plugin's scripts its CI runs, and the fleet when the config sends work to it) through `doctor.sh`, and makes the fixes the owner picks. | A guard that silently does not fire, or a Mac left versions behind, is found by accident, weeks later. |
| `/serial-build:check-in` | The half-hourly check-in on an unattended run, scheduled by itself as `/loop 30m /serial-build:check-in` once a driver starts: stops and cuts waste first (step budgets, hung commands, whole suites CI already runs), restarts a driver stopped for an environment reason through `autostart.sh`, ships and starts what is ready, cuts process that catches nothing in one small pull request without asking, and replies in five lines. | An unattended run that stalls, or a step that costs more than it catches, goes unnoticed until someone looks. |
| `/serial-build:handoff` | Re-runs every proof in done through `run-proofs.sh`, moving a gate whose proof fails back to the roadmap. Checks the red lane's record and ships an accepted gate through the ship-gate script: on the owner's sentence, or, for a `Demo by: agent` gate, on its proofs (`--by-proof`). Records the owner's demo of a finished stage. After a ship, starts drafting the next gate's plan in the background without asking (the owner still approves the plan when it is taken), and names the next command. | "Done" stays done on faith, and the next session re-reads the whole chat to find out where things are. |

### Agents

| Agent | What it does | What breaks without it |
|---|---|---|
| `adversarial-reviewer` | Runs on Opus with read-only tools plus a shell, so it can copy the repository to a scratch folder and try the risky parts. It scores each finding: +2 minor, +5 major (the draft would fail its own checks, contradict a decision record, or not build), or +10 major improvement (it removes a class of problems). Each finding carries file:line evidence and replacement wording, and the review ends with a total and a verdict. On a second pass it is given the first pass's findings as already folded, so it hunts for new ones. It scores only what can happen in a setup the project counts: a finding that needs a setup outside the project's threat model (or, with none declared, one it would itself call contrived) is listed unscored under "For intake" and never folded. It says when a finding attacks its own earlier replacement wording, and its "Fold and approve" verdict means the fold needs no new review. | In the source project, a first draft that looked complete had four build stoppers, and a second review of an already-fixed draft found five more. Later, four late review rounds on one check found seven findings, every one on a setup the project did not use, for about 640k tokens and 50 minutes of agent time. |
| `red-breaker` | The red lane's attacker. It did not build the gate and trusts no claim that it works. It attacks neighbours (a valid input beside a broken one), boundaries, order and repetition, the environment, and the acceptance sentence taken literally. It returns failing tests with the command that reproduces each one, or "nothing found" with every attempt listed, and never writes the fix. A finding counts only when the product gives or serves a wrong answer, loses or half-writes data, breaks a floor, leaves work in a state the next run does not repair, or makes something a user depends on fail or hang. How a failure is worded (a traceback where a one-line refusal was meant), and a failure that needs a setup outside the project's threat model, get no test; they go under "For intake, not findings", which is never filed as a finding. | See `/serial-build:red`. |
| `demo-runner` | Runs a gate's demo the way a newcomer would, launched by `/serial-build:demo-brief` once the brief is refreshed, for a gate the owner demos: the brief's mechanical steps (a `Demo by: agent` gate has no brief and is accepted on its proofs, so it is never launched for one). It reads only the brief and what the product shows, never the source or the tests, has no tools that edit, and reports each step as expected against seen, pass or fail. It never says whether the gate is good. | Demos stressed gates well, but many of the owner's steps were checks a script could make; the owner's time is for what needs judgement. |
| `red-fixer` | Fixes the findings of a red run from a fresh context, launched by `/serial-build:red`. It fixes each kind of bug once, in the one place the class should be handled, with one table-driven test that enumerates the class, then spends a few minutes looking for the same fault in the rest of the repository, says what it searched and found in the fix's commit, and lists what lies outside the gate for intake. It never edits the Red section or a red test of the gate in flight, which is pinned until the gate ships; a test a fix must change, or a finding that looks wrong (including one only a setup outside the threat model can reach, or one that is only about how a failure is worded, which it does not fix), it reports instead. A shipped gate's red test is an ordinary test it may change like any other. | Each fix round patches the reported cases one by one, and the next run finds the next neighbour: in the source project, three rounds over four and a half hours before one class fix closed five findings at once. |

Each agent's file names its model. A project picks another for any of them under `agents` in its
config (`"agents": {"demo-runner": "sonnet"}`); the skills pass that pick when they launch it.

### Hooks

Each hook is a POSIX shell script. Each reads `.claude/serial-build.json` on every call, so a
config change takes effect on the next tool call with no restart. Each exits 0 silently when that
file is absent. The project may be the whole repository or a subfolder of a larger one.

**Several projects in one repository (a monorepo).** A session may start at the repository's root,
above every project, with the plugin enabled once there. The hooks find the project from the path
being worked on: the nearest folder above the edited file that holds `.claude/serial-build.json`
(for a shell command, its working folder), so each project's guards apply to that project's files
and nothing fires for files outside every project. At the end of a turn, each project with
uncommitted changes runs its own `checks.on_stop` rules, its messages under its folder's name
(`serial-build [apps/web]:`); at session start, the session is told which projects it found and
where each one's work stands, inbox included. The skills and scripts act for the project of the
working folder, so `cd` into the project's folder first, or name it with `SB_PROJECT=<folder>`.
Each project has its own red run, state, draft branches (`serial-build/<folder>/draft-<gate>`),
tooling-fix branch and release tags (`release.tag_prefix`, which `/serial-build:release` asks the
owner for in such a repository). The projects of one checkout share its commit, and that no
longer matters to a red run: the red-breaker agent works in a clone of the whole repository,
outside it, and a commit, branch, worktree or upstream made for any project while the run is out
neither voids it nor waits for it. Only a change to the attacked project's own code is named
when the run is filed (see the red lane). To keep two sessions from editing the same files, give
the second a checkout of its own:
`claude --worktree <name>` at the root starts one in `.claude/worktrees/<name>/`, on its own
branch, guarded the same way. What is not covered: a
project's own `.claude/settings.json` hooks and `.claude/rules/` load only for a session started
in its folder (that is Claude Code's behaviour, not this plugin's).

| Hook | When | What it does | What breaks without it |
|---|---|---|---|
| `guard-generated` | Before any edit or write | Refuses an edit to a file listed under `generated` and names the command that regenerates it. Also refuses Edit and Write calls on `docs/done.md`, which only the ship-gate script writes (a shell write is not seen here; the checksum on each entry catches it). Exit 2, so the session sees the reason. | A hand edit to a generated file is silently lost on the next regeneration, and "done" could be declared by whichever session holds the pen. |
| `red-fence` | Before any edit, write, or shell command | Acts only when the caller is the red-breaker agent: it refuses writes that are not in a clone `red-guard.sh` cut for it, or are outside `red.test_paths` there (measured from the project's folder in the clone), and any git command, where git is the command being run, that is not read-only (`status`, `diff`, `log`, `stash list`, `branch --show-current`, `worktree list`, and the like). It is advisory, an early stop for obvious attempts; the red lane's guarantee is the clone, the import of tests only, and the re-run of each finding in the project (see below). | The agent wastes its run on changes that never come home, or leaves a test in the project where nothing imports it. |
| `edit-checks` | After an edit or write | Runs each `checks.on_edit` rule whose paths match the edited file, such as lint, a format check, or a generator's drift check. The edited path is passed in `SB_FILE`, and a failure is fed back to the session. | A violation surfaces in review, far from the edit that caused it. |
| `stop-checks` | When the session ends its turn | Runs each `checks.on_stop` rule (usually the tests) when git shows uncommitted changes under its paths. It remembers the result for that exact set of changed files, pass or fail, so it never runs twice on an unchanged tree. A failure keeps the session working once; ending the turn again on the same files is allowed, and the next session is told at start. It never loops, and stays fast with thousands of untracked files. While a proof run holds the proof marker it runs nothing, since a proof may have the tree half-changed on purpose until it ends; a marker left by a run that died does not silence it, and the next session is told. | A session ends its turn on red tests it caused, and the next one inherits them. A failure keeps the session working only when it made one of the failing changes (its edit tools wrote the file, or the file changed since it started and no other session's edit tools wrote it), since a driver's build may be mid-task in the same checkout; a failure on another session's changes alone is reported and the turn may end. While a driver runs for the project (0.40.2), a session that is not one of its steps counts only the files its own edit tools wrote: with none, the rule is skipped, so the session watching the driver does not run the suite on the step's half-finished work at every turn end. A rule with `"unpushed": true` also counts the files of commits not yet on the remote's default branch, so a turn whose work is committed is still tested before it is pushed. |
| `touch-record` | After an Edit, Write, MultiEdit or NotebookEdit | Records, per session, each file of a project with `checks.on_stop` rules that the session's edit tools wrote, so `stop-checks` can tell this session's changes from another's. |
| `inbox-touch`, `inbox-stop` | After a tool names the inbox; when the session ends its turn | The inbox is a folder other sessions and tools drop files into, `claude_outputs/` by default, never committed. A session that touched it cannot end its turn while it still holds items; each must be moved to its home or deleted. It nags once per distinct listing and never loops. | The inbox becomes a second, unreviewed docs tree. |
| `idle-stop` | When the session ends its turn | Opt-in (`"idle": {"stop": true}`), and only in the session that runs the half-hourly check-in. When nothing is running and a gate is ready, it holds the turn once and shows the session every pending gate with what it waits for (`status.sh --ready --all`), so it starts something or says "nothing is running" with that list beside it. It counts as running a lane, a driver, a worktree whose branch is named for a gate and that changed in the last 90 minutes, and the session's own background agents, whatever those are doing. It cannot see work on another machine or in a clone, nor tell a background build from a watcher, so a turn left with only a background shell command is held once too. Never twice in 20 minutes on the same list; never in a subagent, a driver's session or one that is building a gate. | One gate waiting on the owner reads as "nothing can be built" while others are ready. |
| `session-start` | Session start | Tells the new session the active gate, or the next one to plan or write out; anything the plan says to ask first; what waits in the inbox; a finished stage whose demo the owner still owes; and a red run that is out. Once per project it also says that red tests of gates already shipped are ordinary tests now. It also reports a config that does not parse, which would otherwise switch every hook off without a word, and says "restart to pick up serial-build X" when the session loaded an older plugin than the one installed for the project (a resumed or compacted session started before an update). | Each session re-derives where the work stands. |

Hook state (inbox markers, the fingerprint of the last test run, the red lane's snapshot and the
clones its agents work in) lives in the system temp folder, keyed by project, never in your
repository. A reboot costs one re-run of the tests, and any red run that was out at the time:
drop it with `red-guard.sh abort` and run it again.

### Scripts the skills call

All live in the plugin's `scripts/` folder and run with `sh` from the project root, or any
folder inside the project. Run from above it, they act for the project `SB_PROJECT` names.

| Script | What it does |
|---|---|
| `run-proofs.sh` | The handoff's audit. Re-runs every Proof command in `docs/done.md` and reports each result (`Manual:` entries as not re-run), names any proof that left the tree changed, and exits 1 when one fails, printing the `--regress` command to run. It holds the proof marker while it runs (as `ship-gate.sh` does while it runs proofs), so the stop hook waits instead of testing a half-changed tree; a second run refuses while one is live. `--clear` removes the marker a run left when it died. With `proofs.jobs` in the config (a number, or `"auto"` for as many as this machine's idle cores and free memory allow) it runs that many distinct commands at once and prints the same report, in the same order, once all have run; absent, one at a time. `--plan` also runs the proofs of the gate in flight (its plan's Proof block and the red findings' reproduce commands the suite does not already run) and, when they pass on a committed tree, records that pass in the temp folder for the exact commit, command list and tree, so `ship-gate.sh` does not run them a second time; only a pass is ever recorded, and each `--plan` run replaces it. |
| `ship-gate.sh` | The only writer of `docs/done.md`. Shipping a gate releases its red tests (`red-pins.sh release`): pinned until then, ordinary tests from then on. `ship-gate.sh <gate> --accepted "<owner's words>"` refuses unless the plan is that gate's, the red record is clear, each kind of finding fixed has its `Elsewhere (red-<slug>): ...` line in a commit (where else in the repository the same fault was looked for; only that the line is there is checked, and runs filed before 0.42.0 owe none), every proof passes (run now, or passed under `run-proofs.sh --plan` on this same commit, command list and tree), and `next-step.sh` says the gate waits on the owner's acceptance (built, attacked, briefed, the agent's run of the brief passed) or, for a `Demo by: agent` gate, that it is accepted on its proofs (the step `accept`): words that name a standing order or `Demo by: agent` ship it only there, with exactly the words `next-step.sh` gives. So no session ships a gate by calling it directly. A red finding's reproduce command that only runs the finding's own test file with `red.test_command` (the file under `red.test_paths`) is not written into the entry, since the suite runs it. Each `Taken:` line of the plan (a recommendation the driver took at the plan's approval under a standing order, which the owner did not answer) is copied into the entry, after the accepting words. The last gate of a stage gets "Stage demo owed:" in its entry, and `--stage-demo "<stage>" --accepted "<owner's words>"` records the owner's demo of that stage as an entry of its own, citing the brief filed as the decision source `stage-demo-<stage>-<date>`; that entry is the stage's, not a gate (`gate-items.sh` shows it on the stage's item, and `release-check.sh` counts it for nothing). When the code changed after the demo was verified (a fix made during the owner's demo), it names what changed (`next-step.sh drift`) and `/serial-build:handoff` re-verifies it (the red lane on what changed where its record is stale, the brief, the agent's run) and ships on the sentence already given, asking the owner again only if a check fails; the edit hook notes such a change once, as it is made. It then writes the done entry with its checksum, removes the gate from the roadmap, files the plan verbatim as the decision source `plan-<gate>-<date>` (so a shipped gate's tasks, demo brief, and red record stay readable), and removes `docs/plan.md`. Where the config has `score.command` (a command that measures the running product, such as a scored run over a fixed list of real cases), it runs that command last, records the number it prints in the entry as a `Score:` line, and refuses a ship that would record a lower number than the newest entry carrying one, unless `--lower-score "<owner's words>"` allows that one ship; with no command configured it scores and compares nothing. `--regress <gate> --failed "<output>"` moves a shipped gate whose proof fails back to the top of the roadmap. `--demote <red-slug> --owner-said "<words>"` records, in its own commit, the owner's judgement that a red finding is not a real failure. `--retire-proof <gate> "<command>" --decision <slug> --owner-said "<words>"` removes one proof command from a shipped gate, citing a committed decision record that names every test file the command runs, filing the old entry, rewriting the checksum, and committing; it never retires a gate's last proof or one that fails now. `--replace-proof <gate> --old "<command>" [--old ...] --new "<command>" --decision <slug> --owner-said "<words>"` replaces one or more of a shipped gate's proof commands with one new command, where the first stood (single-file test runs merged into one call, a slow check swapped for a cheaper one): every old command and the new one must pass now, the record must name each red test the old commands run that the new one does not, and the entry gets a `Replaced:` line, a new checksum and a commit, with the old entry filed. |
| `gate-items.sh` | The ledger as a list of items an issue tracker can mirror, so stages and gates show up as issues (stages as parents, gates as their sub-issues, `Depends on` as blocked-by links) without anyone copying them by hand. It prints one JSON object per line, per stage and per gate: a stable `key` (`stage:<slug>`, `gate:<slug>`), `state` (`planned` for a one-line Later gate, `ready` once written out, `active` while `docs/plan.md` is for it, `shipped` once in `docs/done.md`), `parent`, `depends_on`, the acceptance sentence, links to the plan (live, or as shipped) and to the design and architecture docs, and the gate's text as the body (a Later gate's body is its line, plus the `Filed as:` line indented under it, at column 0 after a blank line). It reads only and keeps no state: the repository stays the one source of truth, and nothing is read back from the tracker. Its output is the same bytes for the same ledger, so a projector that compares before writing makes no writes on a second run. `--install` copies it into the project as `scripts/serial-build/gate-items.sh`, because the projector runs where this plugin is not installed (GitHub Actions); `/serial-build:scope` does this, and session start says when the copy differs from the plugin's. The projector itself (the upsert into GitHub, its markers and labels) belongs to the greenfield scaffold; with no projector the copy is an unused file. Done entries name the stage a gate shipped from, so a shipped gate keeps its parent. The done entry that records the owner's demo of a whole stage is not a gate and makes no item: the stage's own item carries it (their words, who they are, the date, and the entry at the end of the body), and a ledger with no such entry prints the bytes it always did. |
| `release-prefix.sh` | Which tags are this project's releases: `<release.tag_prefix>v*`, plain `v*` when unset, and the newest one. In a repository holding other projects, it exits 3 until the prefix is set, with the question for the owner, so two projects never count versions on from each other's tags. `release-check.sh` and `gate-items.sh` read the same field, so their copies in GitHub Actions see only this project's tags. |
| `release-check.sh` | What can be released now. Gates are accepted on staging after their code is on main, so the tip of main usually holds a gate still being built; the release is the newest commit with no gate in flight (no `docs/plan.md`), where everything was accepted. `release-check.sh <previous-tag or none>` prints that `commit:`, the proposed `version:` (minor step for a new gate, patch step when only regression fixes shipped), and release notes, one section per gate shipped since the tag (summary, date, who accepted it, their words). `--at <tag>` checks a given commit instead (the release workflow, on the pushed tag) and refuses one with a gate in flight; `--commit` prints only the commit. An entry that records the owner's demo of a stage is not a gate: it is checked like the others, but raises no version number and has no section in the notes. Exit 1 refuses, naming each reason (a done entry with no ship-gate checksum, one that no longer matches, or no Accepted line); 3 means nothing to release. Like `gate-items.sh`, `--install` copies it into the project's `scripts/serial-build/`, because a release workflow runs in GitHub Actions where the plugin is not installed. |
| `status.sh` | Where everything stands, in the four places an update asks about: in production (by release), staged (accepted on staging, not in production, and why: no release yet, or tagged and not promoted), in flight (and its step: being built, attacked, or in its demo), and the backlog, then open questions, what is billing, and a finished stage whose demo the owner still owes. It reads the same item list the mirrors show, with `release.production` telling staging from production, in seconds. `status.sh --ready` (`--all` for every project of the repository) says instead what could be worked on now: one line of counts, then each pending gate, written out or one line, as running, ready, waiting on a gate, on the owner or on an open question, held, or not saying, read from its own text. |
| `next-step.sh` | What is next, and whether the owner is needed for it, read from the ledger: the gate, the step (each is listed at the top of `next-step.sh`), why, the command that takes it, and what to ask the owner. Exit 0 for a step that needs no owner, 2 when the owner is needed, 3 when nothing is left to run. `park "<question>"` records a question only the owner can answer as an "Ask first:" line at the top of the plan and commits it; `answer "<the owner's words>"` records their answer verbatim and commits it; `mark-brief` records the commit the demo brief was refreshed on, and the brief counts as fresh until a file outside `docs/` changes or appears; `mark-agent-demo passed|failed` records, under `## Agent demo`, how the demo-runner's run on that same code ended (a failed run stops for the owner as `agent-demo-failed`: a wrong brief or a wrong product). A plan line `Demo by: agent` removes the demo steps: once the red lane is clear the step is `accept`, with no owner, and the gate ships when every command in its Proof block passes (`proof-missing` when that block is empty, `unread` when a build's change to the docs waits on the owner and no standing order covers the gate; both marks refuse such a plan). A finished stage whose demo the owner owes is the step `stage-demo` only where the owner is needed anyway (a plan to approve) or nothing is left to run, and never under a standing order; everywhere else the step carries it on an `owed:` line, and `next-step.sh owed` prints it. Only the plan's top block, before its first `## ` section, holds its tasks and parked questions, so a checklist in the demo brief is neither. A task is a list item (`-`, `*`, `+`, or numbered, indented or not) opening with a checkbox, read the same way by every script; the canon check flags a line that looks like a task but is not one, which would otherwise be skipped and let the driver take the gate for built. A task written `- [ ] (owner) ...` is one only a person can do: it does not hold the build, the red lane or the demo brief, and stops for the owner (`owner-task`) only before acceptance. |
| `advance.sh` | The driver. Asks `next-step.sh` (or the project's own step command, `driver.next` in the config, for a project with its own roadmap layout and gate commands), runs the step in its own headless session (`claude -p`), and repeats until the owner is needed (exit 2), nothing is left (exit 0), or the ledger calls for a step this run already ran, a session failed, a draft session ended without saving, or the step limit was reached (exit 1): `--max-steps` when given, else 12 steps for a plain run and none under a standing order. `--dry-run` prints the first step and runs nothing. A new file nobody committed never stops it: it goes to the commit step, whose session commits it when it is the gate's work; what that session leaves, and anything in the inbox, is left untracked where it is (never deleted, moved or ignored), recorded so that no script counts it as uncommitted work again until git tracks it, and named in the run's last line (`--left` prints the record). After a build or commit session, whether or not it ended well, it records a hold, naming each thing, when the session changed what only the owner decides, compared with what was on disk when it started: the approved plan beyond ticking and parking a question, the red lane's record, a decision record, an open question, the glossary, the design, or the roadmap. A change to what the approved plan decides (its acceptance sentence, `Demo by:` line or a recorded answer changed; an attack, a proof, a task or an `(owner)` task fewer), any change to the plan's top block by a session other than a build or commit, a change to the red lane's record, or any change under a project's own step command, stops it for the owner (exit 2) and it runs nothing more; a change to the docs, or a build's other adjustment of its own plan (a task reworded or added, a figure, a proof command replaced), holds only acceptance, so the build, commit, red, demo-brief, agent-demo and order-accept steps go on and it stops for the owner (exit 2) at the first other step, while `ship-gate.sh` refuses the owner's own acceptance; a `Demo by: agent` gate the order's brief lists ships on its proofs with the held changes listed in its done entry ("Unread when accepted"), which lifts the hold. The hold lists the changes the approved plan did not order before those it did, and under them which commits since the step began changed each file (or that it has changes not committed). A step that is not a build or a commit is checked on the plan's top block alone, which is judged as a build's change to it would be. Only a run started with `--reviewed`, which says the owner has read the change, clears it; that hold is kept in the repository's shared `.git` folder, so it outlives a reboot and is the same whichever path reaches the project, and a dry run never clears it. A plan draft another session started and has not saved is reported with exit 0 and the command that drops it; one the driver itself started ahead (`draft-ahead.sh`) is waited for instead. Around every step it drafts the plans of the next gates ahead in the background, as many at once as the measured capacity allows under `driver.draft_ahead`, and writes one-line Later gates out ahead one at a time; these sessions are not steps and never approve anything. `SB_CLAUDE_ARGS` holds extra arguments for every headless run: a headless session cannot answer a permission prompt, so say there how they are settled (for example `--permission-mode acceptEdits --permission-prompts none`). `SB_NOTIFY`, when set, tells the owner when it stops for them: `SB_NOTIFY=github` comments the question on the gate's open GitHub issue (the one the issue mirror titles `<gate>: ...`), so GitHub notifies them wherever they read it; any other value is a command run with `SB_GATE`, `SB_STEP`, and `SB_ASK` in its environment; unset, the stop is only printed. Each session's output is kept as its own log in the temp folder, named for the run and the step, and one line per step says what the session used (turns, minutes, tokens by model, subagents included), also appended to `usage.tsv` beside the logs (the minutes are the step's wall time, by the driver's clock; rows written by earlier versions hold the session's own reported duration, which can be much shorter, so times from before and after the upgrade are not like for like): a measure for tuning, never a cost, and nothing counts or caps it. Before a step that ships a gate on its proofs (`accept`), it runs `run-proofs.sh --plan` itself, with no model, and gives the session the result, so no session waits turn after turn on a proof run. Each session's Bash tool may run a command in the foreground for up to an hour (`BASH_DEFAULT_TIMEOUT_MS`) and up to the step limit less ten minutes when it asks (`BASH_MAX_TIMEOUT_MS`), so a test suite is not moved to the background and polled; the owner's own values of those stand. Optional config keys under `driver` set each step's model (`models`), the only MCP servers its sessions load (`mcp_config`), and a command the build runs after each task to test only what it touched (`touched_tests`); see the config reference. |
| `time-report.sh` | Where the drivers' time went, in about twenty plain lines: total driver time and tokens against the period before, time by kind of step (largest first, with each one's share), the gates that took longest, the stops for the owner and how long each sat before a driver ran again, and the red lane's runs dated in the period with their recorded cost; it ends with the one biggest cost and a sentence on what would cut it most, picked by fixed rules from those numbers and the config. It reads every `usage.tsv` the driver wrote for the project, the main checkout's and each lane's (found where `lane.sh` puts them), and the `Red run:` lines of the plans and of the plans filed as decision sources, each run once. `--days N` sets the period (default 7), `--json` prints the figures for machines, `--brief` one paragraph. The driver prints that paragraph itself when it stops for the owner or with nothing left, at most once a day per checkout, and writes each stop for the owner to `stops.tsv` beside its logs; stops from before that were never written down, and the report says so. The logs are in the temp folder `TMPDIR` names, so a shell with another `TMPDIR` (a sandboxed one) finds none and says so. |
| `tooling-merge.sh` | Whether a finished tooling-fix pass may merge, and the merge. `check [<branch>]` passes when no gate is active; while `docs/plan.md` exists it refuses unless the owner's words allowing a merge during that gate are recorded (`allow --said "<their words>"`, kept beside the standing order and ended when the gate ships; `withdraw` takes it back). Recorded or not, it refuses a merge while a red run is out and the branch changes code that run is attacking (a tracked file, outside `docs/` and the test paths, of the project whose run it is: nothing would void the run, but it would be filed as a partial run and the gate would pay for a second one, so the merge waits for the filing; a branch that changes only docs, tests or another folder merges while the run is out), and during a gate while the project has uncommitted work or when the branch changes the gate's plan, the done ledger, the red lane's filed output or a test its red record pins. `merge "<message>" [<branch>]` makes the check and merges with `--no-ff`; a merge during a gate carries the owner's words in its commit message (`During-Gate: ...`). |
| `red-status.sh` | Whether the red lane's record lets the gate ship (see below). `--record` checks only that an uncommitted record is well formed, before it is committed. It remembers its verdict for the exact tree (commit, plan, and uncommitted files), so a second ask on an unchanged tree does not re-run every reproduce command; `--fresh` re-runs, and ship-gate always passes it. With `proofs.ci_tests` set, a finding whose recorded test the CI ran green on this exact commit is not run again. |
| `red-pack.sh` | The breaker's context pack, generated: the files changed since the plan, the full changed source in a lane's slice, and the test fixtures it can reuse. `--out PATH` writes it to a file outside the project. |
| `red-brief.sh` | Cuts the breaker's clone (`red-guard.sh clone`) and writes its whole brief into a folder outside the project with its pack beside it, so the agent is briefed with one line ("Read <brief> and follow it") instead of a retyped pack: where the agent works, the gate, what counts as a finding (a wrong answer, lost or half-written data, a broken floor, a state the next run does not repair, a read someone depends on failing or hanging, and never how a failure is worded; then the project's threat model, copied in, which adds to or narrows that; it refuses while `threat_model` names nothing it can read), the attack order (the acceptance sentence's surface first, Supporting items after), the minimum, the run's mode (`--delta`, `--partial`), the lane, and the report form red-file.sh reads. |
| `red-file.sh` | Everything mechanical after the red-breaker agents return, in one call: compare the project with the commit the run was cut from, import the tests from every clone of the run, file the raw output, re-run each finding's reproduce command, and append the run (with its cost) to the plan's Red section. It takes one output per lane that ran, which may be fewer than the config's lanes; `--skipped "<lane>: <why>"` names each lane not briefed on the run line, with the reason in the filed source, and refuses a lane the config does not have. It records each finding's kind and the commit the run is a verdict on ("Cut from"), lists items the agents put under "For intake, not findings" without filing them, marks delta and partial runs, names the project's tracked files that moved while the run was out (a first run is then filed as a partial run, never voided), and says STOP on the second delta run with findings. It refuses, with nothing recorded, rather than lose a finding: a finding line or heading it cannot read, tests that came back with a report naming no finding, a finding whose test is missing, or a reproduce command that changes a tracked file that is not a test. Only two lanes writing the same test file void a run; a void records nothing, prints the salvage command, and is written above the next run's line. |
| `red-skip.sh` | The red lane's thresholds (`red.thresholds` and `red.delta_paths` in the config, each off unless set), which spare a run that could find nothing: no red run for a gate whose own commits touch no product code (`no-change`); no further run after one that found nothing while product code has not changed since (`clean-run`; when it has, a delta run on what moved); no delta run when the fixes touch none of the shared paths (`delta`); no delta run once every kind found was fixed across the repository, each with its Elsewhere line (`class-fix`, from `red.thresholds.class_fix_ends`); and the lanes whose paths the gate does not touch, for `red-file.sh --skipped` (`lanes`). `--write` records the skip as a `Red skipped:` line and commits it; `next-step.sh` does that itself for the first two. `red-status.sh` checks each skip's reason again every time it runs, so a skip stops counting once the code it rested on changes, and the done entry lists it. |
| `red-repin.sh` | Re-records red tests of the gate in flight that a fix had to change, only if each changed test still fails on the commit from before the fix. Several findings judged by one confirmation are re-pinned all or none, in one commit. |
| `red-pins.sh` | Which test files are pinned, answered by code: a red test is pinned from the moment its finding is filed until its gate ships. `list` names the pinned tests of the gate in flight; `check <path>...` exits 1 for one that is pinned and says whose test a released one was; `release <gate>` is what `ship-gate.sh` runs; `migrate` runs once per project (from session start and the red snapshot) to say that red tests of already-shipped gates are ordinary tests now and to name any line of the project's own instructions that still says otherwise. |
| `red-guard.sh` | `snapshot` records the commit a red run is a verdict on (it refuses uncommitted work) and locks nothing. `clone [name]` cuts one agent's clone of the whole repository at that commit, outside the project, with no remote, copies the ignored files `.worktreeinclude` names and links the `worktree.symlinkDirectories` folders, and prints the project's folder inside it. `verify` lists the project's tracked files, outside `docs/` and the test paths, that differ from that commit; it voids nothing and never looks at an untracked or ignored file. `abort` drops a run and its clones. |
| `red-import.sh` | Copies home only the test files the red-breaker agents created or changed in their clones (one per lane), then deletes the clones. A tracked file an agent changed outside the test paths, or a test it deleted, is left there and listed; caches and ignored files are never looked at. Two lanes writing the same test file void the run, and a test changed in the project since the cut is not overwritten. It runs the project's on-edit rules (a formatter) on each imported test before it is fingerprinted. `--quarantine DIR` instead salvages a voided run's tests into a folder outside the project, recording nothing. |
| `lane.sh` | One gate in a clone of origin of its own, outside the repository, with the driver working on that gate alone (`SB_GATE`); see "Several gates in flight". |
| `lanes.sh` | The scheduler over `lane.sh`: a lane for every written-out gate that is ready on origin, the next as each ships, for one project or (`--all`) every project of a repository. |
| `plan-draft.sh` | The next gate's plan drafted ahead, on its own branch in a worktree outside the project: `start`, `save` (records the commit it was reviewed against), `status`, `delta` (what it depends on that changed since: its roadmap section, the files it names, the standing docs and decision records), `take`, and `drop`. |
| `draft-ahead.sh` | Plans pulled forward: `slots` (how many drafting sessions this Mac can take now, from its cores, its load, the fleet's `main.safe_to_start` and `driver.draft_ahead`), `next` (the gates it would take: written-out gates with no plan and no draft in roadmap order, or with lanes on by how soon their dependencies are met; else the next one-line Later gate), `launch` (starts that many drafts, each through `plan-draft.sh start` in a background headless session, or one write-out ahead in a worktree of its own when no gate is left to draft), `land` (reports saved drafts, drops a draft session that saved nothing, and cherry-picks a write-out's docs-only commit into the project when it applies), `wait <gate>` and `status`. The driver runs it around every step. |
| `check-canon.sh` | The mechanical docs checks: every gate has every section, every reference resolves, no dates or file paths in the standing docs, decision records complete, every done entry as ship-gate wrote it, glossary additions named for approval; an active plan that says `Demo by: agent` with no command in its Proof block fails. |
| `check-config.sh` | Validates a config and says in plain words what each hook will do with it. Run it when a guard seems not to fire. |
| `short-lane.sh` | Whether a gate may take the short lane (one red run, no demo), decided from the files it touches against `short_lane` in the config: `--plan <plan file>` reads the plan's `Touches:` list, `--diff [<base>]` what the gate's own commits changed. Prints `lane: short` or `lane: full`, why in one sentence, and one line per file. Exit 0 short, 3 full. `next-step.sh` runs it; no session decides a lane. |
| `ledger.sh` | Where this project keeps its ledger, for a session about to read or write it: `layout` (`single` or `files`), `paths [<gate>]` (each part's path and how it is written), `path <part> [<name>]`, and `show roadmap\|plan\|done\|open` (that part as one text, whichever layout holds it). See "The ledger as one file per gate" below. |
| `ledger-migrate.sh` | Moves a ledger from one file each to one file per gate and per question, in one commit, and only if `gate-items.sh` prints the same bytes before and after. `--dry-run` reports and puts everything back; `--prune` clears the lines of shipped gates from the roadmap's index. |

## The per-project config: `.claude/serial-build.json`

This one file opts a project in. It sits in `.claude/` beside Claude Code's own project settings,
is committed so every clone gets the same guards, and is plain JSON. The hooks read it with a
small awk parser shipped in the plugin, so no jq or python is needed: jq is not installed on a
stock Mac or Linux, and on a fresh Mac `python3` opens an installer dialog.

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

Two optional keys change what a gate goes through: `short_lane` (below) lets a gate that only adds
along lines the project has drawn skip the demo and all but one red run, and `score.command` makes
every ship measure the running product and record the number, which may then only improve.
A third, `lanes` (below, "Several gates in flight"), lets more than one gate be in flight at once.

Every field, what it means and which script reads it is in one place:
[`plugins/serial-build/skills/scope/references/config.md`](plugins/serial-build/skills/scope/references/config.md).
`owner.name` is the only required field besides `version`; `red.test_paths` is required before the
red lane will run, so before any gate can ship.

Patterns are relative to the project root. Only `*` is a wildcard, and it also crosses `/`; `**`
and `**/` mean the same as `*`. So `src/**` matches everything under `src/`, and `**/*.test.ts`
matches a test file at any depth. `[`, `]`, and `?` match themselves, so a route file such as
`app/[id].ts` can be listed exactly as it is named.

## The ledger as one file per gate

By default the ledger is four files: `docs/roadmap.md` (every pending gate), `docs/plan.md` (the
gate in flight), `docs/done.md` (every shipped gate) and `docs/open.md` (every open question).
That is the simplest thing to read, and it has two costs that grow with the project. Every session
that touches one gate reads, and every branch that touches one gate edits, a file that holds all of
them: on one real project the roadmap had grown to 242 KB, with five of its seven written-out
gates over 20 KB each.

A project can instead keep one file per gate and per question. `"ledger": {"layout": "files"}` in
the config switches it on, and `ledger-migrate.sh` is the way in:

| Path | Holds |
|---|---|
| `docs/roadmap.md` | The index: the stages with their goals, and under each stage's `Later:` list one `- <gate>: <sentence>` line per pending gate, in order. Tooling fixes stay a section here. |
| `docs/roadmap/<gate>.md` | A gate written out in full, opening `# <gate>`. Its line stays in the index, which gives it its stage and its place. |
| `docs/plan/<gate>.md` | The plan of a gate in flight: what the owner approved, and nothing a script writes. |
| `docs/plan/<gate>.demo.md`, `<gate>.red.md` | That plan's `## Demo brief` and `## Agent demo` sections, and its `## Red` record. |
| `docs/done/<gate>.md` | A shipped gate's entry, written by `ship-gate.sh` only. |
| `docs/open/<slug>.md` | One open question, opening `# <slug>`. Answered, the file is deleted. |
| `docs/done.md`, `docs/open.md` | Their headers. They stay so their history and every link to them stay good. |
| `docs/done/ORDER`, `docs/open/ORDER` | The order the migration found. An entry not listed sorts after them. |

What it buys: a session reads the one gate it works on (a written-out gate and a plan are capped
at 12,000 bytes, `ledger.gate_bytes`; `check-canon.sh` refuses a new or grown one over the cap and
only reports one that was already larger); two branches that each plan, attack or ship a different
gate edit no file in common, since `ship-gate.sh` writes only the shipped gate's files and leaves
its line in the index for `ledger-migrate.sh --prune` to clear on the default branch; and more
than one plan can exist, which is what several gates in flight needs (`SB_GATE=<gate>` tells a
script which one a checkout works on; with several and none named, `next-step.sh` refuses).

What it costs: the roadmap is no longer one file to scroll. `ledger.sh show roadmap` prints it as
one text, and `ledger.sh paths` says where each part is and how it is written; session start says
so in a project that uses this layout, and every skill reads its `docs/plan.md` as the path
`ledger.sh` gives.

Moving a project over, from its root, on the default branch, with no gate in flight:

```
sh <plugin>/scripts/gate-items.sh --install . && sh <plugin>/scripts/release-check.sh --install .   # only if scripts/serial-build/ holds copies; commit them
sh <plugin>/scripts/ledger-migrate.sh --dry-run    # says what would move, changes nothing
sh <plugin>/scripts/ledger-migrate.sh              # moves it, in one commit
```

The migration cannot finish unless `gate-items.sh` prints byte-identical items before and after
(with and without `--releases`, and with `--production` where the config names a production ref),
so the issue mirrors built on it have nothing to rewrite; on any difference it puts `docs/` and
the config back and names the first item that differs. It refuses while a gate is in flight (the
red lane's record is checked against the history of the plan's path), while `docs/` has
uncommitted changes, while the canon check fails, and while the project's own copies of
`gate-items.sh` or `release-check.sh` are older than the plugin's (an older copy would read the
migrated ledger as holding nothing shipped). A gate already over the cap is moved as it is. A
branch cut before the migration that adds a gate, an entry or a question the old way still reads
correctly once merged, and running the migration again moves only that. Afterwards, change the
project's own text wherever it names the four files (its `CLAUDE.md`, its rules, any size check
on `docs/`).

## The short lane

Most of what the loop costs is the same for every gate: up to three plan reviews, a demo run by
the builder, a red lane of several breakers with a fix and re-attack loop, a demo brief, a
newcomer agent's run of it, the owner's demo. That is the right price for a gate that changes
code other gates run through. It is too much for one that only adds along lines already drawn: a
declaration, a new adapter, new tables, their tests. A project may draw a short lane for those:

```json
"short_lane": {
  "full":  [ {"paths": ["src/*/kernel/**", "src/*/flows/**", "src/*/boot.py"]},
             {"paths": ["migrations/**", "src/*/*/store.py"], "when": "existing"} ],
  "allow": [ {"class": "declarations", "paths": ["sources/**", "products/**"]},
             {"class": "adapter", "paths": ["src/*/adapters/**"], "when": "new"},
             {"class": "tables",  "paths": ["migrations/**"], "when": "new"},
             {"class": "tests",   "paths": ["tests/**"], "when": "new"} ],
  "red_lane": "product"
}
```

A script decides whether a gate is in it, never a session. `short-lane.sh` judges each file the
gate touches, the first rule that fits deciding: a file under `docs/` or a generated one is
passed over; one that fits a `full` entry takes the full loop; so does a deleted one; one that
fits an `allow` entry is short; anything else takes the full loop. `"when": "new"` limits an
entry to files the gate adds, `"existing"` to files already there. The gate is short only when
at least one file counted and none takes the full loop. With no `short_lane` in the config,
every gate is full.

It is asked three times. At planning, on the plan's `Touches:` list (`- new <path>`,
`- edit <path>`): the answer goes into the plan as its `Lane:` line, which the owner approves
with the plan. Before the red lane, and again before the gate is accepted, on what the gate's
own commits really changed (a merge from another branch is not the gate's). A gate whose diff
is no longer short is moved to the full lane then: `next-step.sh` rewrites the line to
`Lane: full (promoted at <commit>: <why>)` and commits it. Nothing moves a gate the other way.

| | Full lane | Short lane |
|---|---|---|
| Plan review | up to two passes (`review.passes`) | one pass, folded once |
| Builder's demo run and brief draft | a task of the plan | not in the plan |
| Roadmap `Demo:` with `Break it:` | required | `Demo: none (short lane)` |
| Red lane | every lane, then fix and re-attack | one breaker on what the gate added (`red-brief.sh --short`), then the fix; no re-attack |
| Demo brief, newcomer run, owner's demo | per `Demo by:` | none |
| Proofs, red record clear, `ship-gate.sh` | kept | kept; the done entry gains `Lane: short (...)` |
| Under a standing order | a plan with no demo is approved only if the order brief listed the gate | approved, and accepted on its proofs, listed or not |

A gate moved to the full lane after it was built does not get the plan reviews back. It does get
the full red lane (`red-status.sh` no longer accepts the short run) and the owner's demo. A
short gate is still shown in its stage's one demo by the owner.

## No stop at a plan, no demo per gate

**Unattended is the default (0.40.0).** The session that approves a plan starts the driver itself,
detached, through `scripts/autostart.sh`: it waits while `fleet status --can-start` says this Mac
is too loaded, refuses a second driver for the same project (the driver keeps its pid in the
state folder), and the session then schedules `/loop 30m /serial-build:check-in`. A loop lasts only
as long as its session, so a session that starts while a driver runs is told to schedule the
check-in again. `"driver": {"autostart": false}` turns it off. New projects are scoped with
`"autonomy": {"plans": "reviewed", "demos": "run", "hold_review": "agent"}`: under `demos: "run"`
the demo-runner agent runs each gate's whole demo, break step included, in the owner's place, and a
passed run accepts the gate. A failed agent demo still stops the driver.

Two keys settle for every gate what a standing order and its brief settle gate by gate. They
are the owner's to set, in the project's config:

```json
"autonomy": { "plans": "reviewed", "demos": "agent" }
```

`"plans": "reviewed"`: a plan is approved when its adversarial review is done (its draft is
saved), it has no "Ask first" line, and every question it raises carries a recommendation, none
marked `Owner only`. Each is taken on its recommendation and recorded as taken, a `Taken:` line
in the plan and in `advance.sh --taken`, for the owner to overrule through intake. No order is
needed. `"demos": "agent"`: every draft says `Demo by: agent`, the reviewer does not hand that
back as the owner's choice, and the gate ships on a clear red record and a passing Proof block,
its done entry naming the setting; the owner demos a finished stage. The red lane runs on every
gate as before. What still stops a driver: a question with no recommendation or marked `Owner
only` (spend beyond the budget, something destroyed that cannot be undone, a floor), a parked
question, a task only a person can do (`(owner)`), the red lane's stop after two fix rounds, a
plan with no proof command, a build's change to what its approved plan decides, and recorded
spend at the budget.

`"autonomy": {"hold": ["project-spec.toml", "docs/glossary.md", ".claude/rules/**"]}` names the
files only the owner changes, by the patterns `red.test_paths` uses. A change to one by any
step the driver runs stops the driver at once, and nothing runs or ships until the owner has read it
and started the driver with `--reviewed`, whatever a standing order or the two keys above let
through. Without the list such a file is not watched, and under `autonomy.demos` a gate ships
past a build's change to a decision record or the glossary, listing it under "Unread when
accepted": name there what must never ship unread.

`"autonomy": {"hold_review": "agent"}` lets an adversarial review stand in for the owner's read.
When a step leaves a hold, the driver starts a session that runs the adversarial reviewer on the
held change (from the commit before the step that made it). On "Approve as is", or "Fold and
approve" with the fold committed, the hold is cleared and the driver goes on; each clearing is a
line in the driver's `hold-reviews.tsv`, with its log. The hold stays for the owner when the
verdict is "Fold and review again", or the review names spend beyond the standing approvals,
something destroyed that cannot be put back, a floor or an `Owner only` question, or a new
noun, adapter, surface or external. A change to the red lane's record or to a recorded answer
is never cleared this way.

## Several gates in flight

By default one gate is in flight at a time, and the next is the roadmap's first. A project that
adds a `lanes` object to its config (in the files layout, where a ship edits no file two gates
share) may have several:

```json
"ledger": { "layout": "files" },
"lanes": {}
```

**What a gate waits for.** A gate starts only when every gate it depends on has shipped. What
it depends on is read strictly from the `Depends on:` paragraph of its written-out section: the
first sentence only, with whatever stands in parentheses dropped, and of the words left those
that are gates of the project. So `` Depends on: `place-reads` (the read service), and through
it `releases-durable`. Not `dated-captures`. `` names two gates, and `none` names nothing.
`check-canon.sh` notes a gate named after the first sentence, since it is read as prose. A gate
in flight does not count as shipped: its work is not accepted and may still change under its own
red lane. Until its dependencies have shipped, `next-step.sh` gives the step `waits` (no owner,
nothing to run) at the two points where a gate starts, approving its plan and building an
approved one. Writing the gate out and drafting its plan ahead go on meanwhile.

**Which gate a checkout works on.** `SB_GATE=<gate>` says it, to every script and to the
driver: one of the gates in flight there, or a pending gate that has no plan there yet, wherever
it stands in the roadmap. `next-step.sh` then names that gate's step and no other gate's (its
write-out, its draft, its approval, its build, its red lane, its ship), and nothing to run once
it has shipped.

**A lane** is one gate in a clone of its own. `sh scripts/lane.sh <gate>`, from the project,
clones the repository's origin into `<lanes>/<gate>` (the folder beside the repository named
after it with `-lanes`, or `SB_LANES`, or `lanes.dir`; `<lanes>/<project folder>/<gate>` for a
project in a subfolder), keeps macOS's Spotlight out of it (`.metadata_never_index`), sets the clone up once (`lanes.setup` when the config names it, else
the files `.worktreeinclude` names and the folders `worktree.symlinkDirectories` names), and
runs the driver there with `SB_GATE` set, passing on the arguments after `--`
(`-- --until <gate> --said "<the owner's words>"` gives that lane their standing order). Its
sessions are given the plugin with `--plugin-dir`, since Claude Code records a plugin enabled at
project scope per folder and a new clone has none. It
refuses a gate that has shipped, is no gate, or depends on a gate not shipped (`--plan` starts
it anyway, to draft its plan ahead). Run again, it goes on in the same clone. Before each run
the clone merges what origin gained since, never rebasing; a merge that conflicts is undone and
stops the lane for someone to settle in the clone. What a merge changed outside `docs/` makes
the demo marks and the recorded pass of the proofs stale by the rules that already hold, so a
lane that lands second is checked again on what it lands on. It ends with 0 when the gate has
shipped (saying whether origin has it yet), 2 when the driver stopped for the owner, 3 when
nothing can run now, 1 otherwise. Nothing is written to the checkout it was started from.

**The scheduler** is `sh scripts/lanes.sh`. It reads what origin holds (in a clone of its own,
`<lanes>/.ledger`, refreshed every round), starts a lane for every written-out gate whose
dependencies have a done entry on origin, in roadmap order and at most `--max` at once (else
`lanes.max`, else 3), and starts the next as each ships, until no lane is running and none can
start. A lane that stops for the owner or fails is not started again in that run and does not
stop the others; one with nothing to run is started again once origin has moved. `--said
"<words>"` gives every lane the owner's standing order for its own gate; `--dry-run` prints what
the first round would start; `--status` prints the last run. A run in the background says
nothing until it ends, so start `lanes.sh --wait-stop` in the background beside it: it ends as
soon as a lane stops without shipping and is not started again, naming it; handle that and start
it again, until it says no run is live. A gate whose plan the checkout the
scheduler was started from holds, with no lane's clone for it, is in flight there and is left
alone; `--skip <gate>` leaves out any other gate. `--all`, from anywhere in a
repository, schedules every project in it that switches lanes on, as one run sharing the most
lanes. A gate that is still one line of a Later list is not started: the summary names it, and
it is written out through `/serial-build:intake` first, since writing gates out changes the
roadmap's index, which every lane shares. A lane ships by pushing to origin, by the project's
commit policy; a gate that shipped in its clone and is not on origin is named, and the gates
that depend on it wait.

## What `/serial-build:scope` writes

```
CLAUDE.md                     the vision, the project's floors, where things live, commits, commands
.claude/rules/serial-build.md the harness's floors, the process, how to write to the owner, coupling
                              and spend rules; no paths filter, so it loads in every session
.claude/rules/                docs, code, and product rules, each scoped to the paths it governs
.claude/serial-build.json     the config above
.claude/settings.json         Claude Code's worktree settings, merged into an existing file:
                              baseRef "head" and the dependency folders to link (see the red lane)
.worktreeinclude              small ignored files (such as .env) copied into each agent worktree
                              and into the red lane's clone
docs/design.md                what the product is, who it is for, what they do today instead,
                              what failure looks like, what it is not
docs/tech/architecture.md     why the code is as it is, by stack; generated files and local gates
docs/glossary.md              the only place a term is defined; five entries for the owner's approval
docs/roadmap.md               the first gate in full, then three to six later gates in a line each,
                              under "Later:" lines
docs/done.md                  shipped gates with their proof; starts empty
docs/open.md                  open questions by slug
docs/decisions/               the scoping decision, dated; under sources/ the interview verbatim and
                              the answers file, which a later /serial-build:scope reuses
claude_outputs/README.md      the inbox; .gitignore gains lines so it, agent worktrees, and the
                              per-user permissions file are never committed
```

In a repository that already has a CLAUDE.md, the file keeps everything it had and gains this
project's section at its end, marked with `<!-- serial-build -->` so it is added only once. The
harness's rules sit in their own file, so they apply either way. `docs/plan.md` does not exist
until `/serial-build:gate` writes it. Shipping files it verbatim under the decision sources, as
`plan-<gate>-<date>`, and removes it; there is only ever one active plan.
Drafts of the next ones may wait on `serial-build/draft-<gate>` branches, outside the project,
and a one-line gate being written out ahead on a `serial-build/intake-<gate>` branch.

## The red lane

The red lane exists because gates kept being proven green by the same session that built them.
Such a gate covers only the scenario its checks were written for, while an adversarial review,
whose goal was to make things fail, found sixteen problems.

- **Every gate lists what to try.** Each gate has a "Tried to break" section in the roadmap and in
  its plan: the attacks the red lane must at least attempt. Every demo ends with a **"Break it:"
  step** for the owner, modelled on this one: feed it a valid input beside a deliberately broken
  sibling input, and confirm only the broken one is refused, naming what is wrong. The canon check
  fails a gate without either.
- **The attacker works in isolation, and nobody waits for it.** The red-breaker agent works in a
  clone of the whole repository (`git clone --local`), cut by `red-guard.sh clone` at the gate's
  commit, in the temp folder outside the project, with a `.git` of its own and no remote. A clone
  has no ignored files, so the dependency folders the tests need are linked into it
  (`worktree.symlinkDirectories` in `.claude/settings.json`, such as `node_modules`) and
  `.worktreeinclude` names the small ones to copy (`.env`): the rule Claude Code uses for an
  agent's worktree. `red-import.sh` copies home only the files under `red.test_paths` that the
  agent created or changed there; a tracked file it changed outside them is left in the clone and
  listed, and `red-file.sh` runs each finding again in the project, where nothing else the agent
  did exists, so a "finding" that leans on a planted change does not survive. Because the clone
  shares nothing with the project, there is no lock: a new branch, worktree or upstream, a commit
  for another project of the same repository, a dev stack that stays up, and the caches a test
  run writes (`.pytest_cache`, `__pycache__`, `node_modules`, anything ignored or untracked)
  neither void a run nor are looked at. The `red-fence` hook is only the early warning. One gap
  remains, by choice: an untracked or ignored file an agent wrote straight into the project is
  not detected (the fence refuses it; nothing verifies it).
- **A run is a verdict on one commit.** The run line names the commit its clone was cut from. If
  tracked files of the project, outside `docs/` and the test paths, differ from that commit when
  the run is filed, nothing is thrown away: the line names them, and a first run is filed as a
  partial run, which by the rule partial runs already follow meets the plan's list only together
  with the run after it, briefed to attack everything changed since. A commit to `docs/` or to
  another folder of the repository changes nothing. Only two lanes writing the same test file
  void a run.
- **Only failures that matter count.** Every brief carries one rule, whatever the project: a
  finding counts only when the product gives or serves a wrong answer, loses or half-writes data,
  breaks a floor, leaves work in a state the next run does not repair, or makes something a user
  depends on fail or hang. How a failure is worded for whoever operates the product, a traceback
  where a one-line refusal was meant included, gets no test: the breaker lists it under "For
  intake, not findings", `red-file.sh` names it for `/serial-build:intake` and files it nowhere,
  and the red-fixer does not fix it.
- **Only failures that can happen count.** When the config names a `threat_model`, every brief
  carries it, and it adds to that rule or narrows it: a failure that needs a setup it excludes (a
  hand-built git object, a non-default git config, a filesystem nobody uses) gets no test and
  goes to intake instead.
  With none declared, the same holds for a setup the breaker would itself call contrived. The
  "Tried to break" list holds only attacks inside the threat model, because the lane must
  attempt every one.
- **Findings are recorded in the active plan**, under `## Red`, one bullet each (it may wrap):
  what breaks, the test file with its git blob hash (a fingerprint of its exact content), and a
  `Reproduce:` command. Each run also records how many attacks it made, lists the ones that
  found nothing, and cites the agent's raw output, which is filed verbatim under the decision
  sources.
- **Open or resolved is computed, never declared.** The record counts only once committed.
  `red-status.sh` treats a finding as resolved only when its test file still has the recorded
  content and its reproduce command passes (here, or in the CI run of the exact head commit where
  `proofs.ci_tests` names the job and step that run it). Deleting the test or weakening it reopens the
  finding. An edit to a committed run or finding line is not caught by the script (0.44.0): git
  history and the pull request's diff show it. History is read, for demotions and re-pins, only
  since the current plan began, so a red slug reused by a later gate does not collide. A red
  record with no attempts, missing attempts, fewer attempts than the plan's list, or no raw output
  does not count.
- **Counted by attack, not by total.** `red-brief.sh` numbers the plan's "Tried to break" list
  `[T1]` to `[TN]`, and the breaker starts every finding and attempt with the numbers it carried
  out. `red-file.sh` refuses a report that leaves an owed attack unnamed before anything is
  recorded, and names the missing ones, so the same agent adds them instead of a new run
  starting blind. A record where only some attacks are uncovered gets a top-up run
  (`/serial-build:red --top-up`) of only those, which counts with the run before it.
  Records with no numbers are still counted the old way, by declared attempts.
- **Two ways out, both by script.** A finding the owner judges wrong is demoted with
  `ship-gate.sh --demote`, which commits their words; `/serial-build:red` asks the owner first
  and never demotes on its own judgement. A typed "Demoted" line does not count. The check
  behind this is a commit title, so it stops accidents and shortcuts, not a determined forger:
  anyone can hand-write a commit with the same title. A test that a fix had to change (an import
  moved) is re-pinned with `red-repin.sh` after a `/serial-build:red` re-run confirms it: the
  script refuses unless the changed test still fails on the commit from before the fix. The one
  gap here: a changed test that fails before the fix for an unrelated reason (it imports
  something only the fix created). The breaker's confirmation is what covers that.
- **A red test is pinned until its gate ships, then is an ordinary test.** The pin is the blob
  hash in the plan: from filing until the ship, a changed or deleted test reopens its finding
  (`red-pins.sh check <path>` says whether a file is pinned). When the gate ships,
  `ship-gate.sh` releases its red tests: each may then be edited, renamed or deleted by any later
  change under the project's normal checks, with no re-pin and no word from the owner, as long as
  the proofs done lists still pass (retiring a proof stays the owner's,
  `ship-gate.sh --retire-proof`). The first session under this version says so once per project,
  and names any line of the project's own instructions that still says a shipped red test is
  never edited.
- **When the gate ships**, each finding's reproduce command joins its proof in done, so the bug it
  caught is re-checked at every later handoff.

The failing tests are committed on purpose, which means continuous integration and any
pre-commit test hook will fail until the fix lands. Build each gate on its own branch if that
matters; on the default branch, `/serial-build:red` asks before committing them, and a headless
run with nobody to ask commits them on a new branch, `gate/<gate-slug>`, and says so. While a red test
fails, the stop hook points it out once per change to the code, not at every turn.

## Coupling and footprint

- **In unrelated projects:** the hooks exit after checking one file does not exist. The skill and
  agent descriptions add about 1,800 tokens to every session's context (measured with
  `claude plugin details` at 0.11.0; it was about 900 at 0.5.0, before the driver, release,
  status and demo-runner were added), which is the cost of being installed user-wide. Install
  with `--scope project` to avoid it elsewhere. In a project that uses the plugin, session start
  adds its own lines on top: about 430 to 590 tokens in two real projects at 0.11.0 (where the
  work stands, the standing approvals, anything still billing).
- **Into your project:** only what `/serial-build:scope` shows you and you approve, plus the
  hooks' behaviour, which the config states. Nothing reads another system's data. The plugin
  makes no network calls, and no model calls of its own with one exception the owner starts:
  the driver (`advance.sh`) runs one headless Claude Code session per step until it needs the
  owner. Nothing runs on a timer. Its agents run only when a skill launches them. `/serial-build:red` clones the repository into
  the temp folder (`<temp>/serial-build-<uid>/<project key>/red-clones/`) for each red-breaker
  agent and deletes the clone once its tests are home. The scripts that record a demotion or re-pin
  make their own git commits, because those commits are what the red-status check trusts.
- **Machine requirements:** `sh`, `awk`, `cksum`, `find`, `grep`, and `sed`, which ship with
  macOS and Linux, plus `git` for the stop checks and the red lane.

## Turn it off or remove it

- One project: set `"enabled": false` in its `.claude/serial-build.json`, or delete the file. The
  docs it wrote are ordinary Markdown and stay.
- Everywhere, keeping it installed: `/plugin disable serial-build@serial-build-harness`.
- Remove it: `/plugin uninstall serial-build@serial-build-harness`, then
  `/plugin marketplace remove serial-build-harness`.

## Developing the plugin

```
sh tests/all.sh          # every test file, under sh and dash at once (the merge check)
sh tests/run.sh dash     # one file, one shell: the shell under test is the argument, not the interpreter
claude plugin validate --strict .
claude plugin validate --strict plugins/serial-build
```

`tests/` sits outside `plugins/serial-build/`, so none of it is installed with the plugin. Each
`tests/*.sh` is a test file of its own (they share `tests/helpers.sh`, which a new one sources
first and ends with `finish`), and `tests/all.sh` runs every one under both shells side by side,
printing one `<n> passed, 0 failed` line per file and shell. `tests/run.sh`, the first and largest,
runs its sections in order on shared fixtures (a gate is built, attacked, shipped, released), so it
has no way to run one section alone.

Scripts and hooks name no ledger path of their own. Where the roadmap, the plan, the done record
and the open questions live is decided by the ledger functions in `scripts/lib.sh` (`sb_plan_file`,
`sb_roadmap_view` and their neighbours): a "file" is what a script writes and a message names, a
"view" is what it reads. `gate-items.sh` and `release-check.sh` are the exception, since each is
copied into projects and runs there without the plugin, and so is `ledger-migrate.sh`, the one
script that turns one layout into the other. In the files layout a view is put together by
`gate-items.sh --stream` into the single-file form, which is why every reader, and the items
`gate-items.sh` prints, are the same under both layouts. `tests/ledger.sh` keeps the seam closed;
`tests/ledger-files.sh` covers the files layout and the migration; `tests/short-lane.sh` the
short lane.

Once per release, never on a schedule, the model evals in `plugins/serial-build/evals/` run the
agents for real on the smallest model: the demo-runner runs a brief whose break step fails, and
advice ends with the one command that takes it. About two cents a run:

```
claude plugin eval plugins/serial-build --runs 1 --model claude-haiku-5-5 --scaffold \
  --trust-plugin --no-publish --ablation none --allow-tools Bash Write Edit --max-cost-usd 1
```

They score a model's behaviour, so a miss is a finding to read, not a merge gate: on 1 December
2026 the smallest model put a note after advice's closing command, which the skill forbids.

Every change that ships bumps `version` in `plugins/serial-build/.claude-plugin/plugin.json` and
in the plugin's entry in `.claude-plugin/marketplace.json` (the tests check they agree). Claude
Code caches an installed plugin by version, so `/plugin update` skips a change whose version did
not move.

# Owner's guide

What you, the product owner, do with serial-build. Everything else is the agents' job, and the
[README](README.md) is the reference for how they do it.

## The idea in one paragraph

The product is built one **gate** at a time: a small slice you can run and judge yourself. Each
gate is planned, built, attacked by a separate agent that tries to break it (the **red lane**),
and briefed for you; then you run its demo and, if it does what it promised, say its acceptance
sentence. Only that sentence ships it, unless its approved plan has no demo (below). Waiting gates live in `docs/roadmap.md`, the one in flight
in `docs/plan.md`, shipped ones in `docs/done.md`.

In a repository holding several projects, start sessions at its root: the guards follow whichever
project's files are being worked on. Name the project when you ask for a command
(`/serial-build:status for apps/web`); with only one, there is nothing to name. A second person,
or a second gate at the same time, starts with `claude --worktree <name>`: a checkout of its own,
so the two never edit the same files under each other. Other work no longer spoils a red-team
run: the attacker works in its own copy of the repository, and if the gate's code changed while
it ran, its run is kept and the next one is told to attack what changed.

## Your two stops per gate

1. **Approve the plan.** You are shown a reviewed plan for the next gate: what it builds, the demo
   you will run, what the attacker will try. Approve it, or say what to change.
2. **Run the demo and accept.** You run the steps the brief leaves for you (an agent has already
   run the mechanical ones), including one where you try to break it. If the acceptance sentence
   is true, say it, and run `/serial-build:handoff` in that same session.

A plan that says `Demo by: agent` (nothing to judge by feel) or `Lane: short` (a script found it
only adds what `short_lane` allows) has no second stop: once the attack
finds nothing left, the gate ships when every command in its plan's Proof block passes, and its
record says you did not run it. Instead, when a stage's last gate ships you owe one demo of the
whole stage (`/serial-build:demo-brief stage <name>`); it holds nothing up.

Between those, you are asked only for what only you can decide: a question a builder parked, a
choice the red lane leaves to you after two rounds of fixes, or a task marked `(owner)` that needs
a person (a measurement in an app, a token you share). Each comes with a recommendation.

## The commands you type

| When | Command |
|---|---|
| Once, to set a project up | `/serial-build:scope` |
| To let the agents work | `/serial-build:advance` (runs every step that needs no one, stops when you are needed). `advance advise` says what it could drive alone; `advance until <gate>` lets it run to that gate, approving clean plans on the way, within a budget you give. A plan question that carries a recommendation is taken as recommended and recorded; `advance.sh --taken` lists each, and you overrule one through intake |
| When something new turns up (a bug, an idea, a brief) | `/serial-build:intake <it>` |
| After you said a gate's acceptance sentence | `/serial-build:handoff` |

And when you want them: `/serial-build:status` (what is in production, staged, in flight, and
waiting), `/serial-build:release` (ship what you accepted to production, on your yes).

## What you can rely on

- Nothing ships without your sentence or a no-demo plan you approved, and a
  script, not an agent, decides and writes the record of it.
- Every gate was attacked by an agent that did not build it before it reached you.
- Spend means money a third party bills: infrastructure such as a Railway service or a database,
  and paid APIs. Claude sessions are not spend; they run on your Claude login and bill nothing,
  so the driver never limits them. Third-party spend is recorded before it is made, stays within
  the budget you set (none set: every such spend is asked about), and anything that bills on a
  schedule is reported at once.
- When the driver stops for you, it can tell you on the gate's GitHub issue: set
  `SB_NOTIFY=github` for the session that runs it.

## Settings worth knowing

In `.claude/serial-build.json` (every field: `plugins/serial-build/skills/scope/references/config.md`):

- `owner.name`: you; every question is addressed to this name.
- `standing.approvals`: routine actions you approve once ("push and merge once the tests pass").
- `standing.spend_usd`: the third-party spend (infrastructure, paid APIs) a task may make without
  asking, and the driver's default budget for it. Claude sessions never count against it.

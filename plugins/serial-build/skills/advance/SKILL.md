---
name: advance
description: Run the gate loop unattended: each step that needs no owner in a fresh headless session, stopping when the owner is needed. Unattended is the default - use it, without the owner having to say "auto mode", whenever there is work to build and they ask to build, advance, keep going, build until a gate, or for advice on what to drive.
argument-hint: Optional "until <gate>" to build until that gate has shipped (after a brief the owner confirms), "advise" for a recommendation of what to run autonomously, --budget USD, --max-steps N, --dry-run to see the first step only, or --reviewed once the owner has read a change the driver stopped on
---

Arguments: "$ARGUMENTS" (empty means run until the owner is needed).

Which project: the folder holding `.claude/serial-build.json` that the working folder is in. In
a session started above it (a monorepo's root), `cd` into that folder first, because the plugin's
scripts find the project from the working folder; the arguments may name it. When nothing says
which project and there is more than one, ask the owner.

Where the ledger is: this skill names the ledger's files as the default layout has them
(`docs/roadmap.md`, `docs/plan.md`, `docs/done.md`, `docs/open.md`). In a project that keeps one
file per gate and per question (`"ledger": {"layout": "files"}` in its config; session start
says so), run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/ledger.sh" paths` first and read each of those
names as the path it prints, written the way it says; `ledger.sh show roadmap|plan|done|open`
prints a whole part as one text.

**Build until a gate.** When the owner says "until <gate>" or "build until <gate>", first write
the order brief (below) for every gate from the next one to that gate, put each decision fork it
finds to the owner now with AskUserQuestion (front-loading what would otherwise stop the run), and
show them the brief. Only when they confirm it, commit it and run the driver with
`--until <gate> --said "<their words, verbatim>" --brief <the brief's path>`. That records their
standing order: the driver then takes the sticks until that gate has shipped, with no step limit
unless `--max-steps` is given. On the way it
approves plan drafts that raise no question for them, or whose every question carries a
recommendation: each of those is taken on its recommendation, and the driver records it as taken
under the order and not answered by the owner (below). It approves a draft that says
`Demo by: agent` only when the brief they confirmed says so for that gate (that confirmation is
their per-gate yes; a draft proposing it for a gate the brief did not list stops for them). Such
a gate has no demo: with or without an order it ships on its proofs once the red lane's record
is clear, and its done entry says so and that the owner did not run it; what the order adds, for
a gate its brief lists, is that it ships past a build's change to the docs they have not read
yet (below). It
still stops for a question that carries no recommendation or is marked `Owner only` (spend beyond
the budget, something destroyed or not undoable, a floor), a question a builder parks mid-run,
every red-lane choice (a technical fork), a failed agent demo, and every
demo that needs their judgement. The one demo they owe of a finished stage does not stop an
order: the run goes on, and its last line names the stage. Its budget (`--budget <dollars>`, else `standing.spend_usd` in
the config, optional) covers only third-party spend: money a third party bills, such as
infrastructure and services a session creates (a Railway service, a database) and paid APIs,
each recorded with next-step.sh spend before it is created. Claude Code sessions are never spend:
headless or not, they run on the owner's Claude login and bill nothing, so never count, cap,
estimate or report them as cost, whatever dollar figure the CLI prints. The driver stops before a
step once the recorded spend reaches the budget; with no budget, nothing billed is pre-approved
and a session parks the question. `--order` shows the order and its spend; `--stop-order`
withdraws it, which also happens by itself once the gate ships.

An owner who names an existing brief (`until <gate> --brief <path>`, as advice ends with) skips
the writing: re-check that brief against the roadmap and the plan as they stand now, put its forks,
and on their confirmation fill in its Confirmed line, commit it, and run as above.

**Advise.** When the owner asks what makes sense to drive forward autonomously ("advise", "what
should I let you run"), write the same brief across the roadmap, end it with your recommendation,
and stop: nothing runs and no order is given until they say so. The document and the advice must
agree, and both end with the one command that takes the advice:

- **Build until a gate:** write it as the order brief for that gate (the path below) and end with
  `/serial-build:advance until <gate> --brief <its path>` (with `--budget <dollars>` only when a
  gate needs third-party spend), which turns it into
  the order once they confirm it.
- **A plain run, no order** (an order would buy nothing: every plan is approved and every demo
  needs them): write it to `docs/decisions/sources/advice-<YYYY-MM-DD>.md`, headed
  `# Advice: what to drive`, never as an order brief, and end with
  `/serial-build:advance --max-steps <n>`.
- **Nothing to drive yet:** say what they must do first, and end with that command (for example
  `/serial-build:intake` to write out the next gate).

Commit the document ("Advice: <the recommendation, in plain words>"): it is the record of what
was advised and why, in the sources folder, which no check reads as a decision, so it leaves no
uncommitted file for the owner to rule on. Add a budget only for the third-party spend the gates'
Cost lines name; where it is above `standing.spend_usd` in the config, say so, since typing the
command is then their yes to the larger figure. Never price the Claude sessions: they bill nothing. Give the closing command as the last line of
both the document and the reply, exactly as they would type it.

**The order brief.** Write it to `docs/decisions/sources/order-<gate>-<YYYY-MM-DD>.md`, from the
roadmap, the design and architecture docs, the decision records and the open questions; not from
memory. To make it right you may run a research agent on what the gates need, the
adversarial-reviewer on the brief itself, or a recursive scoping pass on a gate that is still one
line. Its shape:

```
# Order brief: build until <gate>

Date: <YYYY-MM-DD>. Confirmed by <owner>: "<their words, filled in once they confirm>"

Recommendation: <how far to drive autonomously, and why>

## <gate-slug>

Finished output. Product: <what the owner can do when it ships>. Technical: <what is built and
how it is proven>. Architecture: <what it adds or changes in the system's shape>.
Demo by: <agent | owner> (<why: agent, meaning no demo and accepted on its proofs, only when nothing needs a person's judgement>)
Forks: <each decision it will meet, its options and your recommendation> | none
Cost: <third-party spend only (infrastructure, services, paid APIs), estimated, per day if recurring; never Claude sessions, which bill nothing> | none

To take this advice: <the command, exactly as typed>   (advice only; an order brief has none)
```

## 1. Say what will run

Advice runs nothing: for `advise`, steps 1 and 2 do not apply. For `until <gate>`, pass the driver
`--until <gate>` and the rest as written.

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/advance.sh" --dry-run $ARGUMENTS` from the project root and
tell the owner, in one line, the step it names and why. If it stops for the owner at once, say
what it needs from them and end: there is nothing to run. A dry run starts no session, clears
nothing, and notifies nobody.

## 2. Start it

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/autostart.sh" $ARGUMENTS`: it starts the driver detached
(it can run for hours), waits while `fleet status --can-start` says this Mac is too loaded, and
refuses a second driver for the same project. Then schedule the check-in in this session, without
asking: `/loop 30m /serial-build:check-in`. Read the driver's log (autostart prints its path) when
the check-in or the owner asks how it stands. A headless session cannot
answer a permission prompt, so if the owner has not set `SB_CLAUDE_ARGS` (the extra arguments
every headless run gets), say so before starting, and name the usual choice,
`--permission-mode acceptEdits --permission-prompts none`, without choosing it for them.

It stops when:

- **the owner is needed** (exit 2): a plan to approve, a question a builder parked, a choice the
  red lane leaves to them, a task the plan marks `(owner)` (only a person can do it, so it waits
  through the red lane and the demo brief and holds only acceptance), a `Demo by: agent` plan
  with no command in its Proof block (nothing could accept it), a demo to run, or the demo of a
  finished stage (only where the owner is needed anyway or nothing is left to run, and never
  under a standing order, where the last line names it as owed). Its last lines hold the
  question. Put it to the owner as it is written, consequence first;
- **a build changed what only the owner decides** (also exit 2): what the approved plan decides
  (its acceptance sentence, `Demo by:` line or a recorded answer changed; an attack, a proof, a
  task or an `(owner)` task fewer), or the red lane's record, stops everything at once. A decision
  record, an open question, the glossary, the design, the roadmap, or a build's other adjustment
  of its own plan (a task reworded or added, a figure, a proof command replaced) holds only
  acceptance: the
  red lane and, for a gate the owner demos, the demo brief and the demo-runner's run go on, and
  the driver stops at the first step that is not one of those, with the held changes under its
  question; a `Demo by: agent` gate, which would otherwise ship on its proofs, stops there for
  the owner to read the change. Under a standing order whose brief lists that gate it still
  ships on its proofs; its done entry lists the held changes under
  "Unread when accepted", and the driver's last lines say so: tell the owner to read them. Either way it names each change,
  those the approved plan did not order first. Show the owner the change (`git diff` and `git log`
  on `docs/`), the unordered list first, and let them say what to keep. Nothing ships until the
  driver is started with `--reviewed` (`--reviewed --max-steps 0` clears the hold and runs
  nothing); pass that only when the owner has said they read it, never on your own reading that
  the change looks fine;
- **nothing is left to run** (exit 0), or a plan draft that another session started (the handoff
  and the red lane start one in the background) is still being written: its line says so, and
  names the command that drops a draft whose session died. A draft the driver itself started
  ahead (its `draft-ahead:` lines) is waited for instead, and is not a stop;
- **the ledger calls for a step this run already ran, a session failed, a draft session ended
  without saving its plan, or the step limit was reached** (exit 1). It names the log folder.
  Read the end of the last log and tell the owner what happened in two or three lines; never
  restart the driver to retry a step that just failed. The limit is `--max-steps` when given;
  without it a plain run stops after 12 steps, and a run under a standing order has none.

Three things it settles by rule instead of stopping, and says so in its output; relay each to
the owner with whatever it stopped for:

- **A new file nobody committed.** It goes to the commit step, whose session commits it when it
  is the gate's work. What that session leaves (a tool's or a demo's own output, a scratch file),
  and anything in the inbox, is left untracked where it is: never deleted, moved or ignored, and
  no longer counted as uncommitted work. The driver's last line names each such file, and
  `advance.sh --left` lists them afterwards; the owner commits, ignores or deletes it when they
  like.
- **A recommendation taken at a plan's approval.** Under a standing order, a draft whose every
  question carries a recommendation is approved, and the driver writes each as a `Taken:` line at
  the top of `docs/plan.md` (taken under the order of that date, not answered by the owner),
  commits it, and lists it under `advance.sh --taken`, which keeps the list after the order
  ends. Name each one to the owner; they overrule one through `/serial-build:intake`. Never write
  or edit a `Taken:` line yourself.
- **Plans pulled forward.** Its `draft-ahead:` lines name the plans it started drafting in the
  background (several at once, as many as the Mac's cores, its load and the fleet leave room for,
  under `driver.draft_ahead`), the one-line gates it wrote out ahead, one at a time, and what
  came of each. Tell the owner which drafts are saved: each still waits for their approval (or
  their order's) when its gate is next, with one review pass on what changed since.

## 3. When the owner answers

- A parked question (the step reads `ask`): record their words with
  `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh" answer "<their words, verbatim>"`, which commits
  them, then start the driver again only if they ask.
- A blocking open question (the step reads `blocked`): it is answered through
  `/serial-build:intake`, which records the decision and closes the question. The stop's "How:"
  line names the way for every kind of stop; follow it, not this list, where they differ.
- A plan to approve: `/serial-build:gate`, in this session or a fresh one.
- A demo to accept (a gate the owner demos): the brief is under `## Demo brief` in
  `docs/plan.md`, and the demo-runner's run of its mechanical steps under `## Agent demo`. They
  run the steps left for them. When they say the acceptance sentence, run
  `/serial-build:handoff` in this session. A failed agent run: they say whether the brief or
  the product is wrong. A plan that says `Demo by: agent` never reaches this: it has no brief,
  and the driver ships it on its proofs.
- A finished stage's demo (the step reads `stage-demo`, or a line says it is owed):
  `/serial-build:demo-brief stage <name>` writes its brief from the stage's shipped gates; they
  run it, and on their sentence `/serial-build:handoff` records it. It holds no gate, so it can
  wait for them.

Next, when the driver stopped for the owner: the one thing it needs from them, as a question
they can answer in a sentence.

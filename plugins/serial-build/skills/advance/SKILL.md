---
name: advance
description: Start the driver, which runs every step of the gate loop that needs no product owner (writing out the next gate, drafting its plan, building, the red lane, the demo brief's refresh, the agent's run of the demo), each in a fresh headless session, and stops when the owner is needed. Use when the owner asks to advance the work, run the loop, or build unattended.
argument-hint: Optional "until <gate>" to build until that gate has shipped, --budget USD, --max-steps N, --dry-run to see the first step only, or --reviewed once the owner has read a change the driver stopped on
disable-model-invocation: true
---

Arguments: "$ARGUMENTS" (empty means run until the owner is needed).

**Build until a gate.** When the owner says "until <gate>" or "build until <gate>", pass
`--until <gate> --said "<their words, verbatim>"`. That records their standing order: the driver
then takes the sticks until that gate has shipped. On the way it approves plan drafts that raise
no question for them, and accepts gates whose approved plan says `Demo by: agent` once the
agent's run of the whole demo passed. It still stops for every question only they can answer,
every red-lane choice (a technical fork), a failed agent demo, and every demo that needs their
judgement. It needs a budget: `--budget <dollars>`, or `standing.spend_usd` in the config; it
stops before a step once the order's measured spend reaches it. `--order` shows the order and its
spend; `--stop-order` withdraws it, which also happens by itself once the gate ships.

The owner starts the driver; a session never starts it on its own judgement. It exists because
most of the waiting in the loop was the owner typing `/clear` and the next command, not deciding
anything. Each step it runs is its own headless Claude Code process, so each starts with a fresh
context and reads where the work stands from the ledger.

## 1. Say what will run

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/advance.sh" --dry-run $ARGUMENTS` from the project root and
tell the owner, in one line, the step it names and why. If it stops for the owner at once, say
what it needs from them and end: there is nothing to run. A dry run starts no session, clears
nothing, and notifies nobody.

## 2. Start it

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/advance.sh" $ARGUMENTS` in the background (it can run for
hours), and wait for it; never run a second one for the same project. A headless session cannot
answer a permission prompt, so if the owner has not set `SB_CLAUDE_ARGS` (the extra arguments
every headless run gets), say so before starting, and name the usual choice,
`--permission-mode acceptEdits --permission-prompts none`, without choosing it for them.

It stops when:

- **the owner is needed** (exit 2): a plan to approve, a question a builder parked, a choice the
  red lane leaves to them, or a demo to run. Its last lines hold the question. Put it to the
  owner as it is written, consequence first;
- **a build changed what only the owner decides** (also exit 2): the approved plan beyond
  ticking and parking a question, the red lane's record, a decision record, an open question,
  the glossary, the design, or the roadmap. It names each one. Show the owner the change (`git
  diff` and `git status` on `docs/`) and let them say what to keep. The driver then runs nothing
  until it is started with `--reviewed`; pass that only when the owner has said they read it,
  never on your own reading that the change looks fine;
- **nothing is left to run** (exit 0), or a plan draft that another session started (the handoff
  and the red lane start one in the background) is still being written: its line says so, and
  names the command that drops a draft whose session died;
- **the ledger calls for a step this run already ran, a session failed, a draft session ended
  without saving its plan, or the step limit was reached** (exit 1). It names the log folder.
  Read the end of the last log and tell the owner what happened in two or three lines; never
  restart the driver to retry a step that just failed.

## 3. When the owner answers

- A parked question (the step reads `ask`): record their words with
  `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh" answer "<their words, verbatim>"`, which commits
  them, then start the driver again only if they ask.
- A blocking open question (the step reads `blocked`): it is answered through
  `/serial-build:intake`, which records the decision and closes the question. The stop's "How:"
  line names the way for every kind of stop; follow it, not this list, where they differ.
- A plan to approve: `/serial-build:gate`, in this session or a fresh one.
- A demo to accept: the brief is under `## Demo brief` in `docs/plan.md`, and the agent's run of
  it under `## Agent demo`. They run the steps left for them, or, when the plan says
  `Demo by: agent`, read that report. When they say the acceptance sentence, run
  `/serial-build:handoff` in this session. A failed agent run: they say whether the brief or
  the product is wrong.

Next, when the driver stopped for the owner: the one thing it needs from them, as a question
they can answer in a sentence.

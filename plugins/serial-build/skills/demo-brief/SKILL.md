---
name: demo-brief
description: Write a built, red-checked gate's demo brief from the project's own facts and have a newcomer agent run it, or a finished stage's demo brief. Use when a gate is about to go to the owner for acceptance, or a stage's last gate has shipped.
argument-hint: Optional gate slug, default the gate in docs/plan.md; or "stage <name>" for the demo of a finished roadmap stage
---

Asked for: "$ARGUMENTS" (empty means the gate in docs/plan.md, else the first roadmap gate;
"stage <name>" means the demo of that finished stage, under "A stage's demo" below).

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

The product owner (`owner.name` in `.claude/serial-build.json`) judges every gate; the agent never
does. A brief that tells them the wrong thing to expect is worse than no brief, so every fact in
it (a URL, a command, an input, an expected output, a count) comes from running something or
reading the project's data now, not from memory of the session.

The owner's time goes on judgement, not on typing commands whose output a newcomer could check.
So the brief splits its steps in two. A step is **mechanical** when what passes is stated
exactly and checking it needs no taste: a command and the output it should print, a file and
what it should hold, an exit status, a refusal naming what is wrong. A step **needs the owner**
when a person has to judge it: anything on a screen or in a UI, the design or the wording as a
reader meets it, whether a flow feels clunky, and any conversation with an agent or model, whose
answers vary. The demo-runner agent, which never built the gate and reads nothing but the brief,
runs the mechanical steps; the owner runs the rest.

The plan's top block says whether the gate has a demo. `Demo by: owner`, or no line, means the
owner runs the steps that need them, and this skill is for that gate. `Demo by: agent` means the
owner agreed, when they approved the plan, that the gate needs no judgement of theirs (an early or
programmatic gate: no UI, no agent to talk to, nothing judged by feel): **it has no demo brief
and no demo-runner run** (unless the project says `"autonomy": {"demos": "run"}`, below). Its Proof block carries the live commands, and it is accepted by script
once the red lane's record is clear and every one of them passes. Asked for such a gate, write no
brief and launch no agent (`next-step.sh mark-brief` and `mark-agent-demo` refuse it): say so in
one line and name the step `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh"` shows, which is
`/serial-build:handoff --by-proof` once the red lane is clear. Never change that line yourself;
it is the owner's call, and an unattended run that changes it stops for them. An owner who wants
to demo such a gate after all says so, the line becomes `Demo by: owner` on their words, and this
skill then runs as for any gate they demo.

Under `"autonomy": {"demos": "run"}` in `.claude/serial-build.json` (the owner's choice that
unattended builds never stop for a gate's demo), every gate outside the short lane gets a brief
and an agent demo, whatever its `Demo by:` line says, and the agent runs the **whole** demo in the
owner's place: tell the demo-runner to run every step of the brief, the owner's steps and "Try to
break it" included, mark its run with `next-step.sh mark-agent-demo passed --whole` (or `failed
--whole`), and a passed whole run accepts the gate (`next-step.sh` then shows `accept`, shipped by
`/serial-build:handoff --by-proof`). The brief still gets every step a person would run, written so
an agent can hold what it sees to it.

## When it runs

Twice per gate, and the second run is cheap:

- **Draft, before red.** The plan's demo task (it sits before the red task) runs the demo end to
  end, writes the brief under `## Demo brief` in `docs/plan.md`, and fixes what the run shows.
  This is where the bugs that stop a demo surface, while fixing them still costs one commit and
  not another red round. The dev stack may stay up for the red run: the red-breaker agent works
  in its own clone, and nothing written into the project can void its run.
- **Refresh, after red is clear.** Re-run only the commands the drafted brief states, so every
  fact is computed now, and update any fact that moved. The brief the owner reads is this
  refreshed one. If there is no drafted brief, do the steps below in full. End the refresh with
  `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh" mark-brief`, which records in the brief the
  commit it was refreshed on (it refuses while the red record is not clear or the gate's work is
  not committed), then commit the plan, then run the agent demo below. The brief counts as fresh
  until a file outside `docs/` changes. When the brief is already marked fresh on this code and
  only the agent demo is missing, go straight to the agent demo.

## The agent demo

After the refresh is marked and committed, launch the `demo-runner` agent with the path of
`docs/plan.md`, and tell it which steps to run: "Checked for you". It gets nothing else: no
summary of the build, no hint of what should pass. Pass as the Agent call's `model` whatever `sh "${CLAUDE_PLUGIN_ROOT}/scripts/agent-model.sh" demo-runner` prints (the project's pick under `agents`); when it prints nothing, pass none. Then:

1. Write its report, verbatim, under `## Agent demo` in `docs/plan.md` (after the brief, before
   `## Red`), replacing any earlier report.
2. Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh" mark-agent-demo passed` when its report
   ends `Result: passed`, else `mark-agent-demo failed`, and commit the plan. Under
   `"autonomy": {"demos": "run"}` add `--whole`: the agent ran every step.
3. A failed step is either a brief that was wrong (a stale fact, a step written unclearly) or a
   product that is wrong. Fix a wrong brief and run the agent demo again, once. A product that is
   wrong is a red finding: write it through `/serial-build:red`, never fix it here. With no owner
   in the session, mark it failed and stop; the ledger takes it to the owner.

In `docs/plan.md` the brief goes after the plan's top block and before `## Red`. No line of it
starts with `Proof`, `Manual:`, `Tried to break`, or `Acceptance:`; those lines belong to the top
block, which the scripts read.

## Steps

0. Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh" drift`. `drift: none` means the brief and
   the agent's run already hold for this exact code: say so and go straight to the owner's part,
   paying for no second run. Otherwise it lists every file outside `docs/` changed since the demo
   was verified: write the brief from the code as it is now, and name those files under "Choices
   the build made" when they change what the owner will meet.
1. Read the gate's Demo, Tried to break, and Acceptance from `docs/plan.md` or
   `docs/roadmap.md`, and only the decision records the gate names.
2. Gather each fact the brief states by running the command or reading the file that holds it:
   how to start the product, the exact inputs, what the product prints or shows for them. When a
   fact cannot be computed, say so in the brief rather than guessing.
3. Write the brief in this shape, and nothing else:
   - **Checked for you**: the mechanical steps, numbered, from a fresh start, each with the exact
     command or action and the exact thing that passes. The demo-runner runs these; the owner
     reads its report.
   - **What to do**: only the steps that need the owner, numbered, at most five, each saying what
     to judge. Never a step that re-checks what a step above, or a proof command, already checks:
     the owner is not a test runner, and a brief full of such steps is how a demo turns into
     pedantry.
   - **What to look for**: one bullet per thing the gate is about, what a pass looks like and what
     a failure looks like.
   - **Try to break it**: the gate's Break it: step (a gate that left the short lane was written
     `Demo: none (short lane)` and has none: take the break step from the plan's "Tried to
     break" list and the red record, and the demo's steps from the acceptance sentence and the
     Proof block), as numbered actions, and what a correct
     refusal looks like (the broken input refused, naming what is wrong; the valid one beside it
     accepted). Its mechanical part also goes in "Checked for you"; what is left here is what
     only a person would think to try, or judge.
   - **What to report back**: the two to four observations the acceptance sentence needs, as
     questions the owner can answer in a sentence each.
   - **Choices the build made**: every behaviour the owner will meet that neither the plan nor a
     decision record it names states (a default, a name, a message, a limit, what happens on a
     bad input), one line each, with what was chosen. Find them by reading the diff since the
     plan was committed, not from memory; write "none" when there are none. A builder that runs
     unattended is told to ask rather than choose, and this list is where a choice it made anyway
     reaches the owner before they accept.
4. Define every term where it first appears in the brief, even ones used earlier in the session.
   Consequence before mechanism. No emojis.

## After the owner answers

Their words go into `docs/done.md` as the gate's `Accepted:` line, verbatim, when the handoff
moves the gate; into `docs/plan.md` as an "Ask first:" line until then. If their answer raises a
question, it becomes an open question through `/serial-build:intake`. If their break step broke
it, that is a red finding: write the failing test through `/serial-build:red`. Never paraphrase a
verdict into a stronger claim than the owner made.

## A stage's demo

The roadmap groups its gates under `## Stage: <name>` headings. When the last gate of a stage
ships, the owner owes one demo of the whole stage on the running product: gates accepted on their
proofs were never run by a person, and gates that each passed alone can still fail to add up to
what the stage promised. `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh"` shows the step
`stage-demo` (and `next-step.sh owed` lists every stage owed). It holds no gate: the next
stage's gates are planned and built meanwhile.

Asked for `stage <name>`, write one brief for the stage, in the shape step 3 of "Steps" gives, to
`docs/decisions/sources/stage-demo-<stage-slug>-<YYYY-MM-DD>.md` (the stage's name in lower
case, anything but letters and digits as hyphens), headed `# Stage demo: <name>`:

1. Read the stage's shipped gates: the entries of `docs/done.md` whose `Stage:` line names it,
   and for each the plan as shipped, which its `Plan:` line names (its Acceptance sentence, its
   Proof block, its `Demo by:` line, its demo brief where it had one). Read the stage's `Goal:`
   line in `docs/roadmap.md`: that sentence is what the owner is asked to say is true.
2. Draw the steps from the gates' own live commands (the Proof blocks of the `Demo by: agent`
   gates, the briefs of the others), run now on the running product so every expected result is
   one you saw. Order them as one walk through the stage the way its user would meet it, not
   gate by gate; a step two gates share appears once.
3. "Checked for you" holds what you ran and saw pass. "What to do" holds at most seven steps for
   the owner, each something to judge across the stage: the gates working together, and anything
   a gate accepted on its proofs left unseen by a person. "Try to break it" holds one break step
   the stage as a whole should survive. "What to report back" asks whether the Goal is true.
4. Commit the brief ("Stage demo brief: <name>"), then show it to the owner. No demo-runner run
   and no mark: the owner runs this one.

When the owner says the stage does what its Goal says, in this session, run
`/serial-build:handoff` yourself, which records it with
`ship-gate.sh --stage-demo "<name>" --accepted "<their words, verbatim>"`. A step that fails or
breaks is a finding against the gate it belongs to, filed through `/serial-build:intake` (a
shipped gate whose proof no longer passes moves back with `ship-gate.sh --regress`); the stage's
demo stays owed until they say the sentence. With no owner in the session, write and commit the
brief and end.

## Next

After the agent demo passes, the owner runs the steps left for them. When they say the acceptance
sentence in this session, run `/serial-build:handoff` yourself, at once; never hand them the
command to type. The
owner's acceptance words are in this session, and handoff ships only on words the owner said in
the session that runs it. This is the one step that does not start fresh, and the session is
small, since it began at the refresh. If they do not say it, or their break step broke it, follow
"After the owner answers" above and do not run the handoff.

With no owner in the session (the driver ran this skill headless), end after the agent demo and
its mark: the driver reads the ledger, stops, and tells the owner the demo is ready.

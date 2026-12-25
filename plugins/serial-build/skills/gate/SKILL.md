---
name: gate
description: Plan the next roadmap gate in plan mode, with an adversarial review of each draft, and write docs/plan.md on the owner's approval. Use for every gate planning in a serial-build project.
argument-hint: Optional gate slug, default the first gate in docs/roadmap.md
---

Gate asked for: "$ARGUMENTS" (empty means the first gate in docs/roadmap.md).

A gate slug in the arguments, alone or after `--by-order` or `--draft`, is the gate to plan,
wherever it stands in the roadmap: in a lane (a clone that works on one gate, `SB_GATE` in the
environment) the driver names it, and "the first gate" below then reads "the gate named".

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

Draft `docs/plan.md` for one gate, using Claude Code's own plan mode for the reading and the
approval. The product owner is `owner.name` in `.claude/serial-build.json`; address them by name
and follow the writing rules in CLAUDE.md. A plan is tasks, the attacks the red lane must try,
and what blocks it; never design opinions, alternatives, or estimates.

## 1. One plan at a time

Read the gate in `docs/roadmap.md`: the first `###` gate, written out with every section. If
the roadmap has only one-line gates in a Later list left, the next one is written out in full
through `/serial-build:intake` first; a one-line gate is not plannable. If `docs/plan.md`
exists, there is an active plan: say so, and offer to draft the next written-out gate ahead
instead (below). Never write a second `docs/plan.md`.

Scripts are under `${CLAUDE_PLUGIN_ROOT}/scripts`; run them with `sh` from the project root.

**A draft is waiting.** Run `plan-draft.sh status <gate-slug>`. When it says a draft is saved, the
drafting and its review passes are done; check what moved since with
`plan-draft.sh delta <gate-slug>`:

- exit 0, nothing it depends on changed: call EnterPlanMode, read the draft with
  `plan-draft.sh take <gate-slug>`, and go to step 5 with it;
- exit 3, something changed (a file its tasks name, its roadmap section, a decision record, an
  open question): call EnterPlanMode, take the draft, and run one adversarial review pass on the
  change only (step 4's brief, given the draft and the delta's list), fold what it finds, then go
  to step 5.

With `"review": {"sized": true}` in the config, delta watches less, so the review pass is
skipped more often. It watches only the gate's own roadmap section and each gate its `Depends on:`
names: that gate's done entry once it has shipped, else its roadmap section. It also watches every
decision record added or changed since the review whose text names the gate. While those read as
they did when the draft was reviewed, it exits 0 and says so, and the draft goes to step 5
without another review, whatever else moved. It still exits 3, naming what changed, for any of
these:
- a dependency that shipped since the review;
- a change to either kind of section;
- a record naming the gate.

After step 5 writes `docs/plan.md`, run `plan-draft.sh drop <gate-slug>`. A draft that status
says is still in progress (exit 2) is a draft session that has not finished; say so and wait. A
draft status says was stopped before it was saved (exit 4) keeps what its session wrote:
`plan-draft.sh start <gate-slug>` resumes it, and the drafting goes on from there. Drop a draft
only to plan from scratch, when the owner asks for that.

**Drafting ahead (`--draft <gate-slug>`).** Planning need not wait for the active gate to ship.
While gate N is in red, demo, or handoff, draft gate N+1, the next written-out roadmap gate after
the active one:

1. From the project, `plan-draft.sh start <gate-slug>` cuts a branch and a worktree outside the
   project and prints the command that launches the draft session there in the background, so
   the draft touches no file of the gate in flight.
2. In that session ("$ARGUMENTS" is `--draft <gate-slug>`): skip the rest of step 1 entirely
   (the plan there is gate N's, and the draft's status reads "in progress" because this session
   is the one making it). Run steps 2 to 4 for the named gate without plan mode (nobody is
   there to approve, and the worktree is not the project), writing the draft to `docs/plan.md`
   in the worktree. Then run `plan-draft.sh save <gate-slug>`, which commits it on the draft's
   branch with the commit it was reviewed against (it refuses a "New open questions" list it cannot
   read: fix the list, one bullet per question or "none" after the colon, and save again). Never call ExitPlanMode or ask the owner; end
   with one line naming the gate and the review result.
   Commit the draft as you go: run `plan-draft.sh keep <gate-slug>` once the draft is first
   written and again after each review pass is folded in, so a session stopped part way (a usage
   limit, a timeout) loses at most the step it was on. When the worktree already holds a draft
   of this gate (`plan-draft.sh start` resumed one a stopped session kept), read it and go on
   from where it stands (the review passes it records as done are done) rather than drafting
   from nothing.

The driver drafts ahead on its own as well, and not only gate N+1: around every step it starts
the next gates with no plan and no draft, several at once as this machine has room for
(`draft-ahead.sh`, under `driver.draft_ahead`), each a session like the one above. A gate that
is still one line of a Later list is written out ahead first, one at a time, through
`/serial-build:intake` in a worktree of its own. None of these approves anything.

The owner approves a draft only when this skill takes it, as above, in the same sitting as gate
N's demo or right after, or through their standing order (below).

**Approving under a standing order (`--by-order`).** The driver runs this when the owner has
told it to build until a later gate and `next-step.sh` shows the step `approve`: a saved draft
with no "Ask first" line whose blocking and new open questions are none, or each carry a
recommendation and no `Owner only` marker (the step's `why:` line names those). Take the
draft as above, including the one review pass on a delta.

The driver runs it the same way, with no order, in a project whose config says
`"autonomy": {"plans": "reviewed"}`: the owner settled there that a reviewed plan is approved
without them. Everything below holds, reading "the standing order of <the order's date>" as
"the project's setting autonomy.plans" and committing as "(approved under the project's setting
autonomy.plans)".

Each question the step names is taken on its recommendation: write the plan so it builds what
the recommendation says (a task that waited on the question now says what to build), and still
add each new open question to `docs/open.md` under its slug, as on any approval, ending its
entry, and the entry of a blocking question that was taken, with the line "Taken at approval of
<gate-slug> under the standing order of <the order's date>, on its recommendation; the owner
has not answered it." The question stays in `docs/open.md` until the owner confirms or overrules
it through `/serial-build:intake`. Do not write the plan's `Taken:` lines or touch its
`Blocking open questions:` line: the driver writes both from the draft once this session ends,
in a commit of its own, so the record of what was taken is made by code. When that pass finds the delta changed
what the plan decides (a decision the draft took no longer fits the code or records it was drafted
against), judge the change by its effect, not by where it is:

- **Park it** when taking it changes what the product's users get (what they see, are told, or
  can rely on), needs third-party spend beyond the standing allowance, crosses a floor (a hard
  rule in the project's CLAUDE.md), or changes the `Demo by:` line; and whenever the pass finds a
  question only the owner can answer. Write the plan, then
  `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh" park "<the question, its options, and what happens on each>"`,
  so the driver stops on it.
- **Otherwise decide it** by the review's recommendation, and record each such decision in the
  plan's top block under a `Decided at approval` paragraph (add one if the draft has none): what
  was decided, what it changes and for whom, what it costs, and what was not taken. The owner
  reads it at acceptance, where the done entry keeps the plan.

Then skip plan mode and ExitPlanMode, write the plan to `docs/plan.md` (the draft verbatim but
for those recorded decisions and the edits they make), run the canon check, drop the draft, and
commit it as "Plan: <gate-slug>, <what it builds> (approved under the owner's standing order)".
Keep the draft's `Demo by:` and `Lane:` lines as reviewed; never change either to keep the order
moving. A draft whose `Lane:` says short reaches this step only when `short-lane.sh` read its
`Touches:` list as short (`next-step.sh` checks, and sends any other to the owner), and the
order covers it whether or not its brief listed the gate.

## 2. Read mechanically, in plan mode

Call EnterPlanMode (not when drafting ahead). Read by rule, not by judgment:

- every decision record the gate names by slug in its Decided and Decide by proof sections
  (`docs/decisions/*-<slug>.md`);
- every open-question slug it names, in `docs/open.md`;
- when a record cites a decision source under `docs/decisions/sources/`, that source's section
  for this gate, which holds the full detail the roadmap summarises;
- then only the standing docs this gate touches (`docs/design.md` for what the product is,
  `docs/tech/architecture.md` for how it is built) and the source files the tasks will change.

Plan to the product, not the instance: if what the gate builds recurs elsewhere in the product
(read `docs/design.md`), fit the layout and data to the broader structure, not only the case in
front of you. Do not read the whole docs tree.

## 3. Draft

Write the draft in this shape:

```
# <gate-slug>

Acceptance: <what the owner does on the running product, and the sentence they can then say>

Demo by: <agent | owner> (<the reason, in a few words>)

Supporting (built here though neither the demo nor the acceptance sentence needs it): <item: the
reason it stays in this gate> | none

- [ ] <task>
- [ ] (owner) <a task only a person can do, such as a measurement in an app or a token they share>
- [ ] ...
- [ ] Run the demo end to end on the running product, including its Break it: step, draft the
      demo brief into this plan under `## Demo brief`, and fix what the run shows. Stop the dev
      stack and every process it started before the next task.
- [ ] Run /serial-build:red on this gate, from a fresh session and never the builder's; its fixer
      fixes every red finding it reproduces.

Proof (the commands done will re-run; each must pass before the gate ships):

    <one command per QA line, run from the project root>

Covers: <the paths and globs these proofs exercise beyond the files their commands name, such as
src/billing/**; only under proofs.rerun affected, and only for a proof whose command names no
file, or a shell script, that should not re-run at every later gate's handoff> (optional)

Tried to break (the red lane attempts at least these):
- <attack from the gate's Tried to break section>
- <attack the tasks made newly possible: malformed and boundary inputs, a broken neighbour beside
  a valid one, repeated or out-of-order steps, limits, missing dependencies>
- The owner's break step: <the Break it: step from the gate's Demo, as the owner will run it>

Blocking open questions: <slugs, each with what it is> | none

New open questions (written to docs/open.md on approval):
- <slug>: <the question, why it matters>. Recommendation: <what to do, and why> | none
```

In a project whose config says `"autonomy": {"demos": "agent"}`, the owner has settled that
every gate is accepted on its proofs and that they demo a finished stage, not a gate. Write
`Demo by: agent` in every draft there, and put into the Proof block the commands that show each
clause of the acceptance sentence on the running product, the break step included as a command
that passes only on a correct refusal. What only a person's eyes can judge (a screen, wording, a
flow's feel) goes on a `Manual:` line under the Proof block as a step for the owner's demo of the
stage, never as a reason for `Demo by: owner`. A step only a person can do before the gate can
ship (a credential, a signature, a purchase) is still a task marked `(owner)`.

A question's recommendation is written after the word `Recommendation:`, in its bullet here and
in its `docs/open.md` section, because a script reads it: under the owner's standing order a
draft whose every question carries one is approved without them, each taken as recommended and
recorded as taken. Leave the word out only when there is honestly nothing to recommend; that
question stops the driver for the owner. Mark a question no recommendation may settle with
`Owner only (<kind>): <why>` in the same bullet or section, the kind saying why, the most specific
that fits: `owner reason` (it loosens a rule, check or list serving one of
`autonomy.owner_reasons`; name the reason in the why), `spend` (third-party money beyond the
standing allowance or the order's budget), `destructive` (it deletes or overwrites something that
cannot be put back), `new noun` (a noun, adapter, surface or external the project does not have),
`person` (a step only a person can take), or `floor` (any other hard rule in the project's
CLAUDE.md, or a safety, privacy or legal line). It stops for the owner whatever it recommends,
except a `floor` marker in a project that sets `"autonomy": {"floor_changes": "agent"}`: there it
is taken on its recommendation, unless its text names one of `autonomy.owner_reasons` or a new
noun, adapter, surface or external, which still stops. Never write `floor` for what one of the
other kinds says. Tell the reviewer on its third round on one check code that the
project sets it, so it titles the finding "agent's choice" and settles it.
When the plan leaves that spend or step to another gate of the roadmap, name the gate the
marker holds, `Owner only (spend), gate <slug>: <why>`: the question then stops that gate's
plan and not this one's, where it is taken on its recommendation (which should say the gate
leaves it out). Name a gate only when this plan truly does none of it.
When unsure whether a question is one of those, mark it.

`Demo by:` proposes whether the gate has a demo at all; the owner decides by approving the plan,
and may flip it. Propose `agent` only when nothing about the gate needs a person's judgement: no
screen or UI, no design, wording or flow to judge by feel, no conversation with an agent or model.
That is usually an early or programmatic gate (a command, a library, an API, a data pipeline),
whose every step has an exact output to check. Such a gate has no demo brief and no demo-runner
run: it is accepted by script once the red lane's record is clear and every command in its Proof
block passes, and its done entry says so and that the owner did not run it. Otherwise propose
`owner`: the demo-runner agent runs the mechanical steps, and the owner runs only the ones that
need them and says the acceptance sentence. When unsure, `owner`. Either way the owner runs one
demo of each roadmap stage, once its last gate has shipped.

**A `Demo by: agent` plan puts the live commands in its Proof block.** With no demo, the Proof
block is the only thing that shows the gate working, so it carries what the demo would have held:
the commands that show the acceptance sentence on the running product, started the way a user
would start it, each with an exact result a command can check, and the gate's Break it: step as
a command that passes only when the product refuses the broken input (for example
`! tally broken.csv`, or a test that asserts the refusal and its message). A unit test of an
inner function is not a live command; neither is one that only checks a file exists. Every later
handoff re-runs them, so each is repeatable and leaves the tree as it found it. The plan
checks refuse such a plan with no command in its Proof block (`check-canon.sh`, and
`plan-draft.sh save` for a draft), and `Manual:` is not a way round it: steps only a person can
run mean the demo is the owner's. In such a plan the demo task above reads instead:

```
- [ ] Run every command of the Proof block on the running product, the break step's included,
      and fix what the run shows. Stop the dev stack and every process it started before the
      next task.
```

**The lane, decided by a script.** A project may draw a short lane (`short_lane` in
`.claude/serial-build.json`): the kinds of file a gate may add and still skip the demo and all
but one red run, because it only adds along lines already drawn (a declaration, a new adapter,
new tables, their tests) and edits nothing other gates run through. Whether a gate is in it is
never your judgement or the reviewer's. When the config has `short_lane`, every draft carries,
right under `Demo by:`, the files the gate will add or change and the lane a script reads from
them:

```
Touches:
- new <path of a file the gate adds>
- edit <path of a file the gate changes>

Lane: <short | full> (<the "why:" line the script printed>)
```

List every file outside `docs/`, one per line, no patterns, then save the draft to a file and
run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/short-lane.sh" --plan <that file>`. Copy its `lane:` and
`why:` into the `Lane:` line; never write `short` when it printed `full`, and never trim the list
to get a `short`. The owner approves the line with the plan, and after that only a script changes
it, and only toward `full`: once the gate is built, `next-step.sh` runs the same script on what
the commits really changed, before the red lane and again before the gate is accepted, and a gate
whose diff is no longer short is moved to the full lane (`Lane: full (promoted at <commit>: ...)`)
and gets the full red lane and the owner's demo. A plan with no `Lane:` line is full.

A draft the script calls `short` differs in four ways:

- Its demo line reads `Demo by: agent (short lane)`: the short lane has no demo, whoever would
  have run one, so everything above about a `Demo by: agent` plan's Proof block holds for it.
- It has no demo task at all, neither the "run the demo end to end" task nor the Proof-block one
  that replaces it; the red task stays.
- Step 4 reviews it once: fold that pass's accepted findings and stop, with no second pass. A
  major finding that the fold cannot settle makes the draft a full-lane one (write `Lane: full
  (<the finding, in a few words>)`), reviewed as any other.
- Under a standing order it is approved, and later accepted on its proofs, without the order
  brief having listed the gate: the owner's approval of the short lane covers the class.

Every attack on the "Tried to break" list is one that can happen in a setup the project counts:
when `.claude/serial-build.json` has `threat_model`, read that section, and leave off any attack
that needs a setup it excludes. The red lane must attempt every listed attack, so an out-of-model
one buys a run that can only end in an intake item.

Tasks only. Plan mode cannot write files, so a design question that comes up is drafted in the
"New open questions" list (what it is, why it matters, `Recommendation:` and what you recommend) and referenced from the
task by its slug instead of being resolved inline; step 5 writes it to `docs/open.md`.

Steps 2 to 4 never call AskUserQuestion; the owner reads the plan once, at step 5. A "Decide by
proof" item goes to the reviewer in step 4 to measure, and its measured answer is folded in. A
genuine design question goes to the "New open questions" list.

Draft from reading, not from running. Do not start measurement runs, benchmarks, probes of other
machines or stacks while drafting, and never wait on one: each such question is a "Decide by
proof" item (what to measure, the command, and what each answer would change in the plan), which
the reviewer measures in step 4 or the build's first task settles. A drafter that measured as it
wrote spent most of its 79 minutes before the first review waiting on runs the reviewer was about
to make anyway.

While building, the builder may be blocked for half an hour or more on something outside the
repository (CI, a deploy, an account the owner must create). Then a partial red run on the slices
already finished uses the wait (`/serial-build:red`, "When to run"), instead of finished code
waiting hours to be attacked.

The demo task sits before the red task on purpose. Running the demo is what finds the bugs that
stop a demo (a command that does not start, a stale pid file, a refusal that is not an error), and
fixing them before red means the red lane attacks code that has already survived a real run.
After red is clear, `/serial-build:demo-brief` re-runs only the brief's commands to refresh its
facts (for a gate the owner demos; a `Demo by: agent` gate goes straight from a clear red record
to its proofs). The demo cannot run while the red lane runs: the dev stack writes ignored files the red
guard watches, which would void the run. Every QA
line in the gate becomes a task and a command in the Proof block, because the ship-gate script
runs those commands before the gate can ship and `docs/done.md` re-runs them at every handoff.
Use `Manual:` followed by the steps only for what no command can show. A proof command that changes the tree on
purpose (a planted-violation check) undoes the change before it exits, pass or fail (a `trap` on
exit), so a later command and the end-of-turn stop check see the tree as it was; the handoff's
proof run names one that does not.

## 4. Adversarial review, on every draft

Do not call ExitPlanMode on the first draft, and not on the folded one either. First write the
review pack, which bundles what the reviewer would otherwise read one file at a time (the draft,
the gate's roadmap section, the decision records and open questions it names, CLAUDE.md, the
threat model, and every file the draft names in backticks):
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/review-pack.sh" <the draft's path> --out "${TMPDIR:-/tmp}/review-pack-<gate>.md"`.
Name the source files the tasks touch in backticks in the draft, so the pack holds them.

**The first pass runs as several reviewers at once.** Launch `review.reviewers` reviewers (3 when
unset; 1 runs the single reviewer of before) as `serial-build:adversarial-reviewer` agents in one
message, so they run in parallel (each with the model `sh "${CLAUDE_PLUGIN_ROOT}/scripts/agent-model.sh" adversarial-reviewer` prints, if anything), each with the pack's path (tell it to read the pack first,
whole), any source file the pack lists as too large, and its own share of the attack questions
below, told that the other shares go to other reviewers and that it reports only on its own:

- **Build:** three to five attack questions specific to this gate on what would not build or would
  fail its own QA. Tell it it may copy the repository into a scratch folder and try the risky
  parts, and must measure rather than assume; it takes every "Decide by proof" item.
- **Records and scope:** what contradicts a decision record or an open question's answer, the
  `Owner only` question and the does-the-demo-need-it question below.
- **Proof:** the Proof block question below for a draft that says `Demo by: agent`; for an owner
  demo, whether the demo brief and its break step show the acceptance sentence, and what the red
  lane will find first.

With two reviewers, Build takes the Proof share too; with four or more, Build's questions are split
between them. Merge what they return into one list before folding: one finding per problem (the
higher score where two report it), each kept with the reviewer that found it, and the pass's
verdict the strictest any of them gave. A pass of several reviewers is one pass for
`review.passes` and the stopping rule below.

Ask the reviewer, too, whether any question on the draft's lists should carry `Owner only` and
does not, or carries the wrong kind (`owner reason`, `spend`, `destructive`, `new noun`, `person`,
`floor`; a `floor` mark on what another kind says is the wrong kind): under a standing order that
marker is all that keeps such a question in front of the owner.

Ask the reviewer one more question for every item the gate builds: does the demo or the
acceptance sentence need this item? An item neither needs (supporting tooling: a consistency
check, a pre-deploy script's error handling, extra startup checks) moves to a later gate, by
default the one whose demo does need it, through the "New open questions" list or a roadmap note
in the draft; or it stays, listed under "Supporting" with the reason it cannot wait. The red lane
attacks the acceptance sentence's surface first and the Supporting items after. In a measured gate
none of nineteen red findings were against the acceptance sentence: all were in tooling the plan
had bundled with it, and the red rounds went there.

For a draft that says `Demo by: agent`, ask the reviewer one more, and tell it to run the
commands: does the Proof block really show the acceptance sentence? With no demo, those commands
are all that accepts the gate. The reviewer checks that each clause of the sentence has a command
that would fail if the clause were false, that the commands run the product the way a user would
(not an inner function or a mock), that the break step is among them as a command that passes
only on a correct refusal, and that nothing in the sentence needs a person to judge; a clause no
command shows is a major finding, and a sentence that needs judgement means `Demo by: owner`.

Before folding, copy the draft as it stands to `${TMPDIR:-/tmp}/review-<gate>-pass<n>.md`. Fold in
every accepted finding; the reviewer lists findings that need a setup outside the
project's threat model unscored, under "For intake", and those are never folded (they go to
`/serial-build:intake` after approval).

**A later pass reviews what changed, not the whole draft again.** Launch one reviewer (its model as
`agent-model.sh adversarial-reviewer` prints, if anything) with the pack's path for reference (do not write the pack again), the change the fold made
(`diff -u ${TMPDIR:-/tmp}/review-<gate>-pass<n>.md <the draft's path>`), and the prior findings
listed as already folded, and tell it this is a delta pass: check that each fold fixes its
finding and breaks nothing, and hunt for new problems in what the diff touches and what that
depends on, reading the rest of the pack only where the diff leads it. Re-measuring what the first
pass measured is not its job, unless a fold changed what was measured. Stop after a pass with no major finding
(+5), after a second or later pass whose verdict is "Approve as is" or "Fold and approve" (fold
it; that fold needs no new review), or after the most passes the project allows (`review.passes`
in `.claude/serial-build.json`, 2 when unset), and say which in one line at the end of the
draft. A finding of the last pass allowed, past the first, in the same area as an earlier pass's is not folded: it
reaches the owner in step 5 as one line, a structural change that removes the whole class or
accepting the risk, the same stopping rule the project's process rules set for check code. A
design choice the reviewer flags as the owner's to make becomes an open-question slug, not a
hedge in the plan.

## 5. Approve and write

Call ExitPlanMode with the folded draft, preceded by at most ten plain lines for the owner: what
the gate builds, how they will run it and try to break it, and each settled decision stated with
its consequence. When the owner approves, write the approved draft verbatim to `docs/plan.md`
(the plan-mode file is scratch; `docs/plan.md` is what the next session reads), add each new open
question to `docs/open.md` under its slug, and run
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/check-canon.sh"`, fixing each FAIL.
Commit it per the project's commit policy, as "Plan: <gate-slug>, <what it builds>".

Then start the build unattended, without asking (the owner made unattended the default on
2026-12-24): run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/autostart.sh"` from the project root, which
starts the driver detached (it builds the plan, runs the red lane and the demo, and ships, each in
a fresh headless session, stopping when it needs the owner) once this Mac has room, and then
schedule the check-in in this session: `/loop 30m /serial-build:check-in`. Say in one line that
it started, and where its log is. Where the project's config says `"driver": {"autostart": false}`,
or autostart says the driver would stop at once, name the next step instead: "next: `/clear`, then
build `docs/plan.md`", or `/serial-build:advance`.

## When the gate ships

A gate the owner demos is done when they have run its demo, including its break step, and said its
acceptance sentence; a report, a test, or a green check never accepts it. A gate whose approved
plan says `Demo by: agent` is done when the red lane's record is clear and every command in its
Proof block passes, which the ship-gate script decides; no demo is run. `/serial-build:handoff`
ships either through that script, which refuses while the red lane's record is not clear or a
proof fails, then writes the done entry, removes the gate from the roadmap, files the plan
verbatim as a decision source, and removes `docs/plan.md`. When the gate was the last of its
roadmap stage, the entry says the stage's demo is owed: the owner runs one demo of the whole
stage (`/serial-build:demo-brief stage <name>` writes its brief), which holds no later gate.

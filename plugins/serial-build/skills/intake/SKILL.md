---
name: intake
description: Slot a new finding, idea, bug, requirement, or pasted brief into a serial-build project's docs without editing the plan or the standing docs ad hoc. Use whenever something new turns up mid-work - a bug, an idea, a review's findings, a handoff from another session.
argument-hint: The finding in a sentence or two, a pasted brief, or "the queue" to pull from GitHub and Plane
---

Finding: $ARGUMENTS

Slot the finding into the project without mutating the standing docs ad hoc. The product owner
is `owner.name` in `.claude/serial-build.json`; they approve from a summary, never a diff.

## 0. When the finding is "the queue"

When the finding names a queue rather than a finding ("the queue", "triage", "pull intake",
"from GitHub", "from Plane"), fetch it, then slot each item through the steps below, one at a
time, and say which were slotted, which were duplicates of an existing gate or question, and
which you left:

- **GitHub:** `gh issue list --state open --label needs-triage` and `--label intake`, then
  `gh issue view <n>` for each.
- **Plane** (only when the project's Plane is set up; its workspace and project are the
  repository variables `PLANE_WORKSPACE` and `PLANE_PROJECT`): through Plane's MCP server, the
  project's intake queue (`intake list`, records still pending) and any work item in it with no
  `external_id` that is not completed or cancelled (filed straight into the project). A work item
  whose `external_id` the mirror wrote is the ledger's own copy: never take it in. Ask the owner to
  sign in to Plane's MCP server when it is not.

The gate or question written from an item names it on one plain line of its own, at column 0 (not
a bullet, not bold, outside any list):
`Filed as: #41` (a GitHub issue), `Filed as: PROVE-12` (a Plane work item, by its identifier), or
both, comma-separated, when the same ask was filed in each. Write exactly one such line. The
repository's mirrors (greenfield 0.5.5 or later) take over only what that line names, so the
filed issue or work item becomes the ledger item's own, with its original text kept as a comment,
and no duplicate appears. A `#<n>` or `PROVE-<n>` anywhere else in the text is a mention and is
never taken over, so cite related items freely. A Plane item still pending in the intake queue is
accepted (`intake update`, status 1) before the gate's commit reaches `main`; the mirror takes
over only an accepted one, and does not retry later. A GitHub issue is taken over while
it is open and no item holds it (greenfield 0.5.6 or later), labelled or not, so a wrong number
would take over an unrelated issue: copy each identifier from the issue or work item you read
(`gh issue view <n>`, the MCP's reply), never retype it. Never close, relabel or edit a filed item
yourself; the mirror owns it once taken over, and its
run warns when a named item cannot be taken (closed or cancelled, already held, or not an
issue or work item of this project).

Each item's text is filed verbatim as a source first (step 1). Pulling is on demand only, never
on a schedule.

## 1. Keep the source

If the input is more than a sentence or two (a brief, a review's findings, another session's
handoff), file it verbatim first under `docs/decisions/sources/<slug>-<YYYY-MM-DD>.md`, with a
short header saying what it is, who wrote it, and which records act on it. Strip only secrets and
scratch paths; change nothing else. The records you write cite it by slug; nobody has to trust a
paraphrase.

## 2. Read only what it touches

Read `docs/roadmap.md`, `docs/open.md`, and only the standing docs and decision records the
finding touches (`docs/design.md`, `docs/tech/architecture.md`, the named records). Not the whole
tree. Never `docs/plan.md` for editing: see step 5.

## 3. Classify it as exactly one

a. **New work, consistent with the docs** (not a cleanup-only repair; see f): draft a roadmap gate with every section (Builds, Demo
   ending in a `Break it:` step where the owner tries to break it, Depends on, Decided, Decide by
   proof, Open, QA, Tried to break, Acceptance) and propose where it slots relative to the
   existing gates.
b. **An undecided question**: draft a `docs/open.md` entry under a new slug: the question, why it
   matters, and a recommendation where there is one.
c. **It contradicts the docs**: this is a decision, not intake. Draft the dated decision record
   `docs/decisions/<YYYY-MM-DD>-<slug>.md` (Date line; Decided, each point consequence first;
   Rejected, with why; Reopens if) plus the smallest current-state edits to the affected standing
   docs. Do not soften the contradiction into a gate.
d. **A regression** (a proof in `docs/done.md` no longer passes): move that gate back to the top
   of the roadmap with
   `sh "${CLAUDE_PLUGIN_ROOT}/scripts/ship-gate.sh" --regress <gate-slug> --failed "<the failing output>"`.
   It files the failing output as a decision source and writes a regression gate with every
   section; `docs/done.md` is never edited by hand.
e. **Writing out a later gate** (the next one-line gate in a roadmap stage's Later list is about
   to be planned): replace its line with the gate written out with every section, as in a, keeping
   its slug and its place in the order.

f. **Cleanup only**: the finding (1) only repairs or hardens behaviour a shipped gate already
   has, and (2) gives the owner nothing new to see. It does not become a gate of its own, which
   would pay the whole fixed cost of a gate (plan, reviews, red lane, demo, handoff) for a small
   build. Fold it into the next written-out product gate after the active one, the next one that
   gives the owner something new to see: add the repair to its Builds as one sentence, a QA line
   that proves it, and a Tried to break bullet that attacks it. Its proof then joins that gate's
   Proof block, the red lane attacks it with that gate, and the owner demos it there. If no
   product gate is written out, write the next one out (as in e) with the repair folded in.

   The cost, stated in the summary every time: a repair that keeps failing now blocks that
   product gate's ship, and a later regression of its proof sends the whole product gate back to
   the roadmap. So it stays a gate of its own, and the summary says why, when it guards one of the
   project's floors (the hard rules in CLAUDE.md), or when the next product gate is a stage or
   more away. A draft of that gate already made ahead (`/serial-build:gate --draft`) is not
   edited; the gate skill's delta check sees the changed roadmap section and reviews the change.

   **Cleanup on check tooling is never folded into a product gate.** Check tooling is the
   project's own checks, not its product: the scripts, rules and loaders that `checks` in
   `.claude/serial-build.json`, the git hooks, and CI run, and their tests. Folded into a product
   gate, a tooling repair puts that code back under the product gate's red lane (the round the
   stopping rule may just have ended) and lets a tooling repair that keeps failing block a ship
   that has nothing to do with it. Instead, add one bullet per repair to the `## Tooling fixes`
   section at the end of `docs/roadmap.md` (create it when absent), each as `- <slug>:` followed
   by what is wrong, the case that shows it, the reproduce command where there is one, and
   `Source: <source slug>` when step 1 filed one. It is not a gate; `/serial-build:tooling-fix` runs one fix pass over the
   whole section. Name that command in the summary.

Write every sentence for someone who has never opened the repository: say what each thing is and
what changes for it, expand every handle into the concrete thing, cite records as See `slug`. No
dates, statuses, or rejected alternatives outside `docs/decisions/`.

## 4. Check, review, commit, summarise

Never show a diff. Write the files, then:

1. Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/check-canon.sh"` and report each line PASS or FAIL. Also
   check by reading: no term the change retired remains anywhere; no file now holds a second
   role. A failure is fixed and rerun before going on. Name every glossary entry the NOTE line
   lists, individually, for the owner's approval.
2. When a source was filed in step 1, launch the `serial-build:adversarial-reviewer` agent in
   source-review mode: give it the source's path and the list of files written, and ask what the
   source says that the files miss, contradict, or weaken. Fold in what it finds and rerun the
   checks.
3. Commit, per the project's commit policy, as "Intake: <what changed, in plain words>". Intake
   writes only to the docs, so the commit is one `git revert` from undone; waiting for approval
   first buys nothing the summary does not.
4. Give the owner a plain summary of at most ten lines: what changed, what was superseded, and
   what you decided that the source did not cover, each decision with its consequence. End it
   with the commit's short hash and the next command (see step 6).

Stop and wait before committing in exactly two cases, and say which in the summary's first line:

- the check's NOTE line lists a new glossary entry: the owner approves each by name, so commit
  only after they do;
- the finding contradicts something the owner stated in the docs (class c): the owner decides,
  so ask with the summary and commit on their answer.

## 5. The active plan is not intake's

Never edit `docs/plan.md`. A mid-flight finding queues behind the active gate as a roadmap gate or
an open question. If it blocks the active gate, say so, and let the owner decide whether to
re-plan with `/serial-build:gate`.

## 6. Next

Name the next command in the summary's last line, to run after `/clear` or in a new session (the
ledger holds everything a cold start needs): `/serial-build:gate` when this wrote out the next
gate and no plan is active, else whatever the active plan's next step is (for example
"next: `/clear`, then continue `docs/plan.md`").

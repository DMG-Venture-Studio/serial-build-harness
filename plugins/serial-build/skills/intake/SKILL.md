---
name: intake
description: File a new finding, idea, bug, brief, packet or the GitHub/Plane queue into a serial-build project's ledger as exactly one gate, question, decision or regression. Use whenever something new turns up.
argument-hint: The finding in a sentence or two, a pasted brief, a packet folder, or "the queue" to pull from GitHub and Plane
---

Finding: $ARGUMENTS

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

## 0b. When the finding is a packet

A packet is a long document already cut for intake: a folder holding `index.md`, `packet.json`,
`parts/` and `items.jsonl`, in the inbox or named by path, and perhaps filed into Plane as pages
and intake-queue items (`packet.json`'s `filed`). Its format is in
`${CLAUDE_PLUGIN_ROOT}/skills/intake/references/formats.md`. Take it in whole, in one intake:

1. **Check it.** `shasum -a 256` each part against `packet.json`; a part that does not match was
   edited after packing. Where `filed.plane.pages` lists a page, read it through Plane's MCP
   server (`page retrieve`); a page whose `updated_at` is later than the one recorded was edited
   in Plane. Edits are not errors: the edited text is what its writer meant. Note each. Where
   `packet.json` records no `updated_at` for a page, an edit in Plane cannot be told apart: say
   so in the summary rather than guess.
2. **File it once.** Copy the folder whole to `docs/decisions/sources/<slug>-<date>/` (this is
   step 1 for every item, so no item files its own source), plus each page edited in Plane as
   `parts/<part>.plane.html` beside its part. Then remove the folder from the inbox.
3. **Slot each item, in `order` then file order**, through steps 2 and 3, citing its parts by
   path. The packet's class is a proposal; say where you re-classify, split or refuse one.
   - **Another project's item** (`target` is not this project's folder): leave it. If that folder
     has `.claude/serial-build.json`, its own intake takes it; if not, it is a scope brief for
     `/serial-build:scope` in that folder. Either way its Plane item stays pending.
   - **`gate`**: write it as in class a, keeping the drafted sections where they hold against the
     repository and completing Decide by proof, QA, Tried to break and Acceptance from it.
   - **`gate-later`**: one line in the stage's `Later:` list, with its `Filed as:` line indented
     under it.
   - **`question`**: as in class b.
   - **`decision` carrying `decided`**: the owner already decided it, so write the decision record
     (class c) without stopping to ask: quote `decided.words` verbatim with `decided.by` and
     `decided.date`, and write as Decided what `decided.answering` names, from its part. If one
     message of theirs accepted several recommendations, say so in each record. A `decision`
     without `decided` is class c as usual, and stops.
   - Write each record's `Filed as:` line from the item's `filed_as`.
4. **Accept the Plane items.** Before the commit reaches `main`, accept every pending intake record
   (`intake update`, status 1) whose item became a gate, Later gate or question here; leave
   another project's and any refused item pending, and say so.
5. **Review once.** Step 4's source review covers the whole folder against everything written.
   The summary may run one line per item: what it became (slug and record), and, listed apart,
   each owner-decided record with the words it rests on, so the owner sees every one.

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

**Where the config has `roadmap.active`** (the active list has a fixed size), new work is filed as
one `Later:` line, not written out, whether it is class a or a packet's `gate` item, even while a
place is free. Class e writes a gate out only when you were asked to write out the gate the
harness named (`next-step.sh`, or the "next to join" of `status.sh --ready` while the list has
room). An owner who explicitly asks for a gate now overrides the limit.

a. **New work, consistent with the docs** (not a cleanup-only repair; see f): draft a roadmap gate (its format, and every other record's, is in `${CLAUDE_PLUGIN_ROOT}/skills/intake/references/formats.md`) with every section (Builds, Demo
   ending in a `Break it:` step where the owner tries to break it, Depends on, Decided, Decide by
   proof, Open, QA, Tried to break, Acceptance) and propose where it slots relative to the
   existing gates. Only where the project's config has `short_lane`, and the gate adds nothing
   but what its `allow` entries cover (a declaration, a new adapter, new tables, their tests),
   its Demo may read `Demo: none (short lane)` with no break step: such a gate is expected to
   take the short lane, which has no demo. The plan's own check (`short-lane.sh`) decides that,
   not this line.
b. **An undecided question**: draft a `docs/open.md` entry under a new slug: the question, why it
   matters, and a recommendation where there is one.
c. **It contradicts the docs**: this is a decision, not intake. Draft the dated decision record
   `docs/decisions/<YYYY-MM-DD>-<slug>.md` (Date line; Decided, each point consequence first;
   Rejected, with why; Reopens if) plus the smallest current-state edits to the affected standing
   docs. Do not soften the contradiction into a gate.
   Where the config has `"intake": {"records": "supersede"}`, a decision that replaces or amends
   earlier ones is this one new record. It names each record it replaces on a `Supersedes:` line,
   by slug. No older record is edited: write no "Amended by" or "Superseded by" line into one,
   however many records the decision reaches. check-canon.sh checks that each slug it names is a
   record. The plan reviewer's pack reads forward from these lines, so a record a draft cites
   arrives with what supersedes it. Without the key, update older records as you always have.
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
   source-review mode (its model as `agent-model.sh adversarial-reviewer` prints, if anything): give it the source's path and the list of files written, and ask what the
   source says that the files miss, contradict, or weaken. Fold in what it finds and rerun the
   checks.
   Where the config has `"review": {"sized": true}`, skip this review when the source is one
   sentence of the owner's, quoted verbatim. All of these must hold:
   - it is a single sentence;
   - it is attributed to the owner (`owner.name`) by name;
   - it is reproduced word for word, in quotation marks;
   - the source holds nothing else (no other person's text, no brief, no findings, no second
     sentence).

   The records then quote that sentence whole, so a reader checks them against it at a glance.
   Say in the summary that the source review was skipped, and why. Any other source is reviewed
   as above.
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

A packet's owner-decided item is not this second case: the owner's quoted words are the answer
(step 0b).

## 5. The active plan is not intake's

Never edit `docs/plan.md`. A mid-flight finding queues behind the active gate as a roadmap gate or
an open question. If it blocks the active gate, say so, and let the owner decide whether to
re-plan with `/serial-build:gate`.

## 6. Next

Name the next command in the summary's last line, to run after `/clear` or in a new session (the
ledger holds everything a cold start needs): `/serial-build:gate` when this wrote out the next
gate and no plan is active, else whatever the active plan's next step is (for example
"next: `/clear`, then continue `docs/plan.md`").

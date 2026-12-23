---
name: tooling-fix
description: Fix the check-tooling repairs queued under "## Tooling fixes" in the roadmap, in one pass outside any product gate. Use when intake queued tooling fixes or the owner asks for them.
argument-hint: Optional slugs of the items to fix, default every item in the section
---

Items asked for: "$ARGUMENTS" (empty means every item under `## Tooling fixes`).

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

Check tooling is the project's own checks, not its product: the scripts, rules and loaders that
`checks` in `.claude/serial-build.json`, the git hooks, and CI run, and their tests. Its repairs
get a fix pass of their own instead of riding with the next product gate. Folded into a product
gate, they put the check code back under that gate's red lane, and a repair that keeps failing
blocks a ship that has nothing to do with it. This pass is not a gate: no plan, no demo, no done
entry. It is proven by its enumerating tests and an adversarial review of the change. It merges
while no gate is active, so the active gate ships exactly what its red lane attacked; during a
gate it merges only on the owner's recorded words, and `tooling-merge.sh` decides which, never
this session.

Scripts are under `${CLAUDE_PLUGIN_ROOT}/scripts`; run them with `sh` from the project root. Run
this skill in a fresh session, never in a builder's.

## 1. Preconditions

- `docs/roadmap.md` has a `## Tooling fixes` section with at least one bullet. If not, there is
  nothing to fix: say so and stop.
- A red run in progress does not hold the building of this pass up: the red-breaker agent works
  in its own clone, and this pass writes outside the project until it merges (step 4). Only the
  merge can have to wait for that run, and `tooling-merge.sh` decides it.
- The pass's branch is the project's own, `serial-build/tooling-fix` for a project at the top of
  its repository and `serial-build/<folder, slashes as hyphens>/tooling-fix` for one in a
  subfolder, so two projects of one repository never share it. Its name, from the project root:
  `b=$(sh -c 'SB_PLUGIN="${CLAUDE_PLUGIN_ROOT}"; . "$SB_PLUGIN/scripts/lib.sh"; SB_ROOT=$(pwd); sb_branch tooling-fix')`.
  If that branch already exists, a pass is built and waiting to merge: go to step 4.

## 2. Fix, in a worktree outside the project

Cut the branch and its worktree outside the project, so nothing written there reaches the active
gate:

```
wt="$(sh -c '. "${CLAUDE_PLUGIN_ROOT}/scripts/lib.sh"; SB_ROOT=$(pwd); sb_state_dir')/tooling-fix"
git worktree add -b "$b" "$wt" HEAD
```

Launch the `serial-build:red-fixer` agent (with the model `sh "${CLAUDE_PLUGIN_ROOT}/scripts/agent-model.sh" red-fixer`
prints, if anything) with the one line "A tooling fix pass: fix the items
<slugs> under `## Tooling fixes` in docs/roadmap.md, following your instructions, working and
committing only in <the worktree's path>." It groups the items by kind and fixes each kind once,
with one test that enumerates the class, as for red findings.

## 3. Review the change

Run the project's test commands (CLAUDE.md, `checks.on_stop`) in the worktree. Then launch the
`serial-build:adversarial-reviewer` agent (its model as `agent-model.sh adversarial-reviewer` prints, if anything) in change-review mode on the branch's commits
(`git log HEAD.."$b"` from the project root: the diff against where it was
cut). A major finding
goes back to the red-fixer, briefed with the finding verbatim. The stopping rule for check code
holds here too: after two review rounds that still find something, do not fix again; put the
owner one line, a structural change that removes the whole class, or accepting the risk (each
item that stays open filed through `/serial-build:intake`).

## 4. Merge: at once with no gate active, during a gate only on the owner's recorded words

Whether the pass may merge now is decided by a script, from the project root:

```
sh "${CLAUDE_PLUGIN_ROOT}/scripts/tooling-merge.sh" check "$b"
```

With no `docs/plan.md` it says the pass may merge. While `docs/plan.md` exists, a gate is active,
and its red lane attacked the check tooling as it stands: the script refuses, and the pass waits.
Leave the branch and say so in the report: "merge after the handoff: run
`/serial-build:tooling-fix` again".

**During a gate, on the owner's words.** The owner may say the pass merges now (the gate is
blocked on the repair, or they ordered the pass during it). Only their words do that: record
them, verbatim, with
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/tooling-merge.sh" allow --said "<the owner's words, verbatim>"`,
and the check then passes for the gate active now. Never record a paraphrase, an inference from
something they said about another gate, or your own judgement that it is safe; with no such
words, ask them in one line or leave the branch. The record ends when that gate ships.

A merge must not spoil the gate in flight, and the script refuses the ones that would,
whatever is recorded:

- **A red run that is out, when the branch changes the code it is attacking**: the run's commit
  is recorded (`red-guard.sh snapshot`), it is not filed yet, and the branch changes a tracked
  file of the project outside `docs/` and the test paths. Nothing would void the run, but it
  would be filed as a partial run, which counts only together with the run after it, so the gate
  would pay for a second red run. Wait for it to be filed, then check again. A branch that
  changes only docs and tests merges while the run is out, and so does one that changes none
  of the code of another project in the same checkout whose run is out.
  Never `red-guard.sh abort` a live run to make room for a merge.
- **Uncommitted work in the project**: the merge would land in the middle of a build. Merge
  between the driver's steps, when the gate's work is committed and no session is building in
  this checkout (stop the driver first, or wait for it to stop).
- **A branch that changes what belongs to the gate**: `docs/plan.md`, `docs/done.md`, the red
  lane's filed output for the gate, or a test its red record pins. Take those changes out of the
  pass; the gate's plan, red record and done entry are never a tooling fix's to change.

What such a merge does change is settled by the rules that already hold, and belongs in the
report: files outside `docs/` moved, so the gate's red verdict is computed again on the merged
tree (each finding's test must still pass there), and what was verified on the commit before
is stale: the demo brief's and the agent demo's marks, when set, until `/serial-build:demo-brief`
verifies the merged code, and a `Demo by: agent` gate's recorded pass of its proofs
(`run-proofs.sh --plan`), which `ship-gate.sh` then runs again.

When the check passes, from the project root:

1. `sh "${CLAUDE_PLUGIN_ROOT}/scripts/tooling-merge.sh" merge "Tooling fix: <the slugs, and what each now does>" "$b"`.
   It makes the check again and merges with `--no-ff`; during a gate the merge commit carries the
   owner's words (`During-Gate: <gate>. The owner said, <date>: "<words>"`). Never merge the
   branch any other way.
2. Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/run-proofs.sh"` (in the background when it may outlast
   the tool's timeout). The shipped gates' proofs run through the tooling just changed, so every
   one must still pass. On a failure, `git reset --hard ORIG_HEAD` undoes the merge (the checkout
   was clean when it merged, so nothing else is lost); report the failing proof and leave the
   branch.
3. Remove each fixed item's bullet from `## Tooling fixes` (the section's heading too when it is
   empty), and commit as "Tooling fix: close <slugs>".
4. `git worktree remove "$wt" && git branch -d "$b"`.

## 5. Report

Consequence first, to the owner: what each repair stops from going wrong, the enumerating test
that proves it, what the review found, and what stays queued. A merge made during a gate is named
as one, with the owner's words it was made on and what it left stale for that gate. End with the
next command: if a gate is active, its next step ("next: continue `docs/plan.md`"), else
`/serial-build:gate` on the first written-out roadmap gate.

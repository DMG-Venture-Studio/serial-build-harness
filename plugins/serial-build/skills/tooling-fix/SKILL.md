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

Check tooling is the project's own checks, not its product: the scripts, rules and loaders that
`checks` in `.claude/serial-build.json`, the git hooks, and CI run, and their tests. Its repairs
get a fix pass of their own instead of riding with the next product gate. Folded into a product
gate, they put the check code back under that gate's red lane, and a repair that keeps failing
blocks a ship that has nothing to do with it. This pass is not a gate: no plan, no demo, no done
entry. It is proven by its enumerating tests and an adversarial review of the change, and it
merges only while no gate is active, so the active gate ships exactly what its red lane attacked.

Scripts are under `${CLAUDE_PLUGIN_ROOT}/scripts`; run them with `sh` from the project root. Run
this skill in a fresh session, never in a builder's.

## 1. Preconditions

- `docs/roadmap.md` has a `## Tooling fixes` section with at least one bullet. If not, there is
  nothing to fix: say so and stop.
- A red run in progress holds nothing up: the red-breaker agent works in its own clone, and this
  pass writes outside the project until it merges (step 4), which waits for the gate anyway.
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

Launch the `serial-build:red-fixer` agent with the one line "A tooling fix pass: fix the items
<slugs> under `## Tooling fixes` in docs/roadmap.md, following your instructions, working and
committing only in <the worktree's path>." It groups the items by kind and fixes each kind once,
with one test that enumerates the class, as for red findings.

## 3. Review the change

Run the project's test commands (CLAUDE.md, `checks.on_stop`) in the worktree. Then launch the
`serial-build:adversarial-reviewer` agent in change-review mode on the branch's commits
(`git log HEAD.."$b"` from the project root: the diff against where it was
cut). A major finding
goes back to the red-fixer, briefed with the finding verbatim. The stopping rule for check code
holds here too: after two review rounds that still find something, do not fix again; put the
owner one line, a structural change that removes the whole class, or accepting the risk (each
item that stays open filed through `/serial-build:intake`).

## 4. Merge only while no gate is active

While `docs/plan.md` exists, a gate is active: do not merge. Its red lane attacked the check
tooling as it stands, and the gate must ship what was attacked. Leave the branch and say so in the
report: "merge after the handoff: run `/serial-build:tooling-fix` again".

With no active plan, from the project root:

1. `git merge --no-ff "$b" -m "Tooling fix: <the slugs, and what each now does>"`.
2. Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/run-proofs.sh"` (in the background when it may outlast
   the tool's timeout). The shipped gates' proofs run through the tooling just changed, so every
   one must still pass. On a failure, `git reset --hard ORIG_HEAD` undoes the merge; report the
   failing proof and leave the branch.
3. Remove each fixed item's bullet from `## Tooling fixes` (the section's heading too when it is
   empty), and commit as "Tooling fix: close <slugs>".
4. `git worktree remove "$wt" && git branch -d "$b"`.

## 5. Report

Consequence first, to the owner: what each repair stops from going wrong, the enumerating test
that proves it, what the review found, and what stays queued. End with the next command: if a gate
is active, its next step ("next: continue `docs/plan.md`"), else `/serial-build:gate` on the first
written-out roadmap gate.

---
name: handoff
description: Ship a gate the owner has just accepted, or a Demo by: agent gate on its proofs, record a stage's demo, re-run every proof, and close the session for a fresh agent. Use when the owner says a gate's or a stage's acceptance sentence or asks to close the session; unattended only as the driver's --by-proof step.
argument-hint: What the next session will be used for
---

Focus for the next session: "$ARGUMENTS" (empty means continue the current work).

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

Close this session so a fresh agent can continue without re-reading it. State lives in the gate
ledger (`docs/roadmap.md`, `docs/plan.md`, `docs/done.md`) and in `docs/open.md`; there is no
handoff file. The product owner is `owner.name` in `.claude/serial-build.json`.

## 1. Audit every proof

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/run-proofs.sh"` from the project root and quote its output.
It runs every command under `Proof:` in `docs/done.md` exactly as written, and reports a `Manual:`
entry as "manual, not re-run". When this handoff is about to ship the gate in `docs/plan.md` (the
owner said its sentence, or `next-step.sh` shows the step `accept`), run it as
`run-proofs.sh --plan`: it then also runs the gate's own proofs (the plan's Proof block, and each
red finding's reproduce command the suite does not already run) and, when they all pass on a
committed tree, records that pass, so the ship-gate script below does not run the same commands a
second time. The record counts only for the same commit, the same proof commands and the same
tree; after anything git cannot see changed (a dependency folder, a service restarted), run it
again. A proof of the plan that fails is the gate not being done, never a regression.
In a project with `"proofs": {"source": "ci"}` (check-config.sh says so), run no proofs here,
neither `--plan` nor the audit: commit everything, and `ship-gate.sh` pushes the gate's branch,
opens or finds its pull request into the default branch, and takes a green CI run on the exact head
commit as the proof pass; quote what it prints. A failed or cancelled check is a proof of the gate
failing (it does not ship, and nothing is moved back); a plan proof that `proofs.local` names reads
`not run`, since the CI does not run it. With `proofs.docs_only` set, a head that changed only those files
since a green run takes that run (`ci-tested.sh` says so); when this project's own rules then have
you merge the pull request after the done entry is pushed, run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/ci-tested.sh"`
first: exit 0 means the code was tested green and only docs changed since, so merge without waiting
for the full run again (the project's branch protection still decides what GitHub requires).
When the driver started this session to ship a gate on its proofs, it has usually run
`run-proofs.sh --plan` itself just before, with no model, and the session's prompt says so,
whether every proof passed, and the file holding the whole output: quote that file for this step
and act on what it says, without running the proofs again (ship-gate.sh takes the pass it
recorded). Run them again only after changing something a failing proof depends on.
Never run the proofs one by one instead: the script holds a marker
while it runs, so the end-of-turn stop check does not test a tree a proof has half-changed on
purpose (a planted-violation proof undoes its change only at its end). If it may outlast the
tool's timeout, run it in the background and wait for it; it exits 3 while another proof run is
live. Under `"proofs": {"rerun": "affected"}` it re-runs a shipped gate's proof only when the gate
in flight changed what that proof exercises, and reports the others as `not affected, not
re-run`; the project's weekly full run covers them, so they are not a gap to fill here. A proof
reported `not run` exited 77 (it, or `proofs.runner`, skipped it): it neither passed nor failed,
so it moves nothing back, and a proof of the plan not run leaves no recorded pass. A shipped proof that
fails where it says the gate in flight changed what that proof exercises is most likely broken by
that change: fix it in the gate in flight, and regress the shipped gate only when its own code is
what is wrong. A proof it says left the tree changed is a broken proof: undo what it left and file the fix
through `/serial-build:intake`. A proof that fails moves its gate back to the top of the roadmap as
a regression gate. `docs/done.md`
is never hand-edited (a hook refuses it); run
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/ship-gate.sh" --regress <gate-slug> --failed "<the failing output>"`.
Nothing stays in done on faith.

A proof that no longer earns its re-run at every handoff (one another proof line already runs,
such as a single test file the suite runs; or one the project moved to a weekly schedule) is
retired, never skipped:
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/ship-gate.sh" --retire-proof <gate-slug> "<command, exactly as listed>" --decision <slug> --owner-said "<their words, verbatim>"`.
It is the owner's call, so ask them first. It needs a committed, dated decision record saying why
(file it through `/serial-build:intake` first) that names every test file the command runs, so a
red finding's test is retired only where the record says what still runs it. It refuses a gate's
last proof and a proof that fails now: a failing proof is a regression, never a retirement. It
commits the change itself.

Proofs that can run cheaper as one (several single-file test runs merged into one call, or a slow
check swapped for a cheaper one that proves the same) are replaced the same way, on the owner's
call and a committed record:
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/ship-gate.sh" --replace-proof <gate-slug> --old "<command>" [--old "<command>"]... --new "<command>" --decision <slug> --owner-said "<their words, verbatim>"`.
Every old command and the new one must pass now, and the record must name each red test the old
commands run that the new one does not. It commits the change itself.
Under `"proofs": {"source": "ci"}`, "passes now" for both `--retire-proof` and `--replace-proof`
is read from the CI, not run here. ship-gate.sh fetches the default branch and takes the CI run on
its head commit:
- every check green: the commands pass, are not run, and the entry's Retired: or Replaced: line
  records that run;
- a failed, cancelled or timed-out check: refused, as a failing proof is;
- checks still pending: it waits, as the ship does;
- no check at all: refused, saying so.

A command `proofs.local` names still runs here, since the CI does not run it.

## 2. The red lane's verdict

If `docs/plan.md` exists, run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-status.sh"` and quote its
output. It checks that the red record is credible (every attempt listed, the raw output filed)
and runs each finding's reproduce command against the test exactly as the red lane wrote it.
It remembers its verdict for the exact tree, so asking again on an unchanged tree answers at once;
pass `--fresh` only after a change git cannot see, such as a reinstalled dependency folder.
Exit 1 means the gate does not ship this session: either there is no credible red run (run
`/serial-build:red`), or a finding is open (the builder fixes the code; a red test is pinned
until its gate ships, so deleting, weakening, or
editing one reopens the finding rather than resolving it; a finding the owner
judges wrong is demoted only with `ship-gate.sh --demote`, and a test a fix had to change is
re-pinned only through `/serial-build:red`). Say which, in one line, consequence first. Once the
gate ships, `ship-gate.sh` releases its red tests: each is an ordinary test from then on.

## 3. Ship or record state

**A fix made during the demo is re-verified, not refused.** Before shipping a gate the owner
demoed (not one whose plan says `Demo by: agent`, which has no demo to drift from), run
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh" drift`. When it says `drift: none`, go on. When
code changed after the demo was verified (the owner hit something, it was fixed, they ran it
again and said the sentence), the owner's sentence stands; what is stale is the checking. Tell
the owner in one line what changed and that it is being re-checked, then, without asking them:
commit the change per the project's commit policy; if `red-status.sh` now says the red record is
not clear for this tree, run `/serial-build:red` (a delta run, on what changed); run
`/serial-build:demo-brief` to refresh the brief and have the demo-runner re-run it on the new
code. Then ship with the sentence they already said. Stop for the owner only if one of those
fails, or if the change alters what the acceptance sentence speaks to beyond what they ran after
the fix: say which, consequence first. `drift: unverified` (a plan from before the brief was
marked) takes the same path: `/serial-build:demo-brief`, then ship.

- **Ship a gate the owner demos only when they ran its demo on the running product this session,
  including its break step, and said its acceptance sentence.** The demo-runner agent's passing
  run of the mechanical steps counts as part of that demo (`next-step.sh` shows the step `demo`).
  For such a gate it is the owner's sentence that ships it.

  **A `Demo by: agent` gate (`--by-proof`; `--by-order` is its older name).** A gate whose
  approved plan says `Demo by: agent` has no demo: the owner agreed, by approving that plan, that
  it is accepted once the red lane's record is clear and every command in its Proof block
  passes. No standing order is needed for that. Ship such a gate only when
  `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh"` shows the step `accept`, and pass its
  `accepted:` line verbatim as `--accepted`: it says the gate was accepted on its proofs under
  `Demo by: agent`, that no demo was run, and that the owner did not run it (under a standing
  order whose confirmed brief lists the gate, it names the order). Any other step means no ship:
  `proof-missing` (the Proof block has no command) and `unread` (a build changed what only the
  owner decides) are the owner's. A gate whose plan says `Lane: short` (a script,
  `short-lane.sh`, read its files as only adding what the project's `short_lane` allows) ships
  the same way: it has no demo, `next-step.sh` shows `accept` once the red lane's one run is
  clear, and its `accepted:` line opens `Lane: short` (or names the standing order, which covers
  such a gate without its brief listing it); the done entry gains a `Lane: short (...)` line.
  Under the project's setting `"autonomy": {"demos": "run"}` a gate the agent demoed whole ships
  the same way: `next-step.sh` shows `accept` once the demo-runner's run of the whole brief passed,
  and its `accepted:` line opens `Project setting autonomy.demos = run`.
  Otherwise write no demo brief and launch no demo-runner. When the driver
  ran this skill, do not start drafting the next gate in the background: the driver drafts it
  next. If a proof fails, quote it and stop; the gate is not done.

  For a gate the owner demos, a session may start this skill
  itself the moment the owner says the sentence (`/serial-build:demo-brief` does, so the owner
  never types the command), and never on anything else: not a report, a test, a green check, or
  its own reading of what they meant. Then run:

  ```
  sh "${CLAUDE_PLUGIN_ROOT}/scripts/ship-gate.sh" <gate-slug> --accepted "<the owner's words, verbatim>"
  ```

  **The score.** Where the project's config has `score.command`, the script runs it last and
  records the number it prints in the done entry as a `Score:` line. The score only improves: if
  this ship would record a lower number than the last entry that carries one, the script refuses
  and writes nothing. That refusal is the owner's, whoever accepted the gate: show them both
  numbers and the gate the last one came from, and stop. Pass
  `--lower-score "<the owner's words, verbatim>"` after `--accepted "..."` only when the owner,
  in this conversation and about this score, said to ship with the lower one; never under a
  standing order, never on your own reading, and never to get past a score command that fails.

  The script decides, not you: it refuses unless the red record is clear and every proof in the
  plan passes (it runs them, or takes the pass `run-proofs.sh --plan` recorded in step 1 for this
  same commit, proof commands and tree), and while the driver holds a build's change to what only
  the owner decides that nobody has said they read (it lists them; show the owner, and only on
  their word that they read it run the `advance.sh --reviewed --max-steps 0` it names, then
  ship). With accepting words that name a standing order it ships through a hold that waits only
  on acceptance, and the done entry lists the held changes under "Unread when accepted"; name
  them in your last line. On success it writes the done entry (date, proof commands plus each red
  finding's reproduce command, what the red lane tried, the accepting words), removes the gate
  from the roadmap, lists unticked tasks, files the plan verbatim as the decision source
  `plan-<gate-slug>-<date>` (so a shipped gate's tasks, demo brief and red record stay readable),
  removes `docs/plan.md`, and runs the canon check. File each
  still-relevant unticked task as a roadmap gate through `/serial-build:intake`, and fix any FAIL.
  Where the config has `roadmap.active`, such a task is filed as a one-line `Later:` gate, and the
  ship has freed a place: `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh"` names the gate that
  joins.
  In a project that keeps one file per gate, the ship writes only that gate's files and leaves
  its line in the roadmap's index, the one file every gate shares, so that two branches shipping
  two gates never meet in it. On the default branch, clear the line with
  `sh "${CLAUDE_PLUGIN_ROOT}/scripts/ledger-migrate.sh" --prune` and commit the index with the
  handoff; on any other branch leave it, since every reader passes over it.
  If it refuses, quote why and stop; never work around it. It exits 0 once the gate has shipped,
  even if the canon check it runs afterwards fails; never run it twice for one gate. A red
  finding's reproduce command that only runs the finding's own test file with the project's
  single-file test command (`red.test_command`, the file under `red.test_paths`) is not listed in
  the done entry: the suite runs that file, so no later handoff runs it a second time.

  **The last gate of a stage.** When the script says the gate was the last of its roadmap stage,
  the owner owes one demo of the whole stage. Say so in your last line. It holds no gate: the
  next gate is planned as usual, and under a standing order the driver goes on.
- **Record a stage's demo only when the owner ran it this session and said the stage does what
  its Goal says.** `/serial-build:demo-brief stage <name>` writes the brief they run. Then:

  ```
  sh "${CLAUDE_PLUGIN_ROOT}/scripts/ship-gate.sh" --stage-demo "<stage name>" --accepted "<the owner's words, verbatim>"
  ```

  It refuses unless that stage's demo is owed and its brief is filed, and never takes an order's
  or a proof's words: a stage is accepted only by the owner.
- Otherwise, if `docs/plan.md` exists, tick its checkboxes to match what is actually done. Never
  change its scope or add tasks; a new task is a roadmap gate or an open question, filed through
  `/serial-build:intake`. If the owner has not said the sentence, open the plan with a line
  starting "Ask first:" that says what to ask them and what happens on each answer. A report, a
  test, or a green check never counts as acceptance.
- Anything the owner must be asked before work continues is an open question or an "Ask first:"
  line. Anything this session decided that the docs do not yet say goes through
  `/serial-build:intake`, not written ad hoc.

Commit per the project's commit policy, as "Handoff: <what moved or what waits, in plain words>".

## 4. Hand off

The next action is implicit: `docs/plan.md` if it exists, else `/serial-build:gate` on the first
written-out roadmap gate (or `/serial-build:intake` to write out the next one-line gate). Say
which in one line, as the command to run after `/clear` or in a new session, for example "next:
`/clear`, then `/serial-build:gate`". The ledger holds everything a cold start needs, so the next
session never inherits this one's context. `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh"` reads
the same ledger and prints the step and whether the owner is needed; and once a plan is approved,
the owner can start the driver with `/serial-build:advance`, which runs every step that needs no
owner, each in a fresh headless session, and stops when it needs them. Other plugins also ship a skill named handoff; always
name this one in full, `/serial-build:handoff`, when telling the owner what to run.

When a gate shipped and the next written-out roadmap gate has no draft
(`sh "${CLAUDE_PLUGIN_ROOT}/scripts/plan-draft.sh" status <next-gate>` exits 1), or has one that
was stopped before it was saved (exit 4: `start` resumes it), start drafting it now, without asking:

```
sh "${CLAUDE_PLUGIN_ROOT}/scripts/plan-draft.sh" start <next-gate>
```

and run the launch command it prints, which starts `/serial-build:gate --draft <next-gate>` in the
background from a worktree outside the project. Always keep its descriptive `--name`; it is what
the job list shows. Asking first buys nothing: the draft session writes only to its own branch,
and the owner approves the plan when `/serial-build:gate` takes the draft, exactly as for a plan
made from scratch. If a draft is already saved, the next command is `/serial-build:gate`, which
takes it.

When a gate shipped and `docs/roadmap.md` has items under `## Tooling fixes`, or the branch
the project's tooling-fix branch (`serial-build/tooling-fix`, or `serial-build/<folder>/tooling-fix`
for a project in a subfolder) waits to merge, name `/serial-build:tooling-fix` too: with no gate
active it can merge now.

Never launch a background session that builds. Building runs unattended only under the driver,
which the owner starts (`/serial-build:advance`).

## What stays out

- **No duplication.** Cite records by slug; never restate them. A summary that restates the
  architecture doc goes stale against it.
- **No secrets.** Name a credential and where it lives, never its value.
- **No handoff file.** Everything durable is already in the ledger, the open questions, or a
  decision record. If it is not, put it there.

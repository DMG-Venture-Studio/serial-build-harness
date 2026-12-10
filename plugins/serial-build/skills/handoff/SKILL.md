---
name: handoff
description: Ship a gate the owner has just accepted, re-run every proof, and close the session for a fresh agent. Use when the owner says a gate's acceptance sentence or asks to close the session; never unattended.
argument-hint: What the next session will be used for
---

Focus for the next session: "$ARGUMENTS" (empty means continue the current work).

Which project: the folder holding `.claude/serial-build.json` that the working folder is in. In
a session started above it (a monorepo's root), `cd` into that folder first, because the plugin's
scripts find the project from the working folder; the arguments may name it. When nothing says
which project and there is more than one, ask the owner.

Close this session so a fresh agent can continue without re-reading it. State lives in the gate
ledger (`docs/roadmap.md`, `docs/plan.md`, `docs/done.md`) and in `docs/open.md`; there is no
handoff file. The product owner is `owner.name` in `.claude/serial-build.json`.

## 1. Audit every proof

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/run-proofs.sh"` from the project root and quote its output.
It runs every command under `Proof:` in `docs/done.md` exactly as written, and reports a `Manual:`
entry as "manual, not re-run". Never run the proofs one by one instead: the script holds a marker
while it runs, so the end-of-turn stop check does not test a tree a proof has half-changed on
purpose (a planted-violation proof undoes its change only at its end). If it may outlast the
tool's timeout, run it in the background and wait for it; it exits 3 while another proof run is
live. A proof it says left the tree changed is a broken proof: undo what it left and file the fix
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

## 2. The red lane's verdict

If `docs/plan.md` exists, run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-status.sh"` and quote its
output. It checks that the red record is credible (every attempt listed, the raw output filed)
and runs each finding's reproduce command against the test exactly as the red lane wrote it.
It remembers its verdict for the exact tree, so asking again on an unchanged tree answers at once;
pass `--fresh` only after a change git cannot see, such as a reinstalled dependency folder.
Exit 1 means the gate does not ship this session: either there is no credible red run (run
`/serial-build:red`), or a finding is open (the builder fixes the code; a red test is pinned
until its gate ships, so deleting, weakening, or
editing one or its line reopens the finding rather than resolving it; a finding the owner
judges wrong is demoted only with `ship-gate.sh --demote`, and a test a fix had to change is
re-pinned only through `/serial-build:red`). Say which, in one line, consequence first. Once the
gate ships, `ship-gate.sh` releases its red tests: each is an ordinary test from then on.

## 3. Ship or record state

**A fix made during the demo is re-verified, not refused.** Before shipping, run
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

- **Ship the gate only when the owner ran its demo on the running product this session,
  including its break step, and said its acceptance sentence.** The demo-runner agent's passing
  run of the mechanical steps counts as part of that demo; when the plan says `Demo by: agent`,
  the owner reading that report, recorded on this code (`next-step.sh` shows the step `demo`), is
  their demo. Either way it is the owner's sentence that ships it.

  **Under a standing order (`--by-order`).** The owner may tell the driver to build until a later
  gate (`advance.sh --until <gate>`); that order is their sentence for every gate on the way whose
  approved plan says `Demo by: agent`. Ship such a gate only when
  `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh"` shows the step `accept`, and pass its
  `accepted:` line verbatim as `--accepted`: it names the order, says the agent ran the whole
  demo and it passed, and says the owner did not run it. Any other step means no ship. In this
  mode, do not start drafting the next gate in the background: the driver drafts it next. A session may start this skill
  itself the moment the owner says the sentence (`/serial-build:demo-brief` does, so the owner
  never types the command), and never on anything else: not a report, a test, a green check, or
  its own reading of what they meant. Then run:

  ```
  sh "${CLAUDE_PLUGIN_ROOT}/scripts/ship-gate.sh" <gate-slug> --accepted "<the owner's words, verbatim>"
  ```

  The script decides, not you: it refuses unless the red record is clear and every proof in the
  plan passes now, and while the driver holds a build's change to what only the owner decides
  that nobody has said they read (it lists them; show the owner, and only on their word that
  they read it run the `advance.sh --reviewed --max-steps 0` it names, then ship). Under
  `--by-order` it ships through a hold that waits only on acceptance, and the done entry lists
  the held changes under "Unread when accepted"; name them in your last line. On success it writes the done entry (date, proof commands plus each red
  finding's reproduce command, what the red lane tried, the owner's words), removes the gate from
  the roadmap, lists unticked tasks, files the plan verbatim as the decision source
  `plan-<gate-slug>-<date>` (so a shipped gate's tasks, demo brief and red record stay readable),
  removes `docs/plan.md`, and runs the canon check. File each
  still-relevant unticked task as a roadmap gate through `/serial-build:intake`, and fix any FAIL.
  If it refuses, quote why and stop; never work around it. It exits 0 once the gate has shipped,
  even if the canon check it runs afterwards fails; never run it twice for one gate.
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
(`sh "${CLAUDE_PLUGIN_ROOT}/scripts/plan-draft.sh" status <next-gate>` exits 1), start drafting it
now, without asking:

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

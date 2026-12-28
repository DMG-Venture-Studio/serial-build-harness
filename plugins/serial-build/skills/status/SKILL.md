---
name: status
description: Say what is in production, staged, in flight and in the backlog, plus open questions and spend; write roadmap or product updates from it. Use when the owner asks for status or an update.
argument-hint: Optional "roadmap update", "product update" (an email draft), or who it is for
---

Asked for: "$ARGUMENTS" (empty means a plain status for the owner).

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

## 1. Read it, never recall it

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/status.sh"` from the project root. It reads the same item
list the GitHub and Plane mirrors show (the ledger plus git's tags and the production ref), so
what you say matches what anyone sees there. Quote its facts; do not add a gate, a date or a state
it does not show. For what the gate in flight waits on, `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh"`
says exactly, and may take a few minutes when it re-checks the red lane's tests. If status says
where shipped gates are is unknown, say once how to fix it (`release.production` in
`.claude/serial-build.json`).

When the question is what is being built, what is next or what could start, run
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/status.sh" --ready --all` and quote its first line; never say
that nothing is running without saying what each pending gate waits for.

For a plain status, also run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/time-report.sh"` (`--days N` for
another period than the last 7 days, `--json` for the figures alone). It says where the drivers'
time went: total driver time and tokens against the period before, time by kind of step, the
gates that took longest, the stops for the owner and how long each sat, the red lane's runs and
their recorded cost, and ends with the biggest cost and what would cut it most. Quote it as it
is; add no figure it does not give. Where it says it found no driver step and the owner does run
the driver, say once that the driver's logs are in the temp folder its shell had (`TMPDIR`),
which a sandboxed shell does not see, so the owner can run the same command in a terminal.

## 2. Write what was asked

- **Plain status (default):** the four sections in a few lines each, consequence first: what a
  user can do in production today, what is accepted and waiting on staging and why (no release
  yet, or tagged and not promoted), what is being built and its step, what is next. Then
  "Where the time went": the time report's lines as it printed them.
- **Roadmap update:** backlog, in flight, staged (and why), in production, in that order, each
  gate in one line in plain words from its title, then the open questions that hold anything
  up. Written for someone who has not seen the ledger.
- **Product update:** written for the people who use the product, not the team: what is new in
  production since the last update (each released gate's acceptance words are the best source
  of what it does for them), what is coming soon (staged, then in flight), nothing internal (no
  slugs, red lanes, or ledger terms). Draft it as an email draft only when the owner asks and a
  mail connector is present; never send it.

Every term is defined where it first appears, and every reference says what it is.

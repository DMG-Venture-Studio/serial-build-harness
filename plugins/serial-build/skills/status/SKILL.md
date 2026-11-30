---
name: status
description: Say where the project stands, in the four places a product or roadmap update asks about - what is in production (by release), what is staged on staging and why, what is in flight and in which step, and the backlog - plus open questions and what is billing. Also writes a roadmap update or a product update email from that, on request. Use when the owner asks what is going on, for a status, a roadmap update, a product update, release notes for people, or a summary across the project.
argument-hint: Optional "roadmap update", "product update" (an email draft), or who it is for
---

Asked for: "$ARGUMENTS" (empty means a plain status for the owner).

## 1. Read it, never recall it

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/status.sh"` from the project root. It reads the same item
list the GitHub and Plane mirrors show (the ledger plus git's tags and the production ref), so
what you say matches what anyone sees there. Quote its facts; do not add a gate, a date or a state
it does not show. For what the gate in flight waits on, `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh"`
says exactly, and may take a few minutes when it re-checks the red lane's tests. If status says
where shipped gates are is unknown, say once how to fix it (`release.production` in
`.claude/serial-build.json`).

## 2. Write what was asked

- **Plain status (default):** the four sections in a few lines each, consequence first: what a
  user can do in production today, what is accepted and waiting on staging and why (no release
  yet, or tagged and not promoted), what is being built and its step, what is next.
- **Roadmap update:** backlog, in flight, staged (and why), in production, in that order, each
  gate in one line in plain words from its title, then the open questions that hold anything
  up. Written for someone who has not seen the ledger.
- **Product update:** written for the people who use the product, not the team: what is new in
  production since the last update (each released gate's acceptance words are the best source
  of what it does for them), what is coming soon (staged, then in flight), nothing internal (no
  slugs, red lanes, or ledger terms). Draft it as an email draft only when the owner asks and a
  mail connector is present; never send it.

Every term is defined where it first appears, and every reference says what it is.

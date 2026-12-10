---
name: release
description: Propose a release of what the owner accepted, check staging, and on their yes tag and promote it to production. Use when gates have shipped since the last release or the owner asks to release.
argument-hint: Optional previous tag to release from, default the project's newest release tag
---

Previous release asked for: "$ARGUMENTS" (empty means the project's newest release tag, or none).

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

A release is a `v*` tag (`<prefix>v*` where `release.tag_prefix` is set, as in a repository holding several projects); the project's release workflow promotes the tagged commit to production,
where customers meet it. So the agent proposes and the owner (`owner.name` in
`.claude/serial-build.json`) decides, every time. Gates are accepted on staging after their code is
on `main`, so the tip of `main` usually holds a gate still being built; the release is therefore
the newest commit with no gate in flight, where everything on it was accepted.

## 1. Propose

From the project root, run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/release-prefix.sh"`. It prints the
pattern of this project's release tags (`tags:`) and the previous release (`previous:`, a tag or
`none`); use that tag below unless the arguments name one. Exit 3 means the repository holds other
projects and this one's tags have no prefix yet, so its versions would count on from theirs: put
its question to the owner, record the answer as it says, commit it, and run it again. Then run:

```
sh "${CLAUDE_PLUGIN_ROOT}/scripts/release-check.sh" <previous-tag | none>
```

- Exit 0: it prints `commit:`, `version:` and the release notes. Put the proposal to the owner in
  a few lines, consequence first: the version, the gates it carries (each one line, from the
  notes), what it leaves out because it is still in flight (the commits after the proposed one,
  `git log --oneline <commit>..HEAD`), and the question "Release <version>?". The version raises
  the minor number for a new gate and the patch number when only regression fixes shipped; say so
  if the owner may want it otherwise.
- Exit 3: nothing to release. Say why in one line and stop.
- Exit 1: refused. Quote each reason; a done entry that fails its checksum or lacks its
  acceptance is fixed through the ledger (never by hand-editing `docs/done.md`), then propose
  again.

## 2. Staging and production, before asking

Read `release` in `.claude/serial-build.json`: `production` (the git ref production deploys from),
`promote` (the command that moves it, with `{commit}` and `{tag}` to substitute) and `verify`
(the command that shows production healthy). Then, before putting the question:

- **Where production follows `main`** (`production` is `origin/main`, no `promote`): every
  accepted commit is already live. The release is a record, not a deploy; say so, and propose it
  only to mark a version.
- **Where a promote command moves production:** fetch, then check that staging ran the proposed
  commit and that what it carries is what the owner accepted there (its gates' demos ran on
  staging). Run the promote command's own dry run where it has one (`--dry-run`) and quote what
  it would refuse. A refusal is stated in the proposal, never worked around.
- `sh "${CLAUDE_PLUGIN_ROOT}/scripts/status.sh"` gives the full picture to quote: what is in
  production now, what this release adds, and what stays staged and why.

## 3. Tag and promote, on their yes only

Only when the owner says yes, in this session, to that version and that commit:

```
git tag -a <version> <commit> -F <a file holding the release notes>
git push origin <version>
```

The pushed tag starts the release workflow, which runs `release-check.sh <previous-tag> --at <version>`
and publishes the release with links to its gates' issues. Then, where `release.promote` is set,
run it with `{commit}` and `{tag}` filled in and quote its output; on success run `release.verify`
where set and quote it. If the promote refuses or fails, say so and stop: never retry with
different arguments, force a push, or move production any other way. Report in a few lines what
is now in production, what stays staged, and the release workflow's run link
(`gh run list --workflow release --limit 1`).

Never tag or promote on anything but their yes: not a standing approval, a green check, or a
standing order to build until a gate. A fix for a crashed production (a failing health check or a crashed
deploy) follows the project's own incident rule, not this skill.

---
name: release
description: Propose a release of everything the owner has accepted, and tag it once they say yes. The release is the newest commit with no gate in flight, not the tip of main, so a gate still being built never reaches production. Use when gates have shipped since the last release, when the driver says a release is ready, or when the owner asks to release.
argument-hint: Optional previous tag to release from, default the newest v* tag
---

Previous release asked for: "$ARGUMENTS" (empty means the newest `v*` tag, or none).

A release is a `v*` tag; the project's release workflow promotes the tagged commit to production,
where customers meet it. So the agent proposes and the owner (`owner.name` in
`.claude/serial-build.json`) decides, every time. Gates are accepted on staging after their code is
on `main`, so the tip of `main` usually holds a gate still being built; the release is therefore
the newest commit with no gate in flight, where everything on it was accepted.

## 1. Propose

From the project root, find the previous release with `git describe --tags --abbrev=0 --match 'v*'`
(none when there is no tag), then run:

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

## 2. Tag, on their yes only

Only when the owner says yes, in this session, to that version and that commit:

```
git tag -a <version> <commit> -F <a file holding the release notes>
git push origin <version>
```

The pushed tag starts the release workflow, which runs `release-check.sh <previous-tag> --at <version>`
itself and promotes only when it passes. Report what was tagged and that the workflow is running,
with its run link from `gh run list --workflow release --limit 1` where the project has one.

Never tag on anything but their yes: not a standing approval, a green check, or a standing order
to build until a gate. A fix for a crashed production (a failing health check or a crashed
deploy) follows the project's own incident rule, not this skill.

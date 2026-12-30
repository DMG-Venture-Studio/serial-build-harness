---
name: check-in
description: The half-hourly check-in on an unattended serial-build run - stops and cuts waste first, restarts what stopped for an environment reason, ships and starts what is ready, then reports in five lines. Scheduled by itself as `/loop 30m /serial-build:check-in` once a driver starts; run it once by hand any time. Not for a session that is building a gate.
argument-hint: Optional project folder, in a session started above several projects
---

Arguments: "$ARGUMENTS".

The check-in is the net under an unattended run, not its signal: the driver (`advance.sh`) and the
lanes (`lanes.sh`) run by themselves and stop for the owner on their own; this catches what stops
or stalls without saying so, and what costs more than it catches. One session at a time runs it:
the one that started the driver, or the coordinating session. It is scheduled once the driver
starts (`autostart.sh` says so, and so does the session start while a driver runs), because a
`/loop` lasts only as long as the session that made it.

Which project: the folder holding `.claude/serial-build.json` that the working folder is in, or
each project `sb_projects` finds from a monorepo's root; `cd` into each in turn. Logs are in the
state folder `advance.sh` prints (`<state>/advance/`); `driver.pid` there names the running
driver.

1. **Look.** For each project: whether a driver runs (`driver.pid`, and `pgrep -fl 'advance.sh|lane.sh|lanes.sh'`),
   the last lines of its newest driver log and step log, `sh "${CLAUDE_PLUGIN_ROOT}/scripts/next-step.sh"`,
   and, where the fleet is installed, `fleet status --json`. Docker's memory against its limit when a stack runs.
2. **Waste first, before reporting anything.** A step's time is its cost; budgets, unless the
   project's CLAUDE.md sets its own: an accept or ship session 20 min; a hold review 10; a pre-ship
   proof run 30; a red run 45; a build session 45; build time per gate across sessions 3 h (past
   that the gate is too big: split it through `/serial-build:intake`).
   - Over budget, read what the step is doing now. Writing the gate's own code and tests: let it
     run and note it. Fighting hooks, fixtures, flaky tests, reviews, docs or anything outside the
     gate: stop it, fix the cause, and restart the driver.
   - The same for a step repeating what CI runs, the whole test suite above all. Kill a test
     process past 12 GB.
   - Stop only what the driver, the lanes or this session started, by its pid. Never report a
     stall as status and leave it running.
3. **Losses that look like progress.**
   - A hung command: if a step's newest transcript (its session file, or `subagents/*.jsonl` under
     it) has not changed for 15 minutes, find the waiting child process and stop only that.
   - Lanes' unpushed commits: back each up (`git bundle create <file> HEAD ^origin/main`, through
     `fleet exec` for a lane on a worker), and say a lane is backed up only when the bundle exists.
   - A pull request that is `CONFLICTING` with no checks: GitHub starts no CI on it and
     `ship-gate.sh` waits up to an hour for one. End the wait with a failed commit status whose
     context says what to do, then merge `main` into it.
4. **Stopped drivers.** No driver runs, or its log ends on a stop:
   - An environment reason (a crash, a timeout, the two-hour step cutoff, a tool that went away):
     fix it, look first for a load it left running, and restart with
     `sh "${CLAUDE_PLUGIN_ROOT}/scripts/autostart.sh"`, which waits while the fleet says this Mac
     is too loaded.
   - A question with a recommendation, no spend beyond the standing approvals, nothing destroyed,
     and no new noun or person: take the recommendation, record it as taken by the session watching
     the run (never as the owner's words), and restart.
   - A stop only the owner can clear (spend past the allowance, something not undoable, a new
     key or login) waits for the owner: say it in the reply, consequence first.
   - Nothing stopped it and a step is ready: start it (`autostart.sh`).
5. **Ship.** Push what has shipped, open its pull request, merge when CI is green.
6. **Free capacity.** `sh "${CLAUDE_PLUGIN_ROOT}/scripts/status.sh" --ready --all` says of every
   pending gate whether it is running, ready, or what it waits for. Fill each free slot from the
   ready ones: a written-out gate, start (`lanes.sh`, or the driver; with `lanes.sh` in the
   background, start `lanes.sh --wait-stop` in the background beside it, the same way, handle what it
   prints, and start it again); a one-line gate, have an agent
   write it out and plan it now. Where a line waits for something with only part of its work, split
   off the part that needs nothing and start that. Where the config has `roadmap.active`, a one-line
   gate is written out only while the list that command prints has room, and only the "next to
   join" it names, and with `lanes` on, not by hand at all (`lanes.sh` starts its lane); a part
   split off is filed as a one-line gate like any new work. Say that nothing is running only together with
   that list. Test runs over about 3 minutes go to a worker (`fleet exec`, `fleet test`) while one
   has room.
7. **Plugin.** `sh "${CLAUDE_PLUGIN_ROOT}/scripts/doctor.sh"`: a newer serial-build is published,
   update it and turn on its new settings in one small pull request. A driver restarts itself on
   the new version between steps.
8. **Cut.** Any step since the last check-in that names no failure only it catches, or costs more
   than it catches, is cut now in one small pull request, merged on the project's fast checks,
   without asking: in the project's config, rules, hooks or check tooling, the pull request saying
   what the step cost and what still catches its failure (that text is the record). The owner
   settled on 2026-12-24 that this covers a cut that loosens a floor too: make it, and name it in
   the reply. A project's own rule that is stricter wins: where its CLAUDE.md says the owner is
   asked before a cut loosens a floor (or a rule it names, such as keeping one user's data from
   another), put that cut to the owner and make the rest. A cut the plugin itself needs (a step of the harness, not of the project) goes to
   the harness as an issue or a message to its session, with the same numbers. A cut that would
   take over an hour and blocks no gate waits until it does.

`time-report.sh --brief` gives the time by kind of step since the last check-in, for steps 2 and 8.

Reply in at most five lines: what you stopped, restarted or cut and why, then status (each
project's gate and step, and any stop that waits for the owner). Say nothing changed if nothing
did.

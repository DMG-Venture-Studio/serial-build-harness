---
name: red
description: Send a fresh agent that did not build the active gate to break it, returning failing tests or "nothing found", and fix what it finds. Use on every gate before handoff, once the builder thinks it is done.
argument-hint: Optional gate slug, default the gate in docs/plan.md
---

Gate asked for: "$ARGUMENTS" (empty means the gate in docs/plan.md).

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

The red lane exists because a gate proven green by the session that built it tends to cover
only the scenario it was written for. A reviewer whose goal is to make things fail finds what
the builder's own checks cannot. This skill runs that reviewer and records what it reproduces
where the handoff can check it mechanically. You, the session running this skill, are not the
breaker: you brief it, give it a clone of the repository to work in, and record what it brings
back. Nothing in the project is locked while it works.

Scripts are under `${CLAUDE_PLUGIN_ROOT}/scripts`; run them with `sh` from the project root.

Run this skill in a fresh session (after `/clear`, or a new or forked one), never in the builder's.
Every orchestration step re-reads the session's whole context, so in a builder session hundreds
of thousands of tokens deep the orchestration costs as much as the breaker. A fresh session also
keeps the builder's reasoning away from the brief. If this session already holds the build, say so
and tell the owner: "next: `/clear`, then `/serial-build:red`".

## When to run

- **Once the builder believes the gate is done**, the usual case.
- **A partial run, earlier**, when the builder is blocked for 30 minutes or more on something
  outside the repository (CI, a platform deploy, an account the owner must create) and some of
  the gate's slices are finished. Finished code otherwise waits hours to be attacked. Brief with
  `red-brief.sh --partial "<the finished slices, in words>"` and file with `red-file.sh --partial`.
  Nothing keeps the builder out while it runs: the agent attacks a clone of the commit the
  snapshot recorded, and code that changes meanwhile is named when the run is filed (step 5),
  for the run before handoff to attack. Its findings go to the
  red-fixer as in step 9, but no delta run follows them: the next red run is the run before
  handoff, once the builder has finished, briefed with `--delta` (red-brief.sh sees the partial
  run and briefs a full attack on everything built since, plus the attacks the partial run listed
  as not yet built). The partial run and that one together meet the list's minimum; a partial
  run alone never does. Without an outside wait, a partial
  run only costs one more run.

## 1. Preconditions

- `.claude/serial-build.json` has `red.test_paths`, which tells a test from the code under test.
  Check with `sh "${CLAUDE_PLUGIN_ROOT}/scripts/check-config.sh"`; without it, stop and say so.
- When it has `threat_model` (the section saying which actors and setups the project's checks
  defend against), check-config.sh must read it without an ERROR: red-brief.sh copies it into
  every brief and refuses while it names nothing it can read. A failure that needs a setup it
  excludes comes back under "For intake, not findings", never as a finding, so the red rounds
  are spent on what can actually happen. With none declared, every brief still sends contrived
  setups to intake.
- Every brief also carries the rule for what counts at all, whatever the project: a red finding
  counts only when the product gives or serves a wrong answer, loses or half-writes data, breaks
  one of the project's floors, leaves work in a state the next run does not repair, or makes
  something a user depends on fail or hang. How a failure is worded for whoever operates the
  product, a traceback where a one-line refusal was meant included, is listed for intake and is
  never a finding. The project's threat model adds to that rule or narrows it.
- A failure that needs the project's own authors to disguise something on purpose is listed for
  intake, never a finding, unless the threat model names it in scope. Examples are a lookalike
  letter or an invisible or control character, written into the project's own source or text to
  slip past a check. The same holds with no threat model. A lookalike in input the product is
  given from outside still counts.
- `docs/plan.md` exists and names the gate. The red lane attacks the active gate only.
- The gate's work is committed. The breaker works in a clone cut from the last commit, so
  uncommitted work would go unattacked; the snapshot below refuses until it is committed.
- The tests can run in a clone. A clone has only what git tracks, so `red-guard.sh clone` adds
  what the tests need by the rule Claude Code uses for an agent's worktree: it copies every
  ignored file a `.worktreeinclude` names (`.env`) and links every folder
  `worktree.symlinkDirectories` names in `.claude/settings.json` (`node_modules`, `.venv`).
  `/serial-build:scope` writes both. A linked dependency folder is the project's own: a package
  installed there in editable mode still points at the project's source, not the clone's, so
  where the tests import the product that way, have the breaker's test command set the import
  path to its workspace (`red.test_command`).
- The breaker can write in its clone, which is outside the project, under the temp folder
  (`<temp>/serial-build-<uid>/<project key>/red-clones/`). Claude Code accepts edits without
  asking only in the session's working folders, so a session that does not bypass permissions
  needs `<temp>/serial-build-<uid>` among them first: `/add-dir`, `--add-dir` on the command
  line (in `SB_CLAUDE_ARGS` for the driver's headless runs, which cannot answer a prompt), or
  `permissions.additionalDirectories` in the settings.

Planning the next gate need not wait for this one to ship. If the next written-out roadmap gate
after this one has no draft (`plan-draft.sh status <next-gate>` exits 1, or 4 for a draft stopped
unsaved, which `start` resumes), start one now:
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/plan-draft.sh" start <next-gate>`, then run the launch command
it prints. Nothing done in the repository while the breaker works can void its run: not a new
branch, worktree or upstream, not another session's commit, not a test run's caches.

## 2. Snapshot

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-guard.sh" snapshot`. It records the commit the run is a
verdict on, and nothing else: no lock is taken, no file is watched, and nothing has to be stopped
first (the dev stack, a watcher, a test run in another session may all go on). It refuses while
the gate's work is uncommitted, and while an earlier run is still out: file that one (step 5), or
drop it with `sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-guard.sh" abort`, which deletes its clones.

**When the project moves while the run is out.** The run stays a verdict on its commit, named on
its run line ("Cut from"), and nothing voids it. At filing, `red-file.sh` looks at what the
gate's own changes moved since that commit (its own first-parent commits, and edits not yet
committed), only at files git tracks, outside `docs/` and the test paths. A red run is scoped to
the gate's own code: a catch-up merge (origin/main into the lane) that brought in only other gates'
files moves nothing, since those were attacked in their own gates' lanes; only what the merge
itself changed against every parent (a conflict resolution) counts as the gate's.

- Nothing moved (a commit to `docs/` or to another project of the same repository, a catch-up
  merge of other gates' work, a new branch, a cache, an untracked file): the run is filed as it is.
- The gate's code moved (committed or not): the run line names the files, and a first run is
  filed as a partial run. By the rule partial runs already follow, it meets the plan's "Tried to
  break" list only together with the run after it, and `red-brief.sh --delta` briefs that run to
  attack, in full, what the gate's own changes moved since the commit the first one attacked. A delta run stays a delta
  run and names what moved; run another delta on it before the handoff.

So do not hold other work for a red run, and never throw one away because something else was
committed. A finding whose test fails only because of what moved is not a finding (step 6).

## 3. Brief a fresh agent in its own clone

Generate the brief; never type it. From the project root:

```
sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-brief.sh" --out "<a folder outside the project>" [--lane <name>] [--delta | --partial "<finished slices>" | --short | --top-up] [--quarantine <folder>]
```

Use the session's scratch or temp folder for `--out`, so nothing of the run is written into the
project. It cuts the agent's clone (`red-guard.sh clone`: the whole repository at the snapshot's
commit, outside the project, with a `.git` of its own and no remote), writes `brief.md` and the
context pack `pack.md` (`brief-<lane>.md` and `pack-<lane>.md` for a lane), and prints where the
agent works and the one line to brief it with: "Read <brief> and follow it." The brief is
generated from what is on disk, never the builder's reasoning or this conversation's account of
the work: the instruction that the agent did not build the gate; its workspace, the project's
folder inside the clone; the acceptance sentence, Proof, and roadmap section; what counts as a
finding; the attack order (the surface the demo and the acceptance sentence depend on first, the
plan's Supporting items after); the "Tried to break" minimum; the run's mode; the test paths and
the single-file test command (`red.test_command`; never the `checks.on_stop` suite, which costs
minutes per run); the pack's path; and the report form from `agents/red-breaker.md`, which
red-file.sh reads mechanically.

Launch the `serial-build:red-breaker` agent with that one line as its prompt and no worktree
isolation: the brief already names the clone it works in, and a worktree would only be a second,
empty checkout to clean up. Nothing it does there reaches the project or its `.git`. Pass as the Agent call's `model` whatever `sh "${CLAUDE_PLUGIN_ROOT}/scripts/agent-model.sh" red-breaker` prints (the project's pick under `agents`); when it prints nothing, pass none. Whether the
harness runs it in the foreground or the background, this session and every other may go on
working in the project meanwhile.

**A gate in the short lane gets one run.** When `next-step.sh` names `/serial-build:red --short`
(the plan says `Lane: short`, and `short-lane.sh` still reads the gate's diff as only adding what
the project's `short_lane` allows), brief one breaker with `red-brief.sh --short` and no
`--lane`, whatever `red.lanes` holds: the brief lists the files the gate added, tells the agent
to attack those and where they meet the code they plug into, and keeps the plan's "Tried to
break" list as its minimum. File it with `red-file.sh --short`, so the run line says
`Short run.`. If it finds something, the fixer fixes it as in step 9, and no delta run follows:
run `next-step.sh` instead. It reads the diff again, and a fix that touched a file outside the
short lane moves the gate to the full lane (`Lane: full (promoted at ...)`), after which
`red-status.sh` no longer accepts the short run and this skill runs the full red lane on it,
every lane, briefed without `--short` or `--delta`. Never pass `--short` for a gate
`next-step.sh` did not name it for; both scripts refuse.

**Lanes.** When the config has `red.lanes`, run `red-brief.sh --lane <name>` for each lane and
launch one breaker per lane, all at once, after the one snapshot. Each brief tells its agent that
the whole "Tried to break" list is its minimum and its job is to go past it in its slice (in a
measured gate only one of sixteen accepted findings came from running a listed attack as written;
seven were neighbours of one and eight were beyond the list), that subprocess and timing attacks
are the first lane's alone, and to name its test files `red_<lane>_<what>` (a collision voids the
run). Each lane gets a clone of its own. When all lanes return, file them as one run:
`red-file.sh` with one `--output` per lane. A delta run uses one breaker.

**A run may brief only some lanes.** Standing rule: skip a lane whose `paths` are only check
tooling (the project's own checks, hooks, and CI scripts, not product code) when the gate's last
pre-push adversarial report on those paths, where the project runs one, ended in an approving
verdict ("Approve as is" or "Fold and approve"). A breaker there would attack code a reviewer has
just approved: in the source project one breaker run cost 150k to 230k tokens and 20 to 25
minutes, and the fix rounds it started cost more. Never skip the first lane by this rule, since
it holds every subprocess and timing attack; any other skip is the owner's call. Each lane that
runs still meets the whole "Tried to break" list. File the run with one
`--skipped "<lane>: <why>"` per lane not briefed, naming the report, so the record says which
lanes ran and why the others did not.

**The project's thresholds.** A project may set `red.thresholds` and `red.delta_paths` in its
config to spare runs that could find nothing (`red-skip.sh` applies them; each is off unless set).
`no_product_change` and `clean_run_ends` never reach this skill: `next-step.sh` records those
skips itself, with no model. A project that runs red by risk names in each lane's `paths` only
its shared code and the surfaces an outsider reaches. With `no_product_change` on, a gate whose
own changes lie outside every lane then gets no red session at all.


- `untouched_lanes`: before a full run, `sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-skip.sh" lanes`
  prints each lane after the first whose paths the gate does not touch, as `<lane>: <why>`. Brief
  none of them, and pass each line to `red-file.sh --skipped` as it is.
- `no_product_change` and `clean_run_ends`: `next-step.sh` applies these itself, writing a
  `Red skipped:` line into the record and naming the step after the red lane, so this skill is
  not invoked for them. After a run that found nothing, never start another full run on the same
  code: when `next-step.sh` names `/serial-build:red --delta` after a clean run, the gate's own
  changes moved product code since it was cut (a catch-up merge of other gates' work never does),
  and the delta run attacks only what moved.
- `class_fix_ends`: after the fixes (step 9), the loop ends with no delta run once every kind
  the run found was fixed across the repository and its commit's Elsewhere line says where
  (`red-skip.sh class-fix`, step 9's item 3). The fixer fixes the kind outside the gate's reach
  too, shipped code included, instead of leaving it for intake.
- `red.delta_paths`: after the fixes (step 9), run
  `sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-skip.sh" delta` before a delta run. Exit 0: the fixes
  touch none of the shared paths, so run `red-skip.sh delta --write` instead of the delta run; it
  records and commits the skip, and the loop ends there (step 10). Exit 3: the delta run is due.

A hook fences the breaker while it runs (writes outside its clone's test paths and git commands
other than read-only ones are refused), but the fence is advisory. The guarantee is that only
tests come home from the clone and each finding is run again in the project, where nothing else
the agent did exists (step 5).

## 4. While it runs: watch for a stall

In measured runs about half of the breaker's wall clock was API requests that hung, and a stall
over five minutes also expires the prompt cache, so the whole context is written again at a
higher price. If the harness runs the breaker in the background, check on it every few minutes.
When ten minutes pass with no new tool call or output from it, tell the owner it looks stalled,
what it was last doing, and the choice: wait, or stop it and salvage the run (below). Never stop
it on your own judgement.

## 5. File the run, in one call

Save each agent's full response, verbatim, with the Write tool, to a file outside the project
(the session's scratch or temp folder). Then run:

```
sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-file.sh" --output <response file> --cost "<duration>, <tokens>"
```

- Order matters, so a re-pin can tell the test still catches the bug:
  - Before filing, run the project's formatter or lint fix (what its commit hook runs) on the red
    tests the agent wrote, so the blob red-file.sh records is the one the commit keeps.
  - With `red.check_command` set, red-file.sh runs it (the project's lint and type checks on one
    file) on each finding's test file before pinning, and refuses with nothing recorded when one
    fails. Fix what it reports without changing what the test asserts, then file again.
  - File and commit the record before any fix is written or committed. red-repin.sh tests a
    changed test on the commit the run was cut from, so an early fix does not block it, but
    the record is the verdict on the code the run attacked.
- Every clone cut for the run is imported without being named.
- `--cost` is the duration and token count the harness reported for the agent, so the done entry
  states what the red lane really cost.
- `--delta` for a delta run, `--partial` for a partial run, `--short` for a short-lane gate's one
  run, `--top-up` for a top-up run, so the run line says which.
- When it refuses a report that names no attempt for some of the plan's listed attacks (`[T4]`),
  do not start a new run: send the same agent the list red-file.sh printed, have it attempt each
  and add one line per attack, and file again. Pass `--leave-uncovered` only when the agent
  cannot be reached; the next run is then a top-up.

**A top-up run.** When `next-step.sh` names `/serial-build:red --top-up` (or `$ARGUMENTS` holds
`--top-up`), the record covers every listed attack but a few, which it names. Brief one breaker
with `red-brief.sh --top-up` (its minimum is only those attacks) and file it with
`red-file.sh --top-up`. It counts with the run before it; it is not a fix round.
- `--skipped "<lane>: <why>"` for each lane of `red.lanes` this run did not brief (step 3); the
  run line names it and the filed source says why. Fewer outputs than lanes is otherwise fine.

Besides the drafted section it prints the findings' kinds (fix each once); anything the agent put
under "For intake, not findings" (how a failure is worded, a setup outside the threat model, or
anything outside the gate: file those through `/serial-build:intake`, never into the plan; none
of them is recorded as a finding); the files that moved in the project while the run was out
(step 2); and, on the second delta run with findings, a STOP line (see step 9).

It does, in order, and stops at the first that fails:

1. Reads the responses. A finding it cannot read stops everything, with nothing done.
2. `red-guard.sh verify`: which tracked files of the project, outside `docs/` and the test paths,
   the gate's own changes moved since the commit the run was cut from (not what a merge of
   another branch brought in). This never voids the run. Untracked and ignored
   files (`.pytest_cache`, `__pycache__`, `node_modules`, a `.env`) are not looked at.
3. `red-import.sh --remove`: copies home only the files under the test paths that the agent
   created or changed in its clone, then deletes the clone. A tracked file it changed outside
   the test paths, or a test it deleted, stays in the clone and is listed; a commit it made
   there changes nothing; the caches its test runs left are ignored.
4. Re-runs each finding's Reproduce command from the project root. One that passes now (among
   them any that failed only because of something the agent changed in its clone), or whose test
   did not come back, is recorded as an attempt that found nothing, saying why.
5. Files the response verbatim as `docs/decisions/sources/red-<gate-slug>-<YYYY-MM-DD>.md`
   (`-2`, `-3` for later runs that day), so a finding the builder later questions can be checked
   against what the agent actually said.
6. Appends the run to the plan's `## Red` section, each finding with its test's blob hash, and
   prints what it wrote.

Only one thing voids a run now: two lanes that wrote the same test file (or a project `on_edit`
rule that changes other files while the tests are imported). Nothing is recorded in the project,
and the void is remembered and written above the next run's line. Salvage the run (below), drop
it with `red-guard.sh abort`, and start again from step 2. If the import says a test file was
changed in the project after the run was cut, nothing is void: settle that file (commit it, or
restore it) and run `red-file.sh` again.

**Salvaging a voided run.** A voided run's tests are not thrown away, and they are not trusted
either. `red-file.sh` prints the command:
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-import.sh" <each clone> --quarantine "$(mktemp -d)" --remove`.
It copies only files under the test paths into that folder, outside the project, and records
nothing. Brief the next run with the quarantine folder's path and the voided run's raw output:
judge each quarantined test, write the ones that still reproduce into its own workspace, and then
go past them. A salvage run costs about half a fresh one. Every test the clean run brings back is
re-proven by step 4, as any other.

## 6. Judge each finding

The script checks that each finding fails now; only you can check that it fails for the reason
the agent gave. Read each recorded finding against the raw output and run its test once. One that
fails for another reason (a typo in the test, a missing fixture, code that moved in the project
while the run was out) is not a finding, and neither is one that is only about how a failure is
worded: that goes to `/serial-build:intake`. Before the
first commit, rewrite its bullet under "Attempts that found nothing" in the form red-file.sh uses,
`- <what it claimed>: <what happened instead> (red-<slug>)`, so it no longer starts with
`- red-`; lower the run line's `<n> findings` by one (the attempts count stays); and remove its
test file if nothing else uses it. Change nothing else. Then run
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-status.sh" --record`, which checks the uncommitted record,
and fix the section until it passes. After it is committed, change a run's line or findings only to
correct a mistake in the record itself, such as a miscounted attempt number, in a commit of its own
that says what was wrong; never to clear a finding.

## 7. What the record holds

The section `red-file.sh` drafts has this shape; this is the one edit to the plan this skill
makes:

```
## Red

Voided red run: <YYYY-MM-DD>, <cost>. Why: <what changed>.

Red run: <YYYY-MM-DD>, <n> attempts, <n> findings. Source: `red-<gate-slug>-<YYYY-MM-DD>`.[ Delta run.| Partial run.][ Lanes skipped: <lane>.] Cut from `<commit>`.[ Code moved while it ran: <n> file(s) not attacked as they now are (<files>).][ Elsewhere due.] Cost: <duration>, <tokens>.

- red-<slug>: <what breaks, consequence first>. Kind: `<class>`. Test: `<test file path>@<git blob hash>`. Reproduce: `<command>`.

Attempts that found nothing:
- <attack>: <what was run, what happened>
```

- `<git blob hash>` is `git hash-object <test file path>` at filing: the pin. From filing until
  the gate ships, the handoff reopens a finding whose test file is deleted or changed from that
  content; a pinned test is fixed by fixing the code, never the test. When the gate ships the pin
  is released (`ship-gate.sh` says which tests), and the file is an ordinary test from then on:
  any later change may edit it under the project's normal checks. `red-pins.sh check <path>` says which a file is.
- `Cut from` is the commit the run attacked. `Code moved while it ran` names the tracked files
  of the project the gate's own changes moved since it, at filing (step 2).
- `Elsewhere due` marks a run with findings: before the gate ships, each kind fixed needs its
  `Elsewhere (red-<slug>):` line, which lives in the body of the fix's commit, never here (step 9).
- Every attempt is listed: the fruitless ones here and the rest as findings, adding up to at least
  the declared count, which is at least the number of bullets on the plan's "Tried to break" list.
- A finding may wrap onto indented lines; it is read as one bullet.
- A later run adds its own `Red run:` block under the same section; earlier findings stay.
- Until the gate ships, never edit a finding's test, and never edit its line to clear it.
  `red-status.sh` compares the test with the recorded hash and reopens the finding when it
  changed. No script compares the line with what was first committed: the commit and the pull
  request's diff show the edit.

## 8. Commit, then check

The record counts only once committed. Commit the imported tests, the raw output, and the plan's
Red section as "Red: <gate-slug>, <n> findings". The tests are committed failing, on purpose, so:
if the gate is being built on its own branch, commit there. If the work is on the default branch,
say before committing that continuous integration and any pre-commit test hook will fail until
the fixes land, and ask the owner whether to commit now or on a new branch for the gate. With no
owner to ask (a headless run, such as one the driver started), never commit failing tests to the
default branch: create the branch `gate/<gate-slug>` from where you stand, commit there, and say
so in the report's first line, so the owner learns where the gate's work now lives.

Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-status.sh" --record` before this commit: it
checks the uncommitted record. After committing, run
`sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-status.sh"`; its findings are expected to be OPEN until the
builder fixes them.

## 9. The fix and delta loop, chained

A run with findings is not handed back to the owner to `/clear` and type the next step; each of
those waits measured longer than the breaker runs themselves. This session chains the loop,
holding only file paths and verdicts, never the code, and every agent it launches starts fresh:

1. **Fix.** Launch the `serial-build:red-fixer` agent in the project (no worktree; its model as
   `agent-model.sh red-fixer` prints, if anything), with the one
   line "Fix the red findings in docs/plan.md's Red section, following your instructions." It is
   a fresh builder, never the breaker. With `red.thresholds.class_fix_ends` on, add to that line:
   "The project ends the loop on a class fix: fix every place the kind occurs in the repository,
   shipped code too, and run the one test through all of them.". It fixes each kind once, in the one place the class should
   be handled, with one table-driven test that enumerates the class (for a write that can be cut
   short: every step it can stop after, times every entry point that starts it), not one patch
   and one test per reported case. It does not fix how a failure is worded: that was never a
   finding. A kind drawn from an open-ended input set (characters, encodings, formats, paths) is
   closed on this first round with an allow-list or a closed rule, never a longer deny-list. When
   it cannot be closed without changing what the gate decides, the fixer leaves that kind and
   reports it under "Structural choice needed".
   Before the change, a deny-list of lookalike letters met a new script at each delta run until
   the STOP. Point fixes are what kept a measured gate looping for three rounds; the class fix
   took fourteen minutes and closed five findings.
2. **Read its report.** "Looks wrong" items go to the owner (below); one it marks "wording only"
   is demoted on the owner's word and filed through `/serial-build:intake`. "Tests that must
   change" go to a re-pin judgement (below). "Shipped red tests changed" need nothing from the
   owner: a shipped gate's red test is an ordinary test, and the fixer's commit already carries
   the change; name each in the report. "Shipped tests that must change" (a proof a done entry
   still lists that the fix cannot keep passing) go to the owner as the shipped-gate case (below).
   "Structural choice needed" goes to the owner now, as the one-line choice of item 5 (the
   closed rule it names, as a structural change, or accepting the risk), without waiting for the
   STOP. On their structural choice, item 6 applies to that kind.
   "For intake" is the same fault found outside this gate: file it through `/serial-build:intake`
   when the loop ends, with what the breaker listed for intake; it never holds this gate.
   Then run `red-status.sh`: every finding it reports fixed must read RESOLVED. An `ELSEWHERE`
   line names a kind whose fix commit does not say where else in the repository it was looked
   for, which `ship-gate.sh` refuses: ask the same fixer for that search and its line, which it
   adds with `git commit --allow-empty`.
3. **A class fix ends the loop, where the project says so.** With `red.thresholds.class_fix_ends`
   on, run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-skip.sh" class-fix` once `red-status.sh`
   reads every finding RESOLVED and no ELSEWHERE line is left. Exit 0: each kind was fixed
   across the whole repository and its commit says where, so run `red-skip.sh class-fix --write`
   instead of the delta run; it records and commits the skip, and the loop ends there (step 10).
   Exit 3 says what is missing; its usual cause is a kind with no Elsewhere line, which the
   same fixer adds. The owner set this rule: a fix made for the whole kind, everywhere it can
   occur, with one test through every place, needs no further breaker run.
4. **Delta run.** Back to step 2, briefed with `red-brief.sh --delta` and filed with
   `red-file.sh --delta`. It is regressions only: what the fixes made newly possible, and cases
   of each fixed kind that the enumerating tests miss, never fresh neighbours in untouched code.
   Its declared attempts may be fewer than the "Tried to break" list, whose minimum the first run
   met.
5. **Repeat** from 1 while the delta run finds something, with one limit: when red-file.sh prints
   STOP (the second delta run with findings), do not fix again; a third round patches the next
   neighbour. Put the owner one line: a structural change that removes the whole class (a
   narrower gate, or refusing the class outright), or accepting the risk (each open finding
   demoted on their words, below, and filed through `/serial-build:intake`). This is the same
   stopping rule the project's process rules set for adversarial rounds on check code: two fold
   rounds, then the owner's one-line choice, never a third fold.
6. **After a structural change.** When the owner chooses it, launch the `serial-build:red-fixer`
   agent once more (its model as `agent-model.sh red-fixer` prints, if anything), with the line "Fix the red findings in docs/plan.md's Red section, following
   your instructions. The owner chose a structural change: '<their choice, verbatim>'." It makes
   that change instead of a per-kind fix. Read its report as in 2, route every test it lists, and
   run `red-status.sh`, which must read clear. No delta run follows, and no further red run is due
   on that code for this gate: a third adversarial round on it is the round the stopping rule
   forbids. Then step 10.

Stop and ask the owner only for: a finding that may be wrong (the demote question), the STOP
above, or a clean run, when the loop ends and step 10 names the next command.

## When a finding is wrong, or its test must change

- **Wrong finding** (the test asserts something the product should not do): only the owner decides,
  never this session on its own judgement. Ask the owner with AskUserQuestion, one question per
  finding: what the test asserts, why it may be wrong, and the options "Demote it" and "Keep it
  open". Only on "Demote it", run
  `sh "${CLAUDE_PLUGIN_ROOT}/scripts/ship-gate.sh" --demote red-<slug> --owner-said "<their answer, verbatim>"`,
  passing exactly what they chose or typed. It records and commits the demotion; a typed
  "Demoted" line does not count. With no owner to ask (a headless run), leave the finding open.
- **A fix had to change a test of this gate** (an import moved), which is pinned until the gate
  ships: launch one judge run for those findings,
  all of them together. It is not a red run: skip steps 2 to 8 (no snapshot, no red-file.sh, no
  Red run line). Brief the red-breaker agent with each old and new test and ask whether each new
  one still asserts the same behaviour; save its answer verbatim yourself as
  `docs/decisions/sources/red-repin-<gate-slug>-<YYYY-MM-DD>.md` under a short header.
  For the ones it says yes to, run
  `sh "${CLAUDE_PLUGIN_ROOT}/scripts/red-repin.sh" red-<slug> [red-<slug>...] --source <that source's slug>`.
  The script refuses, re-pinning none, unless each changed test still fails on the commit that
  recorded its finding, from before the fix, and commits all the re-pins together.
- **A fix changed a shipped gate's red test.** Nothing to do: once its gate shipped, a red test
  is an ordinary test, and any later change may edit, rename or delete it under the project's
  normal checks, with no re-pin and no question to the owner (`red-pins.sh check <path>` says
  whether a file is pinned now, and whose test it was).
- **A fix broke a shipped gate's proof** (a command a `Proof:` block in `docs/done.md` still
  lists, which the fix cannot keep passing): the proof is the owner's, whatever file it runs.
  Ask the owner with AskUserQuestion, one question per proof: which gate's proof it is, what now
  fails and why the fix forces it, and the options
  "Retire the proof" and "Move the gate back". On "Retire the proof", record the decision
  through `/serial-build:intake` (the record names the test and that it is retired on purpose),
  then run
  `sh "${CLAUDE_PLUGIN_ROOT}/scripts/ship-gate.sh" --retire-proof <gate-slug> "<proof command>" --decision <slug> --owner-said "<their answer, verbatim>"`;
  it warns when the active plan's Proof block still runs the same test, which the plan must drop
  before the test is deleted. On "Move the gate back", run
  `sh "${CLAUDE_PLUGIN_ROOT}/scripts/ship-gate.sh" --regress <gate-slug> --failed "<the failing output>"`.

## 10. Report

Consequence first, to the owner: how many runs and attacks, what broke and what it would have
meant for a user, each kind and how it was fixed, and what the loop cost. Quote the last line of
`red-status.sh`: the gate cannot hand off until it says clear.

When the loop ended clean, the next step is the demo brief's refresh, and the owner does not
type it: run `/serial-build:demo-brief` now, in this session. This session holds only paths and
verdicts, never the code, so the refresh is cheap here. When the loop stopped for the owner, end
with what it needs from them.

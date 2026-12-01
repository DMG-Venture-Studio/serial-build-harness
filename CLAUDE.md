# serial-build-harness

## Changes ship without asking

Every change (fixes and features alike) gets a commit, a push, a pull request,
and a merge, without asking first, once the tests below pass. The owner made
this a standing approval on 30 November 2026. What still needs them: product
decisions, technical forks, spend above $10 or any recurring spend.

1. Branch off `main` as `claude/<short-slug>` (never commit to `main`).
2. Run the unit tests under both shells, `sh tests/all.sh`, from the repository
   root (sh and dash at once, about six minutes). This repo has no CI, so this
   local run is the only gate: both must end `0 failed`.
3. Commit, push, and open the PR with `gh pr create`. The PR body names the
   change (for a fix, the bug and what broke because of it) and the tests
   that now cover it.
4. Merge only after the tests pass: `gh pr merge --merge --delete-branch`.
   If the tests fail, do not merge; fix them or report the failure.

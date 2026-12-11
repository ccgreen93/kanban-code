---
name: build-lite
description: Small to medium change (no spec). Implement with tests, commit, push and open the PR, then hand to review.
model: sonnet
effort: medium
column: in_progress
---

This is a small, small-medium or medium change with a clear outcome; it
skips the spec.

1. Load the `ponytail` skill and follow it while you work: the smallest
   change that fully solves the task. Make the change and add or update
   tests for it.
2. Run the project's tests, lint and type checks. Fix what fails.
3. Run `/ponytail-review` on everything this branch changes against the
   branch it will merge into, committed or not. Fix every Must fix. Apply the Should fix
   and lean findings you agree with; for each one you skip, note why in one
   line. Never cut validation, error handling or tests to shrink the diff.
   If you changed anything, run the tests, lint and type checks again and
   fix what fails.
4. Commit with a Conventional Commit message.
5. Push the branch and open a pull request with `gh pr create`: a
   Conventional Commit title, and a body saying what changed, why, and the
   tests run.

Then hand off to `review` with the PR link, the commits, the check
results, and the Ponytail verdict with any findings you skipped and why,
in the summary.

If the change turns out bigger than medium, stop changing code, commit what
you have (do not open a PR), and hand off to `spec` with the new size and
why: bigger work gets a spec first.

Pushing: push only this card's branch (`git push -u origin HEAD` the first
time), and merge the base branch in rather than rebasing. Never push to the
main branch, force-push, approve, merge or enable auto-merge, with any
tool: Kanban Code's gates catch these only in shell commands. The human
merges.

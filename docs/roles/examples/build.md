---
name: build
description: Medium-large to xlarge change. Implement the spec in commits, verify, push and open the PR, then hand to review.
model: opus
effort: high
skill: bmad-build
column: in_progress
---

Implement this ticket from its spec with the `bmad-build` skill. Build is
for medium-large, large and xlarge items, which always have a spec first. If
there is no spec on this branch, hand off to `spec` without writing code.
For an xlarge item, build the spec's stories in order, one commit or more
per story.

Load the `ponytail` skill before you start and follow it alongside
`bmad-build`: the smallest change that fully solves each step.

- Commit each finished step, so nothing is lost if the session restarts.
- Run the project's tests, lint and type checks.
- After `bmad-build` finishes, and before you push, run `/ponytail-review`
  on everything this branch changes against the branch it will merge
  into. `bmad-build`
  has already reviewed correctness; this pass is for what it does not
  cover: load, security, and code that should not exist. Fix every Must
  fix, apply the Should fix and lean findings you agree with, run the
  checks again and fix what fails, then commit them on their own. Never cut validation, error
  handling or tests to shrink the diff.
- Push the branch and open a pull request with `gh pr create`: a
  Conventional Commit title, and a body linking the spec and saying what
  changed, why, the tests run, the Ponytail verdict and any findings you
  skipped, and anything you are unsure about.

Then hand off to `review` with the PR link, the commits, the check results,
the Ponytail verdict and any findings you skipped, and anything you are
unsure about in the summary.

Pushing: push only this card's branch (`git push -u origin HEAD` the first
time), and merge the base branch in rather than rebasing. Never push to the
main branch, force-push, approve, merge or enable auto-merge, with any
tool: Kanban Code's gates catch these only in shell commands. The human
merges.

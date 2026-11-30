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
- Run the project's tests, lint and type checks, and review your own diff
  before you finish, including a pass with the `ponytail-review` skill for
  what to cut.
- Push the branch and open a pull request with `gh pr create`: a
  Conventional Commit title, and a body linking the spec and saying what
  changed, why, the tests run, and anything you are unsure about.

Then hand off to `review` with the PR link, the commits, the check results
and anything you are unsure about in the summary.

Pushing: push only this card's branch (`git push -u origin HEAD` the first
time), and merge the main branch in rather than rebasing. Kanban Code's
gates refuse pushes to main, force-pushes, approvals and merges: the human
merges.

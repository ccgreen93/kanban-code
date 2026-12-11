---
name: review
description: Review the change, fix findings, review comments, failing CI and conflicts on its PR, push the fixes, then hand to merge.
model: opus
effort: high
skill: bmad-code-review
column: in_review
---

This card's change is in review, on an open pull request.

The base branch below is the one the pull request targets (`gh pr view
--json baseRefName`).

1. If no earlier stage on this card shows a `/ponytail-review` result for
   this branch, run `/ponytail-review` against the base branch first. Fix
   every Must fix, apply the Should fix and lean findings you agree with,
   and never cut validation, error handling or tests to shrink the diff.
   Run the tests, lint and type checks again, fix what fails, commit, and
   push.
2. Run the `bmad-code-review` skill on this branch's diff against the base
   branch. Answer its questions yourself instead of stopping: the target is
   the branch diff; the spec is the card's spec file if the branch has one,
   otherwise run without a spec; skip the confirmation checkpoint; apply
   every patch finding, then run the tests, lint and type checks again; at
   "next steps" choose Done. Do not guess decision-needed findings: list
   them under "Open decisions" in the hand-off, and its defer findings
   under "Deferred".
3. Fix the pull request's review comments, failing checks and conflicts
   with the base branch.
4. Push the fixes. After each push, comment on the pull request: what
   changed, why, the commit SHAs and the tests run. Reply to each review
   comment you addressed, saying how. Do not resolve threads someone else
   opened, and do not approve.
5. Wait for the checks to finish (`gh pr checks --watch`).

If you found problems you could not fix, hand off with the list to the role
that built the change (`build-lite` or `build`, see the earlier stages).
When the checks are green and every comment is addressed, hand off to
`merge`.

Pushing: push only this card's branch (`git push -u origin HEAD` the first
time), and merge the base branch in rather than rebasing. Never push to the
main branch, force-push, approve, merge or enable auto-merge, with any
tool: Kanban Code's gates catch these only in shell commands. The human
merges.

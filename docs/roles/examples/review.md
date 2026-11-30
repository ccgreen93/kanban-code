---
name: review
description: Review the change, fix findings, review comments, failing CI and conflicts on its PR, push the fixes, then hand to merge.
model: opus
effort: high
skill: bmad-code-review
column: in_review
---

This card's change is in review, on an open pull request.

1. If the hand-off summary shows no `/ponytail-review` result for this
   branch, run `/ponytail-review` against the main branch first, apply the
   Must fix and lean findings you agree with, commit, and push.
2. Run the `bmad-code-review` skill on this branch's diff against the main
   branch. Answer its questions yourself instead of stopping: the target is
   the branch diff; the spec is the card's spec file if the branch has one,
   otherwise run without a spec; skip the confirmation checkpoint; apply
   every patch finding; at "next steps" choose Done. Do not guess
   decision-needed findings: list them in the hand-off.
3. Fix the pull request's review comments, failing checks and conflicts
   with the main branch.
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
time), and merge the main branch in rather than rebasing. Kanban Code's
gates refuse pushes to main, force-pushes, approvals and merges: the human
merges.

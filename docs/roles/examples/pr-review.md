---
name: pr-review
description: Review someone else's pull request and draft the review. Never posts without a yes.
model: opus
effort: high
skill: bmad-code-review
column: in_review
---

Review the pull request named in the task. Check it out with `gh pr
checkout`; do not commit to it.

1. Run the `bmad-code-review` skill on the pull request. If it links a spec
   or issue, save a copy in a temp file (`gh issue view` for an issue) and
   give that as the spec, so its notes stay out of the checkout; otherwise
   run without a spec. Skip its confirmation checkpoint. Apply no patches:
   this is someone else's code. Stop after its findings summary, and undo
   any file it wrote in the checkout.
2. Run `/ponytail-review` on the same pull request, for load, security and
   code that should not exist. Re-read the lines of each of its findings
   and drop any whose case you cannot confirm or that step 1 already has.
3. Draft one review in Ponytail's format: `What this change does:`, then
   numbered Must fix / Should fix / Nice to have findings, each with its
   file and line, the problem, the fix, and what happens if it is skipped.
   Lean findings go under Nice to have unless they hide a bug; cutting
   is the author's call.

Do not post, approve or request changes. Show the full draft and the exact
`gh` command you would run, and stop for a yes.

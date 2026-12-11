# Code review options for the Kanban Code role pipeline

Date: 2026-11-30. Written by subagent `@review-compare` for the card "ponytail and pstack items".
Read-only research: no role files or skills were changed.

## Recommendation in one screen

- **The pipeline already puts Ponytail before bmad.** Build runs first, review runs later. Ponytail-review goes in build-lite and build, before the PR. `bmad-code-review` stays in review. This order is right: the cuts Ponytail suggests get checked later by bmad's edge-case hunter, whose deletion check looks for behaviour or contracts lost when code is removed. Run them the other way round and the code Ponytail cuts after the expensive review goes unreviewed.
- **Keep the parent's line in build-lite and build, with two changes.** (1) Point it at the whole branch diff against main, not at "uncommitted changes": Ponytail's default target is the uncommitted changes, or the last commit if there are none, so it misses earlier commits. (2) In `build`, run it after `bmad-build` finishes. `bmad-build` already runs bmad's three review layers and patches its own findings (see below), so Ponytail adds only what bmad does not cover.
- **review: `bmad-code-review` only.** Run Ponytail there only if the build stage did not run it. The role also has to answer the skill's interactive stops itself (see "Risk" below).
- **pr-review: both, report only.** Run `bmad-code-review` for verified correctness and test gaps, then Ponytail for load, security and code to cut. Write the draft in Ponytail's plain-English format.
- **Do not use `bmad-review` for code in this pipeline.** On code it runs the same lenses as `bmad-code-review` but skips the triage step that checks each finding, and its adversarial lens must produce at least 10 findings. Its value is the document lenses (structure, prose), which could suit the `spec` role.
- **`/simplify` is not needed next to Ponytail.** It covers the same lean ground and applies edits on its own. Keep it as the built-in fallback if the Ponytail plugin is not installed.

## 1. What each one does

| | `bmad-code-review` | `bmad-review` | `/ponytail-review` | `/simplify` (built-in) |
|---|---|---|---|---|
| Used by | `review`, `pr-review` today. The same layers also run inside `bmad-build` step 4 | nothing in the pipeline | build-lite and build (planned) | nothing |
| Shape | 3 parallel subagents, plus a 4th (Acceptance Auditor) when a spec is given. Then the parent triages | One subagent per lens, run in parallel: adversarial, edge-case, verification-gap for code; structure then prose for docs | One pass in the main session | From its description: reviews the changed code and applies the fixes. Its files were not readable here, so its internals are unverified |
| Checks | **Blind Hunter**: context-free, diff only, "what's missing"; minimum findings = min(floor(sqrt(diff kB) + 1), 10). **Edge Case Hunter**: walks every branch reachable from the changed lines and reports the unhandled ones. Also checks each changed call against the callee's signature, a *deletion check* (behaviour lost when code is removed) and a *claims check* (commit messages tested against the code). **Verification Gap**: for each changed behaviour, would a test fail if it broke? Covers regression, missing-adoption and broken-verification gaps, and must cite the tests it read. **Acceptance Auditor**: diff against the spec's acceptance criteria | Adversarial (at least 10 findings, any content), edge-case (same method, deletion and claims checks inline), verification-gap (near-identical copy), structure and prose (editorial, for docs) | In priority order: bug (including a caller broken by the change; it greps every caller), risk (security, data loss), scale (races, repeated work, unbounded growth, N+1 queries, O(n²), judged against the expected load it finds in the repo), risky logic with no test, speed, lean (delete, reuse, stdlib, yagni, merge, split) | Reuse, simplification, efficiency, "altitude". Explicitly does not look for bugs |
| Verifies findings? | **Yes.** Step 3 triage verifies every finding against the code, beyond the diff, and gives each a verdict: high, medium, low, false or maybe-false. It rejects false findings, rejects low findings whose fix adds complexity, and groups findings by root cause | **No.** It keeps every finding from every lens and treats overlap as signal. No verdicts | Self-checked in the same pass: no concrete case means no finding, and it re-reads the lines before reporting | Unknown |
| Fixes? | It asks "apply every patch / walk through" and applies on request. Inside `bmad-build` it patches automatically and loops back on spec problems | Report only | Report only ("changes no code") | **Applies fixes** |
| Interactive stops | Many: a target cascade, "spec or no spec?", a checkpoint after the diff summary, a patch choice, next steps | One line announcing the plan, then the report | None | None |
| Output | Buckets: decision-needed / patch / defer / rejected appendix. Writes to a story file and `deferred-work.md` when a spec is set | JSON array and/or markdown, grouped by lens, no severity | Plain English: `What this change does:`, then numbered Must / Should / Nice findings, each with What this is / Problem / Fix / If we skip it, then `Verdict:` and `Lean: -N lines` | Edits to the files |

### Rough cost per review

These are estimates from how each skill runs, not measurements, for a typical PR of 200 to 800 lines.

- **`/ponytail-review`**: one context. It reads the diff, its callers, the tests and the README. About **30k to 80k tokens and 2 to 6 minutes.**
- **`bmad-code-review`**: 3 or 4 subagents at the session model (Opus in `review` and `pr-review`). Blind Hunter is cheap because it reads only the diff. Verification Gap costs the most, because it has to search for and read tests before it may make a claim. Triage then re-reads the code at every finding. About **200k to 500k tokens and 8 to 20 minutes**, roughly 5 to 10 times Ponytail.
- **`bmad-review` on code**: 3 subagents with no triage. About **120k to 350k tokens and 5 to 15 minutes**, and the output is unverified.
- **`bmad-build`'s built-in review**: the same three layers as `bmad-code-review` without the auditor. The `build` role pays this already, before any extra pass.

## 2. Overlap and what only one of them finds

**All of them:** plain bugs and missed edge cases on the changed lines.

**Only bmad:**
- Mechanical, exhaustive path enumeration (implicit enum branches, handle lifetime, argument and signature mismatches). Ponytail hunts by judgement and misses some of these.
- Deep checks on whether tests would catch a break (it reads the tests and names the regression they would miss). Ponytail's "risky code without a test" is a much shallower version.
- The claims check: the PR or commit narrative tested against the code.
- The deletion check: behaviour silently lost when code is removed. **This is the check that makes it safe to run Ponytail first.**
- Spec and acceptance-criteria conformance (Acceptance Auditor, only when a spec is given).
- Independent verification of every finding, with a written refutation for each rejected one.

**Only Ponytail:**
- **Scale under the expected load.** No bmad layer asks about races, repeated work in every process, unbounded memory or N+1 queries against real load.
- **Security and data loss as a named category.** bmad catches these only by accident, through Blind Hunter.
- **What to cut.** bmad pushes the other way: Blind Hunter looks for what is *missing*, and its finding floor rewards additions. The only lean pressure in bmad is triage rejecting low findings whose fix adds complexity.
- **Broken callers outside the diff.** Ponytail greps every caller up front. bmad's edge hunter is scoped to the diff, and only triage and the verification-gap layer look further.
- **Output another person can act on**, with "If we skip it" consequences. That is the right format for a review on someone else's PR.

**`/simplify` against Ponytail:** `/simplify` covers about the same ground as Ponytail's lean and speed sections, but it edits the code without asking and does nothing on bugs, security or load. Running both repeats the lean work.

**`bmad-review` against `bmad-code-review` on code:** `bmad-review` is a subset (adversarial is roughly Blind Hunter with a fixed floor of 10) minus the triage step. It is strictly worse for code in this pipeline.

## 3. Ordering

**Ponytail first, then bmad. The pipeline already does this, because build comes before review.** The reasons:

1. **The final code is the code that gets reviewed.** Cuts are edits. If Ponytail runs after bmad and its cuts are applied, those lines never get the deep review. If it runs first, bmad reviews the final shape.
2. **Ponytail's cuts have a safety net after them.** bmad's deletion check asks, for each removed chunk, "did it carry behaviour or a contract that the change neither re-established nor intentionally retired?" That answers the worry about Ponytail cutting something it doesn't understand. Ponytail also has its own guards: never cut validation at trust boundaries, error handling, security or accessibility; grep the whole tree before calling code unused; treat a `shortcut:` comment as a decision.
3. **Shrinking the diff saves little directly.** bmad's cost comes mainly from exploring the repo and reading tests, not from diff size (the Blind Hunter floor grows with the square root of the diff size). The real saving is indirect: no reviewer spends findings on code that will be deleted, and there is no "review, cut, review again" loop.
4. **A correctness pass before Ponytail adds little.** Ponytail looks for bugs first anyway. The risk of bad cuts is covered by point 2.

The one place bmad runs before Ponytail is the `build` role: `bmad-build` runs its own three-layer review inside the skill, and Ponytail's line comes after. That is fine, because the `review` role's `bmad-code-review` then reviews Ponytail's cuts. Do not try to put Ponytail inside `bmad-build`'s step sequence. The skill forbids reordering its steps, and the later review stage already covers the cuts.

**Running only one of them would lose real coverage either way.** Only bmad means no checks for scale, security or what to cut. Only Ponytail means no deep test-gap checks, no claims or deletion checks, and no independent triage of findings.

**Something else considered: Ponytail as a fifth bmad layer.** `bmad-code-review` lets you add review layers through `{project-root}/_bmad/custom/bmad-code-review.user.toml`. Adding Ponytail as a layer would put its findings through the same triage. It is tidy, but the file is per project (games, VX, kanban-code would each need one), and it would run Ponytail in review as well as in build. Not worth it now. It is worth revisiting if build-stage Ponytail findings turn out to be noisy.

## 4. Per-role recommendation and exact wording

### Prerequisite: is the Ponytail plugin actually installed?

When this was checked, `~/.claude-cg/plugins/installed_plugins.json` was empty and the session's skill list had no `ponytail:*` skills. Only the marketplace (`extraKnownMarketplaces.ponytail`) and `PONYTAIL_DEFAULT_MODE=off` were set. Once the parent card finishes the install, check that a fresh role session can run `/ponytail-review`, under the config dir the cards really use (`~/.claude-cg`).

With mode `off`, the plugin's SubagentStart hook adds nothing to subagents, so bmad's reviewer subagents stay neutral. A role that loads the `ponytail` skill puts the "smallest change" rules only into its own context. That fits bmad's triage, which already rejects fixes that add complexity.

### Risk: `bmad-code-review` stops for input

As written, the skill stops at: the review target (Tier 4 asks you to confirm the branch), "spec or no spec?", the checkpoint after the diff summary, the patch-handling choice, and next steps. The current `review.md` and `pr-review.md` do not answer any of these. If role sessions run unattended, the session sits at the first stop. The wording below answers them up front.

### `build-lite`

Change step 3 of the parent's planned line as follows. It goes between "Run the project's tests…" and "Commit…", so the cuts land in the same commit:

```
3. Run `/ponytail-review` on everything this branch changes against the
   main branch, committed or not. Fix every Must fix. Apply the Should fix
   and lean findings you agree with; for each one you skip, note why in one
   line. Never cut validation, error handling or tests to shrink the diff.
   If you changed anything, run the tests, lint and type checks again.
```

Renumber the commit and push steps to 4 and 5. Add to the hand-off sentence: "…and the Ponytail verdict, with any findings you skipped and why."

Do not add a bmad review here. The `review` stage runs it on Opus, and running it here as well would roughly double the cost of every small change.

### `build`

Replace the bullet "Run the project's tests, lint and type checks, and review your own diff before you finish." with:

```
- Run the project's tests, lint and type checks.
- After `bmad-build` finishes, and before you push, run `/ponytail-review`
  on everything this branch changes against the main branch. `bmad-build`
  has already reviewed correctness; this pass is for what it does not
  cover: load, security, and code that should not exist. Fix every Must
  fix, apply the Should fix and lean findings you agree with, commit them
  on their own, and run the checks again. Never cut validation, error
  handling or tests to shrink the diff.
```

Add to the PR body list: "…the Ponytail verdict and any findings you skipped." Add the same to the hand-off summary.

### `review`

Replace step 1 with:

```
1. If the hand-off summary shows no `/ponytail-review` result for this
   branch, run `/ponytail-review` against the main branch first, apply the
   Must fix and lean findings you agree with, commit, and push.
2. Run the `bmad-code-review` skill on this branch's diff against the main
   branch. Answer its questions yourself instead of stopping: the target is
   the branch diff; the spec is the card's spec file if the branch has one,
   otherwise run without a spec; skip the confirmation checkpoint; apply
   every patch finding; at "next steps" choose Done. Do not guess
   decision-needed findings: list them in the hand-off.
```

Renumber the steps after it (comments and CI become 3, push 4, checks 5). Leave the rest as it is.

### `pr-review`

Replace the body with:

```
Review the pull request named in the task. Check it out locally if it
helps; do not commit to it.

1. Run the `bmad-code-review` skill on the pull request. Use the spec or
   issue it links, if any, otherwise run without a spec, and skip its
   confirmation checkpoint. Apply no patches: this is someone else's code.
   Stop after its findings summary.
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
```

In this role the order of the two passes does not change what each one finds, because neither edits code. Running bmad first means Ponytail's findings can be deduplicated against findings that are already verified.

### Not asked, but worth noting

- **`spec` role:** `bmad-review` with `lenses=adversarial,edge-case-hunter,structure` on `SPEC.md` is the one place `bmad-review` adds something. `bmad-build`'s plan step already offers a "Review spec" option, so this is optional.
- **Built-in `/code-review`** (correctness-focused, effort levels, `--fix`) is the built-in counterpart to `bmad-code-review`. It was not evaluated in depth.

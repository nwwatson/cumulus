---
name: cumulus-update-all-batches-probes
description: PR #328 (#295, ADR 0046 updateAll/batches/each) review — no Blocking; driver facts verified in vendored sources, "documented not tested as ADR 0021's traps are" is a false premise (exit tests exist), ADR text corrected only in PR body
metadata:
  type: project
---

PR #328 (#295, 2026-12-09) reviewed at 5825d13: **no Blocking**, all 8 AC met.
Findings file was requested at `docs/plans/issue-295-review.md` (untracked).

**Why:** updateAll/batches underpin #310/#312/#313 (M3 jobs); future PRs
using them should know what is and is not pinned.

- **Verify driver claims in `.build/checkouts` directly, it is quick.**
  `MongoKittenCore/Commands/Update.swift:50` `updatableCount = "n"`; BSON
  `Types/ObjectId.swift` init = seconds + 8 random bytes, `<` broken on
  equal timestamps. Tests must sort ids by `hexString`.
- **Recurring false premise: "traps are documented, not tested, as ADR
  0021's are".** Wrong — `ConditionTrapTests` (and IndexTests,
  QueueRegistryTests, SignedMessageTests) use `#expect(processExitsWith:)`.
  Graded Non-blocking (ADR records the decision); the risk named was
  `limit(1).updateAll` silently updating every match if the precondition
  is dropped. Grep `processExitsWith` before accepting any "untestable
  trap" claim.
- **ADR accepted mid-PR, then implementation corrected its wording** (ObjectId
  same-second ordering; "cancellation for free" false since MongoKitten
  ignores cancellation). Corrections lived only in the PR body → ask for
  them in the closing comment, never an ADR edit.
- Targeted run recipe: `swift test --skip-build --filter
  'UpdateAllIntegrationTests|BatchesIntegrationTests|FieldUpdateTests|updateAllWithoutChanges|TextSearchIntegrationTests'`
  = 29 tests / 5 suites, ~1 s; grep `✔ Test "` names to prove no skip.
- Reasoned (not run) mutant coverage: nModified (bulk test has a pre-matched
  doc), null-vs-unset (raw key check), clock stamp (withClock), dropped
  filter / $gte / `<=` termination / kept sort (batches tests), missing
  checkCancellation (both halves). Unpinned: all five preconditions, and
  non-blank `$text` + batches.

**How to apply:** for #310/#312/#313 reviews, check jobs don't put
`limit`/`skip` on an audience scope before `batches`/`updateAll` (trap at
runtime, untested). Related: [[cumulus-query-builder-probes]],
[[cumulus-exit-test-probes]], [[cumulus-review-workflow]].

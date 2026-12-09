---
name: cumulus-signed-message-probes
description: How PR #321 (issue #301, ADR 0041 decision 1 — SignedMessage tokens) was reviewed — no Blocking; stale local master again, the ADR-wins reading of the unconfigured AC, and the gaps #307/#308 will meet
metadata:
  type: project
---

PR #321 (issue #301, 2026-12-09) had no Blocking; three Should Fix.

**Why:** #307 (magic link, subscriber session) and #308 (unsubscribe) in
prose-swift declare `SignedMessage` types and will hit these edges first.

- **Stale local `master` again** ([[cumulus-signed-cookie-flash-probes]]):
  `master...HEAD` showed 41 files (all of #292/#293), `origin/master...HEAD`
  the real 14. The request said "diff against master"; use `origin/master`
  and say so in the report.
- **AC "sign/verify fails with SecretsError" vs ADR "verify returns nil":**
  the issue header says the ADR wins, so `verify == nil` unconfigured is met,
  not a deviation.
- A `lifetime` under one second, zero or negative makes tokens that are dead
  when signed (`components.seconds` drops the fraction; `now >= exp`). No
  precondition, no test. Raised as Should Fix; check whether it was taken.
- `sign`'s `- Throws:` omitted `EncodingError` and the two traps.
- The PR body reported a `QueueWorkerTests` idle-claim timing flake
  (`claims >= 2`, got 1, under Docker load) with no issue filed.

**How to apply:**

- `swift test --filter SignedMessage` runs both suites (CumulusCoreTests and
  CumulusFixturesTests) in about a minute warm; parameterised tests count
  once, so "21 tests" is right for 21 `@Test` functions.
- The tests were graded by reading, not by mutants: each tamper test carries
  a positive control and the expiry test verifies at a time only the forged
  expiry would allow. If a later PR touches `verify`'s guard order, run the
  scratch-copy mutant loop from [[cumulus-signed-cookie-flash-probes]].
- `ObjectID` payload tests live in CumulusFixturesTests because
  CumulusCoreTests has no CumulusData dependency.

Related: [[cumulus-review-workflow]], [[cumulus-queue-worker-probes]].

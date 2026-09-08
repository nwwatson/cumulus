---
description: Red-green TDD loop with Swift Testing for a Cumulus feature
---
Feature under test: $ARGUMENTS

Loop strictly:

1. If no accepted ADR/API sketch covers this feature, run /design-api first.
2. RED — write the smallest failing Swift Testing test (`@Test`, `#expect`)
   that expresses the next increment of behavior. Put it in the test target
   mirroring the production target. Run `swift test` and confirm it fails for
   the expected reason (compile errors count as red only when the missing API
   is the point).
3. GREEN — write the minimum production code to pass. Run `swift test`.
4. REFACTOR — clean up with tests green: naming, doc comments with Rails
   analogues, strict-concurrency hygiene. Run `swift test` again.
5. Repeat until the ADR's API sketch is fully exercised, then run /preflight.

Rules: never weaken a test to make it pass; ODM/queue behavior is tested
against real MongoDB (skip cleanly if absent, never mock the driver);
template compiler behavior belongs in golden files (/golden) rather than
string-assertion unit tests once the goldens exist.

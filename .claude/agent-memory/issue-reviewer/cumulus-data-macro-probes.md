---
name: cumulus-data-macro-probes
description: Reviewing @Model/@Embedded macro PRs (CumulusDataMacros) — what the test MacroSystem cannot prove, the name-vs-key backtick trap, and shapes still unhandled after #136
metadata:
  type: project
---

PR #184 (#136, 2026-11-13) reviewed clean: no Blocking. Facts worth
carrying into the next macro review:

- **Expansion pins cannot prove the conformance rule.** swift-syntax's
  test `MacroSystem` passes `MacroSpec(conformances:)` verbatim, so
  `expandsTo(..., compilerAddsConformance: false)` only asserts what the
  helper was told. The real proof that `protocols` is empty for a
  hand-written `: Model` is that `Tests/CumulusDataTests/ModelMacroTests.swift`
  *builds* (`Shape: Model`, `Pair: Embedded`, `Plain: Codable`). Check
  that file still carries all three shapes before accepting any change to
  the clause logic. The macro test target is macOS-only; CumulusDataTests
  is the Linux evidence.
- **`StoredProperty.name` keeps backticks, `.key` strips them.** Anything
  that compares a scan-reported name to a literal (`reportedNames.contains("id")`)
  misses the backticked spelling, so `` let `id`: ObjectID = ObjectID() ``
  gets the let-with-default error plus a second "needs a stored property
  id" error. Filed as a nit on #184; grep for new name-string comparisons.
- **Known unhandled shapes (pre-existing, not regressions):** a default
  naming a static member unqualified (`static let d = 3; var x: Int = d`)
  or a global called `c` — both are copied verbatim after `??` into the
  generated init and fail/mis-resolve in the expansion buffer; tuple
  patterns get the unreadable-property message. The static one was named
  in PR #184's body as "not filed" — check whether an issue exists yet.
- **AC reading:** "Category pin does not change except item 5's
  assignments" was met with `self.` on the `encode(to:)` arguments too;
  that is part of the same fix (a local `var c` shadows the property in
  `c.encode(c, …)`), not an unexplained hunk.

**Why:** the first three are places where a green macro suite says less
than it appears to. **How to apply:** on any CumulusDataMacros PR, read
the CumulusDataTests fixtures as the primary evidence and the expansion
pins as layout checks; rerun `swift test --filter CumulusDataMacrosTests`
(under 1 s once built).

Related: [[cumulus-review-workflow]], [[cumulus-parser-diagnostic-wording]].

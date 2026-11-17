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
- **Known unhandled shapes after #186 (PR #188, 2026-11-17, clean):** a
  body static reached through a non-bare default (`c + 1`, `[d]`) and any
  extension static written bare still fail in the expansion (out of scope
  by the issue; doc says write `Self.member`); a `@Model`/`@Embedded`
  nested in another type cannot name outer members bare (unfiled at #188);
  tuple patterns get the unreadable-property message. Fixed by #188: bare
  body statics become `Self.d`, `c`/`decoder` are renamed via
  `makeUniqueName` only when a default mentions that spelling, and
  `reportedNames` is backtick-stripped.
- **Mutant recipe for default-splice PRs** (git-archive scratch copy, cold
  `swift build --build-tests` about 2.5 min, then under 1 min each):
  replace the `statics.contains(...)` test with `false`; replace each
  `makeUniqueName` ternary with the plain name; un-strip one
  `reportedNames` insert. The first two must break the *CumulusDataTests
  build* (that is the Linux-visible proof), the third must fail the
  backticked-id pins. Runtime fixtures must assert values, not just
  compile: `"\(c)"` captures the container silently.
- **Variant pins are not always compiled.** #188 pinned `.decoder`,
  `` "\(`c`)" `` and a decoder-only rename in the macro tests without a
  CumulusDataTests fixture; a ZZProbe file in the scratch copy showed they
  work. Grade as met plus Should Fix, and run the probe.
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

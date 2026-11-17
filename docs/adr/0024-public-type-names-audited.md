# 0024 — Public type names audited against Foundation and Vapor; the MongoKitten clashes are accepted

**Status:** accepted · 2026-11-17 · extends 0023 Decision 4 and 0013 §12 (supersedes neither)

ADR 0023 Decision 4 says no public top-level type in CumulusData,
CumulusCore or CumulusView may reuse the name of a top-level type in
Foundation or Vapor. #139 fixed the two known offenders. This record is the
audit of the rest of the surface, the test that keeps it true, and the
written acceptance of two clashes with MongoKitten. Issue #190.

## The audit

Run 2026-11-17 on master 38114e6. **Result: no public top-level type clashes
with Foundation or Vapor on either platform. Nothing is renamed.**

- **Names (48).** Every `public`/`open` `struct|class|enum|protocol|actor|
  typealias` at column 0 in `Sources/CumulusData` (13), `Sources/CumulusCore`
  (22) and `Sources/CumulusView` (13). Cross-checked against
  `swift package dump-symbol-graph --minimum-access-level public`: identical
  sets. The macros `Model(_:)` and `Embedded()` are not types and are outside
  the rule.
- **Foundation**, macOS (Swift 6.4.2) and Linux (`swift:6.2-noble`, 6.2.4,
  also with `FoundationNetworking`, `FoundationXML`, `Dispatch`): a
  `typealias Probe_X = X` per name reports `cannot find type` for all 48.
- **Vapor 4.122.1** (with everything it re-exports), both platforms: same.
  The real shape (CumulusCore, CumulusData, CumulusView, Foundation and
  Vapor imported together) typechecks with `-warnings-as-errors`.
- Also clean once, not pinned: CumulusAssets, CumulusQueue, CumulusMail,
  CumulusTesting, `Testing`, `VaporTesting`.

## The pin

`Tests/CumulusDataTests/PublicTypeNameTests.swift` scans the three source
trees for public top-level type declarations, writes one probe file with
`import Foundation`, `import Vapor` and the three Cumulus modules plus a
`private typealias _ProbeX = X` per name, and typechecks it with the
`CompileFailTests` harness under `-warnings-as-errors`. A new clash fails
`bin/check` with swiftc's `'X' is ambiguous for type lookup` naming both
candidates. The probe is generated, not committed: a committed list would
need a second test to prove it complete, and both would rest on the same
scanner. A second test pins the MongoKitten set below.

Known gaps of the scanner, stated up front: a declaration not at column 0
(inside `#if`; none exists in the three targets today), `public` alone on its
own line, a backticked name, and macros (not types). The rule and the pin
cover the three modules ADR 0023 names only.

## Accepted clashes with MongoKitten

With `import MongoKitten` added, exactly two names are ambiguous
(MongoKitten 7.16.3, both platforms):

| Cumulus type | MongoKitten type |
|---|---|
| `CumulusData.FieldPath` | `MongoKittenCore.FieldPath` |
| `CumulusCore.Group` (routes DSL) | `MongoKitten.Group` (aggregate stage) |

**Accepted, not renamed.** A file that imports MongoKitten and spells either
name writes `CumulusData.FieldPath` or `CumulusCore.Group`.

1. Apps do not write `FieldPath`. The `@Model`/`@Embedded` expansion already
   emits `CumulusData.FieldPath` module-qualified, so an `@Model` declared in a
   file that imports MongoKitten compiles (`ModelMacroTests` does this).
2. An app imports MongoKitten only in `db.mongo` escape-hatch code (ADR 0013
   §12, ADR 0015). Prose has one such file; it writes `Model` and `Database`,
   neither of which clashes. A routes file has no reason to import the driver.
3. Where the clash does bite, the diagnostic lists both candidates and the
   qualified spelling resolves it. This differs from #139: that clash hit
   every app file importing Foundation; these hit none today.
4. A rename is source-breaking, touches the macro and every expansion
   expectation, and answers no Prose need.

## When the test fails

- Foundation/Vapor test red: a public type reuses a Foundation or Vapor name.
  Rename it before merging. Renaming an existing public type is `/design-api`.
- MongoKitten test red with a new name: either rename, or write a record
  extending this one before widening the set in the test. A name missing from
  the set means this ADR's table is stale.

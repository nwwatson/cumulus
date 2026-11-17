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
trees for public top-level type declarations (modifiers such as `final` are
accepted on either side of the access level) and generates probe files from
the names it finds, typechecked with the `CompileFailTests` harness. The
probes are generated, not committed: a committed list would need a second test
to prove it complete, and both would rest on the same scanner.

- **The enforcing check: "cannot find".** A file importing only Foundation and
  Vapor spells every scanned name (plus three controls that must resolve:
  `Data`, `Request`, `ByteBuffer`) and must report `cannot find type 'X' in
  scope` for exactly the scanned set. A new clash fails this test, and the
  failure message names the type. This direction cannot be fooled by
  shadowing. The positive probe alone is not enough: Vapor and the modules it
  re-exports bring in some names by a scoped `@_exported import` (`URL`,
  `ByteBuffer`, `HTTPMethod`, `HTTPHeaders`, ...), and a scoped import
  shadows a whole-module import, so a Cumulus type with one of those names is
  not reported as ambiguous. It silently resolves to the other type, and the
  Cumulus type is unreachable unqualified.
- **The positive probe.** A file importing the three Cumulus modules, Foundation
  and Vapor spells every name under `-warnings-as-errors`. It catches
  whole-module clashes (`'X' is ambiguous for type lookup`) and clashes between
  two Cumulus modules, which the "cannot find" probe cannot see.
- **MongoKitten**, both directions, below.

Known gaps of the scanner, stated up front:

- a declaration not at column 0 (inside `#if`; none exists in the three
  targets today), `public` alone on its own line, a backticked name, and
  macros (not types);
- an `@_spi(X) public` type is reported as public and would turn the positive
  probe red (none exists);
- the pin runs on the platform `bin/check` runs on, so a clash with a
  Linux-only Foundation name stays green until the suite is run in a
  `swift:6.2-noble` container;
- the rule and the pin cover the three modules ADR 0023 names only.

## Accepted clashes with MongoKitten

With `import MongoKitten` added, exactly two names are ambiguous
(MongoKitten 7.16.3, both platforms). With the Cumulus modules not imported,
exactly those two names resolve beside Foundation, Vapor and MongoKitten and
the other 46 do not. Both directions are pinned:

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

- Foundation/Vapor "cannot find" test red: a public type reuses a name that
  Foundation, Vapor or a module Vapor re-exports declares. The case it exists
  for is the silent shadow: nothing else would have reported it. Rename before
  merging. Renaming an existing public type is `/design-api`. The probe is
  stricter than ADR 0023's wording: the standard library is imported
  implicitly, so a name it owns (`Result`, `Duration`, `Task`) also turns this
  test red, though the failure message names only Foundation or Vapor. The
  remedy is the same: rename.
- Positive probe red: an ambiguous name (a whole-module clash) or a clash
  between two Cumulus modules. Same remedy.
- MongoKitten tests red with a new name: either rename, or write a record
  extending this one before widening the set in the test. A name missing from
  the set means this ADR's table is stale.

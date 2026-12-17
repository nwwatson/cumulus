---
name: cumulus-scoped-reexport-probes
description: Reviewing PR #373 (#362, ADR 0060, `@_exported import struct MongoKitten.ObjectId` in CumulusData) — the two-build differential probe using the main checkout's older .build, what a scoped re-export does and does not leak, and the facts the ADR understated
metadata:
  type: project
---

PR #373 (#362, ADR 0060), reviewed 2026-12-10 on Swift 6.4.2 macOS: no
Blocking. The fix removes the "'BSON' was not imported by this file"
warning for a real compiled template, not only an app file.

**Cheapest counterfactual: the main checkout's `.build`.**
`/Users/…/cumulus/.build/debug` usually holds an older `master` build, so a
"before" module exists without mutating Sources. A bash script that rebuilds
`CompileFailTests.typecheckArguments` for a given root (`-I debug`, `-I
debug/Modules`, the three module-map globs) typechecks one probe file
against both builds in about two seconds each. Check the main checkout's
`git log -1` and the module's mtime first; it is only a fair "before" when
the changed line is absent there.

**What a scoped `@_exported import struct M.X` leaks (probed, both builds):**
- Top-level type names: only `X`. `Document`, `Primitive`, `MongoDatabase`,
  `Binary`, `Timestamp`, `BSONEncoder`, `MongoCollection`, `MongoCluster`,
  `ConnectionSettings`, `Null` all stay "cannot find type".
- Global operator functions do not come through (`"age" > 5` is still a
  String/Int error; the same line under `import MongoKitten` yields
  `Document`, which is the control that makes the probe non-vacuous).
- **The module names do come through as qualifiers**: `BSON.ObjectId` and
  `MongoKitten.ObjectId` compile; `BSON.Document` says "no type named
  'Document' in module 'BSON'".
- Under `-enable-upcoming-feature MemberImportVisibility`, `id.hexString`
  was an error before and compiles after, so the re-export also future-proofs
  member access.
- **Shadowing across modules** (the #192 trap again, see
  [[cumulus-type-name-pin-probes]]): a file that imports CumulusData and a
  module declaring its own public `ObjectId` resolves the bare name to
  BSON's, silently. "An app type of that name still wins" is true only
  inside the declaring module, not in a `@testable import App` test file.

**Facts worth reusing:**
- The diagnostic is a warning only for internal stored properties. A
  `public` stored property (`public let a: [ObjectID: Int]`) was already a
  hard error before the fix. An ADR that says "a later compiler may make it
  an error" understates it.
- `-warnings-as-errors` exits 0 with this warning printed, so any
  must-compile pin has to read stderr for `warning:`.
- `expectCompileFailure`'s positive control is still status-only.
- Pointer notes in older ADRs (`*(ADR 00NN: …)*`) have precedent in 0032,
  0041, 0042; do not flag them as edits to an accepted record.
- `FieldPath` resolves with only CumulusData imported because CumulusData
  declares its own (ADR 0024), not because the driver's leaks.

Related: [[cumulus-doc-contract-review]], [[cumulus-design-adr-review]].

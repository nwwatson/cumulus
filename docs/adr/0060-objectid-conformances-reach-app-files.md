# 0060 — CumulusData re-exports `ObjectId`, so its conformances reach app files

**Status:** accepted · 2026-12-10 · extends 0051 decision 3, 0015 and 0013 §12 (supersedes none)

Issue #362. Found porting #309.

## Pulling need (M3)

Prose's `admin/subscriber_labels/index.html.erb` and
`admin/mailing_lists/index.html.erb` read `@subscriber_counts.fetch(id, 0)`,
a hash keyed by record id. ADR 0051 made the Swift form writable:

    @template(labels: [SubscriberLabel], counts: [ObjectID: Int])

On Swift 6.4 that line compiles with a warning:

    cannot use conformance of 'ObjectId' to 'Hashable' in a property
    declaration member of a type not marked '@_implementationOnly'; 'BSON'
    was not imported by this file

It is not special to templates. Any file that imports only CumulusData and
stores a `[ObjectID: …]` or `Set<ObjectID>` in a struct gets it. A prop is a
stored property, so templates met it first.

## Why it happens

`ObjectID` is a typealias for BSON's `ObjectId`. BSON declares `Hashable` in
an extension. CumulusData imported MongoKitten with a plain `import`, which
is not passed on to files that import CumulusData, so the module that
declares the conformance was not imported by the app's file. Swift 6.4
checks this for stored properties; Swift 6.2 does not. On an internal
stored property (every template prop) the diagnostic is a warning that
`-warnings-as-errors` does not raise, so `treatAllWarnings(as: .error)`
never failed on it. On a `public` stored property it is already a hard
error on Swift 6.4.2, so an app or library that exposes such a property
cannot build without this record's fix.

## The decision

1. `Sources/CumulusData/Macros.swift` carries one scoped re-export, beside
   the typealias it serves:

       @_exported import struct MongoKitten.ObjectId

   A file that imports CumulusData now imports the module that declares
   `ObjectId`'s conformances. Nothing changes in codegen: the three imports
   of ADR 0051 decision 1 stand.
2. **What an app can see that it could not before:** the name `ObjectId`.
   It is the same type as `ObjectID`. Apps write `ObjectID`; generators,
   docs and the fixture app keep that spelling. The module names also
   become usable as qualifiers: `BSON.ObjectId` and `MongoKitten.ObjectId`
   compile in a file that imports only CumulusData. Nothing else is
   reachable through them; `BSON.Document` still fails.
3. **What still does not come through:** every other BSON and MongoKitten
   name. `Document`, `Primitive` and `MongoDatabase` fail with "cannot find
   type" in a file that imports only CumulusData. An app that uses
   `db.mongo` still writes `import MongoKitten` (ADR 0013 §12).
4. **This is the only `@_exported` in `Sources/`.** `DriverBoundaryTests`
   pins the exact line and file. Another one needs another record.
5. It names `MongoKitten`, a product CumulusData already declares, and not
   `BSON`, a separate package that cumulus's `Package.swift` does not name.

## What this changes in earlier records

- ADR 0051 decision 3 said neither module `@_exported`s anything and BSON's
  `ObjectId` does not leak in. CumulusData now re-exports that one name. The
  rest of the decision holds only in part. An app type named `ObjectId`
  still wins inside the module that declares it. In a file that imports
  that module and CumulusData (the shape of a `@testable import App` test
  file), the bare name `ObjectId` now resolves to BSON's type, without an
  ambiguity error (probed on Swift 6.4.2). No app declares such a type
  today; one that does should name it something else. No Foundation name
  is involved.
- ADR 0015 said `@_exported` is absent from `Sources/`. It is now present
  once. The inventory table is unchanged: `ObjectId` was already its first
  row, allowed because BSON is the wire format.
- ADR 0013 §12 said `ObjectID` is "re-exported so apps never import
  MongoKitten". This record makes that true for the conformances as well as
  the name.

## Rails analogue and the divergence

None. Ruby has no per-file imports; a constant's methods are available
wherever the constant is. Swift resolves conformances through the modules a
file imports, so the framework has to pass the import on.

## Rejected

- **Codegen emits `import BSON` (or `import struct BSON.ObjectId`).** It
  silences the warning in templates only. An app struct with the same
  stored property still warns. Every app target would import a module of a
  package it does not declare, and generated app code would carry a driver
  import, which ADR 0015 keeps out of apps. The whole-module form also puts
  `Document` in every template, the collision ADR 0051 decision 2 avoided.
- **`@_exported import MongoKitten` (or `BSON`) whole.** Puts the driver's
  whole surface in every app file and makes the two accepted clashes of ADR
  0024 (`FieldPath`, `Group`) ambiguous everywhere.
- **`ObjectID` as a Cumulus struct wrapping `ObjectId`.** Removes the
  import question, and rewrites every model, query and macro expansion for
  a warning. No Prose need.
- **Leave it; the port passes row structs.** The same warning appears in
  the row struct as soon as it stores the map, and the diagnostic is one a
  later compiler may raise to an error.

## Consequences

- One line in CumulusData. No golden changes.
- `ObjectId` is spellable in app code. Review should prefer `ObjectID`.
- Verified on Swift 6.4.2 (macOS) and 6.2.4 (Linux). On 6.2.4 the warning
  never existed, so the no-warning tests pass there before and after; the
  "nothing else leaks" test is meaningful on both.

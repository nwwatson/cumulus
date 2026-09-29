# 0015 — The MongoKitten boundary: audited inventory and the state of the fallback

**Status:** accepted · 2026-09-29 · extends 0013 (does not supersede it)

ADR 0013 §12 lists which driver types an app may see. This record is the
audit #109 was filed to perform: what `CumulusData`'s public surface actually
exposes on the day, the test that keeps it so, and the maintenance status of
the fallback PRD §6 named. It adds no syntax, type or signature.

## The inventory (2026-09-29)

Every `public` declaration in `Sources/CumulusData` whose signature mentions
a MongoKitten or BSON type:

| Declaration | Where | §12 status |
|---|---|---|
| `public typealias ObjectID = ObjectId` | `Macros.swift` | allowed — BSON is the wire format |
| `public let mongo: MongoDatabase` on `Database` | `Database.swift` | the single escape hatch |

Nothing else. `Document` and `ConnectionSettings` appear only at `package`
visibility (`Query`'s filter/sort documents, `Predicate`'s document,
`DatabaseURL`'s settings), which does not cross the package boundary.
`@Model`/`@Embedded` emit no driver type into the app's module. Nothing in
`Sources/` re-exports the driver (`@_exported` is absent), and `import
MongoKitten` occurs only under `Sources/CumulusData/` (and is permitted
under `Sources/CumulusQueue/`, ADR 0003). `CumulusFixtures`, `CumulusTesting`
and the `cumulus new` template import `CumulusData` only. Tests obtain a
connection through `Database.connect` / `app.cumulus.database.connect`, never
`MongoDatabase.connect`.

Pinned by `DriverBoundaryTests` (`Tests/CumulusDataTests/
DriverBoundaryTests.swift`): the import scan, the `@_exported` scan, the
public-surface allowlist (exactly the two rows above — a new hit fails the
test and requires a further record extending 0013 §12, not an allowlist
edit), and the test-connect scan.

## The fallback

PRD §6 named `mongodb/mongo-swift-driver` as the fallback. Checked
2026-09-29: the repository is **archived** (last push 2023-08-28, commit
"Swift halt development announcement"); its last release is v1.3.1
(2022-05-03); its README states development has stopped and pull requests
are no longer accepted, and lists MongoKitten as the community alternative.
MongoKitten itself: last release 7.16.3 (2026-05-20), not archived.

Consequence: there is no maintained second Swift driver. The realistic
fallbacks if MongoKitten stops are a fork of MongoKitten (MIT) or a thin
layer over the MongoDB C driver, and neither is chosen now — choosing one
would be a speculative dependency (CLAUDE.md prime directive 3). What the
mitigation actually consists of is the inventory above: a driver swap
touches `CumulusData`'s internals, one re-exported id type, and every app
site that reaches through `db.mongo`. Apps keep that last set small by
treating `db.mongo` as the exception it is documented to be.

## Rails analogue

`connection.adapter_name` — with the deliberate divergence 0001 records: one
driver, one datastore, an inventory rather than an abstraction layer.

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
under `Sources/CumulusQueue/` by #109's criterion 2 — ADR 0003 makes the queue
Mongo-backed but does not name the driver). `CumulusFixtures`, `CumulusTesting`
and the `cumulus new` template import no driver module. Tests obtain a
connection through `Database.connect` / `app.cumulus.database.connect`, never
`MongoDatabase.connect`.
*(ADR 0060: one scoped re-export, of `ObjectId`, now sits in `Macros.swift`; the test pins that exact line.)*

Pinned by `DriverBoundaryTests` (`Tests/CumulusDataTests/
DriverBoundaryTests.swift`), a textual scan of the source tree with
comments and string literals blanked: the import scan (any `import`
form — `import <kind> Module.Symbol`, `@testable`, `@preconcurrency`,
`@_spi(…)`, `public`/`package import` — any driver module — `MongoKitten`,
`MongoKittenCore`, `MongoCore`, `MongoClient`, `BSON`, `Meow`), the
`@_exported` scan, the test-connect
scan (`connect`/`lazyConnect` on `MongoDatabase`, `MongoCluster`,
`MongoConnection`, `MongoSingleConnectionPool`, run over whole-file text
so a receiver wrapped onto the line above `.connect` is still seen), and the
public-surface
allowlist — exactly the two rows above. The surface scan bounds every
`public`/`open` declaration wherever it starts on a line, joins wrapped
signatures, and walks `public protocol` requirements, `public enum` cases
and `public extension` members; the driver identifiers it looks for are
derived at test time from the top-level public types of the driver
modules checked out under `.build/checkouts` (plus the `Mongo*`/`BSON*`
families), so a driver upgrade cannot stale the list. A new hit fails the
test and requires a further record extending 0013 §12, not an allowlist
edit.

What the scan does not see, stated so nobody relies on it: (1) it is
textual — a declaration wrapped at a point that is neither inside brackets
nor at one of the joiner tokens the test lists (a bare `public` on a line
of its own included) is scanned only up to the wrap, and a type nested in
a `public extension` without its own modifier (`public extension Query {
enum Raw { case d(Document) } }`) is bounded at its header, so its cases
are not walked; (2) macro-generated members are not source text —
`@Model`/`@Embedded` are covered by the hand inventory of
`Sources/CumulusDataMacros` above and by `CumulusDataMacrosTests`'
expansion pins, not by this scan; (3) types reached through MongoKitten's
`@_exported import NIO` (`EventLoopGroup`, `ByteBuffer`) are not driver
types and are not scanned; (4) it over-approximates — a `public` member of
an internal type is reported although unreachable, and the fix is to drop
the modifier; (5) extension headers are not consulted, only the
declarations inside them — a public member added to a driver type
(`extension Document { public func … }`) bounds to `public func …`, which
names no driver type, and a conformance of a Cumulus type to a driver
protocol (`extension Database: Primitive {}`) carries no access modifier
at all, so neither is reported. Neither exists in the tree today, and
both are visible to the compiler-backed oracle #145 records: `swift
package dump-symbol-graph` emits a `CumulusData@BSON` (or `@MongoKitten`)
symbol file for the former and a `conformsTo` relationship whose target
is a mangled driver name (`s:4BSON…`, `s:11MongoKitten…`) for the latter.
The oracle, re-run at the next audit, is the backstop for this gap;
(6) the test-connect scan matches the call spellings — `MongoDatabase
.connect(`, `.lazyConnect(`, `MongoCluster(` and the two lower-level
types — but not the explicit `MongoCluster.init(connectingTo:)` spelling.
Accepted because that spelling is not one anyone writes for a top-level
call, and a bare driver connection-type name in a test file other than
`DatabaseTests`' pool cast is what the audit's grep looks for.
Laundering a driver type through an alias is closed by the compiler, not
the scan: swiftc refuses a public declaration whose signature uses an
internal or package typealias ("function cannot be declared public because
its result uses an internal type", 6.4), and a `public typealias` of a
driver type is itself a hit.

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

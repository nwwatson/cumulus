# Issue #480: ODM: count per UTC day or month, and distinct counts per group — the second aggregation shape ADR 0013 §9 deferred

## Understanding

Add three fixed-shape aggregation terminals to `Query`, and one result type,
exactly as `docs/adr/0076-date-bucketed-and-distinct-counts.md` (accepted
2026-12-15, extends 0013 §9) specifies. Nothing is designed here. Where the
issue body's sketch and ADR 0076 disagree, the ADR wins (the issue's own
"Changes from the accepted M5 ADRs" section says so):

| Issue sketch | What is built (ADR 0076) |
|---|---|
| `[String: Int]` "or ordered pairs" | an ordered `DateBucketCounts` of `Bucket(start:key:count:)` (decision 2) |
| `$dateToString` pipeline | `$dateTrunc` in UTC, then `{$match: {_id: {$ne: null}}}`, then `$sort` (decision 4) |
| filling "is app code?" | `DateBucketCounts.filled(from:through:)`, framework code, owner-confirmed (decision 3) |
| nil date: excluded or refused? | allowed; `Date?` has its own overload; nil/missing is never a bucket (decision 5) |

The public surface, copied from the ADR (the implementer builds these
signatures and no others):

```swift
public enum DateBucketUnit: Sendable, Hashable { case day, month }

public struct DateBucketCounts: Sendable, Hashable, RandomAccessCollection {
    public struct Bucket: Sendable, Hashable {
        public let start: Date   // the bucket's first instant, UTC
        public let key: String   // "2026-12-15" (.day) or "2026-12" (.month)
        public let count: Int
    }
    public let unit: DateBucketUnit
    public var startIndex: Int { get }
    public var endIndex: Int { get }
    public subscript(position: Int) -> Bucket { get }
    public func filled(from: Date, through: Date) -> DateBucketCounts
}

extension Query {
    public func count(groupedBy keyPath: KeyPath<M, Date>, per unit: DateBucketUnit, on db: Database)
        async throws -> DateBucketCounts
    public func count(groupedBy keyPath: KeyPath<M, Date?>, per unit: DateBucketUnit, on db: Database)
        async throws -> DateBucketCounts
    public func countDistinct<V>(_ keyPath: KeyPath<M, V>, on db: Database) async throws -> Int
    public func countDistinct<V, K: Hashable & Decodable>(
        _ keyPath: KeyPath<M, V>, groupedBy groupKey: KeyPath<M, K>, on db: Database
    ) async throws -> [K: Int]
}
```

`DateBucketCounts` has **no public initializer** (the ADR shows none); its
memberwise init stays internal and tests reach it with `@testable import`.

The pipelines (ADR decisions 4 and 6), which the doc comments must show:

```text
count(groupedBy:per:on:)
[ {$match: <filter>},
  {$group: {_id: {$dateTrunc: {date: "$<path>", unit: "day"|"month", timezone: "UTC"}}, count: {$sum: 1}}},
  {$match: {_id: {$ne: null}}},
  {$sort: {_id: 1}} ]

countDistinct(_:on:)
[ {$match: <filter>}, {$group: {_id: "$<path>"}}, {$match: {_id: {$ne: null}}}, {$count: "count"} ]

countDistinct(_:groupedBy:on:)
[ {$match: <filter>},
  {$group: {_id: {k: "$<groupPath>", v: "$<path>"}}},
  {$match: {"_id.v": {$ne: null}}},
  {$group: {_id: "$_id.k", count: {$sum: 1}}} ]
```

### Facts checked while planning (2026-12-16; the implementer need not re-probe)

**MongoKitten has what the ADR assumes — with one honest qualification.**
Read in the pinned checkout (MongoKitten 7.16.3,
`Sources/MongoKitten/AggregateStage.swift`):

- `Match(where: Document)` (:60), `Group(_ document: Document)` (:149),
  `Sort(by: FieldPath, direction: Sorting.Order)` (:233; `.ascending` is
  `1 as Int32`), `Count(to: String)` (:274), all usable inside
  `collection.buildAggregate { … }`. Each stage has a public `stage:
  Document` property.
- MongoKitten has **no `$dateTrunc` builder and no typed date-expression
  API at all.** None is needed and none is to be invented: `Group` wraps
  any `Document`, so `$dateTrunc` is an ordinary nested document literal.
  No new dependency, no MongoKitten change.
- `Sort(by: "_id", …)` takes MongoKitten's `FieldPath`; inside CumulusData
  the bare name `FieldPath` is CumulusData's own type, so pass the string
  literal (it infers the parameter's type) or spell
  `MongoKitten.FieldPath`, as `Query+Terminals.swift:104` already does.
- `{$ne: null}` is spelled `["$ne": Null()] as Document`
  (`Condition.swift:245` is the existing example).

**Server behaviour**, re-run on a throwaway `mongo:8` container (server
8.3.17), with the three pipelines above typed into `mongosh`:

- 23:59Z and 00:01Z either side of 2026-12-01 give two day buckets and two
  month buckets; `_id` is a BSON date at the UTC boundary.
- A `null` or missing date is dropped by the `$ne: null` stage; an empty
  match gives `[]`.
- `$count` on an empty input returns **no document** (not `{count: 0}`).
- In the pair `$group`, a missing `v` is omitted from `_id` and an explicit
  `null` is kept as `v: null`; `{"_id.v": {$ne: null}}` drops both. A group
  whose values are all null/missing therefore has **no key**.
- With an index on the date field, `explain` shows `IXSCAN` for the leading
  `$match`.
- A string stored in the date field fails the aggregation with server code
  7157932; it surfaces as the driver's thrown error. No special handling.

**Compiler behaviour**, probed on a stub with the same overload set
(`count(groupedBy:on:)`, `count(groupedByElementOf:on:)`, the two new
`count(groupedBy:per:on:)`, the two `countDistinct`), on Swift 6.4.4
(macOS) and 6.2.4 (`swift:6.2-noble`), identical on both:

- `\.createdAt` (a `Date`) picks the `Date` overload; `\.confirmedAt`
  (`Date?`) picks the `Date?` one; an embedded `\.seo.at` picks `Date`. No
  ambiguity, warning-free under `-warnings-as-errors`. This closes the
  ADR's first "named check".
- `count(groupedBy: \.title, per: .day, on: db)` on a `String` field fails
  with `error: no exact matches in call to instance method 'count'` and two
  notes `found candidate with type 'KeyPath<Post, String>'`. The error is
  reported on the call's line.
- The existing `let d: [Date: Int] = count(groupedBy: \.createdAt, on: db)`
  still compiles: the new overloads do not disturb the `per:`-less call.

**A sketch of `DateBucketCounts`** (the conformance, UTC key derivation and
`filled`) was compiled in Swift 6 mode with `-warnings-as-errors` and run on
both toolchains with `TZ=America/Los_Angeles`; outputs matched. Two things
it showed:

- Declaring only `startIndex`, `endIndex` and `subscript(position: Int)`
  over a stored `[Bucket]` is enough for `RandomAccessCollection`.
- **Trap:** inside a type that conforms to `Collection`, an unqualified
  `max(a, b)` or `min(a, b)` resolves to the `Sequence` instance method and
  does not compile (`use of 'max' refers to instance method rather than
  global function`). Write `Swift.max`, or avoid it.
- A `static let` `Calendar(identifier: .gregorian)` with
  `timeZone = TimeZone(secondsFromGMT: 0)!` is accepted under strict
  concurrency, and `dateComponents` / `date(from:)` / `date(byAdding:)`
  agree across macOS and Linux for day and month steps (leap day included).

## Milestone

**M5, track C** (PRD §5: "the dashboard shows real traffic and growth").
The Prose needs, as ADR 0076 § "Pulling need" lists them with file and
line (the ADR corrects the issue's citations; the bucketing concern is
`app/queries/concerns/time_bucketing.rb`):

- views per day — `post_views_query.rb` `views_by_day`: traffic page, admin
  dashboard, post dashboard;
- confirmed subscribers per day and per month —
  `subscriber_growth_query.rb`: dashboard sparkline and growth page;
- memberships per month — `membership_growth_query.rb`: revenue table;
- unique viewers and loves-per-distinct-viewer — `post_views_query.rb`
  `unique_viewers`, `top_posts_by_engagement`.

It unblocks #455 (draft 28), #456 (draft 29) and the monthly table in #461
(draft 34). Without it those ports write raw BSON through `db.mongo`.

## ADR Coverage

**ADR 0076** (accepted, indexed in `docs/adr/README.md`) covers every
public name this issue adds: decision 1 (`DateBucketUnit`, the two
`count(groupedBy:per:on:)` overloads), decision 2 (`DateBucketCounts`,
`Bucket`), decision 3 (`filled(from:through:)`), decisions 4–5 (pipeline,
UTC, nil handling), decision 6 (both `countDistinct`). It extends ADR 0013
§9, sits beside ADR 0054 §3, and leaves ADR 0013 §12 intact: no driver type
appears in a public signature. No `/design-api` run is needed. No ADR file
is edited by this issue.

## Files to Touch

Source (two files, one of them new):

- `Sources/CumulusData/Query+Terminals.swift` — add `import Foundation`;
  the two `count(groupedBy:per:on:)` overloads (both forward to one private
  helper taking the resolved path); `countDistinct(_:on:)` and
  `countDistinct(_:groupedBy:on:)`; three `package` pipeline accessors
  `dateBucketPipeline(for:per:)`, `distinctCountPipeline(_:)`,
  `distinctCountPipeline(_:groupedBy:)`; private stage-body helpers shared
  by each terminal and its accessor; private row types beside `GroupRow`
  (`DateBucketRow { _id: Date; count: Int }`, `CountRow { count: Int }`;
  the grouped distinct count reuses `GroupRow<K>`). Existing terminals are
  not changed.
- `Sources/CumulusData/DateBucketCounts.swift` (new) — `DateBucketUnit`,
  `DateBucketCounts`, `Bucket`, the internal UTC helpers (bucket start of a
  date, key of a start, the pipeline's unit string), the internal init the
  terminal uses, and `filled(from:through:)`. Imports Foundation only; no
  driver import.

Tests (four new files, one shared file):

- `Tests/CumulusDataTests/DateBucketCountsTests.swift` (new) — pure unit
  suite for keys and `filled`. No Mongo.
- `Tests/CumulusDataTests/DateBucketPipelineTests.swift` (new) —
  pipeline-shape suite over the three `package` accessors, with its own
  private `@Model`. No Mongo. (The ADR suggests `QueryTests.swift`; a new
  file is used instead because other sessions are editing that file's
  neighbours. Same suite style as `GroupPipelineTests`.)
- `Tests/CumulusDataTests/DateBucketIntegrationTests.swift` (new) — real
  MongoDB; sole writer of its own collection.
- `Tests/CumulusDataTests/CompileFail/date-bucket-non-date-field.swift`
  (new) — the compile-fail fixture. The `CompileFail` directory is already
  excluded from the target in `Package.swift:237`; no manifest change.
- `Tests/CumulusDataTests/CompileFailTests.swift` — one new `@Test`
  inserted directly above `// MARK: Harness`, and one clause added to the
  suite's header comment naming the fixture (#480, ADR 0076). This is the
  only shared file edited; keep the diff to those two spots.

Docs:

- `docs/issues/m5/README.md` — tick #480's box (line 429) in the same PR:
  `- [x] #480 (54-odm-date-bucketed-and-distinct-counts) — ADR 0076
  accepted; built`.

**Not touched** (parallel sessions own them — #442 edits `Condition` and
adds a field type): `Sources/CumulusData/Condition.swift` (only *called*,
through the existing internal `Condition<M>.path(_:)`), `Query.swift`,
`Model.swift`, `FieldPath.swift`, `Macros.swift`, any macro source,
`Tests/CumulusDataTests/QueryTests.swift`,
`Tests/CumulusDataTests/QueryIntegrationTests.swift`, `Package.swift`,
any `docs/adr/` file.

## Order of Operations

0. `git fetch` and rebase on `origin/master` before starting and again
   before opening the PR; if `Query+Terminals.swift` or
   `CompileFailTests.swift` moved, re-apply the additions at the same
   anchors (after `count(groupedByElementOf:)`; above `// MARK: Harness`).

1. **`DateBucketCounts.swift`.** Write the enum, the struct and `Bucket`
   with `///` on every public declaration; the struct's comment names the
   Rails analogue (the ordered hash from
   `group("DATE(created_at)").order(...).count`). Internals:
   - one UTC Gregorian calendar (`static let`, time zone
     `TimeZone(secondsFromGMT: 0)`); never `Calendar.current`;
   - `start(of:unit)` — truncate to UTC midnight / UTC first of month;
   - `key(for:unit)` — `yyyy-MM-dd` / `yyyy-MM`, zero-padded by hand (no
     `DateFormatter`, no `String(format:)`); mind the `Swift.max` trap;
   - an internal init from `unit` and already-ordered `(start, count)`
     pairs that derives each `key`;
   - `filled(from:through:)`: if `from > through` return `self`; else walk
     from `start(of: from)` to `start(of: through)` inclusive, one unit at
     a time with `date(byAdding:)`, add a zero bucket where none exists,
     keep every existing bucket (including those outside the range), and
     return the union ascending by `start`. The doc comment says buckets
     outside the range are kept, and that for an "all time" range the app
     fills from `counts.first?.start ?? now`, not from 1970.
   Verify: `swift build --target CumulusData`.

2. **`DateBucketCountsTests.swift`** (see Test Strategy). Verify:
   `swift test --filter DateBucketCountsTests`.

3. **Terminals in `Query+Terminals.swift`**, placed after
   `count(groupedByElementOf:)` and before `groupPipeline(for:)`.
   - Each terminal starts with `guard !isKnownEmpty else { return … }`
     returning `DateBucketCounts(unit: unit, …empty…)`, `0`, or `[:]`.
   - Resolve paths with `Condition<M>.path(keyPath)` as the existing
     grouped counts do. (It traps on a key path with no stored field, e.g.
     through an optional embedded value — existing ADR 0013 §2 behaviour,
     unchanged.)
   - Build each pipeline with `Match(where: filter)`, `Group(…)`,
     a second `Match(where:)`, and `Sort(by: "_id", direction: .ascending)`
     or `Count(to: "count")`, inside `db.mongo[M.collection].buildAggregate
     { … }`, then `.decode(Row.self).drain()`.
   - The `$group` bodies and the `$ne: null` matches come from private
     helpers that the `package` accessor also calls, as `groupStage(for:)`
     is shared today, so the documented pipeline and the sent one cannot
     drift in those stages.
   - `count(groupedBy:per:on:)`: map rows to buckets in server order; do
     not re-sort in Swift (ADR decision 2: the server sorts).
   - `countDistinct(_:on:)`: `drain().first?.count ?? 0` — `$count` emits
     no row on an empty input.
   - `countDistinct(_:groupedBy:on:)`: decode `GroupRow<K>`, build the
     dictionary as `count(groupedBy:on:)` does.
   - `///` on each public method: what it counts, that only the filter
     applies (`sort`/`skip`/`limit` ignored), blank text search behaviour,
     nil/missing handling, UTC, the pipeline in words, a short usage
     example, and the Rails analogue (`group("DATE(created_at)").count`,
     `group("strftime('%Y-%m', …)").count`, `distinct.count(:ip_hash)`,
     `group(:post_id).distinct.count(:ip_hash)`). The date overloads also
     say `$dateTrunc` needs MongoDB 5.0+, and that a non-date value stored
     in the field makes the server fail the query. Each `package` accessor
     carries its pipeline literally, as `groupPipeline(for:)` does at :110.
   Verify: `swift build`.

4. **`DateBucketPipelineTests.swift`.** Verify:
   `swift test --filter DateBucketPipelineTests`.

5. **Compile-fail fixture and its test.** Model the fixture on
   `CompileFail/increment-non-numeric-field.swift`: a hand-conformed
   `Post: Model` (`id`, `title: String`, `createdAt: Date`,
   `confirmedAt: Date?`, with `fieldPath` and `readonlyFields`), one
   function containing three calls — `\.createdAt` per `.day`,
   `\.confirmedAt` per `.month` (these two are the positive control: the
   harness re-typechecks the file without the marked line, warnings as
   errors) and `\.title` per `.day` marked `// COMPILE-FAIL`. The file
   needs `import Foundation` for `Date`. Header comment in the house style
   (issue, ADR, "Excluded from the CumulusDataTests target"). The test:
   `expectCompileFailure(fixture: "date-bucket-non-date-field.swift",
   naming: ["no exact matches in call to instance method 'count'",
   "KeyPath<Post, String>"])`.
   Verify: `swift build && swift test --filter CompileFailTests` (the
   harness typechecks against the module `swift build` just produced).

6. **`DateBucketIntegrationTests.swift`.** Verify with MongoDB running:
   `swift test --filter DateBucketIntegrationTests`; and once with Mongo
   stopped (or `CUMULUS_TEST_MONGO_URL` pointed at a dead port) to see the
   suite skip rather than fail.

7. `swift format --in-place` on the new and changed files, then tick the
   ledger box in `docs/issues/m5/README.md`.

8. **Gate.** `bin/check`; state the result in the PR body. Because step 1
   adds `Calendar` code that is new to Linux in this repo, also run the
   three new suites once in a `swift:6.2-noble` container on its native
   filesystem (`git archive "$(git write-tree)"` into the container, then
   `swift test --filter DateBucket`; the integration suite skips there
   without Mongo) and record the result in the PR body. The planning probe
   already showed the sketch agreeing on 6.2.4, so a disagreement here
   would be news. The generator did not change, so the
   `CUMULUS_GENERATOR_BUILD=1` run is not required.

9. Commit: imperative subject; body says it serves M5 track C and
   implements ADR 0076. Stage explicit paths.

## Test Strategy

All Swift Testing. No mocked driver anywhere. No template goldens are
involved, and no existing test or golden changes: the two existing grouped
counts and their tests (`GroupPipelineTests`, `QueryIntegrationTests`
"count(groupedBy:) is the per-key total", `ArrayFieldIntegrationTests`,
`TextSearchIntegrationTests`) must pass untouched. `PublicTypeNameTests`
and `DriverBoundaryTests` scan `Sources/CumulusData` with no name list to
maintain; they pick up `DateBucketUnit` and `DateBucketCounts` on their
own and must stay green (if `PublicTypeNameTests` reports a clash, stop —
that is an ADR-level naming problem, not something to rename around).

### `@Suite("DateBucketCounts")` — `DateBucketCountsTests.swift`, no Mongo

Uses `@testable import CumulusData` for the internal init and helpers.

- keys: a `.day` bucket starting 2026-12-15T00:00:00Z has key
  `"2026-12-15"`; a `.month` bucket starting 2026-12-01T00:00:00Z has key
  `"2026-12"`; single-digit month and day are zero-padded
  (`"2026-01-05"`).
- UTC edges: `start(of: 2026-12-01T00:30:00Z, .day)` is
  2026-12-01T00:00:00Z and its key is `"2026-12-01"` — an instant that is
  still 30 November in every western zone; and 2026-11-30T23:59:59Z stays
  on `"2026-11-30"`. These must not depend on the machine's zone (the
  helpers never read `Calendar.current`/`TimeZone.current`).
- collection: `count`, `first`, `last`, iteration order equal the stored
  order; an empty value has `isEmpty` and keeps its `unit`.
- `filled`, day: buckets `{2026-12-01: 2}` filled from 2026-11-29T23:59:59Z
  through 2026-12-02T00:00:00Z gives
  `2026-11-29=0, 2026-11-30=0, 2026-12-01=2, 2026-12-02=0`.
- `filled`, month across a year end: `{2026-12: 4}` from 2026-10-31T23:00Z
  through 2027-01-01T00:00Z gives `2026-10=0, 2026-11=0, 2026-12=4,
  2027-01=0`.
- `filled` keeps a bucket outside the range, in order: `{2026-01-05: 9,
  2026-12-01: 2}` filled over 29 Nov–2 Dec still starts with
  `2026-01-05=9`.
- `filled` on an empty value produces only zeros, of the value's unit
  (empty `.month`, 2024-02-29 through 2024-03-01 gives `2024-02, 2024-03`).
- `from > through` returns a value `==` the receiver.
- `from` and `through` in the same bucket give exactly that one bucket.
- no duplicate starts and strictly ascending `start` after any `filled`.

### `@Suite("date-bucket and distinct-count pipelines")` — `DateBucketPipelineTests.swift`, no Mongo

A private `@Model` with `postID: ObjectID`, `ipHash: String`,
`createdAt: Date`, `confirmedAt: Date?`. Compare whole pipelines with `==`
against literal `[Document]` values, in the documented key order, with
`Int32(1)` for `$sum` and the sort direction (as `GroupPipelineTests` does):

- `where(\.ipHash == "a").dateBucketPipeline(for: \.createdAt, per: .day)`
  equals the four documented stages, and stage 0 is exactly
  `["$match": query.filter]` — this is the acceptance criterion "the
  `where(...)` filter is the `$match` stage".
- `per: .month` differs only in `"unit": "month"`.
- the `Date?` field emits the same shape with its own path.
- an unfiltered query's first stage is `["$match": [:]]`.
- `distinctCountPipeline(\.ipHash)` and
  `distinctCountPipeline(\.ipHash, groupedBy: \.postID)` equal the
  documented four stages each.
- drift pins for the two stages MongoKitten's types build rather than our
  helpers: `Sort(by: "_id", direction: .ascending).stage` equals the date
  pipeline's last stage, and `Count(to: "count").stage` equals the distinct
  pipeline's last stage.

### `@Suite("date bucket integration", .serialized, .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() })` — `DateBucketIntegrationTests.swift`

Follow `ArrayFieldIntegrationTests.swift` exactly: a private `@Model`
on its own collection (`date_bucket_probe`: `postID: ObjectID`,
`ipHash: String?`, `createdAt: Date`, `confirmedAt: Date?`), a `withViews`
wrapper built on `withApp` + `app.cumulus.database.connect(to:
TestDatabase.url)` that drops the collection before and after every case.
The suite is the only writer of that collection. Use whole-second dates
(BSON dates are millisecond-precise).

Hand-computed fixture, inserted **newest first** so ascending output is not
an accident of insertion order (posts P1, P2, P3):

| # | post | ipHash | createdAt (UTC) | confirmedAt |
|---|---|---|---|---|
| 1 | P3 | nil | 2026-12-02 08:00 | nil |
| 2 | P2 | "a" | 2026-12-02 00:00 | 2026-12-02 00:00 |
| 3 | P1 | "b" | 2026-12-01 12:00 | 2026-12-01 12:00 |
| 4 | P1 | "a" | 2026-12-01 00:01 | 2026-12-01 00:01 |
| 5 | P1 | "a" | 2026-11-30 23:59 | 2026-11-30 23:59 |
| 6 (raw `db.mongo` insert) | P2 | key absent | key absent | explicit `Null()` |

Row 6 is inserted as a raw `Document` (as `ArrayFieldIntegrationTests`
does for its "missing" row) so both "missing key" and "explicit null" are
exercised whatever the model encoder writes for `nil`.

Cases:

- **day boundary:** `count(groupedBy: \.createdAt, per: .day)` over
  everything is `[2026-11-30: 1, 2026-12-01: 2, 2026-12-02: 2]` as
  `(key, count)` pairs in that order; rows 5 and 4 (23:59 and 00:01) are
  in different buckets; each `start` is the UTC midnight; `unit == .day`.
  Row 6, with no `createdAt`, is in no bucket and nothing throws.
- **month boundary:** `per: .month` is `[2026-11: 1, 2026-12: 4]`, starts
  on the first of the month.
- **filter is honoured:** `where(\.createdAt >= 2026-12-01T00:00Z)` per day
  is `[2026-12-01: 2, 2026-12-02: 2]`.
- **empty match:** `where(\.postID == ObjectID())` returns an empty
  collection whose `unit` is the requested one; no error.
- **`Date?` field:** `count(groupedBy: \.confirmedAt, per: .month)` is
  `[2026-11: 1, 2026-12: 3]` — row 1 (`nil`) and row 6 (`null`) are
  excluded and there is no nil bucket.
- **terminal then fill:** the day result `.filled(from: 2026-11-29T00:00Z,
  through: 2026-12-03T00:00Z)` has five buckets, zeros on 29 Nov and 3 Dec.
- **`countDistinct(\.ipHash)`:** `2` over everything ("a" three times and
  "b" once; nil, null and missing are not values); `1` for
  `where(\.postID == P2)`; `0` for `where(\.postID == P3)` (only nil) and
  for an unmatched filter.
- **`countDistinct(\.ipHash, groupedBy: \.postID)`:** `[P1: 2, P2: 1]` —
  duplicates within one group (P1's two "a") count once; the same value
  across groups ("a" in P1 and P2) counts in each; P3 has no key; an
  unmatched filter gives `[:]`. With
  `where(\.createdAt >= 2026-12-01T00:00Z)` it is still `[P1: 2, P2: 1]`,
  and with `where(\.createdAt >= 2026-12-01T06:00Z)` it is `[P1: 1, P2: 1]`.
- **a blank text search sends nothing:** as
  `TextSearchIntegrationTests.blankSearchIssuesNoCommand` does — connect,
  `await db.close()`, a positive control that a real query on the closed
  handle throws, then for a blank `.text("")` query all three terminals
  return cleanly: an empty `DateBucketCounts`, `0`, `[:]`. (No text index
  is needed because no command is sent.)

### `CompileFailTests` — one new case

"a date-bucketed count on a non-Date field does not compile": the marked
line fails with the wording above (verified on both toolchains); the
control — the same file without that line, containing the `Date` and
`Date?` calls — typechecks warning-free, which also pins that the two
overloads are not ambiguous against the real module.

### Mutants the tests are meant to kill (check a few by hand)

- drop the `$ne: null` stage from the date pipeline → the `Date?` case
  fails to decode `_id: null` (and the shape test fails);
- drop it from either distinct pipeline → the count rises by one (the
  nil/missing viewer) or P3 gains a key;
- drop `$sort` → the shape test fails (the ordering case alone may not
  catch it; the shape test is the pin);
- `timezone` or `unit` string wrong → shape test;
- `filled` using the local calendar → the UTC-edge unit cases fail on any
  machine west or east of UTC (they pass by luck only on a UTC machine;
  the helpers must simply never read the current zone);
- `countDistinct` returning `rows.count` instead of the `$count` value →
  the shape test (no `$count` stage) fails.

## Non-Goals

- **No `aggregate { … }` builder**, no generic "run this pipeline" API, no
  public or package type that exposes a raw stage (ADR 0076 decision 7).
- **No sums, averages, `$lookup`, week/hour/year units, or `timeZone:`
  parameter.** `DateBucketUnit` has exactly `day` and `month`.
- **No `DateBucketable` protocol** and no generic date overload — two
  concrete overloads (ADR decision 1).
- **No public initializer on `DateBucketCounts`**, no `Codable`
  conformance, no JSON/chart helper, no `Dictionary` convenience. The ADR
  shows the app building its chart dictionary in one line.
- **No server-side fill** (`$densify`/`$fill`) and no `range:` argument on
  the terminal; filling is `filled(from:through:)` only.
- **No client-side re-sort or re-bucketing** of the terminal's rows.
- **No change to `count(groupedBy:on:)` or `count(groupedByElementOf:on:)`**
  — not their behaviour, not their doc comments, not a refactor to share
  code with the new terminals beyond reusing the private `GroupRow`.
- **No edits to `Condition.swift`, `Query.swift`, `Model.swift`,
  `FieldPath.swift`, the macros, or `QueryTests.swift`** — other sessions
  are in them. If the implementation seems to need one, stop and report.
- **No edit to any ADR** (0013, 0054, 0076) and no pointer notes; 0076 is
  already indexed.
- **No index, migration or `IndexPreparer` change.** The date index belongs
  to the model that the port defines (#454).
- **No port work**: `PostViewsQuery`, `SubscriberGrowthQuery` and the
  dashboards are #455/#456/#461, in prose-swift.
- **No special error type** for a non-date value stored in a date field;
  the driver's error propagates.
- Do not update the stale issue draft
  `docs/issues/m5/54-odm-date-bucketed-and-distinct-counts.md`; only the
  ledger box changes.

## Risks

- **Parallel edits.** `Query+Terminals.swift` and `CompileFailTests.swift`
  are shared files. The additions are append-style at fixed anchors, so a
  conflict is textual; rebase (step 0) and re-apply. `CompileFailTests`'
  header comment is the likeliest conflict line — if another session
  rewrote it, add this fixture's clause to their version.
- **`Condition<M>.path` is being edited by #442.** This work calls it with
  its current signature (`static func path(_ keyPath: PartialKeyPath<M>)
  -> String`). If #442 lands first and changes that signature, adapt the
  three call sites; do not edit `Condition`.
- **The pipeline accessor is not literally the pipeline sent.** As with
  `groupPipeline(for:)`, the terminal builds MongoKitten stages and the
  accessor builds documents. Sharing the stage bodies and the two `.stage`
  drift pins cover the gap; the integration cases cover behaviour.
- **Ordering proof.** A `$group` without `$sort` may still come back in
  order by chance, so the integration ordering assertion is weak on its
  own; the shape test is what pins `$sort`.
- **Document equality is key-order sensitive.** Write the `$dateTrunc`
  body in the documented order (`date`, `unit`, `timezone`) in both the
  helper and the test literal.
- **`$dateTrunc` needs MongoDB 5.0.** The project's servers are `mongo:8`;
  the requirement goes in the doc comment, nothing else.
- **Not verified in planning:** the three terminals end to end through
  MongoKitten's decoder (the pipelines were run in `mongosh`, the Swift in
  a stub). The expectations — a BSON date `_id` decodes as `Date`, `$sum`
  and `$count` int32 values decode as `Int` — match what `GroupRow` and
  every `Date` model field already rely on. The integration suite is the
  proof; this worktree had no `.build`, so nothing was compiled against
  the real `CumulusData`.
- **Compile-fail harness needs a prior `swift build`** of the current
  sources (it reads `.build/debug`); `bin/check` does that in order.

## Complexity Assessment

**medium** — the design is fully settled and the code is about 150 lines
in two source files with no dependency, macro, index or manifest change,
but there are four public entry points, three pipelines with null-handling
rules, UTC calendar arithmetic that must match the server's truncation on
two platforms, and five test artefacts (unit, shape, integration,
compile-fail fixture, harness case).

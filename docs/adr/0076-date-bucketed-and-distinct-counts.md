# 0076 — Counts per UTC day or month, and distinct counts: two more fixed-shape aggregation terminals

**Status:** accepted · 2026-12-15 · extends 0013 §9
(grouped counts) and sits beside 0054 §3 (`count(groupedByElementOf:)`);
leaves 0013 §12 unchanged (no driver type crosses the boundary)

Issue #480 (draft 54). Unblocks #455 (draft 28, traffic and growth
dashboards), #456 (draft 29, admin and post dashboards) and the monthly
table in #461 (draft 34, revenue).

## Pulling need (M5)

M5 track C: "the dashboard shows real traffic and growth". Prose's admin
analytics are computed live from two query shapes that CumulusData cannot
express today.

**Time buckets.** `app/queries/concerns/time_bucketing.rb` (the issue cites
`app/models/concerns/`; the file is under `app/queries/concerns/`):

```ruby
def by_day(scope, column)                                    # :2-5
  expr = Arel::Nodes::NamedFunction.new("DATE", [ scope.arel_table[column] ])
  scope.group(expr).order(expr).count
end

def by_month(scope, column)                                  # :7-9, :12-14
  expr = month_bucket(scope, column)   # strftime('%Y-%m', column)
  scope.group(expr).order(expr).count
end
```

Callers, all over UTC timestamps:

| Prose | Bucket | Page |
|---|---|---|
| `post_views_query.rb:14-16` `views_by_day` | day of `created_at` | traffic (`traffic_controller.rb:17`), admin dashboard (`dashboard_controller.rb:15`), post dashboard (`post_engagement_query.rb:33-35`) |
| `subscriber_growth_query.rb:12-14` `growth_by_day` | day of `confirmed_at` | admin dashboard sparkline (`dashboard_controller.rb:9`) |
| `subscriber_growth_query.rb:20-30` `growth_by_month`, `cumulative_by_month` | month of `confirmed_at` | growth (`growth_controller.rb:15-16`) |
| `membership_growth_query.rb:20-28` `growth_by_month` | month of `created_at` and of `canceled_at`, merged by key | revenue (`revenue_controller.rb:26`) |

**Distinct counts.**

- `post_views_query.rb:35-39` `unique_viewers`: `scope.distinct.count(:ip_hash)`
  — traffic (`traffic_controller.rb:16`) and post dashboard
  (`post_engagement_query.rb:13-15`).
- `post_views_query.rb:45-58` `top_posts_by_engagement`:
  `loves_count / COUNT(DISTINCT post_views.ip_hash)` per post, `NULLS LAST`
  — the admin dashboard's "top engaged" (`dashboard_controller.rb:18`). (The
  issue cites `post_engagement_query.rb:25-27`; that is `engagement_rate`,
  `percentage(loves + comments, views)`, which needs no distinct count.)

**What Prose does with the buckets — corrected.** The issue says Prose fills
missing days with zero in Ruby. It does not. `by_day`/`by_month` return
SQLite's sparse groups, ordered by key; the views pass them to the charts as
`@views_by_day.to_json` (`admin/traffic/show.html.erb:25`,
`admin/dashboard/show.html.erb:28,36`); `traffic_chart_controller.js` draws
`Object.entries(data)` as consecutive bars and `chart_controller.js` draws
`Object.values(data)` as a sparkline. A day with no views is simply absent,
so a 30-day sparkline with views on three days draws three points spaced as
if they were consecutive. Draft 28's criteria preserve this ("a day with no
views is absent"). Only `membership_growth_query.rb:24-26` fills, and only
the union of the two series' months (`|| 0`), not the gaps.

Without this ADR, #455 and #456 fall back to ADR 0013 §12's `db.mongo`
escape hatch: raw BSON pipelines in app code, three times over.

## The app developer's code

prose-swift, `app/queries/PostViewsQuery.swift` (draft 28/29 port of
`post_views_query.rb`; `PostView` per draft 27: `postID: ObjectID`,
`ipHash: String`, `createdAt: Date`, indexes `createdAt` and
`(postID, createdAt)`):

```swift
import CumulusData
import Foundation

/// Rails: app/queries/post_views_query.rb.
struct PostViewsQuery {
    var views: Query<PostView>  // PostView.where(), or PostView.where(\.postID == post.id)

    /// Rails: `views_by_day` — `by_day(@relation.since(since), :created_at)`.
    func byDay(since: Date, now: Date, on db: Database) async throws -> DateBucketCounts {
        try await views.where(\.createdAt >= since)
            .count(groupedBy: \.createdAt, per: .day, on: db)
            .filled(from: since, through: now)  // decision 3
    }

    /// Rails: `unique_viewers` — `scope.distinct.count(:ip_hash)`.
    func uniqueViewers(since: Date?, on db: Database) async throws -> Int {
        let scope = since.map { views.where(\.createdAt >= $0) } ?? views
        return try await scope.countDistinct(\.ipHash, on: db)
    }

    /// Rails: `top_posts_by_engagement` — loves per distinct viewer in the
    /// window, highest first. A post with views but no distinct viewer
    /// cannot occur (`ipHash` is non-optional), so no `NULLS LAST` case.
    func topEngaged(limit: Int, since: Date, on db: Database) async throws -> [(post: Post, score: Double)] {
        let viewers = try await views.where(\.createdAt >= since)
            .countDistinct(\.ipHash, groupedBy: \.postID, on: db)  // [ObjectID: Int], every value ≥ 1
        let posts = try await Post.live.where(.in(\.id, Array(viewers.keys))).all(on: db)
        return posts
            .map { (post: $0, score: Double($0.lovesCount) / Double(viewers[$0.id, default: 1])) }
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map { $0 }
    }
}
```

`app/queries/SubscriberGrowthQuery.swift` (port of `subscriber_growth_query.rb`;
prose-swift's `Subscriber.confirmedAt` is `Date?`, and `Subscriber.confirmed`
is `where(\.confirmedAt != nil, \.unsubscribedAt == nil)`):

```swift
struct SubscriberGrowthQuery {
    var subscribers: Query<Subscriber> = Subscriber.confirmed

    /// Rails: `growth_by_month(since:)`.
    func byMonth(since: Date, now: Date, on db: Database) async throws -> DateBucketCounts {
        try await subscribers.where(\.confirmedAt >= since)
            .count(groupedBy: \.confirmedAt, per: .month, on: db)  // Date? field: nil never buckets
            .filled(from: since, through: now)
    }

    /// Rails: `cumulative_by_month(since:)` — a running total from the
    /// pre-range baseline.
    func cumulativeByMonth(since: Date, now: Date, on db: Database) async throws -> [(month: String, total: Int)] {
        var running = try await subscribers.where(\.confirmedAt < since).count(on: db)
        return try await byMonth(since: since, now: now, on: db).map { bucket in
            running += bucket.count
            return (month: bucket.key, total: running)
        }
    }
}
```

The revenue table (`membership_growth_query.rb:20-28`), where two series
must line up month by month:

```swift
let new = try await Membership.where(\.createdAt >= since)
    .count(groupedBy: \.createdAt, per: .month, on: db).filled(from: since, through: now)
let canceled = try await Membership.where(\.status == .canceled, \.canceledAt >= since)
    .count(groupedBy: \.canceledAt, per: .month, on: db).filled(from: since, through: now)
let rows = zip(new, canceled).map { (month: $0.key, new: $0.count, canceled: $1.count) }
```

Chart data for the `data-*-value` attribute (draft 28): the keys are
zero-padded ISO strings, so lexical order is chronological and a
`JSONEncoder` with `.sortedKeys` emits them in the order the chart draws:

```swift
let chart = Dictionary(uniqueKeysWithValues: byDay.map { ($0.key, $0.count) })  // encoded with .sortedKeys
```

## Decisions

### 1. `count(groupedBy:per:on:)` on `Date` and `Date?` fields only

```swift
/// The unit `count(groupedBy:per:on:)` buckets by, always in UTC.
public enum DateBucketUnit: Sendable, Hashable {
    case day    // key "2026-12-15", start 2026-12-15T00:00:00Z
    case month  // key "2026-12",    start 2026-12-01T00:00:00Z
}

extension Query {
    public func count(groupedBy keyPath: KeyPath<M, Date>, per unit: DateBucketUnit, on db: Database)
        async throws -> DateBucketCounts
    public func count(groupedBy keyPath: KeyPath<M, Date?>, per unit: DateBucketUnit, on db: Database)
        async throws -> DateBucketCounts
}
```

- **The `Date` constraint is the overload set.** There are exactly two
  overloads, on `KeyPath<M, Date>` and `KeyPath<M, Date?>`. `count(groupedBy:
  \.title, per: .day, on: db)` does not compile: no overload with `per:`
  takes a `KeyPath<M, String>`, and the `per:`-less `count(groupedBy:on:)`
  does not match the labels. A compile-fail fixture pins it (decision 6).
  Two overloads rather than a `DateBucketable` protocol follow `find`'s
  existing pair (`Query+Terminals.swift:26,35`) and add no public protocol.
- **Same label as `count(groupedBy:on:)`** (`Query+Terminals.swift:69`), with
  `per:` saying what differs. 0054 §3 gave the array form its own label
  because an overload on `KeyPath<M, [E]>` would be ambiguous with the
  generic `V`; here the extra `per:` argument removes any ambiguity.
- **Only the filter applies**, as for every grouped count: `sort`, `skip`
  and `limit` are ignored. A blank text search returns an empty result and
  sends nothing (`isKnownEmpty`, as at `Query+Terminals.swift:72`).
- **Units are `day` and `month`.** Weeks, hours and years have no Prose
  caller (issue, out of scope). Adding a case is additive.

*Rails analogue:* `scope.group("DATE(created_at)").order(...).count` and
`group("strftime('%Y-%m', confirmed_at)")` — Prose's `TimeBucketing`.

### 2. The result is an ordered `DateBucketCounts`, not a dictionary (question 1)

```swift
/// Counts per UTC day or month, oldest first. Rails analogue: the ordered
/// hash `group("DATE(created_at)").order(...).count` returns.
public struct DateBucketCounts: Sendable, Hashable, RandomAccessCollection {
    public struct Bucket: Sendable, Hashable {
        public let start: Date   // the bucket's first instant, UTC
        public let key: String   // "2026-12-15" (.day) or "2026-12" (.month)
        public let count: Int
    }
    public let unit: DateBucketUnit
    // RandomAccessCollection over [Bucket], ascending by start; no duplicate starts.
    public var startIndex: Int { get }
    public var endIndex: Int { get }
    public subscript(position: Int) -> Bucket { get }
}
```

- **Ordered, ascending.** Every caller draws a time axis or a table by
  month. `[String: Int]` (the issue's first sketch) has no order, and
  encoding it for the chart would scramble the bars unless the encoder
  sorts. The server sorts (`$sort: {_id: 1}`), so the app never does.
- **A struct, not `[(key, count)]`.** It carries `unit`, which `filled`
  (decision 3) needs even when the result is empty, and a typed `start:
  Date` beside the key. CLAUDE.md asks for real types over strings; the
  key is still there because every Prose consumer is a string consumer —
  JSON keys `formatDayLabel` parses in `svg_chart.js`, and the revenue
  table's `row[:month]`.
- **`key` is derived in Swift from `start`,** in a Gregorian calendar fixed
  to UTC, zero-padded (`yyyy-MM-dd` / `yyyy-MM`), so it is byte-for-byte
  Prose's SQLite key. The server returns only the truncated `Date`
  (decision 4); one source of truth, no string parsing.
- **Empty match → empty collection,** never an error.

*Rejected:* `[String: Int]` — unordered and stringly. `[(key: String,
count: Int)]` — ordered, but an empty one cannot say which unit to fill, and
there is no `Date` to compare. A `Date`-keyed `[Date: Int]` — unordered
again, and the app formats keys in its local time zone by mistake.

### 3. Zero-filling: `filled(from:through:)` on the result, not in the terminal (question 1)

```swift
extension DateBucketCounts {
    /// Every bucket from the one containing `from` to the one containing
    /// `through`, with 0 for buckets no document fell in. Buckets already
    /// present keep their counts, including any outside the range.
    public func filled(from: Date, through: Date) -> DateBucketCounts
}
```

- **The terminal never fills.** A `$group` cannot emit a group with no
  documents, and Rails' `group.count` does not either; the terminal returns
  what the server counted.
- **Filling is framework code, not app code,** because it must enumerate
  exactly the boundaries the server truncated to — UTC midnights, UTC
  first-of-month — and derive identical keys. In app code that is ten lines
  around a `Calendar` whose `timeZone` defaults to the machine's, and a
  wrong one silently produces two buckets for one day. It is a pure
  function of the value (no database), so it is unit-tested without Mongo.
- **For the `all` range** (Prose: `Time.at(0)`), the app fills from the first
  bucket (`from: counts.first?.start ?? now`), not from 1970; the doc comment
  says so. `from > through` returns the value unchanged.

**Owner confirmed, 2026-12-15: fill.** Prose does not fill (see
"Pulling need"), and draft 28's criteria keep the gaps. The recommendation is
to fill: a sparkline or bar chart that drops empty days misstates the trend,
which is a Prose defect under owner decision "fix Prose's defects", and the
revenue table's `zip` (above) becomes trivial. If the owner keeps Prose's
gaps, `filled` is not built (no speculative API) and #455/#456 keep their
"absent" criteria.

*Rejected:* filling server-side with `$densify` + `$fill` — it moves a
presentation choice into the pipeline, still needs the range bounds from the
app, and was not probed; filling inside the terminal with a `range:`
argument — it conflates the filter with the axis and forces a range on
callers that want the raw counts.

### 4. UTC, `$dateTrunc`, and the emitted pipeline (questions 2 and 4)

UTC is the only time zone, with no parameter, as the issue proposes: Prose
buckets UTC timestamps with SQLite's `DATE()`/`strftime`, and no page
offers a zone. The zone is written into the pipeline (`"timezone": "UTC"`)
rather than left to the server's default, so the stage says what it means.

The pipeline, documented beside the method as `groupPipeline` is
(`Query+Terminals.swift:110`) and exposed as a `package` accessor for the
shape test:

```text
[ {$match: <filter>},
  {$group: {_id: {$dateTrunc: {date: "$<path>", unit: "day"|"month", timezone: "UTC"}},
            count: {$sum: 1}}},
  {$match: {_id: {$ne: null}}},
  {$sort: {_id: 1}} ]
```

- **`$dateTrunc`, not the issue's `$dateToString`.** Both were probed; both
  bucket identically. `$dateTrunc` returns a BSON date, so `_id` decodes as
  `Date` and sorts as a date; the key is derived from it (decision 2).
  `$dateToString` would make the server's string the source of truth and the
  `Date` a parse. `$dateTrunc` needs MongoDB 5.0; CI's service and the
  probe are `mongo:8` (PRD toolchain line).
- **The filter is the first `$match`,** so `\.createdAt >= since` uses
  draft 27's `createdAt` index exactly as `count(on:)` does.
- **Built with MongoKitten's stages**, as the existing grouped counts are:
  `Match(where:)` (`MongoKitten/AggregateStage.swift:56-64`),
  `Group(_ document:)` (:145-150, which wraps any `Document`, so
  `$dateTrunc` is an ordinary sub-document — MongoKitten has no typed
  date-expression API, and none is needed), a second `Match`, and
  `Sort(by: "_id", direction: .ascending)` (:229-239, `Sorting.Order.ascending`
  is `1 as Int32`), inside `collection.buildAggregate { … }`
  (`AggregateBuilder.swift:148`), decoded and drained as
  `Query+Terminals.swift:74-77` does.

**Probed** on the local `mongo:8` image (server 8.3.17), 2026-12-15: views at
2026-11-30T23:59Z and 2026-12-01T00:01Z land in two day buckets
(`2026-11-30T00:00Z`, `2026-12-01T00:00Z`) and two month buckets; a document
with a `null` or missing date groups under `_id: null`, which sorts first —
hence the `$ne: null` stage; a string stored in the field makes the server
fail the aggregation (code 7157932), which surfaces as the driver's thrown
error, as any server error on a grouped count does today.

### 5. Optional dates: allowed, and `nil` is never a bucket (question 3)

`count(groupedBy: \.confirmedAt, per: .month, on:)` on a `Date?` compiles.
A document whose date is `nil` or missing is in no bucket: the
`{$match: {_id: {$ne: null}}}` stage drops the `null` group server-side. The
same stage serves the `Date` overload, where a document missing a
non-optional date is skipped rather than failing a decode (unlike
`count(groupedBy:on:)`, whose doc comment says it throws): there is no row
to decode for it. Both overloads emit the identical pipeline.

*Rejected:* a compile-time refusal of `Date?` — every Prose call site
(`confirmed_at`, `canceled_at`) is optional, and each already filters
`>= since`, which excludes `nil`; forcing a `where(\.x != nil)` adds a line
that changes nothing. A `nil` bucket in the result (Rails/SQLite returns a
`nil` key for `DATE(NULL)`) — a chart cannot place it, and `Bucket.start`
would have to become optional for every caller.

### 6. `countDistinct(_:on:)` and `countDistinct(_:groupedBy:on:)`

```swift
extension Query {
    /// How many distinct non-null values of `keyPath` the matches hold.
    /// Rails analogue: `relation.distinct.count(:ip_hash)`.
    public func countDistinct<V>(_ keyPath: KeyPath<M, V>, on db: Database) async throws -> Int

    /// Per value of `groupKey`, how many distinct non-null values of
    /// `keyPath` its matches hold. Rails analogue:
    /// `relation.group(:post_id).distinct.count(:ip_hash)`.
    public func countDistinct<V, K: Hashable & Decodable>(
        _ keyPath: KeyPath<M, V>, groupedBy groupKey: KeyPath<M, K>, on db: Database
    ) async throws -> [K: Int]
}
```

Pipelines (`package` accessors beside them, like `groupPipeline`):

```text
countDistinct(_:):
[ {$match: <filter>}, {$group: {_id: "$<path>"}}, {$match: {_id: {$ne: null}}}, {$count: "count"} ]

countDistinct(_:groupedBy:):
[ {$match: <filter>},
  {$group: {_id: {k: {$ifNull: ["$<groupPath>", null]}, v: "$<path>"}}},
  {$match: {"_id.v": {$ne: null}}},
  {$group: {_id: "$_id.k", count: {$sum: 1}}} ]
```

- **SQL's `COUNT(DISTINCT x)` ignores NULLs; so do these.** The probe shows
  `$group` keeps `null` (and, in the pair, omits a missing `v` from the
  `_id` document); the `$ne: null` stage drops both. Without it a missing
  `ipHash` would count as one more viewer.
- **A missing group key is `null` before it is paired** (`$ifNull`, added
  2026-12-30, #753). The pair omits a missing `k` as it does a missing `v`,
  so without it a value held by one document that lacks the group field and
  by another that stores `null` there made two pairs, and counted twice
  under the `nil` key.
- **No match → `0` / `[:]`.** `$count` emits no document on an empty
  input (probed); the terminal reads that as 0. A group whose values are all
  `nil` has no key, as a group with no rows has none in Rails.
- **`V` is unconstrained**: the value is never decoded, only its path is
  read. `K` follows `count(groupedBy:on:)`'s rules (optional `K` yields a
  `nil` key; a missing non-optional key throws on decode). An array-valued
  `V` counts distinct whole arrays, as `count(groupedBy:)` groups whole
  arrays; no Prose caller does that.
- **`$count`** is MongoKitten's `Count(to:)` (`AggregateStage.swift:270-276`).
- **Replaces draft 28's `count(groupedBy: \.ipHash).count`,** which ships
  one row per viewer to the app to count them.

### 7. Still not the builder (question 5)

ADR 0013 §9 rejected `aggregate { Match; Group; Project }` as "more magic
than it's worth with one real pipeline" and said it returns "when a second
pipeline shape is pulled". Honestly counted, 0054 §3 already added a second
shape (`$unwind`), and this record adds three more. The verdict stands
anyway, and the trigger is restated:

- Every shape so far is a **count** with a fixed pipeline and a typed
  result the framework decodes. A builder would hand the app `Document`
  results (breaking 0013 §12's "no `Document` in the public API") and
  would need an expression DSL for `$dateTrunc` — exactly the cost §9 named
  for `$setIntersection`.
- **The new trigger is not a shape count but a kind:** the builder is
  reconsidered when a pulled need is not a count — a sum, an average, a
  `$lookup` — or when a count needs a stage these terminals cannot take as
  an argument. The issue's out-of-scope list (sums, averages, `$lookup`,
  week buckets, time zones) is where that would come from; none is pulled.

## Rails analogue and the divergence

`group("DATE(created_at)").order(...).count`, `group("strftime('%Y-%m', …)")`,
`distinct.count(:ip_hash)` and `group(:post_id).distinct.count(:ip_hash)`.
The divergences, all deliberate:

- **KeyPaths and a `per:` enum replace SQL fragments.** A misspelt column or
  a non-date field fails to compile; Rails' `DATE(creatd_at)` fails at run time.
- **Only `Date` fields can be bucketed** — two overloads, no protocol.
- **The result is an ordered struct with typed `start` and string `key`,**
  not an ordered hash of strings.
- **`nil` is never a bucket and never a distinct value** (SQL agrees for
  `COUNT(DISTINCT)`, differs for `GROUP BY DATE(NULL)`).
- **UTC only,** spelled in the pipeline.
- **Filling the axis is one explicit call** (pending decision 3), not
  something every caller re-derives.

## Alternatives rejected

- **The `aggregate { … }` result builder** — decision 7; more magic than
  it's worth while every pulled shape is a fixed count.
- **`db.mongo` raw pipelines in `app/queries/DateBuckets.swift`** (draft 28's
  fallback) — raw BSON and `import MongoKitten` in app code three times
  over, for shapes the framework can own and test once.
- **A `timeZone:` parameter** — no Prose page reads one; additive later.
- **`$dateToString` keys** — decision 4: a string source of truth and a parse
  for the typed `start`, where `$dateTrunc` gives the date directly.
- **`countDistinct` as `count(groupedBy:).count`** — correct but ships every
  distinct value to the app to count it.
- **A generic `count(groupedBy:per:)` over a `DateBucketable` protocol** —
  a public protocol to express what two overloads already say.

## Implementation (what it touches)

- **CumulusData:**
  - `Query+Terminals.swift`: the two `count(groupedBy:per:on:)` overloads,
    the two `countDistinct` terminals, their `package` pipeline accessors
    (`dateBucketPipeline(for:per:)`, `distinctCountPipeline(_:)`,
    `distinctCountPipeline(_:groupedBy:)`), each pipeline documented in its
    `///` with the Rails analogue; private row types beside `GroupRow`.
  - New `DateBucketCounts.swift`: `DateBucketUnit`, `DateBucketCounts`,
    `Bucket`, the UTC key derivation and (if decision 3 is accepted)
    `filled(from:through:)`.
  - No change to `Model`, `@Model`, the macros, or `Package.swift`.
- **Tests:**
  - Mongo integration (real `mongod`, skip when absent), new
    `DateBucketIntegrationTests.swift`: 23:59Z and 00:01Z on two days; a month
    boundary on two months; ascending order; an empty match returns an empty
    result; a `Date?` field with `nil` and missing values excluded; a blank
    text search sends nothing. `countDistinct`: duplicates within a group,
    the same value across groups, `nil`/missing values not counted, empty
    match → 0 / `[:]`, checked against a hand-computed fixture.
  - Pipeline shape (unit, no Mongo), in `QueryTests.swift` beside
    `GroupPipelineTests` (:322): the first stage is `{$match: filter}`
    and each pipeline equals the documented one exactly.
  - Pure unit: `key` for `.day`/`.month` at UTC edges (a `Date` that is
    still the previous day in any western zone); `filled` adds zeros,
    keeps outside buckets, handles empty input and `from > through`.
  - Compile-fail fixture `Tests/CumulusDataTests/CompileFail/date-bucket-non-date-field.swift`
    (`count(groupedBy: \.title, per: .day, on:)`) in `CompileFailTests`.
  - `PublicTypeNameTests` and `DriverBoundaryTests` pick up the two new
    public types automatically; neither names a driver type.
- **Named checks for the implementer** (not verified in this design):
  - that a key-path literal to a `Date` field does not resolve ambiguously
    between the `Date` and `Date?` overloads (`find`'s pair suggests it
    resolves; compile it);
  - that the BSON decoder decodes `$count`'s `int32` into `Int`
    (`GroupRow.count` already decodes `$sum`'s `int32` as `Int`, so expected).
- **No new dependency, no migration, no index.** Draft 27's `createdAt`
  index serves every `$match`.

## Answers to the issue's questions

1. **Result type:** an ordered `DateBucketCounts` (ascending `Bucket`s with
   `start: Date`, `key: String`, `count: Int`) for time buckets; `Int` and
   `[K: Int]` for distinct counts. **Filling** is framework code,
   `filled(from:through:)`, never done by the terminal — pending the owner's
   call on whether the port fills at all (decision 3; Prose does not).
2. **Time zone:** UTC, written into the pipeline, no parameter.
3. **Optional dates:** allowed; a `nil` or missing date is excluded
   server-side, never a bucket (decision 5).
4. **Pipelines:** decisions 4 and 6, with `$dateTrunc` in place of the
   issue's `$dateToString`, a `$ne: null` stage in each, and the filter as
   the first `$match`; each documented beside its method and shape-tested.
5. **Still not the builder:** yes; the trigger becomes "a pulled need that
   is not a count", not a number of shapes (decision 7).

## Out of scope

- The `aggregate { … }` builder (0013 §9 stays, decision 7).
- Sums, averages, `$lookup`, time-zone parameters, week/hour/year buckets.
- Pre-aggregated roll-up collections; Prose and the port compute live.
- JSON encoding helpers for chart attributes (drafts 28/29 own the view;
  `.sortedKeys` on ISO keys already yields chronological order).

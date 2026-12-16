---
title: "ODM: count per UTC day or month, and distinct counts per group — the second aggregation shape ADR 0013 §9 deferred"
labels: [complexity:medium, area:odm, kind:feature, needs-adr]
depends_on: []
---
## Milestone & why now
M5, track C. Found while drafting 28 and 29 (analytics dashboards).

ADR 0013 §9 kept one aggregation shape, `count(groupedBy:)`
(`Sources/CumulusData/Query+Terminals.swift:69`), and its
`groupedByElementOf:` twin (:98). It rejected the
`aggregate { Match; Group; Project }` builder as "more magic than it's
worth with one real pipeline". The ADR said it "returns when a second
pipeline shape is pulled". Prose's dashboards pull two.

**Time buckets.** Prose groups by SQLite `DATE()` and
`strftime('%Y-%m', …)` (`app/models/concerns/time_bucketing.rb:7-14,25-29`):
- page views per day (`post_views_query.rb`): traffic page, admin
  dashboard and post dashboard (27–29);
- confirmed subscribers per month (`subscriber_growth_query.rb`): growth
  page (28);
- memberships per month (`membership_growth_query.rb`): revenue page (34).

**Distinct counts per group.** "Top engaged posts" divides loves by
distinct viewers per post (`post_engagement_query.rb:25-27`, draft 29).
"Unique viewers" is the count of distinct `ipHash` values. Draft 28 does
it as `count(groupedBy: \.ipHash).count`, which ships one group per
viewer back to the app.

Without this, 28 and 29 fall back to ADR 0013 §12's `db.mongo` escape
hatch in one app file (`app/queries/DateBuckets.swift`). That works, but
it is raw BSON in app code, three times over.

## App-developer API
A sketch for `/design-api` to settle as an `extends 0013` record (not an
edit of 0013):
```swift
// per-day views since a date; keys are "2026-12-15"
let byDay = try await PostView.where(\.createdAt >= since)
    .count(groupedBy: \.createdAt, per: .day, on: req.db)        // [String: Int], or ordered pairs

// per-month confirmed subscribers; keys are "2026-12"
let byMonth = try await Subscriber.where(\.confirmedAt >= since)
    .count(groupedBy: \.confirmedAt, per: .month, on: req.db)

// distinct viewers per post, and overall
let viewersPerPost = try await PostView.where(\.createdAt >= since)
    .countDistinct(\.ipHash, groupedBy: \.postID, on: req.db)   // [ObjectID: Int]
let uniqueViewers  = try await PostView.where(\.createdAt >= since)
    .countDistinct(\.ipHash, on: req.db)                          // Int
```
Questions the record must answer:
1. **Result type.** A dictionary or ordered `[(key, count)]`? The charts
   need the days in order, and they also need the missing days filled
   with zero. Prose fills them in Ruby. Is filling app code?
2. **Time zone.** Prose buckets in UTC (SQLite `DATE()` on UTC
   timestamps). The default is UTC, with no time-zone parameter until
   something pulls one.
3. **Optional dates.** `confirmedAt: Date?`: a nil date matches no
   bucket. Is a nil date excluded, or is that a compile-time refusal?
4. **The pipeline emitted:**
   - per day:
     `[$match, {$group: {_id: {$dateToString: {format, date, timezone: "UTC"}}, count: {$sum: 1}}}, {$sort: {_id: 1}}]`
   - distinct counts: `$group` on the pair, then `$group` on the outer
     key.
   - Each pipeline is documented beside the method, as `count(groupedBy:)`
     documents its own (:110).
5. Whether this is still "not the builder". Two named terminals keep §9's
   verdict on the builder. If a third shape arrives, the builder is
   reconsidered.

## Rails analogue / deliberate divergence
The analogue is
`group("DATE(created_at)").count` and `distinct.count(:ip_hash)`. The
divergences:
- KeyPath-typed fields and a `per:` enum replace SQL fragments.
- Only `Date` fields can be bucketed, a compile-time constraint.

## Acceptance Criteria
- [ ] An accepted ADR (extends 0013) settles questions 1–5 before code.
- [ ] `count(groupedBy:per:)` returns ordered UTC buckets. Mongo
      integration tests:
      - views at 23:59 and 00:01 UTC land on two days;
      - a month boundary lands on two months;
      - an empty match returns an empty result.
- [ ] A `KeyPath` to a non-`Date` field does not compile (a
      compile-failure test or a documented generic constraint).
- [ ] `countDistinct(_:groupedBy:)` and `countDistinct(_:)` return the
      same numbers as a hand-computed fixture. Integration tests cover
      duplicates within one group and the same value across groups.
- [ ] The filter from `where(...)` is the `$match` stage, so it uses the
      model's indexes. A test inspects the emitted pipeline, as the
      existing grouped-count test does.
- [ ] Public API documented with `///`, naming the Rails analogue.

## Tests
- Mongo integration tests (real `mongod`; skip when absent).
- Pipeline-shape unit tests.

## Out of scope
- The `aggregate { … }` result builder (ADR 0013 §9 stays).
- Sums, averages, `$lookup`, time-zone parameters and week buckets: no
  Prose page reads them.
- Pre-aggregated roll-up collections. Prose computes live, and so does
  the port.

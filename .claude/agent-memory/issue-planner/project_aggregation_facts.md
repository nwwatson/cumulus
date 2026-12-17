---
name: cumulus-aggregation-facts
description: Verified facts for planning any CumulusData aggregation terminal (grouped, date-bucketed, distinct counts) — which MongoKitten stage builders exist, mongosh-probed server behaviour for $dateTrunc/$count/null groups, KeyPath overload-pair diagnostics, Collection-type `max` trap, where shared test files force new-file placement
metadata:
  type: project
---

Verified 2026-12-16 while planning #480 (ADR 0076). MongoKitten 7.16.3,
mongo:8 = server 8.3.17, Swift 6.4.4 (macOS) and 6.2.4 (`swift:6.2-noble`).

**MongoKitten stages** (`Sources/MongoKitten/AggregateStage.swift`):
`Match(where: Document)`, `Group(_: Document)`, `Sort(by:direction:)`,
`Count(to:)`, `Unwind`, `Project`, `Limit`, `Skip`, `Lookup`, `AddFields`,
`ReplaceRoot`, `Sample`, `Out`, `GeoNear`. Each has a public `stage:
Document` (usable as a drift pin in a shape test). There is **no typed
expression API** (`$dateTrunc`, `$dateToString`, …): expressions are plain
nested `Document` literals inside `Group`. `Sort(by:)` takes MongoKitten's
`FieldPath`; inside CumulusData bare `FieldPath` is Cumulus's own, so pass a
string literal or qualify. `{$ne: null}` is `["$ne": Null()]`.

**Server facts (mongosh, throwaway container on no published port):**
- `$group` keeps a `null`/missing key as `_id: null`; in a compound `_id`
  a missing field is omitted and an explicit null is kept — one
  `{"_id.v": {$ne: null}}` drops both.
- `$count` on empty input returns no document, not `{count: 0}`.
- `$dateTrunc` with `timezone: "UTC"` returns a BSON date; a string in the
  field fails the whole aggregation (code 7157932).
- A leading `$match` on an indexed field shows `IXSCAN` in `explain`.
- `$group` output order is unspecified: an "ascending" integration
  assertion can pass without `$sort`; pin `$sort` in the shape test.

**Compiler facts (stub probe, identical on both toolchains):**
- A concrete overload pair `KeyPath<M, Date>` / `KeyPath<M, Date?>` resolves
  without ambiguity for `\.field` literals (also beside a generic
  `KeyPath<M, V>` overload with fewer labels).
- A key path of another value type against such a pair fails with
  `no exact matches in call to instance method '<name>'` plus notes
  `found candidate with type 'KeyPath<Post, String>'` — not the
  "cannot convert value" wording a single overload gives.
- Inside a type conforming to `Collection`, unqualified `max(a, b)` /
  `min(a, b)` resolve to the Sequence instance method and fail to compile;
  write `Swift.max`.
- A struct with `startIndex`/`endIndex`/`subscript(Int)` over a stored
  array satisfies `RandomAccessCollection` with no other members.
- UTC Gregorian `Calendar` as a `static let` compiles in Swift 6 mode;
  day/month truncation and `date(byAdding:)` agree on macOS and Linux
  (run with `TZ=America/Los_Angeles` to prove zone independence).

**Why:** the ADR's "named checks for the implementer" and its probe claims
were re-run so the plan could state them as facts.

**How to apply:** for a further aggregation shape, start from these and
re-probe only what is new. A fresh worktree has no `.build`; read driver
sources from the main checkout's `.build/checkouts/`, and use a stub for
overload probes. When sessions run in parallel, shape tests go in a new
file rather than `QueryTests.swift`; `CompileFailTests.swift` is the one
shared test file a new fixture must touch (one `@Test` above
`// MARK: Harness` plus a header clause).

Related: [[cumulus-odm-write-facts]], [[swiftc-probe-method]],
[[probe-language-claims]].

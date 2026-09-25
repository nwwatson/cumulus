---
title: "Aggregation pipeline builder: $match/$group/$sort/$limit/$project into typed results (related posts, per-author counts)"
labels: [complexity:high, area:odm, kind:feature, needs-adr]
depends_on: [01-design-odm-surface, 04-query-builder]
---
> **Closed for M1 by ADR 0013 §9 (2026-09-25) — more magic than it's
> worth.** The per-author count ships as `count(groupedBy:)` in 04; related
> posts is one `.containsAny` query ranked by shared tags in Swift (24).
> A result builder over one real pipeline — plus an expression DSL for
> `$setIntersection` — is not pulled. It returns when a second pipeline
> shape is, reusing `Query` as `Match`. The original draft follows for the
> record.

## Milestone & why now
M1. The epic seed says "the archive needs it" — **Prose has no archive
page** (no route, controller, or view groups posts by date; verified in
`config/routes.rb`). The honest M1 pulls are:

- `Post#related_posts` (`app/models/post/discoverable.rb:21–32`): live
  posts sharing tags with this one, ranked by `COUNT(shared tags) DESC,
  published_at DESC`, limit 3, then back-filled by category and recency.
  In Mongo that is `$match` (tagIDs ∩), `$project` (size of `$setIntersection`),
  `$sort`, `$limit`.
- `authors/index.html.erb`: per-author live post count — an N+1 in Rails;
  here one `$match` + `$group(by: authorID) { $sum: 1 }`.

Two real stages-in-anger. If the ODM ADR (01) concludes both are cheaper
done in Swift over already-loaded documents (Prose has hundreds of posts,
not millions), this issue closes as "more magic than it's worth" and the
port does the ranking in memory — that verdict must be written down, not
assumed.

## App-developer API
```swift
struct AuthorCount: Codable { let authorID: ObjectID; let count: Int }

let counts = try await Post.aggregate(AuthorCount.self, on: db) {
  Match(Post.live)                                   // reuse a Query's filter as a stage
  Group(by: \.authorID) { Sum("count") }
}

struct Related: Codable { let post: Post; let shared: Int }
let related = try await Post.aggregate(Related.self, on: db) {
  Match(Post.live.where(\.id != post.id, \.tagIDs.in(post.tagIDs)))
  Project { Field("post", .root); Field("shared", .sizeOf(.setIntersection(\.tagIDs, post.tagIDs))) }
  Sort(\Related.shared, .descending, \Related.post.publishedAt, .descending)
  Limit(3)
}
```

Exact spellings per ADR 0009 decision 9.

## Rails analogue / deliberate divergence
`Post.joins(:tags).group("posts.id").order("COUNT(tags.id) DESC")` — SQL
strings in Ruby. Divergence: stages are a result builder over KeyPaths; the
result type is a `Codable` struct the pipeline decodes into, so a
`$project` that omits a field the struct needs is a decode error naming
the field, not a `nil` surprise. Raw `Document` stages remain reachable
for what the builder lacks (conventions skill: "then file the gap").

## Acceptance Criteria
- [ ] `Match`, `Group` (with `Sum`, `Count`, `First`, `Push` accumulators),
      `Sort`, `Limit`, `Skip`, `Project` (field rename, `$size`,
      `$setIntersection`) emit the documented BSON stage documents,
      asserted without Mongo.
- [ ] `Match` accepts a `Query<M>` so scopes are reused, not re-spelled.
- [ ] `aggregate(T.self, on:)` decodes each result document into `T`; a
      missing field is a `DecodingError` carrying the stage-emitted
      document for diagnosis.
- [ ] A `Raw(Document)` stage escape hatch exists and is documented as the
      "file a gap" signal.
- [ ] The two Prose pipelines above run against seeded data and return the
      order Rails returns for the same fixture set (test data: five posts,
      three tags, two authors, one draft that must be excluded).

## Tests
Unit: stage document emission for every stage/accumulator. Mongo
integration (skips cleanly): the two Prose pipelines on seeded documents.

## Out of scope
`$lookup` (no M1 pull — the feed batches authors by id), `$facet`,
`$unwind` unless the related-posts pipeline turns out to need it (then add
it, not the whole stage catalogue), `$out`/`$merge`, change streams, an
archive page.

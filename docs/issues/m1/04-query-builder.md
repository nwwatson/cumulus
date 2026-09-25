---
title: "Query builder: KeyPath predicates, sort/skip/limit, find/first/all/count/exists/count(groupedBy:), scopes as static queries"
labels: [complexity:high, area:odm, kind:feature]
depends_on: [01-design-odm-surface, 02-model-macro]
---
## Milestone & why now
M1. Every public page reads through one of these (prose-rails):

- `Post.live.by_publication_date.limit(1)` + `.where.not(id:)` —
  `posts_controller.rb:6–23`, with `offset`/`limit`/`exists?` pagination.
- `Post.live.find_by!(slug:)` — `posts_controller.rb:26`, 404 on miss.
- `Identity.authors.with_handle.order(:name)` — `authors_controller.rb:4`.
- `Page.live.where(show_in_navigation: true).order(:position, :title)` —
  `page/navigable.rb:5`, on every request.
- `previous_post`/`next_post` — `post/discoverable.rb:11–17`: `<`/`>` on
  `published_at` with `limit(1)`.
- `authors/index.html.erb:41` — per-author `posts.live.count` (an N+1 in
  Rails) — one `$group` via `count(groupedBy:)`, which ADR 0013 §9 moves
  here from 07.
- `post/discoverable.rb:21–32` — related posts: candidates sharing any tag
  (`.containsAny`), ranked in Swift (§9).

The predicate set is exactly what those need. Spellings per ADR 0013
§3–§4.

## App-developer API
```swift
extension Post {
  /// A computed `static var`, never `static let`: `.now` is read per access.
  static var live: Query<Post> {
    Post.where(.in(\.status, [.published, .scheduled]), \.publishedAt <= .now)
  }
  static var byPublicationDate: Query<Post> { live.sort(\.publishedAt, .descending) }
}

let featured = try await Post.byPublicationDate.where(\.featured == true).first(on: db)
var listing  = Post.byPublicationDate
if let featured { listing = listing.where(\.id != featured.id) }
let page     = try await listing.skip(offset).limit(10).all(on: db)
let hasMore  = try await listing.skip(offset + 10).exists(on: db)
let post     = try await Post.live.find(\.slug, slug, on: db)       // throws ModelNotFound<Post>
let prev     = try await Post.live.where(\.publishedAt < post.publishedAt!)
                 .sort(\.publishedAt, .descending).first(on: db)
let nav      = try await Page.live.where(\.showInNavigation == true)
                 .sort(\.position).sort(\.title).all(on: db)
let related  = try await Post.live.where(\.id != post.id, .containsAny(\.tagIDs, post.tagIDs)).all(on: db)
let counts   = try await Post.live.count(groupedBy: \.authorID, on: db)   // [ObjectID: Int]
let authors  = try await Identity.where(.in(\.id, page.map(\.authorID))).all(on: db).byID()
```

## Rails analogue / deliberate divergence
`ActiveRecord::Relation` — lazy, chainable, `scope`. Divergences: `Query`
is a plain `Sendable` value with no connection inside it, so scopes are
computed `static var`s and composition is value composition (linear: a
static scope is built on another, not applied to an arbitrary query —
ADR 0013 §3); the terminal call takes `on: db` explicitly; predicates are
KeyPath operators and static factories, so a field rename is a compile
error and there is no string SQL fragment anywhere (`where("published_at
<= ?", …)` has no port).

## Acceptance Criteria
- [ ] `Query<M: Model>` is a `Sendable` value (filter, sort keys, skip,
      limit); predicate values are BSON-encoded when the predicate is
      built.
- [ ] Operators on `KeyPath<M, V>` vs `V`: `==`, `!=`, `<`, `<=`, `>`,
      `>=`; on optional fields against the wrapped type, plus `== nil`.
      Static factories on `Predicate<M>`: `.in`, `.notIn`, `.contains`
      (array field has element), `.containsAny` (array field intersects),
      `.exists`, `.or(…)`. `where(_:...)` is variadic; repeated `where`s
      AND together. Paths come from 02's `fieldPath`, embedded included.
- [ ] `sort(_:_:)` (default ascending) is stable in call order (first key
      is primary); `skip`/`limit` compose in any order and the emitted
      `find` options are the same.
- [ ] Terminals: `all`, `first` (nil on miss), `find(_ keyPath:, _ value:,
      on:)` (throws `ModelNotFound<M>` naming the model and the filter),
      `count`, `exists` (`limit(1)` + `_id` projection, never `count`),
      `count(groupedBy:on:) -> [V: Int]` (one `$match`/`$group`/`$sum`
      pipeline). `Model` forwards `where`, `sort`, `all`, `first`, `find`,
      `count` statically.
- [ ] `Array<M>.byID() -> [ObjectID: M]` for hand-batched references
      (ADR 0013 §5).
- [ ] Comparing an optional field (`\.publishedAt <= .now`) matches
      Mongo's semantics (missing/null never satisfies `<=`) and the test
      pins it with a document lacking the field.
- [ ] A predicate on a KeyPath that doesn't root at the model does not
      compile — pinned by a compile-fail fixture (a `-typecheck` golden or
      `Tests/…/CompileFail/`), not a runtime check.
- [ ] `Query.description` renders the filter/sort/options documents it
      will send, for logging and for unit tests without Mongo.
- [ ] `ModelNotFound<M>` conforms to Vapor's `AbortError` with
      `.notFound`, so the stock error middleware answers 404 — asserted in
      `CumulusFixturesTests` through a real route.

## Tests
Unit (`CumulusDataTests`): filter/sort/option document emitted for each
operator, factory and composition; `count(groupedBy:)` pipeline document;
no Mongo needed. Mongo integration (skips cleanly): seed ten `Note`s,
assert `skip`/`limit`/`exists`/`find`/`count(groupedBy:)`/optional
comparison against real results. Fixture route: not-found → 404.

## Out of scope
The aggregation pipeline builder (07 — closed for M1 by ADR 0013 §9).
Text search (08). Updates/deletes (M2). Scopes as `Query` instance members
(additive, when a page needs to apply a scope to an arbitrary query).
Cursor streaming (nothing in M1 pages more than `limit(20)` for the feed;
the sitemap loads all — acceptable at Prose's size, noted in 26).

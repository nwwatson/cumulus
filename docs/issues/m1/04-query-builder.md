---
title: "Query builder: KeyPath predicates, sort/skip/limit, find/first/all/count/exists, scopes as static queries"
labels: [complexity:high, area:odm, kind:feature, needs-adr]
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

The predicate set is exactly what those need. Spelling per ADR 0009 (01).

## App-developer API
```swift
extension Post {
  static var live: Query<Post> {
    `where`(\.status.in([.published, .scheduled]), \.publishedAt <= .now)
  }
  static var byPublicationDate: Query<Post> { live.sort(\.publishedAt, .descending) }
}

let featured = try await Post.byPublicationDate.where(\.featured == true).limit(1).first(on: db)
let page     = try await Post.byPublicationDate
                 .where(\.id != featured?.id)
                 .skip(offset).limit(10).all(on: db)
let hasMore  = try await Post.byPublicationDate.skip(offset + 10).exists(on: db)
let post     = try await Post.live.find(\.slug, slug, on: db)      // throws Post.NotFound
let prev     = try await Post.live.where(\.publishedAt < post.publishedAt!)
                 .sort(\.publishedAt, .descending).first(on: db)
let nav      = try await Page.live.where(\.showInNavigation == true)
                 .sort(\.position, .ascending).sort(\.title, .ascending).all(on: db)
```

## Rails analogue / deliberate divergence
`ActiveRecord::Relation` — lazy, chainable, `scope`. Divergences: `Query`
is a plain `Sendable` value with no connection inside it, so scopes are
`static var` (not closures) and composition is value composition; the
terminal call takes `on: db` explicitly; predicates are KeyPath operators,
so a field rename is a compile error and there is no string SQL fragment
anywhere (`where("published_at <= ?", …)` has no port).

## Acceptance Criteria
- [ ] `Query<M>` supports `where` with `==`, `!=`, `<`, `<=`, `>`, `>=`,
      `.in([...])`, `.contains(x)` (array fields), `.exists`, `.isNil`;
      multiple `where` calls AND together; an `or { … }` grouping exists
      for `live`'s two-status case if ADR 0009 didn't make `.in` cover it.
- [ ] `sort(_:_:)` is stable in call order (first key is primary);
      `skip`/`limit` compose in any order and the emitted `find` options
      are the same.
- [ ] Terminals: `all`, `first` (nil on miss), `find` (throws
      `ModelNotFound<M>` — a typed error naming the model and the
      predicate, mapped by CumulusCore to a 404 response), `count`,
      `exists` (uses `limit(1)` + projection, never `count`).
- [ ] Comparing an optional field (`\.publishedAt <= .now`) matches
      Mongo's semantics (missing/null never satisfies `<=`) and the test
      pins it with a document lacking the field.
- [ ] A predicate on an undeclared field cannot be written: the KeyPath
      must root at the model and resolve through 02's path table — the
      test is a compile-fail fixture (`#expect` via a `-typecheck` golden
      or `Tests/…/CompileFail/`), not a runtime check.
- [ ] `Query.description` renders the filter document it will send, for
      logging and for the unit tests to assert against without Mongo.
- [ ] `ModelNotFound` thrown from an action becomes a `404` with
      `text/html` body via a `CumulusCore` error middleware the generated
      app installs (`cumulus new` updated; generator test passes).

## Tests
Unit (`CumulusDataTests`): filter/sort/option document emitted for each
operator and composition, no Mongo needed. Mongo integration (skips
cleanly): seed ten `Note`s, assert `skip`/`limit`/`exists`/`find`/optional
comparison against real results. `CumulusCoreTests`: not-found → 404.

## Out of scope
Aggregation (07). Text search (08). Eager loading of references (05).
Updates/deletes (M2). Cursor streaming (nothing in M1 pages more than
`limit(20)` for the feed; the sitemap loads all — acceptable at Prose's size,
noted in 26).

---
title: "@Embedded, @References, @Timestamps: nested documents, id references with explicit loading, framework-maintained timestamps"
labels: [complexity:high, area:odm, kind:feature, needs-adr]
depends_on: [01-design-odm-surface, 02-model-macro, 04-query-builder]
---
> **Closed by ADR 0013 (2026-09-25) — not planned as a separate issue.**
> `@Embedded` is type-level and ships with the macro in 02; hand-batching
> references needs only `byID()`, which ships in 04. `@References` is more
> magic than it's worth for a one-line hand-written accessor (§5), and
> `@Timestamps` becomes plain `createdAt`/`updatedAt` fields recognised by
> name, which M1 never writes (§7). The three Prose N+1s stay avoidable:
> nothing loads lazily, and 24/25 batch by id. The original draft follows
> for the record.

## Milestone & why now
M1. From prose-rails:

- `Post belongs_to :category`, `has_many :tags, through: :post_tags`,
  `belongs_to :user` → `user.identity` (`app/models/post.rb:11–21`). The
  port stores `categoryID`, `tagIDs`, `authorID` and needs to load the
  other side for the post page, the feed, and every listing card.
- `identities.settings` (json) and the `site_settings` typography /
  dark-theme column groups are embedded documents, not collections.
- Every table has `created_at`/`updated_at`; the sitemap emits
  `updated_at` as `lastmod` (`sitemaps/index.xml.builder`).
- Three N+1s in Rails the port must not copy: `author_link` →
  `user.identity` per card (`application_helper.rb`), per-author
  `posts.live.count` (`authors/index.html.erb`), and `Page.navigation`
  per request. The loading API here decides whether they are avoidable.

## App-developer API
```swift
@Model("posts")
struct Post {
  …
  @Embedded var seo: SEO                       // struct SEO: Codable { var metaDescription: String? }
  @References(Category.self) var categoryID: ObjectID?
  @References(Tag.self) var tagIDs: [ObjectID]
  @References(Identity.self) var authorID: ObjectID
  @Timestamps var timestamps
}

let category = try await post.category.first(on: db)        // Query<Category> — nil if categoryID is nil
let tags     = try await post.tags.all(on: db)               // Query<Tag> where id in tagIDs
let posts    = try await Post.byPublicationDate.limit(10).all(on: db)
let authors  = try await Identity.where(\.id.in(posts.map(\.authorID))).all(on: db)   // one query per listing, by hand
post.timestamps.updatedAt                                    // Date; set on insert by the framework
Post.path(\.seo.metaDescription)                             // "seo.metaDescription"
```

Whether `Post.byPublicationDate.including(\.categoryID, \.authorID)` (an
eager batch loader returning `[(Post, Category?, Identity)]`) is in M1 or
the port batches by hand as above is ADR 0009's decision 5; this issue
implements what it chose.

## Rails analogue / deliberate divergence
`belongs_to`, `has_many :through`, `includes`, `timestamps`, and
`serialize`/`store` for `settings`. Divergences: a reference is a stored
id with a *query* on the other side — nothing is lazy-loaded behind a
property access, so an N+1 is visible in the code that causes it;
embedded documents replace the join table Rails needs for owned data
(`post_tags` has no port: tags are an id array); timestamps are values on
the struct, not magic columns.

## Acceptance Criteria
- [ ] `@Embedded` nests a `Codable` struct; KeyPaths through it resolve to
      dotted BSON paths in 02's table and work in 04's predicates
      (`where(\.seo.metaDescription.exists)`).
- [ ] `@References(T.self)` on `ObjectID`, `ObjectID?`, and `[ObjectID]`
      exposes a `Query<T>` accessor; the accessor for a `nil` optional id
      returns a query matching nothing (not a crash, not a full scan).
- [ ] The accessor's generated name is the property name minus `ID`/`IDs`
      (`categoryID` → `category`, `tagIDs` → `tags`); a property not ending
      in `ID`/`IDs` is a compile-time diagnostic.
- [ ] `@Timestamps` adds `createdAt`/`updatedAt`; `insert(on:)` sets both;
      decoding a document without them (imported data lacking the field)
      is a decode error naming the field, not a silent `Date()`.
- [ ] If ADR 0009 chose eager loading: `including` issues exactly one extra
      query per referenced collection (asserted by counting commands on a
      test connection), and a missing referenced document yields `nil`,
      not a throw.
- [ ] The fixture's `Note` gains one `@Timestamps` (README growth rule:
      this is the only place timestamps are integration-tested).

## Tests
Unit: path table for embedded KeyPaths; accessor query documents. Mongo
integration (skips cleanly): insert a `Note` with timestamps and read them
back; reference accessor returns the referenced document; `nil` reference
returns empty.

## Out of scope
Cascading deletes, `dependent:`, counter caches (`loves_count` is imported
as a plain `Int`). `has_many` from the *one* side (`category.posts`) — the
port writes `Post.live.where(\.categoryID == category.id)`; a `@HasMany`
sugar is speculative until M2's admin needs it. Polymorphic references.

---
title: "Port: public models — Post, Category, Tag, Identity, Page, SiteSetting with `live` scopes and indexes"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [02-model-macro, 04-query-builder, 05-embedded-references-timestamps, 06-index-migrations-db-prepare, 20-port-bootstrap-prose-swift]
---
## Milestone & why now
M1. The six models every public page reads. Source of truth is
`db/structure.sql` — **`db/schema.rb` is stale** (`config/application.rb:
19` sets `schema_format = :sql`; `schema.rb` lacks `pages`, `posts.
visibility/body_plain/show_toc`, identity bio fields, and still lists a
dropped `scheduled_at`). Use `/port` per model; each reveals gaps to file
against 02–08 before continuing (CLAUDE.md → Porting Prose).

## App-developer API
The models as the port writes them (spellings per ADR 0009):

```swift
@Model("posts") struct Post {
  @ID var id: ObjectID
  var title: String; var subtitle: String?; var slug: String
  var status: Status; var visibility: Visibility
  var publishedAt: Date?; var featured: Bool
  var readingTimeMinutes: Int; var lovesCount: Int
  var metaDescription: String?; var showTOC: Bool
  var bodyHTML: SafeHTML; var bodyPlain: String
  var tableOfContents: [TOCEntry]                      // computed at import (22); see 24
  var featuredImagePath: String?                       // /uploads/… copied by 22; variants are M5
  @References(Category.self) var categoryID: ObjectID?
  @References(Tag.self) var tagIDs: [ObjectID]
  @References(Identity.self) var authorID: ObjectID
  @Timestamps var timestamps
  enum Status: String, Codable { case draft, scheduled, published }
  enum Visibility: String, Codable { case `public`, membersOnly, paidOnly }
  static var indexes: [Index] { Index(\.slug, unique: true); Index(\.status, \.publishedAt); Index(\.categoryID); Index(\.authorID); TextIndex(\.title, \.subtitle, \.bodyPlain, …) }
  /// post/publishable.rb:5 — status in (published, scheduled) and publishedAt <= now
  static var live: Query<Post> { … }
  static var byPublicationDate: Query<Post> { … }
  var seoDescription: String { metaDescription ?? subtitle ?? String(bodyPlain.prefix(155)) }   // post.rb:30
}
@Model("categories") struct Category { … name, slug (unique), description, position }
@Model("tags")       struct Tag      { … name, slug (unique) }
@Model("identities") struct Identity { … name, handle (unique, sparse), bioHTML: SafeHTML?, websiteURL, twitterHandle, githubHandle, avatarPath: String?, isAuthor: Bool
                                        static var authors: Query<Identity> { where(\.isAuthor == true, \.handle.exists) } }
@Model("pages")      struct Page     { … title, slug (unique), status, metaDescription, showInNavigation, position, publishedAt, bodyHTML: SafeHTML
                                        static var live / navigation }
@Model("site_settings") struct SiteSetting { … name, description, themeMode, @Embedded typography: Typography, @Embedded colors: Colors, blockCrawlers, defaultOGImagePath
                                        static func single(on:) throws }
```

Deliberate flattening: `users` collapses into `Identity.isAuthor` (the
`authors` scope is `where(id: User.select(:identity_id))`,
`profileable.rb:14`); `post_tags` is `tagIDs`; `bio` markdown becomes
`bioHTML` rendered at import (no Markdown renderer in the graph — 22).

## Rails analogue / deliberate divergence
The model files under `app/models/{post,page,identity}/*.rb` concerns.
Divergences named above, plus: no `to_param` — path helpers take `slug:`
explicitly; no `before_save` callbacks (M2) — `readingTimeMinutes` and
`bodyPlain` are imported values until M2 recomputes them on save.

## Acceptance Criteria
- [ ] All six models compile with the ADR 0009 surface; `cumulus db
      prepare` creates every index listed (unique slug ×4, unique sparse
      handle, `status+publishedAt`, the text index).
- [ ] `Post.live` matches exactly the Rails predicate: a test seeds a
      published-past, published-future, scheduled-past, scheduled-future
      and draft post and asserts which two are live.
- [ ] `Page.navigation` returns live pages with `showInNavigation`,
      ordered by `position` then `title` (`page/navigable.rb:5`).
- [ ] `Identity.authors` excludes identities with no handle
      (`with_handle`, `profileable.rb:15`).
- [ ] `SiteSetting.single(on:)` throws a typed error when the collection
      is empty — no `first_or_create` write-on-read (`site_setting.rb:17`).
- [ ] Every gap found is filed in cumulus with `kind:gap` and linked from
      the PR before the workaround would have been written.

## Tests
Mongo integration in prose-swift's `AppTests` (skips cleanly): the scope
matrix above against seeded documents; `db prepare` index list.

## Out of scope
Comments, loves, subscribers, newsletters, memberships, users/passwords,
sessions, post versions, post views, chats (M2+). Validations/callbacks
(M2). `related_posts`/`previous`/`next` queries live with the page that
uses them (24).

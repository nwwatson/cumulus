---
title: "Port: public models — Post, Category, Tag, Identity, Page, SiteSetting with `live` scopes and indexes"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [02-model-macro, 04-query-builder, 06-index-migrations-db-prepare, 20-port-bootstrap-prose-swift]
---
## Milestone & why now
M1. The six models every public page reads. Source of truth is
`db/structure.sql` — **`db/schema.rb` is stale** (`config/application.rb:
19` sets `schema_format = :sql`; `schema.rb` lacks `pages`, `posts.
visibility/body_plain/show_toc`, identity bio fields, and still lists a
dropped `scheduled_at`). Use `/port` per model; each reveals gaps to file
against 02–08 before continuing (CLAUDE.md → Porting Prose).

## App-developer API
The models as the port writes them (spellings per ADR 0013):

```swift
@Model("posts") struct Post {
  var id: ObjectID
  var title: String; var subtitle: String?; var slug: String
  var status: Status = .draft; var visibility: Visibility = .public
  var publishedAt: Date?; var featured = false
  var readingTimeMinutes = 0; var lovesCount = 0
  var metaDescription: String?; var showTOC = false
  var bodyHTML: SafeHTML; var bodyPlain: String
  var tableOfContents: [TOCEntry] = []                 // computed at import (22); see 24
  var featuredImagePath: String?                       // /uploads/… copied by 22; variants are M5
  var categoryID: ObjectID?; var tagIDs: [ObjectID] = []; var authorID: ObjectID
  var createdAt: Date; var updatedAt: Date             // carried over verbatim by 22
  enum Status: String, Codable, Sendable { case draft, scheduled, published }
  enum Visibility: String, Codable, Sendable { case `public`, membersOnly, paidOnly }
  static var indexes: [Index<Post>] { [Index(\.slug, unique: true), Index(\.status, \.publishedAt), Index(\.categoryID), Index(\.authorID) /* + 08's text index */] }
  /// post/publishable.rb:5 — status in (published, scheduled) and publishedAt <= now
  static var live: Query<Post> { Post.where(.in(\.status, [.published, .scheduled]), \.publishedAt <= .now) }
  static var byPublicationDate: Query<Post> { live.sort(\.publishedAt, .descending) }
  var category: Query<Category> { Category.where(\.id == categoryID) }
  var tags: Query<Tag> { Tag.where(.in(\.id, tagIDs)) }
  var seoDescription: String { metaDescription ?? subtitle ?? String(bodyPlain.prefix(155)) }   // post.rb:30
}
@Model("categories") struct Category { … name, slug (unique), description, position }
@Model("tags")       struct Tag      { … name, slug (unique) }
@Model("identities") struct Identity { … name, handle (unique, sparse), bioHTML: SafeHTML?, websiteURL, twitterHandle, githubHandle, avatarPath: String?, isAuthor: Bool
                                        static var authors: Query<Identity> { Identity.where(\.isAuthor == true, .exists(\.handle)) } }
@Model("pages")      struct Page     { … title, slug (unique), status, metaDescription, showInNavigation, position, publishedAt, bodyHTML: SafeHTML
                                        static var live / navigation }
@Model("site_settings") struct SiteSetting { … name, description, themeMode, typography: Typography, colors: Colors, blockCrawlers, defaultOGImagePath
                                        static func single(on:) throws }
@Embedded struct Typography { var headingFont = "Playfair Display"; … }   // structure.sql:76 defaults
@Embedded struct Colors     { var background = "cream"; var darkTheme = "midnight"; … }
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
- [ ] All six models compile with the ADR 0013 surface; `cumulus db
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

---
title: "Port: authors index/show, categories show, tags show, pages catch-all"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [23-port-public-layout-and-components, 12-routes-dsl, 04-query-builder]
---
## Milestone & why now
M1. The remaining five public HTML routes: `authors#index`, `authors#show`
(paginated, `handle` param), `categories#show`, `tags#show` (unpaginated
lists), and the constrained catch-all `pages#show` — the last route in
`routes.rb`, and the one that proves the DSL's ordering guarantee (12).
Straightforward once 23–24 exist; medium because each is load-then-render
on established patterns.

## App-developer API
```swift
struct AuthorsController: Controller {
  func index(_ req: Request) async throws -> some AsyncResponseEncodable {
    let authors = try await Identity.authors.sort(\.name, .ascending).all(on: req.db)
    let counts  = try await Post.live.count(groupedBy: \.authorID, on: req.db)   // one $group (04) — replaces the per-author N+1
    return render(AuthorsIndex(authors: authors, counts: counts))
  }
  func show(_ req: Request, handle: String) async throws -> some AsyncResponseEncodable { … offset pagination, "Load more" is a full link … }
}
struct CategoriesController: Controller { func show(_ req: Request, slug: String) … Post.byPublicationDate.where(\.categoryID == category.id).all … }
struct TagsController: Controller       { func show(_ req: Request, slug: String) … Post.byPublicationDate.where(\.tagIDs.contains(tag.id)).all … }
struct PagesController: Controller      { func show(_ req: Request, slug: String) … Page.live.find(\.slug, slug) … }
```

```html
<!-- app/views/authors/show.html -->
@template(identity: Identity, posts: [Post], categories: [ObjectID: Category], page: Int, hasMore: Bool, totalPosts: Int)
@layout(Layouts.Public(title: identity.name))
@head { <AuthorMetaTags identity={ identity } /> <AuthorJSONLD identity={ identity } /> }
… avatar from identity.avatarPath (original; no variant), bio { identity.bioHTML } (rendered at import) …
```

## Rails analogue / deliberate divergence
The four controllers and views. Divergences: per-author counts are one
aggregation instead of N queries; the avatar is the original file (no
`variant(resize_to_fill:)` — M5); `strip_tags(bio).truncate(200)` on the
index card uses the importer's `bioPlain` (or the port strips tags with a
tiny regex — decide in the PR, note it).

## Acceptance Criteria
- [ ] `GET /authors` lists authors with a handle, alphabetically, each with
      its live post count (a draft does not count); `GET /authors/:handle`
      paginates ten per page with the total and a "Load more" full link;
      unknown handle → 404.
- [ ] `GET /categories/:slug` and `GET /tags/:slug` list every live post
      for that category/tag by publication date (no pagination, as Rails);
      unknown slug → 404; a category with zero posts renders the empty
      state.
- [ ] `GET /:slug` renders a live page's title and body; a draft page or
      an unknown slug is 404; `/feed`, `/up`, `/tailwind.css` are *not*
      captured (the 12 ordering test re-asserted here against the real
      route table); `/About` (capital) is 404 by constraint.
- [ ] `<head>` slots on the author pages match `authors/index.html.erb:3`
      and `authors/show.html.erb:3` content (meta description, OG,
      canonical, Person JSON-LD with `sameAs`).
- [ ] No write to Mongo during any of the five actions.

## Tests
prose-swift `AppTests` (Mongo integration, skips cleanly): each route's
happy path, 404 path, and the catch-all matrix over the sample export.

## Out of scope
Avatar variants, author `settings` UI, categories/tags *index* pages (Prose
has none), handle editing (M3).

---
title: "Port: posts index (featured, infinite scroll, search) and show (SEO head, TOC, tags, related, prev/next, teaser for gated posts)"
labels: [complexity:high, area:port, kind:feature]
depends_on: [23-port-public-layout-and-components, 04-query-builder, 08-text-search, 12-routes-dsl]
---
## Milestone & why now
M1. The two pages that *are* the blog: `posts_controller.rb`,
`posts/index.html.erb`, `posts/show.html.erb` and their partials
(`_post_navigation`, `_related_posts`, `_table_of_contents`, `_paywall`).
`/` is the root route. Together they exercise every ODM feature M1 builds
— which is the point of porting them before declaring the ODM done.

## App-developer API
```swift
struct PostsController: Controller {
  static let perPage = 10
  func index(_ req: Request) async throws -> some AsyncResponseEncodable {
    let query = req.query["q"].flatMap { $0.isEmpty ? nil : $0 }
    let page  = max(req.query["page"].flatMap(Int.init) ?? 1, 1)
    let featured = query == nil ? try await Post.byPublicationDate.where(\.featured == true).limit(1).first(on: req.db) : nil
    var base = Post.byPublicationDate.where(\.id != featured?.id)
    if let query { base = base.text(query).sortByTextScore() }
    let offset = (page - 1) * Self.perPage
    let posts = try await base.skip(offset).limit(Self.perPage).all(on: req.db)
    let hasMore = try await base.skip(offset + Self.perPage).exists(on: req.db)
    let authors = try await Identity.byID(posts.map(\.authorID) + [featured?.authorID].compactMap { $0 }, on: req.db)
    let categories = …
    let snippets = query.map { Snippets.for(posts, query: $0) } ?? [:]    // app code: <mark> around first hit in bodyPlain
    if req.headers["Turbo-Frame"].first?.hasPrefix("posts_page_") == true {
      return render(PostsPage(page: page, posts: posts, …))              // frame only, no layout
    }
    return render(PostsIndex(query: query, featured: featured, posts: posts, page: page, hasMore: hasMore, …))
  }
  func show(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable {
    let post = try await Post.live.find(\.slug, slug, on: req.db)
    async let author   = Identity.find(\.id, post.authorID, on: req.db)
    async let category = post.category.first(on: req.db)
    async let tags     = post.tags.all(on: req.db)
    async let related  = Post.related(to: post, limit: 3, on: req.db)       // app code: .containsAny + Swift ranking + back-fill (ADR 0013 §9)
    async let previous = Post.live.where(\.publishedAt < post.publishedAt!).sort(\.publishedAt, .descending).first(on: req.db)
    async let next     = Post.live.where(\.publishedAt > post.publishedAt!).sort(\.publishedAt, .ascending).first(on: req.db)
    return render(PostsShow(post: post, author: try await author, …, canView: post.visibility == .public))
  }
}
```

```html
<!-- app/views/posts/show.html -->
@template(post: Post, author: Identity, category: Category?, tags: [Tag], related: [Post], previous: Post?, next: Post?, canView: Bool)
@layout(Layouts.Public(title: post.title))
@head { <PostMetaTags post={ post } author={ author } tags={ tags } /> <PostJSONLD … /> <BreadcrumbJSONLD … /> }   <!-- #29 spelling -->
…
@if canView {
  @if post.showTOC && post.tableOfContents.count >= 3 { <TableOfContents entries={ post.tableOfContents } /> }
  <div class="trix-content" data-controller="x-post-widget code-highlight">{ post.bodyHTML }</div>
} @else {
  <p>{ String(post.bodyPlain.prefix(300)) }…</p>
  <Paywall />
}
```

Decisions recorded here (not framework): **TOC** comes from the importer
(`tableOfContents` + anchors already in `bodyHTML`, 22) — no HTML parser
in the graph, and M1 is read-only, so deriving at import is correct until
M2 recomputes on save. **Gated posts** (`visibility != public`) show the
300-char teaser and a static paywall CTA — no session exists to check
(`membership_access.rb` is M5). **Search snippets** are computed in Swift
over `bodyPlain` (08's divergence). **Post view tracking**
(`trackable.rb`, a write per GET) is *not* ported — M5 analytics.
**Loves count** renders read-only from `lovesCount`; the button is M4.
**Comments** section omitted (M4). **Subscribe CTA** omitted (M3).

## Rails analogue / deliberate divergence
The two controllers/actions and their views. Divergences above, plus
`async let` for the show page's six independent loads (Rails runs them
serially).

## Acceptance Criteria
- [ ] `GET /` renders the featured hero (when one exists), ten cards, and
      the `posts_page_1` frame with a next link iff more exist; `?page=2`
      with `Turbo-Frame: posts_page_2` returns the frame only (no
      `<html>`), asserted with `VaporTesting`.
- [ ] `GET /?q=swift` runs the text query, hides the featured hero, marks
      the first hit in each card's snippet, and renders the "no results"
      state for a miss.
- [ ] `GET /posts/:slug` renders title, subtitle, author link, date,
      reading time, category link, featured image (`featuredImagePath`),
      body, tags, related (three, ranked by shared tags then category then
      recency — test data: five posts, three tags, two authors, one draft
      that must be excluded), previous/next, and the `<head>` slot
      with `meta_tags_for_post` + `json_ld_for_post` +
      `json_ld_breadcrumb_list` equivalents (pinned HTML for a fixture
      post, compared field-by-field against Rails' helper output).
- [ ] A draft, a future-dated, or an unknown slug is 404 with the app's
      not-found page (04/12).
- [ ] A `membersOnly` post renders the teaser and paywall, never the body
      (assert the body text is absent from the response).
- [ ] `showTOC` with ≥3 headings renders the TOC with anchors matching the
      ids in `bodyHTML`; with <3 it does not.
- [ ] No write to Mongo occurs during either action (command counter from
      05 asserts zero inserts/updates).
- [ ] Gaps found are filed in cumulus before workarounds; PR lists them.

## Tests
prose-swift `AppTests` (Mongo integration, skips cleanly): the matrix
above over the three-post sample export from 22.

## Out of scope
Comments, loves button, subscribe form, view tracking, paywall logic
beyond the static CTA, fragment caching (`cache(post)` — M4), image
variants/`srcset` (M5: originals only).

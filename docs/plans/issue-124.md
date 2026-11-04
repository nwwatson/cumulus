# Issue #124: Port: posts index (featured, infinite scroll, search) and show (SEO head, TOC, tags, related, prev/next, teaser for gated posts)

## Understanding

Port `posts_controller.rb#index` / `#show`, `posts/index.html.erb`,
`posts/show.html.erb` and the four partials (`_post_navigation`,
`_related_posts`, `_table_of_contents`, `_paywall`), plus the three
`MetaTagsHelper` fills the show page's `<head>` needs
(`meta_tags_for_post`, `json_ld_for_post`, `json_ld_breadcrumb_list`) and
the index page's own `<head>` block, into the port repository
`/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift`. `/` becomes
`posts#index` (Rails `root "posts#index"`). Together these are the first
pages that read every M1 ODM feature on a real request path.

**Where the work lands.** prose-swift (`origin
https://github.com/nwwatson/prose-swift.git`). Its GitHub `master` includes
PR #4 (`issue-123-public-layout`, head `fe19ab8`, MERGED) — the local
clone is still checked out on that branch with a stale `origin/master`
ref at `1524f6f`, so step 0 is `git fetch && git checkout master && git
pull`. Per its CLAUDE.md the tree is never regenerated, framework gaps are
filed in cumulus and never worked around in the port, and the port ledger
is `docs/issues/m1/README.md` here. The main cumulus checkout (not this
worktree) is the port's `.package(path: "../cumulus")` dependency and must
be on `master` ≥ `2a34d7f` (the #123 merge) when the port builds. This
worktree is 0/0 against `origin/master` (`2a34d7f`).

**Blockers — all four `CLOSED` on cumulus, verified 2026-10-28:**

| Blocker | State | What it delivered that this plan uses |
|---|---|---|
| #123 public layout | CLOSED (cumulus PR #167; port PR #4 merged) | `Layouts.Public(title:)` with `head: Slot?`; `PostCard`, `PostPage` (via `PostPageCard.cards(...)`), `Breadcrumbs`, `JSONLD<Payload>` + `Schema.swift`'s `Organization`, `Date.longDate`/`iso8601`, `Current.{site,navigation,baseURL}`, `LoadSiteContext`, the `Routes` table with placeholder `PostsController.index/show` (`// TODO(#124)`), `AppTests.placeholderRoutesAre404` listing `/posts` and `/posts/x` for this issue to delete, `SiteTestDatabase.withApp(database:dropping:)`. Its comment on this issue (2026-10-28) lists the prop shapes — read it, it is accurate. |
| #104 query builder | CLOSED | `where`/`sort`/`skip`/`limit`, `all`/`first`/`find`/`exists`/`count`, `.in`/`.notIn`/`.containsAny`, `Array.byID()`, `ModelNotFound` → 404. |
| #108 text search | CLOSED (ADR 0016) | `Query.text(_:)` as a filter that keeps the query's sort; `.text(...)` index already declared on `Post` (#121). |
| #112 routes DSL | CLOSED (ADR 0010) | `Resources(param: "slug", index:, show:)`, typed `slug:` param, `Routes.posts.path(slug)`, `.query([...])`. |

**Where the issue body is stale against what landed** (plan against the
right column; the PR body lists these):

| Issue body says | Reality | Use |
|---|---|---|
| `base.text(query).sortByTextScore()` | ADR 0016 §4 dropped `sortByTextScore`; `text(q)` keeps `byPublicationDate`'s newest-first sort, which is also what Rails does (`order` appends `rank` after `published_at DESC`). | `base.text(query)` |
| `.where(\.id != featured?.id)` | No `!=` overload takes an optional value (`Predicate.swift:159–171`). | `.notIn(\.id, featuredIDs)` — ADR 0016's own sketch; `[]` when no featured post |
| `Identity.byID(ids, on: req.db)` | Not an API. | `Identity.where(.in(\.id, ids)).all(on: db).byID()` |
| `req.query["q"]`, `req.headers["Turbo-Frame"].first` | Vapor spellings. | `req.query[String.self, at: "q"]`, `req.headers.first(name: "Turbo-Frame")` |
| `Snippets.for(posts, query:)`, `Post.related(to:limit:on:)` | App code to write (ADR 0016 §4 "snippets are app code (draft 24)"; ADR 0013 §9 "ranked in Swift"). | `SearchSnippets.snippets(for:query:)`, `Post.related(to:limit:on:)` in `Post+Discoverable.swift` |
| `<div class="trix-content" data-controller="x-post-widget code-highlight">{ post.bodyHTML }</div>` | `show.html.erb:48–50` wraps the body in `<div class="post-detail__content prose prose-lg dark:prose-invert prose-headings:font-display prose-a:text-ink-blue prose-a:no-underline hover:prose-a:underline" data-controller="x-post-widget code-highlight">`; the `<div class="trix-content">` is *inside* `bodyHTML` already (export contract, README "content_html is what Rails serves"). | Rails' wrapper, verbatim |
| `<p>{ String(post.bodyPlain.prefix(300)) }…</p>` | Rails `truncate(300)` = first 297 characters + `...` (three ASCII dots) **only when longer than 300**, else the whole text. | `post.teaser` helper (also the hero excerpt, `index.html.erb:28`) |
| `<PostMetaTags … />`, `<PostJSONLD … />`, `<BreadcrumbJSONLD … />` | #123 settled the form: JSON-LD is `<JSONLD data={ … } />` over an `Encodable` struct in `Schema.swift` (`{ }` is refused in `<script>`, ADR 0005); meta tags are plain markup and can be an `.html` component. | `PostMetaTags` (.html), `<JSONLD data={ Article(…) } />`, `<JSONLD data={ BreadcrumbList(…) } />` |
| `@template(… tags: [Tag] …)` with `[ObjectID: …]` props elsewhere | cumulus#166: a template cannot name `ObjectID`/`Date`/`Calendar`. None of this issue's page props needs to; the listing goes through #123's `PostPageCard` workaround. | as in Files to Touch |
| "404 with the app's not-found page (04/12)" | There is no HTML 404 page in M1 (#112 plan: both `ModelNotFound` and the DSL's 404 are answered by Vapor's stock `ErrorMiddleware`, JSON body `{"error":true,"reason":…}`). | assert status 404 + `"error":true` body, as `CumulusFixturesTests.missingNoteIs404` does |
| "command counter from 05 asserts zero inserts/updates" | #105 was folded into #102/#104; there is no command counter (ADR 0016 "Consequences for #108", criterion 5). | per-collection `count(on:)` before/after + re-read the rendered post and compare `==` (models are `Equatable`), on a database this suite alone writes |
| `async let` over `req.db` | `Request` is `Sendable` (`vapor/Sources/Vapor/Request/Request.swift:11`) and `Database` is `Sendable`, so it compiles; hoist `let db = req.db` once anyway so the six loads read one value. | `async let` as the issue wants |
| `post.publishedAt!` | A live post always has one (`live` requires `publishedAt <= now`), but the port never force-unwraps: `guard let publishedAt = post.publishedAt` with previous/next `nil` otherwise. | guard |
| Two `return render(…)` of different page types from one `some AsyncResponseEncodable` action | Swift refuses two concrete types behind one `some`. The DSL's action type is the existential `(Request) async throws -> any AsyncResponseEncodable` (`Sources/CumulusCore/Routing/Resources.swift:37`), and the #123 placeholders already return a concrete `Response`. | `index` is declared `-> any AsyncResponseEncodable` and returns `render(PostsIndex(…))` or `render(PostPage(…))`; see interpretation 2 |

**What the Rails source actually does** (read, not summarised; line
numbers are prose-rails):

- `posts_controller.rb#index` — `@query = params[:q]&.strip.presence`;
  `@featured_posts = Post.live.featured.by_publication_date.limit(1)` is
  computed **whether or not there is a query**; `all_posts = Post.live
  .where.not(id: featured ids).by_publication_date.includes(:user,
  :category)`, then `.search(@query)` when present; `@page = [params
  .fetch(:page, 1).to_i, 1].max` (`"abc".to_i == 0` → 1); `offset`;
  `@next_page = @page + 1 if all_posts.offset(offset + 10).exists?`;
  `@snippets = @query ? Post.search_with_snippets(@query) : {}`; a
  `Turbo-Frame` header starting `posts_page_` renders `posts/post_page`
  with `layout: false`. `Trackable#track_post_view` runs only in `show`.
- `posts/index.html.erb` — `content_for(:title, page_title)` with **no
  argument** → the layout prints the bare site name; head: `meta_description_tag
  (site_description)` (`truncate(160)`; nothing when blank), `open_graph_tags
  (title: site_name, description: site_description, url: root_url)` (type
  `website`, `og:description` only when present, `og:image` only when
  `default_og_image_url`), `twitter_card_tags` (`summary_large_image` iff an
  image, else `summary`), `canonical_tag(root_url)`, `json_ld_tag({…
  "@type": "WebSite", name:, url:, description: })`. Hero: **`if
  @featured_posts.any?`** — no query condition — `<article class="post-card
  post-card--featured">` with `<h2 class="post-card__title">` link,
  optional subtitle, meta row (By + `author_link`, `&middot;`, `<time>`,
  `&middot;`, `N min read` — **no category**), then `<div class="post-card__
  excerpt">truncate(plain_text, 300)</div>` when content is present. Search:
  `form_with url: posts_path, method: :get, data: { turbo_action: "advance" },
  class: "search-bar"` → `<form class="search-bar" data-turbo-action="advance"
  action="/posts" accept-charset="UTF-8" method="get">`, `f.search_field :q`
  → `<input type="search" name="q" id="q" value="…" placeholder="Search
  posts…" class="form-input search-bar__input">`, `f.submit "Search"` →
  `<input type="submit" name="commit" value="Search" class="btn btn--primary"
  data-disable-with="Search">`. Listing: `if @posts.any?` → `<div
  class="post-listing" data-controller="infinite-scroll">` + `post_page`;
  `elsif @query.present?` → `<div class="empty-state"><p class="empty-state__
  text">No posts found for "q".</p></div>`; `elsif @featured_posts.empty?` →
  `No posts yet. Check back soon.`; otherwise nothing. Then the subscribe
  CTA (`subscriptions/form`, M3 — omitted per the issue).
- `posts_controller.rb#show` — `Post.live.includes(…).find_by!(slug:)`;
  `@can_view = can_view_post?(@post)` (`membership_access.rb`: `true` for
  public; `true` for a signed-in admin; else subscriber rules — with no
  session in M1 that is exactly `visibility == .public`); `related_posts`,
  `previous_post`, `next_post`; `track_post_view` (not ported, M5).
- `post/discoverable.rb` — `related_posts(limit: 3)`: `tag_matched_posts`
  (`[]` when `tag_ids` empty; else `Post.live.where.not(id:).joins(:tags)
  .where(tags: {id: tag_ids}).group(id).order(COUNT DESC, published_at DESC)
  .limit`), then `backfill_with_category` (skipped when `category_id`
  blank; `Post.live.where(category_id:).where.not(id: [id] + chosen)
  .order(published_at DESC).limit(remaining)`), then `backfill_with_recent`
  (same without the category filter). `previous_post` = `Post.live.where
  ("published_at < ?").order(desc).first`; `next_post` = `> … asc`.
- `posts/show.html.erb` — `content_for(:title, page_title(@post.title))`;
  head = the three helpers; `<article>` → `<nav class="post-detail__
  breadcrumb" aria-label="breadcrumb">breadcrumb_navigation</nav>`; `<header
  class="post-detail__header">` with `<h1 class="post-detail__title">`,
  optional `<p class="post-detail__subtitle">`, `<div class="post-detail__meta
  post-meta">`: `<span>By <strong>author_link(…, class: "text-link
  font-bold")</strong></span>`, separators, `<time datetime=iso8601>%B %-d,
  %Y</time>`, `N min read`, optional category link `text-link--category`;
  `<div class="post-detail__featured-image">` + `optimized_featured_image_tag
  (@post, class: "post-detail__featured-image-img", alt: @post.title)` when
  attached (srcset/variants are M5 — the port emits one `<img>` of the
  original with `loading="lazy" decoding="async"`); `if @can_view`: when
  `@post.show_toc && toc.has_toc?` (`TocExtractor::MIN_HEADINGS = 3`) a
  `<div data-controller="toc">` wrapping `_table_of_contents` and the content
  div, else the content div alone; `<footer class="post-detail__tags">`
  with `<a class="post-detail__tag">` per tag when any; `<div class="post-
  detail__engagement">loves/_button</div>`; `_post_navigation`;
  `_related_posts`; the comments section (M4, omitted); `else` the teaser
  `<div class="post-detail__content prose prose-lg dark:prose-invert"><p>
  truncate(plain, 300)</p></div>` + `_paywall`.
- `loves/_button.html.erb` — for an anonymous visitor (the only visitor in
  M1) the branch is `<div id="love_button_<id>" class="love-btn"><span
  class="love-btn love-btn--disabled"><svg …/><span class="love-btn__count">
  N</span></span></div>`. That *is* "read-only from `lovesCount`".
- `_table_of_contents` — `<nav class="toc" aria-label="Table of contents">
  <h2 class="toc__heading">Table of Contents</h2><ol class="toc__list">` and
  per heading `<li class="toc__item[ toc__item--level-N when N > 2]"><a
  href="#id" class="toc__link" data-toc-target="link" data-action="click->toc
  #scrollTo">text</a></li>`. The importer (#122) exports `toc` for every
  post and puts the `id` anchors into `content_html` only when Rails would
  (`show_toc` and ≥ 3 headings) — so `post.showTOC && post.tableOfContents
  .count >= 3` is exactly Rails' condition and the anchors are already in
  `bodyHTML`.
- `_post_navigation` — rendered only when either neighbour exists: `<nav
  class="post-nav" aria-label="Post navigation"><div class="post-nav__inner">`,
  two `<div class="post-nav__side[ post-nav__side--right]">`, each link
  `class="post-nav__link group"` with `<span class="post-nav__label">&larr;
  Previous Post</span>` / `Next Post &rarr;` and `<p class="post-nav__title">`.
- `_related_posts` — when any: `<section class="related-posts"><h3 class=
  "related-posts__heading">You might also like</h3><div class="related-posts
  __grid">` and per post `<article>` with an image link (`related-posts__
  image`, `alt: title`, `loading: "lazy"`; original file in the port) when
  attached, `<h4 class="related-posts__title"><a class="related-posts__link">`,
  `<time class="related-posts__date" datetime=…>`.
- `_paywall` — `<div class="paywall"><div class="paywall__fade"></div><div
  class="paywall__card">`; members-only: `<h3 class="paywall__heading">This
  post is for members only</h3><p class="paywall__description">Subscribe to
  <site> to read this post and get access to all member content.</p>` and
  `<a href="/" class="paywall__cta">Subscribe to read</a>`; paid-only:
  `This post is for paid members` / `Become a paid member of <site> to
  access this and all premium content.` and the upgrade link **only when
  `PaymentService.configured?`** — never in M1 (no payments), so omitted.
- `meta_tags_helper.rb#meta_tags_for_post` — in order: `<meta
  name="description" content="…">` (`seo_description.truncate(160)`; only
  when present), `og:title`, `og:type` `article`, `og:url` (`post_url`),
  `og:site_name`, `og:description` (when present), `og:image` (when a
  featured image; the port's URL is `baseURL + featuredImagePath`),
  `article:published_time` (iso8601), `article:author` (`author_url` when
  the handle is present, else the author's name), one `article:tag` per
  tag, `twitter:card` (`summary_large_image` iff image), `twitter:title`,
  `twitter:description` (when present), `twitter:image` (when image),
  `<link rel="canonical" href=…>`; joined by `\n`. `tag.meta` prints
  attributes in the given order with no trailing slash.
- `#json_ld_for_post` — `{@context, @type: "Article", headline,
  datePublished, dateModified (updated_at), author: {@type: "Person", name,
  url (when handle)}, description (when present), image (when featured),
  wordCount: reading_time_minutes * 238, keywords: tag names joined ", "
  (when any)}`. `#json_ld_breadcrumb_list` — `ListItem`s: Home (`root_url`),
  Category (`category_url`, when present), the post (name only, no `item`).
  `Post#seo_description` = `meta_description.presence || subtitle.presence
  || plain.truncate(155)` — the port's `seoDescription` (#121) already does
  this (its `prefix(155)` has no `...`; `truncate(155)` would append one —
  fix it here, it is this issue's first consumer).
- `test/helpers/meta_tags_helper_test.rb` pins only containment
  (`"position":1`, `root_url`, category URL, `>` separators) and that a
  `<script>` in a title is escaped; `test/controllers/posts_controller_test.rb`
  pins `h2` = featured title, `h3` = published title, draft absent, 404 for
  a draft slug, `og:title` content, a `<script type="application/ld+json">`,
  search by `q`, `<mark>` for a body hit. The port's tests cover all of
  these and more.

**Interpretations this plan commits to (flag for the reviewer):**

1. **The featured hero renders during a search too, as in Rails.** The
   issue's criterion says `?q=` "hides the featured hero"; the Rails
   controller computes `@featured_posts` unconditionally and the view's
   only guard is `@featured_posts.any?` (`index.html.erb:12`). House rule:
   port the actual behaviour. The hero is excluded from the listing in
   both modes (also Rails). If the reviewer wants the issue's behaviour
   instead, it is one `query == nil ?` in the controller and one test
   expectation — say so in the review, not silently.
2. **`index` returns `any AsyncResponseEncodable`.** Rails' `render
   partial: …, layout: false` for a Turbo-Frame request is a second
   template from the same action. ADR 0006 writes actions as `some
   AsyncResponseEncodable`; two `Rendered<…>` types cannot share one
   `some`. The DSL's parameter type is already the existential, and this
   is still "one kind of thing" (two renders, never render-vs-redirect,
   which the skill reserves for M2). No gap is filed: nothing in the
   framework is missing, the ADR's spelling is a convention and the port
   documents the deviation at the action. Not the alternative of an
   app-side `enum: Template` switching between the two pages — more type
   for no safety.
3. **Search snippets are app code over `bodyPlain`** (ADR 0016 §4). The
   contract: tokens are the query split on whitespace with `"` removed
   (what `Query.searchString` sends, so a card is marked for what Mongo
   matched); matching is case-insensitive substring per word (Mongo's
   quoted-phrase behaviour per ADR 0016 §3); the excerpt is a window of at
   most 32 words starting up to 8 words before the first matching word,
   with `...` prepended when it does not start at word 0 and appended
   when it does not end at the last word (SQLite `snippet(…, '...', 32)`);
   every word in the window containing a token is wrapped whole in
   `<mark>…</mark>` (FTS5 marks the token and leaves trailing punctuation
   outside — the one visible difference, noted in the helper's doc); a
   post with no body hit (matched on title/subtitle) gets the first 32
   words + `...` with no mark, as SQLite returns for column 2. Everything
   outside the two tags goes through `HTMLBuffer.escape` (public,
   `Sources/CumulusView/HTMLBuffer.swift:156`) before `SafeHTML(trusted:)`
   — this is the `<mark>`-only contract `PostPageCard.snippet` documents.
4. **Related posts are ranked in Swift** (ADR 0013 §9): one `containsAny`
   query for tag candidates, stable-sorted by shared-tag count descending
   then `publishedAt` descending, then the two backfill queries exactly as
   `discoverable.rb` chains them. Four round trips at most.
5. **The `tags` route gets a placeholder now.** `show.html.erb:55` links
   `tag_path`; #125 owns `TagsController`. Same pattern #123 used for this
   issue: `static let tags = Resources(param: "slug", show: TagsController.show)`
   listed after `categories` (Rails order), a one-line `throw
   Abort(.notFound) // TODO(#125)`, and `/tags/x` added to
   `placeholderRoutesAre404`. Comment on #125 (step 15).
6. **The paid-only paywall has no CTA** (`PaymentService.configured?` is
   never true in M1) and the members-only CTA links `Routes.root.path()`
   as Rails' `root_path` does. Static, no session.
7. **Absolute URLs are `Current.baseURL.value + Routes.x.path(…).description`**
   (#123's decision; `Organization` already does this). Image URLs for
   OG/JSON-LD are `baseURL + featuredImagePath` (originals only, PRD §6).
8. **Tests run on a dedicated database** `prose_swift_posts_test` that the
   posts suite alone writes and drops per test (the importer's pattern),
   because `/` lists *every* live post and `prose_swift_test` accumulates
   documents from every suite (no delete API in M1). That needs
   `configure` split into connect + services (Files to Touch) so the
   suite can boot the real middleware/routes against another URL; the
   `.testing` boot path of `withApp(configure:)` is unchanged.

**No framework gap found by reading.** The compiler facts this plan relies
on were probed for #123 (`port-view-facts`): lowercase custom elements
are plain HTML, mixed quoted attributes work, `{ }` in `<script>` is
refused, nested braces in expressions are legal. Two open gaps are
*avoided*, not hit: #166 (no page prop names `ObjectID`/`Date`) and #165
(no `{ }` inside `<style>`; the show page has no inline style). Step 1
still budgets for a gap the first build may reveal — file it before any
workaround, per prose-swift's one rule.

## Milestone

**M1 — Public Prose, read-only** (PRD §5: "ODM reads (models, scopes,
finds …), routing/controllers, layouts/components for public pages …
*Accept: prose-swift serves the real blog content read-only*"). The
pulling need is `prose-rails/app/controllers/posts_controller.rb` with
`app/views/posts/{index,show}.html.erb` — the two pages that are the blog.
Ledger: `docs/issues/m1/README.md` line 113, `- [ ] #124 —
port-posts-index-and-show`; **ticked on this branch** (the #123
convention: the one cumulus commit carries the plan and the tick, since
nothing under `Sources/` changes). The cumulus PR must not merge before the
prose-swift PR does.

## ADR Coverage

**No new framework API surface; every app-developer-facing API this port
writes against is covered by an accepted record:**

- ADR 0013 (ODM) — `Post.live` / `byPublicationDate` scopes, `where` with
  `==`/`!=`/`<`/`>`, `.in`/`.notIn`/`.containsAny`, `sort`/`skip`/`limit`,
  `all`/`first`/`find`/`exists`/`count`, `byID()`, `ModelNotFound` → 404,
  `req.db`, §9's "rank related posts in Swift", §11 `insert(on:)` in tests.
- ADR 0016 (text search) — `Query.text(_:)` as a date-ordered filter; §4
  explicitly assigns snippets to app code ("draft 24" = this issue) and
  drops `sortByTextScore`.
- ADR 0010 (routes) — `Resources(param: "slug", index:, show:)`, `Root`,
  typed `slug:` parameter, path helpers and `.query(_:)`, `Group(before:)`
  + `RequestLocal` (`Current`). §7's "absolute URLs wait on #118" was
  resolved app-side in #123 (`Current.baseURL`).
- ADR 0006 — `Controller`, `render(_:status:)`. The `any
  AsyncResponseEncodable` return on `index` (interpretation 2) is a
  spelling the DSL already accepts, not new API.
- ADR 0009 + 0014 — `@fill(head) { … }` into `Layouts.Public`'s `head:
  Slot?`; this is the first page in the port to fill it.
- ADR 0002 / 0005 / 0008 — template syntax; `{ }` refused in `<script>`
  (hence `JSONLD` structs); `SafeHTML` renders raw by type (snippets,
  `bodyHTML`).
- ADR 0007 — `posts/index.html` → `PostsIndex`, `posts/show.html` →
  `PostsShow`, `components/table_of_contents.html` → `TableOfContents`, etc.
- ADR 0011 — `context.assetPath` is only used by the layout; `/uploads/…`
  paths are `FileMiddleware`'s (ADR 0011 decision 3, `no-cache`).
- ADR 0012 — not touched (HTML only).

**Nothing here needs `/design-api`.** The two open `needs-adr` gaps that
touch the port (#165, #166) are avoided by construction, as #123 did; they
stay on the M1 follow-ups list.

## Files to Touch

All paths under `/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift`
unless marked **cumulus**. Prop orders below are the `@template` header
orders (component attributes must follow them, cumulus-conventions).

Controller, routes, placeholders:

- `app/controllers/PostsController.swift` — replace both placeholders.
  `static let perPage = 10`. `index(_:) -> any AsyncResponseEncodable`:
  `let db = req.db`; `query` = `req.query[String.self, at: "q"]` trimmed,
  `nil` when empty; `page` = `max(req.query[Int.self, at: "page"] ?? 1, 1)`
  (a non-integer `page` decodes as `nil` → 1, Rails' `to_i` → 0 → 1);
  `featured` = `Post.byPublicationDate.where(\.featured == true).first(on:)`
  (always); `var listing = Post.byPublicationDate.where(.notIn(\.id,
  featured.map { [$0.id] } ?? []))`; `if let query { listing =
  listing.text(query) }`; `posts` = `listing.skip(offset).limit(perPage)
  .all`; `nextPage` = `listing.skip(offset + perPage).exists ? page + 1 :
  nil`; authors = `Identity.where(.in(\.id, posts.map(\.authorID) +
  featured author))…byID()`; categories likewise over `compactMap(
  \.categoryID)`; `snippets` = `query.map { SearchSnippets.snippets(for:
  posts, query: $0) } ?? [:]`; `cards` = `PostPageCard.cards(...)`; when
  `req.headers.first(name: "Turbo-Frame")?.hasPrefix("posts_page_") ==
  true` → `render(PostPage(page:cards:nextPage:query:))`, else
  `render(PostsIndex(…))`. `show(_:slug:) -> some AsyncResponseEncodable`:
  `let post = try await Post.live.find(\.slug, slug, on: db)`, then
  `async let` author (`Identity.find(\.id, post.authorID, on:)`),
  category (`post.category.first`), tags (`post.tags.all`), related
  (`Post.related(to: post, limit: 3, on:)`), previous/next
  (`Post.neighbours(of:on:)` or two statics in `Post+Discoverable`);
  `render(PostsShow(post:author:category:tags:related:previous:next:
  canView: post.visibility == .public))`. `///` docs name the Rails
  actions and the divergences (no view tracking, `can_view_post?` with no
  session, hero during search as Rails).
- `app/controllers/TagsController.swift` — new placeholder, `show(_:slug:)`
  `throw Abort(.notFound) // TODO(#125)` (interpretation 5).
- `app/controllers/PagesController.swift` — delete `home`; keep `show`
  placeholder (#125).
- `app/config/routes.swift` — `static let root = Root(PostsController.index)`;
  add `static let tags = Resources(param: "slug", show: TagsController.show)`
  after `categories` in both lists; update the `root` doc comment.
- `app/config/configure.swift` — split: `configure(_:)` = `try await
  app.cumulus.database.connect()` + `try configureServices(app)`;
  `configureServices(_:)` holds models, `ImportCommand`, assets,
  `FileMiddleware`, routes, unchanged. Enables interpretation 8.

Model helpers (view/query concerns, app code):

- `app/models/Post+Discoverable.swift` — new: `extension Post { static func
  related(to:limit:on:) async throws -> [Post]` (interpretation 4, each
  stage cites its `discoverable.rb` line), `static func previous(to:on:)`
  / `next(after:on:)` (`Post.live.where(\.publishedAt < p).sort(\.publishedAt,
  .descending).first` / `> … .ascending`), returning `nil` when the post
  has no `publishedAt`. `.notIn(\.id, …)` for every exclusion; the
  category backfill guards `categoryID` non-nil before `\.categoryID ==
  id`.
- `app/models/Post+View.swift` — new: `var teaser: String` (Rails
  `truncate(300)`: `count > 300 ? prefix(297) + "..." : self`), `var
  showsTableOfContents: Bool` (`showTOC && tableOfContents.count >= 3`,
  cites `TocExtractor::MIN_HEADINGS`), and `seoDescription`'s fallback
  gains Rails' `truncate(155)` omission (`prefix(152) + "..."` when longer).
  Move `seoDescription` here from `Post.swift` or edit in place — either;
  one home.
- `app/helpers/SearchSnippets.swift` — new: `enum SearchSnippets { static
  func snippets(for posts: [Post], query: String) -> [ObjectID: SafeHTML];
  static func snippet(of bodyPlain: String, tokens: [String]) -> SafeHTML? }`
  per interpretation 3, with the `<mark>`-only contract in `///` and the
  FTS5 divergence named. Uses `HTMLBuffer.escape`.
- `app/helpers/Schema.swift` — add `WebSite(site:baseURL:)`,
  `Article(post:author:tags:baseURL:)` (nested `Person`), `BreadcrumbList
  (post:category:baseURL:)` (`ListItem` with optional `item`), with
  `CodingKeys` for the `@` keys and `encodeIfPresent` for the optional
  members so absent keys are absent, as Rails' hash building omits them.
  Values: `wordCount = readingTimeMinutes * 238`; `keywords` = names joined
  by `", "`; `datePublished`/`dateModified` via `Date.iso8601`.
- `app/helpers/PostPageCard.swift` — unchanged (its `cards(…)` is what
  `index` calls). Mentioned so the implementer does not add a second one.

HTML pages and components:

- `app/views/posts/index.html` — new. `@template(featured: Post?,
  featuredAuthor: Identity?, page: Int, cards: [PostPageCard], nextPage:
  Int?, query: String?)`, `@layout(Layouts.Public(title: nil))`,
  `@fill(head) { <IndexMetaTags site={ Current.site.value } baseURL={
  Current.baseURL.value } /> <JSONLD data={ WebSite(site: Current.site
  .value, baseURL: Current.baseURL.value) } /> }`; body = hero (`@if let
  featured, let featuredAuthor { <FeaturedPost post={ featured } author={
  featuredAuthor } /> }`), the search form (static markup above, `value={
  query }` renders nothing for `nil`), then `@if !cards.isEmpty { <div
  class="post-listing" data-controller="infinite-scroll"><PostPage page={
  page } cards={ cards } nextPage={ nextPage } query={ query } /></div> }
  @else if let query { empty-state "No posts found for "{ query }"." }
  @else if featured == nil { empty-state "No posts yet. Check back soon." }`.
  Subscribe CTA omitted with a one-line comment naming M3.
- `app/views/posts/show.html` — new. `@template(post: Post, author:
  Identity, category: Category?, tags: [Tag], related: [Post], previous:
  Post?, next: Post?, canView: Bool)`, `@layout(Layouts.Public(title:
  post.title))`, `@fill(head) { <PostMetaTags post={ post } author={
  author } tags={ tags } baseURL={ Current.baseURL.value } siteName={
  Current.site.value.name } /> <JSONLD data={ Article(post: post, author:
  author, tags: tags, baseURL: Current.baseURL.value) } /> <JSONLD data={
  BreadcrumbList(post: post, category: category, baseURL: Current.baseURL
  .value) } /> }`; body per the Rails reading above: `<Breadcrumbs
  category={ category } title={ post.title } />`, header, featured image
  (`@if let path = post.featuredImagePath { … <img src={ path } class=
  "post-detail__featured-image-img" alt={ post.title } loading="lazy"
  decoding="async"> }`), `@if canView { @if post.showsTableOfContents {
  <div data-controller="toc"><TableOfContents entries={ post
  .tableOfContents } /> <div class="post-detail__content …" data-controller
  ="x-post-widget code-highlight">{ post.bodyHTML }</div></div> } @else {
  the same content div } … tags footer … <LoveCount post={ post } /> …
  <PostNavigation previous={ previous } next={ next } /> <RelatedPosts
  posts={ related } /> } @else { <div class="post-detail__content prose
  prose-lg dark:prose-invert"><p>{ post.teaser }</p></div> <Paywall
  visibility={ post.visibility } siteName={ Current.site.value.name } /> }`.
  Comments section omitted with a comment naming M4.
- `app/views/components/featured_post.html` — new: `@template(post: Post,
  author: Identity)`, the `post-card--featured` article (h2, subtitle, By
  + author link / span with the same `present?` rule `PostCard` uses,
  time, min read, `<div class="post-card__excerpt">{ post.teaser }</div>`
  when `bodyPlain` is non-blank).
- `app/views/components/index_meta_tags.html` — new: `@template(site:
  SiteSetting, baseURL: String)`; description (when non-blank, first 160
  chars with Rails' `truncate` omission), the OG block, Twitter block,
  canonical — each `@if` mirrors the Ruby `if … present?`.
- `app/views/components/post_meta_tags.html` — new: `@template(post: Post,
  author: Identity, tags: [Tag], baseURL: String, siteName: String)`;
  `meta_tags_for_post`'s sequence, one `<meta>` per line in the Ruby's
  order, `@for tag in tags { <meta property="article:tag" content={ tag.name
  }> }`.
- `app/views/components/table_of_contents.html` — new: `@template(entries:
  [Post.TOCEntry])`; `<li class={ entry.level > 2 ? "toc__item toc__item
  --level-\(entry.level)" : "toc__item" }><a href="#{ entry.anchor }" …>`.
- `app/views/components/post_navigation.html` — new: `@template(previous:
  Post?, next: Post?)`; `@if previous != nil || next != nil { … }`.
- `app/views/components/related_posts.html` — new: `@template(posts:
  [Post])`; `@if !posts.isEmpty { … }`.
- `app/views/components/paywall.html` — new: `@template(visibility:
  Post.Visibility, siteName: String)`; `@if visibility == .membersOnly {
  … } @else { paid copy, no CTA }`.
- `app/views/components/love_count.html` — new: `@template(post: Post)`;
  the anonymous branch of `loves/_button.html.erb` verbatim (`id="love_
  button_{ post.id.hexString }"`, the SVG, `{ post.lovesCount }`).
- `app/views/pages/home.html` — delete (and `PagesHome` with it; the
  `pages/` directory stays for #125's `pages/show.html`).

Tests (`Tests/AppTests/`):

- `Support/Fixtures.swift` — widen `post(...)` with `visibility:`,
  `featured:`, `showTOC:`, `bodyHTML:`, `featuredImagePath:`,
  `lovesCount:`, `updatedAt:`; add `tag(name:slug:)`.
- `Support/PostsTestDatabase.swift` — new: `enum PostsTestDatabase { static
  let name = "prose_swift_posts_test"; static func withApp(_ body:
  (Application, Database) async throws -> T) }` = `SiteTestDatabase.withApp
  (database: name, dropping: ProseImporter.models)` + `try
  configureServices(app)` + the in-process `App db prepare`
  (`ProseImporter.swift:52–55`'s three lines, lifted into a small shared
  `DatabasePrepare.run(on: app)` helper in `app/importer/` or copied — the
  text index must exist or `$text` is Mongo error 27) + seeding one
  `SiteSetting`.
- `PostsControllerTests.swift` — new, `@Suite("Posts pages against
  MongoDB", .serialized, .enabled(…TestDatabase.isReachable()))`.
- `PostsViewTests.swift` — new, no Mongo: `PostsIndex`, `PostsShow` and
  the eight new components rendered inside `RequestScope.run` the way
  `LayoutTests.render` does.
- `SchemaTests.swift` — new, no Mongo: `Article`, `BreadcrumbList`,
  `WebSite` through `JSONLD`, and `SearchSnippets`.
- `AppTests.swift` — `getRootRendersThePublicLayout` asserts the index
  page's markers instead of `<h1>Hello from Cumulus</h1>`;
  `placeholderRoutesAre404` drops `/posts`, `/posts/x`, adds `/tags/x`.

Documentation:

- `README.md` (prose-swift) — one paragraph under the routes/pages section
  listing `/`, `/posts`, `/posts/:slug`, the Turbo-Frame pagination and
  the search semantics (tokens AND, newest-first, snippets app-side).

cumulus (this repo):

- `docs/issues/m1/README.md` — line 113 ticked (done on this branch).
- `docs/plans/issue-124.md` — this file.

## Order of Operations

Phase A is preconditions; B–F are in prose-swift on branch
`issue-124-posts-index-and-show`; G closes out in cumulus.

0. **Preconditions.** Main cumulus checkout on `master` at or after
   `2a34d7f` (`git -C ../cumulus log -1`). In prose-swift: `git fetch
   origin && git checkout master && git pull` (local `origin/master` is
   stale at `1524f6f`; GitHub master has PR #4 = `fe19ab8`). `swift build`
   green before any change. MongoDB running locally (8.0.x).
1. **Gap budget.** If the first build of any step below trips a compiler
   refusal or a missing framework API not listed in Understanding, stop,
   file it in cumulus (`kind:gap`, the right `area:`, `needs-adr` when it
   is new app-developer API) with the probe transcript, add its box under
   "Follow-ups filed during M1", and only then continue with the smallest
   app-side form, commented with the issue number (the #166 precedent).
2. **`configure` split + routes + placeholders** (`configure.swift`,
   `routes.swift`, `TagsController`, delete `PagesController.home` and
   `pages/home.html`). `PostsController` still placeholders. `swift build`.
   `swift run App routes` (needs Mongo) — paste the table into the PR body;
   `root` now shows `PostsController`, `tags` sits after `categories`.
3. **Model helpers + snippets** (`Post+View.swift`, `Post+Discoverable.swift`,
   `SearchSnippets.swift`) with `SchemaTests`' pure cases for `teaser`,
   `seoDescription`, `showsTableOfContents`, and the snippet table (step
   10). `swift build`.
4. **Schema structs** (`WebSite`, `Article`, `BreadcrumbList`) with their
   `JSONLD` pins (step 10). Note in the PR body, as #123 did, that keys
   are sorted while Rails prints insertion order.
5. **Head components** `index_meta_tags.html`, `post_meta_tags.html`; pin
   them in `PostsViewTests` against strings transcribed from the Ruby
   (each `<meta>` on its own line, attribute order `name`/`property` then
   `content`). Optional evidence for the PR body: run the helper in a
   scratch rsync of prose-rails (`prose-rails-render-facts`: `bundle check`
   passes there) with `bin/rails runner` against the `published_post`
   fixture and paste the output beside the port's for the same values.
6. **Show-page components** `table_of_contents`, `post_navigation`,
   `related_posts`, `paywall`, `love_count`, then `posts/show.html`.
   `swift build`. Replace `PostsController.show`.
7. **Index components** `featured_post`, then `posts/index.html`.
   Replace `PostsController.index`. `swift build`.
8. **`PostsTestDatabase`** helper; confirm `App db prepare` ran by reading
   the text index back (`db.mongo` is not available to tests — instead
   run one `Post.byPublicationDate.text("x").all(on:)` in the helper's
   first use; a missing index surfaces as a thrown server error).
9. **`PostsControllerTests`** (step 10's matrix). Run `swift test --filter
   PostsControllerTests` ten times in a loop (the suite is `.serialized`
   and sole writer of its database, but the loop is the repo's standard
   proof) and once with Mongo stopped (`skipped`, not failed).
10. **View, schema and snippet tests**, then `bin/check` in prose-swift.
11. **Manual render check** (PR-body evidence, not a test): import the
    sample export into development (`App import Tests/AppTests/Fixtures/
    prose-export --replace`), `cumulus dev`, then `curl -s localhost:8080/
    | head -80` and `curl -s localhost:8080/posts/hello-swift | head -120`;
    paste the `<head>` fills, the hero, the TOC and the related section.
    Scroll the index in a browser with ≥ 11 live posts if any are at hand
    to see `infinite_scroll` advance a frame — report "not exercised" if
    not; the markup contract is pinned.
12. **Update `AppTests.swift`** (root assertions, placeholder list) and
    `README.md`.
13. **Commit in prose-swift** (imperative subject; body names M1 and the
    cumulus SHA built against), push, open the PR with the `bin/check`
    result, the stale-spelling table from Understanding, interpretation 1
    (hero during search), the `any AsyncResponseEncodable` note, the
    sorted JSON-LD keys, the snippet divergence, and the `routes` table.
14. **Comment on #125**: the `tags` route and `TagsController.show`
    placeholder exist (`// TODO(#125)`); `/tags/x` is in
    `placeholderRoutesAre404`; `PostsController.show` already resolves the
    category/tag links through `Routes.categories`/`Routes.tags`.
15. **Cumulus PR** on this branch: the plan + the ledger tick (already
    here); PR body links the prose-swift PR and its gate result; `bin/check`
    runs here too (docs-only). Do not merge before the prose-swift PR.

## Test Strategy

Swift Testing in prose-swift `Tests/AppTests` (its `bin/check` runs them).
Mongo-free pins render inside `RequestScope.run { Current.site.value = …;
Current.navigation.value = …; Current.baseURL.value = "https://example.test";
return X.renderedHTML() }` exactly as `LayoutTests.render` does. Mongo tests
gate with `.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }` and write only with `insert(on:)` (ADR 0013
§11). All fixture dates are whole seconds (BSON is ms-precision; the
`iso8601` pins print seconds).

**`@Suite("Posts pages against MongoDB", .serialized)` —
`PostsControllerTests.swift`, database `prose_swift_posts_test`, dropped
and prepared per test by `PostsTestDatabase.withApp`, one `SiteSetting`
seeded (name read back for the pins). Each test boots the real
`configureServices` and uses `app.testing().test(…)`:**

- `indexRendersTheHeroTenCardsAndTheNextFrame` — seed one author with a
  handle, one category, one featured live post (newest) and twelve
  non-featured live posts at one-minute steps. `GET /`: 200, `text/html;
  charset=utf-8`, `<title>Prose</title>` (bare site name — `page_title`
  with no argument), the `<head>` fill present (`<link rel="canonical"
  href="http://<host>/">`, `"@type":"WebSite"`), exactly one
  `post-card--featured` with the featured title in an `<h2>`, exactly ten
  `<article class="post-card">` in newest-first order (the featured post
  not among them), `<turbo-frame id="posts_page_1" target="_top">`, a
  nested `posts_page_2` frame whose hidden link is `href="/posts?page=2"`
  with `data-turbo-frame="posts_page_2"`, and the search form (`action=
  "/posts"`, `name="q"`, no `value` attribute).
- `pageTwoAsATurboFrameIsTheFrameOnly` — same seed; `GET /?page=2` with
  header `Turbo-Frame: posts_page_2`: 200, body starts with
  `<turbo-frame id="posts_page_2"`, contains the two remaining cards and
  **no** nested frame (no more pages), and contains no `<html`, no
  `<head`, no `masthead`. Without the header: full document with
  `posts_page_2` inside `layout__main`.
- `pageBeyondTheEndRendersNoListingAndNoEmptyState` — `GET /?page=99`:
  200, no `posts_page_` frame, no `empty-state` (Rails: `@posts.any?`
  false, no query, featured exists → nothing), hero still present.
- `pageParamIsClampedAndNonNumericIsPageOne` — `?page=0`, `?page=-3`,
  `?page=abc` each render `posts_page_1`.
- `searchRunsTheTextQueryMarksTheFirstHitAndKeepsTheHero` — seed a
  featured post and three posts whose `bodyPlain` carries a per-run token
  (`zq<8 hex>`) in two of them (one in the title only); `GET /?q=<token>`:
  the hero is still present (interpretation 1), the two body-hit cards
  carry `<p class="post-card__excerpt">…<mark>…</mark>…</p>` with the
  token inside the mark, the title-only hit's excerpt has no `<mark>`,
  non-matching posts are absent, cards are newest-first (not relevance),
  the input has `value="<token>"`, the next-link (if any) carries
  `&amp;q=<token>`. A two-word query (`"<token> <other>"`) returns only
  the post holding both (ADR 0016 §3).
- `searchMissRendersTheNoResultsState` — `?q=zz<nonsense>`: `<div
  class="empty-state"><p class="empty-state__text">No posts found for
  &quot;zz…&quot;.</p></div>` (`HTMLBuffer.escape` turns `"` into
  `&quot;`, as ERB does), no `posts_page_` frame, hero present. A blank
  `?q=%20%20` behaves as no query (`presence`).
- `emptySiteRendersNoPostsYet` — nothing seeded but the settings:
  `No posts yet. Check back soon.`, no hero, no frame.
- `showRendersEveryPartOfThePage` — seed two authors (one with handle
  `ada`, one without), one category, three tags, five live posts (A: the
  subject, tags t1+t2, category C, `showTOC: true`, three `TOCEntry`s whose
  anchors appear as `id="…"` in `bodyHTML`, `featuredImagePath:
  "/uploads/featured.png"`, `lovesCount: 7`, `metaDescription: nil`,
  `subtitle: "Sub"`; B: tags t1+t2 → shares 2; C: tag t1 → shares 1,
  older than B? no — make C *newer* than B so the test proves count beats
  recency; D: no shared tags, same category; E: no shared tags, no
  category) plus one draft with both tags (must be excluded) and one
  future-dated scheduled post newer than A (excluded from `next`). `GET
  /posts/<A.slug>`: 200; `<title>A — Prose</title>`; `<h1 class="post-
  detail__title">`, subtitle, `<strong><a href="/authors/ada" class="text-
  link font-bold">`, `<time datetime="…Z">January 5, 2024</time>` for the
  fixed date, `N min read`, `<a href="/categories/<slug>" class="text-link
  --category">`, `<img src="/uploads/featured.png" class="post-detail__
  featured-image-img" alt="A" loading="lazy" decoding="async">`, the body
  inside `data-controller="x-post-widget code-highlight"`, `<div data-
  controller="toc">` with three `toc__link` hrefs equal to `#` + each
  anchor **and** `id="<anchor>"` present in the body for each, the third
  `<li class="toc__item toc__item--level-3">`, three `post-detail__tag`
  links in `post.tags`' order (`Tag.where(.in(…))` has no sort — Rails'
  `has_many :through` is insertion order; pin the set, not the order, or
  sort by name in the accessor and say so), `love-btn__count">7<`, the
  related section with exactly B, C, D in that order (shared count, then
  category backfill; E and the draft absent), previous = the newest live
  post older than A, next = the oldest live post newer than A (not the
  scheduled one), `<head>` fill: every `meta_tags_for_post` line for A
  (`description` = `Sub`, `og:url` = `http://<host>/posts/<slug>`,
  `og:image` = `http://<host>/uploads/featured.png`, `article:author` =
  `http://<host>/authors/ada`, three `article:tag`, `twitter:card` =
  `summary_large_image`, canonical), `"@type":"Article"` with
  `"wordCount":<N*238>`, `"keywords":"t1, t2, t3"`, `"dateModified"`, and
  `"@type":"BreadcrumbList"` with `"position":3`.
- `showWithoutHandleCategoryImageOrTagsOmitsTheirMarkup` — second author
  (no handle), no category, no image, no tags, `metaDescription` set:
  `article:author` content is the author's *name*, no `og:image`/
  `twitter:image`, `twitter:card` = `summary`, no `article:tag`, no
  `post-detail__tags` footer, breadcrumb list has two items, no
  `related-posts__image`, `description` = `metaDescription`.
- `showTOCBelowThreeHeadingsRendersNoTOC` — `showTOC: true` with two
  entries → no `<nav class="toc"`, no `data-controller="toc"`; `showTOC:
  false` with three → likewise.
- `membersOnlyRendersTheTeaserAndPaywallNeverTheBody` — a live
  `.membersOnly` post whose `bodyHTML` holds a sentinel string and whose
  `bodyPlain` is 350 characters: 200, the teaser is the first 297
  characters + `...`, `paywall__heading">This post is for members only`,
  the description names the site, `<a href="/" class="paywall__cta">
  Subscribe to read</a>`, and the sentinel, the TOC, the tags footer,
  `post-nav`, `related-posts` and `love-btn` are all **absent**.
  `.paidOnly` → `This post is for paid members`, no `paywall__cta`.
- `draftFutureAndUnknownSlugsAre404` — a draft, a scheduled post dated
  tomorrow, and `/posts/no-such-slug`: 404 with `"error":true` in the
  body (Vapor's stock error middleware; the #112 plan's "same page").
- `neitherActionWritesToTheDatabase` — after the seeds, record
  `count(on:)` for all six models and re-read post A; `GET /`, `GET
  /?q=<token>`, `GET /?page=2` (frame), `GET /posts/<A.slug>`; counts
  unchanged and `Post.find(\.id, A.id) == A` (catches an `updatedAt` or
  `lovesCount` write). Honest limitation, stated in the test's doc
  comment: this proves no insert and no change to the rendered document;
  it cannot see an update to an unrelated document — the suite is the
  database's only writer, so none can exist.
- Previous/next edge cases: oldest post has no previous (no `post-nav__
  side--right`'s twin link), newest has no next; when both are nil the
  whole `<nav class="post-nav"` is absent.

**`@Suite("Posts views")` — `PostsViewTests.swift`, no Mongo:**

- `PostsShow` whole-document pin for fixture A (as `LayoutTests` pins the
  layout) — this is the "pinned HTML for a fixture post" the criterion
  asks for; derive it line by line from the ERB before pinning.
- `PostsIndex` with and without hero, with cards, with the two empty
  states; `?q` round-trips into the input `value`.
- `FeaturedPost` (handle / no handle / blank bodyPlain → no excerpt).
- `TableOfContents` level classes; `PostNavigation` four combinations;
  `RelatedPosts` empty / with and without image; `Paywall` both
  visibilities (`.public` never reaches it — a precondition comment);
  `LoveCount`; `IndexMetaTags` with blank description and no OG image →
  only `og:title`, `og:type`, `og:url`, `og:site_name`, `twitter:card`
  `summary`, `twitter:title`, canonical; `PostMetaTags` full and minimal.
- `escapesTitlesEverywhere` — a title `A<b> & "c"` is escaped in `<h1>`,
  the breadcrumb span, `<title>`, every `content=`, and `<`-escaped
  inside both JSON-LD blocks (the Rails helper test's XSS case).

**`@Suite("Schema and snippets")` — `SchemaTests.swift`, no Mongo:**

- `Article` for A → exact JSON (sorted keys): `{"@context":"https://
  schema.org","@type":"Article","author":{"@type":"Person","name":"Ada",
  "url":"https://example.test/authors/ada"},"dateModified":"…","datePublished"
  :"…","description":"Sub","headline":"A","image":"https://example.test/
  uploads/featured.png","keywords":"t1, t2, t3","wordCount":714}`; minimal
  post → no `description`/`image`/`keywords`/`author.url` keys.
  `BreadcrumbList` with and without category (`"position":2` is the post
  when no category; the last item has no `item`). `WebSite` with and
  without description.
- `SearchSnippets`: body hit mid-text → `...` both sides, ≤ 32 words,
  the hit word in `<mark>`, a second occurrence inside the window also
  marked; hit at word 0 → no leading `...`; hit within the last 32 words
  → no trailing `...`; body shorter than 32 words → neither; no body hit
  → first 32 words + `...` and no `<mark>`; `<b>` and `&` in the body
  arrive escaped (`&lt;b&gt;`, `&amp;`) — the `<mark>`-only contract; a
  quoted query token `"swift"` matches `swift`; case-insensitive
  (`Swift` marks `swift`); two tokens mark both.
- `Post.teaser` at 300, 301 and 10 characters; `seoDescription` at 155/156.

**Existing tests that change, and why that is not a regression:**

- `AppTests.getRootRendersThePublicLayout` loses `<h1>Hello from
  Cumulus</h1>` with the stand-in home page (#123 said "#124 re-points
  `Root` and deletes the home page"); it now asserts the layout markers
  plus `class="search-bar"` and `<title>` = the seeded site name. It stays
  on `prose_swift_test` and does not assert on cards (that database
  accumulates posts from `ScopeTests`).
- `AppTests.placeholderRoutesAre404`: `/posts`, `/posts/x` removed (they
  are real now — `/posts/x` is 404 by `ModelNotFound`, covered above),
  `/tags/x` added (interpretation 5).
- `ScopeTests`, `LayoutTests`, `ComponentTests`, `ThemeHelperTests`,
  `Import*Tests` untouched. `ComponentTests` keeps its `PostPage` pins —
  the component is unchanged.
- **No cumulus tests change.** No golden, no fixture, no framework source.

**Not tested here:** browser behaviour of `infinite_scroll`, `toc`,
`code_highlight`, `x_post_widget` (markup contracts pinned; step 11 is the
manual run); the release Tailwind build (#127's gate); Linux (no
platform-sensitive code; the port's CI is disabled by policy).

## Non-Goals

- **No framework source changes** and no new `import MongoKitten` (the
  importer's file stays the one escape hatch). No `Rendered` erasure, no
  `render(partial:)` API, no `req.turboFrame` helper — a header read is
  Vapor's surface.
- **Do not hide the hero during search** unless the reviewer overrules
  interpretation 1; do not add relevance ordering (`sortByTextScore` is
  gone, ADR 0016 §4); do not add prefix matching on the last token.
- **Do not port**: `Trackable#track_post_view` (M5 — a write per GET,
  fenced in the ledger), the loves button's signed-in branches and
  `post_love_path` (M4), the comments section and `comments/form` (M4),
  `subscriptions/form` and the subscribe CTA (M3), the paid-only upgrade
  CTA / `memberships_path` (M5), `cache(post)` (fenced out of M1), image
  variants / `srcset` / `sizes` (M5; originals only), `membership_access
  .rb` beyond `visibility == .public` (M5), `allow_browser` and
  `stale_when_importmap_changes` (Vapor has neither; not pulled),
  `set_locale` (no i18n, PRD §1).
- **Do not write `AuthorsController`, `CategoriesController`,
  `TagsController` or `PagesController.show` bodies** — placeholders only
  (#125); do not add `authors` index, `sitemap`, `robots` routes (#125/#126).
- **Do not touch `PostPage`/`PostCard`/`Breadcrumbs`** beyond consuming
  them; if a pin needs a markup change there, that is a #123 regression to
  raise, not a silent edit.
- **Do not recompute the TOC or heading anchors** from `bodyHTML` (no
  HTML parser in the graph; the importer's values are the M1 contract;
  M2 recomputes on save).
- **Do not add a `Post.search` scope** wrapping `text(_:)` — the ADR's
  shape is `listing.text(q)` chained at the call site.
- **Do not write a Turbo-Frame response for `show`** or a layout-less
  variant of any other page.
- **Do not seed the sample export in the controller suite** — its three
  posts cannot express the matrix (its members-only post is scheduled for
  2030, hence not live). Fixtures via `insert(on:)` on the dedicated
  database are the tool; the sample stays the importer's.
- **Do not make the posts suite share `prose_swift_test`** with
  `ScopeTests`/`AppTests` to avoid the `configure` split — the listing is
  global and the shared database accumulates.
- **Do not touch `Sources/CumulusFixtures` or `Sources/cumulus/AppTemplate`**
  in cumulus; do not regenerate prose-swift; do not edit ADR 0006/0013/0016.
- **No `TODO(M<n>)` on the omitted sections beyond one template comment
  each** — do not scaffold empty `<div id="comments">` or a disabled form.

## Risks

- **`@fill(head)` is first used by a real page here.** #123 pinned the
  slot from a `Slot { … }` built in Swift; this is the first `.html`
  page with two components and a loop-free fill. ADR 0009's goldens
  cover the shape; #141 (an open component inside a nested `@fill`
  blames the enclosing directive) only affects the *diagnostic* when a
  tag is left open — close every tag.
- **`any AsyncResponseEncodable` on `index`** (interpretation 2) is a
  reviewer-visible deviation from ADR 0006's `some`. If rejected, the
  fallback is an app-side `enum PostsIndexResponse: Template { case
  page(PostsIndex), frame(PostPage) }` with a two-case `render` — still
  no framework change.
- **Snippet fidelity.** FTS5's `snippet()` chooses the window with the
  most matches and marks tokens, not words; the port starts near the
  first hit and marks words. Stated as a divergence (ADR 0016 §4 already
  lists snippets as app code); the `<mark>`-only contract is what matters
  for safety.
- **Related ranking ties.** Rails orders `COUNT DESC, published_at DESC`
  and SQL `GROUP BY` ordering is otherwise unspecified; the Swift sort is
  stable and fully specified, so the port is *more* deterministic — the
  test seed avoids equal timestamps.
- **`prose_swift_posts_test` and `db prepare`.** The text index must exist
  before any `?q=` request or Mongo answers error 27 (a 500). The helper
  runs `App db prepare` in-process exactly as the importer does; if the
  `dbCommands` lookup is lifted into a shared helper, keep the importer's
  behaviour byte-identical (its tests pin the report, not the prepare).
  `ImportDatabase.drop` on a missing collection is a no-op on 8.0.26.
- **Shared-database leftovers** still touch `AppTests` on `/`: it now
  renders the real index over whatever `ScopeTests` left in
  `prose_swift_test` (live posts without authors in `identities` are
  *skipped* by `PostPageCard.cards`, so the page renders; a featured
  leftover would show a hero). The root test asserts only layout and
  form markers for that reason.
- **The `tags` accessor order.** `Tag.where(.in(\.id, tagIDs))` returns
  natural order, Rails returns `post_tags` insertion order; `keywords`
  and the tag footer therefore may differ in order from Rails. Decide in
  the PR (sort by name, or by `tagIDs` position in Swift) and pin that.
- **Hero with no author row** (`Identity.find` would 404 the whole index)
  — use `authors[featured.authorID]` from the batched map and render the
  hero only when both exist, as `PostPage` skips a card (importer
  contract: never dangling, so this is defensive only).
- **The main cumulus checkout drifting off `master`** while the port
  builds (the port compiles against it) — same risk #121–#123 named.

## Complexity Assessment

**high** — agrees with the label. Not because any one piece is deep
(every template is a transcription, every query is an ADR 0013 one-liner)
but because of breadth under coupling: two pages, nine components, three
schema structs, a snippet algorithm with a safety contract, a four-query
ranking, a Turbo-Frame branch that forces an action-signature decision, a
test-database isolation move that requires splitting `configure`, a
placeholder route for a sibling issue, and a thirty-case test matrix whose
pins are derived by reading Ruby because prose-rails has no data.

# Issue #125: Port: authors index/show, categories show, tags show, pages catch-all

## Understanding

Port the last five public HTML routes of Prose into the port repository
`/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift`:
`authors_controller.rb#index` / `#show` with `authors/{index,show}.html.erb`,
`categories_controller.rb#show` with `categories/show.html.erb`,
`tags_controller.rb#show` with `tags/show.html.erb`, and
`pages_controller.rb#show` with `pages/show.html.erb` (the `/:slug`
catch-all), plus the `MetaTagsHelper` / `ApplicationHelper` pieces those
views call (`meta_description_tag`, `open_graph_tags`, `twitter_card_tags`,
`canonical_tag`, `json_ld_for_author`, `json_ld_tag` for the category's
`CollectionPage`, `author_link`) and the `Identity::Profileable` methods
(`twitter_url`, `github_url`, `has_social_links?`, `bio_html` →
`strip_tags(...).truncate(n)`).

**Where the work lands.** prose-swift (`origin
https://github.com/nwwatson/prose-swift.git`). Its GitHub `master` is at
`d3127e7` (merge of PR #5, `issue-124-posts-index-and-show`); the local
clone is checked out at `c10cd64` on that feature branch, so step 0 is
`git fetch && git checkout master && git pull`. Per its CLAUDE.md the tree
is never regenerated, framework gaps are filed in cumulus and never worked
around in the port (an app-side *type* that the compiler needs is not a
workaround — #123/#124 established `PostPageCard`, `Today`,
`PostsIndexResponse` with a `cumulus#N` citation), and the port ledger is
`docs/issues/m1/README.md` here. The main cumulus checkout (not this
worktree) is the port's `.package(name: "cumulus", path: "../cumulus")`
dependency and must be on `master` ≥ `f8ec25b` (the #169 / #124 merge)
when the port builds. This worktree is 0/0 against `origin/master`
(`f8ec25b`), verified 2026-11-04.

**Blockers — all three CLOSED and present in the code, verified 2026-11-04:**

| Blocker | Evidence in the checkout | What this plan uses |
|---|---|---|
| #123 public layout | prose-swift PR #4 merged (`9ad38af`); `app/views/layouts/public.html` declares `@template(title: String?, head: Slot?, children: Slot)`; `app/filters/LoadSiteContext.swift`, `app/models/Current.swift`, `app/helpers/{JSONLD,Schema}.swift`, `app/views/components/post_card.html`, `Tests/AppTests/Support/SiteTestDatabase.swift`; placeholders `AuthorsController.show`, `CategoriesController.show`, `PagesController.show` (`// TODO(#125)`); `AppTests.placeholderRoutesAre404` lists `/authors/x`, `/categories/x`, `/tags/x`, `/feed.xml`. | `Layouts.Public(title:)` + `@fill(head)`, `Current.{site,navigation,baseURL}`, `<JSONLD data= />`, `Date.longDate`/`iso8601`, `String.truncated(to:)`/`isBlank` (`app/models/Post+View.swift`). |
| #112 routes DSL | cumulus `Sources/CumulusCore/Routing/Resources.swift:37–38` (`index:`/`show:` labelled method references, `path()` asserts `index != nil`, `path(_:)`), `Get.swift:89` (`constraint:`), `ParamConstraint.swift:31` (`.slug`, hand-matched `/[a-z0-9]+(?:-[a-z0-9]+)*/`), `RoutePath.swift:20` (`.query(_: KeyValuePairs<String, String?>)`). Port `app/config/routes.swift` already declares `authors` (show only), `categories`, `tags`, `page` (`Get(":slug", …, constraint: .slug)`, last). | add `index: AuthorsController.index` to `authors`; everything else is declared. |
| #104 query builder | cumulus `Sources/CumulusData/Query+Terminals.swift:69` (`count(groupedBy:on:) -> [V: Int]`, `$match`/`$group` only — sort/skip/limit ignored), `:26/:35` (`find(_:_:on:)` → `ModelNotFound`, an `AbortError` 404), `:46` `count`, `:55` `exists`; `Query.swift:127/135/143` (`sort(_:_:)`, `skip`, `limit`); `Predicate.swift:94` (`.contains(\.array, element)`), `:159–171` (`==`/`!=` with an optional key path and a non-optional value). | `Post.live.count(groupedBy: \.authorID, on:)`, `Post.byPublicationDate.where(\.authorID == id)`, `.where(\.categoryID == id)`, `.where(.contains(\.tagIDs, id))`, `Page.live.find(\.slug, slug, on:)`, `Identity.authors.find(\.handle, handle, on:)`. |

#124 also landed (prose-swift PR #5): `PostPageCard.cards(posts:authors:categories:snippets:)`,
`PostsTestDatabase.withApp` (drop + in-process `App db prepare` + one
`SiteSetting`), `ProseImporter.counts(on:)` for the no-write pin, the
`tags` route and `TagsController.show` placeholder, and the deletion of
`app/views/pages/` (this issue recreates it with `pages/show.html`).

**Where the issue body is stale against what landed** (plan against the
right column; the PR body lists these):

| Issue body says | Reality | Use |
|---|---|---|
| `Identity.authors.sort(\.name, .ascending)` | Exists as written (`Identity.swift:33`: `isAuthor == true, handle != nil, handle != ""` = Rails `authors.with_handle`); `.ascending` is the default. | `Identity.authors.sort(\.name)` |
| `@template(… categories: [ObjectID: Category] …)` on `authors/show.html` | cumulus#166: a compiled template cannot name `ObjectID`. #123/#124 solved the same shape with `PostPageCard` (post + resolved author + category). | `[PostPageCard]` built by `PostPageCard.cards(posts:, authors: [identity.id: identity], categories:, snippets: [:])`; an `AuthorCard` (identity + live post count) for the index, same citation |
| `<AuthorMetaTags identity={ … } />`, `<AuthorJSONLD identity={ … } />` | #123/#124 settled the form: meta tags are an `.html` component, JSON-LD is `<JSONLD data={ Payload } />` over an `Encodable` struct in `Schema.swift` (`{ }` is refused in `<script>`, ADR 0005). | one shared `PageMetaTags` component (the four Rails helpers take only `title`/`description`/`url` on these five pages) + `Person` / `CollectionPage` payloads |
| "`strip_tags(bio).truncate(200)` uses the importer's `bioPlain`" | The export has no `bio_plain` (`script/rails-export/lib/prose_export.rb:75` emits only `bio_html`; `app/importer/ExportRows.swift:41`; `Identity` has `bioHTML: SafeHTML?` only). Adding one means Rails export + importer + fixtures + model + a re-export. | the port strips tags in app code (interpretation 3 below); the PR body notes the decision as the issue asks |
| "`/feed`, `/up`, `/tailwind.css` are *not* captured" | The port's route table has `feed.xml` (not `/feed`; ADR 0012 §"consumers hit `/feed`" was resolved to `Get("feed.xml", …)` in #123), **no `/up` yet** (`Get("up", HealthController.show)` is #127's, ADR 0019), and assets at `/assets/tailwind.css` (ADR 0011). `/feed` and `/up` are valid slugs, so until a literal route exists they *are* captured and 404 as `ModelNotFound`. | matrix against the real table: `/feed.xml` (literal, not a page lookup), `/assets/tailwind.css` (200, middleware precedes routing), `/About`, `/a--b`, `/-a`, `/about.html`, `/about/x` (404 by constraint/arity), `/up` handed to #127 (step 12) |
| "unknown handle → 404 … 404 path" | No HTML 404 page in M1 (#112 plan): `ModelNotFound` and the DSL's constraint 404 both get Vapor's stock JSON `{"error":true,"reason":…}`. | assert status 404 + `"error":true`, as `PostsControllerTests` does |
| "No write to Mongo … (command counter)" | No command counter (ADR 0016 "Consequences for #108"). | `ProseImporter.counts(on:)` before/after + `Equatable` re-read, as `PostsControllerTests.neitherActionWritesToTheDatabase` |
| `func show(…) -> some AsyncResponseEncodable` | Correct: every #125 action renders exactly one template, so `some` works; none is a `Root`/`Get`-with-`any` case (cumulus#168 is not hit). `PagesController.show` is behind `Get`, which takes `some` only (`Get.swift:88`). | `some` on all five |
| `Post.live.count(groupedBy: \.authorID, on: req.db)` "(04)" | Exists exactly so (ADR 0013 §9 names this use). Under a non-optional `V` a document lacking the field throws; `authorID` is non-optional and required by the importer (#122). | as written |

**What the Rails source actually does** (read, not summarised; line
numbers are prose-rails):

- `authors_controller.rb` — `PER_PAGE = 10`. `index`:
  `Identity.authors.with_handle.includes(…).order(:name)` (SQLite BINARY
  collation = byte order; Mongo's default sort is the same). `show`:
  `Identity.authors.with_handle.find_by!(handle:)` (exact, case-sensitive;
  handles are normalised lowercase on save, so `/authors/Ada` is 404);
  `all_posts = @identity.user.posts.live.by_publication_date`;
  `@page = [params.fetch(:page, 1).to_i, 1].max`; `offset`;
  `@posts = offset/limit(10)`; `@next_page = @page + 1 if
  all_posts.offset(offset + 10).exists?`; `@total_posts = all_posts.count`.
- `authors/index.html.erb` — `content_for(:title, page_title("Authors"))`;
  head: `description = "Meet the authors of #{site_name}"`,
  `meta_description_tag`, `open_graph_tags(title: "Authors — #{site_name}",
  description:, url: authors_url)`, `twitter_card_tags(same)`,
  `canonical_tag(authors_url)`. Body: `<div><h1 class="page-heading">Authors
  </h1><p class="page-subtitle">Meet the people behind #{site_name}.</p></div>`,
  then `<div class="post-listing">` of `<div class="author-card"><div
  class="author-card__inner">`: avatar `image_tag(variant 96×96, class:
  "author-card__avatar", alt: name)` **or** `<div class="author-card__avatar-
  placeholder"><span class="author-card__avatar-initial">NAME.first.upcase
  </span></div>`; `<div class="author-card__info"><h2>link_to name,
  author_path, class: "author-card__name"</h2>`; `if identity.bio.present?`
  → `<p class="author-card__bio">strip_tags(bio_html).truncate(200)</p>`;
  `<div class="author-card__meta"><span>pluralize(live count, "post")</span>`
  (`1 post`, `0 posts`, `2 posts`); `if has_social_links?` →
  `<span>&middot;</span><div class="author-card__social-links">` with
  `link_to "Website"` / `"X"` / `"GitHub"` (`class: "author-card__social-link",
  target: "_blank", rel: "noopener"`), each only when its URL is present.
- `authors/show.html.erb` — `page_title(name)`; head: `description =
  bio.present? ? strip_tags(bio_html).truncate(160) : "Posts by NAME on
  SITE"`, the four helpers with `title: "NAME — SITE"`, `url: author_url`,
  then `json_ld_for_author` (`meta_tags_helper.rb:101–111`: `@context`,
  `@type: Person`, `name`, `url: author_url`, `description` when bio present
  (`strip_tags(bio_html).truncate(160)`), `sameAs: [website_url,
  twitter_url, github_url].compact` when `has_social_links?`). Body: `<div
  class="author-profile"><div class="author-profile__inner">` avatar
  (128×128, `author-profile__avatar`) or placeholder
  (`author-profile__avatar-placeholder` / `__avatar-initial`); `<div
  class="author-profile__info"><h1 class="page-heading">NAME</h1>`; `if
  bio.present?` → `<div class="author-profile__bio prose prose-sm
  dark:prose-invert">sanitize(bio_html)</div>` (the export already
  rendered + the port stores `SafeHTML`; print raw); `<div
  class="author-profile__meta"><span>"1 post published" | "N posts
  published"</span>`; `if has_social_links?` → `<span class="post-meta__
  separator">&middot;</span><div class="author-profile__social-links">`:
  `link_to website_url.sub(%r{\Ahttps?://}, "")`, `"@#{twitter_handle}"`,
  `github_handle` (`class: "author-profile__social-link", target: "_blank",
  rel: "noopener"`). Then `if @posts.any?` → `<h2 class="section-heading">
  Posts by NAME</h2><div class="post-listing">` of `<article class="post-
  card"><h3 class="post-card__title">link_to title, post_path, class:
  "post-card__link"</h3>` + optional `<p class="post-card__subtitle">` +
  `<div class="post-card__meta post-meta"><time datetime=iso8601>%B %-d,
  %Y</time><span class="post-meta__separator">&middot;</span><span>N min
  read</span>` + optional `&middot;` + category link `class:
  "text-link--category"`; **no `<header>` wrapper and no author line**
  (differs from `posts/_post.html.erb`, so `PostCard` is not reused); then
  `if @next_page` → `<div class="load-more">link_to "Load more",
  author_path(handle:, page: @next_page), class: "btn btn--primary"</div>`
  (a plain link — no Turbo frame, no infinite scroll); `else` → `<div
  class="empty-state"><p class="empty-state__text">No published posts yet.
  </p></div>`.
- `categories_controller.rb#show` — `Category.find_by!(slug:)`;
  `@category.posts.live.by_publication_date` (no pagination).
  `categories/show.html.erb` — `page_title(name)`; `cat_description =
  description.presence || "Browse posts in NAME"`; four helpers with
  `title: "NAME — SITE"`, `url: category_url`; `json_ld_tag({"@context",
  "@type": "CollectionPage", name:, description:, url:})`. Body: `<div><h1
  class="page-heading">NAME</h1>` + `<p class="page-subtitle">description
  </p>` when present `</div>`, `<div class="post-listing">` of `<article
  class="post-card"><h3 class="post-card__title">link</h3><div
  class="post-card__meta post-meta"><span>By author_link(user)</span><span
  class="post-meta__separator">&middot;</span><time …></time></div>
  </article>`. **No empty state** — zero posts renders the heading and an
  empty `post-listing` div (the issue's "renders the empty state" means
  exactly that: 200 with no cards and no `empty-state` markup).
- `tags_controller.rb#show` — `Tag.find_by!(slug:)`;
  `@tag.posts.live.by_publication_date`. `tags/show.html.erb` —
  `page_title(name)`; `tag_description = "Posts tagged with NAME"`; four
  helpers with `title: "Tagged: NAME — SITE"`, `url: tag_url`; **no JSON-LD**.
  Body: `<div><h1 class="page-heading">Tagged: NAME</h1></div>` + the same
  card list as categories.
- `pages_controller.rb#show` — `Page.live.find_by!(slug:)` (draft,
  scheduled-future and unknown are all 404). `pages/show.html.erb` —
  `page_title(title)`; head: four helpers with `seo_description` (`page.rb:
  27`: `meta_description.presence || plain.truncate(155)` — ported as
  `Page.seoDescription`, #121), `title: "TITLE — SITE"`, `url: page_url
  (slug)`; **no JSON-LD**. Body: `<article><h1 class="static-page__title">
  TITLE</h1>` + `if content.present?` (`ActionText::RichText` delegates
  `present?` to `to_plain_text`, `rich_text.rb:92`) → `<div class="static-
  page__content prose prose-lg prose-gray dark:prose-invert">content</div>`
  (the stored `bodyHTML` already carries the `<div class="trix-content">`
  wrapper — do not double-wrap).
- `application_helper.rb#author_link(user)` — handle present → `link_to
  name, author_path, class: "text-link"`; else `<span>name</span>`.
- `meta_tags_helper.rb` — `meta_description_tag` is omitted when blank and
  `truncate(160)`s; `open_graph_tags`: `og:title`, `og:type` (`website`),
  `og:url`, `og:site_name`, `og:description` (when present), `og:image`
  (when `default_og_image_url`); `twitter_card_tags`: `twitter:card`
  (`summary_large_image` iff an image else `summary`), `twitter:title`,
  `twitter:description` (when present), `twitter:image` (when image);
  `canonical_tag`. `IndexMetaTags` (#124) already ports this quartet for
  the site-level case; this issue needs it parameterised by title,
  description and URL.
- `routes.rb` — `resources :authors, only: [:index, :show], param: :handle`,
  `resources :categories/:tags, only: [:show], param: :slug`, and the
  catch-all `get ":slug" => "pages#show", constraints: { slug: /[a-z0-9]+
  (?:-[a-z0-9]+)*/ }` last. In the port ADR 0010 §3 makes declaration order
  irrelevant (literal beats parameter, no backtracking); the port keeps
  `page` last for readability.
- `identity/profileable.rb` — `twitter_url` = `"https://x.com/#{handle}"`
  when present; `github_url` = `"https://github.com/#{handle}"`;
  `has_social_links?` = any of website/twitter/github `present?` (blank
  strings count as absent); `bio_html` = `MarkdownRenderer.to_html(bio)`
  (Commonmarker, `unsafe: false`: text is entity-encoded with `&amp;`,
  `&lt;`, `&gt;`, `&quot;`; the export writes `nil` when `bio` is blank,
  so `bio.present?` ≡ `bioHTML != nil`).

**Interpretations this plan commits to (flag in the PR body):**

1. **`strip_tags(bio_html)` is app code**, `Identity.bioExcerpt(_ length:)
   -> String?`: remove every `<…>` run, decode the five entities
   Commonmarker emits (`&amp;`, `&lt;`, `&gt;`, `&quot;`, `&#39;`), then
   `truncated(to:)`. Returns a plain `String` the template escapes on
   output. Deliberate divergence, noted in the PR: Rails' `strip_tags`
   returns the entity-*encoded* text html-safe and truncates that, so a
   bio containing `&` truncates four characters earlier in Rails and its
   JSON-LD `description` carries a literal `&amp;`; the port's is the
   decoded text in both places. Rendered HTML is identical except at that
   truncation boundary. No `bioPlain` export field.
2. **Avatars are the original file** (`identity.avatarPath`, an
   `/uploads/…` path served by `FileMiddleware`), one `<img>` with the
   Rails class and `alt`; `resize_to_fill` variants are M5 (PRD §6, as the
   issue says).
3. **The author pages' cards are page-specific markup, not `PostCard`**:
   Rails' three card shapes here (author show: date + read time + category,
   no author; categories/tags: author + date only) differ from
   `posts/_post.html.erb`. Each template writes its own `<article
   class="post-card">` inline, iterating `[PostPageCard]` for the resolved
   author/category (cumulus#166).
4. **`/up` is #127's**: it does not exist in the port, so the catch-all
   matrix cannot prove it is not captured. This plan's matrix proves the
   same guarantee at the real table with `/feed.xml` and
   `/assets/tailwind.css` and hands `/up` + a `Page` seeded with slug `up`
   to #127 (step 12).
5. **A category/tag page lists posts whose author is missing from the
   `authors` map by skipping them** (`PostPageCard.cards` already does
   this; it is the importer's contract, #122).

## Milestone

**M1 — Public Prose, read-only** (PRD §5: "routing/controllers,
layouts/components for public pages … pages catch-all … *Accept:
prose-swift serves the real blog content read-only*"). The pulling need is
`prose-rails/app/controllers/{authors,categories,tags,pages}_controller.rb`
with their five views — the last public HTML routes before #126's XML/text
and #127's demo. Ledger: `docs/issues/m1/README.md` line 114, `- [ ] #125 —
port-authors-categories-tags-pages`; **tick it on this branch** (the
#123/#124 convention: the one cumulus commit carries the plan and the tick,
since nothing under `Sources/` changes). The cumulus PR must not merge
before the prose-swift PR does.

## ADR Coverage

**No new app-developer-facing API. Every API this port writes against is
covered by an accepted record; nothing here is a needs-adr stop:**

- ADR 0013 (ODM) — `Identity.authors`, `Post.live`/`byPublicationDate`,
  `Page.live` scopes; `where` with `==` on an optional key path
  (`\.categoryID == id`), `.contains(\.tagIDs, id)`, `.in`; `sort`/`skip`/
  `limit`; `all`/`find`/`exists`/`count`; **§9 `count(groupedBy:)`**, whose
  stated M1 use is exactly "per-author post counts (`authors/index.html.erb`)";
  `byID()`; `ModelNotFound` → 404; `req.db`; §11 `insert(on:)` in tests.
- ADR 0010 (routes) — `Resources(param:index:show:)` (adding `index:` to
  an existing declaration), `Get(":slug", …, constraint: .slug)` and §3's
  literal-beats-parameter / constraint-failure-is-404 guarantee (the
  "ordering test" the issue wants re-asserted), typed `handle:`/`slug:`
  parameters, `path()`/`path(_:)`/`.query(_:)`.
- ADR 0006 — `Controller`, `render(_:)`, `some AsyncResponseEncodable`.
- ADR 0009 + 0014 — `@fill(head)` into `Layouts.Public`'s `head: Slot?`.
- ADR 0002 / 0005 / 0008 — template syntax; `{ }` refused in `<script>`
  (hence `JSONLD` payload structs); `SafeHTML` renders raw by type
  (`bioHTML`, `bodyHTML`).
- ADR 0007 — `authors/index.html` → `AuthorsIndex`, `authors/show.html` →
  `AuthorsShow`, `categories/show.html` → `CategoriesShow`, `tags/show.html`
  → `TagsShow`, `pages/show.html` → `PagesShow`,
  `components/page_meta_tags.html` → `PageMetaTags`.
- ADR 0011 — `/uploads/…` avatar paths are `FileMiddleware`'s (decision 3).
- ADR 0012, 0016, 0019 — not touched.

The open `needs-adr` gaps that touch the port (#165 `<style>`, #166
template type names, #168 `Root`/`Get` + `any`) are avoided by
construction, as #124 did: no inline `<style>`, no `ObjectID`/`Date` in a
`@template` line, one template per action.

## Files to Touch

All paths are under `/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift`
unless marked **cumulus**.

**Routes and controllers**

- `app/config/routes.swift` — `authors` becomes `Resources(param: "handle",
  index: AuthorsController.index, show: AuthorsController.show)`; the
  doc comment on `page` gains "last for readability; ADR 0010 §3 makes the
  order irrelevant". No other change.
- `app/controllers/AuthorsController.swift` — replace the placeholder:
  `static let perPage = 10`; `index` (authors sorted by name, one
  `Post.live.count(groupedBy: \.authorID, on: db)`, `AuthorCard.cards`);
  `show(_:handle:)` (`Identity.authors.find(\.handle, handle, on: db)`,
  `Post.byPublicationDate.where(\.authorID == identity.id)` as the base,
  page clamp copied from `PostsController.index`, `skip`/`limit`/`exists`/
  `count`, categories `byID()`, `PostPageCard.cards(posts:, authors:
  [identity.id: identity], categories:, snippets: [:])`). Doc comments
  name the Rails lines and the "no write" fact.
- `app/controllers/CategoriesController.swift` — replace the placeholder:
  `Category.find(\.slug, slug, on: db)`, `Post.byPublicationDate.where(\.
  categoryID == category.id).all`, authors `Identity.where(.in(\.id, …)).all.
  byID()`, cards with `categories: [category.id: category]`.
- `app/controllers/TagsController.swift` — replace the placeholder:
  `Tag.find(\.slug, slug, on: db)`, `Post.byPublicationDate.where(.contains(
  \.tagIDs, tag.id)).all`, authors + categories maps, cards.
- `app/controllers/PagesController.swift` — replace the placeholder:
  `Page.live.find(\.slug, slug, on: db)`, `render(PagesShow(page:))`.

**Models and helpers**

- `app/models/Identity+Profile.swift` (new) — `extension Identity`:
  `websiteURL` is stored; add `twitterURL: String?`, `githubURL: String?`
  (nil when the handle is nil/blank), `hasSocialLinks: Bool` (Rails
  `present?` semantics via `isBlank`), `initial: String` (`name.prefix(1).
  uppercased()`), `websiteDisplay: String?` (scheme stripped,
  `show.html.erb:39`), `bioExcerpt(_ length: Int) -> String?` (interpretation
  1; nil when `bioHTML` is nil). Mirrors `Post+View.swift`'s shape and doc
  style; cites `identity/profileable.rb:22–32`.
- `app/helpers/AuthorCard.swift` (new) — `struct AuthorCard: Sendable {
  let identity: Identity; let postCount: Int }` + `static func cards(
  authors: [Identity], counts: [ObjectID: Int]) -> [AuthorCard]` (missing
  key → 0). Doc comment: cumulus#166 workaround in the exact wording
  `PostPageCard` uses, with the clean form once #166 lands.
- `app/helpers/Schema.swift` — add `struct Person: Encodable, Sendable`
  (top level; `Article.Person` stays nested and untouched): `@context`,
  `@type: "Person"`, `name`, `url`, `description: String?`, `sameAs:
  [String]?` — `init(identity:baseURL:)` per `json_ld_for_author`; add
  `struct CollectionPage` (`name`, `description`, `url`) per
  `categories/show.html.erb:9`.

**Views**

- `app/views/components/page_meta_tags.html` (new) — `@template(title:
  String, description: String, url: String, site: SiteSetting)`: the
  Rails quartet in `meta_tags_helper.rb` order — `<meta name="description">`
  (when `!description.isBlank`, `truncated(to: 160)`), `og:title`,
  `og:type="website"`, `og:url`, `og:site_name`, `og:description` (when
  present), `og:image` (`baseURL + site.defaultOGImagePath` — pass the
  absolute `url` in and build the image URL from `Current.baseURL.value`
  inside, or take `baseURL` as a prop as `IndexMetaTags` does; prefer the
  prop for symmetry), `twitter:card`, `twitter:title`,
  `twitter:description` (when present), `twitter:image` (when image),
  `<link rel="canonical">`. Copy the attribute shapes from
  `index_meta_tags.html` line for line.
- `app/views/authors/index.html` (new) — `@template(cards: [AuthorCard])`,
  `@layout(Layouts.Public(title: "Authors"))`, `@fill(head)` with
  `<PageMetaTags title="Authors — { Current.site.value.name }" description="Meet the authors of { Current.site.value.name }" url="{ Current.baseURL.value }{ Routes.authors.path() }" … />`;
  body per `authors/index.html.erb` (avatar/placeholder, name link
  `Routes.authors.path(handle)` — `@if let handle = card.identity.handle`
  is always true for `Identity.authors` but the type is optional; bio
  `card.identity.bioExcerpt(200)`; `{ card.postCount } post`/`posts`;
  social links).
- `app/views/authors/show.html` (new) — `@template(identity: Identity,
  cards: [PostPageCard], page: Int, nextPage: Int?, totalPosts: Int)`,
  `@layout(Layouts.Public(title: identity.name))`, head: `<PageMetaTags …
  description={ identity.bioExcerpt(160) ?? "Posts by \(identity.name) on \(Current.site.value.name)" } />`
  + `<JSONLD data={ Person(identity: identity, baseURL: Current.baseURL.value) } />`;
  body per `authors/show.html.erb` including the `@if !cards.isEmpty`
  listing / `@else` empty state and the "Load more" link
  `Routes.authors.path(handle).query(["page": String(nextPage)])`.
- `app/views/categories/show.html` (new) — `@template(category: Category,
  cards: [PostPageCard])`, head: `<PageMetaTags … />` with
  `description={ category.description.flatMap { $0.isBlank ? nil : $0 } ?? "Browse posts in \(category.name)" }`
  (hoist to a `Category.pageDescription` computed property in a small
  `app/models/Category+View.swift` if the expression gets unreadable; one
  extra file is acceptable) + `<JSONLD data={ CollectionPage(…) } />`;
  body per `categories/show.html.erb` with the inline card and the
  `author_link` branch (`@if let handle …, !handle.isBlank { <a … class="text-link"> } @else { <span> }`).
- `app/views/tags/show.html` (new) — `@template(tag: Tag, cards:
  [PostPageCard])`; head `<PageMetaTags title="Tagged: { tag.name } — …" description="Posts tagged with { tag.name }" … />`;
  no JSON-LD; body per `tags/show.html.erb`.
- `app/views/pages/show.html` (new; recreates the directory #124 removed)
  — `@template(page: Page)`, `@layout(Layouts.Public(title: page.title))`,
  head `<PageMetaTags … description={ page.seoDescription } url="{ Current.baseURL.value }{ Routes.page.path(page.slug) }" />`;
  body `<article><h1 class="static-page__title">…` + `@if !page.bodyPlain.isBlank { <div class="static-page__content prose prose-lg prose-gray dark:prose-invert">{ page.bodyHTML }</div> }`.

**Tests (prose-swift `Tests/AppTests`)**

- `Support/PostsTestDatabase.swift` — `withApp` gains `database name:
  String = Self.name` as its first parameter so the new suites get a
  database each (`.serialized` is per suite; suites run in parallel).
  Doc comment updated; no rename.
- `Support/Fixtures.swift` — `identity(...)` gains `bioHTML: String? =
  nil, websiteURL: String? = nil, twitterHandle: String? = nil,
  githubHandle: String? = nil, avatarPath: String? = nil`; `page(...)`
  gains `metaDescription: String? = nil, bodyHTML: String = "<p>x</p>",
  bodyPlain: String = "x"`. Existing call sites keep compiling (defaults).
- `AppTests.swift` — `placeholderRoutesAre404`: remove `/authors/x`,
  `/categories/x`, `/tags/x`; keep `/feed.xml`; update the doc comment
  (only #126's remains).
- `IdentityProfileTests.swift` (new) — pure.
- `PageMetaTagsTests.swift` (new) — pure (component + `Person`/
  `CollectionPage` JSON).
- `AuthorsControllerTests.swift` (new) — Mongo, `prose_swift_authors_test`.
- `TaxonomyControllerTests.swift` (new) — Mongo, `prose_swift_taxonomy_test`
  (categories + tags).
- `PagesControllerTests.swift` (new) — Mongo, `prose_swift_pages_test`
  (catch-all matrix).

**cumulus (this repo)**

- `docs/plans/issue-125.md` — this plan.
- `docs/issues/m1/README.md` — tick line 114.

No file under `Sources/` changes. No CSS changes: `_author-card.css`,
`_author-profile.css`, `_static-page.css`, `_layout.css` (`.empty-state`,
`.load-more`), `_page-heading.css`, `_post-card.css`, `_text-link.css` were
ported wholesale in #123 and already define every class these pages use
(verified by grep).

## Order of Operations

0. prose-swift: `git fetch && git checkout master && git pull` (local is on
   the #124 feature branch at `c10cd64`; `origin/master` is `d3127e7`).
   Branch `issue-125-authors-categories-tags-pages`. Confirm the cumulus
   main checkout is on `master` at ≥ `f8ec25b`; `swift build` once so the
   template plugin is warm.
1. `app/models/Identity+Profile.swift` + `IdentityProfileTests` (pure):
   URLs, `hasSocialLinks` with blank strings, `initial`, `websiteDisplay`,
   `bioExcerpt` on `<p>Writes about <em>compilers</em>.</p>\n`
   (fixture export bio → `Writes about compilers.\n`… note the trailing
   newline Commonmarker emits: Rails keeps it too; pin it), on `a &amp; b`
   → `a & b`, on a 250-character bio → 197 + `...`. Build + test.
2. `app/helpers/AuthorCard.swift`; `Schema.swift` `Person` /
   `CollectionPage` + their JSON pins in `PageMetaTagsTests` (sorted keys,
   `sameAs` absent without social links, `description` absent without
   bio, `url` = `https://example.test/authors/ada`).
3. `components/page_meta_tags.html` + line pins in `PageMetaTagsTests`
   (minimal: blank description + no image → 7 lines; full: description >
   160 chars truncated only in `<meta name="description">`, image present
   → `summary_large_image`). Pin with `PostsViewTests.lines`-style
   trimming.
4. Routes: add `index:` to `authors`. Controllers: `PagesController` first
   (smallest), then `CategoriesController`, `TagsController`,
   `AuthorsController`. Each replaces its placeholder and its
   `// TODO(#125)`; `grep -rn "TODO(#125)" app` must return nothing.
5. Templates in the same order: `pages/show.html`, `categories/show.html`,
   `tags/show.html`, `authors/index.html`, `authors/show.html`. Build after
   each; a template refusal prints the diagnostic (the compiler probe
   recipe: `"$(swift build --package-path ../cumulus --show-bin-path)/cumulus-template-compiler <in> <out> <view-path>`).
6. `Fixtures.swift` and `PostsTestDatabase.withApp(database:)` edits.
7. `PagesControllerTests` (catch-all matrix, step 10's list).
8. `TaxonomyControllerTests`.
9. `AuthorsControllerTests` (index, show pagination, 404, head, no-write).
10. `AppTests.placeholderRoutesAre404` trimmed; run the whole suite with
    MongoDB up: `bin/check`. Then `swift format --in-place --recursive app Tests`
    and re-run `bin/check`.
11. Linux probe (the port's CLAUDE.md asks for it when a change could be
    affected; #124 needed a type-check fix on Linux, `c10cd64`): in a
    `swift:6.2-noble` container with cumulus + prose-swift as siblings
    (`git archive` both, never a worktree path), `swift build --build-tests`
    at least; tests skip without Mongo. Record the result in the PR body.
    **[amended by A3: the Docker daemon was unavailable at PR time; it is
    reachable again as of 2026-11-05 — run this step now, exact recipe in
    A3.]**
12. PR on prose-swift: body lists the interpretations (1–5), the stale
    issue-body rows, the `bin/check` result and the Linux probe. Comment
    on cumulus #127: "`/up` is not in the route table; when
    `Get("up", HealthController.show)` lands, add `/up` to
    `PagesControllerTests` and seed a live `Page` with slug `up` to prove
    the literal wins at the real table (ADR 0010 §3)". Comment on #126:
    `/feed.xml` is the last entry in `placeholderRoutesAre404`.
13. cumulus: this plan + tick line 114 in `docs/issues/m1/README.md`, one
    commit, PR referencing the prose-swift PR; `bin/check` here is
    docs-only but run it and say so. **[amended by A2: a second commit on
    the same PR carries the six agent-memory files, staged by explicit
    path.]**

## Test Strategy

Swift Testing in prose-swift `Tests/AppTests` (its `bin/check` runs them).
Pure pins render inside `RequestScope.run { Current.site.value = …;
Current.navigation.value = []; Current.baseURL.value = "https://example.test";
return template.renderedHTML() }` exactly as `PostsViewTests.render` does.
Mongo suites gate with `.enabled("MongoDB unreachable
(CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }`, are
`.serialized`, boot through `PostsTestDatabase.withApp(database:)` (drop,
`App db prepare`, one `SiteSetting` named `Prose`), send `Host: prose.test`
(absolute URLs are `http://prose.test/…`), write only with `insert(on:)`,
and use whole-second fixture dates. Reuse `PostsControllerTests.get`'s
`Fetched` shape (copy the static helpers; a shared `Support/HTTP.swift` is
optional, not required). All 404 pins assert status plus `"error":true`.

**`@Suite("Identity profile")` — `IdentityProfileTests.swift` (pure):**
`twitterURL`/`githubURL` for nil, `""`, `"  "` (nil) and `"ada"`;
`hasSocialLinks` false for three blanks, true for one website;
`websiteDisplay` strips `https://` and `http://` only at the start;
`initial` for `"ada"` → `A`, `""` → `""`; `bioExcerpt` cases in step 1
plus `nil` when `bioHTML` is nil, and "exactly 200 characters is not
truncated".

**`@Suite("Page meta tags and schema payloads")` — `PageMetaTagsTests.swift`
(pure):** the two `PageMetaTags` line pins (step 3); `Person` encoded for
the fixture-export Ada (bio + three links → `description` and `sameAs`
of three URLs in website/x/github order) and for Ben (neither key);
`CollectionPage` for a category with and without a description (the
fallback text).

**`@Suite("Pages catch-all against MongoDB", .serialized)` —
`PagesControllerTests.swift`, database `prose_swift_pages_test`:**

- `liveRendersTitleBodyAndHead` — seed a published page (`about`,
  `publishedAt` yesterday, `metaDescription: "About this publication"`,
  `bodyHTML` with the `trix-content` wrapper): `GET /about` 200,
  `<title>About — Prose</title>`, `<h1 class="static-page__title">About</h1>`,
  the content div with the body once (no double wrapper: exactly one
  `trix-content`), `<meta name="description" content="About this publication">`,
  `<link rel="canonical" href="http://prose.test/about">`, no
  `application/ld+json` other than the layout's `Organization`.
- `blankBodyRendersNoContentDiv` — `bodyPlain: ""` → the `<h1>` and no
  `static-page__content`; `seoDescription` empty → no
  `<meta name="description">`, no `og:description`.
- `draftScheduledAndUnknownAre404` — a draft `draft-page`, a published
  page with `publishedAt` tomorrow, and `/nonexistent-page`: 404 +
  `"error":true` each.
- `catchAllMatrixAgainstTheRealRouteTable` — seed live pages with slugs
  `about`, `feed`, `up`, `tailwind` (yes: valid slugs) **[amended by A1:
  also `authors`, `posts`, `categories`, `tags`, with body assertions that
  the literal routes win]**. Expect: `/about`
  200; `/About`, `/a--b`, `/-a`, `/a-`, `/about.html`, `/about/x` 404 (the
  first five by constraint, the last by arity — none reaches the
  controller, which the test proves by their bodies being the stock JSON,
  same as `ModelNotFound`; the distinction is documented, not asserted);
  `/feed.xml` 404 (the #126 placeholder, a literal route — not a page
  lookup; `feed.xml` cannot be a slug); `/assets/tailwind.css` 200 with
  `text/css` (middleware runs before routing, ADR 0010 §3); `/feed` and
  `/up` **200** with the seeded page — asserted deliberately, with a
  comment: Rails reserves these slugs (`Page::RESERVED_SLUGS`, a
  validation that is M2's) and `/up` becomes a literal route in #127,
  whose plan flips this pin. `/categories`, `/tags` 404 (literal, no
  index — ADR 0010 §3's second consequence); `/authors` is now 200 (step
  9 covers it).
- `theActionDoesNotWrite` — `ProseImporter.counts(on:)` + `Equatable`
  re-read around `GET /about`.

**`@Suite("Categories and tags against MongoDB", .serialized)` —
`TaxonomyControllerTests.swift`, database `prose_swift_taxonomy_test`:**
seed Ada (handle) and Bob (no handle), category `essays` (description
"Long reads") and `notes` (nil description), tags `swift`, `empty`; posts:
three live in `essays` at minute steps (two by Ada, one by Bob, tagged
`swift` on two), one draft in `essays` tagged `swift`, one scheduled-future
in `essays`.

- `categoryListsEveryLivePostNewestFirst` — `/categories/essays` 200,
  `<title>Essays — Prose</title>`, `<h1 class="page-heading">Essays</h1>`,
  `<p class="page-subtitle">Long reads</p>`, exactly three
  `<article class="post-card">` in newest-first order (position pins as
  `PostsControllerTests` does), the draft and scheduled titles absent,
  Ada's card `<span>By <a href="/authors/ada" class="text-link">Ada</a></span>`,
  Bob's `<span>By <span>Bob</span></span>`, `<time datetime="…">` with
  `longDate`, no `min read`, no category link; head: description
  `Long reads`, `og:title` `Essays — Prose`, canonical
  `http://prose.test/categories/essays`, `"@type":"CollectionPage"`.
- `categoryWithoutDescriptionFallsBack` — `/categories/notes`: no
  `page-subtitle`, `<meta name="description" content="Browse posts in Notes">`,
  the JSON-LD description the same.
- `categoryWithNoPostsRendersNoCards` — a fresh category: 200, the `<h1>`,
  zero `post-card`, no `empty-state` (Rails renders none).
- `tagListsEveryLivePost` — `/tags/swift`: `<h1 class="page-heading">Tagged: Swift</h1>`,
  two cards (the draft excluded), `og:title` `Tagged: Swift — Prose`,
  `<meta name="description" content="Posts tagged with Swift">`,
  `<title>Swift — Prose</title>` (bare name in the title — `page_title(@tag.name)`),
  no `CollectionPage`.
- `unknownCategoryAndTagAre404` — `/categories/nope`, `/tags/nope`,
  `/categories/Essays`.
- `neitherActionWrites` — counts + re-read.

**`@Suite("Authors pages against MongoDB", .serialized)` —
`AuthorsControllerTests.swift`, database `prose_swift_authors_test`:**

- `indexListsAuthorsWithHandlesAlphabeticallyWithLiveCounts` — seed
  `Cy` (handle `cy`, 0 posts), `Ada` (handle `ada`, 2 live + 1 draft +
  1 scheduled-future, bio `<p>Writes about <em>compilers</em>.</p>\n`,
  all three social fields), `Bea` (handle `bea`, 1 live, `avatarPath:
  "/uploads/bea.png"`), `NoHandle` (isAuthor, handle nil), `Blank`
  (isAuthor, handle `""`), `Reader` (handle `reader`, isAuthor false).
  `GET /authors` 200: `<h1 class="page-heading">Authors</h1>`,
  `<p class="page-subtitle">Meet the people behind Prose.</p>`, exactly
  three `author-card`, in order Ada, Bea, Cy (positions of
  `class="author-card__name">`), `NoHandle`/`Blank`/`Reader` absent;
  Ada: `<span>2 posts</span>` (draft and scheduled not counted),
  `<p class="author-card__bio">Writes about compilers.`,
  `author-card__avatar-initial">A<`, the three social links with
  `target="_blank" rel="noopener"` and texts `Website`/`X`/`GitHub`,
  `href="https://x.com/ada"`; Bea: `<span>1 post</span>`,
  `<img … class="author-card__avatar"` with `src="/uploads/bea.png"` and
  `alt="Bea"` (pin attributes individually, not their order), no
  `author-card__social-links`; Cy: `<span>0 posts</span>`. Head:
  `<meta name="description" content="Meet the authors of Prose">`,
  `og:title` `Authors — Prose`, canonical `http://prose.test/authors`,
  `<title>Authors — Prose</title>`.
- `showPaginatesTenPerPageWithTotalAndLoadMore` — Ada with 12 live posts
  (`a-01` newest … `a-12`) in category `essays`, plus one draft and one
  by another author. `GET /authors/ada` 200: `<h1 class="page-heading">Ada</h1>`,
  `<span>12 posts published</span>`, `<h2 class="section-heading">Posts by Ada</h2>`,
  exactly ten cards newest-first (`a-11` absent), each with the category
  link `class="text-link--category"` and `min read`, **no** `By` line, no
  `<header>`; `<div class="load-more">` with
  `<a href="/authors/ada?page=2" class="btn btn--primary">Load more</a>`;
  no `turbo-frame`, no `infinite-scroll`. `GET /authors/ada?page=2`: two
  cards, no `load-more`. `?page=0`, `?page=abc` → page one; `?page=99` →
  no cards, no `load-more`, **and the empty state** `No published posts
  yet.` while `<span>12 posts published</span>` still prints — the
  `if/else` at `authors/show.html.erb:60/93` branches on `@posts.any?`
  alone, so a page past the end renders the `else`. This is Rails'
  behaviour and differs from the posts index; pin it.
- `showRendersProfileHeadAndPersonJSONLD` — Ada with bio + three links:
  `<div class="author-profile__bio prose prose-sm dark:prose-invert">` containing
  the raw `<em>compilers</em>`; social links `>ada.example<` (scheme
  stripped), `>@ada<`, `>ada-gh<` with `author-profile__social-link`;
  `<meta name="description" content="Writes about compilers.`; `og:title`
  `Ada — Prose`; canonical `http://prose.test/authors/ada`;
  `"@type":"Person"`, `"sameAs":["https://ada.example","https://x.com/ada","https://github.com/ada-gh"]`,
  `"description":"Writes about compilers.`. Ben (no bio, no links, no
  posts): description `Posts by Ben on Prose`, no `sameAs`, no
  `author-profile__bio`, `<span>0 posts published</span>`, the empty state
  `No published posts yet.`, the avatar placeholder `B`.
- `unknownAndUppercaseHandleAre404` — `/authors/nope`, `/authors/Ada`
  (stored lowercase; exact match), and a `NoHandle` author's name
  **[amended by A7: the `NoHandle` row is tautological; replaced by a
  non-author with a real handle]**.
- `neitherActionWrites` — counts + re-read around `/authors`,
  `/authors/ada`, `/authors/ada?page=2`.

**Existing tests that change and why it is not a regression:**
`AppTests.placeholderRoutesAre404` loses three paths because the routes
now serve real pages (their 404s move to the suites above);
`AppTests.unknownRouteIs404` (`/nope`) keeps passing — the 404 is now
`ModelNotFound` from `PagesController` instead of the placeholder's
`Abort`. No cumulus test or golden changes.

## Non-Goals

- **No `bioPlain` export field**, no change under `script/rails-export/`,
  `app/importer/`, or `Tests/AppTests/Fixtures/prose-export/`
  (interpretation 1). If the reviewer prefers the export route, that is a
  follow-up on the importer, not this PR.
- **No `Page::RESERVED_SLUGS` validation** (M2 writes), no `/up` route
  (#127, ADR 0019), no `feed`/`sitemap`/`robots` routes (#126), no HTML
  404 page.
- **No refactor of `IndexMetaTags` or `PostMetaTags`** onto the new
  `PageMetaTags`; they have pins and Rails-specific extras
  (`article:*`). Suggest a follow-up only if a third caller appears.
- **No reuse of `PostCard` / `PostPage` on these pages** (interpretation
  3) and no new shared card component: three one-off shapes do not earn
  an abstraction ("more magic than it's worth").
- **No avatar variants, no `srcset`** (M5); no `settings` UI, no handle
  editing (M3); no categories/tags index pages (Prose has none — `/categories`
  and `/tags` stay 404).
- **No framework change**: no new `Predicate` factory, no `Query`
  terminal, no `Resources(only:)`, no `ParamConstraint` beyond `.slug`,
  nothing in `Sources/`. If a template refusal appears that an app-side
  type cannot route around, stop and file the gap (the port's one rule).
- **No `async let` fan-out** unless the action reads independent queries;
  the author show's `count`/`exists`/`all` all depend on `identity`, so
  sequential `await` is fine and simpler. Do not add a `Post.live` /
  `authorID` compound index "while here" — `Index(\.authorID)` exists and
  index changes are #121's domain.
- **No `Routes` reordering**: `page` stays last for readability even
  though ADR 0010 §3 makes it unnecessary.

## Risks

- **`Resources.path()` debug assert**: `Routes.authors.path()` traps in
  debug if `index:` is not added before any template calls it
  (`Resources.swift:65`). Step 4 adds it before step 5 writes the template.
- **cumulus#166 in a new place**: every `@template` line here names only
  app types and `Int`/`String`; `[ObjectID: Int]` must stay in
  `AuthorCard`. A slip produces a confusing "cannot find type" from the
  compiled template, not from the `.html`.
- **`App.Category` ambiguity**: `Fixtures.swift` spells `App.Category`
  because the name collides in test files importing Vapor; new tests must
  too. `Routes` likewise (`App.Routes` in tests, memory from #112).
- **Template `@if let … , !x.isBlank` inside attribute-less text**: the
  `author_link` branch inside `<span>By …</span>` is the exact shape
  `post_card.html` uses; copy it rather than re-derive it.
- **Entity decoding in `bioExcerpt`**: decode `&amp;` **last** so `&amp;lt;`
  (a literal `&lt;` in the bio) becomes `&lt;` not `<`; the pure test
  should include that case.
- **Suite databases**: each Mongo suite needs its own database name or two
  `.serialized` suites running in parallel interleave drops. The
  `withApp(database:)` parameter is the whole mitigation.
- **Page-99 behaviour on the author page** differs from the posts index
  (`posts/index.html.erb` branches on query/featured; `authors/show.html.erb`
  branches only on `@posts.any?`) — the test strategy pins the Rails
  reading; do not "fix" it to match the posts page.
- **Rails `sanitize @identity.bio_html`** (show page) re-runs the
  allow-list sanitizer on output; the port prints the exported HTML raw.
  The export already ran Commonmarker with `unsafe: false`, so the set of
  tags is the same; note in the PR, no code **[amended by A4: one `///`
  line on `Identity.bioHTML` names the trust boundary]**.
- **`/feed`, `/up` captured until #126/#127 land**: documented and pinned
  as such; those plans must flip the pins (step 12 comments).
- **Linux**: `Date.VerbatimFormatStyle` and `String.prefix` paths already
  shipped; the new code is plain Swift, but #124 needed a Linux type-check
  fix, so the container build in step 11 is not optional.

## Complexity Assessment

**medium** — agree with the label. Five load-then-render actions on
established patterns, one shared meta component, two small JSON-LD
payloads, one model extension and one card type; the only judgement calls
are the bio strip (interpretation 1) and the stale catch-all matrix, both
settled above. Most of the effort is the four test suites (the pins
against three distinct Rails card shapes), not the code.

## Amendment (post-review)

Follow-up to the approved plan from the #125 review (2026-11-05, no
blocking findings; the review is also posted on prose-swift PR #6). Line
numbers below are the **current files** on
`issue-125-authors-categories-tags-pages` at `a1eeecd` (the review cited
diff-relative numbers; each claim was re-verified against the file).
prose-swift changes land as **one new commit on that branch — no amend,
no force-push, and the implementer does not push**; cumulus changes land
as one new commit on `issue-125-port-plan-and-ledger` (PR #172). Nothing
under cumulus `Sources/` changes; complexity stays **medium**.

### Should Fix

**A1 — Pin literal-beats-slug at the real table.**
`Tests/AppTests/PagesControllerTests.swift:90-129`
(`catchAllMatrixAgainstTheRealRouteTable`). Today the seed loop at line 93
inserts `about`, `feed`, `up`, `tailwind`; no row puts a *valid slug*
against a *literal single-segment route*, so the "re-asserted against the
real route table" half of AC 3 is unproven (the reviewer's probe shows it
holds). Change:

- Seed four more live pages with **distinguishable titles** so a wrong
  answer cannot look like a right one:
  `Self.live("authors", title: "PAGE-authors")`,
  `Self.live("posts", title: "PAGE-posts")`,
  `Self.live("categories", title: "PAGE-categories")`,
  `Self.live("tags", title: "PAGE-tags")` (the default title is
  `slug.capitalized`, which for `authors` would be the same word the
  authors index prints in its own `<h1>` — hence the prefix).
- `/authors` (literal `Resources` index, `routes.swift:14`): fetch the
  body and assert `status == .ok`,
  `body.contains(#"<h1 class="page-heading">Authors</h1>"#)`,
  `!body.contains("static-page__title")`, `!body.contains("PAGE-authors")`.
  If a parameter route could shadow a literal, this row would still be
  200 but with `<h1 class="static-page__title">PAGE-authors</h1>` — the
  status pin alone would pass, which is why the body pins are required.
- `/posts` (literal `Resources` index, `routes.swift:13`): `status == .ok`,
  `body.contains(#"data-controller="infinite-scroll""#)` (the posts
  listing's marker, `posts/index.html:20`), `!body.contains("PAGE-posts")`,
  `!body.contains("static-page__title")`. Broken ordering: 200 with the
  page body and no `infinite-scroll`.
- `/categories` and `/tags` (lines 126-127): keep the existing
  `.notFound` pins but they now run with a live page of that slug seeded,
  which turns them from "no route" into the ADR 0010 §3 proof that a
  show-only `Resources` prefix wins at the first segment and never
  backtracks into the catch-all. Add `"error":true` body pins for both.
  Broken ordering: 200 with `PAGE-categories` / `PAGE-tags`.
- Extend the comment block above the `/feed` / `/up` rows with one
  sentence: "`/authors`, `/posts`, `/categories`, `/tags` above are the
  rows that prove literal-beats-parameter; `feed.xml` cannot be a slug and
  `/assets/…` is middleware." No other row changes; `/feed` and `/up` stay
  200 as documented.
- Test count goes from 145 to 145 (rows, not cases). Expected: all pass
  today (reviewer-probed); the rows exist to fail if the DSL's trie
  changes.

**A2 — Land the uncommitted agent-memory edits in cumulus PR #172.**
`git status --short` in this worktree (verified 2026-11-05) shows exactly
six modified files and nothing else:
`.claude/agent-memory/issue-planner/{MEMORY.md,project_build_plugin_facts.md,project_port_page_facts.md}`
and
`.claude/agent-memory/issue-reviewer/{MEMORY.md,cumulus-build-plugin-probes.md,cumulus-port-page-probes.md}`
(`git diff --stat`: 6 files, +135/−8). Read: the planner additions are the
#125 port facts (per-suite DB, no `bio_plain`, `strip_tags` encoding,
ActionText `present?`, `/feed`/`/up` capture, `Resources.path()` assert)
plus the #170 plugin-naming facts learned on this worktree while #125 was
blocked on #170; the reviewer additions are the #171 and PR #6 probe
recipes. All are accurate against the code (reviewer-confirmed for the
planner file; the #170 facts match ADR 0020 and PR #171). Decision: **all
six files, one commit, on `issue-125-port-plan-and-ledger`, in PR #172**
(agent memory is versioned on purpose; the worktree is deleted with the
PR, so an unmerged file is a lost file). Procedure:

1. `git status --short` must list only those six paths; if anything else
   appears, stop and ask — do not stage it.
2. `git diff .claude/agent-memory/` and read every hunk once: nothing
   issue-specific that belongs in the plan, no secrets, no scratchpad
   paths. (Already done in this amendment; the implementer repeats it.)
3. Stage **by explicit path** — never `git add -A`, `git add .` or
   `git add .claude`:
   `git add .claude/agent-memory/issue-planner/MEMORY.md .claude/agent-memory/issue-planner/project_build_plugin_facts.md .claude/agent-memory/issue-planner/project_port_page_facts.md .claude/agent-memory/issue-reviewer/MEMORY.md .claude/agent-memory/issue-reviewer/cumulus-build-plugin-probes.md .claude/agent-memory/issue-reviewer/cumulus-port-page-probes.md`
4. `git diff --cached --stat` must show exactly those six files; then
   commit: subject "Record planner and reviewer memory from the #125 port
   and the #170 plugin fix", body naming M1 and the attribution line.
5. `git status --short` is empty afterwards. This amended plan is part of
   the same commit (it is the only other file the branch touches).

**A3 — Run the Linux container build (plan step 11).** `docker info`
succeeded in this session (2026-11-05) — the daemon is reachable without
starting Docker Desktop, so step 11 is runnable now. Re-check once with
`docker info >/dev/null 2>&1 && echo ok` immediately before running (never
start Docker Desktop; if it prints nothing, go to the fallback). Recipe,
from the scratchpad (never a worktree path; SwiftPM canonicalises package
paths and the port depends on a sibling literally named `cumulus`):

1. `dir=<scratchpad>/linux-125 && mkdir -p "$dir/cumulus" "$dir/prose-swift"`
2. cumulus at `origin/master` (≥ `5eeaa18`, the #171 merge the port needs):
   `git -C /Users/nicholaswatson/Projects/full-stack-vapor/cumulus archive origin/master | tar -x -C "$dir/cumulus"`
3. prose-swift at the branch head (commit A1/A4–A9 first so the archive
   carries them and `Package.resolved`):
   `git -C /Users/nicholaswatson/Projects/full-stack-vapor/prose-swift archive HEAD | tar -x -C "$dir/prose-swift"`
4. `docker run --rm -v "$dir":/work -w /work/prose-swift swift:6.2-noble swift build --build-tests -j 3`
   (`-j 3`: a cold Linux build of the port has OOM-killed at the default
   parallelism; run in the background with a generous timeout — a cold
   build is well over ten minutes). A line
   `Internal Error: dataCorrupted … "Corrupted JSON"` from the `@Model`
   macro plugin is harmless (ADR 0017); the pass/fail signal is the exit
   status.
5. Success: tick the `- [ ] Linux container build` box in the prose-swift
   PR #6 body and replace the "Not run" bullet with the command, the
   toolchain line printed by `swift --version` in the container, and the
   exit status; in cumulus PR #172's body replace the "Not run" bullet the
   same way. `swift test` in the container is not required (no Mongo
   there; the suites would skip).
6. Failure that is a Linux-only type-check (the #124 shape, `c10cd64`):
   fix it in the same prose-swift commit as A1 and re-run; anything else,
   stop and report.
7. Fallback if the daemon is unreachable at run time: leave the box
   unchecked in **both** PR bodies with the sentence "The first Linux proof
   is not available: the Docker daemon was unreachable at <timestamp>" —
   an explicit unchecked box, never a silent omission.

### Non-blocking (fixed in this PR)

**A4 — Trust-boundary comment for the raw bio.** `authors/show.html:19-20`
prints `{ bio }` (`SafeHTML`) raw where `show.html.erb:30` runs
`sanitize`. The template language has no non-rendering comment: an HTML
`<!-- -->` is literal text and ships in the output (ADR 0005 only refuses
*interpolation* inside one; the port's existing `<!-- … arrives with M3 -->`
notes do ship), and a shipped comment would land inside the
`author-profile__bio` div the tests pin. So, exactly as #123's amendment
placed the `snippet` contract on `PostPageCard.snippet`, the note lives in
Swift: replace the `///` on `app/models/Identity.swift:15` with two lines —
"`bio` markdown, rendered at export (#122) with Commonmarker `unsafe:
false`. Trusted at the importer (`ProseImporter.swift:293`,
`SafeHTML(trusted:)`) and printed raw by `authors/show.html`; Rails'
display-time `sanitize` has no counterpart here, same posture as
`Post.bodyHTML` (#124)." No change to the template, no test.

**A5 — `?page=` out of `Int` range.** `AuthorsController.swift:32-34`: the
comment says "capped as in `PostsController.index`". Add one sentence:
"A value Vapor cannot decode as `Int` (non-numeric, or beyond `Int`) is
`nil` and falls to page 1; Rails' `to_i` would give a bignum and an empty
page. Deliberate — not a 400." Comment only.

**A6 — PR body wording (prose-swift PR #6, "What", bullet 3).** Replace "a
zero-post category renders the empty state" with "a zero-post category
renders the heading and an empty listing (Rails has no empty-state markup
on this page; the test pins `!contains("empty-state")`)". The AC's wording
misdescribes Rails; the plan (L136-138 above) and the test are right, the
PR body should not inherit the misreading into #125's closing comment.
Done with `gh pr edit 6 --body-file` from a scratchpad copy — the
implementer may edit the PR body (it is not a push).

**A7 — Replace the tautological `/authors/NoHandle` row.**
`Tests/AppTests/AuthorsControllerTests.swift:217-227`: no identity has the
handle `NoHandle`, so that 404 is indistinguishable from `/authors/nope`
and proves nothing about the `authors` scope on `show`. Decision:
**replace, not drop** — the gap worth pinning is a handle that *exists* in
the collection but is outside `Identity.authors`. Change the seed at line
220 to `Fixtures.identity(name: "Reader", handle: "reader", isAuthor: false)`
(the `isAuthor:` parameter exists, `Fixtures.swift:62`) and the path list
to `["/authors/nope", "/authors/Ada", "/authors/reader"]`; rename the test
to `unknownUppercaseAndNonAuthorHandlesAre404` with the display name
"unknown, uppercase and non-author handles are 404". If `show` ever
dropped the `.authors` scope and queried `Identity` directly, the
`/authors/reader` row would return 200 — a real failure mode (the index
test already proves the scope for `index`, not for `show`). The
handle-less exclusion stays proven by the index test, which is the only
place it is reachable.

**A8 — Nit 1, unreachable `@if let handle`.** `authors/index.html:25-27`:
under `Identity.authors` the handle is never `nil`, and if it were the
`<h2>` would render empty where Rails links unconditionally. Fix (one
line): drop the `@if let` and write
`<a href={ Routes.authors.path(card.identity.handle ?? "") } class="author-card__name">{ card.identity.name }</a>`,
the spelling `show.html:4` and `:70` already use. The rendered anchor is
byte-identical for every seeded author, so no index pin changes.

**A9 — Nit 3, no-write tests never re-read a `Post`.** The documents these
actions page over are posts; a counter bump on one would pass today.
`Post: Equatable` (`Post.swift:11`). Add one read before and one
comparison after in each:
- `AuthorsControllerTests.swift:230-241` (`neitherActionWrites`): after
  line 234, `let newest = try await Post.find(\.slug, "a-01", on: db)`
  (`seedPaging` inserts `a-01`, line 125); after line 239,
  `#expect(try await Post.find(\.slug, "a-01", on: db) == newest)`.
- `TaxonomyControllerTests.swift:167-179` (`neitherActionWrites`): after
  line 172, `let newest = try await Post.find(\.slug, "newest", on: db)`
  (seeded at line 48); after line 177, the matching `#expect`.
Both sides round-trip through Mongo (the `a1eeecd` pattern), so the
millisecond-date false positive cannot recur. `PagesControllerTests`
already re-reads the `Page` it serves; no change.

### Deferred (not in this PR)

- **`Page.seoDescription` uses `prefix(155)` where Rails is `truncate(155)`**
  (`app/models/Page.swift:43-46`, pre-existing from #122, not in this PR's
  hunk; Rails yields 152 characters + `...`, the port 155). Do not change
  it here. Recommended follow-up (the caller decides whether to file an
  issue or a ledger box): title "Port: `Page.seoDescription` should
  truncate like Rails `truncate(155)`", M1, `area:port`, `kind:gap`-style
  body naming `page.rb:24` and `Page.swift:45`, change
  `String(bodyPlain.prefix(155))` to `bodyPlain.truncated(to: 155)` (the
  helper already exists in `Post+View.swift` and is what `bioExcerpt`
  uses), add a `PageMetaTagsTests`-style pure pin on a 200-character
  `bodyPlain` (`152 + "..."`) and a line in `PagesControllerTests.
  liveRendersTitleBodyAndHead` for a page without `metaDescription`. Note
  that `Post.seoDescription`, if it has the same shape, should be checked
  in the same follow-up (one grep: `prefix(155)`).
- **Nit 2, entity table rebuilt per `bioExcerpt` call**
  (`Identity+Profile.swift:58-63`): deferred — no behavioural effect, a
  200-character input, and the reviewer graded it "fine"; hoisting it to a
  `static let` is style only and would move the `&amp;`-last comment away
  from the loop it explains. Revisit only if a hot path appears.

### Verification (prose-swift, after A1/A4/A5/A7/A8/A9)

1. `swift format lint --strict --recursive app Tests` — clean; run
   `swift format --in-place --recursive app Tests` first if not.
2. Full `swift test` with MongoDB up on `localhost:27017` (it is running):
   **zero skips** (grep the log for `skipped` = 0) and **145 tests in 16
   suites** — A1, A7 and A9 change rows inside existing cases, so the count
   does not move; if it does, something was added or lost. `grep -rn
   "TODO(#125)" app` still empty.
3. `bin/check` in prose-swift passes; state the result in the PR body.
4. One commit on `issue-125-authors-categories-tags-pages` with an
   imperative subject (e.g. "Pin literal routes over the page catch-all
   and tighten the review nits"), body naming M1 and the attribution
   line. **Do not push**; the maintainer pushes and re-requests review.
5. A3 runs against the archive of that commit; the PR #6 body gets the
   Linux line (or the explicit unchecked box) and the A6 rewording in one
   `gh pr edit`.

### Verification (cumulus, PR #172)

1. A2's staging procedure; `bin/check` is docs-only here but run it and
   say so in the PR body.
2. PR #172 body: update the "Not run" Linux bullet per A3 and add one
   line "Second commit carries the planner/reviewer memory from this
   worktree (six files)".

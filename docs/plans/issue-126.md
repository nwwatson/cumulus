# Issue #126: Port: RSS feed, XML sitemap, robots.txt

## Understanding

Port Prose's three non-HTML public routes into the port repository
`/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift`:
`feeds_controller.rb#index` + `feeds/index.xml.builder` (RSS 2.0),
`sitemaps_controller.rb#index` + `sitemaps/index.xml.builder`, and
`robots_controller.rb#index` + `robots/index.text.erb`, served at the URLs
Rails serves them (`/feed`, `/feed.xml`, `/sitemap`, `/sitemap.xml`,
`/robots`, `/robots.txt` — `routes.rb:31–33`, each `get` carrying Rails'
implicit `(.:format)` suffix), through the API ADR 0012 decided for #118.

**No blocker remains and no ADR is missing.** This plan was first written
on 2026-11-06, when ADR 0012 was accepted but unimplemented, and opened
with a STOP. It was amended on 2026-11-09 against the merged code; every
ADR-0012-dependent spelling below was re-read from source or probed with
the real compiler and runtime, not carried over from the ADR.

**Prerequisite landed (the facts the port stands on).** #173 is CLOSED;
PRs #174 (runtime), #175 (compiler), #176 (plugin, fixtures, skill) and
#177 (recovery merge of B and C) are on cumulus `origin/master` =
`ab0a4be`. Verified there:

- **Types.** `app/views/feeds/index.rss` → `struct FeedsIndex: XMLTemplate`
  with `static let mediaType: XMLMediaType = .rss`; `sitemaps/index.xml` →
  `SitemapsIndex: XMLTemplate`, `.xml`; `robots/index.txt` →
  `RobotsIndex: TextTemplate` (`Sources/CumulusTemplates/TemplateFormat.swift`,
  `TemplateTypeName.swift`). Generated files are type-named
  (`FeedsIndex.swift`, ADR 0020) — ADR 0012's `feeds/index.rss.swift`
  sentence is superseded.
- **Controller.** `Controller.render(_:status:)` has two new overloads
  picked by the template's protocol, no `as:`:
  `render<Document: XMLTemplate>(_ document: Document, status: HTTPStatus = .ok) -> RenderedXML<Document>`
  (`Sources/CumulusCore/RenderedXML.swift`) and the `TextTemplate` twin
  returning `RenderedText<Document>` (`RenderedText.swift`). Both are
  `AsyncResponseEncodable`, so an action still returns
  `some AsyncResponseEncodable`.
- **Content types, exact header strings:**
  `application/rss+xml; charset=utf-8`, `application/xml; charset=utf-8`,
  `text/plain; charset=utf-8`.
- **Test helpers.** `XMLTemplate.renderedXML(context:)` and
  `TextTemplate.renderedText(context:)` return the response's exact bytes
  as a `String`; `context` defaults to `RenderContext()`.
- **Whitespace** (`Sources/CumulusTemplates/LineTrimmer.swift`, non-HTML
  formats only): the line break ending the `@template(…)` line is not
  output, so `<?xml` on line 2 is byte 0; a line holding only directive
  syntax (`@if … {`, `} @else {`, `@for … {`, `}`, …) vanishes with its
  indentation and exactly one line break; a line holding `{ x }` stays;
  blank lines and the file's final newline stay; CRLF trims the same way.
- **Escaping.** `XMLBuffer.text` is the HTML five-entity escaper
  (`& < > " '` → `&amp; &lt; &gt; &quot; &#39;`). `SafeHTML` has no
  overload and is not `CustomStringConvertible`, so `{ post.bodyHTML }` in
  a `.rss` does not compile (pinned by the `view-safehtml-into-xml-buffer`
  compile-fail fixture, green on 6.4 and 6.2); `{ post.bodyHTML.value }`
  escapes. `TextBuffer.text` is verbatim.
- **HTML-only refusals.** Components (any capitalised tag in `.xml`/`.rss`),
  `@layout`, `@children`, `@slot`/`@fill`, `Slot` props, and any non-HTML
  file under `components/` or `layouts/` are compiler errors. `{ }` inside
  `<?xml …?>` is an error (write the prolog literally). The Prose feed and
  sitemap need none of these: every element name they use (`rss`,
  `channel`, `atom:link`, `content:encoded`, `pubDate`, `dc:creator`,
  `urlset`, `lastmod`, `changefreq`, …) starts lower-case, and neither
  document has a layout or partial.
- **Plugin** (`Plugins/CumulusTemplatePlugin/Plugin.swift`): compiles
  `.html`, `.xml`, `.rss`, `.txt` under the first `views/` directory of
  the target, matched by exact lower-case extension (`index.RSS` is never
  compiled); a non-HTML file with no `views/` ancestor is skipped
  silently; two views naming one type (`feeds/index.html` +
  `feeds/index.rss`) fail the build naming both files.
- **Probed for this plan (2026-11-09).** The three templates written out
  in Files to Touch were compiled with this tree's
  `cumulus-template-compiler` (exit 0, no diagnostic) and rendered against
  the real `CumulusView` with stand-in models; the bodies quoted in Test
  Strategy are that render's output, byte for byte. The `rfc822`
  formatter spelling and the `XMLParser` helper were run on macOS (6.4)
  and in `swift:6.2-noble` (6.2.4) with identical output.

**Where the work lands.** prose-swift (`origin
https://github.com/nwwatson/prose-swift.git`), per its CLAUDE.md and the
#123–#125 precedent: the tree is never regenerated, framework gaps are
filed in cumulus and never worked around, app-side *types* the compiler
needs are fine with a `cumulus#N` citation (`PostPageCard`, `AuthorCard`),
and the ledger stays in cumulus `docs/issues/m1/README.md`. State on
2026-11-09: the local clone is clean on
`issue-125-authors-categories-tags-pages` at `7fdaa36`; `origin/master` is
`d33f4cd` (the merge of PR #6, same tree). **The main cumulus checkout
(`/Users/nicholaswatson/Projects/full-stack-vapor/cumulus`, the port's
`.package(name: "cumulus", path: "../cumulus")` dependency — not this
worktree) is on `master` at `679720c`, which predates #173; it must be
pulled to `ab0a4be` or later before the port can build** (step 0).

**prose-swift needs no manifest change to pick the templates up.** Its
`App` target is `path: "app"` with the plugin already attached
(`Package.swift`), so `app/views/feeds/index.rss` is view path
`feeds/index.rss`. Checked: no `feeds/`, `sitemaps/` or `robots/`
directory exists under `app/views` (no stem collision — `FeedsIndex`,
`SitemapsIndex`, `RobotsIndex` are unclaimed); no `.txt`/`.xml`/`.rss`
file exists anywhere under `app/` or `Tests/` (so no stray file becomes a
template or a SwiftPM "unhandled file" warning); `public/robots.txt` is
outside the target and invisible to the plugin — its problem is
`FileMiddleware`, below. `cumulus dev` watches all of `app/` with no
extension filter (`Sources/cumulus/Dev/FileSnapshot.swift:23`), so editing
a `.rss` rebuilds.

**Decisions this plan records (the issue left them open; put them in the
PR body). Each was re-checked on 2026-11-09 and still holds:**

1. **Base URL: keep `Current.baseURL`, request-derived. No `SITE_URL`
   env, no `SiteSetting` field, no boot-time check.** The issue's premise
   ("Prose uses `APP_HOST`") is wrong for these three views: Rails'
   `root_url`/`post_url`/`feed_url`/`sitemap_url` in a controller-rendered
   template take host, port and protocol from the request
   (`ActionController::UrlFor#url_options` → `request.host` etc.), i.e.
   `request.base_url`. `APP_HOST` in Prose is only
   `action_mailer.default_url_options` (`config/environments/
   production.rb:59`), SMTP domain (`:69`) and `config.hosts` host
   authorisation (`:91–92`) — mailers are M4, host authorisation is #127's
   deploy concern. #123 already decided and shipped exactly the Rails
   behaviour (`app/filters/LoadSiteContext.swift:19–26`: `X-Forwarded-
   Proto` + `Host`, else `http://localhost`; still so on `d33f4cd`), and
   every canonical/OG/JSON-LD URL on the HTML pages uses it; a second
   origin source for the feed would let the feed's `<link>` disagree with
   the page's `<link rel="canonical">`. The #123 hand-off comment on issue
   #126 says the same. Consequence: the AC bullet "a missing base URL
   fails boot with a message naming the variable" is **dropped** as
   not-Prose behaviour; its replacement is "every absolute URL in all
   three documents is `Current.baseURL.value + path`", pinned under `Host:
   prose.test` and once under `X-Forwarded-Proto: https`. If a reviewer
   wants a hard failure for a missing `Host`, that is a change to
   `LoadSiteContext` affecting every page, i.e. a separate issue.
2. **`<language>` stays the literal `en`.** `SiteSetting.locale` was
   deliberately not ported (`app/models/SiteSetting.swift:8–9`: "no
   i18n"); keep Rails' hard-coded value (`index.xml.builder:11`) and note
   it.
3. **Routes: six literals, three controllers.** Rails serves each document
   at the bare name and with its format suffix. `Routes.feed` stays
   `Get("feed.xml", …)` (`routes.swift:18`; the layout's `<link
   rel="alternate">`, `layouts/public.html:31`, and Rails'
   `feed_path(format: :xml)` both point there; it is the `atom:link
   rel="self"` href, `feed_url(format: :xml)`); add `Routes.sitemap =
   Get("sitemap.xml", …)` (the robots `Sitemap:` line is
   `sitemap_url(format: :xml)`); and body-only `Get("feed", …)`,
   `Get("sitemap", …)`, `Get("robots", …)`, `Get("robots.txt", …)`. ADR
   0012 "URLs are literal routes" asks for exactly this; nothing in #173
   registers a route.
4. **The feed template takes an app-side item type** (`FeedItem`, below)
   because a `@template` line cannot name `ObjectID` (cumulus#166, still
   OPEN — the ADR sketch's `[ObjectID: Identity]` does not compile;
   #123–#125 used `PostPageCard`/`AuthorCard` for the same reason, same
   citation).
5. **Author pages stay out of the sitemap** (Rails omits them —
   `sitemaps_controller.rb` loads posts, pages, categories, tags only;
   parity). Noted as a candidate in the PR body, not added.
6. **`Category.all` / `Tag.all` order is natural order** (Rails `all` on
   SQLite is rowid order — neither model has a `default_scope`; Mongo
   natural order is insertion order for a never-deleted collection).
   Seeded-matrix tests assert membership, not position, for those two
   groups.
7. **The feed is `application/rss+xml`, where Rails serves
   `application/xml`** (a side effect of `defaults: { format: :xml }`).
   This is the issue's criterion and ADR 0012's recorded divergence 4, not
   a port choice; say so in the controller's doc comment.

**What the Rails source actually does** (read, not summarised):

- `feeds_controller.rb:3` — `Post.live.by_publication_date.includes(…)
  .limit(20)`; `feeds/index.xml.builder` — `xml.instruct!` (Builder prints
  `<?xml version="1.0" encoding="UTF-8"?>`), `<rss version="2.0"
  xmlns:atom xmlns:content xmlns:dc>`, `<channel>`: `title` = `site_name`,
  `description` = `site_description` (printed even when empty), `link` =
  `root_url` (**with trailing slash**: `http://host/`), `atom:link
  href=feed_url(format: :xml) rel="self" type="application/rss+xml"`,
  `language` `en`; per post: `title`, `description` =
  `post.seo_description` **only if present** (`post.rb:30`:
  `meta_description.presence || subtitle.presence || plain.truncate(155)` —
  the port's `Post.seoDescription` (`Post+View.swift:8–12`) is the same
  chain and returns `String`, empty only when the body is blank; so the
  `@if` is on `!isEmpty`), `content:encoded` = `post.content.to_s` (the
  rendered Action Text HTML, which the export's `bodyHTML` already is,
  `.trix-content` wrapper included; Builder escapes it as text, and so
  does `{ ….bodyHTML.value }`), `pubDate` = `published_at.rfc822`
  (TimeWithZone, UTC: `Fri, 05 Jan 2024 10:00:07 +0000` — verified with
  ActiveSupport 2026-11-06; bare Ruby `Time#rfc2822` would print `-0000`,
  Rails does not), `link` and `guid` = `post_url` (`http://host/posts/
  <slug>`, no `isPermaLink` attribute), `dc:creator` =
  `post.user.display_name` = `identity.name` (`user.rb:25`), `category` =
  category name when present, then one `category` per tag in `post.tags`
  order (the join order; the port's `tagIDs` order). Builder runs with
  `indent: 2`, so the Rails document is one element per line, two spaces
  per level, no blank lines.
- `sitemaps_controller.rb` — `Post.live.by_publication_date` (no limit),
  `Page.live`, `Category.all`, `Tag.all`; `sitemaps/index.xml.builder` —
  `<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">`; root
  (`root_url`, `daily`, `1.0`); pages (`page_url(slug)`, `lastmod` =
  `updated_at.iso8601` → `2024-01-05T10:00:07Z`, `monthly`, `0.5`); posts
  (`post_url`, `lastmod`, `weekly`, `0.8`); categories (`category_url`,
  `weekly`, `0.6`, **no lastmod**); tags (`tag_url`, `weekly`, `0.5`, no
  lastmod). Element order inside `<url>`: `loc`, `lastmod`, `changefreq`,
  `priority`. Document order: root, pages, posts, categories, tags.
- `robots_controller.rb` — `SiteSetting.current.block_crawlers?`;
  `robots/index.text.erb` — `User-agent: *`, then `Disallow: /` or
  `Allow: /` + `Disallow: /admin/` + `Disallow: /mcp`, a blank line, then
  `Sitemap: <sitemap_url(format: :xml)>` (`http://host/sitemap.xml`) and a
  final newline. Erubi's trim drops the four `<% %>` lines; `LineTrimmer`
  drops the same four when the template is written with `@if … {`,
  `} @else {`, `}` in their place, so the port's body is Rails' byte for
  byte (probed: see `robotsBodyBothBranches`).
- The export (`Tests/AppTests/Fixtures/prose-export/`) has site
  "Sample Prose" / "A sample publication"; one live post (`hello-swift`,
  "Hello, Swift", subtitle "A first post", no meta description, published
  `2025-03-14T15:09:26.535Z`, updated `2025-03-14T15:09:26.999Z`, category
  Technology, tags `[1, 2]` = Swift, Ruby on Rails, author Ada Author),
  one scheduled-2030 members-only post and one draft; one live page
  (`about`, updated `2025-01-10T12:00:00.000Z`); categories Technology,
  Design; tags Swift (`swift`), Ruby on Rails (`ruby-on-rails`).

**Where the issue body is stale (plan against the right column):**

| Issue body | Reality |
|---|---|
| `render(…, as: .rss)` / `as: .xml` / `as: .plainText` | No `as:` exists. The extension (`.rss`, `.xml`, `.txt`) fixes the type and `render(_:status:)` is overloaded by protocol (`RenderedXML.swift`, `RenderedText.swift`). |
| `Identity.byID(ids, on:)` | Does not exist: `Identity.where(.in(\.id, ids)).all(on:).byID()`. |
| `Current.site.blockCrawlers`, `Current.site.baseURL` | `Current.site.value.blockCrawlers`; `Current.baseURL.value` (request-derived, decision 1). |
| `Post.byPublicationDate.limit(20)` | Correct as written (`Post.swift:64`, already `live`-scoped). |
| "byte-compared to 18's pinned fixture" | #173's pinned fixtures are deliberately Prose-agnostic (`Sources/CumulusFixtures/views/{feeds/notes.rss,sitemaps/notes.xml,robots/index.txt}` over the fixture's `Note`); they prove the mechanism. The Prose bytes are pinned in prose-swift over the sample export (Test Strategy). |
| `GET /sitemap` is `application/xml` | `application/xml; charset=utf-8` (pin with charset). |
| "`cumulus new`'s static `public/robots.txt` … removed" | Correct: prose-swift `public/robots.txt` still exists on `d33f4cd` (the generator's two-line stub: a `robotstxt.org` comment and `User-agent: *`) and `FileMiddleware` is registered before the routes (`configure.swift:35–38`), so it would shadow `/robots.txt`. Delete it. |
| "`/feed`" is the subscriber URL | The layout links `/feed.xml` (`layouts/public.html:31`, as Rails' `feed_path(format: :xml)`); both are served (decision 3). |

## Milestone

**M1 — Public Prose, read-only** (PRD §5: "feeds/sitemap/robots" on epic
#18; accept: "prose-swift serves the real blog content read-only"). The
pulling need is `prose-rails/app/controllers/{feeds,sitemaps,robots}_
controller.rb` with their three views — the last public routes before
#127's demo, and the reason ADR 0012 exists. Ledger: `docs/issues/m1/
README.md` line 115, `- [ ] #126 — port-feed-sitemap-robots` — tick it in
the one cumulus commit that carries this plan (the #123–#125 convention;
nothing under `Sources/` changes for the port itself). #173 is already
ticked (line 139); no new box is needed unless the port files a gap. The
cumulus PR must not merge before the prose-swift PR does.

## ADR Coverage

**No new app-developer-facing API in this issue; every surface the port
writes against is in an accepted, implemented record. Nothing needs
`/design-api`.**

- ADR 0012 (accepted; implemented by #173) — `.rss`/`.xml`/`.txt`
  templates, `XMLTemplate`/`TextTemplate`, `XMLBuffer.text` escaping via
  the five-entity HTML escaper, `SafeHTML` unwrapped by `.value`,
  `render(_:status:)` → `RenderedXML`/`RenderedText`, the three content
  types with `charset=utf-8`, the two whitespace rules, the HTML-only
  refusals, `renderedXML()`/`renderedText()` for pure tests, "URLs are
  literal routes", the `application/rss+xml` divergence, and the explicit
  "not provided": `Date.rfc822` is app code with an `en_US_POSIX`
  formatter. The app-facing summary is the "Non-HTML templates (ADR 0012)"
  section of `.claude/skills/cumulus-conventions/SKILL.md`.
- ADR 0020 — type-named outputs (`FeedsIndex.swift`); with ADR 0012's
  extension stripping it is why `feeds/index.html` could not coexist with
  `feeds/index.rss`.
- ADR 0010 — `Get(pattern, action)` collection form
  (`Sources/CumulusCore/Routing/Get.swift:53–57`, `some
  AsyncResponseEncodable`), `path()` on a `static let` route value (§7;
  `Routes.root.path()`, `Routes.feed.path()`, `Routes.sitemap.path()`,
  `Routes.posts.path(slug)`, `Routes.categories.path(slug)`,
  `Routes.tags.path(slug)`, `Routes.page.path(slug)`), §3
  literal-beats-parameter (why `/feed`, `/sitemap`, `/robots` stop being
  page slugs), §4 `Group(before: LoadSiteContext())` filling `Current`.
  §7 deferred the origin to #118; ADR 0012 sketches `site.baseURL` but
  defines no API for it — decision 1 (app-side `Current.baseURL`, #123)
  stands; not framework API, no ADR.
- ADR 0013 — `Post.live`/`byPublicationDate`, `Page.live`, `limit`,
  `all`, `where(.in(\.id, …))`, `byID()`, `req.db`; §11 `insert(on:)` in
  tests.
- ADR 0006 — `Controller`, `some AsyncResponseEncodable`.
- ADR 0007 — view path → type name (`feeds/index.rss` → `FeedsIndex`).
- ADR 0002 / 0005 — `@if`, `@if let`, `@for`, `{ }` in attribute values
  (`href="{ baseURL }{ Routes.feed.path() }"`).
- ADR 0011, 0016, 0019 — not touched.

Open `needs-adr` gaps avoided by construction: #166 (no `ObjectID`/`Date`
in a `@template` line — `FeedItem` carries the resolved names; `Date`
members are only *called* inside `{ }`, as `posts/show.html:23` already
does), #168 (each action renders exactly one template, so `some` works
under `Get`), #165 (no `<style>`).

## Files to Touch

All paths are under `/Users/nicholaswatson/Projects/full-stack-vapor/
prose-swift` unless marked **cumulus**.

**Routes and controllers**

- `app/config/routes.swift` — add `static let sitemap = Get("sitemap.xml",
  SitemapsController.index)`; in `body`, after `feed`: `Get("feed",
  FeedsController.index)`, `sitemap`, `Get("sitemap",
  SitemapsController.index)`, `Get("robots.txt", RobotsController.index)`,
  `Get("robots", RobotsController.index)`; doc comment on the group:
  "Rails `get "feed"` with `defaults: { format: :xml }` answers `/feed` and
  `/feed.xml`; Cumulus has no `(.:format)`, so each URL is a literal (ADR
  0012)". `page` stays last.
- `app/controllers/FeedsController.swift` — replace the placeholder
  (`-> Response`, `throw Abort(.notFound)  // TODO(#126)`): `index(_:) ->
  some AsyncResponseEncodable`; `let db = req.db`; `posts = Post.
  byPublicationDate.limit(20).all(on: db)`; authors `Identity.where(.in(
  \.id, posts.map(\.authorID))).all(on: db).byID()`; categories over
  `compactMap(\.categoryID)`; tags over `flatMap(\.tagIDs)`; `render(
  FeedsIndex(site: Current.site.value, baseURL: Current.baseURL.value,
  items: FeedItem.items(posts:authors:categories:tags:)))` (a
  `RenderedXML<FeedsIndex>`). Doc comment cites `feeds_controller.rb:3`,
  the no-write fact and decision 7.
- `app/controllers/SitemapsController.swift` (new) — `Post.
  byPublicationDate.all`, `Page.live.all`, `Category.all`, `Tag.all` (four
  independent reads — sequential `await` is fine), `render(SitemapsIndex(
  baseURL:, pages:, posts:, categories:, tags:))`.
- `app/controllers/RobotsController.swift` (new) — `render(RobotsIndex(
  blockCrawlers: Current.site.value.blockCrawlers, sitemapURL:
  Current.baseURL.value + Routes.sitemap.path().description))` (a
  `RenderedText<RobotsIndex>`; `RoutePath` is `CustomStringConvertible`
  with a public `description`, `Sources/CumulusCore/Routing/
  RoutePath.swift:8–10`). No database read of its own.

**Helpers and models**

- `app/helpers/FeedItem.swift` (new) — `struct FeedItem: Sendable { let
  post: Post; let authorName: String; let categoryName: String?; let
  tagNames: [String] }` + `static func items(posts:authors:categories:
  tags:) -> [FeedItem]`: skips a post whose author is missing (the
  importer's contract, as `PostPageCard.cards` does); `tagNames` in
  `post.tagIDs` order, dropping unknown ids. Doc comment: the cumulus#166
  workaround in `PostPageCard`'s exact wording.
- `app/helpers/Date+Prose.swift` — add `var rfc822: String`, in
  `longDate`'s style. Verified spelling (macOS 6.4 and Linux 6.2.4 both
  print `Fri, 05 Jan 2024 10:00:07 +0000`; fractional seconds are
  truncated, `…:26.535` → `:26`):

  ```swift
  formatted(
      Date.VerbatimFormatStyle(
          format:
              "\(weekday: .abbreviated), \(day: .twoDigits) \(month: .abbreviated) \(year: .defaultDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits) +0000",
          locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt,
          calendar: Calendar(identifier: .gregorian)))
  ```

  The literal ` +0000` is exact because the zone is pinned to GMT. Doc
  comment: Rails `TimeWithZone#rfc822` in UTC, with the `-0000` caveat for
  bare Ruby `Time`. `iso8601` already exists (`formatted(.iso8601)`) and
  is the sitemap's `lastmod`; it truncates too (`…:26.999Z` → `…:26Z`,
  both platforms), as Rails' `iso8601` does.

**Views (ADR 0012 formats).** These three files were compiled and rendered
as written here; keep `@template(…)` on line 1 and the prolog on line 2,
keep every directive on a line of its own, and end each file with one
newline. Do not put a comment in them (`<!-- -->` ships in the output).

- `app/views/feeds/index.rss` (new) → `FeedsIndex`:

  ```
  @template(site: SiteSetting, baseURL: String, items: [FeedItem])
  <?xml version="1.0" encoding="UTF-8"?>
  <rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/">
    <channel>
      <title>{ site.name }</title>
      <description>{ site.description }</description>
      <link>{ baseURL }{ Routes.root.path() }</link>
      <atom:link href="{ baseURL }{ Routes.feed.path() }" rel="self" type="application/rss+xml"/>
      <language>en</language>
      @for item in items {
      <item>
        <title>{ item.post.title }</title>
        @if !item.post.seoDescription.isEmpty {
        <description>{ item.post.seoDescription }</description>
        }
        <content:encoded>{ item.post.bodyHTML.value }</content:encoded>
        <pubDate>{ item.post.publishedAt?.rfc822 }</pubDate>
        <link>{ baseURL }{ Routes.posts.path(item.post.slug) }</link>
        <guid>{ baseURL }{ Routes.posts.path(item.post.slug) }</guid>
        <dc:creator>{ item.authorName }</dc:creator>
        @if let categoryName = item.categoryName {
        <category>{ categoryName }</category>
        }
        @for name in item.tagNames {
        <category>{ name }</category>
        }
      </item>
      }
    </channel>
  </rss>
  ```

  `Routes.root.path()` is `/`, which supplies Rails' trailing slash. The
  directive lines vanish with their indentation, so the output is Rails'
  Builder shape (one element per line, two-space levels, no blank lines).
- `app/views/sitemaps/index.xml` (new) → `SitemapsIndex`:
  `@template(baseURL: String, pages: [Page], posts: [Post], categories:
  [Category], tags: [Tag])`, the prolog, `<urlset
  xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">`, then at two-space
  indent a literal root `<url>` (`<loc>{ baseURL }{ Routes.root.path()
  }</loc>`, `<changefreq>daily</changefreq>`, `<priority>1.0</priority>`)
  followed by four blocks of the shape

  ```
    @for page in pages {
    <url>
      <loc>{ baseURL }{ Routes.page.path(page.slug) }</loc>
      <lastmod>{ page.updatedAt.iso8601 }</lastmod>
      <changefreq>monthly</changefreq>
      <priority>0.5</priority>
    </url>
    }
  ```

  for pages (`monthly`, `0.5`), posts (`Routes.posts.path(post.slug)`,
  `post.updatedAt.iso8601`, `weekly`, `0.8`), categories
  (`Routes.categories.path(category.slug)`, **no `<lastmod>` line**,
  `weekly`, `0.6`) and tags (`Routes.tags.path(tag.slug)`, no `<lastmod>`,
  `weekly`, `0.5`), then `</urlset>`. Priorities are literals.
- `app/views/robots/index.txt` (new) → `RobotsIndex`:

  ```
  @template(blockCrawlers: Bool, sitemapURL: String)
  User-agent: *
  @if blockCrawlers {
  Disallow: /
  } @else {
  Allow: /
  Disallow: /admin/
  Disallow: /mcp
  }

  Sitemap: { sitemapURL }
  ```

  (The cumulus fixture's `robots/index.txt` and the skill's sample omit
  `Disallow: /mcp`; Prose has it.)
- `public/robots.txt` — **delete** (the generator's stub; it would be served
  by `FileMiddleware` ahead of the route).

**Tests (`Tests/AppTests`)**

- `Support/Fixtures.swift` — `page(...)` gains `updatedAt: Date = Date()`
  (the sitemap pins `lastmod`; today it hard-codes `Date()`, `:56`);
  `post(...)` already has it. `siteSetting(...)` (`:77–87`) hard-codes
  `description: ""` and `blockCrawlers: false` — add `description: String
  = ""` and `blockCrawlers: Bool = false` parameters (existing call sites
  keep compiling).
- `Support/HTTP.swift` — `get` gains `headers: HTTPHeaders = ["Host":
  "prose.test"]` (one test sends `X-Forwarded-Proto: https`); keep the
  default so every caller compiles unchanged.
- `AppTests.swift` — delete `placeholderRoutesAre404` and its doc comment
  (`:192–209`; its only entry `/feed.xml` is now real, and its comment
  says "#126 deletes the line").
- `PagesControllerTests.swift` — `catchAllMatrixAgainstTheRealRouteTable`:
  seed `feed`, `sitemap`, `robots` with `PAGE-<slug>` titles (move `feed`
  out of the plain loop at `:93` into the `PAGE-` loop and add the other
  two); `/feed`, `/sitemap`, `/robots` are `.ok` **with the document's
  content type and no `PAGE-…`/`static-page__title` in the body** (the
  literal wins over a seeded valid slug — the #125 pattern); `/feed.xml`
  (`:115`) flips from `.notFound` to `.ok` + `application/rss+xml;
  charset=utf-8`; `/up` (`:131`) stays as is (#127); rewrite the two
  comment blocks (`:113–114`, `:126–129`) accordingly.
- `FeedTests.swift` (new) — pure pins over `renderedXML()` /
  `renderedText()`, plus the `XML.wellFormed` helper below.
- `FeedsControllerTests.swift` (new) — Mongo, database
  `prose_swift_feeds_test` (feed, sitemap, robots over HTTP; sample-export
  byte pins).

**cumulus (this repo)**

- `docs/plans/issue-126.md` — this plan (currently untracked on a #173
  branch; commit it on a fresh `issue-126-…` branch cut from
  `origin/master`).
- `docs/issues/m1/README.md` — tick line 115.
- `.claude/agent-memory/issue-planner/{MEMORY.md,project_port_page_facts.md,project_nonhtml_template_facts.md}`
  — the planner memory written while amending this plan (staged by
  explicit path, second commit on the same PR; `git status --short` must
  show exactly these three plus this plan and the ledger, and any
  reviewer-memory files the review stage adds).

No file under cumulus `Sources/`, `Plugins/` or `Tests/` changes for #126.

## Order of Operations

0. **Set up (prerequisite already merged).** Main cumulus checkout:
   `git -C ../cumulus checkout master && git -C ../cumulus pull`; confirm
   `git -C ../cumulus merge-base --is-ancestor ab0a4be HEAD` and
   `ls ../cumulus/Sources/CumulusView/XMLTemplate.swift`. prose-swift:
   `git checkout master && git pull` (expect `d33f4cd` or later), branch
   `issue-126-feed-sitemap-robots`, then `swift build` once — this
   rebuilds the plugin and compiler from the new cumulus. If a later step
   reports `cannot find 'RobotsIndex' in scope` although the `.txt`
   exists, the build is serving plugin outputs computed by the old plugin:
   `swift package clean` and rebuild before suspecting anything else.
1. `Date+Prose.swift` `rfc822` + its pure pins in `FeedTests` (Test
   Strategy). Build + test.
2. `FeedItem.swift` + pure pins.
3. Templates, smallest first: `robots/index.txt`, `sitemaps/index.xml`,
   `feeds/index.rss`, each followed by its controller (`Robots`,
   `Sitemaps`, `Feeds` — the last replaces the placeholder) so every build
   is green. On a template refusal, run the compiler directly and read the
   diagnostic: `"$(swift build --package-path ../cumulus --show-bin-path)/cumulus-template-compiler" app/views/robots/index.txt /tmp/out.swift robots/index.txt`.
   The three files compile as written above; a refusal means the file
   drifted from this plan. If the port needs a construct the compiler
   refuses, stop and file it in cumulus — never hand-build a `Response`.
4. Routes: add `sitemap` and the five body `Get`s. `grep -rn "TODO(#126)"
   app Tests` must return nothing afterwards.
5. Delete `public/robots.txt`.
6. `FeedTests` pure document pins — no Mongo needed; they catch any
   template drift from the probed bodies immediately.
7. `Fixtures.page(updatedAt:)`, `Fixtures.siteSetting(description:
   blockCrawlers:)`, `HTTP.get(headers:)`.
8. `FeedsControllerTests` (Mongo).
9. `PagesControllerTests` matrix flips; delete `AppTests.
   placeholderRoutesAre404`. `swift format --in-place --recursive app
   Tests`; `bin/check` with MongoDB up (the Mongo suites must run, not
   skip — state the count in the PR body).
10. Linux probe in a `swift:6.2-noble` container with cumulus + prose-swift
    as siblings on the container's own filesystem (`git archive` both into
    it — never a bind-mounted worktree): `swift build --build-tests`, then
    `swift test --filter FeedTests` (pure; runs without Mongo). This
    proves plugin discovery of the three lower-case extensions on a
    case-sensitive filesystem, `FoundationXML`, and the two date formats.
    `docker info` first (it was up on 2026-11-09); if the daemon is down,
    say so in the PR body as an explicit unchecked box. The ADR 0017
    "Corrupted JSON" line is harmless.
11. prose-swift PR: body lists decisions 1–7, the stale-row table, the
    `bin/check` result, the Linux probe, and the cumulus SHA it was built
    against. Comment on cumulus #127: "`/feed`, `/feed.xml`, `/sitemap`,
    `/sitemap.xml`, `/robots`, `/robots.txt` are live; the demo's parity
    check should `curl` all six and `xmllint --noout` the XML two; a
    restored `public/robots.txt` would shadow the dynamic route".
12. cumulus: branch from `origin/master`; this plan + the ledger tick, one
    commit; the agent-memory files in a second commit staged by explicit
    path; PR referencing the prose-swift PR; `bin/check` here is docs-only
    but run it and say so.

## Test Strategy

Swift Testing in prose-swift `Tests/AppTests` (its `bin/check` runs them).
Pure pins render inside `RequestScope.run { Current.site.value = …;
Current.navigation.value = []; Current.baseURL.value =
"https://example.test"; return doc.renderedXML() }` as `PostsViewTests.
render` does (the templates take `baseURL` as a prop and call only
`Routes.*.path()`, which needs no request). Mongo suites gate with
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }`, are `.serialized`, boot through
`PostsTestDatabase.withApp(database: "prose_swift_feeds_test")` (drop,
in-process `App db prepare`, one `SiteSetting`), send `Host: prose.test`,
write only with `insert(on:)`, and use whole-second fixture dates.

**Well-formedness helper** (`FeedTests.swift`, `enum XML`): Foundation's
`XMLParser` behind `#if canImport(FoundationXML) import FoundationXML
#endif`, one synchronous `static func wellFormed(_ body: String) ->
(ok: Bool, items: Int, urls: Int)` that builds the parser, sets a `final
class … : NSObject, XMLParserDelegate` counting `item` and `url` in
`didStartElement`, and returns **`parse()`'s `Bool`** as `ok`. Do not
assert on `parserDidEndDocument`: on Linux it fires even for a malformed
document (probed on 6.2.4: `<title>A & B</title>` gives `parse() == false`
on both platforms, but the end-document callback only on Linux). Include
the negative control `#expect(!XML.wellFormed("<a>A & B</a>").ok)` so the
helper cannot pass vacuously.

**`@Suite("Feed, sitemap and robots documents")` — `FeedTests.swift`
(pure):**

- `rfc822PrintsRailsUTCForm` — `Date(timeIntervalSince1970:
  1_704_448_807)` → `Fri, 05 Jan 2024 10:00:07 +0000` (two-digit day);
  `rfc822IgnoresMilliseconds` — `1_741_964_966.535` → `Fri, 14 Mar 2025
  15:09:26 +0000`.
- `feedItemsResolveNamesAndSkipMissingAuthors` — missing author skipped;
  unknown tag id dropped; `tagNames` order = `tagIDs` order; missing
  category → `nil`.
- `feedBodyForTwoPosts` — site name `Prose`, description `A publication`,
  base URL `https://example.test`; item 1: post title `B`, slug `b`,
  `metaDescription: "Meta"`, `bodyHTML` `<div class="trix-content"><p>x
  &amp; y</p></div>`, `publishedAt` 2024-01-05 10:01:07 UTC, author `Ada`,
  category `Essays`, tags `swift`, `R&D <x>`; item 2: post title
  `A & B <c>`, slug `a`, `subtitle: nil, metaDescription: nil, bodyPlain:
  ""` (so **no** `<description>`), `bodyHTML` `<p>a</p>`, `publishedAt`
  2024-01-05 10:00:07 UTC, author `Bob's "B"`, no category, no tags. The
  whole body `==` (probed; byte 0 is `<`, one final `\n`, no blank line
  anywhere):

  ```
  <?xml version="1.0" encoding="UTF-8"?>
  <rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/">
    <channel>
      <title>Prose</title>
      <description>A publication</description>
      <link>https://example.test/</link>
      <atom:link href="https://example.test/feed.xml" rel="self" type="application/rss+xml"/>
      <language>en</language>
      <item>
        <title>B</title>
        <description>Meta</description>
        <content:encoded>&lt;div class=&quot;trix-content&quot;&gt;&lt;p&gt;x &amp;amp; y&lt;/p&gt;&lt;/div&gt;</content:encoded>
        <pubDate>Fri, 05 Jan 2024 10:01:07 +0000</pubDate>
        <link>https://example.test/posts/b</link>
        <guid>https://example.test/posts/b</guid>
        <dc:creator>Ada</dc:creator>
        <category>Essays</category>
        <category>swift</category>
        <category>R&amp;D &lt;x&gt;</category>
      </item>
      <item>
        <title>A &amp; B &lt;c&gt;</title>
        <content:encoded>&lt;p&gt;a&lt;/p&gt;</content:encoded>
        <pubDate>Fri, 05 Jan 2024 10:00:07 +0000</pubDate>
        <link>https://example.test/posts/a</link>
        <guid>https://example.test/posts/a</guid>
        <dc:creator>Bob&#39;s &quot;B&quot;</dc:creator>
      </item>
    </channel>
  </rss>
  ```

  (`&amp;amp;` is correct: the HTML entity is XML text. `"` and `'` are
  escaped in element text too — one escaper for text and attributes.)
  Then `XML.wellFormed(body)` is `(true, 2, 0)` and `FeedsIndex.mediaType
  == .rss`. A second case with no items, site `P & Q` / empty description
  and `baseURL` `http://prose.test` pins `<title>P &amp; Q</title>`,
  `<description></description>`, `<link>http://prose.test/</link>`, the
  `http://prose.test/feed.xml` self link, and `</language>\n  </channel>`
  adjacent (no stray line) — proving no scheme is hard-coded.
- `sitemapBodyForEachKind` — base `https://example.test`, one page
  (`about`, `updatedAt` 2024-01-05 10:00:07 UTC), one post (`hello`, same
  `updatedAt`), one category (`essays`), one tag (`swift`). Whole body
  `==` (probed):

  ```
  <?xml version="1.0" encoding="UTF-8"?>
  <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
    <url>
      <loc>https://example.test/</loc>
      <changefreq>daily</changefreq>
      <priority>1.0</priority>
    </url>
    <url>
      <loc>https://example.test/about</loc>
      <lastmod>2024-01-05T10:00:07Z</lastmod>
      <changefreq>monthly</changefreq>
      <priority>0.5</priority>
    </url>
    <url>
      <loc>https://example.test/posts/hello</loc>
      <lastmod>2024-01-05T10:00:07Z</lastmod>
      <changefreq>weekly</changefreq>
      <priority>0.8</priority>
    </url>
    <url>
      <loc>https://example.test/categories/essays</loc>
      <changefreq>weekly</changefreq>
      <priority>0.6</priority>
    </url>
    <url>
      <loc>https://example.test/tags/swift</loc>
      <changefreq>weekly</changefreq>
      <priority>0.5</priority>
    </url>
  </urlset>
  ```

  `XML.wellFormed` → `(true, 0, 5)`; `SitemapsIndex.mediaType == .xml`.
  An empty sitemap (four empty arrays) is the prolog, `<urlset …>`, the
  root `<url>` block and `</urlset>` — pin it whole too.
- `robotsBodyBothBranches` (probed) — `blockCrawlers: true` → exactly
  `"User-agent: *\nDisallow: /\n\nSitemap: https://example.test/sitemap.xml\n"`;
  `false` → `"User-agent: *\nAllow: /\nDisallow: /admin/\nDisallow: /mcp\n\nSitemap: https://example.test/sitemap.xml\n"`.
  One blank line before `Sitemap:` (a record separator), one final
  newline, as Rails serves. A third case with `sitemapURL` ending
  `?a=1&b=2` shows the `&` verbatim (text is not escaped).

**`@Suite("Feed, sitemap and robots against MongoDB", .serialized)` —
`FeedsControllerTests.swift`, database `prose_swift_feeds_test`:**

- `feedServesTwentyNewestLivePosts` — seed 22 live posts at minute steps
  plus one draft, one scheduled-future (`publishedAt` tomorrow), one
  `membersOnly` live (Rails' feed does **not** filter visibility — `live`
  only — so it IS in the feed; pin it and say so in a comment), authors
  Ada (handle) and Bob, category, two tags. `GET /feed`: 200,
  `Content-Type` exactly `application/rss+xml; charset=utf-8`, `HTTP.count
  ("<item>")` == 20, newest first (`inOrder` over the two newest titles),
  the oldest live posts beyond 20 absent, draft and scheduled absent,
  every `<link>`/`<guid>` starts with `http://prose.test/posts/`,
  `<atom:link href="http://prose.test/feed.xml"`, body starts with
  `<?xml`, `XML.wellFormed` ok with 20 items. `GET /feed.xml`: identical
  body and content type (`==` on the two bodies).
- `feedHonoursForwardedProto` — `X-Forwarded-Proto: https` → the channel
  `<link>` is `https://prose.test/`, the self link and every item
  `<link>`/`<guid>` start `https://prose.test/`, and the body contains no
  `http://prose.test`.
- `sitemapListsLiveDocumentsOnly` — seed 2 live pages (one `updatedAt`
  pinned), 1 draft page, 1 scheduled-future page, 3 live posts, 1 draft
  post, 2 categories, 2 tags. `GET /sitemap` and `/sitemap.xml`: 200,
  exactly `application/xml; charset=utf-8`, `count("<url>")` == 1+2+3+2+2
  = 10, draft/scheduled slugs absent, the pinned `<lastmod>`,
  `<loc>http://prose.test/</loc>` first, category and tag `<loc>`s present
  (membership, not order — decision 6), no `<lastmod>` inside the
  category/tag `<url>`s (assert by slicing the body between
  `<loc>…/categories/…` and the next `</url>`), well-formed, the two
  bodies equal.
- `robotsIsDynamicAndFollowsBlockCrawlers` — default site (`blockCrawlers:
  false`): `GET /robots.txt` and `/robots` 200, exactly `text/plain;
  charset=utf-8`, body `==` the `Allow` form with `Sitemap:
  http://prose.test/sitemap.xml`, and **does not** contain `robotstxt.org`
  (the deleted stub's comment — the "served body is the dynamic one"
  criterion; `FileMiddleware` reads `public/` relative to the working
  directory, which under `swift test` is the package root, so a surviving
  stub would be served here). Second `withApp(site:
  Fixtures.siteSetting(blockCrawlers: true))`: the `Disallow: /` form.
- `sampleExportBodiesArePinned` — import the checked-in export in-process
  exactly as `ImportIntegrationTests.importsIntoAnEmptyDatabase…` does
  (its private `importer(_:export:replace:)` shape, with a temp root so
  `<public>/uploads/` is not the repo's), on this suite's database with
  the real routes booted. Feed, whole body `==`: channel `Sample Prose` /
  `A sample publication` / `http://prose.test/` / self link
  `http://prose.test/feed.xml` / `en`, then exactly one `<item>`:
  `<title>Hello, Swift</title>`, `<description>A first post</description>`
  (`seoDescription` falls to the subtitle), `<content:encoded>` holding
  the stored `bodyHTML.value` with the five entities applied
  (multi-line — its line breaks pass through verbatim; build this one
  string in the test with a five-replacement local function, `&` first,
  rather than retyping it, so the pin does not go through `XMLBuffer`),
  `<pubDate>Fri, 14 Mar 2025 15:09:26 +0000</pubDate>`, `<link>` and
  `<guid>` `http://prose.test/posts/hello-swift`, `<dc:creator>Ada
  Author</dc:creator>`, `<category>Technology</category>`,
  `<category>Swift</category>`, `<category>Ruby on Rails</category>`. The
  scheduled-2030 and draft posts are absent. Sitemap, whole body `==`:
  root; `http://prose.test/about` with `<lastmod>2025-01-10T12:00:00Z`;
  `http://prose.test/posts/hello-swift` with
  `<lastmod>2025-03-14T15:09:26Z` (the export's `.999` truncated, not
  rounded); `/categories/technology`, `/categories/design`; `/tags/swift`,
  `/tags/ruby-on-rails`. Robots: the `Allow` form. This is the "known
  output" the issue asked to compare against; it lives here because the
  cumulus fixtures are Prose-agnostic.
- `xmlSpecialCharactersAreEscapedInAllThree` — a live post titled
  `A & B <c>`, a live page titled the same, a category and a tag named
  `R&D <x>`, site name `P & Q`: feed `<title>P &amp; Q</title>`, item
  `<title>A &amp; B &lt;c&gt;</title>`, `<category>R&amp;D &lt;x&gt;
  </category>` twice; both XML documents `XML.wellFormed`; the sitemap
  prints only slugs, so assert it contains no `&` at all. Robots is text
  and carries no names — the criterion's "all three" is met by the two
  XML documents; say so in the test comment.
- `noActionWrites` — `ProseImporter.counts(on:)` before/after +
  `Equatable` re-read around the six URLs.

**Existing tests that change and why it is not a regression:**
`AppTests.placeholderRoutesAre404` is deleted — its only remaining path is
now a real route whose 200 is pinned above. `PagesControllerTests.
catchAllMatrixAgainstTheRealRouteTable` flips `/feed`, `/feed.xml` and
adds `/sitemap`, `/robots`: #125's plan said #126 flips these pins; the
rows keep proving ADR 0010 §3 at the real table, now with the literals
present. No cumulus test or golden changes for #126.

## Non-Goals

- **No framework code in this issue.** If a template is refused or a
  header differs from the three strings above, that is a cumulus bug to
  file against #173's surface — do not "unblock" the port with a
  hand-built `Response` (ADR 0012 "Rejected", prose-swift's one rule).
- **No `SITE_URL` env, no `SiteSetting.baseURL`, no boot-time check**
  (decision 1). No `X-Forwarded-Host` handling (the #123 comment defers it
  to #127's proxy decision).
- **No `SiteSetting.locale`** — `<language>en</language>` stays literal.
- **No Atom, JSON feed, per-category/per-tag/per-author feeds, sitemap
  index, image sitemap, `lastmod` on categories/tags, author URLs in the
  sitemap** (issue "Out of scope" + Rails parity). No `isPermaLink` on
  `<guid>` (Rails emits none).
- **No CDATA for `content:encoded`, no `SafeXML`, no attempt to pass
  `bodyHTML` raw.** The escaped form is what Rails' Builder emits and what
  ADR 0012 decided; feed readers decode it.
- **No capitalised XML element names and no components, layout or slots in
  the three templates** — each is a compiler error in non-HTML formats.
- **No visibility filter on the feed** — Rails' `Post.live` ignores
  `visibility`; `members_only` live posts are in the feed in Prose too.
  Do not "fix" it; pin it.
- **No `Page::RESERVED_SLUGS`** — `feed`, `sitemap`, `robots`, `up` as
  page slugs are an M2 validation; the port proves the literal wins
  instead.
- **No change to `cumulus new`'s `Sources/cumulus/AppTemplate/public/
  robots.txt`** — a generated app without a robots route needs the stub;
  only prose-swift deletes its copy.
- **No `FeedItem` reuse for `PostPageCard`** or a shared "resolved post"
  type; two one-off shapes do not earn an abstraction.
- **No `async let` fan-out** in `SitemapsController`; four sequential
  `await`s are fine.
- **No sanitising of control characters** in titles or bodies (see
  Risks); no route-name helpers beyond `Routes.sitemap` (the only new one
  a template or controller links).

## Risks

- **The main cumulus checkout is stale** (`679720c` on 2026-11-09). Built
  against it, the port fails with "cannot find type 'XMLTemplate'"-class
  errors or, worse, silently ignores the three template files. Step 0's
  ancestor check is the guard. After the pull, a build directory that
  already ran the old plugin may serve its old command list; `swift
  package clean` if a template type is missing.
- **Template drift from the probed text.** The byte pins assume the three
  files as written in Files to Touch. A directive sharing its line with
  other text is *not* trimmed (`<item>@if x {` keeps the line), a second
  blank line stays, and a missing final newline drops the last `\n`. Run
  step 6 before the Mongo suites so a drift shows as a one-line diff.
- **Exact lower-case extensions.** `index.RSS` or `Index.Txt` is never
  compiled and only surfaces as SwiftPM's "found N unhandled file(s)"
  package-loading warning (not a swiftc warning; the build still exits 0)
  followed by `cannot find 'FeedsIndex' in scope`. macOS's
  case-insensitive filesystem hides nothing here, but check the three
  names in step 10's container.
- **Stem collision.** A future `feeds/index.html`, `sitemaps/index.html`
  or `robots/index.html` fails the build naming both files (ADR 0012 +
  0020). None exists today.
- **`FoundationXML` on Linux.** `XMLParser` is in `FoundationXML` on
  Linux, not `Foundation`; the `#if canImport` guard is mandatory.
  `XMLParser` is not `Sendable` — keep parser and delegate inside the one
  synchronous helper. The delegate-callback difference is recorded in
  Test Strategy.
- **Control characters.** `XMLBuffer.text` escapes the five markup
  characters only; a C0 control character XML 1.0 forbids (e.g. `\u{0B}`
  pasted into a title) passes through and makes the document ill-formed
  (#174 review, non-blocking note 2). Builder replaces such characters;
  the port does not. The sample export has none. If #127's real export
  trips `xmllint`, that is a cumulus issue against `XMLBuffer`, not an
  app-side scrub.
- **`FileMiddleware` order.** `/robots.txt` is only dynamic if
  `public/robots.txt` is gone; a stray copy (restored by a merge, or
  written by a deploy step) silently wins. The `robotstxt.org` negative
  pin is the tripwire; #127's Dockerfile copies `public/` wholesale.
- **`Get` registering the same action twice** builds two `C()` instances
  and two handlers; there is no uniqueness check on actions, only on
  method + path (`RouteError.duplicate`, `Sources/CumulusCore/Routing/
  Cumulus+Routes.swift:127`), and the six patterns here are distinct.
  If the DSL objects to anything, it is a registration diagnostic to file,
  not to work around with a redirect.
- **Sample-export byte pins** are brittle against importer changes
  (#122's `content_html` handling, timestamp precision) and the sitemap's
  category/tag order relies on natural order after a drop + ordered
  import. They pin Prose parity, which is the point; if the order proves
  unstable, reduce only the category/tag part of that one pin to
  membership and note it. If #127's real export reveals a difference,
  re-pin and note it.
- **Suite databases.** `prose_swift_feeds_test` is new; the `.serialized`
  suite is its sole writer. Reusing `prose_swift_pages_test` would race
  with `PagesControllerTests`.
- **`Current.baseURL` defaults to `http://localhost`** when `Host` is
  absent (`LoadSiteContext.swift:24`): a feed fetched without a `Host`
  header carries `http://localhost/...` links. HTTP/1.1 clients always
  send one; the AC's "fail boot" idea is replaced by decision 1, and
  nothing here changes that default.

## Complexity Assessment

**medium — agree with the label now that the prerequisite is merged.**
The port is three one-template actions, six literal routes, one helper
type, one date format and two test suites — the same shape as #124/#125 —
with every judgement call (base URL, `language`, route set, sitemap
scope, content type) settled above and the three templates and their
expected bytes already probed against the real compiler and runtime. What
keeps it from being low is the volume of byte-exact pins, the in-process
sample-export import, the cross-repo ordering (cumulus checkout, two PRs)
and the Linux container proof.

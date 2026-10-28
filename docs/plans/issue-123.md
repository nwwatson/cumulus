# Issue #123: Port: public layout and shared components — masthead/nav/footer, theme + typography, SEO head slot, post card, page frame

## Understanding

Port `app/views/layouts/application.html.erb`, the two public post
partials (`posts/_post.html.erb`, `posts/_post_page.html.erb`), the
breadcrumb helper, the view-side theme helpers (`site_helper.rb`:
`font_stylesheet_tags`, `background_style_tag`, `dark_theme_style_tag`,
`typography_style_tag`, `theme_mode`; `meta_tags_helper.rb`:
`page_title`, `json_ld_tag`, `breadcrumb_navigation`;
`application_helper.rb`: `author_link`), the five public Stimulus
controllers, and the Tailwind/BEM stylesheets into the port repository
`/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift` — plus the
`cumulus new` template drift the port must pull by hand to render any of
it (routes DSL, request context, assets, importmap, vendored Hotwire).

**Where the work lands.** prose-swift exists (`origin
https://github.com/nwwatson/prose-swift.git`, `master` at `d5be933`,
ten commits; generated from cumulus `81374178` by #120, models by #121,
importer by #122). Its `AppTests` is the "prose-swift `AppTests`" the
issue names. Per its CLAUDE.md the tree is never regenerated: template
changes are applied by hand, and framework gaps are filed in cumulus,
never worked around in the port. The main cumulus checkout (not this
worktree) is the port's `.package(path: "../cumulus")` dependency and
must be on `master` when the port builds. This worktree is 0/0 against
`origin/master` (`1fef203`).

**What the blockers actually delivered** (all five `CLOSED`, verified on
`origin/master`), and where the issue body's spellings are stale:

| Issue body says | Delivered (file) | Use |
|---|---|---|
| `@template(title: String?, head: Slot?, …)`, `@if let head { @slot(head) }` | ADR 0009 + 0014: `head: Slot?`, `@slot(head)` emits `(head as Slot?)?.render(…)`; a bare `@slot(head)` renders nothing when unfilled (`Tests/CumulusTemplatesTests/Goldens/layout-named-slot-filled`) | bare `@slot(head)` — the `@if let` wrapper buys nothing for a `<head>` fragment |
| `Current.site.name`, `Current.navigation` | #113: `RequestLocal<Value>` read/written through `.value` (`Sources/CumulusCore/Routing/RequestLocal.swift`); `enum Current { static let site = RequestLocal<SiteSetting>() }` is app code (ADR 0010 §4; fixture at `Sources/CumulusFixtures/Current.swift`) | `Current.site.value.name`, `Current.navigation.value` |
| `context.asset("tailwind.css")` | #116 / ADR 0011 decision 1: `context.assetPath(_:)` (`Sources/CumulusView/RenderContext.swift`) | `context.assetPath("tailwind.css")` |
| `{ context.importmapTags }` | #117: `RenderContext.importmapTags: SafeHTML`, carries `data-turbo-track="reload"` | as written |
| `Paths.page(slug:)` | #112 / ADR 0010 §7: the route value is the helper — `Routes.page.path(slug)`, `Routes.root.path()`, `Routes.posts.path(post.slug)`, `Routes.posts.path().query([…])` | `Routes.*` |
| models | #121: `SiteSetting { name, description, themeMode: ThemeMode(.light/.dark/.visitorChoice), typography: Typography, colors: Colors, blockCrawlers, defaultOGImagePath }`, `Page.navigation`, `Post`, `Identity`, `Category` (`prose-swift/app/models/*.swift`). The theme *helpers* (`background_hex`, `dark_*_hex`, `google_fonts_url`, `font_family_value`) were explicitly left to #123 (#121 plan, Non-Goals) | add them here |

**The port is twenty-five template files behind** (`git diff --stat
81374178 origin/master -- Sources/cumulus/AppTemplate`). #121 and #122
both fenced this off as "#123 pulls the view/asset half, #127 the deploy
half". The view/asset half is: `app/config/routes.swift` (routes DSL),
`configure.swift` (`app.assets.configure(importmap:)`,
`app.cumulus.routes(Routes.self)`, `FileMiddleware(…, cachePolicy:
.noCache)`), `app/config/importmap.swift`, `app/javascript/**`,
`vendor/javascript/**` + `vendor/README.md`, `Package.swift`'s
`exclude: ["assets", "javascript"]`, `.gitignore` (`public/assets/`,
`app/assets/builds/*`, `!app/assets/builds/.keep`),
`app/assets/builds/.keep`, the README's Tailwind paragraph (the port's
still says `public/tailwind.css`), and the two asset tests in
`Tests/AppTests/AppTests.swift`. The deploy half (Dockerfile, compose,
`bin/docker-entrypoint`, `bin/setup` changes, `HealthController`/`/up`,
`Entrypoint` exit path, `.dockerignore`, ci.yml) stays #127's.

**What the Rails source actually says** (read, not summarised):

- `layouts/application.html.erb` — inline theme script reading
  `'<%= theme_mode %>'`; `<title>` = `content_for(:title) || site_name`;
  viewport + `apple-mobile-web-app-capable` + `application-name` +
  `mobile-web-app-capable` metas; `csrf_meta_tags`/`csp_meta_tag`;
  `yield :head`; Organization JSON-LD with `url: root_url`; three icon
  links (`/icon.png`, `/icon.svg`, apple-touch-icon); RSS alternate link
  `title="<site_name> RSS Feed" href=feed_path(format: :xml)`; the four
  style helpers; `stylesheet_link_tag :app` (four sheets, ADR 0011) +
  `javascript_importmap_tags`. Body: `<header class="masthead">` with
  title link, the theme toggle **only when `theme_mode ==
  "visitor_choice"`** (Stimulus `theme-toggle`, two inline SVGs, `aria-label
  ="Toggle dark mode"`), `<nav class="masthead__nav">` with a literal
  "Home" link then `Page.navigation` links; a `flash--notice` block;
  `<main class="layout__main">`; `<footer class="site-footer">` with
  `&copy; <year> <site_name>. All rights reserved.`
- `site_helper.rb` — `font_stylesheet_tags` returns nothing when
  `google_fonts_url` is nil, else two `preconnect` links (the second
  `crossorigin="anonymous"`) and the stylesheet link, joined by `\n`;
  `background_style_tag` = `<style>:root { --color-cream: <hex>; }</style>`;
  `dark_theme_style_tag` = one `:root.dark { … }` rule setting
  `--color-cream/--color-charcoal/--color-ink-blue` **and**
  `--color-dark-bg/--color-dark-text/--color-dark-accent` to the three dark
  hexes; `typography_style_tag` = a `:root { --font-display; --font-subtitle;
  --font-serif; --heading-font-size: Nrem; --subtitle-font-size; --body-font-size }`
  block plus three static rules (`article h1`, `.font-subtitle`,
  `.prose, .prose-comment`).
- `site_setting/typography.rb` — `google_fonts_url`: the three fonts
  `.compact.uniq`, `family=<name with spaces as +>` joined by `&`, plus
  `&display=swap`; `font_family_value(f)` = `"\"#{f}\", #{fallback}"` where
  the fallback is `FONT_CATEGORIES[f] || "serif"` → `Georgia, serif` /
  `system-ui, sans-serif` / `'Courier New', monospace`. 25 allowed fonts.
- `site_setting/appearance.rb` — `BACKGROUND_COLORS` (8 keys → hex),
  `background_hex` falls back to cream. `site_setting/dark_theme.rb` —
  `DARK_THEMES` (midnight/charcoal/ocean/forest/custom), `dark_*_hex` is the
  custom column when `dark_theme == "custom"`, else the table value, else
  midnight's. The port's `Colors` embeds `background`, `darkTheme`,
  `darkBackground`, `darkText`, `darkAccent` (#121) — the custom columns
  with midnight defaults.
- `meta_tags_helper.rb` — `page_title(t)` = `"#{t} — #{site_name}"` or
  `site_name`; `json_ld_tag(data)` = `<script type="application/ld+json">`
  + `data.to_json` (ActiveSupport escapes `<`, `>`, `&` as `<` …);
  `breadcrumb_navigation(post)` = Home link, optional category link
  (`class="text-ink-blue hover:underline"`), then
  `<span class="text-gray-600 dark:text-gray-400">title</span>`, joined by
  `" > "`. Everything else in that helper (`meta_tags_for_post`,
  `json_ld_for_post`, `json_ld_breadcrumb_list`, OG/Twitter) is #124/#125's
  fill content.
- `application_helper.rb#author_link` — `<a class="text-link">name</a>`
  to `author_path(handle)` when the handle is present, else
  `<span>name</span>`.
- `posts/_post.html.erb` — `<article class="post-card">` with
  `post-card__title` h3 → `post-card__link`, optional
  `post-card__subtitle`, `post-card__meta post-meta` row: "By" +
  author_link, `&middot;` separators, `<time datetime=iso8601>%B %-d, %Y
  </time>`, `N min read`, optional category link `text-link--category`;
  then the optional `<p class="post-card__excerpt">` with a `<mark>`-only
  sanitized `body_snippet` from `@snippets[post.id]`.
- `posts/_post_page.html.erb` — `turbo_frame_tag "posts_page_#{page}",
  target: "_top"` around the cards (each in `cache(post)` — fenced out of
  M1, ledger), then when `next_page`: a nested frame `posts_page_<next>`
  holding `<div data-infinite-scroll-target="sentinel">` with the **hidden**
  "Load more" link to `posts_path(page:, q:)` carrying
  `data-turbo-frame="posts_page_<next>"`, and
  `<div data-infinite-scroll-target="loading" class="infinite-scroll-loading">
  Loading more posts…</div>`.
- `shared/_*.html.erb` are **all admin form controls** (`custom_select`,
  `range_slider`, `tag_select`, `toggle`) — no public page renders them.
  They are M3's; the issue's "`shared/*`" is empty for M1.
- The five public controllers (`data-controller=` grep over non-admin
  views): `theme_toggle` (layout), `infinite_scroll` (posts/index),
  `toc`, `code_highlight`, `x_post_widget` (posts/show). `code_highlight`
  imports `highlight.js` from the CDN pin in `config/importmap.rb`.
- Stylesheets: `app/assets/tailwind/application.css` (`@custom-variant
  dark`, `@theme` tokens, `.dark` remap, `@import "./components/_index.css"`,
  one-off utilities), `components/_index.css` + 27 `_*.css`, and
  `app/assets/stylesheets/{application,actiontext,syntax_highlight}.css`.
  None uses `url()` (ADR 0011 survey).

**Interpretations this plan commits to (flag for the reviewer):**

1. **Two components are hand-written Swift `Template` conformances, not
   `.html` files: `JSONLD` and `ThemeStyles`.** `{ expr }` inside
   `<script>` is refused (ADR 0005; probed:
   `cumulus-template-compiler` on `<script type="application/ld+json">{ json }</script>`
   exits 1 with `interpolationInScript`), and ADR 0009 says in so many
   words that "the `JSONLD` component stays #123's work … this record does
   not reopen that". `<style>` is worse — see gap 1 below. `Template` is
   a public protocol (`Sources/CumulusView/Template.swift`) and a
   component call compiles to `JSONLD(data: …).render(into: &buffer,
   context: context)`, so a Swift struct with that shape is invoked as
   `<JSONLD data={ … } />` like any other component. This is the typed
   form of a Rails helper that returns `html_safe` markup — the trust
   lives in one `SafeHTML(trusted:)` per struct, with a comment proving
   why the input cannot carry markup (JSON with `<>&` escaped; CSS values
   allow-listed). It is app code using framework API as designed, not a
   workaround.
2. **Placeholder controllers.** The masthead links `Routes.root` and
   `Routes.page`; the post card links `Routes.posts`, `Routes.authors`,
   `Routes.categories`; the page frame links `Routes.posts.path()`; the
   layout links `Routes.feed`. ADR 0010 §7 makes a helper a method on a
   route value, and a route value needs a real action reference. The
   controllers behind those routes are #124 (posts), #125 (authors,
   categories, pages catch-all) and #126 (feed). This plan writes the
   `Routes` table exactly as ADR 0010 spells it and gives each
   not-yet-ported action a one-line body `throw Abort(.notFound)` marked
   `// TODO(#124)` (etc.). The alternative — components taking path
   strings as props — would reshape every component to dodge a sibling
   issue; the placeholders are deleted by the issues that own them.
3. **Absolute URLs come from the request, as in Rails.** ADR 0010 §7
   deferred the origin to #118; ADR 0012 then sketched `site.baseURL` /
   `Current.site.baseURL` without deciding anything, and no model has that
   field (#121 dropped it, correctly). Rails' `root_url` is
   `request.base_url` (`X-Forwarded-Proto`/scheme + `Host`). The filter
   computes exactly that into `Current.baseURL` (app code reading Vapor's
   request, the same surface `req.query[…]` is). No framework API, no ADR;
   #126 gets the same answer by an issue comment (step 15).
4. **`theme_mode` raw values.** `SiteSetting.ThemeMode` (#121) stores
   `light`/`dark`/`visitorChoice`. The inline script is copied with its
   string literals changed to those raw values and reads
   `document.documentElement.dataset.themeMode` (the skill's prescribed
   port of `var mode = '<%= theme_mode %>'`). The importer (#122) already
   maps Rails' `visitor_choice` to `.visitorChoice`.
5. **Home page as the end-to-end proof.** Rails' root is `posts#index`
   (#124). Until then `pages/home.html` switches to
   `@layout(Layouts.Public(title: nil))` so `GET /` runs the real filter →
   layout → importmap path; `layouts/application.html` is deleted (ADR
   0011: "M1 has one layout family"). #124 re-points `Root` and deletes
   the home page.

**Framework gaps found (CLAUDE.md prime directive 3 — filed before any
workaround; step 1 below):**

- **Gap 1 — `{ expr }` inside `<style>` is HTML-escaped, but a browser
  never entity-decodes RAWTEXT.** Probed with the real compiler:
  `<style>:root \{ --font-display: { font }; \}</style>` compiles and emits
  `buffer.text(font)`, so `"Playfair Display", Georgia, serif` renders as
  `&quot;Playfair Display&quot;, Georgia, serif` — invalid CSS, silently.
  ADR 0005 decided only *where* `{ }` is refused and is silent on
  escaping in `<style>`; ADR 0008 records the verdict as *plain*. Either
  `<style>` should be refused like `<script>` (with the remedy "a `style=`
  attribute, which is entity-decoded, or a Swift `Template`") or escaped
  for CSS. That is an extends-0005 decision: `kind:gap`, `area:templates`,
  `needs-adr`, M1 (this layout is the pulling need), with the probe
  transcript above as the body. **Not blocking**: `ThemeStyles` is a
  Swift `Template` for the same reason `JSONLD` is, so no port template
  interpolates inside `<style>`. Also learned on the way, worth a line in
  the skill under a follow-up but not here: CSS braces inside a template
  must be written `\{ \}` or the lexer reads them as an interpolation.
- **Not a gap, but a documentation inconsistency**: ADR 0012's
  `site.baseURL` / `Current.site.blockCrawlers` spellings do not exist
  (interpretation 3). Named in the PR body and in the #126 comment; no
  ADR is edited (docs/adr/README.md).
- **#139** (`Predicate`/`SortOrder` ambiguous under `import Vapor`) is
  not hit: `LoadSiteContext.swift` imports Vapor and CumulusData but names
  neither type; the scopes it calls are declared in the model files.

## Milestone

**M1 — Public Prose, read-only** (PRD §5: "layouts/components for public
pages, assets + Tailwind"). The pulling need is
`prose-rails/app/views/layouts/application.html.erb`, which every M1 public
page (#124, #125) renders through, and `posts/_post.html.erb` +
`posts/_post_page.html.erb`, which `/` renders (#124). Ledger:
`docs/issues/m1/README.md` line 112, `- [ ] #123 —
port-public-layout-and-components`; tick it in the cumulus PR. The port's
CLAUDE.md says the ledger lives in cumulus.

## ADR Coverage

**No new framework API surface.** Everything the port writes is app code
against accepted records:

- ADR 0009 + 0014 — `head: Slot?` / `@slot(head)` (the layout), `@fill`
  (#124/#125, not here).
- ADR 0010 — `Routes: RouteDefinition`, `Group(before:)`, `BeforeFilter`,
  `RequestLocal`/`RequestScope`, path helpers; §7's "absolute URLs wait on
  #118" is resolved app-side (interpretation 3).
- ADR 0011 — `context.assetPath`, `context.importmapTags`, `Importmap`
  literal, load paths, vendored Hotwire, `App assets build`.
- ADR 0002 / 0005 / 0008 — template syntax, where `{ }` and `@children`
  are refused; the inline theme script and the `data-theme-mode`
  attribute follow 0005's own remedy.
- ADR 0007 — `layouts/public.html` → `Layouts.Public`,
  `components/post_card.html` → `PostCard`, `components/post_page.html`
  → `PostPage`, `components/masthead.html` → `Masthead`, etc.
- ADR 0013 — the model reads (`SiteSetting.single(on:)`,
  `Page.navigation.all(on:)`), `insert(on:)` in tests (ADR 0013 §11, #161).
- ADR 0006 — `Controller`, `render(_:)`.

**Gap 1 needs `/design-api`** (an extends-0005 record) but does **not**
stop this pipeline: the plan hits it only by probe, and the port never
interpolates inside `<style>`. It is filed in step 1 and added to the M1
follow-ups box list; the fix is not this issue's.

## Files to Touch

All paths under `/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift`
unless marked **cumulus**.

Template drift pulled by hand (byte-for-byte from
`Sources/cumulus/AppTemplate` on cumulus `master`, with `__APP_NAME__`-style
placeholders already resolved in the port):

- `Package.swift` — `exclude: ["assets", "javascript"]` on the `App`
  target (SwiftPM warns about unhandled `.js` otherwise).
- `.gitignore` — add `public/assets/`, `app/assets/builds/*`,
  `!app/assets/builds/.keep`; drop the stale `public/tailwind.css`.
- `app/assets/builds/.keep` — new (Tailwind's output directory).
- `app/config/configure.swift` — `import CumulusCore`; after the models
  line: `try app.assets.configure(importmap: importmap)`; the
  `FileMiddleware` gains `cachePolicy: .noCache`; `try routes(app)` →
  `try app.cumulus.routes(Routes.self)`; keep `ImportCommand` registration.
- `app/config/importmap.swift` — new: the template's five pins plus
  `.pin("highlight.js", url: "https://cdn.jsdelivr.net/npm/@highlightjs/cdn-assets@11.11.1/es/highlight.min.js", preload: false)`
  (Prose's `config/importmap.rb`; `code_highlight_controller.js` imports
  it). No `lexxy`, `activestorage`, `actioncable`, `turbo-rails` pins.
- `app/javascript/application.js` — new: `import "@hotwired/turbo"` +
  `import "controllers"` (Prose's file minus `turbo-rails` and `lexxy`).
- `app/javascript/controllers/application.js`, `index.js` — new, Prose's
  files verbatim (identical to the template's).
- `vendor/javascript/{turbo.min.js,stimulus.min.js,stimulus-loading.js}`,
  `vendor/README.md` — new, copied from the template (Turbo 8.0.23,
  Stimulus 3.2.2).
- `README.md` — replace the Tailwind paragraph with the template's
  (`app/assets/builds/tailwind.css`, served at `/assets/tailwind.css`,
  `App assets build`); add one sentence naming the four stylesheets.

Routes, request context, placeholders:

- `app/config/routes.swift` — rewrite to ADR 0010's table: `static let
  root = Root(PagesController.home)` (until #124), `posts =
  Resources(param: "slug", index:, show:)`, `authors = Resources(param:
  "handle", show:)`, `categories = Resources(param: "slug", show:)`,
  `feed = Get("feed.xml", FeedsController.index)`, `page = Get(":slug",
  PagesController.show, constraint: .slug)`; `body` = one
  `Group(before: LoadSiteContext())` listing them in that order. No
  `tags`, `sitemap`, `robots`, `up` (nothing here links them; #125/#126/#127).
- `app/models/Current.swift` — new: `enum Current { static let site =
  RequestLocal<SiteSetting>(); static let navigation =
  RequestLocal<[Page]>(); static let baseURL = RequestLocal<String>() }`.
- `app/filters/LoadSiteContext.swift` — new: `BeforeFilter` setting the
  three locals (`SiteSetting.single(on: req.db)`,
  `Page.navigation.all(on: req.db)`, and `baseURL` from
  `X-Forwarded-Proto` (else `http`) + `Host`).
- `app/controllers/PagesController.swift` — `home` renders
  `PagesHome()` (no greeting prop); add `show(_:slug:)` placeholder
  `throw Abort(.notFound) // TODO(#125)`.
- `app/controllers/PostsController.swift`, `AuthorsController.swift`,
  `CategoriesController.swift`, `FeedsController.swift` — new,
  placeholder actions only (`index`/`show` as the table needs), each a
  one-liner with its owning issue in a `TODO`.

Model helpers (view concerns #121 left to this issue):

- `app/models/SiteSetting+Theme.swift` — new: `extension Typography {
  static let fontCategories: [String: String]` (25 entries),
  `fallbackStacks`, `func fontFamilyValue(_:) -> String`,
  `var googleFontsURL: String?` }`; `extension Colors {
  static let backgroundColors: [String: String]` (8), `darkThemes:
  [String: (bg: String, text: String, accent: String)]` (4; `custom`
  handled by the accessor), `var backgroundHex`, `darkBackgroundHex`,
  `darkTextHex`, `darkAccentHex` }` — each line cites its Ruby line.
- `app/helpers/Date+Prose.swift` — new: `extension Date { var
  longDate: String }` (`%B %-d, %Y` via `Date.FormatStyle` with
  `en_US_POSIX` + UTC → `January 5, 2024`) and `var iso8601: String`
  (`.formatted(.iso8601)`). Helpers dir is new; Rails analogue
  `app/helpers/`.

Swift components (interpretation 1):

- `app/helpers/JSONLD.swift` — new: `struct JSONLD<Data: Encodable &
  Sendable>: Template { let data: Data }`; `render` writes
  `<script type="application/ld+json">` + the `JSONEncoder` (`.sortedKeys`,
  `.withoutEscapingSlashes`) output with `<`, `>`, `&` replaced by
  `<`, `>`, `&` + `</script>`. Encoding failure is a
  programming error (`fatalError` with the type name) — the inputs are
  the app's own structs.
- `app/helpers/Schema.swift` — new: `struct Organization: Encodable` with
  `@context`/`@type`/`name`/`url` (CodingKeys for the `@` keys),
  `init(site: SiteSetting, baseURL: String)`. #124/#125 add `Article`,
  `Person`, `WebSite`, `BreadcrumbList` beside it.
- `app/helpers/ThemeStyles.swift` — new: `struct ThemeStyles: Template {
  let site: SiteSetting }` emitting the three `<style>` elements of
  `background_style_tag`, `dark_theme_style_tag`, `typography_style_tag`
  byte-for-byte (same whitespace as the heredoc), through one
  `SafeHTML(trusted:)` built only from values that passed an allow-list:
  font names `[A-Za-z0-9 ]+` (else the `Typography` default for that
  slot), hexes `#[0-9a-fA-F]{6}` (else the table/midnight value), sizes
  formatted as Ruby prints a `Float` (`2.25rem`, `1.13rem`).

HTML components and the layout:

- `app/views/layouts/public.html` — new: `@template(title: String?,
  head: Slot?, children: Slot)`; the Rails `<head>` and body (see Order
  of Operations step 8 for the exact shape); deletes
  `app/views/layouts/application.html`.
- `app/views/components/font_links.html` — new: `@template(typography:
  Typography)`; `@if let url = typography.googleFontsURL { … }` the three
  links.
- `app/views/components/masthead.html` — new: `@template(site:
  SiteSetting, navigation: [Page])`; title link, toggle under
  `@if site.themeMode == .visitorChoice`, nav.
- `app/views/components/site_footer.html` — new: `@template(name: String,
  year: Int)`; `&copy; { year } { name }. All rights reserved.`
- `app/views/components/post_card.html` — new: `@template(post: Post,
  author: Identity, category: Category?, snippet: SafeHTML?)`.
- `app/views/components/post_page.html` — new: `@template(page: Int,
  posts: [Post], authors: [ObjectID: Identity], categories: [ObjectID:
  Category], snippets: [ObjectID: SafeHTML], nextPage: Int?, query:
  String?)`; the `posts_page_<n>` frames and hidden next link.
- `app/views/components/breadcrumbs.html` — new: `@template(category:
  Category?, title: String)` (`breadcrumb_navigation`).
- `app/views/pages/home.html` — `@template()` (no props),
  `@layout(Layouts.Public(title: nil))`, body `<h1>Hello from Cumulus</h1>`
  until #124; deletes `app/views/components/greeting.html`.

Assets and static files:

- `app/assets/tailwind/application.css` — replace the one-line file with
  Prose's, verbatim.
- `app/assets/tailwind/components/_index.css` + the 27 `_*.css` — new,
  verbatim.
- `app/assets/stylesheets/{application,actiontext,syntax_highlight}.css`
  — new, verbatim (logical paths `application.css` etc. under ADR 0011's
  load-path rule).
- `app/javascript/controllers/{theme_toggle,infinite_scroll,toc,code_highlight,x_post_widget}_controller.js`
  — new, verbatim from `prose-rails/app/javascript/controllers/`.
- `public/icon.png`, `public/icon.svg` — new, copied (the layout's icon
  links; fixed URLs, served `no-cache`).

Tests (all in `Tests/AppTests/`):

- `Support/Fixtures.swift` — add `siteSetting(...)`, `category(...)`,
  and widen `identity(...)`/`post(...)` with `name:`/`title:`/
  `publishedAt:`/`readingTimeMinutes:` arguments as the pins need.
- `Support/SiteTestDatabase.swift` — new: generalise
  `ImportTestDatabase` into a `withApp(database:)` helper or add a
  sibling for `prose_swift_empty_test` (see Test Strategy — the
  absence test moves there).
- `ScopeTests.swift` — `siteSettingSingleThrowsWhenEmpty` runs on the
  dedicated empty database (its precondition comment is now false
  otherwise).
- `LayoutTests.swift` — new (no Mongo): `Layouts.Public` pins.
- `ComponentTests.swift` — new (no Mongo): `PostCard`, `PostPage`,
  `Masthead`, `SiteFooter`, `FontLinks`, `ThemeStyles`, `JSONLD`,
  `Breadcrumbs` pins.
- `ThemeHelperTests.swift` — new: the `SiteSetting+Theme` tables and
  `Date+Prose`.
- `AppTests.swift` — `GET /` now seeds a `SiteSetting` + one navigation
  `Page` when absent and asserts the layout structure; add the two
  template asset tests (importmap served; stylesheet tracked) adapted to
  the four Prose sheets; drop the `Hello, world!` greeting assertion.

cumulus (this repo):

- `docs/issues/m1/README.md` — tick line 112; add one box under
  "Follow-ups filed during M1" for gap 1's issue number.
- `docs/plans/issue-123.md` — this file (already present).

## Order of Operations

Phase A is cumulus-side filing; B–E are in prose-swift on a branch
`issue-123-public-layout`; F closes out in cumulus.

0. **Preconditions.** Main cumulus checkout on `master` at or after
   `1fef203` (`git -C ../cumulus status`, `git log -1`); this worktree is
   0/0 so no rebase. MongoDB running locally. `prose-swift` clean on
   `master` at `d5be933`. Cut the branch.
1. **File gap 1** in cumulus: `gh issue create --title "Gap: { expr }
   inside <style> is HTML-escaped but RAWTEXT is never entity-decoded"
   --label kind:gap,area:templates,needs-adr` with the probe transcript
   from Understanding (template in, `buffer.text(font)` out, rendered
   `&quot;`), naming `site_helper.rb#typography_style_tag` as the pulling
   need and the two remedies (refuse like `<script>` / CSS escaping).
   Record the number; it goes in the ledger (step 17) and the PR body.
   Verify first that no open issue already covers it (`gh issue list
   --label kind:gap --state open` showed #139, #134, #16 on 2026-10-28).
2. **Pull the asset/importmap drift** (Package.swift exclude,
   `.gitignore`, `builds/.keep`, `configure.swift`'s assets line and
   `cachePolicy`, `importmap.swift`, `app/javascript/**`, `vendor/**`,
   README paragraph). `swift build` must pass before anything Prose-shaped
   lands — this isolates "the template drift compiles" from "the port
   compiles". Copy `vendor/javascript/*` with `cp` from
   `../cumulus/Sources/cumulus/AppTemplate/vendor/javascript/` and `cmp`
   them in the PR body.
3. **Request context and routes.** `Current.swift`, `LoadSiteContext.swift`,
   the placeholder controllers, `routes.swift`, and
   `configure.swift`'s `app.cumulus.routes(Routes.self)`. `swift build`.
   `swift run App routes` (needs Mongo) prints the Prose table in ADR
   0010's order; paste it into the PR body.
4. **Theme helpers** (`SiteSetting+Theme.swift`, `Date+Prose.swift`) with
   `ThemeHelperTests` — pure functions, pin against the Ruby outputs:
   `fontFamilyValue("Playfair Display")` → `"Playfair Display", Georgia, serif`;
   `fontFamilyValue("Inter")` → `"Inter", system-ui, sans-serif`;
   `fontFamilyValue("JetBrains Mono")` → `"JetBrains Mono", 'Courier New', monospace`;
   an unknown font falls back to `Georgia, serif`; `googleFontsURL` for
   the defaults (`Playfair Display`, `Source Serif 4` twice) →
   `https://fonts.googleapis.com/css2?family=Playfair+Display&family=Source+Serif+4&display=swap`
   (uniq keeps first occurrence order); `backgroundHex` for `"sage"` →
   `#f2f5f0`, unknown → `#faf7f2`; dark hexes for `"ocean"`, for
   `"custom"` (the stored columns), for an unknown theme (midnight);
   `longDate` and `iso8601` for a fixed UTC date.
5. **`JSONLD` + `Schema.swift`** with tests: `Organization(site:baseURL:)`
   renders
   `<script type="application/ld+json">{"@context":"https://schema.org","@type":"Organization","name":"Prose","url":"https://example.test/"}</script>`
   (sorted keys — note in the PR body that key order differs from Rails'
   insertion order; JSON-LD consumers do not care); a name containing
   `</script><b>` renders with `</script><b>` and no
   literal `<` after the opening tag.
6. **`ThemeStyles`** with tests pinning the three `<style>` elements for
   `Fixtures.siteSetting()` defaults — transcribe the expected strings
   from the Ruby helpers (run them mentally against the defaults or, if
   the implementer has the rbenv Ruby, `bin/rails runner` in a scratch
   rsync of prose-rails per `prose-rails-render-facts`), plus one case
   per allow-list fallback (a font name with `"` inside, a malformed hex).
7. **Stylesheets, controllers, icons.** Copy the CSS tree, the five
   controllers and the icons. `swift build` is unaffected; verify the
   `@import` chain with `tailwindcss -i app/assets/tailwind/application.css
   -o /dev/stdout | head` if `bin/tailwindcss` is present (document the
   result or its absence in the PR body — the release build is #127's
   gate). Prove the importmap resolves every controller in development:
   step 13's served-pins test.
8. **The layout** `layouts/public.html`. Shape (ERB line order kept;
   literal strings are Prose's English `t()` values):
   - `<!DOCTYPE html>` / `<html data-theme-mode={ Current.site.value.themeMode.rawValue }>`;
   - the inline script, copied, with `var mode = document.documentElement.dataset.themeMode;`
     and the comparisons `'dark'` / `'visitorChoice'`; no `{ }` anywhere
     inside it (ADR 0005 — the build is the test);
   - `<title>{ title.map { "\($0) — \(Current.site.value.name)" } ?? Current.site.value.name }</title>`
     (`page_title`); the four metas (`application-name` content =
     `{ Current.site.value.name }`);
   - `@slot(head)` (bare; ADR 0009/0014);
   - `<JSONLD data={ Organization(site: Current.site.value, baseURL: Current.baseURL.value) } />`;
   - the three icon links, verbatim;
   - `<link rel="alternate" type="application/rss+xml" title="{ Current.site.value.name } RSS Feed" href={ Routes.feed.path() }>`;
   - `<FontLinks typography={ Current.site.value.typography } />`,
     `<ThemeStyles site={ Current.site.value } />`;
   - four `<link rel="stylesheet" href={ context.assetPath("…") } data-turbo-track="reload">`
     for `tailwind.css`, `application.css`, `syntax_highlight.css`,
     `actiontext.css` (ADR 0011's exact port of lines 38–39), then
     `{ context.importmapTags }`;
   - `<body class="layout__body">`, `<Masthead site={ Current.site.value } navigation={ Current.navigation.value } />`,
     `<main class="layout__main">@children</main>`,
     `<SiteFooter name={ Current.site.value.name } year={ Calendar(identifier: .gregorian).component(.year, from: Date()) } />`.
   - Omitted with a one-line template comment each: `csrf_meta_tags`,
     `csp_meta_tag` (M2), the flash block (nothing sets flash in a
     read-only site; M2). `SiteSetting.locale` is not read (PRD §1 no
     i18n; #121 dropped the column) — say so in the PR body.
9. **`Masthead`, `SiteFooter`, `FontLinks`** `.html` components. Masthead
   nav: `<a href={ Routes.root.path() } class="masthead__nav-link">Home</a>`
   then `@for page in navigation { <a href={ Routes.page.path(page.slug) } class="masthead__nav-link">{ page.title }</a> }`;
   title link `<a href={ Routes.root.path() } class="masthead__title">{ site.name }</a>`;
   the toggle block (two inline SVGs verbatim; `aria-label="Toggle dark mode"`)
   under `@if site.themeMode == .visitorChoice { … }`.
10. **`PostCard`, `Breadcrumbs`.** Author link:
    `@if let handle = author.handle, !handle.isEmpty { <a href={ Routes.authors.path(handle) } class="text-link">{ author.name }</a> } @else { <span>{ author.name }</span> }`.
    Date: `@if let publishedAt = post.publishedAt { <time datetime={ publishedAt.iso8601 }>{ publishedAt.longDate }</time> }`
    (a live post always has one; Rails would raise on nil, the port
    renders nothing — say so in a comment). Category:
    `@if let category { … <a href={ Routes.categories.path(category.slug) } class="text-link--category">{ category.name }</a> }`.
    Snippet: `@if let snippet { <p class="post-card__excerpt">{ snippet }</p> }`
    (SafeHTML renders raw by type; #124 supplies a `<mark>`-only value).
11. **`PostPage`.** `<turbo-frame id="posts_page_{ page }" target="_top">`
    (lowercase custom elements are plain HTML to the lexer; probed), the
    card loop `@for post in posts { @if let author = authors[post.authorID] { <PostCard post={ post } author={ author } category={ post.categoryID.flatMap { categories[$0] } } snippet={ snippets[post.id] } /> } }`
    (a post without its author is an importer-contract violation and is
    skipped, not crashed — comment it), then `@if let nextPage { … }` the
    nested frame with the hidden link
    `<a href={ Routes.posts.path().query(["page": String(nextPage), "q": query]) } data-turbo-frame="posts_page_{ nextPage }" class="hidden">Load more</a>`
    and the loading div. No `cache(post)` (fenced out of M1, ledger).
12. **Home page + delete the old layout/greeting.** `swift build`.
13. **Tests** per Test Strategy, including the `ScopeTests` absence-test
    move. `bin/check` in prose-swift (format lint, build, test).
14. **Manual render check** (not a test, PR-body evidence): with the
    importer's fixture export imported into development (`App import`,
    README §Importing), `cumulus dev` and `curl -s localhost:8080/ | head
    -60` — paste the `<head>` and masthead. Note the Tailwind shim line
    from `port-repo-facts` if it appears.
15. **Comment on #126** (feed/sitemap/robots): absolute URLs are
    `Current.baseURL.value` (request-derived), not ADR 0012's
    `site.baseURL`; the `feed` route is already declared with a
    placeholder `FeedsController.index` to replace. Comment on #124 and
    #125 listing the placeholder actions each must replace and the
    `PostPage`/`PostCard`/`Breadcrumbs` prop shapes.
16. **Commit in prose-swift** (subject imperative; body names M1 and the
    cumulus SHA built against, per port-repo-facts), push, open the PR
    there with the gate result.
17. **Cumulus PR**: tick ledger line 112, add the gap 1 follow-up box,
    PR body lists the gap filed, the ADR 0012 inconsistency, the sorted
    JSON-LD keys, the placeholders, and the `bin/check` result. `bin/check`
    runs here too (nothing in `Sources/` changes, so it is the docs
    gate).

## Test Strategy

Swift Testing in prose-swift `Tests/AppTests` (its `bin/check` runs
them). Mongo-free tests render inside `RequestScope.run { Current.site.value
= …; Current.navigation.value = …; Current.baseURL.value = …; return
X.renderedHTML() }` exactly as `Tests/CumulusFixturesTests/FixtureTemplateTests.swift`
does — `renderedHTML` is byte-identical to the response path
(`Template.swift`). Mongo tests use the port's `withApp(configure:)` +
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }`
gate (#121's idiom) and only `insert(on:)` (ADR 0013 §11).

- **`@Suite("Layouts.Public")` (`LayoutTests.swift`, no Mongo):**
  - `rendersTheRailsHeadAndBodyStructure` — fixture site (`name: "Prose"`,
    `.visitorChoice`), two navigation pages, `baseURL
    "https://example.test"`, `title: nil`: pin the whole document as one
    string (the harness style of `FixtureTemplateTests`), which covers the
    `<title>Prose</title>`, the metas, the Organization JSON-LD, the four
    `/assets/*.css` links with `data-turbo-track="reload"`, the masthead
    with Home + both pages in order (`Routes.page.path` → `/about`,
    `/contact`), `layout__main`, and the footer. Empty `importmapTags` in
    the default context is fine; the HTTP test covers the real one.
  - `titleIsSuffixedWithTheSiteName` — `title: "About"` →
    `<title>About — Prose</title>`.
  - `themeDarkSetsTheDataAttributeAndTheScriptIsStatic` — `.dark` →
    `data-theme-mode="dark"`; the body contains the literal
    `dataset.themeMode` script and **no** toggle markup; `.visitorChoice`
    → `masthead__theme-toggle` present. "`.dark` adds the class at load"
    is browser behaviour; the test pins the attribute the script reads
    and the script's literal text, which is what can be proved server-side.
  - `headSlotRendersWhenFilledAndNothingWhenNot` — build the layout with
    `head = Slot { buffer, _ in buffer.raw("<meta name=\"x\">") }` and
    without; pin both.
  - `siteNameIsEscapedEverywhere` — name `A<b & "c"` → `&lt;`, `&amp;`,
    `&quot;` in title/meta/masthead, and `<` inside the JSON-LD.
- **`@Suite("Components")` (`ComponentTests.swift`, no Mongo):**
  - `PostCard`: full card (handle present, category, snippet) pinned
    exactly: `<a href="/authors/ada" class="text-link">Ada</a>`,
    `<time datetime="2024-01-05T10:00:00Z">January 5, 2024</time>`,
    `3 min read`, `/categories/essays`, `<p class="post-card__excerpt"><mark>x</mark> y</p>`;
    no handle → `<span>Ada</span>`; empty-string handle → span (Rails
    `present?`); no category / no snippet / no subtitle → those blocks
    absent.
  - `PostPage`: page 2 with two posts and `nextPage: 3, query: "swift"` →
    `<turbo-frame id="posts_page_2" target="_top">`, two `post-card`s in
    order, nested `posts_page_3` frame with
    `href="/posts?page=3&amp;q=swift"` (`RoutePath.query` encoding;
    `&` escaped by the attribute), `data-turbo-frame="posts_page_3"`,
    `class="hidden"`, the loading div; `nextPage: nil` → no nested frame;
    `query: nil` → `?page=3` only; a post whose author is missing from the
    map renders no card.
  - `Masthead`: nav order follows the array (not re-sorted); toggle only
    for `.visitorChoice`.
  - `Breadcrumbs`: with and without category — `Home > <a …>Essays</a> >
    <span class="text-gray-600 dark:text-gray-400">Title</span>`, exact
    `" > "` separators.
  - `FontLinks`: defaults → the two preconnects (`crossorigin="anonymous"`
    on gstatic) + the css2 URL with `&amp;` in the attribute; a typography
    whose three fonts are all `"Inter"` → one `family=`.
  - `ThemeStyles`: the three `<style>` blocks for the defaults, pinned
    exactly (including the `:root.dark` six-property order and the
    typography heredoc's newlines/indentation); custom dark theme; the
    allow-list fallbacks.
  - `JSONLD`: step 5's two cases.
  - `SiteFooter`: `&copy; 2026 Prose. All rights reserved.`
- **`@Suite("Theme helpers")` (`ThemeHelperTests.swift`, no Mongo)** —
  step 4's table.
- **`@Suite("App")` (`AppTests.swift`, real Mongo, gated):**
  - `getRootRendersThePublicLayout` — before the request, if
    `SiteSetting.count(on:) == 0` insert `Fixtures.siteSetting()`; insert
    one navigation page with a unique slug; read `SiteSetting.single` to
    learn the name the filter will use (another run may have seeded
    first); assert 200, `text/html; charset=utf-8`, `<html data-theme-mode=`,
    `class="masthead"`, the seeded page's `href="/<slug>"` and title,
    `<main class="layout__main">`, and the Organization JSON-LD `url`
    equal to `http://` + the test request's `Host` (`app.testing()` sends
    `localhost:8080`-style hosts; assert the prefix `"url":"http://`).
  - `layoutTracksTheFourStylesheetsAndRendersTheImportmap` — the four
    `<link rel="stylesheet" href="/assets/….css" data-turbo-track="reload">`
    lines, `<script type="importmap" data-turbo-track="reload">`,
    `<script type="module">import "application"</script>`.
  - `importmapIsValidAndEveryLocalPinIsServed` — the template's test,
    with the expected key set grown by the five `controllers/*` names
    and `highlight.js`; skip the `GET` for the `https://` pin (CDN,
    never digested) and assert Turbo's `/*!\nTurbo 8.0.23` banner.
  - `unknownAssetIs404`, `robotsTxt`, `unknownRouteIs404` stay;
    `unknownRouteIs404` keeps `/nope` — note it now hits
    `PagesController.show`'s placeholder (slug constraint passes) and is
    still 404 by design; #125 keeps it 404 for an unknown page.
  - `placeholderRoutesAre404` — `/posts`, `/posts/x`, `/authors/x`,
    `/categories/x`, `/feed.xml` all 404 today, one assertion each, with
    the owning issue in the test name's comment so #124–#126 delete the
    lines they take over.
- **`ScopeTests.siteSettingSingleThrowsWhenEmpty` moves to a dedicated
  empty database** (`prose_swift_empty_test`, connected with
  `connect(to:)` and dropped via the importer's `ImportDatabase.drop`
  the way `ImportTestDatabase.withApp` does). This is not a regression:
  #121's own risk note said the test "is safe only while no test seeds
  that collection", and #123's HTTP tests must seed it. Its precondition
  comment is rewritten to name the dedicated database.
- **Existing tests that change:** `getRootRendersTheHomePage`'s
  `Hello, world!` assertion goes with the greeting component (the home
  page is a stand-in until #124; its new assertions are above).
  `ImportIntegrationTests` are untouched (own database).
- **No cumulus tests change.** No golden, no fixture, no framework
  source.
- **Not tested here:** the release Tailwind build (`App assets build`,
  needs `bin/tailwindcss`; #127's deploy gate) — the PR body reports the
  manual run or its absence; browser behaviour of the five controllers
  (pinned by presence + served + the controller names in the importmap).

## Non-Goals

- **No framework source changes.** The `<style>` gap is filed, not fixed;
  no `CumulusTemplates` edit, no new `RenderContext` member, no `req.baseURL`
  API, no `Importmap` change.
- **Do not pull the deploy half of the template drift** — Dockerfile,
  compose, `bin/docker-entrypoint`, `bin/setup` changes, `HealthController`
  + `Get("up", …)` (ADR 0019 ping), `Entrypoint` exit-not-rethrow,
  `.dockerignore`, ci.yml. #127. Do not add `tags`, `sitemap`, `robots`
  routes either (#125/#126).
- **No page-specific `<head>` content** (`@fill(head)`, `meta_tags_for_post`,
  OG/Twitter, `json_ld_for_post`, `json_ld_breadcrumb_list`,
  `canonical_tag`) — #124/#125 fill the slot; `Schema.swift` gets only
  `Organization`.
- **No real `PostsController`/`AuthorsController`/`CategoriesController`/
  `FeedsController` bodies, no `PagesController.show`** beyond the
  `Abort(.notFound)` placeholders; no search form, featured hero, subscribe
  CTA, empty states (posts/index, #124); no `_post_navigation`,
  `_related_posts`, `_table_of_contents`, `_paywall`, loves, comments
  (posts/show, #124/M2+).
- **No `shared/_*` partials** — they are admin form controls (M3).
- **No flash, CSRF, CSP meta tags** (M2/M3); no `fragment cache` (fenced
  out of M1); no `SiteSetting.locale` / `t()` lookup (no i18n, PRD §1).
- **Do not rewrite or trim the CSS** — verbatim copies, including rules
  for admin-only components, `lexxy-editor` and the range slider;
  "copied, not rewritten" is the criterion. Do not add `@plugin
  "@tailwindcss/typography"` or chase `prose` classes — that is #124's
  body rendering to investigate.
- **Do not vendor `highlight.js`** — it stays the CDN pin Prose uses.
- **Do not port the admin/mailer controllers or any of the other 31
  Stimulus controllers.**
- **Do not touch `Sources/CumulusFixtures` or `Sources/cumulus/AppTemplate`**
  (fixture README growth rule; the template already carries everything
  this port pulls). Do not regenerate prose-swift.
- **Do not add a delete/wipe API or make `CumulusTesting` a product**
  (#121 Non-Goal stands); the empty-database move reuses the importer's
  existing drop.
- **Do not `import MongoKitten`** anywhere new; the importer's single
  file stays the one escape hatch.
- **Do not edit ADR 0010/0012** for the origin wording — accepted records
  are not edited (docs/adr/README.md); the PR body and the #126 comment
  carry it.
- **Do not fix #139** or rename anything around it.
- **No `TODO(M<n>)` on the Swift components' `SafeHTML(trusted:)`** — they
  are the design, not a deferral; the comment proves the trust instead.

## Risks

- **Test-database coupling.** `prose_swift_test` accumulates documents
  (no delete API). `SiteSetting.single` is `first(on:)` with no sort —
  natural order — so the first-ever seeded settings document wins
  forever on a developer's machine. The HTTP tests therefore read the
  document back before asserting on its values, and the absence test
  moves to its own database (Test Strategy). If a developer's
  `prose_swift_test` already holds a `SiteSetting` from a manual run with
  a non-default name, the structural assertions still hold.
- **Placeholder scope creep.** Five controllers with throwaway bodies
  invite "while I'm here" ports of #124/#125. The `placeholderRoutesAre404`
  test and the `TODO(#n)` comments are the fence; the PR body lists them.
- **The `<style>` gap is a footgun for #124/#125** too (any inline style
  with a dynamic value). Filing it with the probe transcript, and the
  `ThemeStyles` comment pointing at the issue, is the mitigation until
  the ADR lands.
- **CSS braces in templates.** Prose's layout has none inside `.html`
  files (all CSS is in the asset files), but a future inline `<style>`
  must escape `\{ \}` — the lexer probe showed an unescaped CSS block
  being read as one interpolation. Worth a line in the skill in gap 1's
  fix, not here.
- **`Routes.posts.path()` asserts in debug that `index:` was declared**
  (ADR 0010 §7 soft spot) — the placeholder `PostsController` must declare
  both `index` and `show`, or `PostPage`'s render traps in tests.
- **Turbo Frame `target="_top"` + `data-turbo-frame` on the hidden link**
  must survive verbatim for `infinite_scroll_controller.js`'s
  `sentinelTarget.querySelector("a").click()` to advance the page; the
  `PostPage` pin covers the markup, not the behaviour — #124's manual
  check runs it in a browser.
- **`Date.FormatStyle` locale drift**: `%B %-d, %Y` must be pinned with an
  explicit `en_US_POSIX` locale and UTC, or CI machines with other locales
  print `5 January 2024`. Rails formats in `Time.zone` (Prose's default is
  UTC — `config/application.rb` sets no zone), so UTC matches.
- **`Current.baseURL` behind a proxy**: `X-Forwarded-Proto` is honoured,
  `X-Forwarded-Host` is not (Rails honours it only when the proxy is
  trusted). #127's compose/Dockerfile run decides whether the deploy
  needs it; the filter has one place to change.
- **Macro/plugin build cost** on the port: seven new `.html` components
  and a layout add template-compiler commands, not macros; #110's numbers
  are unaffected. Linux is not probed here (no platform-sensitive code);
  the port's CI workflow is live on push to its GitHub remote and is
  build-only on macOS.
- **The main cumulus checkout must be on `master` ≥ `1fef203`** for the
  port to see #161's `insert(on:)`, the assets API and ADR 0014's `@slot`
  codegen; building the port against a stale checkout fails to compile
  the tests with "no member insert" (#121's risk, still true).

## Complexity Assessment

**high** — agrees with the label, for breadth rather than depth. Each
piece is a transcription (one layout, seven `.html` components, two Swift
components, two helper extensions, five controllers of one line each,
thirty CSS files, five JS files, the template drift) — but there are
roughly fifty files across two repositories, one framework gap to file
with its probe, a test-database isolation move that touches #121's
suite, and every pinned string has to be derived from Ruby helper output
by reading, since prose-rails has no data and no Ruby helper tests for
`site_helper.rb` (`test/helpers/` covers `meta_tags_helper` only).

## Amendment 1 — review fixes (2026-10-28)

Follow-up to the approved plan from the #123 review. One new prose-swift
commit on `issue-123-public-layout` (no amend, no force-push); no cumulus
`Sources/` change.

1. **Should Fix 2 — snippet contract.** Document the sanitisation
   contract on `PostCard`'s `snippet: SafeHTML?` prop and wherever
   `PostPageCard` carries it: only `<mark>`/`</mark>` tags are permitted,
   everything else escaped, built by the caller (#124's search snippets).
   Rails source of the rule: `app/views/posts/_post.html.erb:22`,
   `sanitize … body_snippet, tags: %w[mark]`. Documentation only. The
   template language has no non-rendering comment (an HTML `<!-- -->`
   ships in the output and would break the whole-card pin), so the
   `///` contract lives on `PostPageCard.snippet` and its `cards(…)`
   `snippets` parameter — the only Swift carrier, and the only route by
   which `PostPage` hands a snippet to `PostCard`.
2. **Nit — title `present?`.** `Layouts.Public` falls back to the site
   name when `title` is nil, empty or whitespace-only, matching
   `MetaTagsHelper#page_title` (`title.present?`). Test added.
3. **Nit — author link `present?`.** `PostCard` links the author only
   when the handle is non-blank (whitespace-only counts as absent),
   matching `ApplicationHelper#author_link` (`identity.handle.present?`).
   Test added.
4. **Nit — `ThemeStyles` trust comment.** Correct the list of characters
   a `Double` description can contain to include exponent forms (`e`,
   `+`, e.g. `1e-05`, `1e+16`). Comment only; the argument (no `<`, `"`,
   `;` or brace) is unchanged.

Not in scope: Should Fix 1, 3, 4 (follow-up comments, planner-memory
files, PR #167 body) — handled by the maintainer.

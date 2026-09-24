---
title: "Port: public layout and shared components — masthead/nav/footer, theme + typography, SEO head slot, post card, page frame"
labels: [complexity:high, area:port, kind:feature]
depends_on: [13-request-context, 16-asset-digest-and-path-helper, 17-importmap-and-hotwire, 21-port-public-models]
---
## Milestone & why now
M1. `app/views/layouts/application.html.erb` is the one layout every
public page uses. It needs: `yield :head` (**#29**, named slots — the
already-filed M1 gap; this issue is blocked on its ADR), `site_name`/
`theme_mode`/fonts/colours per request (13), `stylesheet_link_tag` +
`javascript_importmap_tags` (16, 17), `Page.navigation` (13, 21), and the
theme-toggle Stimulus controller. Shared partials the pages render:
`posts/_post` (card), `posts/_post_page` (Turbo Frame + hidden next link),
`shared/*`, breadcrumbs. Use `/port` on each file; file gaps first.

## App-developer API
```html
<!-- app/views/layouts/public.html -->
@template(title: String?, head: Slot?, children: Slot)     <!-- head per #29's ADR -->
<!DOCTYPE html>
<html data-theme-mode={ Current.site.themeMode.rawValue }>
  <head>
    <title>{ title.map { "\($0) — \(Current.site.name)" } ?? Current.site.name }</title>
    <meta name="viewport" content="width=device-width,initial-scale=1">
    @if let head { @slot(head) }                             <!-- spelling per #29 -->
    <JSONLD data={ Organization(site: Current.site) } />
    <link rel="alternate" type="application/rss+xml" title="{ Current.site.name } RSS Feed" href="/feed">
    <FontLinks typography={ Current.site.typography } />
    <ThemeStyles site={ Current.site } />
    <link rel="stylesheet" href={ context.asset("tailwind.css") } data-turbo-track="reload">
    { context.importmapTags }
  </head>
  <body class="layout__body">
    <Masthead site={ Current.site } navigation={ Current.navigation } />
    <main class="layout__main">@children</main>
    <SiteFooter site={ Current.site } />
  </body>
</html>

<!-- app/views/components/post_card.html — posts/_post.html.erb -->
@template(post: Post, author: Identity, category: Category?, snippet: SafeHTML?)
```

The inline theme `<script>` from the Rails layout reads `theme_mode` via
ERB — a `{ }` inside `<script>` is refused (ADR 0005), so it reads
`document.documentElement.dataset.themeMode` instead, exactly as the
skill prescribes.

## Rails analogue / deliberate divergence
`layouts/application.html.erb`, `content_for :title`, `yield :head`,
`site_helper.rb`, `meta_tags_helper.rb`. Divergences: helpers become
components with typed props (`<JSONLD data={ … } />` encodes with
`JSONEncoder`, no `html_safe`); `t()` strings are English literals (PRD
§1: no i18n; `SiteSetting.locale` is imported and ignored in M1 — record
that); the flash block is omitted (nothing sets flash in a read-only
site; M2); `csrf_meta_tags`/`csp_meta_tag` omitted (M2).

## Acceptance Criteria
- [ ] `Layouts.Public` renders the Rails layout's `<head>` and body
      structure with the same class names (the BEM CSS under
      `app/assets/tailwind/components/` is copied verbatim so Prose's
      stylesheet applies unchanged).
- [ ] Theme: `themeMode` `dark` adds `.dark` at load; `visitor_choice`
      shows the toggle and honours `localStorage.theme`; the inline
      script contains no interpolation (it compiles — that is the test).
- [ ] Fonts/colours: `<FontLinks>` and `<ThemeStyles>` reproduce
      `font_stylesheet_tags`, `background_style_tag`, `dark_theme_style_tag`,
      `typography_style_tag` output for a fixture `SiteSetting` (pinned
      HTML in a test).
- [ ] Masthead nav lists `Current.navigation` pages in order with
      `Paths.page(slug:)` links; the home link uses the site name.
- [ ] `<PostCard>` renders title, subtitle, author link (or plain name
      when no handle — `author_link`), date `%B %-d, %Y` with an
      `iso8601` `datetime`, reading time, category, and the optional
      `<mark>` snippet (08/24).
- [ ] `<PostPage page={ n } posts={ … } hasMore={ … }>` renders the
      `posts_page_<n>` Turbo Frame and the hidden next-page link the
      `infinite-scroll` controller clicks; the five public Stimulus
      controllers are copied into `app/javascript/controllers/` and
      pinned (17).
- [ ] The 27 BEM component CSS files and `actiontext.css`/
      `syntax_highlight.css` are carried over and the release Tailwind
      build includes them (`@import` chain intact).
- [ ] Every gap hit is filed in cumulus before a workaround is written;
      the PR lists them.

## Tests
prose-swift `AppTests`: render `Layouts.Public` with a fixture site and
navigation, pin the HTML; component snapshot tests for `PostCard`,
`FontLinks`, `ThemeStyles`, `JSONLD`.

## Out of scope
Page-specific `<head>` content (24–25 fill the slot). Subscribe form,
flash, CSRF (M2/M3). Dark-mode CSS itself (copied, not rewritten).

---
title: "Request context: `Current`-style TaskLocals populated by a before filter (site settings and navigation on every page)"
labels: [complexity:high, area:core, kind:feature, needs-adr]
depends_on: [11-design-routes-dsl, 12-routes-dsl]
---
## Milestone & why now
M1. The epic seed reads "Controllers, request context via TaskLocals,
`req.identity`". **`req.identity` is not an M1 pull** — the milestone is
read-only with no sessions (subscriber sessions are M3, admin auth M2).
What *is* pulled, by every public page, is the Rails layout's per-request
state: `site_name`, `theme_mode`, fonts and colours from `SiteSetting.
current` (`app/helpers/site_helper.rb`, called on every render, uncached)
and `Page.navigation` for the masthead (`layouts/application.html.erb:
54–56`). In Cumulus a layout is a typed template: `Layouts.Public(title:)`
has no way to reach a database, and threading `site:` and `nav:` through
every page's `@layout(…)` call is the kind of boilerplate the PRD's
`Current`-style context (§4.3) exists to remove.

Also a Prose write-on-read to fence: `SiteSetting.current` is
`first_or_create!` (`site_setting.rb:16–18`). The port reads; a missing
settings document is a boot-time error, not a lazy insert.

## App-developer API
```swift
// app/models/current.swift — app code, on a framework primitive
enum Current {
  @RequestLocal static var site: SiteSetting      // framework: a TaskLocal wrapper with a "not set" diagnostic
  @RequestLocal static var navigation: [Page]
}

// app/config/routes.swift
struct Routes: RouteDefinition {
  var body: some Routes {
    Before(LoadSiteContext())                      // ADR 0010's filter
    Root(PostsController.index)
    …
  }
}

struct LoadSiteContext: BeforeFilter {
  func run(_ req: Request) async throws {
    Current.site = try await SiteSetting.single(on: req.db)      // throws if absent
    Current.navigation = try await Page.navigation.all(on: req.db)
  }
}

// app/views/layouts/public.html — reads it like any Swift expression
<title>{ title } — { Current.site.name }</title>
@for page in Current.navigation { <a href={ Paths.page(slug: page.slug) }>{ page.title }</a> }
```

The framework piece is small: `@RequestLocal` (a `TaskLocal` with a
`withValue` scope the router wraps around filters + action + render, and a
crash-with-message rather than a `nil` when read outside a request), and
the guarantee that `Rendered.encodeResponse` runs *inside* that scope.
ADR 0010 may fold this in; otherwise it is its own short ADR.

## Rails analogue / deliberate divergence
`ActiveSupport::CurrentAttributes` (`Current.user`). Divergence: values
are `TaskLocal`s, so they are structurally scoped to the request's task
tree (no reset-after-request bookkeeping, no leakage across concurrent
requests); the set is declared in app code, the framework only supplies
the wrapper and the scope.

## Acceptance Criteria
- [ ] `@RequestLocal` (name per ADR) wraps a `TaskLocal`; reading it
      outside a request scope produces a diagnostic message naming the
      property and the filter that should have set it (test asserts the
      message; a `fatalError` is acceptable if the message is exact, a
      thrown typed error is preferred).
- [ ] The routes runtime (12) runs `before` filters, the action, and
      `Rendered.encodeResponse` within one `withValue` scope; a test sets
      a local in a filter and reads it from a template rendered by the
      action.
- [ ] Two concurrent requests with different values never observe each
      other's (test: 50 concurrent requests, each asserts its own token).
- [ ] `RenderContext` is *unchanged* — this issue deliberately does not
      add site settings to it (growth policy: plain values only, one
      context, ADR-gated); the doc comment there gains one line pointing
      at `@RequestLocal` as the app-side mechanism.
- [ ] `CumulusFixtures` gains one `@RequestLocal` and one filter, read by
      its layout (README growth rule: the only integration test of scope).
- [ ] `req.identity` is explicitly *not* added; the M2/M3 issues that
      need it are the pull.

## Tests
Integration (`CumulusCoreTests`): filter → template read, concurrency
isolation, out-of-scope diagnostic. Fixture boot test.

## Out of scope
`req.identity`, sessions, flash (M2). Caching site settings across
requests (M4 cache layer; one query per request is what Rails does today
and it is cheap on Mongo). Request-ID logging metadata (no M1 pull; note
it as the next candidate).

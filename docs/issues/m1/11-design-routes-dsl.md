---
title: "Design: the routes result builder — Root, Resources, Get, catch-all constraints, typed params, before filters (ADR 0010)"
labels: [complexity:high, area:core, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M1. ADR 0006 explicitly defers this: "`Root`, `Resources`, `Namespace`,
`Get` (PRD §4.3) get a sibling ADR pulled by M1 (#18), when Prose's
`resources :posts, param: :slug do … end` needs them." Prose's public
routes (`config/routes.rb:10–33, 107–110`) are:

```ruby
root "posts#index"
resources :posts, only: [:index, :show], param: :slug
resources :authors, only: [:index, :show], param: :handle
resources :categories, only: [:show], param: :slug
resources :tags, only: [:show], param: :slug
get "feed" => "feeds#index"
get "sitemap" => "sitemaps#index"
get "robots" => "robots#index"
get "up" => "rails/health#show"
get ":slug" => "pages#show", constraints: { slug: /[a-z0-9]+(?:-[a-z0-9]+)*/ }   # last
```

Also `before_action :set_locale` and the per-request loads in
`application_controller.rb` — filters attach here (ADR 0006: "where
filters and `@Inject` will also attach"). Draft 13 (request context) may
be absorbed by this ADR; if so, say so there.

## App-developer API
The PRD §4.3 sketch, pinned to what M1 needs:

```swift
struct Routes: RouteDefinition {
  var body: some Routes {
    Root(PostsController.index)
    Resources(PostsController.self, param: \.slug, only: [.index, .show])
    Resources(AuthorsController.self, param: \.handle, only: [.index, .show])
    Resources(CategoriesController.self, param: \.slug, only: [.show])
    Resources(TagsController.self, param: \.slug, only: [.show])
    Get("feed", FeedsController.index)
    Get("sitemap", SitemapsController.index)
    Get("robots", RobotsController.index)
    Get("up", HealthController.show)
    Get(":slug", PagesController.show, constraint: .slug)   // must be last
  }
}

struct PostsController: Controller {
  func show(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable { … }
  // or: req.params.slug — the ADR decides how a typed param reaches the action
}
```

Decisions the ADR must make:

1. **What `Resources(T.self, only:)` verifies at compile time.** "Compile-
   time verification against controller methods" (PRD) — with `only:
   [.index, .show]` as an array literal the check is runtime at boot
   unless the actions are passed as method references (`Resources(posts:
   PostsController.self) { $0.index; $0.show }`) or the protocol requires
   them. Choose, and say what a missing `show` produces (compile error,
   boot error, or 404).
2. **Typed params.** `param: \.slug` names the placeholder; how the action
   reads it — a labelled argument, `req.params.slug` via a generated
   struct, or Vapor's `req.parameters.require("slug")`. The last is no
   better than Rails; the first changes the action signature ADR 0006
   fixed. Price each.
3. **Catch-all with constraint** — the pages route must not shadow
   `/feed`, `/up`, static files (`/tailwind.css`, `/icon.png`); Vapor's
   router matches literal segments before parameters, but the ADR states
   the order guarantee and the constraint's failure mode (404, fall
   through).
4. **Before filters**: `before` in declaration order, per-controller and
   per-group; what a filter can do (throw → response; set a TaskLocal)
   and cannot (render). M1 needs exactly one filter: load site settings +
   nav pages (13).
5. **`Namespace("admin", middleware:)`** — designed here so M2 does not
   reopen the ADR, but *not implemented* in M1 (no admin pages). State
   that boundary.
6. **Registration**: `app.cumulus.routes(Routes())` replacing the
   generated `routes(_:)` function; how `cumulus routes` (14) reads the
   table back with controller/action names, which Vapor's own `routes`
   command cannot show.
7. **Path helpers**: Prose templates call `post_path(post)`, `author_path
   (handle)`, `page_path(slug)`, `feed_path`. The ADR decides whether
   `Resources` generates typed path helpers (`Paths.post(slug:)`) or the
   port writes string literals — the former is the only way a renamed
   route breaks a template at compile time, which is the whole pitch.

## Rails analogue / deliberate divergence
`routes.rb` + `url_for` helpers. Divergences: routes name methods, not
`"posts#show"` strings; `only:` is checked against the type; path helpers
are generated from the same declaration; no `match`/`via:` catch-alls
beyond the one constrained `Get`.

## Acceptance Criteria
- [ ] `docs/adr/0010-….md` is accepted and settles decisions 1–7, each
      with rejected alternatives and reasons.
- [ ] The ADR contains the full Prose M1 route table above in the chosen
      syntax and the Vapor registrations it produces.
- [ ] The ADR states what ADR 0006's action signature becomes (unchanged,
      or extended for typed params) and that generated apps and the
      fixture are updated in 12.
- [ ] Drafts 12, 13, 14 have `needs-adr` removed and cite the ADR.
- [ ] `.claude/skills/cumulus-conventions` "Controllers and routing" is
      rewritten to the chosen syntax.

## Tests
None — design issue. 12 carries the tests.

## Out of scope
Implementation (12). `Namespace` implementation, middleware composition
beyond `before` (M2). Nested resources (`resources :posts do resource
:love`) — M4. Route-level caching, redirects, `match`.

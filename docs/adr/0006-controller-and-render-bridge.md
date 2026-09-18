# 0006 — `Controller` and the render bridge: `render(_:)` returns `Rendered<Page>`

**Status:** accepted · 2026-09-17

A controller is a `Sendable` struct conforming to the requirement-free
`Controller` protocol. An action renders a compiled template with
`render(_:status:)`, which returns a `Rendered<Page>` — an
`AsyncResponseEncodable` that does the actual rendering when Vapor encodes the
response. Until the routes DSL lands (sibling ADR, M1), actions are registered
with plain Vapor routing via method references.

```swift
import CumulusCore

/// Rails analogue: `PagesController#home` with implicit render.
struct PagesController: Controller {
    func home(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(PagesHome(greeting: "Hello from Cumulus"))
    }
}

// config/routes.swift — plain Vapor until the M1 routes ADR
func routes(_ app: Application) throws {
    app.get(use: PagesController().home)
}
```

The same shape carries Prose's M1 public controllers. `categories_controller.rb`
ported (ODM calls per ADR 0001, not yet built):

```swift
struct CategoriesController: Controller {
    func show(_ req: Request) async throws -> some AsyncResponseEncodable {
        let slug = try req.parameters.require("slug")
        let category = try await Category.find(slug: slug, on: req.db)
        let posts = try await category.posts.live.byPublicationDate.all(on: req.db)
        return render(CategoriesShow(category: category, posts: posts))
    }
}
```

**Why now.** M0 acceptance is "`cumulus new hello` builds and serves a
compiled-template page", and #12 must generate a controller. Today
CumulusFixtures hand-builds a `text/html` `Response` (#11); copying that into
every generated app would bless a workaround. Filed as #50.

**The Prose need.** Every public Prose controller (`PagesController#show`,
`CategoriesController#show`, `PostsController#index/show`) is load-then-
implicitly-render — M1 (#18). The routes builder is *not* pulled by M0: the
generated app has one route.

## The surface

```swift
// CumulusCore
public protocol Controller: Sendable {}

extension Controller {
    public func render<Page: Template>(_ page: Page, status: HTTPStatus = .ok) -> Rendered<Page>
}

public struct Rendered<Page: Template>: AsyncResponseEncodable {
    public let page: Page
    public let status: HTTPStatus
    public func encodeResponse(for request: Request) async throws -> Response
}
```

## Decided edges

- **Rendering is deferred to `encodeResponse(for:)`.** `render(_:)` takes no
  request (matching PRD §4.3), yet the framework holds the request exactly
  where it builds the `RenderContext`. M0 builds the empty context; M1 asset
  paths and M2 CSRF/flash fill it in there without any action signature
  changing. Request-derived values still pass the `RenderContext` growth
  policy — the request itself never reaches a template.
- **Response shape.** Status from `render(_:status:)` (default `.ok`);
  `Content-Type: text/html; charset=utf-8`; body is exactly the bytes
  `renderedHTML(context:)` would produce for the same context.
- **`Controller` has no requirements in M0.** It is the home of `render` and
  the type the M1 routes DSL constrains on (`Resources(PostsController.self)`),
  where filters and `@Inject` will also attach. Adding a requirement later is
  an ADR, not a quiet change.
- **Registration.** `app.get(use: PagesController().home)` — a method
  reference on a `Sendable` struct is inferred `@Sendable` (SE-0418), so no
  annotation is needed under strict concurrency.
- **Target ownership and the package graph.** `Controller`, `render` and
  `Rendered` live in **CumulusCore** (boot/routing/controllers). The existing
  edge CumulusView → CumulusCore is flipped to CumulusCore → CumulusView, so
  CumulusView depends on nothing — which is what `RenderContext`'s fence
  already claims and what its source already does (it imports nothing). No new
  dependency.
- **Mixed outcomes are out.** An action returning `some AsyncResponseEncodable`
  cannot branch render-vs-redirect. M2's form flows pull that answer; not now.
- **Params stay Vapor's** (`req.parameters.require`). Typed params arrive with
  the routes ADR.

## Rails analogue and the divergence

ActionController's `render` (implicit in most actions) plus `routes.rb`.
Diverges: (1) render is explicit and typed — no ivars; the template's
initializer is the contract, so a missing prop is a compile error; (2) routes
name methods, not `"posts#index"` strings, so a typo is a compile error;
(3) templates see a fenced `RenderContext`, never the request.

## Non-goal: the routes builder

`Root`, `Resources`, `Namespace`, `Get` (PRD §4.3) get a sibling ADR pulled by
M1 (#18), when Prose's `resources :posts, param: :slug do … end` needs them.
Until then generated apps and the fixture use Vapor routing directly, and the
generator is updated when that ADR lands.

## Rejected

- **`Template` refines `AsyncResponseEncodable`** (return the template
  directly): every component becomes a response, there's nowhere for a status,
  and CumulusView would have to import Vapor, breaking the `RenderContext`
  fence.
- **`req.render(template)`** (Vapor/Leaf idiom): workable and protocol-free,
  but diverges from the PRD sketch and M1 filters/injection need a
  `Controller` type anyway.
- **`@Controller` macro with `@Get("/")` attributes**: more magic than it's
  worth — duplicates the routes DSL and hides registration in macro expansion.
- **Designing the routes builder here**: speculative for M0, which needs one
  route.

## Consequences

- CumulusFixtures' `PagesController` becomes a `Controller` and drops its
  hand-built `Response`; `FixtureAppTests` pins the same HTML plus the charset.
- #12 (`cumulus new`) generates this controller shape and Vapor route
  registration.
- The cumulus-conventions skill documents the controller idiom.
- CumulusMail (depends on CumulusCore and CumulusView) is unaffected by the
  edge flip.

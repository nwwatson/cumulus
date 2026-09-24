---
title: "Routes DSL: RouteDefinition result builder, Resources/Root/Get, constrained catch-all, typed params, path helpers"
labels: [complexity:high, area:core, kind:feature, needs-adr]
depends_on: [11-design-routes-dsl]
---
## Milestone & why now
M1. The Prose route table in draft 11 is nine lines of `routes.rb`; every
port page (23–26) is registered through it, and `cumulus routes` (14)
reads it. Today `CumulusFixtures.configure` and `cumulus new`'s
`routes.swift` call `app.get(use:)` directly — ADR 0006 said the generator
is updated when this lands.

## App-developer API
Per ADR 0010 (11). The route table and controller shape in that draft.

## Rails analogue / deliberate divergence
See 11.

## Acceptance Criteria
- [ ] `RouteDefinition` with `Root`, `Resources(_:param:only:)`, `Get`,
      and the constrained catch-all compile and register with Vapor in
      declaration order; a request to each Prose M1 path reaches the named
      action (integration test over a fixture `Routes`).
- [ ] `only:` verification behaves as ADR 0010 decided; the negative case
      (an action listed but not defined) has a test at the layer the ADR
      chose (compile-fail fixture, or boot throws a typed error naming
      controller and action).
- [ ] Typed params reach the action as ADR 0010 decided; a missing or
      non-matching param is a 404, not a 500, and the not-found body is
      the same page 04's `ModelNotFound` renders.
- [ ] The catch-all `Get(":slug", constraint: .slug)` does not shadow
      `/feed`, `/sitemap`, `/robots`, `/up`, or `FileMiddleware` paths;
      `/Not-A-Slug` and `/a--b` are 404 by constraint; the test hits all
      of these.
- [ ] Path helpers (if ADR 0010 chose them) are generated per `Resources`
      and `Get`, usable in templates (`href={ Paths.post(slug: post.slug) }`)
      and in tests; a helper for an undeclared route does not exist
      (compile error).
- [ ] `before` filters run in declaration order before the action and can
      short-circuit by throwing; a filter's thrown `Abort` becomes the
      response (integration test).
- [ ] `CumulusFixtures` and `cumulus new`'s `routes.swift` use the DSL
      (`Root(PagesController.home)`); the generator build test and
      `FixtureAppTests` pass; ADR 0006's "plain Vapor until the routes
      ADR" notes in `Controller.swift`, the fixture README and the skill
      are updated.
- [ ] Route registration is deterministic and `app.cumulus.routeTable`
      exposes `[RouteEntry]` (method, path, controller, action) for 14.

## Tests
Integration (`CumulusCoreTests` with `VaporTesting`): the full Prose M1
table against stub controllers — every path, the catch-all matrix, filter
order, 404 shapes. Compile-fail fixture for the verification rule.
Generator build.

## Out of scope
`Namespace`, nested resources, `Resource` (singular), middleware stacks
beyond `before` (M2/M4). `cumulus routes` output (14).

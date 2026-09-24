---
title: "`cumulus routes`: print the app's route table with controller and action names"
labels: [complexity:medium, area:cli, kind:feature]
depends_on: [12-routes-dsl]
---
## Milestone & why now
M1. On the epic; `Sources/cumulus/CLI.swift` stubs it with "lands in M1".
Porting nine routes and a constrained catch-all without a way to see the
resulting table is how a shadowed route ships. Vapor's built-in `App
routes` prints method + path only; the DSL (12) knows controller and
action, and that is what the developer needs to see.

## App-developer API
```bash
cumulus routes [dir]
```
```
GET   /                    PostsController.index
GET   /posts               PostsController.index
GET   /posts/:slug         PostsController.show
GET   /authors             AuthorsController.index
GET   /authors/:handle     AuthorsController.show
GET   /feed                FeedsController.index
GET   /:slug               PagesController.show          constraint: slug
```

Mechanism: like `cumulus dev`, build `App` and run it with a framework-
registered `routes` subcommand (`App routes`) that prints
`app.cumulus.routeTable`; the CLI streams the output. No app code is
loaded into the CLI process.

## Rails analogue / deliberate divergence
`bin/rails routes`. Divergence: no `--grep`/`--expanded` until needed; the
table is what the type system already checked, so there is no
"unreachable route" category to print.

## Acceptance Criteria
- [ ] `cumulus routes` in a generated app prints one line per registered
      route, in registration order, columns aligned, with the helper name
      if ADR 0010 generates helpers.
- [ ] Exit non-zero with the build error when the app does not compile
      (reuse `Dev/Builder.swift`; subprocesses wait via
      `runToCompletion`, never bare `waitUntilExit()` — see the skill).
- [ ] The constrained catch-all shows its constraint; `Root` shows as `/`.
- [ ] The framework's `App routes` subcommand is registered by
      `app.cumulus.routes(…)` so the generated app needs no extra code.

## Tests
CLI test (`CUMULUS_GENERATOR_BUILD=1`): generate, run `cumulus routes`,
assert the generated app's single route line. Unit: table formatting with
a fixture `[RouteEntry]`.

## Out of scope
Filtering flags, JSON output, listing middleware.

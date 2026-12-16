---
name: cumulus-routes-dsl-facts
description: Verified facts for planning anything on the ADR 0010 routes DSL (#112/#113/#114 and the M1 port issues) — routing-kit DOES precondition on conflicting param names but only when the trie is built lazily at first request (boot-time RouteError still load-bearing), Vapor exports a `Routes` type that is ambiguous in test files, generic-init diagnostic wordings pinned on 6.4 + 6.2.4, where compile-fail fixtures for CumulusCore live, and the #112/#113/#114 scope split
metadata:
  type: project
---

Verified 2026-10-05 while planning #112, corrected 2026-10-06 in PR #152 review (Swift 6.4 macOS, swift:6.2-noble
= 6.2.4, vapor 4.122.x, routing-kit 4.9.3 per `Package.resolved`).

- **ADR 0010 §3 is right: routing-kit 4.9.3 preconditions on two
  parameter names at one trie position.** `TrieRouter.swift:236–241`
  (`Node.buildOrFetchChild`, `case .parameter`) traps with "It is not
  possible to have two routes with the same prefix but different parameter
  names"; `Wildcard.parameter(_:named:)` (176) always sets the name, so
  `setParameterName` (184–186) is never an overwrite. A 2026-10-05 probe
  claimed the opposite and was retracted in PR #152 review: Vapor builds
  the trie lazily in `DefaultResponder.init` on first `app.responder`
  access (first request / `app.testing().test`), so a probe that registers
  routes without serving one never reaches the precondition. The boot-time
  `RouteError.conflictingParameterNames` stays load-bearing because a typed
  error with nothing registered beats a trap at first request. Duplicate
  constant paths only log "[Routing] Overriding duplicate route". Never
  write a test that reaches the precondition (it kills the test process).
  Lesson: a "Vapor does/doesn't X" claim needs a probe that *serves a
  request*, and a checkout read at the `Package.resolved` revision with
  file:line — not a registration-only probe.
- **Vapor exports `public final class Routes`.** An app/fixture `enum
  Routes: RouteDefinition` shadows it *inside its own module* (fine), but a
  test file that imports both Vapor and that module gets `ambiguous use of
  'Routes'` on `Routes.self`; member lookups (`Routes.notes`) happen to
  resolve. Plans must spell `CumulusFixtures.Routes` / `App.Routes` in test
  targets. (Two-module swiftc probe.)
- **Optional-generic initializer diagnostics, identical on 6.4 and 6.2.4:**
  `Resources(param:, index: C.index, show: C.edit)` with a missing `edit`
  → `type 'PostsController' has no member 'edit'` plus `generic parameter
  'P' could not be inferred` on the same line (harness checks containment,
  so pin the first). Wrong arity → `cannot convert value of type
  '… (Req, String) async throws -> some Enc' to expected argument type …`.
  **Mixing two controllers is a refusal with no pinnable wording** (6.4:
  `failed to produce diagnostic for expression`; 6.2.4: `type of
  expression is ambiguous without a type annotation`) — never promise a
  compile-fail fixture for it. The `some`→`any` result conversion on a
  curried method reference `(C) -> (Req) async throws -> some P` passed to
  `(C) -> (Req) async throws -> any P` compiles; closure bodies erasing it
  need explicit parameter types or 6.4 emits "failed to produce
  diagnostic".
- **`Get<C, P>` with `P == Void` (no placeholder) vs `P:
  LosslessStringConvertible`:** `up.path("x")` → `type '()' cannot conform
  to 'LosslessStringConvertible'`; `page.path()` → `referencing instance
  method 'path()' on 'Get' requires the types 'String' and '()' be
  equivalent`. Same wording both toolchains. An existential
  `RouteBuilder` (`buildBlock(_: any RouteContent...) -> RouteList`,
  `buildExpression(_: some RouteContent) -> any RouteContent`) satisfies
  `@RouteBuilder static var body: some RouteContent` on a protocol.
- **Compile-fail fixtures for CumulusCore live in
  `Tests/CumulusDataTests/CompileFail/`** with a `routes-` prefix: the
  harness hard-codes that directory, uses `#expect` (so it cannot move to
  the `Testing`-free `CumulusTesting`), and `.build/debug` holds
  `CumulusCore`/`Vapor` modules too. Generalising the harness is a
  follow-up, not part of a feature plan.
- **Scope split decided in the #112 plan:** #112 writes the route handler
  as a linear closure (param → constraint → parse → filters → action →
  `encodeResponse`) with no hook; #113 wraps that body in `RequestScope`.
  #114 owns the `App routes` command override and all formatting; #112 only
  exposes `app.cumulus.routeTable`. ADR 0010 gaps resolved without an
  addendum: `ParamConstraint` is `CustomStringConvertible` ("slug"/"custom"),
  `Get` segments are `:name` or literal (no `*`/`**`), a second
  `routes(_:)` call appends and the duplicate check spans the table,
  encoding is RFC 3986 unreserved-only for segments and query parts.

**Why:** each of these was a probe or checkout read that contradicted or
sharpened the ADR/issue text; re-deriving them costs a container run.

**How to apply:** cite when planning #113, #114, #124–#126, any M2
`Namespace`/`Resources(in:)` work, or any test that names the app's
`Routes` type. Related: [[cumulus-fixture-and-test-facts]],
[[cumulus-swiftc-probe-method]], [[probe-language-claims]].

## Hidden routes and the prose-swift dependency (#260, 2026-12-08)

- **An unlisted route is `add(..., role: nil, ...)` in `Resources`/`Resource.collect`**
  (`listed: role != nil`): served, absent from `routeTable`, recorded in
  `HiddenRoutesKey` so the duplicate check still sees it. Duplicates are
  compared by placeholder-erased shape (`posts/new/edit` != `posts/:/edit`).
  `RouteError.duplicate`'s hint text is keyed on `method == "POST"` only.
- **Adding a hidden route breaks exact `app.routes.all` pins** — grep
  `routes\.all` in Tests/CumulusCoreTests and list which tables are hit
  (count pins sit in CRUDRoutesTests, MethodOverrideTests, RouteErrorTests,
  RoutesTests).
- **prose-swift depends on cumulus by path `../cumulus` = the main
  checkout**, never a worktree. Testing a companion port change against an
  unmerged branch means `git checkout --detach <branch>` there (and back),
  or a scratch copy with the path rewritten. The main checkout can lag
  origin/master.
- **An ADR number can change after the plan starts** (0036 -> 0037 here,
  taken by another branch): re-`ls docs/adr` before writing references, and
  expect the issue body to keep the old number.

## Nested routes (#391 / ADR 0064, 2026-12-15)

- **CumulusCoreTests does not link CumulusData or CumulusFixtures**: route
  suites declare stubs and tables in the test file and use `Int` ids, never
  `ObjectId`. An issue's "against the fixture app" means that idiom.
- **Exact `routeTable` pins per table** (`MemberRoutesTests.routeTableRows`):
  new route shapes get a new table in a new file, not more rows in an
  existing table.
- **The form-token guard wraps the whole handler**, so on a write a bad
  param with no token is 422, not 404: 404 cases need `formTokenBrowser`
  headers.
- **`duplicatePlaceholder` is computed per `PendingRoute` from its
  segments**, so any new two-placeholder route type is covered with no
  change; validation throws for the first offender in `body` order (a
  child-only table is needed to prove the child's own route is refused).
- Shared test helpers: `withAdminRoutes`, `Note`, `adminLog` live in
  `CRUDRoutesTests.swift`; `formTokenBrowser`/`formTokenHeaders` in
  `FormTokenTestSupport.swift`; top-level stub controller names are
  module-wide (grep before naming; `PostsController` is taken).
- Issue labels can price in the ADR: `complexity:high` + `needs-adr` with
  the ADR already accepted planned out as medium.

## Optional read actions are `any`, not `some` (#514, 2026-12-16)

- **Only `Root`, `Get` and `PostRoute` keep a `some` + `any` initializer
  pair** (required positional action). `Resources`, `Resource`,
  `NestedResources` and `NestedResource` type every optional read action
  `-> any AsyncResponseEncodable` with one initializer: an optional argument
  defaulting to `nil` cannot be opaque. An issue body that says "`show` is
  `-> some`" or "Resources keeps a some and an any initializer" is
  describing the app's action, or is wrong; plan `any` and flag it.
- **#194 is closed as a Dockerfile workaround**
  (`-Xswiftc -no-whole-module-optimization` until the base image is
  `swift:6.4`); the hang needs a generic opaque type (`Rendered<Page>`),
  so route tests that return `String` are safe.
- **ADR "provided for, added when a port pulls it" additions** need no
  `/design-api`; record them as a dated `*Amended <date> (#N): …*` note in
  the ADR (precedent: ADR 0040), and add a bare `- [ ] #N — Gap: …` line in
  the milestone ledger beside the port that pulled it, plus the dependency
  table row.
- New singular/nested route cases go in a new private table in
  `NestedRoutesTests.swift`; `DashboardController` exists only nested in
  `CRUDRoutesTests.swift`.

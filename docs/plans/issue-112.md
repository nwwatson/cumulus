# Issue #112: Routes DSL: RouteDefinition result builder, Resources/Root/Get, constrained catch-all, typed params, path helpers

## Understanding

Implement ADR 0010 (`docs/adr/0010-routes-builder.md`, accepted 2026-09-24,
extends 0006) minus the parts it explicitly fences to M2 (`Namespace`,
`Resources(in:)`, the five write roles) and minus the parts it hands to
#113 (`RequestLocal`, `RequestScope`, the fixture's filter) and #114 (the
`App routes` command and its formatting).

Concretely, CumulusCore gains:

- `RouteDefinition` (an `enum Routes: RouteDefinition` with a
  `@RouteBuilder static var body: some RouteContent`), `RouteContent`,
  `RouteBuilder` (`buildBlock` + `buildExpression` only), and the four
  route values `Root`, `Get`, `Resources`, `Group(before:)`.
- Typed member params: `func show(_ req: Request, slug: String)`; a
  non-parsing or constraint-failing value is a 404 before any filter runs.
- `ParamConstraint` with exactly one shipped constraint, `.slug`.
- `BeforeFilter` and `Group(before:)`, outer group first, argument order
  within a group, a thrown `Abort` becomes the response.
- Path helpers as methods on the route values (`Routes.posts.path(slug)`,
  `Routes.root.path()`, `.query([...])`) returning `RoutePath`.
- `app.cumulus.routes(Routes.self)` (throws `RouteError`) and
  `app.cumulus.routeTable: [RouteEntry]`.
- `Controller` gains its first requirement, `init()`.

And three consumers move onto it: `CumulusFixtures.configure`, `cumulus
new`'s `routes.swift`/`configure.swift`, and the "plain Vapor until the
routes ADR" notes in `Controller.swift`, the fixture README and the skill.

**Every "if ADR 0010 chose X" in the issue, resolved:**

| Issue wording | What ADR 0010 decided | Where in this plan |
|---|---|---|
| "`only:` verification behaves as ADR 0010 decided … compile-fail fixture, or boot throws" | Decision 1: there is no `only:`. The actions are labelled method references (`index:`, `show:`); an action the controller lacks is a **compile error**. The negative case is pinned with a compile-fail fixture, not an HTTP test. | Step 9, Test Strategy |
| "Typed params reach the action as ADR 0010 decided" | Decision 2: the member action's second argument, `P: LosslessStringConvertible & Sendable`. Collection actions keep ADR 0006's `(Request)` shape. Bad value → 404, no filter runs. | Steps 4–5 |
| "Path helpers (if ADR 0010 chose them)" | Decision 7: **yes**, but as methods on the route value (`Routes.posts.path(post.slug)`), not a generated `Paths` enum. The issue's `href={ Paths.post(slug: post.slug) }` is PRD §4.3's pre-ADR spelling; the ADR rejected the macro that would produce it. "A helper for an undeclared route does not exist (compile error)" is satisfied two ways: a `static let` nobody declared is an ordinary unresolved identifier, and `Get("up", …).path(_:)` (no placeholder) is a compile error — the latter is pinned by a fixture. | Step 6, Test Strategy |
| "Resources(_:param:only:)" (issue title/criterion 1) | `Resources(param:index:show:)` — no positional controller type, no `only:`. | Step 4 |
| "`Get(":slug", constraint: .slug)` does not shadow `/feed`, `/sitemap`, `/robots`, `/up`" | Decision 3 renamed those literals to `feed.xml`, `sitemap.xml`, `robots.txt` (no implicit `(.:format)`); the test table uses the ADR's spellings. Shadowing is prevented by the trie (constants before wildcard), not by declaration order. | Test Strategy |
| "a missing or non-matching param is a 404, not a 500, and the not-found body is the same page 04's `ModelNotFound` renders" | Both are `AbortError`s answered by Vapor's stock `ErrorMiddleware`, so "the same page" in M1 is the same JSON body shape (`{"error":true,"reason":…}`); there is no HTML error page in M1 and this plan does not add one. The DSL throws `Abort(.notFound)` as the ADR's handler sketch does. | Test Strategy |
| "`app.cumulus.routeTable` exposes `[RouteEntry]` (method, path, controller, action) for 14" | Decision 6 adds filters and the param check; the action column is the REST role for `Resources` rows and the source location for `Root`/`Get` rows. | Step 7 |

**Scope line against #113.** ADR 0010's handler sketch wraps filters →
action → `encodeResponse(for:)` in `RequestScope.run`, "#113's TaskLocal".
This issue writes the handler so those three steps run sequentially inside
one closure body and nothing else sits between them; #113 wraps that body.
No `RequestScope` stub, no hook protocol, no placeholder type here (CLAUDE.md
prime directive 2).

**Scope line against #114.** ADR 0010 §6 says `routes(_:)` "also
re-registers Vapor's `routes` command". Issue #114's criterion 4 claims that
registration ("registered by `app.cumulus.routes(…)` so the generated app
needs no extra code") and #112's Out of scope says "`cumulus routes` output
(14)". This plan exposes `routeTable` and leaves the command override to
#114 — Vapor's stock `routes` command keeps working meanwhile.

**[RETRACTED 2026-10-06 — the paragraph below is false; see "Review round 1
(PR #152)" under Plan Amendments. routing-kit 4.9.3 *does* precondition, at
`TrieRouter.swift:236–241`; the probe never booted the app, so the lazily
built trie was never reached. ADR 0010 §3 was right.]**

**Correction to the ADR's stated reason (not its decision), verified
against routing-kit 4.9.3 (`Package.resolved`):** ADR 0010 §3 says two
parameter names at one trie position are "Vapor's own `precondition`
crash, caught first". There is no such precondition —
`TrieRouter.Node.Wildcard.setParameterName(_:)` (`TrieRouter.swift:184–186`)
silently overwrites the earlier name, so the earlier route's
`req.parameters.get("slug")` returns `nil` and the DSL's guard turns it into
a 404 with no diagnostic. The boot-time `RouteError` the ADR requires is
therefore load-bearing, not a nicety; the decision stands.

**Pre-satisfied on `origin/master` (do not redo):** `app.cumulus` exists
(`Sources/CumulusCore/Cumulus.swift`, #103) with the `StorageKey` idiom in
`Sources/CumulusData/Models.swift`; `ModelNotFound` is an `AbortError`
(ADR 0013 §4); `CumulusTesting.TestDatabase` is the Mongo gate; the skill's
"Controllers and routing" section (`SKILL.md:280–342`) is already written
against ADR 0010 and needs one phrase changed. The compile-fail harness is
`Tests/CumulusDataTests/CompileFailTests.swift`.

**Branch drift:** this branch is 5 commits behind `origin/master`
(#149/#150/#151, ADR 0017 docs + CLAUDE.md pointer; no source overlap with
this issue). Step 0 rebases.

## Milestone

**M1 — Public Prose, read-only** (PRD §5: "routing/controllers … pages
catch-all"). The pull is `prose-rails/config/routes.rb:10–17, 30–32,
107–110`: `root "posts#index"`, `resources :posts, only: [:index, :show],
param: :slug`, `resources :authors … param: :handle`, `resources
:categories/:tags, only: [:show]`, `get "feed"/"sitemap"/"robots"`, `get
"up"`, and `get ":slug" => "pages#show", constraints: { slug:
/[a-z0-9]+(?:-[a-z0-9]+)*/ }`; plus `ApplicationController`'s one
`before_action` and the `*_path` helpers the public views call. Port issues
#124, #125 and #126 register through this DSL; #114 reads `routeTable`;
#113 attaches its filter to `Group(before:)`. Ledger: `docs/issues/m1/
README.md:104` (`- [ ] #112 — routes-dsl`).

## ADR Coverage

**ADR 0010** covers every app-developer-facing name this issue adds:
`RouteDefinition`, `RouteContent`, `RouteBuilder`, `Root`, `Get`,
`Resources(param:index:show:)`, `Group(before:)`, `BeforeFilter`,
`ParamConstraint` + `.slug`, `RoutePath` (+ `.query(_:)`), `RouteEntry`,
`RouteError`, `app.cumulus.routes(_:)`, `app.cumulus.routeTable`, and the
`Controller.init()` requirement (ADR 0006 said "adding a requirement is an
ADR, not a quiet change" — 0010 is that ADR). ADR 0006 covers the action
signature the DSL consumes.

**Gaps the ADR does not cover — resolved minimally here, each one a
reviewer may send back as "amend the ADR" (a new `extends 0010` record,
never an edit, per `docs/adr/README.md`):**

1. **A constraint's printable name.** The `cumulus routes` table in ADR 0010
   §6 shows `` `String`, `.slug` `` in the param-check column, but
   `ParamConstraint(_:)` takes only the closure, so a constraint has no
   name to print. Resolution: `ParamConstraint` is `CustomStringConvertible`;
   the shipped `.slug` describes as `"slug"`, one built with the public
   initializer describes as `"custom"`. No initializer signature change.
   Record this choice in the PR body; if the reviewer wants a `name:`
   label instead, that is an ADR addendum and #114's concern, not a
   blocker here.
2. **Wildcard segments in `Get` patterns.** The ADR speaks only of literal
   segments and `:name` placeholders. Resolution: a `Get` pattern segment is
   `.parameter(name)` when it starts with `:` and `.constant` otherwise —
   `*` and `**` are not interpreted (Vapor's `PathComponent(stringLiteral:)`
   would). Nothing in Prose needs them; see Non-Goals.
3. **Calling `routes(_:)` twice.** The ADR lists three boot errors. Resolution:
   a second call appends to the same table; the duplicate-route check runs
   across the accumulated table, so registering the same definition twice
   throws `RouteError.duplicate`. No fourth error case.
4. **Percent-encoding policy for `path(_:)` and `query(_:)`.** The ADR says
   "percent-encodes" without a set. Resolution: everything outside RFC 3986
   unreserved (`A–Z a–z 0–9 - . _ ~`) is encoded, in both path segments
   (so `/` inside a value becomes `%2F`, as Rails' `post_path("a/b")` does)
   and query keys/values. Pinned by `RoutePathTests`.
5. **The ADR's "mixing two controllers is a conversion error".** Probed
   2026-10-05: `Resources(index: PostsController.index, show:
   Admin.PostsController.show)` fails to compile on both toolchains, but
   the message is `failed to produce diagnostic for expression` (6.4) and
   `type of expression is ambiguous without a type annotation` (6.2.4) — a
   refusal with no pinnable wording. This plan does **not** add a fixture
   for it (`naming:` would have nothing stable to name); note it in the PR
   body as a known-ugly compiler diagnostic, not a design gap.

No `/design-api` is needed: nothing above adds syntax, a type, or a
signature the ADR did not already spell.

## Files to Touch

### CumulusCore (new `Sources/CumulusCore/Routing/` directory)

- `Sources/CumulusCore/Controller.swift` — add `init()` to the protocol;
  rewrite the doc comment: drop "no requirements"/"plain Vapor until the M1
  routes ADR", show the `Routes` registration and the member-action
  signature, cite ADR 0010 §6 for the requirement and SE-0418 as today.
- `Sources/CumulusCore/Inflections.swift` — add `String.underscored`
  (`SiteSettingsController` → `site_settings_controller`;
  `PostsController` → `posts_controller`; ASCII CamelCase → snake_case,
  Rails `String#underscore` minus the `::`/acronym rules nothing pulls).
  `Resources` strips the `Controller` suffix *before* underscoring.
- `Sources/CumulusCore/Routing/RouteDefinition.swift` — `public protocol
  RouteDefinition { associatedtype Body: RouteContent; @RouteBuilder static
  var body: Body { get } }`; `public protocol RouteContent: Sendable` with
  one requirement, `func collect(into registrar: inout RouteRegistrar)`,
  documented "implemented by the four route values; app code never calls
  it"; `public struct RouteRegistrar` (public type, `package`/internal
  members: the filter stack and the collected `[PendingRoute]`); `public
  struct RouteList: RouteContent` wrapping `[any RouteContent]`;
  `@resultBuilder public enum RouteBuilder { static func buildExpression(_:
  some RouteContent) -> any RouteContent; static func buildBlock(_: any
  RouteContent...) -> RouteList }` — and nothing else (no `buildOptional`,
  `buildEither`, `buildArray`: ADR 0010 §6).
- `Sources/CumulusCore/Routing/Root.swift` — `public struct Root<C:
  Controller>: RouteContent`; `init(_ action: (C) -> (Request) async throws
  -> some AsyncResponseEncodable, file: String = #fileID, line: Int =
  #line)`; `func path() -> RoutePath` (`/`). Registers `GET []`.
- `Sources/CumulusCore/Routing/Get.swift` — `public struct Get<C:
  Controller, P: Sendable>: RouteContent`. Two initializers: the
  collection form `where P == Void` (`Get("up", HealthController.show)`),
  and the member form `where P: LosslessStringConvertible`
  (`Get(":slug", PagesController.show, constraint: .slug)`); both take the
  defaulted `#fileID`/`#line`. Helpers: `path()` in `extension Get where P
  == Void`; `path(_ value: P)` in `extension Get where P:
  LosslessStringConvertible`. Pattern parsing: split on `/`, `:name` →
  placeholder, else constant; the placeholder count is checked at
  registration (`RouteError.placeholderCount`), not in `init`, because the
  pattern is a runtime string. (Probed 2026-10-05 on 6.4 and 6.2.4: the
  `P == Void` / `P: LosslessStringConvertible` split compiles and makes
  `up.path("x")` and `page.path()` compile errors — wording in Test
  Strategy.)
- `Sources/CumulusCore/Routing/Resources.swift` — `public struct
  Resources<C: Controller, P: LosslessStringConvertible & Sendable>:
  RouteContent`. General `init(param: String = "id", index: ((C) ->
  (Request) async throws -> any AsyncResponseEncodable)? = nil, show: ((C)
  -> (Request, P) async throws -> any AsyncResponseEncodable)? = nil)`, plus
  the collection-only overload `where P == String` taking a non-optional
  `index:` so `Resources(index: AuthorsController.index)` infers. Each
  initializer constructs `C()` once and erases the actions into stored
  `@Sendable` closures `(Request) async throws -> Response` /
  `(Request, P) async throws -> Response` that call
  `encodeResponse(for:)`. Segment = `String(describing: C.self)` minus a
  trailing `Controller`, underscored. Helpers: `path()` (collection; in
  debug `assert`s that `index` was given — ADR 0010 §7's stated soft spot)
  and `path(_ value: P)`. Registers `GET [segment]` when `index` is set and
  `GET [segment, .parameter(param)]` when `show` is set, in that order.
  (Probed 2026-10-05: the optional-generic initializer infers `C` and `P`
  from any single labelled reference, the `some`→`any
  AsyncResponseEncodable` result conversion on a curried method reference
  compiles, and nested `Admin.PostsController` describes as
  `PostsController`.)
- `Sources/CumulusCore/Routing/Group.swift` — `public struct Group:
  RouteContent`; `init(before: any BeforeFilter..., @RouteBuilder _ body:
  () -> RouteList)`; `collect` pushes its filters onto the registrar's
  stack (outer first, then argument order), collects the body, pops.
- `Sources/CumulusCore/Routing/BeforeFilter.swift` — `public protocol
  BeforeFilter: Sendable { func before(_ req: Request) async throws }`
  (ADR 0010 §4, Rails `before_action`).
- `Sources/CumulusCore/Routing/ParamConstraint.swift` — `public struct
  ParamConstraint: Sendable, CustomStringConvertible { public init(_ test:
  @escaping @Sendable (Substring) -> Bool); public static let slug }`.
  `.slug` hand-matches `/[a-z0-9]+(?:-[a-z0-9]+)*/` (ASCII lowercase
  letters and digits, single dashes, no leading/trailing dash, non-empty)
  with no `Regex`. Describes as `"slug"` / `"custom"` (ADR gap 1).
- `Sources/CumulusCore/Routing/RoutePath.swift` — `public struct
  RoutePath: Sendable, Hashable, CustomStringConvertible { public let
  description: String; public func query(_ pairs: KeyValuePairs<String,
  String?>) -> RoutePath }` — drops `nil` values, encodes keys and values
  (ADR gap 4), appends `?a=b&c=d`; a `query` on a path that already has
  one appends with `&`. Static `encodeSegment(_:)` is the one encoder both
  `path(_:)` and `query` use.
- `Sources/CumulusCore/Routing/RouteEntry.swift` — `public struct
  RouteEntry: Sendable, Hashable { method: HTTPMethod; path: String
  (display: "/", "/posts/:slug"); controller: String; action: String?
  (REST role, `nil` for Root/Get); file: String; line: Int; filters:
  [String]; parameter: String? (type name, e.g. "String"); constraint:
  String? ("slug") }`. Rails analogue: one row of `rails routes`.
- `Sources/CumulusCore/Routing/RouteError.swift` — `public enum RouteError:
  Error, Equatable, CustomStringConvertible { case
  placeholderCount(pattern: String, expected: Int, found: Int, file:
  String, line: Int); case duplicate(method: String, path: String); case
  conflictingParameterNames(path: String, names: [String]) }` with the
  message naming controller/location (ADR 0010 §3).
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — `extension
  Application.Cumulus { public func routes<R: RouteDefinition>(_ table:
  R.Type) throws; public var routeTable: [RouteEntry] { get } }` backed by
  a private `StorageKey` (the `Models.swift` idiom). Two phases: collect
  (`R.body.collect(into:)`) → validate (the three `RouteError`s, across the
  accumulated table) → register each pending route with
  `application.on(.GET, components, use:)`, appending its `RouteEntry`.
  The handler is the ADR's shape: read raw param → constraint → `P(raw)`
  (any failure `throw Abort(.notFound)`), then `for filter in filters {
  try await filter.before(req) }`, then the erased action, returning
  `Response`. The three steps sit in one closure body for #113 to wrap.

### Tests

- `Tests/CumulusCoreTests/RoutesTests.swift` (new) — the Prose M1 table
  against stub controllers; catch-all matrix; filter order and
  short-circuit; typed-param 404s; table determinism (see Test Strategy).
- `Tests/CumulusCoreTests/RoutePathTests.swift` (new) — helper strings,
  encoding, `query` nil-dropping, `Resources.path()` debug assertion is
  *not* tested (asserts cannot be caught in Swift Testing; say so in a
  comment).
- `Tests/CumulusCoreTests/RouteErrorTests.swift` (new) — the three boot
  errors via `#expect(throws:)`, plus "a second `routes(_:)` call with the
  same table throws `.duplicate`".
- `Tests/CumulusCoreTests/InflectionsTests.swift` — add `underscored`
  cases (`PostsController`, `SiteSettingsController`, `Posts`, `posts`,
  `HTMLPage` → `h_t_m_l_page` documented as the no-acronym rule, not a bug).
- `Tests/CumulusDataTests/CompileFail/routes-unknown-action.swift` and
  `routes-get-without-placeholder-path.swift` (new) + two cases in
  `Tests/CumulusDataTests/CompileFailTests.swift` — the harness's fixture
  directory is hard-coded to `Tests/CumulusDataTests/CompileFail/`, so
  CumulusCore's fixtures live there under a `routes-` prefix with a header
  comment saying why (moving the harness is a Non-Goal).
- `Tests/CumulusFixturesTests/FixtureAppTests.swift` — existing five cases
  stand unchanged in intent; add `routeTable` pin, a path-helper pin, and
  make the ModelNotFound 404 case also assert the `"error":true` body
  shape so the "same page" claim is explicit on both sides.

### Fixture app

- `Sources/CumulusFixtures/Routes.swift` (new) — `enum Routes:
  RouteDefinition { static let root = Root(PagesController.home); static
  let notes = Resources(param: "title", show: NotesController.show); static
  var body: some RouteContent { root; notes } }`. No `Group(before:)` —
  #113 adds the fixture's filter (its criterion 5).
- `Sources/CumulusFixtures/CumulusFixtures.swift` — replace the two
  `app.get` lines with `try app.cumulus.routes(Routes.self)`; doc comment
  drops "plain Vapor routing until the M1 routes ADR lands".
- `Sources/CumulusFixtures/Controllers/NotesController.swift` — `func
  show(_ request: Request, title: String)`; drop `parameters.require` and
  the "until the routes DSL (#112)" sentence.
- `Sources/CumulusFixtures/README.md` — "Two controllers, registered in
  `configure(_:)` with plain Vapor routing until the M1 routes DSL" →
  registered through `Routes` (`Routes.swift`, ADR 0010); add `Routes.swift`
  to the inventory; the `configure` paragraph says `app.cumulus.routes`.

### Generator (`cumulus new`)

- `Sources/cumulus/AppTemplate/app/config/routes.swift` — becomes `import
  CumulusCore; import Vapor; enum Routes: RouteDefinition { static var
  body: some RouteContent { Root(PagesController.home) } }` with the ADR
  0010 doc comment (Rails `config/routes.rb`; "a route you link to is a
  `static let`"). Same file name, so `NewCommandTests.generatedTree` is
  unchanged.
- `Sources/cumulus/AppTemplate/app/config/configure.swift` — `try
  routes(app)` → `try app.cumulus.routes(Routes.self)`; needs `import
  CumulusCore`.
- `Sources/cumulus/AppTemplate/app/controllers/PagesController.swift` —
  no change (free `init()`); `Tests/AppTests/AppTests.swift` — no change
  (same three routes/behaviours).

### Docs and ledger

- `.claude/skills/cumulus-conventions/SKILL.md:291` — "(ADR 0010;
  implemented by #112)" → "(ADR 0010, #112)". Nothing else in that section
  is wrong; do not restate it.
- `docs/issues/m1/README.md:104` — tick `#112 — routes-dsl`.

`Package.swift` — **no change**: `CumulusCoreTests` already links
`VaporTesting`; the compile-fail fixtures import `CumulusCore` and `Vapor`,
both of which `swift build` leaves in `.build/debug`.

## Order of Operations

0. `git fetch origin && git rebase origin/master` (5 commits behind; no
   source overlap). Confirm with `swift build` before touching anything.
1. **`Controller.init()` + `underscored`.** Add the requirement; build the
   whole package — the fixture's two controllers, `RenderedTests`'
   `ProbeController` and the template's `PagesController` all have the
   free initializer, so this must compile with zero other edits. Add
   `String.underscored` with its `InflectionsTests` cases.
2. **Core protocol layer** — `RouteDefinition.swift`, `BeforeFilter.swift`,
   `ParamConstraint.swift`, `RoutePath.swift`, `RouteEntry.swift`,
   `RouteError.swift`. Pure values, no Vapor registration yet.
   `RoutePathTests` can be written and run here.
3. **`Root` and `Get`** with their helpers and `collect(into:)`.
4. **`Resources`** — the two initializers, the erased closures, the segment
   derivation, both helpers.
5. **`Group(before:)`** and the registrar's filter stack.
6. **`app.cumulus.routes(_:)` / `routeTable`** — collect → validate →
   register; the handler closure (param → constraint → parse → filters →
   action → encode). Now `RoutesTests` and `RouteErrorTests` run.
7. **Fixture app** — `Routes.swift`, `configure`, `NotesController`, README;
   `FixtureAppTests` additions. Run `swift test --filter CumulusFixturesTests`
   with and without Mongo reachable (the `req.db` trap rule: every
   `/notes/…` case stays behind the `TestDatabase.isReachable()` gate).
8. **Generator** — `routes.swift`, `configure.swift`; then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
   (CLAUDE.md: required whenever the generator changes).
9. **Compile-fail fixtures** — the two `routes-*.swift` files and their
   `CompileFailTests` cases; run `swift test --filter CompileFailTests`
   after a full `swift build` (the harness reads `.build/debug`).
10. **Docs** — `Controller.swift` doc comment, skill phrase, ledger tick.
11. **Linux proof** — the CLAUDE.md container probe (`swift:6.2-noble`,
    native filesystem, `git archive "$(git write-tree)"` piped in, per the
    repo's established recipe): `swift build && swift test --filter
    'CumulusCoreTests|CumulusFixturesTests|CompileFailTests'`. The compile-
    fail wording below was already pinned on 6.2.4 (2026-10-05), so this
    run is confirmation, not discovery.
12. `/preflight`, `bin/check`, PR body states both results and the ADR-gap
    resolutions 1–5 above.

## Test Strategy

All Swift Testing; `VaporTesting`'s `withApp(configure:)` +
`app.testing().test(...)`. No Mongo is needed anywhere in `CumulusCoreTests`
(stub controllers return `String`, which is `AsyncResponseEncodable`);
the fixture's `/notes` cases keep their `TestDatabase` gate.

### `CumulusCoreTests` / `@Suite("Routes")` (`RoutesTests.swift`)

A private `enum ProseRoutes: RouteDefinition` that is ADR 0010's table
verbatim (`root`, `posts`, `authors`, `categories`, `tags`, `feed`,
`sitemap`, `page`, inline `robots.txt` and `up`), over nine stub
controllers whose actions return `"<Controller>#<action>"` or
`"<Controller>#show <param>"`. Filters are recorded in a
`Mutex<[String]>` (`import Synchronization`, already used in
`Sources/cumulus/Dev`) owned by the test and injected into the filter
values. Cases:

- **"every Prose M1 path reaches the named action"** — one request per
  ADR row: `/`, `/posts`, `/posts/hello-world`, `/authors`,
  `/authors/ada`, `/categories/swift`, `/tags/vapor`, `/feed.xml`,
  `/sitemap.xml`, `/robots.txt`, `/about`, `/up`; each body is the stub's
  marker and the member ones carry the param (criterion 1).
- **"literals beat the catch-all whatever the order"** — `/feed.xml`,
  `/sitemap.xml`, `/robots.txt`, `/up`, `/posts` reach their controllers,
  not `PagesController`, with `page` declared *first* in a second
  definition (pins the trie rule, not the declaration order).
- **"a `FileMiddleware` path is served before routing"** — temp dir with
  `tailwind.css`; `app.middleware.use(FileMiddleware(publicDirectory:))`;
  `/tailwind.css` is 200 with the file's bytes and `PagesController` is
  never invoked (criterion 4).
- **"the slug constraint 404s without reaching the action or a filter"** —
  `/Not-A-Slug`, `/a--b`, `/-a`, `/a-`, `/a_b`, `/ÄB` → 404, empty filter
  log, action not invoked; `/a`, `/a-b-c`, `/2024` → 200 (criterion 4).
- **"a literal segment with no index does not fall through"** —
  `/categories` → 404 (ADR 0010 §3's stated consequence).
- **"a non-parsing typed param is a 404, not a 500"** — a tenth stub
  `ThingsController` with `show(_:id: Int)` in `Resources(param: "id",
  show:)`: `/things/7` → 200 `"…show 7"`; `/things/abc` → 404; the body
  decodes as Vapor's error JSON with `error == true` and the response is
  `application/json` (criterion 3's "same page" half, see FixtureAppTests
  for the other half).
- **"filters run outer-first, then in argument order, before the action"**
  — `Group(before: A(), B()) { Group(before: C()) { … } }`; log is
  `["A", "B", "C", "action"]`; `/up` outside the group logs only
  `["action"]` (criterion 6).
- **"a filter's thrown `Abort` is the response and the action never runs"**
  — a filter throwing `Abort(.forbidden)`; 403, log lacks `"action"`.
- **"a bad param skips the filters"** — `/things/abc` with the group's
  filters attached: 404 and empty log (ADR 0010 §2 "no filter runs").
- **"registration is deterministic and the table matches"** —
  `app.cumulus.routeTable` equals the twelve expected `RouteEntry` values
  in ADR order (method, path, controller, action/nil, filters,
  parameter, constraint), and `app.routes.all.map(\.description)` is the
  same order; booting twice yields equal tables (criterion 8).

### `CumulusCoreTests` / `@Suite("RoutePath")`

`Routes.root.path() == "/"`, `posts.path() == "/posts"`,
`posts.path("hello-world") == "/posts/hello-world"`, `feed.path() ==
"/feed.xml"`, `page.path("about") == "/about"`, `posts.path("a/b c") ==
"/posts/a%2Fb%20c"`, `posts.path().query(["page": "2", "q": nil]) ==
"/posts?page=2"`, `query(["q": "a&b=c"])` encodes `&` and `=`, and an
`Int`-param resource's `path(7) == "/things/7"`. Also "`RoutePath` renders
through `HTMLBuffer.text` escaped like any value" — one probe template
writes `href={ Routes.posts.path("x") }` by hand through `HTMLBuffer`
(no CumulusView change; proves ADR 0010's claim).

### `CumulusCoreTests` / `@Suite("RouteError")`

`Get("feed", PagesController.show)` (member action, zero placeholders) →
`.placeholderCount(expected: 1, found: 0, …)`; `Get(":a/:b", …show)` →
`found: 2`; two `Get("up", …)` → `.duplicate`; `Get(":slug", …)` +
`Get(":handle", …)` → `.conflictingParameterNames(path: "/", names:
["slug", "handle"])`; registering `ProseRoutes` twice → `.duplicate`. Each
via `#expect(throws: RouteError.…)` inside `withApp`.

### Compile-fail fixtures (`CompileFailTests`, existing harness)

Both wordings were probed 2026-10-05 on Swift 6.4 (macOS) and 6.2.4
(`swift:6.2-noble`) and are identical on both:

- `routes-unknown-action.swift` — `Resources(param: "slug", index:
  PostsController.index, show: PostsController.edit)  // COMPILE-FAIL`;
  `naming: ["type 'PostsController' has no member 'edit'"]` (the line also
  emits `generic parameter 'P' could not be inferred`; the harness checks
  containment, so that is fine). Control (line removed) must typecheck
  warning-free, so the fixture declares a `Routes` body that uses the
  remaining values.
- `routes-get-without-placeholder-path.swift` — `let bad =
  Routes.up.path("x")  // COMPILE-FAIL`; `naming: ["cannot conform to
  'LosslessStringConvertible'"]` (the second diagnostic on the line is
  `cannot convert value of type 'String' to expected argument type '()'`;
  pin the first — it names the design's mechanism). A sibling assertion
  for the inverse, `Routes.page.path()`, is *not* a separate fixture:
  the harness takes one marked line per file, and ADR 0010 only promises
  the no-placeholder direction.

### `CumulusFixturesTests` / `FixtureAppTests`

- Existing `getRootRendersTheHomePage`, `unknownRouteIs404`,
  `connectsWhenTheTestServerIsReachable`, `foundNoteRenders` — unchanged
  (same URLs, same bodies). Not a regression: the DSL registers the same
  two `GET`s.
- `missingNoteIs404` — add `#expect(response.body.string.contains(
  "\"error\":true"))` beside the existing `No Note matches` check, so the
  ModelNotFound side of criterion 3 pins the same JSON shape
  `RoutesTests` pins for the DSL's 404.
- New "the route table is the fixture's two routes" — `routeTable` equals
  `[GET / PagesController, GET /notes/:title NotesController show
  parameter String]`; needs no Mongo (`configure` boots without one).
- New "path helpers" — `CumulusFixtures.Routes.notes.path("Ada Lovelace")
  == "/notes/Ada%20Lovelace"` and `.root.path() == "/"`. **Spell it
  `CumulusFixtures.Routes`:** probed 2026-10-05 — a type named `Routes` in a
  module that imports Vapor shadows `Vapor.Routes` *inside that module*,
  but a test file that imports both gets `ambiguous use of 'Routes'` on
  `Routes.self` (member lookups like `Routes.notes` happen to resolve;
  qualify anyway).

### Generator

`CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`:
`generatesTheTree` (unchanged list) and `generatedAppBuildsAndServesThePage`
(the generated `AppTests` still pass: `/` renders, `/robots.txt` from
`public/`, `/nope` 404). The CLAUDE.md rule makes this run mandatory for
this PR.

### Goldens

None change. No template-compiler behaviour is touched; `RoutePath` enters
templates as an ordinary `CustomStringConvertible` expression.

## Non-Goals

- **No `Namespace`, `Resources(in:)`, `Resource` (singular), nested
  resources, or the M2 roles (`new/create/edit/update/destroy`)** — ADR 0010
  §5; adding an unused label "for later" is a speculative API.
- **No `RequestScope`/`RequestLocal`, no hook protocol for #113, no
  `TaskLocal`.** Write the handler body linearly; #113 wraps it.
- **No `App routes` command override and no table formatting** — #114.
  Do not touch `Sources/cumulus/CLI.swift:35`.
- **No `Paths` enum, no macro, no `Mirror` scan of statics** — all three
  rejected in ADR 0010 §7. The issue's `Paths.post(slug:)` spelling is
  superseded.
- **No `path:` override on `Resources`, no `only:`, no
  `PostsController.self` argument** — ADR 0010 §1.
- **No `buildOptional`/`buildEither`/`buildArray` on `RouteBuilder`** — §6.
- **No `*`/`**` wildcard segments, no `.anything`/`.catchall` registration**
  (ADR gap 2). Nothing in Prose's routes.rb needs them.
- **No HTML 404 page, no custom `ErrorMiddleware`.** "Same page" in M1 is
  Vapor's JSON error body on both paths.
- **No absolute URLs** (`post_url`) — `RoutePath` stays origin-relative;
  #118/ADR 0012 own the origin.
- **No per-controller filters, no `after`/`around`, no `middleware:` on
  `Group`** — §4/§5.
- **Do not grow `CumulusFixtures` beyond `Routes.swift`** — no
  `Group(before:)`, no third controller, no Prose-shaped routes (README
  growth rule; #113 adds the filter).
- **Do not regenerate or edit `~/Projects/full-stack-vapor/prose-swift`** —
  its `routes.swift` still says `app.get(use:)`; the port issues #124–#126
  move it (the port is never regenerated).
- **Do not move or generalise the compile-fail harness** into a shared
  target (it uses `#expect`, and `CumulusTesting` is deliberately
  `Testing`-free). Two fixtures under `CumulusDataTests/CompileFail/` with a
  `routes-` prefix is the smallest change; file a follow-up if a third
  target ever needs the harness.
- **Do not edit ADR 0010** for the routing-kit precondition correction or
  gaps 1–5 — accepted records are never edited; the PR body records them,
  and the reviewer decides whether an `extends 0010` record is wanted.
- **Do not add `Regex`** for `.slug` (ADR 0010 §3 says hand-matched) and do
  not add a Foundation `CharacterSet`-based encoder that differs by
  platform — encode with an explicit unreserved-byte check over UTF-8.

## Risks

- **Routing-kit 4.9.3 silently overwrites a wildcard's parameter name**
  (see Understanding). *[Retracted 2026-10-06: it preconditions instead —
  the symptom of a skipped check is a trap at the first request, not a
  404; see Plan Amendments, Review round 1.]* If the
  `.conflictingParameterNames` validation is skipped or ordered after
  Vapor registration, the symptom is a 404 on a route that `routeTable`
  says exists — verify the check runs on the collected table *before* any
  `app.on`.
- **`Routes` is ambiguous in test files that import Vapor** (probed). The
  fixture test and any future `AppTests` must qualify
  (`CumulusFixtures.Routes`, `App.Routes`); inside the app module it is
  fine.
- **Existential result conversion against the real `AsyncResponseEncodable`.**
  The `some`→`any` conversion on a curried method reference was probed with
  a stand-in protocol; Vapor's protocol refines `VaporSendableMetatype`.
  Step 4's first build settles it; if it fails, store the actions as
  generic `R: AsyncResponseEncodable` per initializer and erase to
  `(Request) async throws -> Response` immediately — same public surface.
- **`Controller.init()` is a source-breaking requirement** for any
  conformer with stored properties and no explicit `init()`. All five
  conformers in the repo have the free initializer; the Prose port has one
  (`PagesController`). Step 1 builds the whole package first so the break
  surfaces before the DSL exists.
- **`-warnings-as-errors` under the compile-fail positive control**: the
  control fixture (marked line removed) must typecheck with no warnings —
  an unused `let` or an unused import in the fixture fails the control, not
  the negative. Keep the fixtures minimal and use every declared value.
- **Swift Testing runs suites in parallel**: the filter log must be
  per-test (owned by the test, passed into the filter values), never a
  static — otherwise `RoutesTests` cases race.
- **`assert` in `Resources.path()` for a missing collection action** cannot
  be tested; a reviewer may ask for a `precondition` or a typed trap
  message instead. Keep the ADR's debug-`assert` wording and note the
  untestability in the test file.
- **Generator build is ~3 minutes** and needs the test database for the
  nested `swift test`; the `swift build` half always runs. Budget it.
- **The compile-fail harness depends on `.build/debug` layout**; run the
  suite after a full `swift build`, not `--skip-build` from a stale tree.

## Complexity Assessment

**high** — the surface is ten new public types with generic inference
subtleties already probed, a two-phase registrar, a handler closure that
#113 must be able to wrap unchanged, three consumers (fixture, generator,
docs) and five test suites across three targets, plus a Linux run and the
mandatory generator build; nothing is individually hard, but the number of
compile-time contracts that must all hold at once (inference, `P == Void`
split, `init()` break, result conversion, name shadowing) makes it a
multi-session change rather than a medium one.

## Plan Amendments

2026-10-05, approved by the user, after the step 11 Linux probe:

- **(a) `@Sendable` on the action parameter types of `Root`, `Get` and
  `Resources`** — e.g. `@escaping @Sendable (C) -> @Sendable (Request) async
  throws -> some AsyncResponseEncodable`. The route values are `Sendable`
  (`RouteContent: Sendable`, stored as `static let`) and their bound actions
  are captured into Vapor's `@Sendable` handler, so non-`@Sendable` function
  parameters do not compile under Swift 6. Call sites are unchanged: SE-0418
  infers a `Sendable` controller's method reference as `@Sendable`.
- **(b) `"-swift-version", "6"` added to `CompileFailTests.typecheckArguments`**
  — fixtures typecheck in Swift 6 mode like every repo target. In swiftc's
  default Swift 5 mode, SE-0418's inference is off, so passing a method
  reference to (a)'s `@Sendable` parameters warns; macOS 6.4 does not promote
  that warning under the control's `-warnings-as-errors`, but 6.2.4
  (`swift:6.2-noble`) does, failing both `routes-*` positive controls. All
  five fixtures pass in Swift 6 mode on both toolchains.
- **(c) `Resources` initializers take defaulted `file: String = #fileID,
  line: Int = #line`** — accepted, so `RouteEntry.file`/`line` locate the
  declaration instead of `Resources.swift`. To be noted in the PR body as
  public API ADR 0010 does not spell out.
- **(d) Smaller deviations:**
  - `Group`'s closure parameter is labelled `body:` (a parameter after a
    variadic needs a label); callers use a trailing closure, so call sites
    are unchanged.
  - The fixture test spells helpers `Routes.root`/`Routes.notes`:
    `CumulusFixtures.Routes` resolves to a member of the module's `public enum
    CumulusFixtures`, which shadows the module name.
  - `RoutesTests`' filter log is per-test but injected through `app.storage`,
    since a static `RouteDefinition` body cannot capture per-test values.
  - Test stubs and `ProseRoutes`/`FilterRoutes` are internal (shared by the
    three CumulusCore route suites); `RouteEntry` hashes `HTTPMethod` by
    `rawValue` (it is not `Hashable`); `constraint:` is `ParamConstraint? =
    nil`; the placeholder fixture's marked line sits in a function returning
    `[good]` so the control has no unused value.

### Review round 1 (PR #152), 2026-10-06

Review: <https://github.com/nwwatson/cumulus/pull/152#issuecomment-6003819851>.
No blocking findings. Two should-fixes and one nit for the implementer;
the plan and planner memory corrections in this round are the planner's
and are already done (the inline `[RETRACTED …]` markers in Understanding
and Risks above, and
`.claude/agent-memory/issue-planner/project_routes_dsl_facts.md`). Nit 2
(the `routes` command deferral to #114) is covered by the PR body and
needs no work.

#### Retraction: routing-kit *does* precondition on conflicting names

The Understanding paragraph "Correction to the ADR's stated reason" and
the first Risks bullet were false, and the PR body repeats them. Verified
2026-10-06 against the checkout at the `Package.resolved` revision
(routing-kit 4.9.3, `1a10ccea`):

- `.build/checkouts/routing-kit/Sources/RoutingKit/TrieRouter.swift:236–241`
  (`Node.buildOrFetchChild`, `case .parameter`): when the position already
  has a wildcard with a parameter name, `precondition(existingName == name,
  "It is not possible to have two routes with the same prefix but
  different parameter names, …")`. `Wildcard.parameter(_:named:)` (line
  176) always sets the name on a fresh wildcard, so `setParameterName(_:)`
  (184–186, the lines the plan cited) is only reached when no name exists
  yet. There is no overwrite path.
- Why the 2026-10-05 probe missed it: Vapor builds the trie in
  `DefaultResponder.init` (`vapor/Sources/Vapor/Responder/DefaultResponder.swift:23`),
  which runs lazily on first `app.responder` access — the first request
  or `app.testing().test(...)`. A probe that registered two routes and
  read `app.routes.all` without serving never constructed the trie.

ADR 0010 §3 ("Vapor's own `precondition` crash, caught first") was right.
The decision is unchanged and the boot-time
`RouteError.conflictingParameterNames` stays load-bearing for the reason
the ADR gives: a typed error from `routes(_:)` with nothing registered
beats a `precondition` trap at the first request. The Non-Goals bullet
"Do not edit ADR 0010 for the routing-kit precondition correction" still
holds, now because there is no correction to record. The PR body's
"Correction to ADR 0010's reasoning" paragraph must be replaced by this
retraction, citing the `TrieRouter.swift` lines.

#### Should-fix 1: reword the two comments that repeat the false claim

Files:

- `Sources/CumulusCore/Routing/Cumulus+Routes.swift:95–96` — replace
  "Vapor's trie keeps one name per wildcard position; routing-kit silently
  overwrites an earlier name, so check it here." with, in substance:
  "Vapor's trie keeps one name per wildcard position and traps
  (`precondition`, routing-kit `TrieRouter.buildOrFetchChild`) when a
  second name arrives — at the first request, when the trie is built.
  Check here so the failure is a typed error at boot with nothing
  registered."
- `Sources/CumulusCore/Routing/RouteError.swift:12–13` — replace "Vapor's
  router keeps only the last name, so the first route would 404 with no
  diagnostic." with, in substance: "Vapor's router would trap
  (`precondition`) when it builds its trie at the first request; this is
  the same refusal as a typed error at boot."

Order: do this first; it is comment-only and the rest of the round builds
on the corrected wording. Keep `swift-format lint` clean (line width).

Test: none new. `swift build` (warnings are errors) and the existing
`RouteErrorTests/conflictingParameterNamesThrow` stay green. Do **not**
add a test that reaches Vapor's precondition — a trap kills the test
process, and the point of the boot-time check is that no test ever gets
there.

#### Should-fix 2: a cross-call parameter-name conflict test

File: `Tests/CumulusCoreTests/RouteErrorTests.swift` only.

1. Add a private definition beside the existing ones:

   ```swift
   /// A root-level placeholder whose name conflicts with `ProseRoutes.page`.
   private enum HandleAtRootRoutes: RouteDefinition {
       static var body: some RouteContent {
           Get(":handle", PagesController.show)
       }
   }
   ```

   `ProseRoutes` (`RoutesTests.swift:140–`) is internal and already used
   by this suite; its `page = Get(":slug", PagesController.show,
   constraint: .slug)` is the root-level `:slug` the new definition
   collides with.

2. Add the case to `@Suite("RouteError")`, modelled on
   `aSecondCallWithTheSameTableThrows`:

   ```swift
   @Test("a second routes(_:) call that renames a registered placeholder throws")
   func aSecondCallWithAConflictingNameThrows() async throws {
       try await withApp { app in
           try app.cumulus.routes(ProseRoutes.self)
           #expect(throws: RouteError.conflictingParameterNames(path: "/", names: ["slug", "handle"])) {
               try app.cumulus.routes(HandleAtRootRoutes.self)
           }
           #expect(app.cumulus.routeTable.count == 12)
           #expect(app.routes.all.count == 12)
       }
   }
   ```

   The `names` order is pinned by `RouteError: Equatable`: `validate(_:after:)`
   walks `existing` before the new routes, so the registered `slug` is
   first. If an implementer is tempted to make `names` order-free, do not
   — the order tells the user which name was already there.

3. Update the suite's doc comment ("Each leaves Vapor's router empty") to
   say each leaves Vapor's router and `routeTable` as they were, since the
   two cross-call cases leave twelve routes in place.

Mutant probe (run, confirm, revert — do not commit): in
`Cumulus+Routes.swift` change `let all = existing.map { … } + routes.map
{ … }` to `let all = routes.map { … }`. The new definition alone has no
conflict, so the second call succeeds: `#expect(throws:)` records "an
error was expected but not thrown" and both counts read 13. Note
`aSecondCallWithTheSameTableThrows` fails under the same mutant (the
duplicate check shares `all`); a second mutant that keeps `existing` in
`registered` but skips it in `placeholderNames` is what the new case
catches alone. Run with `swift test --filter RouteErrorTests`.

No Mongo, no goldens, no fixture change. `CumulusCoreTests` stays
Mongo-free.

#### Nit 1: say how many controller instances there are, accurately

What the code does (verified): `C()` is called inside the route value's
initializer — `Root.swift:23`, `Get.swift:58` and `:91`, `Resources.swift:41`
— so there is **one controller instance per route value**, built when
that value is constructed and reused by every request the value serves.
A `Resources` value shares its single instance between `index` and
`show`. Two route values on the same controller (`ProseRoutes.root` and
`ProseRoutes.posts` both bind `PostsController`) hold two instances. A
`static let` route value is constructed on its first use, which is
normally `body` being read inside `routes(_:)` but is earlier if a
template calls `Routes.posts.path()` first — so "at registration" is
approximately, not exactly, true; "when the route value is first used" is
exact.

Three spellings today: ADR 0010 §6 (line 332) "one per controller type at
registration and reuses it"; `Sources/CumulusCore/Controller.swift:30–31`
"one per route value at registration and reuses it";
`.claude/skills/cumulus-conventions/SKILL.md:311–312` "instantiates it
once at registration".

Files:

- `Sources/CumulusCore/Controller.swift:30–31` — "it creates one instance
  per route value (a `Resources` shares one between its actions) when the
  value is first used — normally inside `routes(_:)` — and reuses it for
  every request (ADR 0010 §6)."
- `.claude/skills/cumulus-conventions/SKILL.md:311–312` — "the DSL
  instantiates it once per route value, when the value is first used, and
  reuses it. Controllers stay stateless structs."
- **Not** `docs/adr/0010-*.md`: accepted ADRs are never edited
  (`docs/adr/README.md`). The ADR's "one per controller type" differs
  from the code's "one per route value"; the PR body records the
  difference as a wording gap and leaves an `extends 0010` addendum to
  the reviewer's judgement. Nothing observable depends on it while
  controllers are stateless.

Test: none — doc comments and a skill file. `swift build` for the comment
edit; the skill is not compiled.

#### Order of operations for the round

1. Should-fix 1 comment rewording (two files).
2. Should-fix 2 test; `swift test --filter RouteErrorTests`; mutant
   probe; revert the mutant.
3. Nit 1 wording in `Controller.swift` and `SKILL.md`.
4. `swift format lint` on the touched Swift files, then `bin/check`;
   state the result in the PR body.
5. PR body: replace the "Correction to ADR 0010's reasoning" paragraph
   with the retraction above (cite `TrieRouter.swift:236–241`), and add
   the Nit 1 wording note. Stage explicit paths — the versioned planner
   memory fix under `.claude/agent-memory/issue-planner/` ships in the
   same PR.

Non-goals for the round: no change to `validate(_:after:)` or
`RouteError` cases, no test that triggers Vapor's precondition, no ADR
edit, no `routes` command work (#114).

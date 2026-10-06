# Issue #113: Request context: `Current`-style TaskLocals populated by a before filter (site settings and navigation on every page)

## Understanding

Every public Prose page renders a layout that reads per-request state the
page itself never receives: `SiteSetting.current` (called from
`app/helpers/site_helper.rb` on every render — `site_name`, `theme_mode`,
fonts, colours) and `Page.navigation` for the masthead
(`app/views/layouts/application.html.erb:54–56`). In Cumulus a layout is a
typed template with no database in reach, so the value has to be handed
from a before filter to the render through something scoped to the request.
ADR 0010 decision 4 already designed that something: a `RequestLocal<Value>`
declared as a `static let` in app code, set and read through `.value`, and
one `RequestScope` the router opens around filters → action →
`encodeResponse(for:)`.

This issue implements exactly what ADR 0010 hands it ("#113 owns the
storage: a `TaskLocal`-bound, `Mutex`-guarded box, `Value: Sendable`"):

1. `RequestLocal<Value: Sendable>` — a `final class` (its identity is the
   storage key) capturing `#fileID`/`#line` at init; `value` traps with a
   message naming the declaration site when read outside a scope or before
   anything set it.
2. `RequestScope.run` — opens the one scope. The routes runtime (#112,
   merged as PR #152 on `origin/master`) already runs param check → filters
   → action-with-`encodeResponse` in one closure body "for #113 to wrap"
   (`docs/plans/issue-112.md` "Scope line against #113"); this issue wraps
   that body and nothing else.
3. The fixture's one `RequestLocal` and one `BeforeFilter`, read by its
   layout — the README growth rule's "only integration test of scope".
4. One doc line on `RenderContext` pointing at `RequestLocal` as the
   app-side mechanism. `RenderContext` itself is unchanged.

**Interpretation flags.**

- **The issue's sketch is superseded.** `@RequestLocal static var site:
  SiteSetting` does not compile in Swift 6 language mode (ADR 0010 §4
  "Correction to #113's sketch": the wrapper's backing `static var` is
  nonisolated global mutable state). Plan against the ADR's spelling,
  `static let site = RequestLocal<SiteSetting>()` with `.value`. Every
  place the issue says `@RequestLocal` read "`RequestLocal`".
- **"A thrown typed error is preferred"** (criterion 1) is overruled by ADR
  0010 §4: "Reading a value outside a scope, or before any filter has set
  it, **traps**." A throwing getter would make every template read a `try`
  and every `{ Current.site.value.name }` interpolation a throwing
  expression the compiler's `buffer.text(_:)` emission cannot host. The
  issue allows the trap "if the message is exact"; this plan pins the exact
  message with Swift Testing exit tests (probed, see Test Strategy).
- **"Naming the property and the filter that should have set it"**
  (criterion 1): Swift cannot recover a static's name from its value or
  know which filter was meant to set it. The ADR's answer is the
  declaration site (`CumulusFixtures/Current.swift:14`) plus the value
  type; the message says "a `BeforeFilter` on the route's `Group`" in the
  neutral form, naming no filter.
- **The fixture filter cannot touch the database.** `CumulusFixtures`
  boots without a database when Mongo is unreachable and `req.db` traps
  then (`Sources/CumulusFixtures/CumulusFixtures.swift`), so the fixture's
  `LoadSiteContext` sets a constant `SiteContext(name:)`, not a Mongo
  read. The Prose shape (`SiteSetting.single(on:)`, `Page.navigation`) is
  #123's, in the port. The write-on-read fence the issue names
  (`first_or_create!` → a boot-time error in the port) is #121/#123's
  concern; nothing here reads a settings document.
- **Branch drift.** The automation cut `automated/issue-113-fe0b1e` from
  `fed4cfb`, four commits behind `origin/master` (`4e5c6c2`, the #112
  merge). Everything below is written against `origin/master`; step 0 is
  the rebase. Without it there is no `Routing/` directory to wrap.

## Milestone

**M1** (docs/PRD.md §5). Prose need: `app/helpers/site_helper.rb`
(`site_name`, `theme_mode`, `background_style_tag`,
`typography_style_tag` — every one calls `SiteSetting.current`, on every
render) and `app/views/layouts/application.html.erb:54–56`
(`Page.navigation.each … page_path(nav_page.slug)`), both read by the
layout every public page wraps. Ledger: `docs/issues/m1/README.md` line
105 (`origin/master`), `- [ ] #113 — request-context`. #123
(port-public-layout-and-components) is blocked on this.

## ADR Coverage

**ADR 0010 (accepted 2026-09-24) covers the whole surface** — decision 4,
"Request context (#113, absorbed)", plus its Consequences: "#113 no longer
needs its own ADR. It implements `RequestLocal`, `RequestScope`, and the
fixture's one filter against decision 4. Its sketch's `@RequestLocal
static var` spelling is superseded." The app-developer API this issue
introduces is exactly the ADR's: `RequestLocal<Value>()` with `.value`,
set in a `BeforeFilter`, read in actions and templates; the
`cumulus-conventions` skill (`.claude/skills/cumulus-conventions/SKILL.md:327–331`)
already documents that spelling.

**The `needs-adr` label is stale.** The ledger's rule (`docs/issues/m1/README.md`,
"needs-adr on implementation drafts (…12–13…) comes off when the design
issue ahead of them lands") was applied to #112 when #111 closed and
should be applied to #113 the same way; `/implement-issue` refuses the
issue until it is removed. This plan does not touch GitHub; whoever runs
the pipeline removes the label citing ADR 0010.

`RequestScope.run` is public (apps and tests that render a layout outside
a request — `FixtureTemplateTests`, later mailers — need it). The ADR's
handler sketch names `RequestScope.run` by that spelling, so it is covered,
not new. No ADR gap.

## Files to Touch

Framework (`origin/master` tree):

- `Sources/CumulusCore/Routing/RequestLocal.swift` — **new.** `public final
  class RequestLocal<Value: Sendable>: Sendable` with `let file: String`,
  `let line: Int`, `public init(file: String = #fileID, line: Int =
  #line)`, and `public var value: Value { get set }`. Getter: no scope →
  `fatalError(unscopedMessage("read"))`; scope but no entry →
  `fatalError(unsetMessage)`; else the stored value. Setter: no scope →
  `fatalError(unscopedMessage("set"))`; else store. Two `internal`
  message builders (`unscopedMessage(_ verb: String)`, `unsetMessage`) so
  `@testable` tests pin the strings without a subprocess. Rails analogue
  in the doc comment: `ActiveSupport::CurrentAttributes`. Documents why it
  is a class (identity is the key; `static let` makes one per process) and
  why `fatalError` not `preconditionFailure` (the message must survive
  `-O`).
- `Sources/CumulusCore/Routing/RequestScope.swift` — **new.** `public enum
  RequestScope` with `final class Box: Sendable { let values =
  Mutex<[ObjectIdentifier: any Sendable]>([:]) }` (internal), `@TaskLocal
  static var current: Box?` (internal), and two public `run` overloads:
  `static func run<T>(_ body: () async throws -> T) async rethrows -> T`
  and `static func run<T>(_ body: () throws -> T) rethrows -> T`, each
  `$current.withValue(Box()) { … }`. `import Synchronization` — first use
  in a framework target; platform is `.macOS(.v15)` so `Mutex` is
  available, and it links on `swift:6.2-noble` (probed).
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — `RouteHandler.collection`
  and `.member`: wrap the `for filter … / return try await action(…)`
  body in `try await RequestScope.run { … }`. The param guard stays
  *outside* the scope (a bad param is a 404 before any filter runs, ADR
  0010 §2, and nothing reads a local before a filter). Update the
  `RouteHandler` doc comment: "…in one body, inside one `RequestScope`".
- `Sources/CumulusCore/Routing/BeforeFilter.swift` — doc comment: the
  sentence "A filter can read the request and throw" gains "and set
  ``RequestLocal``s the action and its template read". No code change.
- `Sources/CumulusView/RenderContext.swift` — doc comment only, one line
  under the growth policy: per-request values a template reads (site
  settings, navigation) are *not* context members; they are
  `RequestLocal`s set by a before filter (CumulusCore, ADR 0010 §4). The
  struct body is untouched (criterion 4).

Fixture:

- `Sources/CumulusFixtures/Current.swift` — **new.** `struct SiteContext:
  Sendable, Equatable { let name: String }` and `enum Current { static let
  site = RequestLocal<SiteContext>() }`. Doc comment names the subsystem
  and issue (README growth rule).
- `Sources/CumulusFixtures/Filters/LoadSiteContext.swift` — **new.**
  `struct LoadSiteContext: BeforeFilter { static let site =
  SiteContext(name: "Cumulus Fixture"); func before(_ req: Request) async
  throws { Current.site.value = Self.site } }`. A `static let` so tests
  assert against the value the route serves (the `PagesController.note`
  pattern). Constant, not a Mongo read — see Understanding.
- `Sources/CumulusFixtures/Routes.swift` — `body` becomes
  `Group(before: LoadSiteContext()) { root; notes }`.
- `Sources/CumulusFixtures/views/layouts/public.html` — `<title>{ title }
  - { Current.site.value.name }</title>` (ASCII hyphen; the one read that
  proves the scope reaches the layout).
- `Sources/CumulusFixtures/README.md` — Inventory gains "**One request
  local and one filter**" (`Current.site`, `LoadSiteContext`, read by the
  layout's `<title>`; the only integration test of ADR 0010 §4's scope);
  the route-table bullet mentions the `Group`; the `configure` paragraph is
  unchanged.

Tests:

- `Tests/CumulusCoreTests/RequestLocalTests.swift` — **new** suite
  `"RequestLocal"` (see Test Strategy).
- `Tests/CumulusFixturesTests/FixtureAppTests.swift` — route-table case:
  `filters.isEmpty` → `filters == ["LoadSiteContext"]`; the two
  `renderedHTML()` comparisons wrap in `RequestScope.run`; one new case
  asserts the served `<title>` carries `LoadSiteContext.site.name`.
- `Tests/CumulusFixturesTests/FixtureTemplateTests.swift` — the three
  cases that render `PagesHome`/`Layouts.Public` wrap in the sync
  `RequestScope.run` and set `Current.site.value`; the expected literal
  gains ` - Cumulus Fixture` in the title.

Docs:

- `docs/issues/m1/README.md` — tick line 105 (`#113 — request-context`).
  No new box.

Not touched: `Rendered.swift` (already called inside the handler body;
nothing to change), `Controller.swift`, `Group.swift`, `RouteEntry.swift`,
`Package.swift` (CumulusCoreTests already depends on CumulusView and
VaporTesting; no new dependency), `Sources/cumulus/AppTemplate/**` (see
Non-Goals), the skill (already documents the spelling).

## Order of Operations

0. `git fetch origin && git rebase origin/master` (branch is four commits
   behind; `Sources/CumulusCore/Routing/` does not exist on the branch).
   Verify `git log --oneline -1` shows `4e5c6c2` or later as the base.
1. Add `RequestScope.swift` and `RequestLocal.swift`. The shape below
   compiled clean under `-warnings-as-errors`, Swift 6 mode, on Swift 6.4
   (macOS) and `swift:6.2-noble` during planning; keep to it:

   ```swift
   public final class RequestLocal<Value: Sendable>: Sendable {
       let file: String
       let line: Int
       public init(file: String = #fileID, line: Int = #line) { … }
       public var value: Value {
           get {
               guard let box = RequestScope.current else { fatalError(unscopedMessage("read")) }
               guard let stored = box.values.withLock({ $0[ObjectIdentifier(self)] }) else { fatalError(unsetMessage) }
               // Only `Value` is ever stored under this instance's identity (see `set`).
               return stored as! Value
           }
           set {  // plain `set`: `nonmutating` is an error on a class
               guard let box = RequestScope.current else { fatalError(unscopedMessage("set")) }
               box.values.withLock { $0[ObjectIdentifier(self)] = newValue }
           }
       }
   }
   ```

   Exact message strings (tests pin them verbatim; `SiteContext` and
   `CumulusFixtures/Current.swift:14` below are illustrative — the real
   text is `String(describing: Value.self)` and `"\(file):\(line)"` as
   captured by the initializer):
   - unscoped: `RequestLocal<SiteContext> declared at CumulusFixtures/Current.swift:14 was read outside a request scope; only before filters, the action and the render it returns run inside one — wrap other callers in RequestScope.run` (the verb is `read` from the getter, `set` from the setter).
   - unset: `RequestLocal<SiteContext> declared at CumulusFixtures/Current.swift:14 was read before anything set it; set .value in a BeforeFilter on the route's Group`.
   `swift build` — CumulusCore compiles.
2. Wrap the two `RouteHandler` closure bodies in `try await
   RequestScope.run { … }` (param guard stays outside). `swift build`, then
   `swift test --filter RoutesTests` — every #112 case still passes
   (filters still log in order, 404s still skip filters).
3. Write `RequestLocalTests` (step-by-step below) and run `swift test
   --filter RequestLocalTests`. Write the scope/filter tests first and
   watch the "outside a scope" exit tests fail with the wrong message if
   the string drifts.
4. Fixture: `Current.swift`, `Filters/LoadSiteContext.swift`, the `Group`
   in `Routes.swift`, the layout's `<title>`, the README. `swift build`
   recompiles the layout through the plugin.
5. Update `FixtureTemplateTests` and `FixtureAppTests` (they now crash
   with the unscoped trap until wrapped — that crash is the proof the
   layout reads the local). `swift test --filter CumulusFixturesTests`
   with Mongo up and with it down (`CUMULUS_TEST_MONGO_URL` at a refused
   port) — the no-Mongo run must still pass `GET /`, since the filter
   never touches `req.db`.
6. Doc lines: `RenderContext.swift`, `BeforeFilter.swift`,
   `RouteHandler`'s comment. `swift format lint` on everything.
7. Tick the ledger line. `bin/check`. Then the Linux run: `git archive
   "$(git write-tree)" | docker run -i --rm -w /src swift:6.2-noble sh -c
   'mkdir -p /src && tar -x -C /src && swift test --filter
   "RequestLocalTests|RoutesTests|CumulusFixturesTests"'` — exit tests are
   a first in this repo, so the container run is not optional. State both
   results in the PR body.

## Test Strategy

All Swift Testing. Suites and cases:

**`Tests/CumulusCoreTests/RequestLocalTests.swift` — `@Suite("RequestLocal")`.**
Private stubs: `enum Current { static let token = RequestLocal<String>() }`;
`struct LoadToken: BeforeFilter` setting `Current.token.value =
req.headers.first(name: "X-Token") ?? "none"`; a hand-written `struct
TokenPage: Template` (the `RenderedTests` `Probe` idiom) whose
`render(into:context:)` does `buffer.text(Current.token.value)`; an
`EchoController` whose `show` does `await Task.yield()` and returns
`render(TokenPage())`; `enum TokenRoutes: RouteDefinition { Group(before:
LoadToken()) { Get("echo", EchoController.show) } }`. Boot with
`withApp` + `app.cumulus.routes(TokenRoutes.self)`.

- `"a filter's value reaches the template the action renders"` — `GET
  /echo` with `X-Token: abc`; body `== "abc"`, content type `text/html`.
  Proves filters, action and `encodeResponse(for:)` share one scope
  (criterion 2). A regression here is a process trap, not a red case —
  loud by design.
- `"fifty concurrent requests each see their own value"` —
  `withThrowingTaskGroup`, 50 children, each `app.testing().test(.GET,
  "/echo", headers: ["X-Token": "t\(i)"])` asserting body `== "t\(i)"`
  (`TestingApplicationTester` is `Sendable`; the in-memory responder runs
  the handler on the calling task, so the group's children are the
  concurrent tasks under test). Criterion 3.
- `"run scopes a value for the body only"` — sync overload: set inside,
  read inside, `== value`; nested `RequestScope.run` inside gets a fresh
  box (reading the outer local traps — covered by the exit test below,
  not here).
- `"the unscoped message names the declaration site"` — `@testable`:
  `Current.token.unscopedMessage("read")` equals the literal with
  `CumulusCoreTests/RequestLocalTests.swift:<line of the static let>`;
  same for `"set"` and `unsetMessage`. Pins the wording without a
  subprocess.
- `"reading outside a scope traps with the message"` — `await
  #expect(processExitsWith: .failure, observing:
  [\.standardErrorContent]) { _ = Current.token.value }`; decode
  `standardErrorContent` as UTF-8 and `#expect` it contains the unscoped
  message. Probed on Swift 6.4 macOS and `swift:6.2-noble`: compiles, the
  child exits with failure, stderr carries the `fatalError` text. The
  closure must not capture non-`Sendable` state; write `await #expect(…)`
  with no `try` (the `try` is an "unnecessary effect marker" error under
  warnings-as-errors).
- `"setting outside a scope traps with the message"` — same shape, `Current.token.value = "x"`.
- `"reading before a filter set it traps with the message"` —
  `RequestScope.run { _ = Current.token.value }` inside the exit test;
  stderr contains the unset message. Together these three are criterion 1.
- `"a bad param never opens a scope"` — reuse `FilterRoutes`-style typed
  param: `GET /things/abc` → 404 and no filter log, already pinned by
  `RoutesTests.aBadParamSkipsTheFilters`; cite rather than duplicate.

**`Tests/CumulusCoreTests/RoutesTests.swift`** — unchanged; it must still
pass after step 2 (filter order, 404 shapes, `/up` without filters). It is
the regression guard that the wrap changed nothing observable.

**`Tests/CumulusFixturesTests/FixtureAppTests.swift`** (existing suite):

- `"the route table is the fixture's two routes"` — `filters ==
  ["LoadSiteContext"]` for both rows (was `isEmpty`). Not a regression: the
  fixture's `Group` is new behaviour.
- `"GET / renders the home page"` and `"GET /notes/:title renders the found
  note"` — the expected string becomes `RequestScope.run {
  Current.site.value = LoadSiteContext.site; return PagesHome(note:
  …).renderedHTML() }` (sync overload, no `await`).
- New `"GET / renders the filter's site name in the title"` — body contains
  `<title>Ada - Cumulus Fixture</title>`. Fixture boot test for criterion
  5; runs without Mongo.

**`Tests/CumulusFixturesTests/FixtureTemplateTests.swift`** — the three
layout-rendering cases wrap in the sync `RequestScope.run` and set
`Current.site.value`; the full-HTML literal gains ` - Cumulus Fixture`.
The component case (`Greeting`) is untouched. Not a regression: the layout
deliberately reads a request local now, and rendering it outside a request
*must* require a scope — that is the ADR's trap, and the wrapped tests
are the documented way to render a layout in a test.

**Goldens.** None change. `Tests/CumulusTemplatesTests/Goldens/` and the
compiled corpus never mention `Current`; the compiler is untouched.

**Real Mongo.** Nothing new needs it. The fixture's `/notes/:title` cases
keep their `.enabled` gate; `GET /` and the template tests run on a
machine without Mongo, as before.

**Generators.** `cumulus new` is untouched; no generator build needed.

**Linux.** Exit tests are new to the repo: run the three suites in
`swift:6.2-noble` (step 7) and quote the result in the PR body.

## Non-Goals

- **No `req.identity`, sessions, flash** (criterion 6; M2/M3).
- **No cache of site settings across requests** (M4). The fixture's
  constant is a fixture convenience, not a cache.
- **No `RenderContext` member** — not `site`, not `navigation`, not a
  `locals` bag. Criterion 4; the doc line is the whole change.
- **No `@RequestLocal` property wrapper, no `@TaskLocal` per local, no
  `nonisolated(unsafe)`.** ADR 0010 §4 rejected the wrapper spelling; one
  TaskLocal holding the box is the design.
- **No throwing getter, no optional getter, no default value parameter**
  (`RequestLocal(default:)`). The ADR says trap; a default would hide a
  missing filter in production. If a mailer later needs rendering outside
  a request, that is a `RequestScope.run` call at the mailer, not a
  default.
- **No `RequestScope.isActive`, `RequestScope.current` as public API, no
  `reset`, no enumeration of locals.** Nothing in M1 reads them.
- **No per-request `req.id` or request-ID logging metadata** — the issue
  names it as the next candidate, not this one. The fixture filter sets a
  constant for that reason.
- **No Mongo read in the fixture filter** and no `SiteSetting`/`Page`
  types in `CumulusFixtures` — Prose-shaped content belongs to the port
  (#121/#123); the README growth rule forbids it here.
- **No change to `Sources/cumulus/AppTemplate`.** The generated app has
  no per-request state to demonstrate; adding a `Current` and a filter
  there would be a speculative example and would pull the
  `CUMULUS_GENERATOR_BUILD=1` run for nothing. If the reviewer wants the
  generator in step with the fixture, file a follow-up; #123 is where a
  real `Current` is written.
- **No per-controller filters, no `after`/`around`**, no middleware form
  (ADR 0010 §4 rejections).
- **No edit to ADR 0010** (accepted records are never edited; the `#113`
  references in it stay as written).
- **Do not move the param guard inside the scope** or open the scope in
  `routes(_:)` around registration; the scope is per request, opened in
  the handler.

## Risks

- **Every direct render of the fixture layout now needs a scope.** Any
  test (or future doc snippet) that calls `Layouts.Public(…)` or
  `PagesHome(…).renderedHTML()` outside `RequestScope.run` crashes the
  whole test process with the unscoped trap. The plan wraps the five
  existing call sites; grep `renderedHTML()` across
  `Tests/CumulusFixturesTests` before declaring done. (The
  `CumulusViewTests` compiled corpus has its own layouts and is
  unaffected.)
- **Sync/async overload pick.** A `RequestScope.run` body with no `await`
  resolves to the sync overload, and writing `await` on it is a hard
  error under warnings-as-errors ("no 'async' operations occur within
  'await' expression"); conversely a body that awaits picks the async
  one. The router body awaits, so it is fine; tests must match the
  overload to the body. Self-correcting (it fails to compile), but
  surprising the first time.
- **Exit tests are new here.** They spawn the test binary as a child
  process per case; they worked in the planning probe on both toolchains,
  but `#expect(processExitsWith:)` closures cannot capture non-`Sendable`
  values and run in a fresh process (no `withApp`, no Mongo). Keep them
  to the three trap cases. If the container run shows them unsupported
  under some `swift test` invocation, fall back to pinning the message
  strings via the `@testable` builders (already a separate case) and
  record the gap in the PR body — do not drop the message assertions.
- **`as! Value` in the getter.** Safe because the key is the instance's
  own identity and only its setter writes under it; the comment says so.
  Do not "improve" it to a generic box per local — that reintroduces the
  per-local TaskLocal the ADR rejected.
- **Vapor error middleware runs outside the scope.** A filter that throws
  produces its response after `RequestScope.run` has unwound; nothing in
  M1 reads a local from an error response, and M2's HTML error page must
  know this (note it in the `RouteHandler` comment).
- **Streaming bodies.** `Rendered` materialises a `.buffer` body inside
  the handler, so the scope covers the render; ADR 0012's XML and text
  templates render into a buffer the same way. A future streaming body
  would be written after the handler returns and would escape the scope
  — not an M1 concern, but the `RouteHandler` comment should say the
  scope ends when the handler returns.
- **Branch drift again.** If another M1 PR lands on `Cumulus+Routes.swift`
  before this merges (e.g. #114's `routes` command), re-rebase; the wrap
  is three lines and conflicts trivially.

## Complexity Assessment

**medium** — disagreeing with `complexity:high`. The ledger sized #113
high "for the concurrency criterion (TaskLocal scope around render), not
its size"; ADR 0010 §4 has since settled the design and #112 left the
handler body shaped to be wrapped, and this plan's scratch probe compiled
the storage, the scope, the trap messages, the 50-task isolation case and
the exit tests clean on both toolchains. What remains is ~80 lines of
framework code, a three-line wrap, one new test suite, two fixture files,
a `Group`, one template line, and wrapping five existing render calls —
mechanical, with the one novelty (first exit tests in the repo) already
verified in `swift:6.2-noble`.

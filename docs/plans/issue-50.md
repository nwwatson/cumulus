# Issue #50: Controllers and the render bridge

## Understanding

The design half of this issue is done: ADR 0006
(`docs/adr/0006-controller-and-render-bridge.md`, accepted 2026-09-17,
commit f017afd on this branch) fixes the surface. What remains is to
implement it exactly, migrate the one caller that motivated it, and document
the idiom. Criterion by criterion:

| Criterion | State on this branch | Remaining |
|---|---|---|
| Accepted ADR covers `Controller`, `render(_:)`, names the routes-builder sibling | Done — ADR 0006 (routes builder deferred to an M1 sibling, §Non-goal) | Nothing |
| `render(_:)` returns `text/html; charset=utf-8` from any `Template` | Missing — `CumulusCore` is `Cumulus.version` + `Inflector` | `Controller`, `render(_:status:)`, `Rendered<Page>` in `CumulusCore`; the package-edge flip |
| `PagesController` drops its hand-built `Response`; `FixtureAppTests` pins the same HTML | Hand-built `Response` in a `RouteCollection` | Rewrite the controller and `configure(_:)`; extend the test with the exact `Content-Type` string |
| Conventions skill documents the controller idiom | Section exists but only lists the routes builder | Add the M0 idiom |

**What the ADR locks, restated so the implementer needs nothing else:**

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

- `render` takes no request; rendering happens inside `encodeResponse(for:)`,
  which builds the (empty, M0) `RenderContext` there. The request never
  reaches a template.
- Response: status from `render`, `Content-Type: text/html; charset=utf-8`,
  body identical to `renderedHTML(context:)` for the same context.
- Registration is plain Vapor: `app.get(use: PagesController().home)`.
- `Package.swift` edge flips: `CumulusView` depends on nothing;
  `CumulusCore` depends on Vapor + `CumulusView`.

**Verified during planning (Swift 6.4 / Xcode 26 toolchain, vapor 4.122.1
pinned in `Package.resolved`) with a scratch package in Swift 6 language
mode:** the exact surface above compiles with zero warnings; a
`Controller` struct's `func home(_ req: Request) async throws -> some
AsyncResponseEncodable { render(PagesHome(...)) }` registers through
`app.get(use: PagesController().home)`, through a synchronous
`throws -> some AsyncResponseEncodable` variant, and inside
`app.group("g") { $0.get("x", use: …) }` — with **no `@Sendable`
annotation**, i.e. the SE-0418 inference the ADR relies on holds in this
toolchain. `AsyncResponseEncodable` refines `VaporSendableMetatype`
(= `SendableMetatype` under compiler ≥ 6.2, which both CI images satisfy:
`swift:6.2-noble`, Xcode 26). Nothing in the codebase makes the ADR
unimplementable: `Sources/CumulusView/**` imports nothing from
`CumulusCore` (grep-verified), no test target reaches `CumulusCore`
through `CumulusView`, and `CumulusMail`/`CumulusData` name `CumulusCore`
directly.

**Three places the ADR is silent or ambiguous; the interpretation this plan
takes (flag for the approval gate):**

1. **Imports in the ADR's sample.** It shows `import CumulusCore` alone
   while using `Request`, `Application` and `AsyncResponseEncodable` (Vapor
   types). Read as elision, not as a promise that `CumulusCore` re-exports
   Vapor. App files write `import CumulusCore` *and* `import Vapor`. No
   `@_exported import` — an underscored attribute is a design decision the
   ADR did not make; if the maintainer wants it, it is a one-line addendum
   record (see memory note on ADR addenda), not a quiet change here.
2. **"Body is exactly the bytes `renderedHTML(context:)` would produce."**
   Implemented literally: `encodeResponse` calls
   `page.renderedHTML(context: RenderContext())` and wraps the `String` in
   `Response.Body(string:)`. The #14 plan deferred a byte accessor on
   `HTMLBuffer` "until the response path has a caller"; this is that caller,
   but the ADR does not ask for the byte path and M0 has no benchmark
   saying the extra `String(decoding:)` matters — so it stays a follow-up
   (Non-Goals). `Template.renderedHTML`'s doc comment currently says "the
   response path renders into a buffer it owns instead of paying for this
   `String`"; that sentence becomes untrue and is reworded (one doc line in
   `CumulusView`, no code).
3. **`Rendered` and `Sendable`.** A *public* struct gets no implicit
   `Sendable`, and the ADR signature lists only `AsyncResponseEncodable`.
   Vapor does not require the returned value to be `Sendable` (the probe
   compiled without it), but `Template` is `Sendable` and `HTTPStatus` is
   `Sendable`, so the conformance is free and true. This plan declares
   `Rendered<Page>: AsyncResponseEncodable, Sendable` explicitly — a
   strict, non-contradicting addition — so an action that hands a
   `Rendered` across a `Task` boundary in M2 does not hit a wall. If the
   gate prefers the ADR's literal signature, drop `Sendable` in step 3;
   nothing else changes.

**Registration shape for the fixture.** `PagesController` stops being a
`RouteCollection`: `CumulusFixtures.configure(_:)` becomes the ADR's
"routes function" (`app.get(use: PagesController().home)`). A controller
that is *also* a `RouteCollection` would muddle the one idiom #12's
generator cribs from.

## Milestone

**M0 — Compiler + skeleton.** M0's acceptance is "`cumulus new hello`
builds and serves a compiled-template page", and #12 must generate a
controller; without this issue every generated app copies the fixture's
hand-built `Response` workaround (`Sources/CumulusFixtures/README.md`
growth rule forbids blessing that by repetition). The Prose need that
pulls it (ADR 0006 §"The Prose need"): every public Prose controller
(`PagesController#show`, `CategoriesController#show`,
`PostsController#index/show`) is load-then-implicitly-render, which is
exactly `render(_:)` — M1 (#18) consumes this shape unchanged. The routes
builder is *not* pulled by M0 (one route) and stays deferred.

## ADR Coverage

**Complete.** ADR 0006 (accepted) covers every app-developer-facing name
this issue introduces: `Controller`, `render(_:status:)`, `Rendered<Page>`,
the response shape, the target ownership and the package-edge flip, and
plain-Vapor registration by method reference. It explicitly defers the
routes builder (`Root`, `Resources`, `Namespace`, `Get`) to a sibling M1
ADR, so the issue's "or names the sibling ADR" clause is satisfied by
§"Non-goal: the routes builder". No `RenderContext` member is added (its
growth policy would require another ADR; M0 builds the empty context, as
ADR 0006 says). ADR 0002/0004 cover `Template` and `renderedHTML`, which
the bridge consumes. Nothing here needs `/design-api`.

## Files to Touch

- `Package.swift` — `CumulusView` loses `dependencies: ["CumulusCore"]`
  (becomes `.target(name: "CumulusView")` with a comment: depends on
  nothing, per ADR 0006 and `RenderContext`'s fence); `CumulusCore` gains
  `"CumulusView"` alongside Vapor; `CumulusFixtures` gains `"CumulusCore"`;
  `CumulusCoreTests` gains `"CumulusView"` and
  `.product(name: "VaporTesting", package: "vapor")` for the bridge tests.
- `Sources/CumulusCore/Controller.swift` (new) — `public protocol
  Controller: Sendable {}` with a `///` doc: Rails analogue
  `ActionController::Base`; requirement-free on purpose (home of `render`,
  the type the M1 routes DSL constrains on; adding a requirement is an
  ADR); registration idiom `app.get(use: PagesController().home)` and why
  no `@Sendable` is needed (SE-0418).
- `Sources/CumulusCore/Rendered.swift` (new) — `public struct
  Rendered<Page: Template>: AsyncResponseEncodable, Sendable` with `page`,
  `status`, `encodeResponse(for:)` (renders via
  `page.renderedHTML(context: RenderContext())`, sets
  `response.headers.contentType = .html` — Vapor's `.html` is
  `text/html; charset=utf-8`, verified in `HTTPMediaType.swift`), plus
  `extension Controller { public func render<Page: Template>(_:status:) ->
  Rendered<Page> }`. Doc comments: Rails analogue ActionController's
  `render` / implicit render; why rendering is deferred to encoding (the
  framework holds the request where it builds the context; the request
  never reaches a template); mixed outcomes are M2. `import Vapor`,
  `import CumulusView`.
- `Sources/CumulusView/Template.swift` — doc-comment only: the sentence
  claiming the response path bypasses `renderedHTML` is reworded to say
  `Rendered` (CumulusCore) renders through it too, and a byte-level bridge
  is a follow-up. No signature change.
- `Sources/CumulusFixtures/Controllers/PagesController.swift` — becomes
  `struct PagesController: Controller` with `func home(_ req: Request)
  async throws -> some AsyncResponseEncodable { render(PagesHome(note:
  Self.note)) }`; keeps `static let note`; drops `RouteCollection`,
  `boot(routes:)`, `@Sendable` and the hand-built `Response`; doc comment
  loses the "M0 stand-in" paragraph and names the subsystem/issue (#50)
  per the README growth rule. `import CumulusCore`, `import Vapor`.
- `Sources/CumulusFixtures/CumulusFixtures.swift` — `configure(_:)` does
  `app.get(use: PagesController().home)` instead of
  `app.register(collection:)`; doc comment now calls it the ADR 0006
  "routes function".
- `Sources/CumulusFixtures/README.md` — inventory line for the controller:
  "a `Controller` (ADR 0006) whose `home` action renders `PagesHome` with
  `render(_:)`; registered in `configure(_:)` with plain Vapor routing
  until the M1 routes ADR". The growth-rule example ("a hand-rolled
  `Response` because `render(_:)` doesn't exist yet") is kept as the
  historical example it now is, reworded to past tense.
- `Tests/CumulusCoreTests/RenderedTests.swift` (new) — the bridge's own
  tests (Test Strategy).
- `Tests/CumulusFixturesTests/FixtureAppTests.swift` — the `GET /` case
  adds the exact header assertion
  `response.headers.first(name: .contentType) == "text/html; charset=utf-8"`
  (the ADR's "same HTML plus the charset"); the body equality against
  `PagesHome(note: PagesController.note).renderedHTML()` stays byte-for-byte
  as it is. Suite doc comment updated (it now proves the bridge, not a
  workaround).
- `.claude/skills/cumulus-conventions/SKILL.md` — "Controllers and routing
  (CumulusCore)" section gains the idiom (below); the routes-builder bullet
  is marked as the M1 sibling ADR's, not yet available.
- `docs/issues/m0/README.md` — tick `#50` under "Follow-ups filed during
  M0".
- `docs/plans/issue-50.md` — this file.

Not touched: `Sources/CumulusTemplates/**`, `Plugins/**`,
`Sources/CumulusView/{HTMLBuffer,RenderContext,Slot,SafeHTML}.swift`,
`Sources/CumulusData/**`, `Sources/CumulusMail/**` (its `CumulusCore` +
`CumulusView` dependencies remain valid after the flip),
`Sources/cumulus/**` (#12), every golden under
`Tests/CumulusTemplatesTests/Goldens/`, `Tests/CumulusViewTests/**`,
`.github/workflows/ci.yml`, `bin/check`, `docs/adr/**`.

**Conventions-skill text to add** (implementer transcribes; adjust wording,
not content):

```
- A controller is a `Sendable` struct conforming to the requirement-free
  `Controller` protocol (ADR 0006). An action is a method
  `func show(_ req: Request) async throws -> some AsyncResponseEncodable`
  that loads what it needs and returns `render(PostsShow(post: post))`
  (`render(_:status:)`, default `.ok`) — the Rails implicit render, made
  explicit and typed. `render` takes no request; `Rendered<Page>` renders
  when Vapor encodes the response, with `Content-Type: text/html;
  charset=utf-8`, and builds the `RenderContext` there — the request never
  reaches a template.
- Until the routes builder lands (M1 sibling ADR), routes are registered
  with plain Vapor in the app's routes function by method reference:
  `app.get(use: PagesController().home)`. No `@Sendable` annotation — a
  method of a `Sendable` struct is inferred `@Sendable` (SE-0418).
  Import `CumulusCore` and `Vapor` explicitly; `CumulusCore` does not
  re-export Vapor.
- An action returns one kind of thing. Branching render-vs-redirect is an
  M2 gap, not something to hack with `Response`.
```

## Order of Operations

1. **Flip the package edge.** Edit `Package.swift` as listed. `swift build
   --build-tests` must succeed *before any source change* — this proves
   nothing depended on the transitive `CumulusView → CumulusCore` edge. If
   SwiftPM reports a stale module map after the flip, `swift package clean`
   once (it is a known artefact of reversing an edge, not a fault).
   Verifiable alone.
2. **`Controller.swift`.** Protocol + doc. `swift build --target
   CumulusCore` green. Verifiable alone.
3. **`Rendered.swift`.** Struct, `encodeResponse(for:)`, `render` extension.
   `swift build --target CumulusCore` green under strict concurrency — the
   only stored properties are `Page` (`Sendable` via `Template`) and
   `HTTPStatus`. Also reword the one `Template.swift` doc line.
4. **`RenderedTests`** in `CumulusCoreTests` (Test Strategy). `swift test
   --filter RenderedTests` green. This is the in-repo pin of the SE-0418
   method-reference claim and the response shape, independent of the
   fixture.
5. **Migrate the fixture.** `PagesController.swift`, `CumulusFixtures.swift`,
   `README.md`. `swift build --target CumulusFixtures` green (the
   templates recompile through the plugin as before — nothing under
   `views/` changes).
6. **Extend `FixtureAppTests`** with the exact header assertion; run
   `swift test --filter FixtureAppTests`. The body equality must pass
   *unchanged* — that is the "same HTML" criterion. The unknown-route case
   still returns 404 (proves `configure` registered exactly one route).
7. **Conventions skill + ledger.** Add the idiom text; tick #50 in
   `docs/issues/m0/README.md`.
8. **Preflight and PR.** `bin/check` (`swift format lint --strict`, build
   with tests, `swift test`). Run the full suite once with local Mongo up
   and once with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/cumulus_test`
   to confirm the Mongo-touching fixture test still skips cleanly (nothing
   here touches it, but the fixture target's dependency list changed).
   Stage the files in Files to Touch explicitly — never `git add -A`
   (`.claude/agent-memory/**` is versioned on purpose). Commit message
   names M0 and ADR 0006. In the PR body, note the #12 hand-off: the
   generator emits `struct PagesController: Controller` + a routes function
   with `app.get(use:)`, exactly as the fixture now reads.

## Test Strategy

All Swift Testing. No goldens: the template compiler is untouched, and the
fixture's templates are unchanged. No Mongo: nothing here touches the ODM.

**`Rendered` (`Tests/CumulusCoreTests/RenderedTests.swift`, new suite
"Rendered")** — a private `struct Probe: Template` in the test file whose
`render(into:context:)` does `buffer.raw("<p>")`, `buffer.text(body)`,
`buffer.raw("</p>")` for a `let body: String`, and a private
`struct ProbeController: Controller`. Each case runs inside
`withApp { app in … }` from `VaporTesting` (the shape `FixtureAppTests`
already uses):

- `encodes the template as text/html` — `ProbeController().render(Probe(body:
  "hi")).encodeResponse(for: Request(application: app, on:
  app.eventLoopGroup.next()))`; asserts `status == .ok`,
  `headers.first(name: .contentType) == "text/html; charset=utf-8"`, and
  `body.string == Probe(body: "hi").renderedHTML()`.
- `body is the runtime's escaped output` — `Probe(body: "a<b")` yields a
  body containing `&lt;b` — proves the bytes came through `HTMLBuffer`, not
  a second rendering path.
- `status is carried from render` — `render(_, status: .notFound)` →
  `.notFound` with the same content type.
- `a method reference on a Controller registers as a route` — inside
  `withApp(configure:)`, `app.get("probe", use: ProbeController().show)`
  where `show(_ req: Request) async throws -> some AsyncResponseEncodable`
  returns `render(Probe(body: "route"))`; `app.testing().test(.GET,
  "/probe")` asserts status, content type and body. This case exists to
  fail at *compile* time if SE-0418 inference ever stops applying (a
  toolchain regression) — the assertion is secondary.

**`Fixture app` (`FixtureAppTests.swift`, existing, one case extended)** —
`GET / renders the home page` keeps every existing `#expect` (status,
`contentType == .html`, `<!DOCTYPE html>`, body equals
`PagesHome(note: PagesController.note).renderedHTML()`) and adds the exact
`Content-Type` string. `unknown route is 404` unchanged.

**`Fixture templates` / `Fixture model`** — unchanged; they must still pass
(the fixture target gained a dependency but no template or model changed).

**Existing tests and goldens:** no test changes its expected value; the
only edits are added assertions. **No golden under
`Tests/CumulusTemplatesTests/Goldens/` and nothing under
`Tests/CumulusViewTests/` moves** — `CumulusView` gained no code, and the
`CompiledGoldens` corpus imports only `CumulusView`. A moved golden is a
review blocker.

**CI:** both jobs already run `swift build --build-tests` + `swift test
--skip-build`; `VaporTesting` is already a resolved product. No
`ci.yml` change.

## Non-Goals

- **No routes builder** (`RouteDefinition`, `Root`, `Resources`, `Get`,
  `Namespace`) and no typed params — the sibling M1 ADR, pulled by #18.
  Do not add a `Controller` requirement (e.g. `static var routes`) to make
  registration "nicer".
- **No `RenderContext` member**, no request-derived value in the context —
  its growth policy needs an ADR; M0 builds `RenderContext()`.
- **No redirect / mixed-outcome helper** (`redirect(to:)`, an enum of
  outcomes, `AnyAsyncResponse`) — ADR 0006 defers to M2's form flows.
- **No `@_exported import Vapor` from `CumulusCore`** (interpretation 1).
- **No byte accessor on `HTMLBuffer`, no `ByteBuffer` bridge** — the
  `String` path is what the ADR specifies; file a follow-up
  (`area:view`, `kind:chore`) "Rendered: render straight into the response
  ByteBuffer" and let #26's baseline decide whether it matters.
- **No `req.render(_:)`**, no `Template: AsyncResponseEncodable` — both
  rejected in the ADR.
- **No filters, `@Inject`, sessions, flash, `Draft` types** — §4.3 pieces
  for M1/M2.
- **No generator work** — #12 consumes this; do not touch
  `Sources/cumulus/**`.
- **No `PagesController` as `RouteCollection` + `Controller`** — one idiom.
- **No `Layouts.swift` glue removal** — #47 owns it.
- **No refactor of `CumulusMail`** to drop its now-redundant-looking
  `CumulusCore` dependency; it is not redundant (mailers will need core
  types) and it is out of scope.

## Risks

- **Package-edge flip and stale build state.** Reversing an edge can leave
  `.build` with module maps that make the first incremental build fail
  with a confusing "cannot find module" message; `swift package clean`
  resolves it. CI caches are keyed on `Package.swift` and re-resolve
  anyway. Step 1's build-before-code isolates any real dependency
  surprise.
- **Public-struct `Sendable`.** Interpretation 3 declares it; if dropped
  at the gate, `Rendered` is still usable as a route return value (verified)
  but not across a `Task` — note it in the doc comment either way.
- **`VaporTesting` in `CumulusCoreTests`** is a new test-target dependency
  (already resolved, no new package). `Request(application:on:)` is a
  convenience init that exists in 4.122.1 (verified) — use it rather than
  constructing a `Request` by hand.
- **Charset assertion brittleness.** Vapor serialises `HTTPMediaType.html`
  as `text/html; charset=utf-8` (parameters map with one entry — no
  ordering ambiguity). Assert the exact string as the ADR requires; do not
  loosen to `contains("text/html")`.
- **Doc-only touch inside `CumulusView`.** Keep it to the one sentence in
  `Template.swift`; any behavioural edit there reopens the #14/#5 fence.
- **#12 is blocked on this PR merging**, so review latency is the real
  schedule risk, not the code.

## Complexity Assessment

**medium — lower than `complexity:high`.** The label priced the *design*:
target ownership, deferred rendering, SE-0418 inference, the package-edge
flip and the routes-builder split — all settled by ADR 0006 before this
plan. What is left is ~60 lines of framework code (a protocol, a generic
struct, an extension method), a mechanical fixture migration that must
keep one pinned string byte-identical, one new test suite in a target that
has never booted Vapor, a `Package.swift` edge reversal, and a skill/ledger
edit. Nothing is algorithmically hard; the flip and the first Vapor boot in
`CumulusCoreTests` are what keep it above *low*.

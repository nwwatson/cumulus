# Issue #11: CumulusFixtures: the miniature integration app

## Understanding

The issue was drafted (2026-09-08) before #10 landed, and its first
criterion is already met: `CumulusFixtures` exists in `Package.swift` with
`CumulusTemplatePlugin` attached, holding one Swift file
(`public enum CumulusFixtures {}`), one component
(`views/components/greeting.html` → `Greeting`), one page
(`views/pages/home.html` → `PagesHome`, no layout), and a
`CumulusFixturesTests` target that renders the page and pins its HTML. The
#10 plan (docs/plans/issue-10.md, Understanding point 4) seeded it on
purpose as "the smallest `CumulusFixtures` that proves the plugin" and
handed the rest to this issue: *"#11 then grows it (model, controller,
layout, README rule, boot test) without touching the plugin."*

So this issue is **growing the existing target in place**, not creating one.
Criterion by criterion:

| Criterion | State on master | Remaining |
|---|---|---|
| Target in `Package.swift` with the plugin attached | Done (#10) | Add `CumulusData` + Vapor dependencies and `exclude: ["README.md"]` |
| A layout | Missing | `views/layouts/public.html` (see the #47 note below) |
| A component | Done (`Greeting`) | Nothing |
| A page using both | `home.html` uses the component only | Add `@layout(...)`; take the model as its prop |
| A controller action rendering it | Missing — `CumulusCore` has no controller layer | A Vapor `RouteCollection` (see interpretation 2) |
| One `Model` type | Missing | `struct Note: Model` against the M0 protocol in `CumulusData/Model.swift` |
| A test boots it and asserts HTML for a route | Tests render structs directly; nothing boots | `withApp` + `app.testing().test(.GET, "/")` via `VaporTesting` |
| Builds on macOS and Linux | Done (the target is in every CI job) | Nothing — no `ci.yml` change |
| README with the growth rule | Missing | `Sources/CumulusFixtures/README.md` + `exclude:` |
| Mongo parts skip cleanly | No Mongo test exists anywhere in the repo yet | First skip helper in the repo |

**Interpretations this plan is written against (flagged):**

1. **The layout naming seam (#47 is still open).** `TemplateTypeName.derive`
   turns `layouts/public.html` into the flat `LayoutsPublic`, while ADR 0004,
   PRD §4.2 and the conventions skill all spell a layout reference
   `@layout(Layouts.Public(title: …))`. The #10 plan and the M0 ledger both
   say #47 "gates" this issue's layout criterion. Two ways through:
   - *(a) Sequence #47 first.* Cleanest; #47 is `area:templates`, moves
     goldens, and needs an ADR-0004 extends-record — a separate PR either
     way.
   - *(b) Bridge it exactly as the compiled corpus already does.*
     `Tests/CumulusViewTests/CompiledGoldens/Models.swift` declares
     `enum Layouts { typealias Public = LayoutBasicLayout }` so the goldens
     compile *as ADR 0004 spells them*. The fixture can carry the same three
     lines in a file whose only purpose is to be deleted by #47.

   **This plan takes (b)** and makes step 1 conditional: if #47 has merged
   by implementation time (`public enum Layouts` exists in `CumulusView`
   and codegen emits `extension Layouts { struct Public … }`), skip the glue
   file. The template itself is written the ADR way in both cases, so the
   fixture — which #12's `cumulus new` will crib from — never spells the
   non-ADR name. The cost is one more file for #47 to delete; the plan
   tells the implementer to say so on #47. The maintainer can choose (a)
   at the approval gate without changing anything else in this plan.

2. **"A controller action" means a Vapor `RouteCollection`, not a Cumulus
   `Controller`.** PRD §4.3's `Controller` protocol, `Routes` result builder
   and `render(_:)` do not exist; PRD §5 places "routing/controllers" in
   **M1**, and no ADR covers them. Inventing any of them here would be new
   app-facing API without `/design-api`. The fixture therefore writes what
   an app can write today: a `PagesController: RouteCollection` whose
   `home` action renders `PagesHome(...)` with `renderedHTML()` and returns
   a `text/html` `Response` — Vapor API only. That is honest about where
   the framework is, and it is precisely the code that will make M1's
   controller gap concrete (the README growth rule covers the migration).

3. **"Two templates"** in the issue's API paragraph is read as the page
   plus the component (the #10 seed) — the criteria list names exactly one
   page. One page, one component, one layout: three `.html` files.

4. **The Mongo test proves the seam, not the ODM.** There is no query layer
   yet (`Model` is `Codable & Sendable` + `static collection`), so the
   Mongo-touching test round-trips `Note` through
   `db[Note.collection]` with MongoKitten's `insertEncoded`/`findOne(as:)`
   — the one thing the ODM contributes today (collection naming and
   Codable) meeting a real server. It is small on purpose; ODM behaviour
   tests belong to M1's issues.

Nothing here is impossible or contradicts the codebase; the plan can proceed.

## Milestone

**M0 — Compiler + skeleton.** PRD §3 names `CumulusFixtures` as a target
("a miniature app used by integration tests") and PRD §6's macro/plugin
build-cost risk says to "budget for it in the fixture app". The Prose need
is indirect but real: M0's acceptance (`cumulus new hello` serves a
compiled page with a layout and a component, #12) needs one working
example of exactly that shape inside the framework repo, and the risk
baseline (#26) needs a target to time. Both list #11 as a dependency.

## ADR Coverage

**No new app-developer-facing API is introduced; no accepted ADR is
missing for this issue.** Everything the fixture writes is either already
covered or is not framework API:

- Template syntax used (`@template`, `@layout(Layouts.Public(...))`,
  `children: Slot`, `@children`, `<Greeting name={ … } />`, `{ expr }`) —
  ADR 0002 and ADR 0004.
- `Model` conformance — ADR 0001 (ODM on MongoKitten); the protocol exists.
- `HTMLBuffer`/`Template.renderedHTML()` — ADR 0002/0004; runtime exists.
- The `Layouts` typealias glue is test/fixture glue (the same pattern the
  compiled corpus uses), documented as temporary; ADR 0004 already spells
  `Layouts.Public`, so #47 is a **codegen gap, not an ADR gap**.
- `PagesController: RouteCollection`, `Response(...)`, `withApp`,
  `app.testing()` — Vapor and VaporTesting API, not Cumulus's.

**Adjacent gaps that need `/design-api` before a *later* issue, not this
one:** a `Template → Response` bridge (`render(_:)`), a `Controller`
protocol and the routes builder (PRD §4.3). #12 (`cumulus new hello …
serves a compiled-template page`) is the first issue that cannot avoid
them; its planner should stop at ADR Coverage unless an ADR has landed by
then. This plan deliberately does **not** add the bridge to `CumulusView`
or `CumulusCore` (see Non-Goals).

**Interaction with the #10 fixture:** `CumulusFixtures` *is* the #10 seed;
this issue grows it in place — nothing is replaced or duplicated. The
`Tests/CumulusViewTests/CompiledGoldens/` corpus coexists untouched: it is
the compiler's compile-proof of golden output, not an app, and it must keep
linking without Vapor-shaped concerns.

## Files to Touch

- `Package.swift` — `CumulusFixtures`: add `"CumulusData"` and
  `.product(name: "Vapor", package: "vapor")` to `dependencies`, add
  `exclude: ["README.md"]` (verified: SwiftPM warns "found 1 file(s) which
  are unhandled" for a README inside a target directory). `CumulusFixturesTests`:
  add `"CumulusData"`, `.product(name: "VaporTesting", package: "vapor")`
  (exported product of vapor 4.122.1 — resolved) and
  `.product(name: "MongoKitten", package: "MongoKitten")`. Comment on the
  target reworded from "Dummy app … its views/ compile" to say it is the
  integration app of PRD §3 and points at its README.
- `Sources/CumulusFixtures/README.md` (new) — what the target is (Rails'
  `test/dummy`), its inventory (one model, one controller, one layout, one
  component, one page), and the **growth rule**: it grows only when a
  subsystem has nowhere else to be integration-tested; each addition names
  the subsystem and the issue; nothing Prose-specific; app code that is a
  framework workaround is a gap to file, not a fixture to keep.
- `Sources/CumulusFixtures/CumulusFixtures.swift` — doc comment loses the
  "#11 grows it" future tense; gains
  `public static func configure(_ app: Application) throws` that registers
  `PagesController` (Rails analogue: the dummy app's `config/application.rb`
  + `routes.rb`). `import Vapor`.
- `Sources/CumulusFixtures/Layouts.swift` (new, **only if #47 has not
  merged**) — `enum Layouts { typealias Public = LayoutsPublic }` with a
  doc comment: test glue, not a naming decision, mirrors
  `CompiledGoldens/Models.swift`, delete with #47.
- `Sources/CumulusFixtures/Models/Note.swift` (new) —
  `struct Note: Model, Equatable { var title: String; var body: String }`.
  Internal (the test target uses `@testable import`; generated view
  structs are internal too, so nothing public could reference them anyway).
  Doc comment names the Rails analogue (a dummy-app `ActiveRecord` model)
  and says the M1 `@Model` macro replaces the bare conformance.
- `Sources/CumulusFixtures/Controllers/PagesController.swift` (new) —
  `struct PagesController: RouteCollection` with `boot(routes:)` registering
  `GET /` → `home(_:)`; `home` builds an in-memory `Note`, renders
  `PagesHome(note:)` via `renderedHTML()`, returns `Response` with
  `headers.contentType = .html` (Vapor's `HTTPMediaType.html` is
  `text/html; charset=utf-8`). Doc comment: Rails analogue
  `PagesController#home`; the explicit `Response` construction is the M0
  stand-in for the `render(_:)` bridge M1's controller ADR will design.
- `Sources/CumulusFixtures/views/layouts/public.html` (new) —
  `@template(title: String, children: Slot)`; `<!DOCTYPE html>`, `<html>`,
  `<head><title>{ title }</title></head>`, `<body><main>@children</main>
  </body>`. Compiles to `LayoutsPublic: Layout`.
- `Sources/CumulusFixtures/views/pages/home.html` — header becomes
  `@template(note: Note)` + `@layout(Layouts.Public(title: note.title))`;
  body keeps `<Greeting name={ note.title } />` and adds `<p>{ note.body }</p>`.
- `Sources/CumulusFixtures/views/components/greeting.html` — unchanged.
- `Tests/CumulusFixturesTests/FixtureTemplateTests.swift` — the two
  `PagesHome(name:)` cases become `PagesHome(note:)` and their pinned
  strings gain the layout wrapper; the `Greeting` case is unchanged. Suite
  doc comment updated (it is no longer only the #10 proof).
- `Tests/CumulusFixturesTests/FixtureAppTests.swift` (new) — boots the app
  with `withApp(configure:)` and asserts `GET /` (Test Strategy).
- `Tests/CumulusFixturesTests/TestDatabase.swift` (new) — the Mongo
  reachability/skip helper (Test Strategy).
- `Tests/CumulusFixturesTests/FixtureModelTests.swift` (new) — collection
  name (no Mongo) and the round-trip (real Mongo, skips cleanly).
- `docs/issues/m0/README.md` — tick #11; reword its note (the target now
  holds the full inventory; the `Layouts` glue is #47's to delete); add
  a box only if a follow-up is actually filed (see Non-Goals).
- `docs/plans/issue-11.md` — this file.

Not touched: `Plugins/**`, `Sources/CumulusTemplates/**`,
`Sources/CumulusView/**`, `Sources/CumulusCore/**`, `Sources/CumulusData/**`,
`.github/workflows/ci.yml`, `bin/check`, every golden under
`Tests/CumulusTemplatesTests/Goldens/`, `Tests/CumulusViewTests/**`,
`.claude/skills/cumulus-conventions/SKILL.md` (its `layouts/` sentence stays
true until #47).

## Order of Operations

1. **Check #47.** `gh issue view 47 --json state` and `grep -rn "enum
   Layouts" Sources/CumulusView`. If merged: no `Layouts.swift`, and the
   page's `@layout(Layouts.Public(…))` compiles natively. If open: plan for
   the glue file in step 5. Everything below is the same either way.
2. **`Package.swift`.** Dependencies and `exclude:` as listed. `swift build
   --target CumulusFixtures` must still succeed with no "unhandled file"
   warning before any source changes (add the empty README first to prove
   the `exclude:` works). Verifiable alone.
3. **README.** Write the growth rule. Verifiable: step 2's build is clean.
4. **Model.** `Models/Note.swift`. Verifiable: `swift build`; `Note.collection
   == "notes"` falls out of `Inflector.pluralize`.
5. **Layout + page + glue.** Add `views/layouts/public.html`, rewrite
   `views/pages/home.html`, add `Layouts.swift` if step 1 said so.
   `swift build --target CumulusFixtures -v` must show three
   `Compiling template …` commands (native build system words it
   differently — see the #10 plan's step 5) and succeed. If the generated
   page does not compile, the error carries the dotted pragma name
   (`pages.home.html:2:…`) — that is expected diagnostic shape, not a plugin
   fault.
6. **Update `FixtureTemplateTests`** to the new props; pin the new strings
   from the first green run and check them by eye against the three
   templates (the `Greeting` output must appear inside `<main>` inside the
   layout; `<title>` must carry the note's title). `swift test --filter
   FixtureTemplateTests` green.
7. **Controller + boot.** `Controllers/PagesController.swift`,
   `CumulusFixtures.configure(_:)`. `swift build` green under strict
   concurrency (`Note` is a `Sendable` struct; the handler is `@Sendable`).
8. **App test.** `FixtureAppTests` with `VaporTesting`. `swift test --filter
   FixtureAppTests` green.
9. **Mongo helper + model tests.** `TestDatabase.swift`, `FixtureModelTests`.
   Run with local Mongo up (it is listening on 27017 on the dev machine) —
   both cases pass; then run with `CUMULUS_TEST_MONGO_URL=mongodb://
   localhost:1/cumulus_test` — the round-trip case reports **skipped**, the
   collection-name case passes, and the run finishes promptly.
10. **Ledger, preflight, PR.** Tick #11 in `docs/issues/m0/README.md`.
    `/preflight` (`swift format lint --strict --recursive Sources Tests
    Plugins` covers the new Swift; generated files are in `.build` and are
    never linted). Stage the files in Files to Touch explicitly — never
    `git add -A` (`.claude/agent-memory/**` is versioned on purpose). Commit
    message names M0. If the glue file exists, comment on #47 that
    `Sources/CumulusFixtures/Layouts.swift` joins `CompiledGoldens/Models.swift`
    on its delete list.

## Test Strategy

All Swift Testing. No goldens are involved: the fixture's templates are
compiled by the real plugin, and their rendered output is pinned by the
tests below (the same convention #10 set for this target).

**`Fixture templates`** (`FixtureTemplateTests.swift`, existing, updated):
- `home page renders through its layout and component` — `PagesHome(note:
  Note(title: "Ada", body: "…")).renderedHTML()` equals the exact pinned
  string, which begins with `<!DOCTYPE html>` and contains
  `<title>Ada</title>` and `<p>Hello, Ada!</p>` inside `<main>`.
- `interpolation is escaped by the runtime` — title `A<b` renders
  `A&lt;b` in both the `<title>` and the greeting (two escape sites, one
  value).
- `component is reachable by its bare name` — unchanged.

**`Fixture app`** (`FixtureAppTests.swift`, new):
- `GET / renders the home page` — `withApp(configure:
  CumulusFixtures.configure) { app in try await app.testing().test(.GET,
  "/") { res in … } }`; asserts `res.status == .ok`,
  `res.headers.contentType == .html`, and `res.body.string` equals
  `PagesHome(note: <the controller's note>).renderedHTML()` — proving the
  route went through the compiled template — plus one literal `contains`
  on `<!DOCTYPE html>` so a future accidental no-op in the controller (an
  empty body compared to an empty render) cannot pass. The controller's
  sample note is a `static let` on `PagesController` so the test can name it.
- `unknown route is 404` — `GET /nope` → `.notFound`. Cheap proof that the
  app booted with only the routes it declared.

**`Fixture model`** (`FixtureModelTests.swift`, new):
- `collection name is derived from the type` — `Note.collection == "notes"`;
  no Mongo.
- `round-trips through its collection` — trait
  `.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await
  TestDatabase.isReachable() }` (verified: `ConditionTrait.enabled(_:_:)`
  accepts an async condition). Body: `MongoDatabase.connect(to:
  TestDatabase.url)`, `db[Note.collection]`, `deleteAll(where: [:])` to
  reset (not `drop()` — dropping a collection that does not exist yet is a
  server `NamespaceNotFound`), `insertEncoded(note)`,
  `findOne(["title": note.title], as: Note.self) == note`.

**`TestDatabase`** (helper, not a suite): `url` = env
`CUMULUS_TEST_MONGO_URL` or `mongodb://localhost:27017/cumulus_test` (the
CLAUDE.md default); `isReachable()` attempts `MongoDatabase.connect(to:)`
and returns `false` on any thrown error. MongoKitten's eager connect
(`MongoCluster(connectingTo:)`) throws once TCP is refused, so on a machine
with nothing listening the skip is immediate; see Risks for the unroutable-
host case.

**CI coverage of both paths:** `test-linux` sets `CUMULUS_TEST_MONGO_URL`
to the `mongo:8` service — the round-trip runs for real; `test-macos` has no
Mongo — the round-trip is reported skipped and everything else runs. No
`ci.yml` change: `swift build --build-tests` already builds the fixture
through the plugin in all three jobs.

**Existing tests and goldens:** the two `PagesHome` cases in
`FixtureTemplateTests` change because the page's props and wrapper change —
that is the issue's stated purpose (the #10 plan called the seed a
placeholder to be grown here), not a regression. **No golden under
`Tests/CumulusTemplatesTests/Goldens/` and nothing under
`Tests/CumulusViewTests/` moves**; `CompiledGoldenParityTests.expectedMirroredCount`
stays as it is. A moved golden is a false positive and a review blocker.

## Non-Goals

- **No `render(_:)` / `Template → Response` bridge in `CumulusView` or
  `CumulusCore`, no `Controller` protocol, no routes builder.** All three
  are PRD §4.3 app-facing API with no ADR; M1 (or #12, whichever hits it
  first) runs `/design-api`. The fixture's hand-built `Response` is the
  placeholder that makes the gap visible. Suggested follow-up: file a
  `kind:api-design` `needs-adr` issue "Controllers and the render bridge"
  before #12 is planned.
- **No `@Model` macro, no queries, scopes, validations, `_id`/`@ID`,
  timestamps** — M1 (PRD §4.1). `Note` is two `String` fields.
- **No `RenderContext` member** (its growth policy needs an ADR); the
  controller passes the default context.
- **No `Layouts` enum in `CumulusView`, no codegen change, no
  `TemplateTypeName` change** — that is #47, and doing it here would move
  goldens and need the ADR-0004 extends-record.
- **No shared test-support target** for the Mongo skip helper. It is ~15
  lines in `CumulusFixturesTests`; the M1 ODM issues can extract it when a
  second test target needs it.
- **No second page, no `about.html`, no navigation, no CSS, no assets, no
  sessions/flash** — "stays miniature". Anything Prose-shaped belongs in
  the port repo.
- **No `cumulus new` template extraction** from this target — #12 decides
  what it generates; it may crib, but the fixture is not a generator source.
- **No runnable `main`/`serve` for the fixture** (`cumulus dev`, #13, may
  want one later; today nothing pulls it).
- **No `ci.yml` / `bin/check` change**, no timing baseline (#26 owns it).
- **No conventions-skill edit.** Its `layouts/` sentence remains accurate
  until #47.

## Risks

- **#47 ordering.** If the maintainer picks (a) at the gate, this issue
  waits on an `area:templates` PR that moves goldens. If (b), #47 gains one
  file to delete and must remember it — mitigated by the on-issue comment
  in step 10 and the glue file's own doc comment. Either way the template
  text is identical, so no rework beyond deleting the glue.
- **Skip path when the URL is unroutable, not refused.** A refused
  `localhost` connect fails instantly; an unroutable host would sit in a
  TCP connect timeout (MongoKitten retries up to 3 times in
  `makeConnectionRecursively`). CI's two configurations are refused-or-
  present, so this only affects a developer who points the env var at a
  dead host; note it in the helper's doc comment rather than adding a
  timeout wrapper.
- **Test database sharing.** `cumulus_test` will be shared with M1's
  `CumulusDataTests`. The round-trip resets only its own `notes`
  collection and asserts on the document it inserted, so parallel suites
  do not collide unless another suite also writes `notes`.
- **`VaporTesting` first use.** `Application.make(.testing)` +
  `asyncShutdown` inside `withApp` is the documented shape; strict
  concurrency requires the configure closure to be `@Sendable`-compatible
  (`CumulusFixtures.configure` is a static, non-capturing function — fine).
  Linux: `VaporTesting` is part of the same product set; no platform
  conditional.
- **Whitespace-exact pins** are brittle to template formatting edits. That
  is the #10 precedent and is the point for an integration target; a
  reviewer changing the layout's whitespace re-pins the string.
- **Strict-concurrency surprises in generated code**: the layout struct is
  `Sendable` via `Template`; `Note` must stay a value type of `Sendable`
  fields — a `Date` or `ObjectId` field later is still fine, but a class
  would break the page's compile with an error at the pragma line.

## Complexity Assessment

**medium — and I agree with `complexity:medium`.** The code is small (one
layout, one model, one `RouteCollection`, a `configure`, a README, three
test files, ~200 lines) and every pattern is either the #10 seed or plain
Vapor. What earns *medium* rather than *low*: this PR sets two first-in-repo
precedents that later suites will copy (booting a Vapor app under Swift
Testing, and the real-Mongo skip helper), it touches `Package.swift`
dependencies for two targets, it carries a judgment call on the #47 seam
that must be spelled out for the reviewer, and its pinned HTML must be read
against three templates rather than one. Nothing is algorithmically hard.

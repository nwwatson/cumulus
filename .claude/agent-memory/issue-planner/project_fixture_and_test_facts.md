---
name: cumulus-fixture-and-test-facts
description: Verified facts for planning anything that touches CumulusFixtures, boots a Vapor app in tests, or needs a real-Mongo skip — README-in-target warning, VaporTesting/Swift Testing spellings, MongoKitten connect failure shape, and the unspecified controller/render bridge that gates #12/M1
metadata:
  type: project
---

Verified 2026-09-17 (Swift 6.4 macOS, vapor 4.122.1, MongoKitten 7.16.3
resolved). Re-check versions in `Package.resolved` before citing.

- **`CumulusFixtures` is the #10 seed, grown in place.** It was created by
  #10 (target + plugin + `Greeting` component + `PagesHome` page +
  `CumulusFixturesTests`), and #11 planned to add layout/model/controller/
  README/boot test to the *same* target. Never plan a second fixture app or
  a "test-only views target" — there is one dummy app (PRD §3), and the
  `CumulusViewTests/CompiledGoldens/` corpus is the compiler's compile
  proof, not an app.
- **A `README.md` inside a SwiftPM target directory warns** ("found 1
  file(s) which are unhandled; explicitly declare them as resources or
  exclude") — probed with a scratch package. Any plan putting a README
  under `Sources/<Target>/` must add `exclude: ["README.md"]`.
- **No controller layer, no `Template → Response` bridge exists and no ADR
  covers one.** `CumulusCore` is `Cumulus.version` + `Inflector`; PRD §4.3's
  `Controller`, routes builder and `render(_:)` are M1 per PRD §5. Until an
  ADR lands, app-shaped code in the repo (fixtures, `cumulus new` output)
  must use plain Vapor (`RouteCollection`, hand-built `Response` with
  `headers.contentType = .html`). #12 (`cumulus new`) is the first issue
  that cannot dodge this — its plan should stop at ADR Coverage.
- **Booting an app in Swift Testing:** vapor ships the `VaporTesting`
  product (`.product(name: "VaporTesting", package: "vapor")`) with
  `withApp(configure:) { app in try await app.testing().test(.GET, "/") {
  res in … } }`; it does `Application.make(.testing)` + `asyncShutdown`.
- **Swift Testing skip idiom for Mongo:** `ConditionTrait.enabled(_
  comment:) { async Bool }` and `.enabled(if: Bool, _:)` both typecheck
  (verified via swiftc against Xcode's Testing.framework). A skipped test
  is reported as skipped — that is "skips cleanly". No shared Mongo helper
  exists in the repo yet; the first one lives in `CumulusFixturesTests`.
- **MongoKitten eager connect fails fast when refused:**
  `MongoDatabase.connect(to:)` → `MongoCluster(connectingTo:)` throws once
  TCP is refused (localhost with nothing listening); an *unroutable* host
  waits on TCP timeout × up to 3 attempts (`makeConnectionRecursively`).
  Reset collections with `deleteAll(where: [:])`, not `drop()` (missing
  namespace is a server error). The dev machine had Mongo on 27017; macOS
  CI has none (skip path), Linux CI has `mongo:8` (real path).
- **Layout naming glue pattern:** until #47 lands, ADR-0004-spelled
  `@layout(Layouts.Public(…))` compiles only through an app-side
  `enum Layouts { typealias Public = LayoutsPublic }` — the compiled corpus
  does this in `CompiledGoldens/Models.swift`. Any new glue file must be
  named on #47's delete list.

**Why:** These were each probed or read from the checkouts while planning
#11; re-deriving them costs minutes and re-doubting them forks the shape of
test helpers across suites.

**How to apply:** Cite when planning #12, #13, #26, any M1 controller/ODM
issue, or any test that boots Vapor or touches Mongo. Related:
[[cumulus-build-plugin-facts]], [[cumulus-codegen-contract]],
[[cumulus-issue-overlap]].

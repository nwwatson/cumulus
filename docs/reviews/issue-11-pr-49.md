# Review: PR #49 — CumulusFixtures: the miniature integration app (issue #11)

Branch `issue-11-cumulusfixtures-miniature-integration-app` against `master`,
reviewed at `8f9dba7`.

## Verdict

**Approve.** Every acceptance criterion is met with evidence in the code, CI
is green on all three jobs, and the Mongo skip path was reproduced locally
in both directions (real server → test runs; refused port → test skipped).
No blocking findings. Two non-blocking items, both about follow-through
rather than the change itself.

## Acceptance Criteria

- **`CumulusFixtures` target added to `Package.swift`, with the template
  plugin attached** — met. `Package.swift:61-70`: target depends on
  `CumulusView`, `CumulusData`, Vapor; `exclude: ["README.md"]`;
  `plugins: ["CumulusTemplatePlugin"]`. Verified the plugin actually runs:
  editing `views/pages/home.html` and rebuilding produced exactly one
  `Compiling template` line and regenerated
  `.build/plugins/outputs/.../Generated/pages/home.swift`.
- **Contains a layout, a component, a page using both, a controller action
  rendering it, and one `Model` type** — met.
  - Layout: `Sources/CumulusFixtures/views/layouts/public.html:1-6`.
  - Component: `Sources/CumulusFixtures/views/components/greeting.html`
    (from #10, unchanged).
  - Page using both: `Sources/CumulusFixtures/views/pages/home.html:2,4`
    (`@layout(Layouts.Public(...))` and `<Greeting .../>`); the generated
    `pages/home.swift:12,17` confirms both calls are emitted.
  - Controller action: `Sources/CumulusFixtures/Controllers/PagesController.swift:20-25`
    (`home(_:)` renders `PagesHome` into an HTML `Response`), registered by
    `CumulusFixtures.configure(_:)` at `CumulusFixtures.swift:14-16`.
  - Model: `Sources/CumulusFixtures/Models/Note.swift:10-13` conforms to
    `CumulusData.Model`.
- **A test target boots it and asserts rendered HTML for at least one
  route** — met. `Tests/CumulusFixturesTests/FixtureAppTests.swift:13-27`
  boots via `withApp(configure: CumulusFixtures.configure)`, issues
  `GET /`, asserts status, content type, `<!DOCTYPE html>`, and full-body
  equality with the compiled template. The literal HTML itself is pinned
  in `FixtureTemplateTests.swift:14-21`, so the equality assertion is not
  circular. A 404 check (`:29-39`) proves the router, not a catch-all, is
  answering.
- **Builds on macOS and Linux in CI** — met. `gh pr checks 49`:
  `swift-format lint` pass (39s), `Build & test (macOS)` pass (1m47s),
  `Build & test (Linux + MongoDB)` pass (3m5s). Linux log shows
  `round-trips through its collection` ran and passed (2.0s); macOS log
  shows it skipped with `MongoDB unreachable at CUMULUS_TEST_MONGO_URL`.
- **Stays miniature — documented growth rule in the target's README** —
  met. `Sources/CumulusFixtures/README.md:24-42` states the rule ("grows
  only when a subsystem has nowhere else to be integration-tested") with
  three concrete conditions for additions.
- **Mongo-touching parts skip cleanly when `CUMULUS_TEST_MONGO_URL` is
  unreachable** (from the issue body / CLAUDE.md) — met.
  `Tests/CumulusFixturesTests/TestDatabase.swift:13-34` reads the env var
  with the CLAUDE.md default and probes with a real connect;
  `FixtureModelTests.swift:16-19` gates the round-trip with
  `.enabled(...) { await TestDatabase.isReachable() }`. Reproduced locally:
  `CUMULUS_TEST_MONGO_URL=mongodb://127.0.0.1:1/cumulus_test swift test
  --filter FixtureModelTests` → skipped, suite passed; with the default URL
  and a local Mongo → 7/7 passed.
- **Out of scope: becoming a second Prose** — respected. One page, one
  model with two `String` fields, no assets/sessions/navigation; README
  explicitly says "Keep it Prose-agnostic".

## CLAUDE.md conventions

- Swift 6 language mode: `swift-tools-version:6.1` (`Package.swift:1`),
  no per-target override; `Note` is implicitly `Sendable`; no
  `@unchecked Sendable` anywhere in the diff.
- Swift Testing throughout (`@Suite`, `@Test`, `#expect`, `.enabled`).
- Public API documented with Rails analogue: `CumulusFixtures.configure(_:)`
  (`CumulusFixtures.swift:12-13`), `PagesController` (`:3`), `Note` (`:3-9`).
- Milestone checklist: `docs/issues/m0/README.md:103-107` ticks #11 in the
  same commit. PR body says `Closes #11`.
- Formatting: `swift format lint --strict` on the changed paths exits 0.
- The plan's "say so on #47" step was done: #47 carries a comment naming
  `Sources/CumulusFixtures/Layouts.swift` for deletion.
- Real Mongo, never a mocked driver: the round-trip goes through
  `MongoKitten` against a live server.

## Blocking

None.

## Non-blocking

1. **The "Controllers and the render bridge" follow-up is not filed.**
   `docs/plans/issue-11.md` (Non-Goals) suggests filing a `kind:api-design`
   `needs-adr` issue before #12 is planned, and the fixture's own README
   (`Sources/CumulusFixtures/README.md:38-42`) says a hand-rolled
   `Response` "is a framework issue to file". `gh issue list --state open`
   has no such issue, and `docs/issues/m0/README.md` has no box for it.
   The PR body does not promise it, so this is not a contract breach, but
   `PagesController.swift:5-9` now documents a gap that nobody owns.
   Recommend filing it and adding a checklist box (m0 or m1) before #12's
   plan starts, since #12 is the first issue that cannot dodge the bridge.

2. **`TestDatabase.isReachable()` and the round-trip test never close the
   connections they open.** `TestDatabase.swift:29` and
   `FixtureModelTests.swift:21` both call `MongoDatabase.connect(to:)` and
   drop the result without a disconnect. Harmless for one process-scoped
   test today, but the helper is explicitly slated for extraction into
   shared test support in M1 (`TestDatabase.swift:8-10`); close them there
   (or now, if cheap) so the pattern copied into every ODM suite is not a
   leak per test.

3. **Shared-collection reset.** `FixtureModelTests.swift:25` runs
   `deleteAll(where: [:])` on `notes` in the shared `cumulus_test`
   database. Fine while this is the only Mongo test in the repo; once M1
   ODM suites run in parallel against the same database, any suite using
   the same collection name will race. Worth a line in the M1 test-support
   extraction, not a change here.

## Notes

- Layout naming: `Sources/CumulusFixtures/Layouts.swift` is the plan's
  interpretation (b) — a three-line `enum Layouts { typealias Public =
  LayoutsPublic }` mirroring `Tests/CumulusViewTests/CompiledGoldens/Models.swift`
  so the template is written the ADR-0004 way. The generated
  `pages/home.swift:12` calls `Layouts.Public(title:)`, so the alias is
  load-bearing; #47 must delete it, and #47 knows. No `TemplateTypeName`
  or codegen change, no golden moved — correct scope.
- Escaping is proved at both interpolation sites the page adds
  (`<title>` in the layout and the component prop) —
  `FixtureTemplateTests.swift:25-29`.
- The README inventory (`README.md:7-19`) does not list `Layouts.swift`;
  a reader counting files will find one more than the inventory names.
  The file's own doc comment explains itself, so this is a nit only.
- `.claude/agent-memory/issue-planner/project_fixture_and_test_facts.md`
  is accurate against the code as merged (README exclude, `withApp`
  spelling, skip idiom, refused-vs-unroutable connect behaviour, glue
  pattern). Versioned agent memory inside implementation PRs is the
  repo's convention.
- Working tree left clean after probes (`git status` empty).

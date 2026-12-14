---
name: cumulus-fixture-and-test-facts
description: Verified facts for planning anything that touches CumulusFixtures, boots a Vapor app in tests, needs a real-Mongo skip, or registers a Controller action — README-in-target warning, VaporTesting/Swift Testing spellings, MongoKitten connect failure shape, ADR 0006 bridge + SE-0418/Sendable probe results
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
- **Controller/render bridge is ADR 0006 (accepted 2026-09-17), lives in
  `CumulusCore`.** `Controller: Sendable {}` (requirement-free),
  `render(_:status:) -> Rendered<Page>` (renders inside
  `encodeResponse(for:)`, `Content-Type: text/html; charset=utf-8`), and the
  package edge is CumulusCore → CumulusView (CumulusView depends on
  nothing). Routes builder deferred to an M1 sibling ADR; until then
  registration is `app.get(use: PagesController().home)`. Probed (Swift
  6.4, vapor 4.122.1, language mode 6): a method reference on a `Sendable`
  struct registers with **no `@Sendable`** (SE-0418 holds), for async and
  sync actions and inside `app.group`. `AsyncResponseEncodable` refines
  `VaporSendableMetatype` (= `SendableMetatype` under compiler ≥ 6.2; CI is
  `swift:6.2-noble` + Xcode 26). A *public* struct gets no implicit
  `Sendable` — declare it. Vapor's `HTTPMediaType.html` serialises as
  `text/html; charset=utf-8`. `Request(application:on:)` is the convenience
  init for unit-testing an `encodeResponse(for:)` outside a route. ADR
  samples elide `import Vapor`; `CumulusCore` does not re-export it.
- **Booting an app in Swift Testing:** vapor ships the `VaporTesting`
  product (`.product(name: "VaporTesting", package: "vapor")`) with
  `withApp(configure:) { app in try await app.testing().test(.GET, "/") {
  res in … } }`; it does `Application.make(.testing)` + `asyncShutdown`.
- **Swift Testing skip idiom for Mongo:** `ConditionTrait.enabled(_
  comment:) { async Bool }` and `.enabled(if: Bool, _:)` both typecheck
  (verified via swiftc against Xcode's Testing.framework). A skipped test
  is reported as skipped — that is "skips cleanly". No shared Mongo helper
  exists in the repo yet; the first one lives in `CumulusFixturesTests`.
- **Platform-gated tests gate on the property relied on, not a proxy**
  (review finding on #97): `.enabled(if:)` is a runtime autoclosure, so a
  test needing "`/tmp` resolves to `/private/tmp`" gates on
  `realpath("/tmp") == "/private/tmp"`, not `fileExists("/private/tmp")`.
  `resolvingSymlinksInPath()` strips `/private` on Darwin;
  `destinationOfSymbolicLink(atPath: "/tmp")` returns the *relative*
  `"private/tmp"`. CLI-target `private static` helpers are widened to
  `internal` for `@testable import cumulus_cli` rather than duplicated in
  the test file — the existing idiom for `AppGenerator` statics.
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

**`docker-compose.yml`'s `mongodb/mongodb-atlas-local:8.0` and `./init`
(verified 2026-09-22 by running the image):** the entrypoint is
`/usr/local/bin/runner server` (Go), not the stock `docker-entrypoint.sh`,
and grepping the binary shows nothing useful — but a mounted
`/docker-entrypoint-initdb.d` **does** run both `.js` (via bundled
`mongosh`) and `.sh` scripts on first start (~15 s after boot) and
re-runs neither on `docker restart`. Probe shape: `docker run -d` the
image with a scratch init dir and a second `/out` bind mount, poll
`mongosh --eval countDocuments()`. Any plan touching `init/` or the
compose comment should cite this rather than the binary grep.

**After #103 (2026-09-25):** `CumulusTesting.TestDatabase` (a library
target, not a test target) is the shared skip helper — do not plan a
second one. A test gets a `Database` with `withApp { app in let db = try
await app.cumulus.database.connect(to: TestDatabase.url) … }`
(`DatabaseTests` is the idiom); `Database.connect(to:logger:)` is
`package`, callable from any test target in the package. **`req.db` traps
(`preconditionFailure`) when no database is connected**, and the fixture
boots without one when Mongo is unreachable — so any fixture-route test
that hits a `req.db` route without the Mongo `.enabled` gate crashes the
whole test process rather than failing one case. Seed with
`db.mongo[collection].insertEncoded`/`insert`; there is no ODM
`insert(on:)` until the importer's issue.

**Shared test collections — sole-writer rule (review of #138,
2026-09-25):** Swift Testing runs suites *and* the cases inside a suite in
parallel, so `deleteAll(where: [:])` on a collection any other case seeds
is a race (reproduced ~1 in 6: `FixtureModelTests` wiped `notes` between
`FixtureAppTests.foundNoteRenders`' insert and its GET). Rule for plans:
a test may wipe a collection only if it is the sole writer (private model
in a `.serialized` suite — `QueryIntegrationTests`/`articles`,
`DatabaseTests`/`database_probe`); every test on a shared collection
(`notes` from `CumulusFixtures`) inserts fresh `ObjectID`s / per-run UUID
titles, reads by `_id` or that title, and cleans up with
`deleteOne(where: ["_id": id])` after its assertions. Never propose
`.serialized` as the fix — it hides the defect. Verify with a ≥10-run
`swift test --skip-build --filter <suite>` loop plus the refused-port
skip run. Related BSON fact: `Document`'s subscript setter removes an
existing key's bytes and *appends* the new value
(`BSON/Document/Document+Subscripts.swift`), so re-setting a key moves it
to the end — sort-priority claims about repeated keys must say so.

**Probe-shell gotchas (zsh):** `echo ======` fails (`=cmd` expansion);
`grep --include=*.swift` fails with "no matches found" — quote the glob.

**Source-scanning policy tests (added 2026-09-29, #109):** the repo's
"policy test" idiom is `CompileFailTests.packageRoot` in
`Tests/CumulusDataTests` — `URL(fileURLWithPath: #filePath)` with three
`deletingLastPathComponent()` — then a Foundation walk. Use
`FileManager.enumerator(atPath:)` (relative strings) rather than
`enumerator(at:)` (Darwin realpaths entries) when comparing path prefixes,
skip `//` lines, and always add a vacuity guard (`#expect` the walk visited
a named file) plus mutant probes in the PR body. `Sources/cumulus/AppTemplate`
sits under `Sources/`, so a `Sources/**` walk covers the `cumulus new`
template for free.

**Wall-clock bounds in `CumulusDataTests` measure the compile-fail tests,
not the code under test (measured 2026-12-10, #358).** `CompileFailTests`
and `PublicTypeNameTests` (about 30 tests) run `swiftc` and block on
`exited.wait()`/`waitUntilExit()` inside `@Test` bodies, so the 10-thread
cooperative pool is held until the compilers finish. Every async test in
the target then reports 15 to 25 s (more under machine load; the stall has
no upper limit). A refused Mongo connect timed alone at load average 100
was still 0.009 s; inside the whole target run the same call measured up
to 19 s, with the driver's "Creating new connection" log line at +4 ms and
the failure line only on resume. Probe shape: a capturing `LogHandler`
(swift-log now requires `log(event: LogEvent)`; the old method is a
deprecation error under warnings-as-errors) plus `Task.detached { usleep }`
blockers started after the clock.

**How to apply:** never plan an `elapsed < bound` assertion around an
`await` in this target (or any target whose tests block on subprocesses);
assert on the cause instead (a refused connect's reason contains
`Connection refused`, strerror text on both platforms; an unroutable
host's is `Connect timeout (10 s)`). The boot connect path has no 30 s
timeout; 30 s is the driver's query timeout. Moving the `swiftc` runs off
the pool was left as a follow-up by #358's plan; check whether it landed.

**Pool stalls have more than one cause; bisect with `--skip` before
planning a fix (measured 2026-12-13, #365 planning, macOS 6.4.2, load
6-10).** Making the `swiftc` wait non-blocking alone left the refused
connect at 2.6-4.0 s (master 3.9-6.9 s). The larger cause was synchronous
CPU work: `PublicTypeNameTests.declaredTypeName` compiled a `Regex` per
source line (about 5 s per scan in a debug build, eleven tests). Fixing
both still left 1.1-1.4 s, from about 35 compilers starving the CPU;
`.serialized` on both suites gave 0.21 s (target run 7.4 s), a 4-wide actor
gate 0.55 s (run 3.2 s). Floor with both suites skipped: 0.15-0.19 s.
Method: `swift test --skip-build --filter T --skip SuiteA --skip SuiteB`
and read the per-test "passed after" lines; a suite that is slow when run
alone and runs no subprocess is doing CPU work on the pool.
- **Regex compilation is expensive in debug test builds**: never compile
  one per line or per item in a scan; `Regex` is not `Sendable`, so hoist
  it to a local, not a `static let`.
- **On macOS (swiftbuild backend) `swift test` runs each test target as its
  own test run** (one "Test run with N tests" line per target), so targets
  do not share a cooperative pool there. On Linux there is one test bundle;
  cross-target stalls exist only there (not measured).
- **Probed non-blocking process wait** (6.4.2 and `swift:6.2-noble`, clean
  under `-swift-version 6 -warnings-as-errors`): create the `Process`
  inside `withCheckedThrowingContinuation`, resume from
  `terminationHandler` with `$0.terminationStatus`, resume throwing in the
  `catch` of `run()`; send stderr to a temp file (`FileHandle(forWritingTo:)`)
  so no pipe is drained. No `waitUntilExit` at all; 5/5 runs and 40
  concurrent children passed on Linux. A sync `static let` skip check
  becomes `static let probe = Task { … }` plus an `async` property, and the
  trait becomes `.enabled("…") { await … }` (`enabled(if:)` is sync only).
- Whether #365 landed (and its follow-up for `SourceLocationTests` and the
  CLI test helpers, which still block): check before citing.
- Waiting for a background build without `sleep`:
  `bash -c 'tail -n +1 -f "$0" | { grep -m1 "^exit"; pkill -P $$ tail; }' log`.

**Database-name checks:** the expected name is
`DatabaseURL.settings(from: TestDatabase.url).targetDatabase` (`package`,
reachable from every test target). Sessions run the gate with their own
`CUMULUS_TEST_MONGO_URL=…/cumulus_test_<suffix>`; to find name-dependent
tests, run the whole `swift test --skip-build` on a scratch copy under
such a URL (only two failed before #358) and drop that database after.
Queue, mail and CLI helpers derive scratch names from the URL's host only.
A full `swift test` took about 4 minutes at load 50+; a scratch copy's
first `swift build --build-tests` 154 s.

**Child processes in tests — what landed and what was probed (2026-12-14,
#379 planning; macOS 6.4.2 and `swift:6.2-noble`).** #365 landed (PR #380):
`CompileFailTests.swiftc` is the continuation + temp-file wait and both
compile suites are `.serialized`. Check whether #379 landed before citing the
rest as current.
- **Synchronous `@Test` bodies also run on the cooperative pool**, so a sync
  test that blocks counts exactly like an async one.
- **Two kinds of site.** A test that spawns its own child gets the
  continuation wait. A test whose subject is blocking production code
  (`runToCompletion`, `ChildProcess.stop`, `DevRunner.loop`) cannot; it hops
  to a `Thread.detachNewThread` and awaits a continuation. Use `Thread`, not
  `DispatchQueue.global()` (Linux's default executor sits on the global
  queues).
- **An `#expect` that fails on a detached thread is reported against
  "«unknown»" on 6.2.4 and the test itself passes** (the run still fails);
  6.4 attributes it correctly. Plans must keep expectations on the test's
  task and have blocking closures return values.
- **Sync and async overloads taking a closure: the closure body picks.** A
  body with `await` selects the async overload; a body without selects the
  sync one even in an async caller, and `await` on that call is an error
  under warnings-as-errors ("no 'async' operations occur within 'await'
  expression"). Both toolchains.
- **A plain `.target` with `path: "Tests/<Name>"` and `package` declarations
  is usable by several test targets** on both platforms; no product, so apps
  cannot import it, and the `Sources/**` policy scans do not see it. Test
  targets cannot depend on each other, which is why a helper shared by test
  targets needs this or copies.
- **Combined stdout+stderr to a file needs the same `FileHandle` for both**
  (shared offset keeps order; probed with 800 KB of output and 40 concurrent
  children on Linux).
- **`.serialized` is not a universal fix for compiler suites.**
  `SourceLocationTests` runs three compilers per test: master 3.0-3.5 s,
  non-blocking and parallel 4.1-4.2 s, non-blocking and serialized 17-23 s,
  stub modules built once 1.2 s. Measure before copying #365's choice.
- `DevRunner` is not `Sendable` (`any AppBuilding`); `ChildProcess`,
  `DevRunner.Inbox` are. A dispatch signal source installed from a detached
  thread still gets a process-directed SIGTERM on both platforms.
- Baselines: `--filter CumulusTemplatesTests` 439 tests; `--filter
  CumulusCLITests` 231 tests in 2.5-2.8 s without the generator build. The
  first run after a build is two to three times slower; discard it.
- Other blocking sites, now tracked in #382: `TemplateCompilerToolTests`
  (pipe read) and `TailwindTests` (`Tailwind.build`).
- Scratch-copy recipe: `cp -cR <worktree> <scratch>` then
  `swift build --build-tests` took 122 s (the copied `.build` is not reused).

**Planning #382 (2026-12-14): what the shared test target did and did not
hold, and two probe facts.** Check whether #382 landed before citing.
- After #379, `Tests/CumulusTestSubprocess` held only `TestSubprocess.run`.
  `onBlockingThread` (the dedicated-`Thread` hop) was an internal function
  in `Tests/CumulusCLITests/GeneratorTestSupport.swift`, so another test
  target could not reach it; #382's plan moves it into the shared target as
  `package`. Before planning "reuse the #379 helper", grep for where the
  helper actually is.
- **Cheap way to make the template compiler emit a lot of stderr:**
  `Diagnostic.render()` echoes the offending source line as a snippet, so
  one erroring line of N bytes gives about N bytes of diagnostics
  (`"<h1>{ post.title" + 200,000 x` gave 200,124 bytes, error at 1:5, 0.08 s).
- The built tool at `.build/out/Products/Debug/cumulus-template-compiler`
  can be run directly for such probes; an unread stderr pipe hangs it above
  64 KB (the tool writes one block with one `FileHandle.write`).
- A test whose failure mode is a hang needs a kill timer for its red proof;
  macOS has no `timeout`: `perl -e 'alarm 90; exec @ARGV' swift test …`.
  `.timeLimit` does not help when the thread is blocked in `write`.


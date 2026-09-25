# Issue #103: Database boot: MONGO_URL configuration, connection lifecycle, and `req.db` for controllers

## Understanding

Build the thing ADR 0013 §10 delegated to this issue: the connection
lifecycle and environment resolution behind `app.cumulus.database.connect()`,
the `Database` value it produces, and `req.db` as the way a controller reaches
it. Today none of it exists:

- `Sources/CumulusData/Model.swift:5` is `public typealias Database =
  MongoDatabase` — the driver type leaks under the name ADR 0013 §12 reserves
  for a wrapper. Nothing else in the repo uses the alias (grepped), so
  replacing it with the struct is a rename with one definition site.
- `Sources/CumulusCore/Cumulus.swift` is a top-level `enum Cumulus` holding
  `version`. There is no `app.cumulus` namespace; ADR 0010's
  `app.cumulus.routes(Routes.self)` (#112) and ADR 0013's
  `app.cumulus.models` (#106) both assume one, so this issue creates the
  namespace they extend.
- `cumulus new`'s `configure.swift` (`Sources/cumulus/AppTemplate/app/config/
  configure.swift`) registers a `FileMiddleware` and routes; no database.
  The #12 plan fenced this out on purpose ("no Mongo connection in
  `configure` — nothing in M0 reads a database").
- `Tests/CumulusFixturesTests/TestDatabase.swift` is the only Mongo-skip
  helper; the #11 plan's Non-Goals said "the M1 ODM issues can extract it when
  a second test target needs it". This issue is that extraction.

**Interpretations this plan fixes, where the issue is silent:**

1. **`<app>` in the development default `mongodb://localhost:27017/
   <app>_development`.** The framework has no app-name concept at runtime.
   Rails bakes `hello_development` into `database.yml` at `rails new` time;
   the runtime analogue here is the last path component of
   `app.directory.workingDirectory` (Vapor's `DirectoryConfiguration.detect()`
   is `getcwd`, verified in vapor 4.122.1), normalised to a MongoDB database
   name: lowercased, `-` → `_` (the `cumulus new` name validator already
   limits names to `[A-Za-z0-9_-]`). `cumulus dev`, `swift run App serve`
   and `swift test` all run with the app directory as cwd (`DevRunner.swift:134,
   189` set `currentDirectory: app`). The same rule is applied by the
   generator to a new `__DATABASE_NAME__` placeholder so `.env.example`'s
   value and the framework default name the same database. The fixture never
   depends on this (it passes an explicit URL), so worktree directory names
   are irrelevant.
2. **`.testing`.** `CUMULUS_TEST_MONGO_URL`, else
   `mongodb://localhost:27017/<app>_test`, logged at `.info` like the
   development default. Any environment other than `development`/`testing`
   (production, or a custom name such as `staging`) requires `MONGO_URL` —
   the safe direction.
3. **`req.db` before `connect()`** is a programmer error, not a thrown error:
   `preconditionFailure` naming `app.cumulus.database.connect()`, the same
   precedent ADR 0013 §2 sets for an unresolvable KeyPath. A throwing getter
   would put `try` on every `req.db` in every ADR sample for a condition a
   correctly written `configure` can never produce.
4. **"Fails fast" for an unreachable server.** Probed with a scratch package
   against MongoKitten 7.16.3 (2026-09-25, macOS, Swift 6.4):

   | target | `MongoDatabase.connect(to:)` result |
   |---|---|
   | refused (`localhost:27018`, nothing listening) | throws after **0.01 s** (`NIOConnectionError`, message names `localhost/127.0.0.1:27018`) |
   | DNS failure (`nonexistent.invalid`) | throws after **0.33 s** |
   | unroutable (`10.255.255.1`) | throws after **10.02 s** — `ChannelError Connect timeout (10 s)`, NIO's `ClientBootstrap` default; cancelling the task after 2 s does not shorten it (still 10 s total) |
   | missing database name (`mongodb://localhost:27017`) | throws in 0.00 s after a `critical` log line from MongoKitten |
   | bad scheme (`postgres://…`) | `MongoInvalidUriError` in 0.00 s; its description does **not** echo the URI |

   The eager `MongoCluster(connectingTo:)` path makes **one** connection
   attempt (`_getConnection()` → `makeConnection`, `Cluster.swift:317–336`,
   `447`); the 3-attempt `makeConnectionRecursively` (`Cluster.swift:579`)
   only serves later pool requests. So there is no retry loop to defeat at
   boot: the worst case is NIO's 10 s connect timeout, then a thrown error.
   This plan adds **no timeout wrapper** (a structured race cannot return
   before the connect task finishes, and cancellation is ignored) — "not
   silently" is met by an `.info` line naming the redacted URL *before* the
   attempt, and "fails" is met by translating whatever MongoKitten throws
   into `DatabaseError.unreachable` with the redacted URL. The test pins the
   refused case only (deterministic and instant); the 10 s bound is
   documented on the error.
5. **Where the environment-resolution table test lives.** The issue says
   `CumulusCoreTests`; the resolver has to live in CumulusData (it is
   `app.cumulus.database`'s, and CumulusCore must not know `MONGO_URL`), so
   the table is a `CumulusDataTests` suite. `CumulusCoreTests` gets the one
   thing CumulusCore owns: the `app.cumulus` namespace.
6. **Generated apps now need MongoDB to run their tests.** The generated
   `configure` calls `connect()` unconditionally (the issue's shape), and
   `AppTests` boots through `configure`, so `swift test` in a fresh app needs
   a reachable server in `.testing` — exactly like a `rails new` app on
   Postgres. The generated `README.md`, `bin/setup` and `ci.yml` currently
   claim "database-backed tests skip cleanly without it"; that claim becomes
   false and is corrected (the macOS CI job becomes build-only). The nested
   generator build test runs the generated app's `swift test` only when
   `TestDatabase.isReachable()`; the build half always runs. This is a real
   DX change and is called out in Risks.

Nothing in the issue is impossible; #101 (ADR 0013) is merged.

## Milestone

**M1** (PRD §5: "serves the real blog content read-only in a production-shaped
deployment"). The Prose need is every public controller —
`posts_controller.rb`, `categories_controller.rb`, `authors_controller.rb`,
`tags_controller.rb`, `pages_controller.rb` — which is load-then-render over
`req.db` (ADR 0013's canonical example, ADR 0006's `CategoriesController`),
and #119's production deploy, which configures the database from `MONGO_URL`
rather than a literal. Ledger row: `docs/issues/m1/README.md` line 98.

## ADR Coverage

**ADR 0013 §10 and §12 (accepted 2026-09-25)** cover the app-developer API the
issue names: `public struct Database: Sendable` wrapping `MongoDatabase`,
`db.mongo` as the single escape hatch, `req.db`, `app.cumulus.database`,
`app.cumulus` as a CumulusCore namespace CumulusData extends, and the
`connect()` call in `configure.swift` ("Boot" sample). §10 says in so many
words "Connection lifecycle and environment resolution are #103's" — the
`MONGO_URL` / development-default / `CUMULUS_TEST_MONGO_URL` contract and the
once-only/close-on-shutdown rules are the issue body's, within that
delegation. **No `/design-api` is needed.**

Reported honestly, the members this plan adds that no accepted ADR spells out
(all inside §10's delegation, all additive, none reshaping a Prose
controller):

| Member | Why it exists | Who uses it |
|---|---|---|
| `app.cumulus.database.connect(to url: String)` | the explicit-URL form the issue's third criterion needs ("the database `connect()` was given") | fixture `configure`, tests, later `cumulus db prepare` (#106) |
| `app.cumulus.database.current: Database?` | the app-level read the fixture and tests use to compare with `req.db`; `req.db` is defined through it | tests, #106 |
| `DatabaseError` (`missingURL`, `invalidURL`, `alreadyConnected`, `unreachable`) | the issue's "typed error" criteria | apps that catch boot errors; the fixture |
| `Database.description` (the redacted URL) | log lines and error messages | logging |
| `Application.Cumulus.application` | how CumulusData's extension reaches the app | framework only |
| `.env.example` + `__DATABASE_NAME__` placeholder | the issue's generator criterion | `cumulus new` |

`Database(mongo:)` and `Database.close()` are `package`-scoped, not public.
`app.cumulus.models` (§10) is **not** built here — #106 owns it.

## Files to Touch

### CumulusCore
- `Sources/CumulusCore/Cumulus.swift` — add `extension Application { public
  struct Cumulus: Sendable { public let application: Application }; public var
  cumulus: Cumulus { get } }` beside the existing top-level `enum Cumulus`
  (Vapor's own `Application.Fluent`/`Application.Views` naming; a doc comment
  notes that inside an `extension Application` body bare `Cumulus` is the
  nested type, spell the version enum `CumulusCore.Cumulus` there). Rails
  analogue in the doc comment: `Rails.application.config`.

### CumulusData
- `Sources/CumulusData/Model.swift` — delete `public typealias Database =
  MongoDatabase` and its "no driver abstraction layer" comment (the struct
  replaces it; ADR 0001's "no abstraction layer" still holds — the wrapper
  has one stored property and no query API).
- `Sources/CumulusData/Database.swift` (new) — `public struct Database:
  Sendable, CustomStringConvertible { public let mongo: MongoDatabase; public
  let description: String /* redacted URL */ }`; `package init(mongo:
  redactedURL:)`; `package static func connect(to url: String, logger: Logger)
  async throws -> Database` (parse → pre-check database name → log → connect →
  translate errors); `package func close() async` (`(mongo.pool as?
  MongoCluster)?.disconnect()` — verified: `MongoDatabase.pool` is the
  cluster, cast succeeds, `disconnect()` flips `connectionState` to
  `.closed`). `MongoDatabase` is `@unchecked Sendable` in the driver, so the
  wrapper's `Sendable` needs no comment.
- `Sources/CumulusData/DatabaseError.swift` (new) — `public enum
  DatabaseError: Error, Equatable, Sendable, CustomStringConvertible`:
  `.missingURL(variable: String, environment: String)`,
  `.invalidURL(reason: String)` (never echoes the URL),
  `.alreadyConnected(url: String)` (redacted), `.unreachable(url: String,
  reason: String)` (redacted url; reason is MongoKitten's/NIO's description).
  Messages name `MONGO_URL` where the criteria require it; doc comment on
  `.unreachable` states the 10 s NIO bound.
- `Sources/CumulusData/DatabaseURL.swift` (new, `package enum DatabaseURL`)
  — pure functions: `resolve(environment: Environment, variables: [String:
  String], appName: String) throws(DatabaseError) -> (url: String, source:
  Source)` with `Source = .variable(String) | .developmentDefault |
  .testingDefault`; `databaseName(for appName: String) -> String` (lowercase,
  `-`→`_`; mirror of the generator's rule, cross-referenced in a comment);
  `redacted(_ settings: ConnectionSettings) -> String` (`mongodb://` or
  `mongodb+srv://`, hosts as `host:port` joined by `,`, `/` + database; no
  credentials, no query string).
- `Sources/CumulusData/DatabaseConfiguration.swift` (new) — `extension
  Application.Cumulus { public var database: DatabaseConfiguration }`;
  `public struct DatabaseConfiguration: Sendable { let application }` with
  `@discardableResult public func connect() async throws -> Database`,
  `@discardableResult public func connect(to url: String) async throws ->
  Database`, `public var current: Database?`; a private `StorageKey`; storage
  via `setWithAsyncShutdown(_:to:onShutdown:)` so `asyncShutdown` closes the
  cluster; the once-only guard throws `.alreadyConnected` before touching the
  network. Rails analogue: `config/database.yml` +
  `ActiveRecord::Base.establish_connection`.
- `Sources/CumulusData/Request+Database.swift` (new) — `extension Request {
  public var db: Database }` = `application.cumulus.database.current` or
  `preconditionFailure("req.db used before app.cumulus.database.connect() —
  call it in configure(_:)")`. Doc comment carries ADR 0013 §10 and the Rails
  analogue (`ActiveRecord::Base.connection`, minus the global).

### CumulusTesting (new target)
- `Package.swift` — add `.target(name: "CumulusTesting", dependencies:
  ["CumulusData"], swiftSettings: strictWarnings)` under a `// MARK: Test
  support` comment (Vapor's `VaporTesting` is the precedent for a `Sources/`
  library that only tests consume; not in any product); add `"CumulusTesting"`
  to `CumulusFixtures`, `CumulusDataTests`, `CumulusFixturesTests`,
  `CumulusCLITests`; add `.product(name: "VaporTesting", package: "vapor")`
  and `.product(name: "MongoKitten", package: "MongoKitten")` to
  `CumulusDataTests` (it boots an app and casts `pool` to `MongoCluster`).
- `Sources/CumulusTesting/TestDatabase.swift` (new; moved from
  `Tests/CumulusFixturesTests/TestDatabase.swift`, made `public`) — `url`
  unchanged (`CUMULUS_TEST_MONGO_URL` ?? `mongodb://localhost:27017/
  cumulus_test`); `isReachable()` now goes through `Database.connect(to:
  logger:)` and `close()` — the framework's own check, so the fixture's
  "boot without a database" branch and every skip trait agree. The doc
  comment's unroutable-host note is rewritten with the probed 10 s figure.
- `Tests/CumulusFixturesTests/TestDatabase.swift` — **deleted**.

### CumulusFixtures
- `Sources/CumulusFixtures/CumulusFixtures.swift` — `configure` becomes
  `async throws`; before routes: `do { try await
  app.cumulus.database.connect(to: TestDatabase.url) } catch
  DatabaseError.unreachable { app.logger.notice("…booting without a
  database") }` (any other `DatabaseError` propagates — a bad URL is a real
  failure). `import CumulusData`, `import CumulusTesting`.
- `Sources/CumulusFixtures/README.md` — inventory sentence for `configure`
  (connects when the test server is reachable, boots without one otherwise;
  names #103).

### cumulus-cli (generator)
- `Sources/cumulus/AppGenerator.swift` — `substitute` gains
  `__DATABASE_NAME__` → `Self.databaseName(for: appName)` (lowercase,
  `-`→`_`; comment cross-references `DatabaseURL.databaseName`); `static func
  databaseName(for:)` is `internal` so `NewCommandTests` can pin the table.
- `Sources/cumulus/AppTemplate/app/config/configure.swift` — `import
  CumulusData`; first statement `try await app.cumulus.database.connect()`
  with a two-line comment (`MONGO_URL`, or `mongodb://localhost:27017/
  __DATABASE_NAME___development` in development).
- `Sources/cumulus/AppTemplate/.env.example` (new dotfile; exe-target
  resource dotfiles survive on both platforms per the #84 probe) — comment
  block + `MONGO_URL=mongodb://localhost:27017/__DATABASE_NAME___development`.
- `Sources/cumulus/AppTemplate/.gitignore` — append `!.env.example`
  (the existing `.env.*` line would otherwise ignore the example).
- `Sources/cumulus/AppTemplate/README.md` — Setup: MongoDB is required at
  boot; `MONGO_URL` / `.env` / `.env.example`; tests use
  `CUMULUS_TEST_MONGO_URL` or `<db>_test`. Remove "database-backed tests
  skip cleanly without it".
- `Sources/cumulus/AppTemplate/bin/setup` — the no-Mongo warning says
  `swift test` and `cumulus dev` need a server (`MONGO_URL` /
  `CUMULUS_TEST_MONGO_URL`) and that `bin/check` will fail at the test step
  without one. Stays a warning (mongosh may be absent while a Docker Mongo
  runs).
- `Sources/cumulus/AppTemplate/.github/workflows/ci.yml` — `test-macos`
  drops the `swift test` step (build-only, comment says why); `test-linux`
  unchanged (its `mongo:8` service and `CUMULUS_TEST_MONGO_URL` already
  fit).
- `Sources/cumulus/AppTemplate/Tests/AppTests/AppTests.swift` — one
  doc-comment sentence: booting through `configure` connects, so these need
  the test database. No test changes.
- `Sources/cumulus/AppTemplate/Dockerfile` — **unchanged** (#119).

### Tests
- `Tests/CumulusCoreTests/CumulusNamespaceTests.swift` (new) — `app.cumulus`
  hands back the application.
- `Tests/CumulusDataTests/DatabaseURLTests.swift` (new) — resolution and
  redaction tables (no Mongo).
- `Tests/CumulusDataTests/DatabaseTests.swift` (new) — lifecycle + `req.db`
  round trip (real Mongo, skips), refused-host and redaction (no Mongo).
- `Tests/CumulusFixturesTests/FixtureModelTests.swift` — `import
  CumulusTesting`; the trait and `TestDatabase.url` calls are otherwise
  unchanged.
- `Tests/CumulusFixturesTests/FixtureAppTests.swift` — add one Mongo-gated
  case proving `configure` connected (`app.cumulus.database.current?.mongo
  .name == "cumulus_test"`); existing cases untouched.
- `Tests/CumulusCLITests/NewCommandTests.swift` — `generatedTree` gains
  `".env.example"`; `substitutesEveryPlaceholder` asserts no
  `__DATABASE_NAME__` remains and `.env.example` contains
  `hello_development`; new `databaseNameTable` case; `.gitignore` contains
  `!.env.example`; `generatedAppBuildsAndServesThePage` gates the nested
  `swift test` on `await TestDatabase.isReachable()` (build always runs).

### Docs
- `docs/issues/m1/README.md` — tick line 98 (`#103`).
- `CLAUDE.md` — Layout line: add `CumulusTesting (test support)`.
- `.claude/skills/cumulus-conventions/SKILL.md` — ODM idioms: one bullet
  for boot (`app.cumulus.database.connect()` in `configure`, `MONGO_URL`
  contract, `req.db` traps before `connect()`); App layout: `.env.example`
  and "tests need MongoDB".

## Order of Operations

1. **Namespace.** `Application.Cumulus` + `app.cumulus` in CumulusCore;
   `CumulusNamespaceTests`. `swift build --target CumulusCore` and the new
   test pass with nothing else changed.
2. **Pure resolution.** `DatabaseError`, `DatabaseURL` (resolve, databaseName,
   redacted); `DatabaseURLTests`. No Vapor app, no network — the whole table
   is verifiable before any connection code exists.
3. **`Database` struct.** Replace the typealias; `Database.connect(to:
   logger:)`, `close()`, `description`. Build the package: the only fallout is
   the alias's removal (no users). The refused-host test from
   `DatabaseTests` can be written now against the static connect.
4. **App lifecycle.** `DatabaseConfiguration` (`connect()`, `connect(to:)`,
   `current`, storage + async shutdown, once-only guard) and `req.db`.
   `DatabaseTests` lifecycle cases (Mongo-gated).
5. **`CumulusTesting`.** Add the target and dependencies to `Package.swift`;
   move `TestDatabase` (delete the old file in the same commit — the
   `CumulusFixturesTests` target must not see two `TestDatabase` symbols);
   `FixtureModelTests` imports it. `swift test --filter CumulusFixturesTests`
   still passes.
6. **Fixture boot.** `configure` connects-or-boots-without; README inventory;
   the new `FixtureAppTests` case. Verify both branches: once with Mongo up,
   once with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/cumulus_test`
   (refused → boots without, the model round-trip reports skipped).
7. **Generator.** `.env.example`, `.gitignore`, `configure.swift`,
   `__DATABASE_NAME__`, README, `bin/setup`, `ci.yml`, `AppTests` comment;
   `NewCommandTests` updates; then `CUMULUS_GENERATOR_BUILD=1 swift test
   --filter CumulusCLITests` with Mongo up (the dev machine has it on 27017).
8. **Docs.** Ledger tick, CLAUDE.md layout, conventions skill.
9. **Gate.** `swift format --in-place --recursive Sources Tests Plugins`,
   `bin/check`, then the Linux probe: run `swift test --filter
   "CumulusDataTests|CumulusFixturesTests"` in `swift:6.2-noble` (no Mongo in
   the container → every gated case reports skipped, the refused-host and
   URL-table cases run and pass, `FixtureAppTests` boots without a database).
   Pipe `git archive "$(git write-tree)"` into the container rather than
   mounting the worktree. State both results in the PR body.

## Test Strategy

Swift Testing throughout; no golden files change (no template-compiler
behaviour is touched); no driver mocks anywhere — every Mongo case hits the
real server or skips through `TestDatabase.isReachable()` with the existing
`.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await
TestDatabase.isReachable() }` spelling.

**`@Suite("Cumulus namespace")` — `Tests/CumulusCoreTests/CumulusNamespaceTests.swift`**
- `handsBackTheApplication`: `withApp { app in #expect(app.cumulus.application === app) }`.

**`@Suite("Database URL resolution")` — `Tests/CumulusDataTests/DatabaseURLTests.swift`** (no Mongo; `@testable import CumulusData`)
- `resolvesPerEnvironment`, parameterised over the table:

  | environment | variables | expected |
  |---|---|---|
  | `.production` | `[:]` | throws `.missingURL(variable: "MONGO_URL", environment: "production")`; `description` contains `MONGO_URL` |
  | `.production` | `MONGO_URL=mongodb://db:27017/prose` | that URL, `.variable("MONGO_URL")` |
  | `.custom(name: "staging")` | `[:]` | throws `.missingURL(…, environment: "staging")` |
  | `.development` | `[:]` | `mongodb://localhost:27017/hello_development`, `.developmentDefault` |
  | `.development` | `MONGO_URL=…` | that URL, `.variable("MONGO_URL")` |
  | `.testing` | `[:]` | `mongodb://localhost:27017/hello_test`, `.testingDefault` |
  | `.testing` | `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test` | that URL, `.variable("CUMULUS_TEST_MONGO_URL")` |
  | `.testing` | `MONGO_URL=…` only | the `<app>_test` default — `MONGO_URL` is not consulted in tests (a developer's `.env` must not point tests at the development data) |

- `databaseNameTable`: `hello`→`hello`, `My-App`→`my_app`, `prose_swift`→
  `prose_swift`.
- `redactsCredentials`, parameterised: `mongodb://user:s3cret@db:27017/prose`
  → `mongodb://db:27017/prose`; `mongodb+srv://u:p@cluster0.x.mongodb.net/
  prose?retryWrites=true` → `mongodb+srv://cluster0.x.mongodb.net/prose`;
  `mongodb://a:27017,b:27018/x` → `mongodb://a:27017,b:27018/x`. Each
  asserts the secret substring is absent.
- `invalidURLNamesTheProblemNotTheSecret`: `postgres://u:s3cret@h/x` throws
  `.invalidURL`, description lacks `s3cret`; `mongodb://localhost:27017`
  (no database) throws `.invalidURL` whose reason mentions the database
  name.

**`@Suite("Database lifecycle")` — `Tests/CumulusDataTests/DatabaseTests.swift`**
- `refusedHostFailsFast` (no Mongo needed): `connect(to:
  "mongodb://u:s3cret@localhost:1/x")` throws `.unreachable`; description
  contains `localhost:1/x`, not `s3cret`; elapsed `< 5 s` (observed 0.01 s —
  the bound is generous on purpose, a timing assertion must not flake).
- `connectingTwiceIsATypedError` (Mongo-gated): `withApp { try await
  app.cumulus.database.connect(to: TestDatabase.url); await #expect(throws:
  DatabaseError.self) { try await app.cumulus.database.connect(to:
  TestDatabase.url) } }` and the thrown case is `.alreadyConnected`.
- `requestSeesTheConnectedDatabase` (Mongo-gated): after `connect(to:)`,
  `Request(application: app, on: app.eventLoopGroup.next()).db.mongo.name ==
  "cumulus_test"` and `app.cumulus.database.current?.mongo === req.db.mongo`.
- `roundTripsADocumentThroughReqDB` (Mongo-gated): insert a small
  `Codable` probe through `req.db.mongo["database_probe"]`
  (`deleteAll(where: [:])` first, never `drop()`), `findOne` it back.
- `shutdownClosesTheCluster` (Mongo-gated): capture the `Database` returned
  by `connect(to:)`, let `withApp` shut the app down, then `if case .closed =
  (db.mongo.pool as? MongoCluster)?.connectionState` — `MongoCluster` is a
  `final class` re-exported by `MongoKitten`, `connectionState` is
  synchronous.
- `req.db` before `connect()` is a `preconditionFailure`; Swift Testing has
  no death tests, so it is documented, not pinned.

**`@Suite("Fixture app")` — existing, plus** `connectsWhenTheTestServerIsReachable` (Mongo-gated): `app.cumulus.database.current?.mongo.name == "cumulus_test"`. The two existing cases prove the boot-without-a-database branch wherever Mongo is absent (the Linux container in step 9), unchanged.

**`@Suite("Fixture model")`** — unchanged behaviour; only the import moves.

**`@Suite("cumulus new")`** — `generatesTheTree` (tree list + `.env.example`),
`substitutesEveryPlaceholder` (+ `__DATABASE_NAME__`, + `.env.example`
contains `hello_development`, + `.gitignore` contains `!.env.example`),
`databaseNameTable` (same three rows as the CumulusData table),
`generatedAppBuildsAndServesThePage` (build always; nested `swift test` only
when reachable — run it with Mongo up before the PR, as CLAUDE.md requires
when the generator changes).

**Existing tests that change and why it is not a regression:**
`FixtureModelTests` gains an `import` (helper moved, same URL, same skip);
`NewCommandTests.generatedTree` gains one entry (a new template file — the
two-way tree test is designed to require this); the generator build test's
nested `swift test` becomes conditional (it could not pass without Mongo once
the generated app connects at boot; the build half, which is what catches
generator breakage, still always runs). No golden changes.

## Non-Goals

- **No `app.cumulus.models`, no index creation, no `cumulus db prepare`** —
  #106.
- **No query builder, no `Model` terminals taking `on: Database`** — #104.
  `req.db.mongo[...]` is how this issue's tests touch data; that is the
  documented escape hatch, not a new idiom.
- **No `/up` health endpoint, no Dockerfile/compose change, no
  `MONGO_URL` in the Dockerfile** — #119.
- **No connect-timeout wrapper, no retry, no `connectTimeout`/pool-size
  knobs** — probed: NIO bounds the worst case at 10 s with one attempt;
  pooling knobs are the issue's "out of scope".
- **No `app.db`** (Fluent's spelling). The issue and ADR keep the database
  request-scoped so a template or job cannot reach it by accident; the
  app-level read is `app.cumulus.database.current`, a namespaced optional,
  not a top-level property.
- **No `Database` query API, no `Database.name`/`collection(_:)` helpers** —
  the wrapper stays one property plus a description (ADR 0001: no driver
  abstraction layer).
- **No `@Inject`** — rejected in ADR 0013 §10.
- **No YAML, no `config/database.swift`, no `Config` type** — PRD §8 Q2;
  the contract is one environment variable.
- **No `MONGO_URL` fallback in `.testing`** — see the table; tests never
  silently use development data.
- **No multi-database, transactions, read preferences** — PRD §8 Q4.
- **No route or template added to the fixture for `req.db`** — the fixture
  grows only when nowhere else can prove a subsystem; `Request(application:
  on:)` proves `req.db` without a page. #104/#106 add the first real
  fixture query.
- **No caching of `TestDatabase.isReachable()`** across tests, no
  `Testing`-importing trait helper in `CumulusTesting` — keep the helper
  `Testing`-free so it stays a plain library.
- **No macOS CI Mongo install for generated apps** — build-only on macOS is
  the honest answer until someone needs otherwise.
- **Do not put `TestDatabase` inside `CumulusFixtures`** — the fixture is a
  dummy *app* (growth rule in its README), not test support.

## Risks

- **Generated-app DX change.** `cumulus new hello && swift test` now fails
  without a MongoDB (typed message: `could not connect to MongoDB at
  mongodb://localhost:27017/hello_test: …`). This is the platform's shape
  (Cumulus is "app + MongoDB, nothing else"), and the README/`bin/setup`
  say so, but reviewers should see it named. If the maintainer would rather
  the hello app boot without a database, that is a design change to the
  issue's `configure` shape, not something to hack into `connect()`.
- **`setWithAsyncShutdown` through `app.storage`.** `Application.storage` is
  a computed get/set property and the method is `mutating async`; if the
  compiler refuses the in-place call, copy–mutate–assign (`var storage =
  application.storage; await storage.setWithAsyncShutdown(…);
  application.storage = storage`) — `configure` is sequential, so no
  concurrent storage write can be lost.
- **Mutable `Storage` in `Sendable` closures.** The shutdown closure is
  `@Sendable (Database) async throws -> ()`; `Database` is `Sendable`, so
  capturing nothing else keeps strict concurrency happy.
- **MongoKitten's own log lines.** `MongoDatabase.connect` logs `critical`
  when the database name is missing; the pre-check keeps that line out of
  app logs. Every connect logs through `app.logger`, so MongoKitten's
  `warning` on a failed handshake appears in `cumulus dev` output beside our
  `.info` line — acceptable, and it is why the `.info` line precedes the
  attempt.
- **`ConnectionSettings` parse quirks.** `mongodb://localhost:27017/
  ?directConnection=true` (the repo's compose comment spelling) parses with
  `targetDatabase == nil` → `.invalidURL` naming the missing database — the
  compose comment is for the framework's own Mongo and needs no change, but
  a developer copying it into `MONGO_URL` gets a clear message.
- **`CumulusTesting` pulls `CumulusData` (MongoKitten) into
  `CumulusCLITests`'s link.** Build-time cost only; everything is already
  built for the package. The CLI *executable* stays Foundation-only.
- **Worktree/`.env` interplay.** Vapor loads `.env` and `.env.<environment>`
  from the working directory at `Application.make` (vapor 4.122.1,
  `Application.swift:176`), so a developer's `.env` with `MONGO_URL` is
  honoured in development and ignored in `.testing` by the resolution
  rule — document this in `.env.example`'s comment.
- **Linux.** NIO's connect timeout and the refused-port behaviour are the
  same on Linux; the container run in step 9 confirms the skip path and
  the refused-host case there. No Glibc-specific code is added (no
  `setenv`, no signals).

## Complexity Assessment

**medium — agree with the label.** The pieces are individually small (a
namespace struct, a resolver table, a wrapper struct, a storage key with an
async shutdown hook, a request accessor, a dotfile and three template edits),
and MongoKitten's eager connect already fails fast without a wrapper (probed),
so no concurrency machinery is needed. What keeps it above low is breadth:
seven targets change, a new `CumulusTesting` target and a moved helper touch
`Package.swift` and three test targets, the generated app's test story
changes (README, `bin/setup`, `ci.yml`), and the verification needs three
environments (Mongo up, Mongo refused, the Linux container).

## Amendment 1 — review of PR #137

The review ([comment](https://github.com/nwwatson/cumulus/pull/137#issuecomment-5834167645)) found no Blocking items. Three Should Fix items are addressed here:

1. **Race comment in `Sources/CumulusData/DatabaseConfiguration.swift` (~lines 73-78).**
   - Reword the comment on the second `alreadyConnected` check after the await. It must not claim a second pool can "never" be left open.
   - The check is best-effort only. Two `connect` calls that both finish `Database.connect` before either stores its result can still orphan a pool.
   - Boot's `configure` is sequential, so this cannot happen today.
   - Keep the check. Only the comment's claim changes; there is no behavioural change.
2. **Unfiled follow-ups (PR body only, no code).**
   - The MongoKitten empty-host parser crash and the duplicated `databaseName` rule are deliberately dropped, not filed.
   - The PR body says so; no ledger box is added.
3. **`TestDatabase.isReachable()` logs at `.info` on every `.enabled` trait evaluation.**
   - `Sources/CumulusTesting/TestDatabase.swift` passes its own `Logger` with `logLevel = .warning` into `Database.connect`, so the reachability probe is silent in test output.
   - `Database.connect`'s own `.info` line for app boot is unchanged.

Nits from the review are out of scope for this amendment.

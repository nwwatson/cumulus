# Issue #567: Gap: CumulusTesting cannot clear RateLimit windows or set its clock from app tests

Planned 2026-12-17 on branch `issue-567-rate-limit-test-seams` (cut from
`origin/master` at 1e478ea, plus 533f71f which records ADR 0090). The design
is ADR 0090 (`docs/adr/0090-rate-limit-test-clock-and-reset.md`, accepted).
Follow it exactly; this plan only adds what the ADR leaves to the code.

## Understanding

An app's tests cannot test a `RateLimit` exactly, for two reasons:

1. The public `RateLimit(_:per:name:)` reads `Date()`. The initialiser taking
   `now:` is `package` (ADR 0070 decision 6), so a test cannot move the clock
   of the limiter the route table declares.
2. Vapor's in-memory tester gives a request no peer address, so every request
   counts in one bucket, `<name>:unknown:<window>`. Only the `package`
   function `RateLimit.removeWindows(named:on:)` clears it.

ADR 0090 answers both with a test-only namespace in CumulusTesting:

```swift
try await app.cumulus.rateLimits.reset()                 // every limiter's windows
try await app.cumulus.rateLimits.reset(named: "api")     // one limiter's windows
try await app.cumulus.rateLimits.at(instant) { … }       // every RateLimit reads `instant`
```

Behind it, CumulusData gains a `package` clock in application storage that
`RateLimit.before` reads, and a `package` `removeAllWindows(on:)`. The public
production surface does not change.

This is a framework gap (`kind:gap`), not a port: the issue names no Prose
file and none is needed. Its consumers are prose-swift's #463 and #464.

### Where the ADR and the issue disagree with the code (all minor)

- **Line numbers.** The issue and ADR 0090 cite
  `removeWindows(named:on:)` at `RateLimit.swift:136`. It is at `:131-135`;
  `:136` is the closing brace. The other citations (`:43`, `:49`, `:67`) are
  right.
- **"New CumulusTesting tests".** There is no `CumulusTestingTests` target.
  CumulusTesting's helpers are tested in the target of the subsystem they
  serve (`queue.reset()` in `Tests/CumulusQueueTests`). The new tests go in
  `Tests/CumulusDataTests`, which already links CumulusTesting and
  VaporTesting. No manifest change.
- **`extension Cumulus`.** The ADR's sketch writes `extension Cumulus`. The
  type is `Application.Cumulus` (`Sources/CumulusCore/Cumulus.swift:23`); a
  bare `Cumulus` at file scope is the top-level version enum (`:5`). Write
  `extension Application.Cumulus`, as `Sources/CumulusData/Models.swift:4`
  does.
- **The ADR sample's instant goes stale (probed).** The sample uses
  `Date(timeIntervalSince1970: 1_800_000_000)`, which is 2027-01-15 08:00
  UTC. Today that is in the future. After that date, a window written at it
  has an `expiresAt` in the past, and the TTL index removes it within a
  minute. Probed on MongoDB 8.3.17: a document with a past `expiresAt` in a
  collection with `expireAfterSeconds: 0` was gone after 54 s; one with a
  future `expiresAt` stayed. The shared test database has the index
  (`cumulus_test.cumulus_rate_limits` shows `expiresAt_1`), and an app that
  runs `db prepare` on its test database has it too. A count that vanishes
  mid-test lets request `limit + 1` through. So:
  - every instant in this repo's new tests is far in the future
    (`4_102_444_800`, 2100-01-01 00:00 UTC, a minute boundary);
  - `at(_:perform:)`'s `///` says to pick an instant whose window ends in
    the future, and why.
  The accepted ADR is not edited (docs/adr/README.md). The owner may want
  #463's plan to use a far-future instant instead of the ADR sample's.
- **`rethrows` and `try` (probed on Swift 6.4.4 and 6.2.4).** With the ADR's
  signature, a call whose body cannot throw must be written without `try`:
  `try await limits.at(t) { 1 }` is "no calls to throwing functions occur
  within 'try' expression", an error under warnings-as-errors. This is what
  `rethrows` means, so the signature stays; the tests must respect it.

## Milestone

M5 (PRD §5). The Prose need is #463 (REST API v1): its criterion "the 61st
request in a minute gets 429 — test with an injected clock", and every other
API suite not hitting the limit of 60 in the shared `unknown` bucket. #464
(MCP, limit 60, name `mcp`) needs the same.

## ADR Coverage

ADR 0090, accepted 2026-12-17, extends ADR 0070 decisions 6 and 12. It
covers all of the new API: `app.cumulus.rateLimits`, `RateLimits`,
`reset()`, `reset(named:)`, `at(_:perform:)`. The trap behaviour follows
ADR 0049 (`queue.reset()`). The `package` additions in CumulusData are not
app-facing. No new ADR is needed. The four notes under Understanding do not
change the design.

## Files to Touch

- `Sources/CumulusData/RateLimit.swift` — `now` becomes optional; the public
  initialiser stores `nil`; `before` resolves the clock in ADR 0090's order;
  new `package static func removeAllWindows(on:)`; new
  `extension Application.Cumulus { package var rateLimitClock }` and its
  private storage key. Doc comments updated.
- `Sources/CumulusTesting/RateLimits+Testing.swift` — new.
  `extension Application.Cumulus { public var rateLimits: RateLimits }` and
  `public struct RateLimits: Sendable`.
- `Tests/CumulusDataTests/RateLimitsTestingTests.swift` — new. The clock,
  the two resets and the traps.
- `Tests/CumulusFixturesTests/ApiNotesRequestTests.swift` —
  `rateLimitCountsBeforeAuth` becomes exact at a fixed instant;
  `withAPI` clears windows through the public call.
- `Tests/CumulusDataTests/PublicTypeNameTests.swift` — the CumulusTesting
  surface pin goes from eight to nine types (adds `RateLimits`).
- `.claude/skills/cumulus-conventions/SKILL.md` — one sentence on the
  **Rate limit** bullet (line 745) for testing; this file is the app
  developer's documentation.
- `docs/issues/m5/README.md` — a box for #567, ticked in the build commit.

Not touched: `Sources/CumulusData/RateLimitWindow.swift`,
`Tests/CumulusDataTests/RateLimitIntegrationTests.swift` (ADR 0090: "stay as
they are"), `Sources/CumulusFixtures/Routes.swift`, `Package.swift`,
`docs/adr/*`.

## Order of Operations

### 0. Start state

`git fetch origin` and rebase on `origin/master` if it has moved. Confirm
`docs/adr/0090-rate-limit-test-clock-and-reset.md` is present. Confirm a
MongoDB answers at `CUMULUS_TEST_MONGO_URL`. The session that wrote this plan
was told to use a private server on `localhost:27050`; nothing was listening
there when the plan was written (connection refused). The shared
`cumulus-test-mongo` on `localhost:27017` was up. Without a server the new
Mongo suites skip and prove nothing, so check first.

### 1. `Sources/CumulusData/RateLimit.swift`

a. **Stored property** (`:38`): `let now: (@Sendable () -> Date)?`.

b. **Initialisers** (`:43-59`). The package initialiser's signature must not
change, because `RateLimitIntegrationTests.swift:87,112,132,150` call it
with a non-optional closure. Move the three preconditions and the
assignments into one private designated initialiser that takes the optional
clock, and make both existing initialisers delegate to it:

```swift
public init(_ limit: Int, per period: Duration, name: String) {
    self.init(limit: limit, period: period, name: name, clock: nil)
}

package init(_ limit: Int, per period: Duration, name: String, now: @escaping @Sendable () -> Date) {
    self.init(limit: limit, period: period, name: name, clock: now)
}

private init(limit: Int, period: Duration, name: String, clock: (@Sendable () -> Date)?) { … }
```

The three precondition messages stay byte-for-byte. The private
initialiser's labels (`limit:period:name:clock:`) differ from both others, so
overload choice is never ambiguous. The public one's `///` is unchanged. The
package one's `///` says its `now` wins over the application's clock.

c. **`before`** (`:64`). Replace `now().timeIntervalSince1970` with the
ADR's order:

```swift
let instant = (now?() ?? req.application.cumulus.rateLimitClock?() ?? Date()).timeIntervalSince1970
```

`req.application` is Vapor's `Request.application`; `.cumulus` is
CumulusCore's namespace, already imported at `:1`. Nothing else in `before`
changes. In production no one sets the clock, so this is one extra storage
read per limited request.

d. **The app clock.** At the end of the file, following
`Sources/CumulusData/Models.swift:4,36-38,52-58` (CumulusData already
extends `Application.Cumulus` with `package` members there, in
`Seeds.swift:9` and in `DatabaseConfiguration.swift:5`) and the queue's
clock at `Sources/CumulusQueue/JobQueue.swift:207-210,386-388`:

```swift
extension Application.Cumulus {
    /// The clock every `RateLimit` in this application reads when it was
    /// built without its own; `nil`, the default, means the wall clock.
    /// Package-scoped: only CumulusTesting's `rateLimits.at(_:perform:)`
    /// sets it (ADR 0090 decision 2). No app can.
    package var rateLimitClock: (@Sendable () -> Date)? {
        get { application.storage[RateLimitClockKey.self] }
        nonmutating set { application.storage[RateLimitClockKey.self] = newValue }
    }
}

private struct RateLimitClockKey: StorageKey {
    typealias Value = @Sendable () -> Date
}
```

Assigning `nil` removes the key, as the queue's does.

e. **`removeAllWindows(on:)`**, directly under `removeWindows(named:on:)`
(`:131-135`):

```swift
/// Removes every window of every limiter. Only `rateLimits.reset()` in
/// CumulusTesting calls it (ADR 0090 decision 3). Indexes stay.
package static func removeAllWindows(on db: Database) async throws {
    try await db.mongo[RateLimitWindow.collection].deleteAll(where: [:] as Document)
}
```

`deleteAll(where: [:])` is the spelling `JobStore.removeAll` uses
(`Sources/CumulusQueue/JobStore.swift:30-32`). It succeeds on a collection
that does not exist. Match `removeWindows`' handling of the result (it
discards it implicitly today; if the compiler warns, add `_ =` as
`JobStore` does).

f. Update `removeWindows`' `///` to say `rateLimits.reset(named:)` calls it.
Add one line to the type's `///` list: in tests, `app.cumulus.rateLimits`
(CumulusTesting) clears windows and sets the clock (ADR 0090).

Verify: `swift build` is clean; `swift test --filter RateLimitIntegrationTests`
passes unchanged.

### 2. `Sources/CumulusTesting/RateLimits+Testing.swift` (new)

Imports: `CumulusCore`, `CumulusData`, `Foundation`, `Vapor`. No `Testing`,
no `VaporTesting`, no MongoKitten (CumulusTesting stays a plain library).

```swift
extension Application.Cumulus {
    /// The app's rate limiters, for tests (ADR 0090).
    public var rateLimits: RateLimits { RateLimits(application: application) }
}

public struct RateLimits: Sendable {
    let application: Application

    public func reset() async throws
    public func reset(named name: String) async throws
    public func at<T: Sendable>(_ instant: Date, perform body: () async throws -> T) async rethrows -> T
}
```

- **Sendable.** `Application` is `Sendable`; `Application.Cumulus` is
  declared `Sendable` holding one (`Cumulus.swift:23-26`). `RateLimits` has
  the same single stored property, so the conformance is checked. No
  `@unchecked`.
- **`reset()` and `reset(named:)`.** Both run the same two guards, in
  `queue.reset()`'s order and wording
  (`Sources/CumulusTesting/JobQueue+Reset.swift:37-45`). Put them in one
  private helper that returns the `Database`:

  ```swift
  guard application.environment == .testing else {
      preconditionFailure(
          "rateLimits.reset deletes rate-limit windows and runs only in the .testing environment, "
              + "not \(application.environment.name)")
  }
  guard let db = application.cumulus.database.current else {
      preconditionFailure(
          "rateLimits.reset used before app.cumulus.database.connect() — call it in configure(_:)")
  }
  ```

  Then `try await RateLimit.removeAllWindows(on: db)` or
  `try await RateLimit.removeWindows(named: name, on: db)`. Both messages say
  `rateLimits.reset`, for either call; the tests pin the shared tails
  (`runs only in the .testing environment, not development` and
  `used before app.cumulus.database.connect()`).
- **`at(_:perform:)`.** The body, exactly as
  `JobQueue+PerformEnqueued.swift:48-50` treats the queue clock:

  ```swift
  let previous = application.cumulus.rateLimitClock
  application.cumulus.rateLimitClock = { instant }
  defer { application.cumulus.rateLimitClock = previous }
  return try await body()
  ```

  `defer` runs on return and on throw, so the previous clock comes back
  either way, and a nested call restores the outer instant. This shape was
  compiled and run under `-swift-version 6 -warnings-as-errors` on Swift
  6.4.4 (macOS) and 6.2.4 (`swift:6.2-noble`): it nests, restores after a
  throw, and lets the body capture and mutate a local `var`. `at` has no
  environment or database guard; ADR 0090 gives the traps to the resets
  only.
- **`///` documentation.**
  - On `rateLimits` and the type: what it is for, the ADR's two usage
    examples (suite setup `reset(named: "api")`; the exact-limit test), and
    why it exists (the in-memory tester's shared `unknown` bucket).
  - On the resets: what they delete; indexes stay; `.testing` only and after
    `connect()`, else a trap; they affect every test sharing the database,
    so suites that run in parallel on one database must not call them (a
    `reset()` there removes another suite's counts). Rails analogue:
    `Rails.cache.clear` in a test's setup, because `rate_limit` counts in
    `Rails.cache`. The difference: the call is explicit and deletes real
    documents.
  - On `at`: every `RateLimit` in this application reads `instant` for the
    length of `body`; the previous clock is restored afterwards, also when
    `body` throws; calls nest and the innermost instant wins; a limiter
    built with its own `now` (package-only) ignores it. Rails analogue:
    `travel_to` (ActiveSupport `TimeHelpers`). The differences: it moves
    only the limiter's clock, not `Date()`, model timestamps or the queue
    (those have their own seams); and it sets application state, so call it
    from one task at a time, as `performEnqueued(at:)` says of the queue
    clock. Two limits to state:
    1. Pick an instant whose window ends in the future. The TTL index
       removes a window once its end has passed, within about a minute, and
       the count goes with it.
    2. A body that cannot throw is called without `try`.

Verify: `swift build` is clean.

### 3. `Tests/CumulusDataTests/RateLimitsTestingTests.swift` (new)

See Test Strategy for the cases. Verify:
`swift test --filter RateLimitsTesting`.

### 4. `Tests/CumulusFixturesTests/ApiNotesRequestTests.swift`

- `withAPI` (`:39` and `:58`): replace
  `try await RateLimit.removeWindows(named: "fixture_api", on: db)` with
  `try await app.cumulus.rateLimits.reset(named: "fixture_api")`. This is the
  ADR's "every other API suite calls this in its setup", used as an app
  would use it. Update the suite's doc comment (`:15-20`) to name the call.
- `rateLimitCountsBeforeAuth` (`:175-198`): rewrite at a fixed instant. See
  Test Strategy.

Verify: `swift test --filter ApiNotesRequestTests`.

### 5. `Tests/CumulusDataTests/PublicTypeNameTests.swift`

`scannerFindsCumulusTestingsSurface` (`:240-249`): the title says "nine
public types" and the sorted list gains `"RateLimits"` between `"Outbox"`
and `"RenderedForm"`. The two probes after it
(`noTestingTypeNameResolvesInFoundationOrVapor`,
`everyTestingTypeNameIsSpellable`) read the scanned list, so they check the
new name with no edit. No checkout under `.build/checkouts` declares
`RateLimits` (grep, 2026-12-17). If either probe fails on the name, stop and
report; do not rename on your own, because the name is the ADR's.

Verify: `swift test --filter PublicTypeNameTests`.

### 6. `.claude/skills/cumulus-conventions/SKILL.md`

Append to the **Rate limit** bullet (it starts at line 745): in tests,
`try await app.cumulus.rateLimits.reset(named: "api")` in a suite's setup
(the in-memory tester has no client address, so all requests share one
bucket), `reset()` for every limiter, and
`try await app.cumulus.rateLimits.at(instant) { … }` to fix the limiter's
clock; `.testing` only; pick an instant whose window ends in the future
(ADR 0090). Keep it to the bullet's existing density.

### 7. Ledger: `docs/issues/m5/README.md`

Under **Wave 3**, directly above the line `- [ ] #463 (36-port-rest-api-v1)`
(line 496), add, already ticked, in the same commit as the build:

```
- [x] #567 — Gap: CumulusTesting clears `RateLimit` windows and sets its clock (`app.cumulus.rateLimits`; found planning #463; blocks #463 and #464) — ADR 0090
```

### 8. Gate

- `swift format --in-place` on the changed Swift files (line length 110),
  then `bin/check` with MongoDB up. State the result in the PR body.
- The CLI generator does not change, so the
  `CUMULUS_GENERATOR_BUILD=1` run is not needed.
- Linux: nothing here is path- or Glibc-sensitive, and the `at` shape was
  run on 6.2.4. If the owner wants the proof, build the test tree in a
  named `swift:6.2-noble` container on its native filesystem with a
  `timeout`, from `git archive "$(git write-tree)"`.
- Commit: imperative subject; the body says it serves M5 (#463, #464).
  Stage explicit paths.

## Test Strategy

Swift Testing throughout. Mongo cases use a real server and skip when it is
absent with the repo's trait:
`.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }`.
No mocked driver.

**Rules for every new test in this issue:**

- No `async let`. The 6.2 Linux toolchain crashes compiling an early return
  followed by several `async let`s. Send requests one after another with
  `for` loops.
- Instants are `Date(timeIntervalSince1970: 4_102_444_800)` plus an offset
  (2100-01-01 00:00 UTC; divisible by 60). Never an instant in the past.
- `try await app.cumulus.rateLimits.at(…) { … }` only when the body throws;
  otherwise `await` alone.
- Routes in the new file use `Get("…", Controller.show)` with a private
  controller, the shape `RateLimitIntegrationTests.swift:26-28,56-64`
  already compiles on Linux. Do not use `Resources` with a file-private
  type: Swift 6.2.4 has hung on that.

### A. `Tests/CumulusDataTests/RateLimitsTestingTests.swift`

`@testable import CumulusData`, plus `CumulusCore`, `CumulusTesting`,
`Foundation`, `MongoKitten`, `Testing`, `Vapor`, `VaporTesting`.

**Isolation.** `reset()` deletes every limiter's windows, and
`RateLimitIntegrationTests` and `ApiNotesRequestTests` count in the shared
`cumulus_test.cumulus_rate_limits` in the same test process. So every Mongo
case here runs in its own scratch database, never in `cumulus_test`: derive
`cumulus_test_ratelimits_<12 hex>` from `TestDatabase.url` as
`Tests/CumulusQueueTests/QueueTestSupport.swift:36-43` does (copy the eight
lines as a private helper; test targets cannot share code), connect with
`app.cumulus.database.connect(to:)`, and `db.mongo.drop()` on both the
success and the failure path (`QueueTestSupport.swift:58-64`).

**Fixture in the file.** A private `RouteDefinition` enum with two groups,
each a *public-initialiser* `RateLimit` of 2 per 60 s before one `Get`:
names from two `static let`s, the second being the first plus `_extra`
(for example `"test_<uuid>"` and `"test_<uuid>_extra"`), so the test also
shows that `reset(named:)` does not treat a name as a prefix. Qualify
`CumulusCore.Group`; `Vapor.Routes` makes a bare `Routes` ambiguous in test
files.

Suite `"app.cumulus.rateLimits (ADR 0090)"`, Mongo-gated:

1. `atMovesAPubliclyDeclaredLimit` — inside `at(t + 5)`: two `GET`s are 200,
   the third is 429 with `Retry-After == "55"`. Inside `at(t + 60)`: 200.
   The stored window `"<name>:unknown:<Int((t+5)/60)>"` has `count == 3` and
   `expiresAt == t + 60`. This is acceptance criterion 2: the declaration is
   the public one and is not changed.
2. `atRestoresThePreviousClock` — before: `app.cumulus.rateLimitClock == nil`.
   Inside: `rateLimitClock?() == instant`. After: `nil`. The body's return
   value comes back from `at`.
3. `atRestoresAfterAThrow` — a body that throws a private error; the error
   reaches the caller (`#expect(throws:)`), and the clock is `nil` after.
   Then repeat inside an outer `at(a)`: after the inner call throws, the
   clock reads `a`.
4. `atNestsInnermostWins` — `at(a) { at(b) { reads b }; reads a }`, then
   `nil`.
5. `aLimitersOwnClockWins` — a `RateLimit` built with the package
   `now: { a }`, called as `limit.before(Request(application: app, on:
   app.eventLoopGroup.next()))` inside `at(b)` where `b` is another minute:
   the window stored is `a`'s index, and none exists for `b`'s. This pins
   ADR 0090 decision 2's order, step 1 over step 2. (Step 3, the wall clock,
   stays covered by the existing public-initialiser cases,
   `rateLimitTTLIndexPrepared` and `spoofedForwardedForIgnored`.)
6. `resetNamedClearsOnlyItsOwn` — inside `at`, one request to each group
   (two documents). `reset(named: first)`: the first name's document is
   gone, the `_extra` one remains. Then two more requests to the first group
   are 200 (its count restarted).
7. `resetClearsEveryWindow` — first
   `IndexPreparer.prepare(models: app.cumulus.frameworkModels, on: db, options: .init())`
   (as `RateLimitIntegrationTests.swift:175-177`), requests to both groups,
   then `reset()`: the collection holds no document, and
   `IndexPreparer.liveIndexes(of: RateLimitWindow.collection, on: db)` still
   holds `expiresAt_1` ("only documents; the TTL index stays").
8. `resetOnAnEmptyDatabaseDoesNothing` — `reset()` and `reset(named:)` on a
   fresh scratch database (no collection yet) do not throw.

Cases 2-4 do not need MongoDB, but keeping them in the gated suite is
simpler; if they are placed in the ungated suite below they also run
without a server. Either is fine.

Suite `"app.cumulus.rateLimits traps (ADR 0090)"`, **not** Mongo-gated. A
subprocess harness exists: Swift Testing exit tests, used for
`queue.reset()` at `Tests/CumulusQueueTests/QueueRegistryTests.swift:168-180`.
Copy that shape, including the `#if DEBUG` gate around the stderr check
(the message is printed only in debug builds):

9. `resetOutsideTestingTraps` — `Application.make(.development)`, then
   `reset()`; stderr contains
   `runs only in the .testing environment, not development`.
10. `resetNamedOutsideTestingTraps` — the same through `reset(named: "api")`.
11. `resetBeforeConnectTraps` — `Application.make(.testing)`, no `connect`,
    then `reset()`; stderr contains
    `rateLimits.reset used before app.cumulus.database.connect()`.
    (`queue.reset()` has no test for this arm; this one is new.)

Three exit tests only: each starts a child process and holds a
cooperative-pool thread while it runs.

### B. `ApiNotesRequestTests.rateLimitCountsBeforeAuth` (rewritten)

The fixture's `fixture_api` limit of 3
(`Sources/CumulusFixtures/Routes.swift:39-44`), end to end, with
`TestBrowser().jsonHeaders` as today:

- inside `at(t + 5)`: four tokenless `POST api/api_notes`; the statuses are
  exactly `[.unauthorized, .unauthorized, .unauthorized, .tooManyRequests]`;
  the last body is `JSONErrorBody(error: "Too Many Requests")`; its
  `Retry-After` is exactly `"55"`;
- inside `at(t + 60)`: one more tokenless `POST` is `.unauthorized` — the
  limiter let it through to the token check, so the next window starts from
  zero.

The wall-clock guard (`:178`, `:192`) and the `(1...60).contains` range
check go away. This changes an existing test. It is not a regression: every
old assertion is kept or made stricter, and the test stops passing vacuously
when a minute boundary falls between requests. The suite is `.serialized`
and is the only writer of `fixture_api` windows, so `reset(named:)` on the
shared database is safe; `withAPI`'s trailing reset removes the year-2100
windows. This suite runs on `cumulus_test`, which has the TTL index, which
is why the instant must be in the future.

### C. Pins and existing suites

- `PublicTypeNameTests.scannerFindsCumulusTestingsSurface` changes from
  eight to nine names. That is the pin doing its job for a deliberate
  addition (ADR 0090 decision 1), not a regression.
- `RateLimitIntegrationTests` must pass with no edit. That is the proof
  that the package initialiser's callers are unaffected.
- `DriverBoundaryTests` must stay green: the new CumulusTesting file
  imports no driver module.
- No golden files change (no template-compiler behaviour). No generator
  test changes.

### Acceptance criteria to tests

1. Clear windows by name or all, through public CumulusTesting API: A6, A7,
   A8, and B's `withAPI`.
2. Control the clock without changing the production declaration: A1 and B.
3. The `package` clock stays out of the production surface: by access level.
   `rateLimitClock`, `init(…now:)`, `removeWindows` and `removeAllWindows`
   are all `package`; state the grep in the PR body
   (`grep -n "public" Sources/CumulusData/RateLimit.swift` shows only the
   type, the three-argument initialiser and `before`). The issue asks no
   test for this criterion; see Non-Goals.

## Non-Goals

- Do not make `init(…now:)`, `rateLimitClock`, `removeWindows`,
  `removeAllWindows` or `RateLimitWindow` public (ADR 0090 rejected 1).
- Do not give `TestBrowser` requests a fake client IP (rejected 2).
- No process-wide clock service; do not route the queue clock or
  `Database.withClock` through the new storage key (rejected 3).
- Do not clear `cumulus_rate_limits` automatically in any `withApp` helper
  (rejected 4).
- Do not add an environment or database guard to `at(_:perform:)`.
- Do not add a `CumulusTestingTests` target or change `Package.swift`.
- Do not edit `RateLimitIntegrationTests.swift`, even to adopt the new
  helper.
- Do not edit ADR 0090 or ADR 0070 (the stale `:136` and the sample instant
  included). Record them in the PR body.
- Do not add a compile-fail fixture for criterion 3. It is a possible
  follow-up if the owner wants the access level pinned.
- Do not change the generated app template (`Sources/cumulus/AppTemplate`,
  `AuthTemplate`): no generated app declares a `RateLimit`.
- Do not touch prose-swift. Tightening `InboxRateLimitTests` and writing
  #463's test belong to those issues.
- Do not add a test for `queue.reset()`'s not-connected trap; it is outside
  this issue.

## Risks

- **A `reset()` on the shared database breaks other suites.** It deletes
  `RateLimitIntegrationTests`' and `ApiNotesRequestTests`' counts while they
  run in parallel. Mitigation: suite A uses a scratch database per case.
  Only `reset(named: "fixture_api")` ever runs on `cumulus_test`.
- **TTL removal of past windows** (probed, above). Mitigation: far-future
  instants and the doc note.
- **Application storage writes are read-modify-write.**
  `application.storage[Key.self] = value` is not atomic against a concurrent
  write to another key. `at` writes twice per call. The queue clock has the
  same shape and the same documented rule ("from one task at a time"). The
  new tests await every request inside the body, so nothing writes
  concurrently.
- **Scratch databases left behind** if a test process is killed mid-case.
  They are named `cumulus_test_ratelimits_*` and safe to drop by hand; say
  so in the file's header comment.
- **Exit tests** each spawn the test binary; three are cheap, but do not add
  more.
- **The public-type-name probes** compile against `.build`; they are the
  check that `RateLimits` clashes with nothing in Foundation or Vapor. A
  failure there is a design question for the owner, not an implementer's
  rename.
- **No MongoDB at the session's stated port.** `localhost:27050` refused
  connections when this plan was written. A gate run with no server skips
  every Mongo case in A and B and looks green.

## Complexity Assessment

low — about twenty changed lines in one CumulusData file, one new
CumulusTesting file of three short methods copied from the queue's pattern
(probed on both toolchains), and tests; the only care needed is test
isolation (scratch database, future instants). The issue's label says
`complexity:medium`; the ADR has since removed the design work that label
covered.

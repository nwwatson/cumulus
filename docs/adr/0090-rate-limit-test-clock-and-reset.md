# 0090 — `app.cumulus.rateLimits`: a test can clear rate-limit windows and set the limiter's clock

**Status:** accepted · 2026-12-17 · extends 0070 decisions 6 and 12

Issue #567, found while planning #463 (REST API v1). Its consumers are
#463 and #464 (MCP); both are M5.

## The need

#463's acceptance criterion 4 says the 61st request in a minute from one IP
gets a 429, with or without a token, tested with an injected clock. #464 has
its own limit of 60 and the same test. Two things stop an app's tests from
writing it.

1. **No clock.** The route table declares
   `RateLimit(60, per: .seconds(60), name: "api")` with the public
   initialiser, which reads `Date()`
   (`Sources/CumulusData/RateLimit.swift:43`). The initialiser that takes
   `now:` is `package` (`:49`), as ADR 0070 decision 6 chose, for
   CumulusData's own tests.
2. **No reset.** Vapor's in-memory tester gives a request no peer address,
   so every request counts in one bucket, `<name>:unknown:<window>`
   (`RateLimit.swift:67`). The windows are stored in
   `cumulus_rate_limits`, and the only way to clear them is
   `package removeWindows(named:on:)` (`:136`). An API suite sends well over
   60 requests a minute, so from request 61 on, every test would get 429.
   The inbox's limit of 300 hid this: prose-swift gives each inbox suite a
   database of its own (`Tests/AppTests/Support/InboxTestSupport.swift:17-19`),
   and its rate-limit test cannot pin the exact 301st request
   (`InboxRateLimitTests.swift:34-38`).

The only ways round it from app code are a raw driver call on the
framework's collection, or a database per test. Both are workarounds, which
the port rules forbid.

## The app developer's code

A prose-swift test (#463):

```swift
import CumulusTesting

@Test("the 61st request in a minute is 429, with or without a token")
func sixtyAMinute() async throws {
    try await ApiTestDatabase.withApp { app, db in
        try await app.cumulus.rateLimits.reset()                 // every limiter's windows
        let noon = Date(timeIntervalSince1970: 1_800_000_000)    // on a minute boundary
        try await app.cumulus.rateLimits.at(noon.addingTimeInterval(5)) {
            for _ in 1...60 {
                #expect(try await get(app, "/api/v1/posts", token: nil).status == .unauthorized)
            }
            let over = try await get(app, "/api/v1/posts", token: writerToken)
            #expect(over.status == .tooManyRequests)
            #expect(over.headers.first(name: "Retry-After") == "55")
        }
        try await app.cumulus.rateLimits.at(noon.addingTimeInterval(60)) {   // the next window
            #expect(try await get(app, "/api/v1/posts", token: writerToken).status == .ok)
        }
    }
}
```

Every other API suite calls this in its setup, so earlier tests' requests
never reach the limit:

```swift
try await app.cumulus.rateLimits.reset(named: "api")
```

The route table does not change. It keeps the public
`RateLimit(60, per: .seconds(60), name: "api")`.

## Decisions

### 1. `app.cumulus.rateLimits` lives in CumulusTesting

```swift
extension Cumulus {
    /// The app's rate limiters, for tests (ADR 0090).
    public var rateLimits: RateLimits { get }
}

public struct RateLimits: Sendable {
    /// Deletes every window of every limiter.
    public func reset() async throws
    /// Deletes the windows counted under `name`; other limiters keep theirs.
    public func reset(named name: String) async throws
    /// Runs `body` with every `RateLimit` in this app reading `instant` as now.
    public func at<T: Sendable>(_ instant: Date, perform body: () async throws -> T) async rethrows -> T
}
```

- It is in CumulusTesting, so an app reaches it only from a test target.
  The production surface does not change.
- `reset()` and `reset(named:)` trap if the environment is not `.testing`,
  or if they run before `app.cumulus.database.connect()`. The messages
  match `queue.reset()`'s (`Sources/CumulusTesting/JobQueue+Reset.swift`,
  ADR 0049). They delete only documents; the TTL index stays.
- `at(_:perform:)` sets the app's limiter clock for the length of `body`
  and restores the previous value afterwards, even if `body` throws. That is
  exactly how `queue.performEnqueued(at:)` treats the queue clock
  (`JobQueue+PerformEnqueued.swift:43-50`). Calls may nest; the innermost
  instant wins.
- Like `queue.reset()`, both resets affect every test sharing the database,
  so suites that run in parallel on one database must not call them. That
  is the existing rule.

### 2. `RateLimit` reads an app-level `package` clock

CumulusData gains `package var rateLimitClock: (@Sendable () -> Date)?` in
the application's storage, beside the queue's `package var clock`
(`Sources/CumulusQueue/JobQueue.swift:207`). `RateLimit.before` reads its
clock in this order:

1. its own `now`, when built with the `package init(…now:)` (CumulusData's
   tests keep working unchanged);
2. the application's `rateLimitClock`;
3. `Date()`.

The `now` stored property becomes optional to express step 1. The public
initialiser and its behaviour in production are unchanged: no app ever sets
`rateLimitClock`, so every request reads `Date()` as before.

### 3. A reset of every window

CumulusData gains `package static func removeAllWindows(on:)` beside
`removeWindows(named:on:)`. `reset()` calls it; `reset(named:)` calls the
existing function.

## Rails analogue and the divergence

Rails tests use `travel_to` (ActiveSupport `TimeHelpers`) to move time.
Because `rate_limit` counts in `Rails.cache`, a test resets the limiter with
`Rails.cache.clear` in its setup.

- **The clock is scoped to the limiter.** `travel_to` stubs `Time.now` for
  the whole process, which Swift cannot do: `Date()` cannot be redefined at
  runtime. A process-wide clock would also have to pass through every model
  timestamp and the queue, and each of those already has its own seam
  (`Database.withClock`, the queue clock). This follows the queue's pattern
  instead.
- **The reset is explicit.** Nothing clears the counters automatically
  between tests, matching `queue.reset()` (ADR 0049).

## What the implementation touches

- **CumulusData:** `RateLimit.swift` gets the optional `now`, the app
  clock, and `removeAllWindows(on:)`; a storage key holds the clock.
- **CumulusTesting:** a new `RateLimits+Testing.swift` with the
  `app.cumulus.rateLimits` extension and the `RateLimits` struct.
- **Tests:**
  - CumulusData's `RateLimitIntegrationTests` stay as they are.
  - New CumulusTesting tests cover:
    - `at` sets the clock for its body and restores it, even after a throw;
    - `reset()` clears every window and `reset(named:)` clears only its own;
    - both resets trap outside `.testing` (subprocess, as `queue.reset()`'s
      test does, where one exists).
  - The fixture app's `fixture_api` limit of 3 gets an end-to-end test
    through `TestBrowser`: the 4th request is 429 at a fixed instant, and
    the next window allows it again.
- No migration, no new dependency.

## Rejected

1. **Make `init(…now:)` public.** The production route table would need a
   test-only argument, or tests would have to rebuild the routes per test.
2. **Give each `TestBrowser` request a fake, distinct client IP.** More
   magic than it's worth: it hides the shared bucket instead of letting a
   test control it, and it still cannot move the clock.
3. **A process-wide `Clock` service that every target reads.** A larger
   redesign than M5 needs (no speculative features).
4. **Empty `cumulus_rate_limits` automatically in `withApp`.** It is
   implicit, and it breaks suites that run in parallel on one database.

## Consequences

- #463 and #464 write exact rate-limit tests: the first 429 is request 61.
  Every API suite resets the `"api"` (or `"mcp"`) windows in its setup.
- prose-swift's `InboxRateLimitTests` could tighten its
  "301 or later" bound. That is optional and not part of #567.
- ADR 0070 decision 6's sentence "a `package` initializer takes `now:` for
  CumulusData's tests" stays true. This ADR adds an app-level clock beside
  it; it does not replace it.

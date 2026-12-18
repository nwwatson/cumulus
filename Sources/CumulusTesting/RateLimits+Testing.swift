import CumulusCore
import CumulusData
import Foundation
import Vapor

extension Application.Cumulus {
    /// The app's rate limiters, for tests (ADR 0090).
    ///
    /// ```swift
    /// try await app.cumulus.rateLimits.reset(named: "api")   // in a suite's setup
    /// try await app.cumulus.rateLimits.at(instant) {         // the exact-limit test
    ///     // every RateLimit reads `instant` as now
    /// }
    /// ```
    ///
    /// Vapor's in-memory tester gives a request no client address, so every
    /// request counts in one `<name>:unknown:<window>` bucket; a suite that
    /// sends many requests clears it first.
    public var rateLimits: RateLimits { RateLimits(application: application) }
}

/// Clears `RateLimit` windows and sets the clock they read, in an app's
/// tests (ADR 0090). Reach it through ``Application/Cumulus/rateLimits``.
///
/// Rails analogue: `Rails.cache.clear` in a test's setup (because
/// `rate_limit` counts in `Rails.cache`) and `travel_to`. The differences:
/// the reset is explicit and deletes real documents, and the clock moves
/// only the limiter's reads, not `Date()`.
public struct RateLimits: Sendable {
    let application: Application

    /// Deletes every window of every limiter.
    ///
    /// It deletes documents only; the TTL index stays. It affects every test
    /// that shares this database, so suites that run in parallel on one
    /// database must not call it. Calling it on an app whose environment is
    /// not `.testing`, or before `app.cumulus.database.connect()`, is a
    /// programmer error and traps (as `queue.reset()` does, ADR 0049).
    public func reset() async throws {
        let db = testingDatabase()
        try await RateLimit.removeAllWindows(on: db)
    }

    /// Deletes the windows counted under `name`; other limiters keep theirs.
    /// The same rules as ``reset()`` apply.
    public func reset(named name: String) async throws {
        let db = testingDatabase()
        try await RateLimit.removeWindows(named: name, on: db)
    }

    /// Runs `body` with every `RateLimit` in this app reading `instant` as
    /// now. The previous clock is restored afterwards, also when `body`
    /// throws. Calls nest; the innermost instant wins. A limiter built with
    /// its own `now` (package-only) ignores it.
    ///
    /// Pick an instant whose window ends in the future: the TTL index
    /// removes a window once its end has passed, within about a minute, and
    /// the count goes with it. A body that cannot throw is called without
    /// `try`.
    ///
    /// Rails analogue: `travel_to` (ActiveSupport `TimeHelpers`). The
    /// differences: it moves only the limiter's clock, not `Date()`, model
    /// timestamps or the queue (those have their own seams); and it sets
    /// application state, so call it from one task at a time, as
    /// `performEnqueued(at:)` says of the queue clock.
    public func at<T: Sendable>(
        _ instant: Date, perform body: () async throws -> T
    ) async rethrows -> T {
        let previous = application.cumulus.rateLimitClock
        application.cumulus.rateLimitClock = { instant }
        defer { application.cumulus.rateLimitClock = previous }
        return try await body()
    }

    private func testingDatabase() -> Database {
        guard application.environment == .testing else {
            preconditionFailure(
                "rateLimits.reset deletes rate-limit windows and runs only in the .testing environment, "
                    + "not \(application.environment.name)")
        }
        guard let db = application.cumulus.database.current else {
            preconditionFailure(
                "rateLimits.reset used before app.cumulus.database.connect() — call it in configure(_:)")
        }
        return db
    }
}

import CumulusCore
import MongoClient
import MongoKitten
import Vapor

/// At most `limit` requests from one client IP per fixed window of
/// `period`, counted under `name` in MongoDB (ADR 0070 decision 6).
///
/// Rails analogue: `rate_limit to:, within:, name:` (Rails 8). List it
/// before the auth filter, so unauthenticated requests count too:
///
/// ```swift
/// Group(before: RateLimit(60, per: .seconds(60), name: "api"), RequireAPIToken(),
///       formToken: .skip, errors: .json) {
///     apiPosts
/// }
/// ```
///
/// - Request `limit + 1` in a window throws a 429 with `Retry-After`, the
///   whole seconds left in the window; the next window starts from zero.
///   As with Rails' counter, a client can send up to `2 × limit` across a
///   window boundary.
/// - The count lives in `cumulus_rate_limits`, one document per name,
///   client and window, so two processes on one database (a deploy's old
///   and new container) share it. `db prepare` creates the collection's TTL
///   index, which removes a window after it ends; the window is part of
///   the key, so the monitor's timing never changes a count.
/// - The client is ``Request/clientIP`` (`app.cumulus.trustedProxies`
///   decides whether `X-Forwarded-For` is believed); a request with no
///   address counts as `unknown`, one shared bucket.
/// - One counter per `name`, not per controller as in Rails.
/// - If MongoDB fails, the filter throws and the request is a 500: it
///   fails closed.
/// - In tests, `app.cumulus.rateLimits` (CumulusTesting) clears windows and
///   sets the clock the limiter reads (ADR 0090).
public struct RateLimit: BeforeFilter, RouteBootHook {
    let limit: Int
    let seconds: Double
    let name: String
    let now: (@Sendable () -> Date)?

    /// Allows `limit` requests per client per `period` under `name`.
    /// `limit` and `period` must be positive and `name` not empty; anything
    /// else stops the app, a programmer error in a declaration.
    public init(_ limit: Int, per period: Duration, name: String) {
        self.init(limit: limit, period: period, name: name, clock: nil)
    }

    /// The same, reading the time from `now`, for tests that move the
    /// clock. It wins over the application's clock (ADR 0090 decision 2).
    package init(_ limit: Int, per period: Duration, name: String, now: @escaping @Sendable () -> Date) {
        self.init(limit: limit, period: period, name: name, clock: now)
    }

    private init(limit: Int, period: Duration, name: String, clock: (@Sendable () -> Date)?) {
        let components = period.components
        let seconds = Double(components.seconds) + Double(components.attoseconds) / 1e18
        precondition(limit > 0, "RateLimit(\(limit), per:, name: \"\(name)\"): the limit must be positive")
        precondition(seconds > 0, "RateLimit(\(limit), per:, name: \"\(name)\"): the period must be positive")
        precondition(!name.isEmpty, "RateLimit(\(limit), per:, name:): the name must not be empty")
        self.limit = limit
        self.seconds = seconds
        self.name = name
        self.now = clock
    }

    /// Counts the request in its window; over the limit, throws
    /// `Abort(.tooManyRequests)` with `Retry-After`.
    public func before(_ req: Request) async throws {
        let instant = (now?() ?? req.application.cumulus.rateLimitClock?() ?? Date()).timeIntervalSince1970
        let window = (instant / seconds).rounded(.down)
        let end = (window + 1) * seconds
        let key = "\(name):\(req.clientIP ?? "unknown"):\(Int(window))"
        let count = try await Self.increment(key, expiresAt: Date(timeIntervalSince1970: end), on: req.db)
        guard count > limit else { return }
        let retryAfter = max(1, Int((end - instant).rounded(.up)))
        throw Abort(.tooManyRequests, headers: ["Retry-After": String(retryAfter)])
    }

    /// Registers `cumulus_rate_limits` for `db prepare`.
    package func registered(on application: Application) {
        application.cumulus.registerFrameworkModel(RateLimitWindow.self)
    }

    /// One `findAndModify`: `$inc` the window's count, creating it with
    /// `expiresAt` when absent, and answer the new count. Two first hits
    /// on one key can race their upserts. MongoDB 8.3.17 retried every such
    /// duplicate key itself (none of 2,000 concurrent first hits, #439
    /// probe); an older server's duplicate key error (11000) is retried
    /// once here, when the document exists.
    private static func increment(_ key: String, expiresAt: Date, on db: Database) async throws -> Int {
        let update: Document = [
            "$inc": ["count": 1] as Document,
            "$setOnInsert": ["expiresAt": expiresAt] as Document,
        ]
        func attempt() async throws -> Document? {
            try await db.run {
                try await $0[RateLimitWindow.collection].findOneAndUpsert(
                    where: ["_id": key] as Document, replacement: update, returnValue: .modified
                ).execute().value
            }
        }
        let stored: Document?
        do {
            stored = try await attempt()
        } catch  where isDuplicateKey(error) {
            stored = try await attempt()
        }
        switch stored?["count"] {
        case let count as Int: return count
        case let count as Int32: return Int(count)
        case let count as Double: return Int(count)
        default:
            throw Abort(.internalServerError, reason: "cumulus_rate_limits answered no count for a window")
        }
    }

    /// Whether `error` is the server's duplicate key error, in either shape
    /// MongoKitten reports a failed command (`IndexPreparer.isNamespaceNotFound`).
    private static func isDuplicateKey(_ error: any Error) -> Bool {
        switch error {
        case let reply as MongoGenericErrorReply:
            return reply.code == 11000
        case let server as MongoServerError:
            switch server.document["code"] {
            case let code as Int32: return code == 11000
            case let code as Int: return code == 11000
            case let code as Double: return code == 11000
            default: return false
            }
        default:
            return false
        }
    }

    /// Removes every window counted under `name`, for tests that share the
    /// collection; other names are untouched. `rateLimits.reset(named:)` in
    /// CumulusTesting calls it.
    package static func removeWindows(named name: String, on db: Database) async throws {
        let prefix = "^" + NSRegularExpression.escapedPattern(for: name + ":")
        _ = try await db.run {
            try await $0[RateLimitWindow.collection].deleteAll(
                where: ["_id": ["$regex": prefix] as Document] as Document)
        }
    }

    /// Removes every window of every limiter. Only `rateLimits.reset()` in
    /// CumulusTesting calls it (ADR 0090 decision 3). Indexes stay.
    package static func removeAllWindows(on db: Database) async throws {
        _ = try await db.run {
            try await $0[RateLimitWindow.collection].deleteAll(where: [:] as Document)
        }
    }
}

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

import CumulusCore
import CumulusTesting
import Foundation
import MongoKitten
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `RateLimit` against a real server (#439, ADR 0070 decision 6). Each test
// counts under its own UUID `name`, so suites sharing `cumulus_rate_limits`
// never collide; nothing drops the collection.

/// A clock a test moves by hand.
private final class RateLimitClock: Sendable {
    private let current: Mutex<Date>

    init(_ start: Date) { current = Mutex(start) }

    var now: Date { current.withLock { $0 } }
    func set(_ date: Date) { current.withLock { $0 = date } }
}

private struct RateLimitedController: Controller {
    func show(_ req: Request) async throws -> String { "ok" }
}

/// An app connected to the test database with `limit` before `GET
/// /limited`.
private func withLimitedApp(
    _ limit: RateLimit, _ test: (Application, Database) async throws -> Void
) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        try app.cumulus.routes(LimitedRoutes(limit: limit).table)
        try await test(app, db)
    }
}

/// Builds a route table holding `limit`, since a `RouteDefinition`'s body is
/// static.
private struct LimitedRoutes {
    let limit: RateLimit

    var table: RateLimitRoutes.Type {
        RateLimitRoutes.current.withLock { $0 = limit }
        return RateLimitRoutes.self
    }
}

/// `Vapor.Routes` makes a bare `Routes` ambiguous in this file. The limit
/// is set by `LimitedRoutes` just before `routes(_:)` reads `body`; the
/// suite is serialized, so no two tests race on it.
private enum RateLimitRoutes: RouteDefinition {
    static let current = Mutex<RateLimit?>(nil)

    static var body: some RouteContent {
        CumulusCore.Group(before: current.withLock { $0! }) {
            Get("limited", RateLimitedController.show)
        }
    }
}

/// The start of the 60-second window holding `date`, plus `offset`.
private func windowStart(_ date: Date, plus offset: TimeInterval = 0) -> Date {
    Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60 + offset)
}

/// The stored window document for `key`.
private func window(_ key: String, on db: Database) async throws -> Document? {
    try await db.mongo[RateLimitWindow.collection].findOne(["_id": key])
}

@Suite(
    "RateLimit integration",
    .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct RateLimitIntegrationTests {
    @Test("rateLimitWindow: request n+1 in a window is a 429; the next window starts from zero")
    func rateLimitWindow() async throws {
        let name = "test_\(UUID().uuidString)"
        let start = windowStart(Date(), plus: 5)
        let clock = RateLimitClock(start)
        let limit = RateLimit(3, per: .seconds(60), name: name, now: { clock.now })
        try await withLimitedApp(limit) { app, db in
            for _ in 1...3 {
                try await app.testing().test(.GET, "limited") { res in #expect(res.status == .ok) }
            }
            try await app.testing().test(.GET, "limited") { res in #expect(res.status == .tooManyRequests) }

            // The findOneAndUpsert check: the update document was applied as
            // operators, not stored as a replacement.
            let index = Int(start.timeIntervalSince1970 / 60)
            let stored = try #require(try await window("\(name):unknown:\(index)", on: db))
            #expect(stored.keys.sorted() == ["_id", "count", "expiresAt"])
            #expect((stored["count"] as? Int) ?? Int(stored["count"] as? Int32 ?? -1) == 4)
            #expect(stored["expiresAt"] as? Date == windowStart(start, plus: 60))

            clock.set(windowStart(start, plus: 60))
            try await app.testing().test(.GET, "limited") { res in #expect(res.status == .ok) }
            try await RateLimit.removeWindows(named: name, on: db)
        }
    }

    @Test("rateLimitRetryAfter: the 429 says how many whole seconds remain in the window")
    func rateLimitRetryAfter() async throws {
        let name = "test_\(UUID().uuidString)"
        let clock = RateLimitClock(windowStart(Date(), plus: 10.4))
        let limit = RateLimit(1, per: .seconds(60), name: name, now: { clock.now })
        try await withLimitedApp(limit) { app, db in
            try await app.testing().test(.GET, "limited") { res in #expect(res.status == .ok) }
            try await app.testing().test(.GET, "limited") { res in
                #expect(res.status == .tooManyRequests)
                #expect(res.headers.first(name: "Retry-After") == "50")
            }
            clock.set(windowStart(clock.now, plus: 59.99))
            try await app.testing().test(.GET, "limited") { res in
                #expect(res.status == .tooManyRequests)
                #expect(res.headers.first(name: "Retry-After") == "1")
            }
            try await RateLimit.removeWindows(named: name, on: db)
        }
    }

    @Test("rateLimitSharedAcrossProcesses: two Applications on one database share the count")
    func rateLimitSharedAcrossProcesses() async throws {
        let name = "test_\(UUID().uuidString)"
        let clock = RateLimitClock(windowStart(Date(), plus: 5))
        let limit = RateLimit(3, per: .seconds(60), name: name, now: { clock.now })
        try await withLimitedApp(limit) { first, db in
            try await withLimitedApp(limit) { second, _ in
                try await first.testing().test(.GET, "limited") { res in #expect(res.status == .ok) }
                try await second.testing().test(.GET, "limited") { res in #expect(res.status == .ok) }
                try await first.testing().test(.GET, "limited") { res in #expect(res.status == .ok) }
                try await second.testing().test(.GET, "limited") { res in
                    #expect(res.status == .tooManyRequests)
                }
            }
            try await RateLimit.removeWindows(named: name, on: db)
        }
    }

    @Test("rateLimitConcurrentFirstHits: concurrent first requests on one key all count, none fails")
    func rateLimitConcurrentFirstHits() async throws {
        let name = "test_\(UUID().uuidString)"
        let start = windowStart(Date(), plus: 5)
        let limit = RateLimit(1_000, per: .seconds(60), name: name, now: { start })
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)
            let hits = 40
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<hits {
                    group.addTask {
                        try await limit.before(Request(application: app, on: app.eventLoopGroup.next()))
                    }
                }
                try await group.waitForAll()
            }
            let index = Int(start.timeIntervalSince1970 / 60)
            let stored = try #require(try await window("\(name):unknown:\(index)", on: db))
            #expect((stored["count"] as? Int) ?? Int(stored["count"] as? Int32 ?? -1) == hits)
            try await RateLimit.removeWindows(named: name, on: db)
        }
    }

    @Test(
        "rateLimitTTLIndexPrepared: db prepare creates expiresAt_1 with expireAfterSeconds 0, then has nothing to do"
    )
    func rateLimitTTLIndexPrepared() async throws {
        let limit = RateLimit(3, per: .seconds(60), name: "test_\(UUID().uuidString)")
        try await withLimitedApp(limit) { app, db in
            let models = app.cumulus.frameworkModels
            #expect(models.contains { ObjectIdentifier($0) == ObjectIdentifier(RateLimitWindow.self) })
            let first = try await IndexPreparer.prepare(models: models, on: db, options: .init())
            #expect(first.exitStatus(check: false) == 0, "\(first.lines(check: false))")
            let live = try #require(
                try await IndexPreparer.liveIndexes(of: RateLimitWindow.collection, on: db))
            let ttl = try #require(live.first { $0.name == "expiresAt_1" })
            #expect(ttl.expireAfterSeconds == 0)
            #expect(ttl.keys == [IndexKey(path: "expiresAt", order: 1)])

            let second = try await IndexPreparer.prepare(models: models, on: db, options: .init())
            #expect(second.lines(check: false) == ["nothing to do"])
        }
    }

    @Test("spoofedForwardedForIgnored: two different X-Forwarded-For headers count in one bucket")
    func spoofedForwardedForIgnored() async throws {
        let name = "test_\(UUID().uuidString)"
        let limit = RateLimit(1, per: .seconds(60), name: name)
        try await withLimitedApp(limit) { app, db in
            let tester = try app.testing(method: .running(port: 0))
            let before = Int(Date().timeIntervalSince1970 / 60)
            var statuses: [HTTPStatus] = []
            for spoofed in ["198.51.100.1", "203.0.113.9"] {
                try await tester.test(.GET, "limited", headers: ["X-Forwarded-For": spoofed]) { res in
                    statuses.append(res.status)
                }
            }
            // A window boundary between the two requests would reset the
            // count; only then is the second allowed.
            if Int(Date().timeIntervalSince1970 / 60) == before {
                #expect(statuses == [.ok, .tooManyRequests])
            }
            try await RateLimit.removeWindows(named: name, on: db)
        }
    }
}

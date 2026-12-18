import CumulusCore
import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `app.cumulus.rateLimits` (ADR 0090, #567): the clock, the two resets and
// the traps.
//
// Isolation: `reset()` deletes every limiter's windows, and
// `RateLimitIntegrationTests` and `ApiNotesRequestTests` count in the shared
// `cumulus_test.cumulus_rate_limits` in the same process. So every Mongo
// case here runs in its own database, `cumulus_test_ratelimits_<12 hex>`,
// dropped when the case ends. A test process killed mid-case leaves its
// database behind; they are all named `cumulus_test_ratelimits_*` and safe
// to drop by hand.

/// 2100-01-01 00:00 UTC, a minute boundary. Far in the future so no window
/// written at it has ended: the TTL index would remove an ended window and
/// its count with it.
private let t = Date(timeIntervalSince1970: 4_102_444_800)

private struct Boom: Error {}

private struct LimitedController: Controller {
    func show(_ req: Request) async throws -> String { "ok" }
}

/// Two public-initialiser limits of 2 a minute, the second named as the
/// first plus `_extra`, so `reset(named:)` is shown not to match a prefix.
/// `Vapor.Routes` makes a bare `Routes` ambiguous in test files.
private enum LimitedRoutes: RouteDefinition {
    static let first = "test_\(UUID().uuidString)"
    static let second = first + "_extra"

    static var body: some RouteContent {
        CumulusCore.Group(before: RateLimit(2, per: .seconds(60), name: first)) {
            Get("one", LimitedController.show)
        }
        CumulusCore.Group(before: RateLimit(2, per: .seconds(60), name: second)) {
            Get("two", LimitedController.show)
        }
    }
}

/// `TestDatabase.url` with its database replaced by a fresh scratch name.
private func scratchDatabaseURL() throws -> String {
    var components = try #require(
        URLComponents(string: TestDatabase.url),
        "CUMULUS_TEST_MONGO_URL is not a single-host URL; cannot derive a scratch database")
    let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)
    components.path = "/cumulus_test_ratelimits_\(suffix)"
    return try #require(components.string)
}

/// Runs `body` with an app connected to a scratch database and the two
/// limited routes registered, then drops the database, on failure too.
private func withScratch(_ body: (Application, Database) async throws -> Void) async throws {
    let url = try scratchDatabaseURL()
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: url)
        try app.cumulus.routes(LimitedRoutes.self)
        do {
            try await body(app, db)
        } catch {
            try? await db.mongo.drop()
            throw error
        }
        try await db.mongo.drop()
    }
}

/// The status and `Retry-After` of one `GET path`.
private func get(_ app: Application, _ path: String) async throws -> (HTTPStatus, String?) {
    var status = HTTPStatus.imATeapot
    var retryAfter: String?
    try await app.testing().test(.GET, path) { res in
        status = res.status
        retryAfter = res.headers.first(name: "Retry-After")
    }
    return (status, retryAfter)
}

private func window(_ key: String, on db: Database) async throws -> Document? {
    try await db.mongo[RateLimitWindow.collection].findOne(["_id": key])
}

private func windowIndex(_ instant: Date) -> Int { Int(instant.timeIntervalSince1970 / 60) }

private func intCount(_ document: Document?) -> Int? {
    (document?["count"] as? Int) ?? (document?["count"] as? Int32).map(Int.init)
}

@Suite(
    "app.cumulus.rateLimits (ADR 0090)",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct RateLimitsTestingTests {
    @Test("atMovesAPubliclyDeclaredLimit: a limit declared with the public initialiser reads the instant")
    func atMovesAPubliclyDeclaredLimit() async throws {
        try await withScratch { app, db in
            let name = LimitedRoutes.first
            try await app.cumulus.rateLimits.at(t.addingTimeInterval(5)) {
                for _ in 1...2 {
                    #expect(try await get(app, "one").0 == .ok)
                }
                let over = try await get(app, "one")
                #expect(over.0 == .tooManyRequests)
                #expect(over.1 == "55")
            }
            try await app.cumulus.rateLimits.at(t.addingTimeInterval(60)) {
                let next = try await get(app, "one")
                #expect(next.0 == .ok)
            }
            let stored = try await window("\(name):unknown:\(windowIndex(t))", on: db)
            #expect(intCount(stored) == 3)
            #expect(stored?["expiresAt"] as? Date == t.addingTimeInterval(60))
        }
    }

    @Test("atRestoresThePreviousClock: the clock is set inside the body and nil after it")
    func atRestoresThePreviousClock() async throws {
        try await withApp { app in
            let limits = app.cumulus.rateLimits
            #expect(app.cumulus.rateLimitClock == nil)
            let seen = await limits.at(t) { app.cumulus.rateLimitClock?() }
            #expect(seen == t)
            #expect(app.cumulus.rateLimitClock == nil)
            let answer = await limits.at(t) { 7 }
            #expect(answer == 7)
        }
    }

    @Test("atRestoresAfterAThrow: the error reaches the caller and the clock comes back")
    func atRestoresAfterAThrow() async throws {
        try await withApp { app in
            let limits = app.cumulus.rateLimits
            let a = t.addingTimeInterval(60)
            await #expect(throws: Boom.self) {
                try await limits.at(t) { () async throws -> Int in throw Boom() }
            }
            #expect(app.cumulus.rateLimitClock == nil)

            let inside: Date? = try await limits.at(a) {
                do {
                    _ = try await limits.at(t) { () async throws -> Int in throw Boom() }
                } catch is Boom {}
                return app.cumulus.rateLimitClock?()
            }
            #expect(inside == a)
            #expect(app.cumulus.rateLimitClock == nil)
        }
    }

    @Test("atNestsInnermostWins: the inner instant is read inside, the outer one after")
    func atNestsInnermostWins() async throws {
        try await withApp { app in
            let limits = app.cumulus.rateLimits
            let a = t
            let b = t.addingTimeInterval(120)
            let seen: [Date?] = await limits.at(a) {
                let inner = await limits.at(b) { app.cumulus.rateLimitClock?() }
                return [inner, app.cumulus.rateLimitClock?()]
            }
            #expect(seen == [b, a])
            #expect(app.cumulus.rateLimitClock == nil)
        }
    }

    @Test("aLimitersOwnClockWins: a limiter built with its own now ignores the application's clock")
    func aLimitersOwnClockWins() async throws {
        try await withScratch { app, db in
            let name = "test_\(UUID().uuidString)"
            let a = t.addingTimeInterval(5)
            let b = t.addingTimeInterval(125)
            let limit = RateLimit(5, per: .seconds(60), name: name, now: { a })
            await app.cumulus.rateLimits.at(b) {}
            try await app.cumulus.rateLimits.at(b) {
                try await limit.before(Request(application: app, on: app.eventLoopGroup.next()))
            }
            #expect(try await window("\(name):unknown:\(windowIndex(a))", on: db) != nil)
            #expect(try await window("\(name):unknown:\(windowIndex(b))", on: db) == nil)
        }
    }

    @Test("resetNamedClearsOnlyItsOwn: reset(named:) leaves a name that merely starts with it")
    func resetNamedClearsOnlyItsOwn() async throws {
        try await withScratch { app, db in
            let first = LimitedRoutes.first
            let second = LimitedRoutes.second
            let index = windowIndex(t)
            try await app.cumulus.rateLimits.at(t.addingTimeInterval(5)) {
                for _ in 1...2 { _ = try await get(app, "one") }
                _ = try await get(app, "two")
                #expect(try await window("\(first):unknown:\(index)", on: db) != nil)
                #expect(try await window("\(second):unknown:\(index)", on: db) != nil)

                try await app.cumulus.rateLimits.reset(named: first)
                #expect(try await window("\(first):unknown:\(index)", on: db) == nil)
                #expect(intCount(try await window("\(second):unknown:\(index)", on: db)) == 1)

                // The count restarted: without the reset the third would be a 429.
                for _ in 1...2 {
                    #expect(try await get(app, "one").0 == .ok)
                }
            }
        }
    }

    @Test("resetClearsEveryWindow: no document stays, the TTL index does")
    func resetClearsEveryWindow() async throws {
        try await withScratch { app, db in
            let prepared = try await IndexPreparer.prepare(
                models: app.cumulus.frameworkModels, on: db, options: .init())
            #expect(prepared.exitStatus(check: false) == 0, "\(prepared.lines(check: false))")
            try await app.cumulus.rateLimits.at(t.addingTimeInterval(5)) {
                _ = try await get(app, "one")
                _ = try await get(app, "two")
            }
            #expect(try await db.mongo[RateLimitWindow.collection].count() == 2)

            try await app.cumulus.rateLimits.reset()
            #expect(try await db.mongo[RateLimitWindow.collection].count() == 0)
            let live = try #require(
                try await IndexPreparer.liveIndexes(of: RateLimitWindow.collection, on: db))
            #expect(live.contains { $0.name == "expiresAt_1" })
        }
    }

    @Test("resetOnAnEmptyDatabaseDoesNothing: no collection yet is not an error")
    func resetOnAnEmptyDatabaseDoesNothing() async throws {
        try await withScratch { app, _ in
            try await app.cumulus.rateLimits.reset()
            try await app.cumulus.rateLimits.reset(named: "api")
        }
    }
}

@Suite("app.cumulus.rateLimits traps (ADR 0090)")
struct RateLimitsTrapTests {
    @Test("reset() outside the testing environment traps, naming it")
    func resetOutsideTestingTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.development)
            try await app.cumulus.rateLimits.reset()
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("runs only in the .testing environment, not development"))
        #else
            _ = result
        #endif
    }

    @Test("reset(named:) outside the testing environment traps, naming it")
    func resetNamedOutsideTestingTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.development)
            try await app.cumulus.rateLimits.reset(named: "api")
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("runs only in the .testing environment, not development"))
        #else
            _ = result
        #endif
    }

    @Test("reset() before database.connect() traps")
    func resetBeforeConnectTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.testing)
            try await app.cumulus.rateLimits.reset()
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("rateLimits.reset used before app.cumulus.database.connect()"))
        #else
            _ = result
        #endif
    }
}

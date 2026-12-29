import CumulusTesting
import Foundation
import Logging
import MongoClient
import MongoKitten
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

@Model("connection_pool_probes")
private struct Probe {
    var id: ObjectID
    var label: String
}

/// The connections an app spreads its operations over (ADR 0114).
@Suite(
    "Connection pool",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() })
struct ConnectionPoolTests {
    private func withDatabase(maxConnections: Int, _ body: (Database) async throws -> Void) async throws {
        var logger = Logger(label: "cumulus.connection-pool-tests")
        logger.logLevel = .error
        let db = try await Database.connect(
            to: TestDatabase.url, maxConnections: maxConnections, logger: logger)
        do {
            try await body(db)
        } catch {
            await db.close()
            throw error
        }
        await db.close()
    }

    /// Has `count` operations in progress at once while `body` runs, none of
    /// them sending anything.
    private func holding(
        _ count: Int, on db: Database, _ body: () async throws -> Void
    ) async throws {
        let before = db.pool.operationsRunning.reduce(0, +)
        let (gate, open) = AsyncStream<Void>.makeStream()
        let held = (0..<count).map { _ in
            Task {
                // One waiter an operation; finishing the stream frees all.
                try await db.run { _ in for await _ in gate {} }
            }
        }
        while db.pool.operationsRunning.reduce(0, +) < before + count { await Task.yield() }
        do {
            try await body()
        } catch {
            open.finish()
            throw error
        }
        open.finish()
        for operation in held { try await operation.value }
    }

    /// Opens connections until there are `count`.
    private func open(_ count: Int, on db: Database) async throws {
        while db.pool.openConnections.count < count {
            try await holding(count + 1, on: db) { await db.pool.finishOpening() }
        }
        #expect(db.pool.openConnections.count == count)
    }

    @Test("a lookup finishes while a slow query runs", .timeLimit(.minutes(1)))
    func lookupPassesASlowQuery() async throws {
        try await withDatabase(maxConnections: 2) { db in
            let probe = Probe(id: ObjectID(), label: "quick")
            try await probe.insert(on: db)
            try await open(2, on: db)

            let isSlowDone = Mutex(false)
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    let slow: Document = [
                        "_id": probe.id, "$where": "function() { sleep(3000); return true }",
                    ]
                    let found = try await db.run { try await $0[Probe.collection].find(slow).drain() }
                    isSlowDone.withLock { $0 = true }
                    #expect(found.count == 1)
                }
                while db.pool.operationsRunning.reduce(0, +) == 0 { await Task.yield() }
                for _ in 0..<20 {
                    let found = try await Probe.where(\.id == probe.id).first(on: db)
                    #expect(found?.label == "quick")
                }
                try await db.ping()
                #expect(!isSlowDone.withLock { $0 })
                try await group.waitForAll()
            }
            try await probe.delete(on: db)
        }
    }

    @Test("operations that do not overlap share one connection")
    func oneConnectionWithoutOverlap() async throws {
        try await withDatabase(maxConnections: 8) { db in
            for _ in 0..<5 { try await db.ping() }
            await db.pool.finishOpening()
            #expect(db.pool.openConnections.count == 1)
        }
    }

    @Test("the limit holds, and the operations are spread evenly", arguments: [1, 3])
    func limitHolds(limit: Int) async throws {
        try await withDatabase(maxConnections: limit) { db in
            try await open(limit, on: db)
            try await holding(limit * 4, on: db) {
                await db.pool.finishOpening()
                #expect(db.pool.openConnections.count == limit)
                #expect(db.pool.operationsRunning == Array(repeating: 4, count: limit))
            }
            #expect(db.pool.operationsRunning == Array(repeating: 0, count: limit))
        }
    }

    @Test("a connection that has just failed is passed over, then used again")
    func failedConnectionIsPassedOver() async throws {
        try await withDatabase(maxConnections: 2) { db in
            try await open(2, on: db)
            let first = db.pool.openConnections[0]
            await #expect(throws: MongoError.self) {
                try await db.run { mongo in
                    #expect(mongo === first)
                    throw MongoError(.queryFailure, reason: .connectionClosed)
                }
            }
            // Idle, so without the pause it would be taken. The clock is
            // read, because a loaded machine can use up the pause.
            let start = ContinuousClock.now
            let isFirst = try await db.run { $0 === first }
            if ContinuousClock.now - start < ConnectionPool.pause / 2 { #expect(!isFirst) }

            try await Task.sleep(for: ConnectionPool.pause)
            #expect(try await db.run { $0 === first })
        }
    }

    @Test("when every connection is failing, one is still tried")
    func allFailing() async throws {
        try await withDatabase(maxConnections: 1) { db in
            await #expect(throws: MongoError.self) {
                try await db.run { _ in throw MongoError(.cannotConnect, reason: .noAvailableHosts) }
            }
            try await db.ping()
        }
    }

    @Test("a refused command is not a broken connection")
    func refusalIsNotAFailure() async throws {
        try await withDatabase(maxConnections: 2) { db in
            try await open(2, on: db)
            let first = db.pool.openConnections[0]
            let error = await #expect(throws: (any Error).self) {
                try await db.run { try await $0[Probe.collection].find(["$nonsense": 1]).drain() }
            }
            #expect(error.map(ConnectionPool.isConnectionFailure) == false)
            #expect(try await db.run { $0 === first })
        }
    }

    @Test("a closed connection is replaced", .timeLimit(.minutes(1)))
    func closedConnectionIsReplaced() async throws {
        try await withDatabase(maxConnections: 2) { db in
            try await open(2, on: db)
            for mongo in db.pool.openConnections {
                try await mongo.pool.next(for: .basic).close()
            }
            // An operation may still meet the closed connection and fail.
            var answered = 0
            while answered < 4 {
                do {
                    try await db.ping()
                    answered += 1
                } catch {
                    try await Task.sleep(for: .milliseconds(50))
                }
            }
        }
    }

    @Test("an operation that found no connection is tried once more; any other error is not")
    func retriesOnlyWhatWasNotSent() async throws {
        try await withDatabase(maxConnections: 1) { db in
            let notSent = MongoError(.cannotConnect, reason: .noAvailableHosts)
            var tries = 0
            let answer = try await db.run { _ in
                tries += 1
                if tries == 1 { throw notSent }
                return "answered"
            }
            #expect(answer == "answered")
            #expect(tries == 2)

            tries = 0
            await #expect(throws: MongoError.self) {
                try await db.run { _ in
                    tries += 1
                    throw notSent
                }
            }
            #expect(tries == 2)

            // The connection closed with the command under way: a write may
            // have been stored.
            tries = 0
            await #expect(throws: MongoError.self) {
                try await db.run { _ in
                    tries += 1
                    throw MongoError(.queryFailure, reason: .connectionClosed)
                }
            }
            #expect(tries == 1)
            #expect(db.pool.operationsRunning == [0])
        }
    }

    @Test("lookups at the same moment all answer after every connection was lost", .timeLimit(.minutes(1)))
    func burstAfterALostConnection() async throws {
        try await withDatabase(maxConnections: 2) { db in
            try await open(2, on: db)
            for _ in 0..<3 {
                for mongo in db.pool.openConnections {
                    let cluster = try #require(mongo.pool as? MongoCluster)
                    // A burst can leave a cluster with two connections, when
                    // two operations find none at the same moment.
                    while case .connected(let count) = cluster.connectionState {
                        try await cluster.next(for: .basic).close()
                        // Until the cluster has noticed, an operation meets
                        // the closed connection; that error is not retried.
                        // The sleep throws when the time limit cancels it.
                        while case .connected(count) = cluster.connectionState {
                            try await Task.sleep(for: .milliseconds(1))
                        }
                    }
                }
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for _ in 0..<20 {
                        group.addTask {
                            _ = try await db.run {
                                try await $0[Probe.collection].find().limit(1).drain()
                            }
                        }
                    }
                    try await group.waitForAll()
                }
            }
        }
    }

    @Test("closing closes every connection, and one being opened is not kept")
    func closingClosesAll() async throws {
        try await withDatabase(maxConnections: 3) { db in
            try await open(2, on: db)
            // Two are busy, so the third operation has another one opened.
            try await holding(3, on: db) { await db.close() }
            await db.pool.finishOpening()

            let connections = db.pool.openConnections
            for mongo in connections {
                let cluster = try #require(mongo.pool as? MongoCluster)
                guard case .closed = cluster.connectionState else {
                    Issue.record("expected .closed, got \(cluster.connectionState)")
                    continue
                }
            }
            try await holding(4, on: db) { await db.pool.finishOpening() }
            #expect(db.pool.openConnections.count == connections.count)
        }
    }

    @Test("maxConnections is 8 unless set, and connect() reads it")
    func maxConnectionsReachesThePool() async throws {
        try await withApp { app in
            #expect(app.cumulus.database.maxConnections == 8)
            app.cumulus.database.maxConnections = 3
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)
            #expect(db.pool.limit == 3)
        }
    }

    @Test("a limit below 1, or one set after connect(), stops the app with a message")
    func badMaxConnectionsStopsTheApp() async throws {
        let zero = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.testing)
            app.cumulus.database.maxConnections = 0
        }
        let zeroMessage = String(decoding: zero?.standardErrorContent ?? [], as: UTF8.self)
        #expect(zeroMessage.contains("maxConnections must be at least 1, got 0"))

        let late = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.testing)
            try await app.cumulus.database.connect(to: TestDatabase.url)
            app.cumulus.database.maxConnections = 4
        }
        let lateMessage = String(decoding: late?.standardErrorContent ?? [], as: UTF8.self)
        #expect(lateMessage.contains("maxConnections was set after connect()"))
    }
}

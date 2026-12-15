import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `FieldUpdate.increment` through `updateAll` against a real server (#392,
// ADR 0066): an atomic `$inc` that loses no concurrent increment, a negative
// amount that decrements with no floor, a missing field that counts from 0 as
// an int64, the combination with `set`, and the two refusals the server turns
// into `UpdateAllFailed`. The suite is the only writer of `increment_probe`
// and drops it at the start and the end of every case. Documents are written
// with `insert`, verbatim and unstamped.

@Model("increment_probe")
private struct Counter: Equatable {
    var id: ObjectID
    var name: String
    var count: Int = 0
    var updatedAt: Date
}

private let t1 = Date(timeIntervalSince1970: 1_700_000_000)
private let t2 = Date(timeIntervalSince1970: 1_700_000_100)

private func counter(_ name: String, count: Int = 0) -> Counter {
    Counter(id: ObjectID(), name: name, count: count, updatedAt: t1)
}

private func withCounters(_ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async { try? await db.mongo[Counter.collection].drop() }
        await drop()
        do {
            try await body(db)
        } catch {
            await drop()
            throw error
        }
        await drop()
    }
}

@Suite(
    "increment integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct IncrementIntegrationTests {
    @Test("two hundred concurrent increments of 1 move the counter by exactly 200")
    func concurrentIncrementsAreAtomic() async throws {
        try await withCounters { db async throws in
            let doc = counter("hot", count: 5)
            try await doc.insert(on: db)
            let byID = Counter.where(\.id == doc.id)

            let matched = try await withThrowingTaskGroup(of: Int.self) { group in
                for _ in 0..<200 {
                    group.addTask { try await byID.updateAll(.increment(\.count, by: 1), on: db) }
                }
                var matched = 0
                for try await result in group { matched += result }
                return matched
            }
            #expect(matched == 200)
            #expect(try await Counter.find(\.id, doc.id, on: db).count == 205)
        }
    }

    @Test("a negative amount decrements, below zero too; 0 matches and changes nothing")
    func incrementByNegativeDecrements() async throws {
        try await withCounters { db async throws in
            let doc = counter("cold", count: 5)
            try await doc.insert(on: db)
            let byID = Counter.where(\.id == doc.id)

            #expect(try await byID.updateAll(.increment(\.count, by: -2), on: db) == 1)
            #expect(try await Counter.find(\.id, doc.id, on: db).count == 3)
            // No floor.
            #expect(try await byID.updateAll(.increment(\.count, by: -5), on: db) == 1)
            #expect(try await Counter.find(\.id, doc.id, on: db).count == -2)
            #expect(try await byID.updateAll(.increment(\.count, by: 0), on: db) == 1)
            #expect(try await Counter.find(\.id, doc.id, on: db).count == -2)
            // A query that matches nothing moves nothing.
            #expect(
                try await Counter.where(\.id == ObjectID()).updateAll(.increment(\.count, by: 1), on: db) == 0
            )
        }
    }

    @Test("a document without the field counts from 0 and stores an int64")
    func incrementOfAMissingFieldStartsFromZero() async throws {
        try await withCounters { db async throws in
            let id = ObjectID()
            _ = try await db.mongo[Counter.collection].insert(["_id": id, "name": "bare", "updatedAt": t1])

            #expect(try await Counter.where(\.id == id).updateAll(.increment(\.count, by: 3), on: db) == 1)
            #expect(try await Counter.find(\.id, id, on: db).count == 3)
            #expect(
                try await db.mongo[Counter.collection].count([
                    "_id": id, "count": ["$type": "long"] as Document,
                ])
                    == 1)
        }
    }

    @Test("increment combines with set in one update, and alone leaves updatedAt as stored")
    func incrementCombinesWithSet() async throws {
        try await withCounters { db async throws in
            let doc = counter("a", count: 1)
            let other = counter("b", count: 1)
            try await doc.insert(on: db)
            try await other.insert(on: db)
            let byID = Counter.where(\.id == doc.id)

            #expect(try await byID.updateAll(.increment(\.count, by: 1), on: db) == 1)
            var stored = try await Counter.find(\.id, doc.id, on: db)
            #expect(stored.count == 2)
            #expect(stored.updatedAt == t1)

            #expect(
                try await byID.updateAll(.increment(\.count, by: 1), .set(\.updatedAt, to: t2), on: db) == 1)
            stored = try await Counter.find(\.id, doc.id, on: db)
            #expect(stored.count == 3)
            #expect(stored.updatedAt == t2)
            #expect(try await Counter.find(\.id, other.id, on: db) == other)
        }
    }

    @Test("an overflow or a non-numeric stored value throws UpdateAllFailed")
    func refusedIncrementThrowsUpdateAllFailed() async throws {
        try await withCounters { db async throws in
            let (full, text) = (ObjectID(), ObjectID())
            _ = try await db.mongo[Counter.collection].insert([
                "_id": full, "name": "full", "count": Int.max, "updatedAt": t1,
            ])
            _ = try await db.mongo[Counter.collection].insert([
                "_id": text, "name": "text", "count": "x", "updatedAt": t1,
            ])

            do {
                try await Counter.where(\.id == full).updateAll(.increment(\.count, by: 1), on: db)
                Issue.record("an increment past Int.max did not throw")
            } catch let error as UpdateAllFailed<Counter> {
                #expect(error.code == 2)
            } catch {
                Issue.record("expected UpdateAllFailed<Counter>, got \(type(of: error)): \(error)")
            }
            #expect(try await Counter.find(\.id, full, on: db).count == Int.max)

            do {
                try await Counter.where(\.id == text).updateAll(.increment(\.count, by: 1), on: db)
                Issue.record("an increment of a stored string did not throw")
            } catch let error as UpdateAllFailed<Counter> {
                #expect(error.code == 14)
            } catch {
                Issue.record("expected UpdateAllFailed<Counter>, got \(type(of: error)): \(error)")
            }
        }
    }
}

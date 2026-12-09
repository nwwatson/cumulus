import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `Query.batches(of:on:)` and `Query.each(batchSize:on:)` against a real
// server (#295, ADR 0046 §3). The suite is the only writer of `batches_probe`
// and drops it at the start and the end of every case.
//
// The expected `_id` order is always computed by sorting on `hexString` — the
// byte order Mongo uses. BSON's `ObjectId <` is wrong for two ids made in the
// same second, and `ObjectID()`'s low bytes are random, so a test never
// relies on two fresh ids being ordered.

@Model("batches_probe")
private struct Item: Equatable {
    var id: ObjectID
    var position: Int
    var kept: Bool
}

private func item(_ position: Int, kept: Bool = true, id: ObjectID = ObjectID()) -> Item {
    Item(id: id, position: position, kept: kept)
}

private func inIDOrder(_ ids: [ObjectID]) -> [ObjectID] {
    ids.sorted { $0.hexString < $1.hexString }
}

private func withItems(_ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async { try? await db.mongo[Item.collection].drop() }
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
    "Batches integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct BatchesIntegrationTests {
    @Test("1,250 documents in batches of 500 come as 500, 500, 250, each exactly once")
    func batchesCoverEveryDocument() async throws {
        try await withItems { db async throws in
            let items = (0..<1_250).map { item($0) }
            try await Item.insert(items, on: db)

            var sizes: [Int] = []
            var seen: [ObjectID] = []
            for try await batch in Query<Item>().batches(of: 500, on: db) {
                sizes.append(batch.count)
                seen += batch.map(\.id)
            }
            #expect(sizes == [500, 500, 250])
            #expect(seen.count == 1_250)
            #expect(Set(seen).count == 1_250)
            #expect(Set(seen) == Set(items.map(\.id)))
            #expect(seen == inIDOrder(items.map(\.id)))

            var each: [ObjectID] = []
            for try await one in Query<Item>().each(batchSize: 500, on: db) { each.append(one.id) }
            #expect(each.count == 1_250)
            #expect(Set(each) == Set(items.map(\.id)))
        }
    }

    @Test("batches honour the query's conditions and walk by _id ascending, replacing its sort")
    func batchesHonourConditionsInIDOrder() async throws {
        try await withItems { db async throws in
            let items = (0..<8).map { item($0, kept: $0.isMultiple(of: 2)) }
            try await Item.insert(items, on: db)
            let keptIDs = inIDOrder(items.filter(\.kept).map(\.id))

            let query = Item.where(\.kept == true).sort(\.position, .descending)
            var sizes: [Int] = []
            var seen: [ObjectID] = []
            for try await batch in query.batches(of: 2, on: db) {
                sizes.append(batch.count)
                seen += batch.map(\.id)
            }
            // An exact multiple ends after one empty query, with no empty batch.
            #expect(sizes == [2, 2])
            #expect(seen == keptIDs)

            var each: [ObjectID] = []
            for try await one in query.each(batchSize: 3, on: db) { each.append(one.id) }
            #expect(each == keptIDs)
        }
    }

    @Test("an insert past the cursor is seen; one before it, and an unreached delete, are not")
    func batchesSeeAnInsertPastTheCursor() async throws {
        try await withItems { db async throws in
            // Fixed ids in 2023, so a fresh `ObjectID()` always sorts after
            // them and the test never depends on wall-clock seconds.
            let seeded = try (1...4).map { n in
                item(n, id: try #require(ObjectID("65000000000000000000000\(n)")))
            }
            try await Item.insert(seeded, on: db)

            var walk = Item.where(\.kept == true).batches(of: 2, on: db).makeAsyncIterator()
            let first = try #require(try await walk.next())
            #expect(first.map(\.id) == [seeded[0].id, seeded[1].id])

            let pastCursor = item(10)
            try await pastCursor.insert(on: db)
            let beforeCursor = item(11, id: try #require(ObjectID("640000000000000000000001")))
            try await beforeCursor.insert(on: db)
            try await seeded[3].delete(on: db)

            var rest: [ObjectID] = []
            while let batch = try await walk.next() { rest += batch.map(\.id) }
            #expect(rest == [seeded[2].id, pastCursor.id])
            #expect(Set(first.map(\.id) + rest).count == first.count + rest.count)
            #expect(try await walk.next() == nil)
        }
    }

    @Test("an empty result yields no batches and no error")
    func emptyResultYieldsNoBatches() async throws {
        try await withItems { db async throws in
            var batches = 0
            for try await _ in Query<Item>().batches(of: 500, on: db) { batches += 1 }
            #expect(batches == 0)
            var items = 0
            for try await _ in Query<Item>().each(on: db) { items += 1 }
            #expect(items == 0)

            try await Item.insert((0..<3).map { item($0, kept: false) }, on: db)
            for try await _ in Item.where(\.kept == true).batches(of: 500, on: db) { batches += 1 }
            #expect(batches == 0)
            for try await _ in Item.where(\.kept == true).each(on: db) { items += 1 }
            #expect(items == 0)
        }
    }

    @Test("cancelling the task stops the walk before the next batch's query")
    func cancellingStopsTheWalkBeforeTheNextBatch() async throws {
        try await withItems { db async throws in
            try await Item.insert((0..<5).map { item($0) }, on: db)

            // The batches seen, and the error that ended the loop, if any.
            let walk = Task { () async -> (seen: Int, error: (any Error)?) in
                var seen = 0
                do {
                    for try await _ in Query<Item>().batches(of: 2, on: db) {
                        seen += 1
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                } catch {
                    return (seen, error)
                }
                return (seen, nil)
            }
            let outcome = await walk.value
            #expect(outcome.error is CancellationError, "\(String(describing: outcome.error))")
            #expect(outcome.seen == 1)
        }

        // On a closed handle every command fails at once, so a
        // `CancellationError` (not the driver's error) proves the check runs
        // before the batch's query is sent.
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)
            await db.close()
            let walk = Task { () async -> (any Error)? in
                withUnsafeCurrentTask { $0?.cancel() }
                do {
                    for try await _ in Query<Item>().batches(of: 2, on: db) {}
                } catch {
                    return error
                }
                return nil
            }
            let error = await walk.value
            #expect(error is CancellationError, "\(String(describing: error))")
        }
    }
}

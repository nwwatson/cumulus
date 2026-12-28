import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `insert(on:)` and `insert(_:on:)` against a real server (#161, ADR 0013
// §11). The suite is the only writer of `insert_probe` and drops it at the
// start and the end of every case.

@Model("insert_probe")
private struct Probe: Equatable {
    var id: ObjectID
    var title: String
    var note: String?
    var createdAt: Date
}

private func withProbes(_ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        try? await db.mongo[Probe.collection].drop()
        do {
            try await body(db)
        } catch {
            try? await db.mongo[Probe.collection].drop()
            throw error
        }
        try? await db.mongo[Probe.collection].drop()
    }
}

private func probe(_ title: String, id: ObjectID = ObjectID()) -> Probe {
    Probe(id: id, title: title, note: nil, createdAt: Date(timeIntervalSince1970: 1_700_000_000.25))
}

@Suite(
    "Insert integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct InsertIntegrationTests {
    @Test("insert(on:) writes one document that reads back equal")
    func insertsOneAndReadsItBack() async throws {
        try await withProbes { db async throws in
            let one = probe("one")
            try await one.insert(on: db)
            #expect(try await Probe.find(\.id, one.id, on: db) == one)
            #expect(try await Probe.count(on: db) == 1)
        }
    }

    /// Linear, this takes seconds in a debug build. With an array built by
    /// the driver it takes about seven minutes (#701), so the limit leaves
    /// room for a busy machine and still tells the two apart.
    @Test("30,000 documents, and a list of their 30,000 ids, take seconds", .timeLimit(.minutes(1)))
    func manyDocumentsAreLinear() async throws {
        try await withProbes { db async throws in
            let many = (0..<30_000).map { probe("\($0)") }
            try await Probe.insert(many, on: db)
            #expect(try await Probe.where(.in(\.id, many.map(\.id))).count(on: db) == 30_000)
            #expect(
                try await Probe.where(.notIn(\.id, many.dropLast().map(\.id))).all(on: db) == [many[29_999]])
        }
    }

    @Test("insert(_:on:) writes every document, createdAt carried as given")
    func insertsManyInOrder() async throws {
        try await withProbes { db async throws in
            let many = [probe("a"), probe("b"), probe("c")]
            try await Probe.insert(many, on: db)
            let stored = try await Probe.all(on: db)
            #expect(stored.map(\.id) == many.map(\.id))
            #expect(stored == many)
        }
    }

    @Test("an empty array is a no-op")
    func emptyArrayIsANoOp() async throws {
        try await withProbes { db async throws in
            try await Probe.insert([], on: db)
            #expect(try await Probe.count(on: db) == 0)
        }
    }

    @Test("a duplicate _id throws InsertFailed carrying code 11000")
    func duplicateIDThrowsInsertFailed() async throws {
        try await withProbes { db async throws in
            let first = probe("first")
            try await first.insert(on: db)

            let error = await #expect(throws: InsertFailed<Probe>.self) {
                try await probe("again", id: first.id).insert(on: db)
            }
            #expect(error?.failures.map(\.index) == [0])
            #expect(error?.failures.map(\.code) == [11000])
            #expect(error?.description.contains("E11000") == true)
            #expect(error?.description.contains("Probe") == true)

            // In a batch the failure names the refused document's position;
            // inserts are ordered, so what came before it stays written and
            // what came after it is never attempted.
            let batch = await #expect(throws: InsertFailed<Probe>.self) {
                try await Probe.insert(
                    [probe("fresh"), probe("dup", id: first.id), probe("never")], on: db)
            }
            #expect(batch?.failures.map(\.index) == [1])
            #expect(batch?.failures.map(\.code) == [11000])
            #expect(try await Probe.count(on: db) == 2)  // first + fresh, not never
        }
    }
}

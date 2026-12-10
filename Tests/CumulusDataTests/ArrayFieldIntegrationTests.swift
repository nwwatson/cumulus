import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// Array fields against a real server (#350, ADR 0054): `addToSet` and `pull`
// through `updateAll`, including an embedded array; `containsNone`; and
// `count(groupedByElementOf:)`. The suite is the only writer of
// `array_field_probe` and drops it at the start and the end of every case.

@Embedded private struct Criteria: Equatable {
    var labelIDs: [ObjectID] = []
}

@Model("array_field_probe")
private struct Holder: Equatable {
    var id: ObjectID
    var name: String
    var labelIDs: [ObjectID]
    var criteria: Criteria
}

private func holder(_ name: String, _ labels: [ObjectID] = [], criteria: [ObjectID] = []) -> Holder {
    Holder(id: ObjectID(), name: name, labelIDs: labels, criteria: Criteria(labelIDs: criteria))
}

private func withHolders(_ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async { try? await db.mongo[Holder.collection].drop() }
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
    "array field integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct ArrayFieldIntegrationTests {
    @Test("addToSet adds an element once, whatever the number of calls, and creates a missing array")
    func addToSetIsIdempotent() async throws {
        try await withHolders { db async throws in
            let (a, b) = (ObjectID(), ObjectID())
            let doc = holder("one", [a])
            try await doc.insert(on: db)
            let byID = Holder.where(\.id == doc.id)

            #expect(try await byID.updateAll(.addToSet(\.labelIDs, b), on: db) == 1)
            // Already present: still matched, not duplicated.
            #expect(try await byID.updateAll(.addToSet(\.labelIDs, b), on: db) == 1)
            #expect(try await Holder.find(\.id, doc.id, on: db).labelIDs == [a, b])

            // Two concurrent adds of one element leave one.
            let c = ObjectID()
            try await withThrowingTaskGroup(of: Int.self) { group in
                for _ in 0..<4 {
                    group.addTask { try await byID.updateAll(.addToSet(\.labelIDs, c), on: db) }
                }
                for try await _ in group {}
            }
            #expect(try await Holder.find(\.id, doc.id, on: db).labelIDs == [a, b, c])

            // A document stored without the field gets a one-element array.
            let bare = ObjectID()
            _ = try await db.mongo[Holder.collection].insert([
                "_id": bare, "name": "bare", "criteria": [:] as Document,
            ])
            #expect(try await Holder.where(\.id == bare).updateAll(.addToSet(\.labelIDs, a), on: db) == 1)
            let raw = try #require(try await db.mongo[Holder.collection].findOne(["_id": bare]))
            #expect(raw["labelIDs"] as? Document == [a] as Document)
        }
    }

    @Test("pull removes an element from every matching document and leaves the rest alone")
    func pullRemovesAcrossDocuments() async throws {
        try await withHolders { db async throws in
            let (doomed, kept) = (ObjectID(), ObjectID())
            let docs = [
                holder("both", [kept, doomed]), holder("only", [doomed]), holder("other", [kept]),
                holder("none"),
            ]
            try await Holder.insert(docs, on: db)

            let matched = try await Holder.where(.contains(\.labelIDs, doomed))
                .updateAll(.pull(\.labelIDs, doomed), on: db)
            #expect(matched == 2)
            let stored = try await Holder.where().all(on: db).byID()
            #expect(stored[docs[0].id]?.labelIDs == [kept])
            #expect(stored[docs[1].id]?.labelIDs == [])
            #expect(stored[docs[2].id]?.labelIDs == [kept])
            #expect(stored[docs[3].id]?.labelIDs == [])

            // Pulling an absent element still counts the match and changes nothing.
            #expect(
                try await Holder.where(\.id == docs[2].id).updateAll(.pull(\.labelIDs, doomed), on: db) == 1)
            #expect(try await Holder.find(\.id, docs[2].id, on: db).labelIDs == [kept])
        }
    }

    @Test("pull and addToSet reach an embedded array through its dotted path")
    func pullFromEmbeddedArray() async throws {
        try await withHolders { db async throws in
            let (doomed, kept) = (ObjectID(), ObjectID())
            let docs = [holder("seg-a", criteria: [doomed, kept]), holder("seg-b", criteria: [kept])]
            try await Holder.insert(docs, on: db)

            #expect(
                try await Holder.where(.contains(\.criteria.labelIDs, doomed))
                    .updateAll(.pull(\.criteria.labelIDs, doomed), on: db) == 1)
            #expect(try await Holder.find(\.id, docs[0].id, on: db).criteria.labelIDs == [kept])

            #expect(
                try await Holder.where(\.id == docs[1].id)
                    .updateAll(.addToSet(\.criteria.labelIDs, doomed), on: db) == 1)
            #expect(try await Holder.find(\.id, docs[1].id, on: db).criteria.labelIDs == [kept, doomed])
        }
    }

    @Test("containsNone excludes any overlap and keeps empty and missing arrays")
    func containsNoneExcludesAnyOverlap() async throws {
        try await withHolders { db async throws in
            let (a, b, c) = (ObjectID(), ObjectID(), ObjectID())
            try await Holder.insert(
                [holder("a", [a]), holder("ab", [a, b]), holder("c", [c]), holder("empty")], on: db)
            _ = try await db.mongo[Holder.collection].insert(
                ["_id": ObjectID(), "name": "missing", "criteria": [:] as Document])

            let names = { (condition: Condition<Holder>) async throws -> Set<String> in
                Set(
                    try await db.mongo[Holder.collection].find(Holder.where(condition).filter).drain()
                        .compactMap { $0["name"] as? String })
            }
            #expect(try await names(.containsNone(\.labelIDs, [a, b])) == ["c", "empty", "missing"])
            #expect(try await names(.containsNone(\.labelIDs, [b])) == ["a", "c", "empty", "missing"])
            #expect(try await names(.containsNone(\.labelIDs, [])) == ["a", "ab", "c", "empty", "missing"])
        }
    }

    @Test("count(groupedByElementOf:) counts each element in one query, within the filter")
    func countGroupedByElement() async throws {
        try await withHolders { db async throws in
            let (a, b, c) = (ObjectID(), ObjectID(), ObjectID())
            try await Holder.insert(
                [
                    holder("x", [a, b]), holder("y", [a]), holder("z", [a, c]), holder("empty"),
                    holder("skip", [b], criteria: [a]),
                ], on: db)

            #expect(
                try await Holder.where().count(groupedByElementOf: \.labelIDs, on: db) == [a: 3, b: 2, c: 1])
            #expect(
                try await Holder.where(\.name != "skip").count(groupedByElementOf: \.labelIDs, on: db)
                    == [a: 3, b: 1, c: 1])
            #expect(try await Holder.where().count(groupedByElementOf: \.criteria.labelIDs, on: db) == [a: 1])
            #expect(
                try await Holder.where(\.name == "nobody").count(groupedByElementOf: \.labelIDs, on: db)
                    == [:])
        }
    }
}

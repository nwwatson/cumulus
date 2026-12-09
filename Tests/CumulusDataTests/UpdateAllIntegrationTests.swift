import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `Query.updateAll(_:_:on:)` against a real server (#295, ADR 0046 §1, §2).
// The suite is the only writer of `update_all_probe` and drops it at the
// start and the end of every case. Documents are written with `insert`,
// verbatim and unstamped, and dates are whole seconds so they compare
// exactly.

@Embedded private struct ProbeSEO: Equatable {
    var title = ""
}

@Model("update_all_probe")
private struct Probe: Equatable {
    var id: ObjectID
    var slug: String
    var group: String
    var note: String?
    var claimedAt: Date?
    var seo: ProbeSEO
    var createdAt: Date
    var updatedAt: Date

    static var indexes: [Index<Probe>] { [Index(\.slug, unique: true)] }
}

private let given = Date(timeIntervalSince1970: 1_500_000_000)
private let t1 = Date(timeIntervalSince1970: 1_700_000_000)
private let t2 = Date(timeIntervalSince1970: 1_700_000_100)

private func probe(_ slug: String, group: String = "a", note: String? = nil, seoTitle: String = "") -> Probe {
    Probe(
        id: ObjectID(), slug: slug, group: group, note: note, claimedAt: nil, seo: ProbeSEO(title: seoTitle),
        createdAt: given, updatedAt: given)
}

private func withProbes(_ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async { try? await db.mongo[Probe.collection].drop() }
        await drop()
        do {
            _ = try await IndexPreparer.prepare(models: [Probe.self], on: db, options: .init())
            try await body(db)
        } catch {
            await drop()
            throw error
        }
        await drop()
    }
}

@Suite(
    "updateAll integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct UpdateAllIntegrationTests {
    @Test("two concurrent claimers of one document get 1 and 0")
    func conditionalUpdateClaimsOnce() async throws {
        try await withProbes { db async throws in
            for round in 0..<20 {
                let doc = probe("claim-\(round)")
                try await doc.insert(on: db)
                let claim = Probe.where(\.id == doc.id, \.claimedAt == nil)
                let results = try await withThrowingTaskGroup(of: Int.self) { group in
                    for _ in 0..<2 {
                        group.addTask { try await claim.updateAll(.set(\.claimedAt, to: t1), on: db) }
                    }
                    var results: [Int] = []
                    for try await result in group { results.append(result) }
                    return results
                }
                #expect(results.sorted() == [0, 1], "round \(round)")
                #expect(try await Probe.find(\.id, doc.id, on: db).claimedAt == t1)
            }
        }
    }

    @Test("setting an optional field to nil unsets it: the key is removed, not set to null")
    func settingNilUnsetsTheField() async throws {
        try await withProbes { db async throws in
            var doc = probe("a", note: "x")
            try await doc.insert(on: db)

            #expect(try await Probe.where(\.id == doc.id).updateAll(.set(\.note, to: nil), on: db) == 1)
            let raw = try #require(try await db.mongo[Probe.collection].findOne(["_id": doc.id]))
            #expect(!raw.keys.contains("note"))
            #expect(try await Probe.where(\.note == nil).count(on: db) == 1)
            doc.note = nil
            #expect(try await Probe.find(\.id, doc.id, on: db) == doc)

            #expect(try await Probe.where(\.id == doc.id).updateAll(.set(\.note, to: "y"), on: db) == 1)
            #expect(try await Probe.find(\.id, doc.id, on: db).note == "y")
        }
    }

    @Test("a bulk update changes exactly the matching documents and returns the matched count")
    func bulkUpdateTouchesOnlyMatches() async throws {
        try await withProbes { db async throws in
            let groupA = [probe("a0", note: "done", seoTitle: "T")] + (1..<5).map { probe("a\($0)") }
            let groupB = (0..<3).map { probe("b\($0)", group: "b") }
            try await Probe.insert(groupA + groupB, on: db)

            // 5 matched, though only 4 are modified: the count is `n`, not
            // `nModified`. The sort is accepted and ignored.
            let matched = try await Probe.where(\.group == "a").sort(\.slug, .descending)
                .updateAll(.set(\.note, to: "done"), .set(\.seo.title, to: "T"), on: db)
            #expect(matched == 5)

            for doc in groupA {
                var expected = doc
                expected.note = "done"
                expected.seo.title = "T"
                #expect(try await Probe.find(\.id, doc.id, on: db) == expected)
            }
            for doc in groupB {
                #expect(try await Probe.find(\.id, doc.id, on: db) == doc)
            }
        }
    }

    @Test("updateAll does not stamp updatedAt; setting it explicitly does")
    func updateAllLeavesUpdatedAtAlone() async throws {
        try await withProbes { db async throws in
            let doc = probe("a")
            try await doc.insert(on: db)

            let byID = Probe.where(\.id == doc.id)
            #expect(try await byID.updateAll(.set(\.group, to: "z"), on: db.withClock { t2 }) == 1)
            let stored = try await Probe.find(\.id, doc.id, on: db)
            #expect(stored.group == "z")
            #expect(stored.updatedAt == given)
            #expect(stored.createdAt == given)

            #expect(try await byID.updateAll(.set(\.updatedAt, to: t2), on: db) == 1)
            #expect(try await Probe.find(\.id, doc.id, on: db).updatedAt == t2)
        }
    }

    @Test("a refused update throws UpdateAllFailed, not ValidationFailed, after updating some documents")
    func refusedUpdateThrowsUpdateAllFailed() async throws {
        try await withProbes { db async throws in
            try await Probe.insert([probe("a"), probe("b")], on: db)

            let query = Probe.where(.in(\.slug, ["a", "b"]))
            do {
                try await query.updateAll(.set(\.slug, to: "same"), on: db)
                Issue.record("updateAll onto one unique slug did not throw")
            } catch let error as UpdateAllFailed<Probe> {
                #expect(error.code == 11000)
                #expect(error.message.contains("E11000"))
                #expect(error.query.description.contains("slug"))
            } catch {
                Issue.record("expected UpdateAllFailed<Probe>, got \(type(of: error)): \(error)")
            }
            // Not atomic across documents: the first one stays updated.
            #expect(try await Probe.where(\.slug == "same").count(on: db) == 1)
        }
    }
}

import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `Query.deleteAll(force:on:)` against a real server (#506, ADR 0100). The
// suite is the only writer of `delete_all_probe` and drops it at the start
// and the end of every case. The indexes are never created, which is what
// lets a text search provoke a refusal by the server.

@Model("delete_all_probe")
private struct Probe {
    var id: ObjectID
    var slug: String
    var group: String

    static var indexes: [Index<Probe>] { [.text(\.slug)] }
}

private func withProbes(_ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async { try? await db.mongo[Probe.collection].drop() }
        await drop()
        do {
            try await Probe.insert(
                [("a0", "a"), ("a1", "a"), ("a2", "a"), ("b0", "b"), ("b1", "b")]
                    .map { Probe(id: ObjectID(), slug: $0.0, group: $0.1) }, on: db)
            try await body(db)
        } catch {
            await drop()
            throw error
        }
        await drop()
    }
}

private func slugs(on db: Database) async throws -> [String] {
    try await Query<Probe>().sort(\.slug).all(on: db).map(\.slug)
}

@Suite(
    "deleteAll integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct DeleteAllIntegrationTests {
    @Test("only the matches go, all of them, and the count is what the server removed")
    func deletesExactlyTheMatches() async throws {
        try await withProbes { db async throws in
            // The sort is accepted and ignored.
            let query = Probe.where(\.group == "a").sort(\.slug, .descending)
            #expect(try await query.deleteAll(on: db) == 3)
            #expect(try await slugs(on: db) == ["b0", "b1"])
            #expect(try await query.deleteAll(on: db) == 0)
            #expect(try await slugs(on: db) == ["b0", "b1"])
        }
    }

    @Test("two conditions both narrow the delete")
    func conditionsAndTogether() async throws {
        try await withProbes { db async throws in
            #expect(try await Probe.where(\.group == "a").where(\.slug == "a1").deleteAll(on: db) == 1)
            #expect(try await slugs(on: db) == ["a0", "a2", "b0", "b1"])
        }
    }

    @Test("an empty id list matches nothing: it is a condition, so nothing is refused")
    func emptyListDeletesNothing() async throws {
        try await withProbes { db async throws in
            #expect(try await Probe.where(.in(\.id, [])).deleteAll(on: db) == 0)
            #expect(try await slugs(on: db).count == 5)
        }
    }

    @Test("no conditions throws, names the model and collection, and deletes nothing")
    func noConditionsIsRefused() async throws {
        try await withProbes { db async throws in
            for query in [Query<Probe>(), Probe.where(), Query<Probe>().sort(\.slug)] {
                let error = await #expect(throws: DeleteAllRefused<Probe>.self) {
                    try await query.deleteAll(on: db)
                }
                #expect(
                    error?.description
                        == "deleteAll on Probe has no conditions and would delete every document in "
                        + "\"delete_all_probe\"; nothing was deleted. Add a condition with where(…), "
                        + "or pass force: true to delete them all.")
            }
            #expect(try await slugs(on: db).count == 5)
        }
    }

    @Test("force empties the collection")
    func forceDeletesEverything() async throws {
        try await withProbes { db async throws in
            #expect(try await Probe.where().deleteAll(force: true, on: db) == 5)
            #expect(try await slugs(on: db).isEmpty)
        }
    }

    @Test("force on a query with conditions still deletes only the matches")
    func forceKeepsTheConditions() async throws {
        try await withProbes { db async throws in
            #expect(try await Probe.where(\.group == "b").deleteAll(force: true, on: db) == 2)
            #expect(try await slugs(on: db) == ["a0", "a1", "a2"])
        }
    }

    @Test("a blank text search deletes nothing, forced or not")
    func blankSearchDeletesNothing() async throws {
        try await withProbes { db async throws in
            #expect(try await Query<Probe>().text("  ").deleteAll(on: db) == 0)
            #expect(try await Query<Probe>().text("  ").deleteAll(force: true, on: db) == 0)
            #expect(try await slugs(on: db).count == 5)
        }
    }

    @Test("a delete the server refuses throws DeleteAllFailed, not a count of 0")
    func serverRefusalThrows() async throws {
        try await withProbes { db async throws in
            // The model declares a text index and the server has none.
            let error = await #expect(throws: DeleteAllFailed<Probe>.self) {
                try await Query<Probe>().text("a0").deleteAll(on: db)
            }
            #expect(error?.code == 27)
            #expect(error?.description.hasPrefix("deleteAll on Probe failed for Query<Probe>(") == true)
            #expect(try await slugs(on: db).count == 5)
        }
    }

    @Test("a text search deletes only its matches once the index exists")
    func textSearchDeletesMatches() async throws {
        try await withProbes { db async throws in
            _ = try await IndexPreparer.prepare(models: [Probe.self], on: db, options: .init())
            #expect(try await Query<Probe>().text("a0").deleteAll(on: db) == 1)
            #expect(try await slugs(on: db) == ["a1", "a2", "b0", "b1"])
        }
    }

    // MARK: Traps, which fire before any command is sent

    @Test("deleteAll on a query with limit traps instead of deleting every match")
    func limitTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = try await Probe.where(\.group == "none").limit(1).deleteAll(on: db)
        }
        try expectSkipOrLimitMessage(result)
    }

    @Test("deleteAll on a query with skip traps before the no-conditions refusal")
    func skipTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = try? await Query<Probe>().skip(0).deleteAll(on: db)
        }
        try expectSkipOrLimitMessage(result)
    }

    @Test("force does not lift the limit trap")
    func forcedLimitTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = try await Probe.where(\.group == "none").limit(1).deleteAll(force: true, on: db)
        }
        try expectSkipOrLimitMessage(result)
    }

    /// A `precondition` message prints in debug builds only (ADR 0021).
    private func expectSkipOrLimitMessage(_ result: ExitTest.Result?) throws {
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Probe: deleteAll cannot honour skip or limit"))
        #else
            _ = result
        #endif
    }
}

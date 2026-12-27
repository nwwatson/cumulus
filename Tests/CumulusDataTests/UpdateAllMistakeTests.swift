import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// The mistakes in `updateAll` and `batches` that compile (#295, #697, ADR
// 0046, ADR 0112), each reached through the public call an app would write.
// Every one throws before any command is sent. The suite is the only writer of
// `update_all_trap_probe` and drops it around every case.

@Embedded
private struct Glaze {
    var colour = "clear"
    var finish = "gloss"
}

@Model("update_all_trap_probe")
private struct Vase {
    var id: ObjectID
    var height: Int
    var glaze: Glaze
    var marks: [String]
}

/// Runs `body` against a collection holding one vase, and checks that it throws
/// an `InvalidQuery` whose description starts with `message` and leaves the
/// vase as it was.
private func expectRefused(_ message: String, _ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async { try? await db.mongo[Vase.collection].drop() }
        await drop()
        do {
            let vase = Vase(id: ObjectID(), height: 5, glaze: Glaze(), marks: ["a"])
            try await vase.insert(on: db)
            let error = await #expect(throws: InvalidQuery<Vase>.self) { try await body(db) }
            #expect(error?.description.hasPrefix(message) == true)
            let stored = try await Vase.all(on: db)
            #expect(stored.map(\.id) == [vase.id])
            #expect(stored.map(\.height) == [5])
            #expect(stored.map(\.marks) == [["a"]])
        } catch {
            await drop()
            throw error
        }
        await drop()
    }
}

@Suite(
    "updateAll and batches mistakes", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct UpdateAllMistakeTests {
    @Test("updateAll on a query with limit throws instead of updating every match")
    func updateAllWithLimitThrows() async throws {
        try await expectRefused("Vase: updateAll cannot honour skip or limit") { db in
            _ = try await Vase.where(\.height > 0).limit(1).updateAll(.set(\.height, to: 1), on: db)
        }
    }

    @Test("updateAll on a query with skip throws")
    func updateAllWithSkipThrows() async throws {
        try await expectRefused("Vase: updateAll cannot honour skip or limit") { db in
            _ = try await Vase.where(\.height > 0).skip(1).updateAll(.set(\.height, to: 1), on: db)
        }
    }

    @Test("batches on a query with limit throws")
    func batchesWithLimitThrows() async throws {
        try await expectRefused("Vase: batches cannot honour skip or limit") { db in
            for try await _ in Vase.where(\.height > 0).limit(10).batches(of: 5, on: db) {}
        }
    }

    @Test("batches of size 0 throws")
    func batchesOfZeroThrows() async throws {
        try await expectRefused("Vase: batches(of:) needs a positive size, got 0") { db in
            for try await _ in Query<Vase>().batches(of: 0, on: db) {}
        }
    }

    @Test("setting \\.id throws before Mongo refuses it")
    func settingIDThrows() async throws {
        try await expectRefused("Vase: updateAll cannot change `_id`") { db in
            _ = try await Query<Vase>().updateAll(.set(\.id, to: ObjectID()), on: db)
        }
    }

    @Test("changing a path and its own sub-path in one call throws")
    func overlappingPathsThrows() async throws {
        try await expectRefused("Vase: updateAll changes `glaze` and `glaze.colour` in one call") { db in
            _ = try await Query<Vase>().updateAll(
                .set(\.glaze, to: Glaze()), .set(\.glaze.colour, to: "blue"), on: db)
        }
    }

    @Test("the same path twice in one call throws")
    func repeatedPathThrows() async throws {
        try await expectRefused("Vase: updateAll changes `height` and `height` in one call") { db in
            _ = try await Query<Vase>().updateAll(.set(\.height, to: 1), .set(\.height, to: 2), on: db)
        }
    }

    @Test("adding and pulling on one array in one call throws (ADR 0054 §1)")
    func arrayChangesOnOnePathThrows() async throws {
        try await expectRefused("Vase: updateAll changes `marks` and `marks` in one call") { db in
            _ = try await Query<Vase>().updateAll(.addToSet(\.marks, "a"), .pull(\.marks, "b"), on: db)
        }
    }

    @Test("incrementing and setting one path in one call throws (ADR 0066 §2)")
    func incrementAndSetOnOnePathThrows() async throws {
        try await expectRefused("Vase: updateAll changes `height` and `height` in one call") { db in
            _ = try await Query<Vase>().updateAll(.increment(\.height, by: 1), .set(\.height, to: 0), on: db)
        }
    }

    /// Unlike `set` with `increment`, Mongo would not refuse this pair: the
    /// last amount would silently win in the one `$inc` document.
    @Test("two increments of one path in one call throw (ADR 0066 §2)")
    func twoIncrementsOnOnePathThrows() async throws {
        try await expectRefused("Vase: updateAll changes `height` and `height` in one call") { db in
            _ = try await Query<Vase>().updateAll(
                .increment(\.height, by: 1), .increment(\.height, by: 2), on: db)
        }
    }
}

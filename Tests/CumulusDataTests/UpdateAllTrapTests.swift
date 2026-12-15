import CumulusTesting
import Foundation
import Testing

@testable import CumulusData

// The programmer-error traps of `updateAll` and `batches` (#295, ADR 0046
// §1–§3), each reached through the public call an app would write. Every
// trap fires before any command is sent, but the calls take a `Database`, so
// the child process connects to `CUMULUS_TEST_MONGO_URL` first and the suite
// skips without Mongo. A `precondition` message prints in debug builds only
// (ADR 0021), so the stderr assertion is a debug-configuration pin; the exit
// itself is unconditional.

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

private func expectMessage(_ result: ExitTest.Result?, _ fragment: String) throws {
    #if DEBUG
        let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
        #expect(stderr.contains(fragment))
    #else
        _ = result
    #endif
}

@Suite(
    "updateAll and batches traps",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct UpdateAllTrapTests {
    @Test("updateAll on a query with limit traps instead of updating every match")
    func updateAllWithLimitTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = try await Vase.where(\.height > 0).limit(1).updateAll(.set(\.height, to: 1), on: db)
        }
        try expectMessage(result, "Vase: updateAll cannot honour skip or limit")
    }

    @Test("updateAll on a query with skip traps")
    func updateAllWithSkipTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = try await Vase.where(\.height > 0).skip(1).updateAll(.set(\.height, to: 1), on: db)
        }
        try expectMessage(result, "Vase: updateAll cannot honour skip or limit")
    }

    @Test("batches on a query with limit traps")
    func batchesWithLimitTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = Vase.where(\.height > 0).limit(10).batches(of: 5, on: db)
        }
        try expectMessage(result, "Vase: batches cannot honour skip or limit")
    }

    @Test("batches of size 0 traps")
    func batchesOfZeroTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = Query<Vase>().batches(of: 0, on: db)
        }
        try expectMessage(result, "Vase: batches(of:) needs a positive size, got 0")
    }

    @Test("setting \\.id traps before Mongo refuses it")
    func settingIDTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = try await Query<Vase>().updateAll(.set(\.id, to: ObjectID()), on: db)
        }
        try expectMessage(result, "Vase: updateAll cannot change `_id`")
    }

    @Test("changing a path and its own sub-path in one call traps")
    func overlappingPathsTrap() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = try await Query<Vase>().updateAll(
                .set(\.glaze, to: Glaze()), .set(\.glaze.colour, to: "blue"), on: db)
        }
        try expectMessage(result, "Vase: updateAll changes `glaze` and `glaze.colour` in one call")
    }

    @Test("the same path twice in one call traps")
    func repeatedPathTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = try await Query<Vase>().updateAll(.set(\.height, to: 1), .set(\.height, to: 2), on: db)
        }
        try expectMessage(result, "Vase: updateAll changes `height` and `height` in one call")
    }

    @Test("adding and pulling on one array in one call traps (ADR 0054 §1)")
    func arrayChangesOnOnePathTrap() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = try await Query<Vase>().updateAll(.addToSet(\.marks, "a"), .pull(\.marks, "b"), on: db)
        }
        try expectMessage(result, "Vase: updateAll changes `marks` and `marks` in one call")
    }

    @Test("incrementing and setting one path in one call traps (ADR 0066 §2)")
    func incrementAndSetOnOnePathTrap() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = try await Query<Vase>().updateAll(.increment(\.height, by: 1), .set(\.height, to: 0), on: db)
        }
        try expectMessage(result, "Vase: updateAll changes `height` and `height` in one call")
    }

    /// Unlike `set` with `increment`, Mongo would not refuse this pair: the
    /// last amount would silently win in the one `$inc` document.
    @Test("two increments of one path in one call trap (ADR 0066 §2)")
    func twoIncrementsOnOnePathTrap() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = try await Query<Vase>().updateAll(
                .increment(\.height, by: 1), .increment(\.height, by: 2), on: db)
        }
        try expectMessage(result, "Vase: updateAll changes `height` and `height` in one call")
    }
}

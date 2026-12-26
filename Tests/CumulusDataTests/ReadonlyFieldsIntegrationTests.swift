import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `readonlyFields` against a real server (#366, ADR 0061): `save` replaces
// the document but leaves each readonly field as stored, so a conditional
// `updateAll` claim survives a save of a copy read before it. A KeyPath
// `save` cannot honour is caught at boot and by `db prepare` (#376, ADR
// 0062). The suite is the only writer of `readonly_probe` and drops it at the
// start and the end of every case.

@Model("readonly_probe")
private struct Claimable: Equatable {
    var id: ObjectID
    var title: String
    var slug: String
    var note: String?
    var claimedAt: Date?
    var count: Int = 0
    var updatedAt: Date

    static var indexes: [Index<Claimable>] { [Index(\.slug, unique: true)] }
    static var readonlyFields: [PartialKeyPath<Claimable>] { [\.claimedAt, \.count] }
}

private let t0 = Date(timeIntervalSince1970: 1_700_000_000)
private let t1 = Date(timeIntervalSince1970: 1_700_000_100)

private func withClaimables(_ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async { try? await db.mongo[Claimable.collection].drop() }
        await drop()
        do {
            _ = try await IndexPreparer.prepare(models: [Claimable.self], on: db, options: .init())
            try await body(db)
        } catch {
            await drop()
            throw error
        }
        await drop()
    }
}

private func claimable(_ slug: String) -> Claimable {
    Claimable(id: ObjectID(), title: "Title \(slug)", slug: slug, updatedAt: t0)
}

@Suite(
    "Readonly fields integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct ReadonlyFieldsIntegrationTests {
    @Test("a save of a copy read before a claim leaves the claim and writes everything else")
    func staleSaveKeepsTheClaim() async throws {
        try await withClaimables { db async throws in
            var post = claimable("a")
            try await post.create(on: db)
            var stale = try await Claimable.find(\.id, post.id, on: db)

            let claimed = try await Claimable.where(\.id == post.id, \.claimedAt == nil)
                .updateAll(.set(\.claimedAt, to: t1), .set(\.count, to: 3), on: db)
            #expect(claimed == 1)

            stale.title = "Edited"
            try await stale.save(on: db.withClock { t1 })
            #expect(stale.claimedAt == nil)  // the value keeps what it carried

            let stored = try await Claimable.find(\.id, post.id, on: db)
            #expect(stored.claimedAt == t1)
            #expect(stored.count == 3)
            #expect(stored.title == "Edited")
            #expect(stored.updatedAt == t1)
            // A second claim finds the field taken.
            #expect(
                try await Claimable.where(\.id == post.id, \.claimedAt == nil)
                    .updateAll(.set(\.claimedAt, to: t0), on: db) == 0)
        }
    }

    @Test("a save of a copy read before an increment keeps the count (ADR 0066 §3)")
    func saveAfterIncrementKeepsCount() async throws {
        try await withClaimables { db async throws in
            var post = claimable("inc")
            try await post.create(on: db)
            var stale = try await Claimable.find(\.id, post.id, on: db)
            let byID = Claimable.where(\.id == post.id)

            for _ in 0..<3 {
                #expect(try await byID.updateAll(.increment(\.count, by: 1), on: db) == 1)
            }

            stale.title = "Edited"
            try await stale.save(on: db)
            #expect(stale.count == 0)  // the value keeps what it carried

            let stored = try await Claimable.find(\.id, post.id, on: db)
            #expect(stored.count == 3)
            #expect(stored.title == "Edited")

            #expect(try await byID.updateAll(.increment(\.count, by: 1), on: db) == 1)
            #expect(try await Claimable.find(\.id, post.id, on: db).count == 4)
        }
    }

    @Test("create writes a readonly field; save never does, even when the value carries one")
    func createWritesSaveDoesNot() async throws {
        try await withClaimables { db async throws in
            var post = claimable("b")
            post.claimedAt = t0
            try await post.create(on: db)
            #expect(try await Claimable.find(\.id, post.id, on: db).claimedAt == t0)

            post.claimedAt = t1
            post.count = 9
            try await post.save(on: db)
            let stored = try await Claimable.find(\.id, post.id, on: db)
            #expect(stored.claimedAt == t0)
            #expect(stored.count == 0)
        }
    }

    @Test("a readonly field that was never stored stays absent")
    func absentStaysAbsent() async throws {
        try await withClaimables { db async throws in
            var post = claimable("c")
            try await post.create(on: db)
            post.claimedAt = t1
            try await post.save(on: db)
            let raw = try #require(try await db.mongo[Claimable.collection].findOne(["_id": post.id]))
            #expect(raw["claimedAt"] == nil)
        }
    }

    @Test("the rest is still a replacement: nil optionals and undeclared keys are removed")
    func replaceSemanticsKept() async throws {
        try await withClaimables { db async throws in
            var post = claimable("d")
            post.note = "old"
            try await post.create(on: db)
            _ = try await db.mongo[Claimable.collection].updateOne(
                where: ["_id": post.id], to: ["$set": ["legacy": 1] as Document])

            post.note = nil
            try await post.save(on: db)
            let raw = try #require(try await db.mongo[Claimable.collection].findOne(["_id": post.id]))
            #expect(raw["note"] == nil)
            #expect(raw["legacy"] == nil)
            #expect(raw["count"] as? Int == 0)
        }
    }

    @Test("a string that starts with $ is written as text, not read as a field path")
    func dollarStringsAreLiteral() async throws {
        try await withClaimables { db async throws in
            var post = claimable("e")
            try await post.create(on: db)
            post.title = "$claimedAt"
            post.note = "$$ROOT"
            try await post.save(on: db)
            let stored = try await Claimable.find(\.id, post.id, on: db)
            #expect(stored.title == "$claimedAt")
            #expect(stored.note == "$$ROOT")
        }
    }

    @Test("a missing document still throws ModelNotFound and a taken key still fails validation")
    func errorsUnchanged() async throws {
        try await withClaimables { db async throws in
            var ghost = claimable("ghost")
            await #expect(throws: ModelNotFound<Claimable>.self) { try await ghost.save(on: db) }
            #expect(try await Claimable.count(on: db) == 0)

            var first = claimable("taken")
            try await first.create(on: db)
            var second = claimable("free")
            try await second.create(on: db)
            second.slug = "taken"
            let failure = await #expect(throws: ValidationFailed<Claimable>.self) {
                try await second.save(on: db)
            }
            #expect(failure?.errors[\.slug] == ["has already been taken"])
        }
    }

    @Test("db prepare throws on a bad readonlyFields before it touches the server")
    func prepareThrowsBeforeTouchingTheServer() async throws {
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)
            func drop() async { try? await db.mongo[Claimable.collection].drop() }
            await drop()
            let error = await #expect(throws: InvalidReadonlyFields.self) {
                _ = try await IndexPreparer.prepare(
                    models: [Claimable.self, Kiln.self], on: db, options: .init())
            }
            #expect(error?.message.hasPrefix("Kiln.readonlyFields: ") == true)
            #expect(error?.description == error?.message)
            // The valid model listed first was not prepared.
            #expect(try await IndexPreparer.listedIndexes(of: Claimable.collection, on: db) == nil)
            await drop()
        }
    }

    @Test("a save that changes nothing on the pipeline path succeeds")
    func unchangedSaveSucceeds() async throws {
        try await withClaimables { db async throws in
            let atT0 = db.withClock { t0 }
            var post = claimable("f")
            try await post.create(on: atT0)
            // This first save does modify: `$mergeObjects` moves the readonly
            // fields to the end of the document.
            try await post.save(on: atT0)

            // The witness: the same replacement now matches one document and
            // modifies none, so the next save is an unchanged one.
            let witness = try await db.mongo[Claimable.collection].updateOne(
                where: ["_id": post.id],
                to: try Claimable.replacementKeeping(["claimedAt", "count"], of: post))
            #expect(witness.updatableCount == 1)
            #expect(witness.updatedCount == 0)

            try await post.save(on: atT0)
        }
    }
}

@Embedded
private struct Glaze {
    var colour = "clear"
}

@Model("readonly_trap_probe")
private struct Kiln {
    var id: ObjectID
    var glaze: Glaze

    static var readonlyFields: [PartialKeyPath<Kiln>] { [\.glaze, \.glaze.colour] }
}

@Model("readonly_nested_probe")
private struct Oven {
    var id: ObjectID
    var glaze: Glaze

    static var readonlyFields: [PartialKeyPath<Oven>] { [\.glaze.colour] }
}

@Model("readonly_id_probe")
private struct Shelf {
    var id: ObjectID

    static var readonlyFields: [PartialKeyPath<Shelf>] { [\.id] }
}

@Model("readonly_computed_probe")
private struct Rack {
    var id: ObjectID
    var tags: [String]
    var size: Int { tags.count }

    static var readonlyFields: [PartialKeyPath<Rack>] { [\.size] }
}

// The trap fires in every configuration; the message prints in debug builds
// only (ADR 0021), so the stderr assertion is a debug-configuration pin.
@Suite("readonlyFields traps")
struct ReadonlyFieldsTrapTests {
    /// The KeyPath's own rendering is never asserted: a computed component
    /// prints `\Rack.size` on macOS and `<computed 0x…>` on Linux.
    @Test("readonlyFieldsProblem names the model and readonlyFields, without trapping")
    func problems() throws {
        let kiln = try #require(Kiln.readonlyFieldsProblem)
        #expect(kiln.hasPrefix("Kiln.readonlyFields: "))
        #expect(kiln.contains("is glaze.colour, which overlaps glaze"))
        let shelf = try #require(Shelf.readonlyFieldsProblem)
        #expect(shelf.hasPrefix("Shelf.readonlyFields: "))
        #expect(shelf.contains("is _id, which save never changes"))
        let rack = try #require(Rack.readonlyFieldsProblem)
        #expect(rack.hasPrefix("Rack.readonlyFields: "))
        #expect(rack.contains("is not a stored field of"))
        #expect(Claimable.readonlyFieldsProblem == nil)
        // A path inside an embedded value is one `save` can keep (ADR 0094).
        #expect(Oven.readonlyFieldsProblem == nil)
        #expect(Oven.readonlyFieldNames == ["glaze.colour"])
    }

    @Test("a field listed beside the embedded value it lies in traps")
    func overlappingPathTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Kiln.readonlyFieldNames
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Kiln.readonlyFields: "))
            #expect(stderr.contains("is glaze.colour, which overlaps glaze"))
        #else
            _ = result
        #endif
    }

    @Test("a computed property traps, naming the model and readonlyFields")
    func computedPathTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Rack.readonlyFieldNames
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Rack.readonlyFields: "))
        #else
            _ = result
        #endif
    }

    @Test("registering a model with a bad readonlyFields stops the app")
    func registeringTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            try await withApp { app in
                app.cumulus.models = [Rack.self]
            }
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Rack.readonlyFields: "))
        #else
            _ = result
        #endif
    }

    @Test("registering a framework model with a bad readonlyFields stops the app")
    func registeringAFrameworkModelTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            try await withApp { app in
                app.cumulus.registerFrameworkModel(Kiln.self)
            }
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Kiln.readonlyFields: "))
        #else
            _ = result
        #endif
    }

    @Test("the id traps")
    func idTraps() async throws {
        await #expect(processExitsWith: .failure) {
            _ = Shelf.readonlyFieldNames
        }
    }
}

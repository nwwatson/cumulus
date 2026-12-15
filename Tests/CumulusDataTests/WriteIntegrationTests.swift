import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `create(on:)`, `save(on:)` and `delete(on:)` against a real server (#203,
// ADR 0026). The suite is the only writer of `write_probe` and
// `write_bare_probe` and drops both at the start and the end of every case.
// Time is mostly pinned with `Database.withClock` to whole seconds, so
// stamps compare exactly and nothing sleeps; the real-clock case relies on
// the write path snapping to a millisecond BSON round-trips.

@Model("write_probe")
private struct Probe: Equatable {
    var id: ObjectID
    var title: String
    var slug: String
    var note: String?
    var createdAt: Date
    var updatedAt: Date

    static var indexes: [Index<Probe>] { [Index(\.slug, unique: true)] }
}

@Model("write_bare_probe")
private struct Bare: Equatable {
    var id: ObjectID
    var title: String
    var position: Int
}

private let given = Date(timeIntervalSince1970: 1_500_000_000)
private let t1 = Date(timeIntervalSince1970: 1_700_000_000)
private let t2 = Date(timeIntervalSince1970: 1_700_000_100)

private func withProbes(_ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async {
            try? await db.mongo[Probe.collection].drop()
            try? await db.mongo[Bare.collection].drop()
        }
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

private func probe(_ slug: String, note: String? = nil) -> Probe {
    Probe(
        id: ObjectID(), title: "Title \(slug)", slug: slug, note: note, createdAt: given, updatedAt: given)
}

@Suite(
    "Write integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct WriteIntegrationTests {
    @Test("create inserts and stamps both timestamps, overwriting the given ones")
    func createInsertsAndStamps() async throws {
        try await withProbes { db async throws in
            var post = probe("a")
            try await post.create(on: db.withClock { t1 })
            #expect(post.createdAt == t1)
            #expect(post.updatedAt == t1)
            #expect(try await Probe.find(\.id, post.id, on: db) == post)
            #expect(try await Probe.count(on: db) == 1)
        }
    }

    @Test("save after insert stamps updatedAt, keeps createdAt, stores the edit")
    func insertThenSaveThenReload() async throws {
        try await withProbes { db async throws in
            var post = probe("a")
            try await post.create(on: db.withClock { t1 })
            post.title = "Edited"
            try await post.save(on: db.withClock { t2 })
            #expect(post.createdAt == t1)
            #expect(post.updatedAt == t2)
            let stored = try await Probe.find(\.id, post.id, on: db)
            #expect(stored == post)
            #expect(stored.title == "Edited")
            #expect(try await Probe.count(on: db) == 1)
        }
    }

    @Test("save replaces the whole document: a nil optional's key is removed")
    func saveReplacesTheWholeDocument() async throws {
        try await withProbes { db async throws in
            var post = probe("a", note: "remove me")
            try await post.create(on: db.withClock { t1 })
            let before = try #require(try await db.mongo[Probe.collection].findOne(["_id": post.id]))
            #expect(before.keys.contains("note"))

            post.note = nil
            try await post.save(on: db.withClock { t2 })
            let after = try #require(try await db.mongo[Probe.collection].findOne(["_id": post.id]))
            #expect(!after.keys.contains("note"))
            #expect(try await Probe.find(\.id, post.id, on: db) == post)
        }
    }

    @Test("saving an unchanged model succeeds (matched one, modified none)")
    func savingUnchangedSucceeds() async throws {
        try await withProbes { db async throws in
            let pinned = db.withClock { t1 }
            var post = probe("a")
            try await post.create(on: pinned)
            try await post.save(on: pinned)
            try await post.save(on: pinned)
            #expect(try await Probe.find(\.id, post.id, on: db) == post)
        }
    }

    @Test("save of an _id that is not stored throws ModelNotFound and never upserts")
    func saveOfMissingIDThrowsModelNotFound() async throws {
        try await withProbes { db async throws in
            let original = probe("never-created")
            var post = original
            let error = await #expect(throws: ModelNotFound<Probe>.self) {
                try await post.save(on: db.withClock { t2 })
            }
            #expect(error?.filter.contains(original.id.hexString) == true)
            #expect(error?.status == .notFound)
            #expect(try await Probe.count(on: db) == 0)
            #expect(post == original)
        }
    }

    @Test("save of a document deleted since it was read throws ModelNotFound")
    func saveAfterDeleteThrowsModelNotFound() async throws {
        try await withProbes { db async throws in
            var post = probe("a")
            try await post.create(on: db.withClock { t1 })
            try await post.delete(on: db)
            await #expect(throws: ModelNotFound<Probe>.self) {
                try await post.save(on: db.withClock { t2 })
            }
            #expect(try await Probe.count(on: db) == 0)
        }
    }

    @Test("a duplicate unique key on save throws ValidationFailed, value untouched")
    func duplicateKeyOnSaveThrowsValidationFailed() async throws {
        try await withProbes { db async throws in
            var first = probe("taken")
            try await first.create(on: db.withClock { t1 })
            var second = probe("free")
            try await second.create(on: db.withClock { t1 })

            second.slug = "taken"
            let edited = second
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await second.save(on: db.withClock { t2 })
            }
            #expect(error?.errors.fullMessages == ["Slug has already been taken"])
            #expect(second == edited)
            #expect(second.updatedAt == t1)
            #expect(try await Probe.find(\.id, second.id, on: db).slug == "free")
        }
    }

    @Test("a duplicate unique key on create throws ValidationFailed, timestamps untouched")
    func duplicateKeyOnCreateThrowsValidationFailed() async throws {
        try await withProbes { db async throws in
            var first = probe("taken")
            try await first.create(on: db.withClock { t1 })

            let original = probe("taken")
            var second = original
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await second.create(on: db.withClock { t2 })
            }
            #expect(error?.errors.fullMessages == ["Slug has already been taken"])
            #expect(second == original)
            #expect(second.createdAt == given)
            #expect(second.updatedAt == given)
            #expect(try await Probe.count(on: db) == 1)
        }
    }

    @Test("delete removes exactly one document")
    func deleteRemovesExactlyOne() async throws {
        try await withProbes { db async throws in
            var gone = probe("gone")
            try await gone.create(on: db.withClock { t1 })
            var kept = probe("kept")
            try await kept.create(on: db.withClock { t1 })

            #expect(try await gone.delete(on: db) == true)
            #expect(try await Probe.count(on: db) == 1)
            #expect(try await Probe.find(\.id, kept.id, on: db) == kept)
        }
    }

    @Test("deleting a missing document is silent and reports false, twice in a row")
    func deleteOfMissingIsSilent() async throws {
        try await withProbes { db async throws in
            let never = probe("never")
            #expect(try await never.delete(on: db) == false)
            #expect(try await never.delete(on: db) == false)

            var once = probe("once")
            try await once.create(on: db.withClock { t1 })
            #expect(try await once.delete(on: db) == true)
            #expect(try await once.delete(on: db) == false)
            #expect(try await Probe.count(on: db) == 0)
        }
    }

    @Test("of concurrent deletes of one document on separate connections, exactly one reports a removal")
    func concurrentDeletesReportOneRemoval() async throws {
        try await withProbes { db async throws in
            // Each `Database` is its own connection. Deletes sent down one
            // shared connection are served in order, which would not race on
            // the server (ADR 0067 §1).
            var racers: [Database] = []
            do {
                for _ in 0..<8 { racers.append(try await TestDatabase.connect(to: TestDatabase.url)) }
            } catch {
                for racer in racers { await racer.close() }
                throw error
            }
            let connections = racers
            do {
                for index in 0..<32 {
                    var doc = probe("race-\(index)")
                    try await doc.create(on: db.withClock { t1 })
                    let stored = doc

                    let removals = try await withThrowingTaskGroup(of: Bool.self) { group in
                        for connection in connections {
                            group.addTask { try await stored.delete(on: connection) }
                        }
                        var removals = 0
                        for try await removed in group where removed { removals += 1 }
                        return removals
                    }
                    #expect(removals == 1, "document \(index)")
                }
            } catch {
                for connection in connections { await connection.close() }
                throw error
            }
            for connection in connections { await connection.close() }
            #expect(try await Probe.count(on: db) == 0)
        }
    }

    @Test("a model without timestamps creates and saves unchanged but for the edit")
    func modelWithoutTimestamps() async throws {
        try await withProbes { db async throws in
            var bare = Bare(id: ObjectID(), title: "Bare", position: 3)
            let created = bare
            try await bare.create(on: db.withClock { t1 })
            #expect(bare == created)
            #expect(try await Bare.find(\.id, bare.id, on: db) == created)

            bare.title = "Edited"
            let edited = bare
            try await bare.save(on: db.withClock { t2 })
            #expect(bare == edited)
            let stored = try await Bare.find(\.id, bare.id, on: db)
            #expect(stored == edited)
            #expect(stored.position == 3)
        }
    }

    @Test("with the real clock, create and save leave a value equal to its reload")
    func realClockStampsReloadEqual() async throws {
        try await withProbes { db async throws in
            for index in 0..<50 {
                var post = probe("real-\(index)")
                try await post.create(on: db)
                #expect(try await Probe.find(\.id, post.id, on: db) == post)
                post.title = "Edited \(index)"
                try await post.save(on: db)
                #expect(try await Probe.find(\.id, post.id, on: db) == post)
            }
        }
    }

    @Test("a clock instant BSON truncates a millisecond low still reloads equal")
    func truncatingInstantReloadsEqual() async throws {
        try await withProbes { db async throws in
            // Encodes as ...002 when written verbatim (plan Amendment 2's probe).
            let instant = Date(timeIntervalSince1970: Double(2_147_484_648_003) / 1000)
            var post = probe("a")
            try await post.create(on: db.withClock { instant })
            #expect(post.createdAt <= instant)
            #expect(try await Probe.find(\.id, post.id, on: db) == post)
        }
    }

    @Test("insert and firstOrInsert write the caller's timestamps, never the clock's")
    func insertAndFirstOrInsertStampNothing() async throws {
        try await withProbes { db async throws in
            let t0 = Date(timeIntervalSince1970: 1_600_000_000)
            let pinned = db.withClock { t2 }

            let inserted = Probe(
                id: ObjectID(), title: "Inserted", slug: "inserted", createdAt: t0, updatedAt: t1)
            try await inserted.insert(on: pinned)
            let storedInsert = try await Probe.find(\.id, inserted.id, on: db)
            #expect(storedInsert.createdAt == t0)
            #expect(storedInsert.updatedAt == t1)
            #expect(storedInsert == inserted)

            let made = try await Probe.where(\.slug == "seeded").firstOrInsert(on: pinned) {
                Probe(id: ObjectID(), title: "Seeded", slug: "seeded", createdAt: given, updatedAt: t0)
            }
            #expect(made.createdAt == given)
            #expect(made.updatedAt == t0)
            let storedSeed = try await Probe.find(\.id, made.id, on: db)
            #expect(storedSeed.createdAt == given)
            #expect(storedSeed.updatedAt == t0)
            #expect(storedSeed == made)
        }
    }

    @Test("withClock shares the connection")
    func withClockSharesTheConnection() async throws {
        try await withProbes { db async throws in
            #expect(db.withClock { t1 }.mongo === db.mongo)
            #expect(db.withClock { t1 }.clock() == t1)
        }
    }
}

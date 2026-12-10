import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// Case-insensitive uniqueness against a real server (#353, ADR 0056): the
// collation-backed index `db prepare` creates and compares, and
// `.unique(_:caseSensitive: false)`. Each case owns its collection, is its
// only writer, and drops it at the start and the end.

@Model("ci_unique_label")
private struct Label {
    var id: ObjectID
    var name: String

    static var indexes: [Index<Label>] { [Index(\.name, unique: true, caseInsensitive: true)] }
    static var validations: [ValidationRule<Label>] { [.unique(\.name, caseSensitive: false)] }
}

@Model("ci_unique_prepared")
private struct Prepared {
    var id: ObjectID
    var name: String

    static var indexes: [Index<Prepared>] { [Index(\.name, unique: true, caseInsensitive: true)] }
}

// The index alone, no rule: what a race between two writers reaches.
@Model("ci_unique_index_only")
private struct IndexOnly {
    var id: ObjectID
    var name: String

    static var indexes: [Index<IndexOnly>] { [Index(\.name, unique: true, caseInsensitive: true)] }
}

@Model("ci_unique_conflict")
private struct Conflicting {
    var id: ObjectID
    var name: String

    static var indexes: [Index<Conflicting>] { [Index(\.name, unique: true, caseInsensitive: true)] }
}

@Model("ci_unique_colliding")
private struct Colliding {
    var id: ObjectID
    var name: String

    static var indexes: [Index<Colliding>] { [Index(\.name, unique: true, caseInsensitive: true)] }
}

private func withCollection(_ collection: String, _ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        try? await db.mongo[collection].drop()
        do {
            try await body(db)
        } catch {
            try? await db.mongo[collection].drop()
            throw error
        }
        try? await db.mongo[collection].drop()
    }
}

@Suite(
    "case-insensitive uniqueness integration",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct CaseInsensitiveUniqueIntegrationTests {
    @Test("db prepare creates the index with the collation; a second run does nothing")
    func prepareCreatesTheCollationIndex() async throws {
        try await withCollection(Prepared.collection) { db in
            let report = try await IndexPreparer.prepare(models: [Prepared.self], on: db, options: .init())
            #expect(
                report.lines(check: false).contains(
                    "create     ci_unique_prepared.name_1  { name: 1 } unique case-insensitive"))

            let listed = try #require(try await IndexPreparer.listedIndexes(of: Prepared.collection, on: db))
            let name = try #require(listed.first { $0.index.name == "name_1" })
            #expect(name.index.caseInsensitive)
            #expect(name.index.options == [])
            let collation = try #require(name.document["collation"] as? Document)
            #expect(collation["locale"] as? String == "en")
            #expect((collation["strength"] as? Int32).map(Int.init) ?? collation["strength"] as? Int == 2)

            let second = try await IndexPreparer.prepare(models: [Prepared.self], on: db, options: .init())
            #expect(second.lines(check: false) == ["nothing to do"])
        }
    }

    @Test("a plain unique index under the same name is a conflict; --force replaces it")
    func plainIndexIsAConflict() async throws {
        try await withCollection(Conflicting.collection) { db in
            try await db.mongo[Conflicting.collection].createIndex(named: "name_1", keys: ["name": 1])

            let report = try await IndexPreparer.prepare(models: [Conflicting.self], on: db, options: .init())
            #expect(
                report.lines(check: false).contains(
                    "conflict   ci_unique_conflict.name_1  declared { name: 1 } unique case-insensitive, live { name: 1 }"
                ))
            #expect(report.exitStatus(check: false) == 1)

            let forced = try await IndexPreparer.prepare(
                models: [Conflicting.self], on: db, options: .init(force: true))
            #expect(forced.exitStatus(check: false) == 0, "\(forced.lines(check: false))")
            let live = try #require(try await IndexPreparer.liveIndexes(of: Conflicting.collection, on: db))
            #expect(live.first { $0.name == "name_1" }?.caseInsensitive == true)
        }
    }

    @Test("--force refuses to replace when stored names already collide in another case")
    func forceProofRefusesCollidingData() async throws {
        try await withCollection(Colliding.collection) { db in
            try await db.mongo[Colliding.collection].createIndex(named: "name_1", keys: ["name": 1])
            try await Colliding.insert(
                [Colliding(id: ObjectID(), name: "VIP"), Colliding(id: ObjectID(), name: "vip")], on: db)

            let forced = try await IndexPreparer.prepare(
                models: [Colliding.self], on: db, options: .init(force: true))
            #expect(forced.exitStatus(check: false) == 1, "\(forced.lines(check: false))")
            // The plain index is still the live one.
            let live = try #require(try await IndexPreparer.liveIndexes(of: Colliding.collection, on: db))
            #expect(live.first { $0.name == "name_1" }?.caseInsensitive == false)
        }
    }

    @Test("the rule refuses a name taken in another case and keeps the stored case")
    func caseInsensitiveUniqueRuleRefusesAnotherCase() async throws {
        try await withCollection(Label.collection) { db in
            _ = try await IndexPreparer.prepare(models: [Label.self], on: db, options: .init())
            var vip = Label(id: ObjectID(), name: "VIP")
            try await vip.create(on: db)

            var lower = Label(id: ObjectID(), name: "vip")
            let error = await #expect(throws: ValidationFailed<Label>.self) { try await lower.create(on: db) }
            #expect(error?.errors[\.name] == ["has already been taken"])

            // Accents still differ; the document itself saves unchanged.
            var accented = Label(id: ObjectID(), name: "VÎP")
            try await accented.create(on: db)
            try await vip.save(on: db)
            #expect(try await Label.find(\.id, vip.id, on: db).name == "VIP")
        }
    }

    @Test("the index refuses a name taken in another case, as a field error on the name")
    func caseInsensitiveIndexRefusesAnotherCase() async throws {
        try await withCollection(IndexOnly.collection) { db in
            _ = try await IndexPreparer.prepare(models: [IndexOnly.self], on: db, options: .init())
            var vip = IndexOnly(id: ObjectID(), name: "VIP")
            try await vip.create(on: db)

            var lower = IndexOnly(id: ObjectID(), name: "Vip")
            let error = await #expect(throws: ValidationFailed<IndexOnly>.self) {
                try await lower.create(on: db)
            }
            #expect(error?.errors[\.name] == ["has already been taken"])
        }
    }
}

import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `db prepare` against a real server (#106, ADR 0013 §8). Every case owns
// its own model and collection (`index_*`), is its only writer, drops it at
// the start and the end, and asserts through `listIndexes` — the oracle the
// issue names — so cases run in parallel without sharing state.

@Model("index_create")
private struct Created {
    var id: ObjectID
    var slug: String
    var status: String
    var publishedAt: Date?
    var categoryID: ObjectID?

    static var indexes: [Index<Created>] {
        [Index(\.slug, unique: true), Index(\.status, \.publishedAt), Index(\.categoryID, sparse: true)]
    }
}

@Model("index_idempotent")
private struct Idempotent {
    var id: ObjectID
    var slug: String
    var status: String
    var publishedAt: Date?

    static var indexes: [Index<Idempotent>] {
        [Index(\.slug, unique: true), Index(\.status, \.publishedAt)]
    }
}

@Model("index_conflict")
private struct Conflicted {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<Conflicted>] { [Index(\.slug, unique: true)] }
}

@Model("index_undeclared")
private struct Undeclared {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<Undeclared>] { [Index(\.slug)] }
}

@Model("index_check")
private struct Checked {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<Checked>] { [Index(\.slug, unique: true)] }
}

@Model("index_duplicate")
private struct Duplicated {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<Duplicated>] { [Index(\.slug, unique: true)] }
}

@Model("index_order_a")
private struct OrderA {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<OrderA>] { [Index(\.slug)] }
}

@Model("index_order_b")
private struct OrderB {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<OrderB>] { [Index(\.slug)] }
}

@Model("index_partial")
private struct Partial {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<Partial>] { [Index(\.slug, unique: true)] }
}

@Model("index_ttl")
private struct Expiring {
    var id: ObjectID
    var createdAt: Date

    static var indexes: [Index<Expiring>] { [Index(\.createdAt)] }
}

// Two models on one collection is legal — the macro only records the
// string — so these pairs exercise the merge of their declarations.
@Model("index_shared")
private struct SharedA {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<SharedA>] { [Index(\.slug)] }
}

@Model("index_shared")
private struct SharedB {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<SharedB>] { [Index(\.slug, unique: true)] }
}

@Model("index_shared_same")
private struct SharedC {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<SharedC>] { [Index(\.slug)] }
}

@Model("index_shared_same")
private struct SharedD {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<SharedD>] { [Index(\.slug)] }
}

// Two text indexes on one collection: Mongo holds one (ADR 0016 §2).
@Model("index_two_text")
private struct TextA {
    var id: ObjectID
    var title: String

    static var indexes: [Index<TextA>] { [.text(\.title)] }
}

@Model("index_two_text")
private struct TextB {
    var id: ObjectID
    var body: String

    static var indexes: [Index<TextB>] { [.text(\.body)] }
}

/// One listed index, flattened for comparison.
private struct Listed: Equatable, CustomStringConvertible {
    var name: String
    var keys: [String]
    var unique: Bool?
    var sparse: Bool?

    var description: String {
        "\(name) \(keys) unique: \(String(describing: unique)) sparse: \(String(describing: sparse))"
    }
}

/// `listIndexes` on `collection`, or `nil` when the server answers
/// `NamespaceNotFound` (the collection does not exist).
private func listed(_ collection: String, on db: Database) async throws -> [Listed]? {
    let indexes: [MongoIndex]
    do {
        indexes = try await db.mongo[collection].listIndexes().drain()
    } catch  where IndexPreparer.isNamespaceNotFound(error) {
        return nil
    }
    return indexes.map { index in
        Listed(
            name: index.name, keys: index.key.map { path, _ in path }, unique: index.unique,
            sparse: index.sparse)
    }
    .sorted { $0.name < $1.name }
}

/// Connects, resets `collection`, runs `body`, and drops it again.
private func withCollection(
    _ collection: String, _ body: (Database) async throws -> Void
) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        // The collection may not exist yet; the first assertion in each case
        // pins its state.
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
    "Index integration",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct IndexIntegrationTests {
    @Test("creates every declared index on an empty collection")
    func createsEveryDeclaredIndexOnAnEmptyCollection() async throws {
        try await withCollection(Created.collection) { db in
            #expect(try await listed(Created.collection, on: db) == nil)

            let report = try await IndexPreparer.prepare(models: [Created.self], on: db, options: .init())

            let after = try #require(try await listed(Created.collection, on: db))
            #expect(after.map(\.name) == ["_id_", "categoryID_1", "slug_1", "status_1_publishedAt_1"])
            let byName = Dictionary(uniqueKeysWithValues: after.map { ($0.name, $0) })
            #expect(byName["slug_1"]?.unique == true)
            #expect(byName["slug_1"]?.sparse == nil)
            #expect(byName["categoryID_1"]?.sparse == true)
            #expect(byName["categoryID_1"]?.unique == nil)
            #expect(byName["status_1_publishedAt_1"]?.keys == ["status", "publishedAt"])

            let lines = report.lines(check: false)
            #expect(lines.filter { $0.hasPrefix("create ") }.count == 3)
            #expect(lines.contains("create     index_create.slug_1  { slug: 1 } unique"))
            #expect(lines.contains("created 3 indexes"))
            #expect(report.exitStatus(check: false) == 0)
        }
    }

    @Test("a second run creates nothing")
    func secondRunCreatesNothing() async throws {
        try await withCollection(Idempotent.collection) { db in
            #expect(try await listed(Idempotent.collection, on: db) == nil)
            let first = try await IndexPreparer.prepare(models: [Idempotent.self], on: db, options: .init())
            #expect(first.lines(check: false).contains("created 2 indexes"))
            let before = try await listed(Idempotent.collection, on: db)

            let second = try await IndexPreparer.prepare(models: [Idempotent.self], on: db, options: .init())

            #expect(second.lines(check: false) == ["nothing to do"])
            #expect(second.exitStatus(check: false) == 0)
            #expect(try await listed(Idempotent.collection, on: db) == before)

            let checked = try await IndexPreparer.prepare(
                models: [Idempotent.self], on: db, options: .init(check: true))
            #expect(checked.exitStatus(check: true) == 0)
        }
    }

    @Test("a flipped unique is a conflict and nothing is dropped; --force rebuilds it")
    func flippedUniqueIsAConflictAndNothingIsDropped() async throws {
        try await withCollection(Conflicted.collection) { db in
            #expect(try await listed(Conflicted.collection, on: db) == nil)
            try await db.mongo[Conflicted.collection].createIndex(named: "slug_1", keys: ["slug": 1])
            let before = try await listed(Conflicted.collection, on: db)

            let report = try await IndexPreparer.prepare(models: [Conflicted.self], on: db, options: .init())

            #expect(
                report.lines(check: false).contains(
                    "conflict   index_conflict.slug_1  declared { slug: 1 } unique, live { slug: 1 }"))
            #expect(report.exitStatus(check: false) == 1)
            #expect(try await listed(Conflicted.collection, on: db) == before)

            let forced = try await IndexPreparer.prepare(
                models: [Conflicted.self], on: db, options: .init(force: true))

            let lines = forced.lines(check: false)
            #expect(lines.contains("drop       index_conflict.slug_1  { slug: 1 }"))
            #expect(lines.contains("create     index_conflict.slug_1  { slug: 1 } unique"))
            #expect(forced.exitStatus(check: false) == 0)
            let after = try #require(try await listed(Conflicted.collection, on: db))
            #expect(after.first { $0.name == "slug_1" }?.unique == true)
        }
    }

    @Test("an undeclared index is reported, not dropped; --prune drops it")
    func undeclaredIsReportedNotDropped() async throws {
        try await withCollection(Undeclared.collection) { db in
            #expect(try await listed(Undeclared.collection, on: db) == nil)
            try await db.mongo[Undeclared.collection].createIndex(named: "legacy_1", keys: ["legacy": 1])

            let report = try await IndexPreparer.prepare(models: [Undeclared.self], on: db, options: .init())

            #expect(
                report.lines(check: false).contains(
                    "undeclared index_undeclared.legacy_1  { legacy: 1 } (kept; --prune drops it)"))
            #expect(report.exitStatus(check: false) == 0)
            #expect(
                try await listed(Undeclared.collection, on: db)?.map(\.name) == [
                    "_id_", "legacy_1", "slug_1",
                ])

            let pruned = try await IndexPreparer.prepare(
                models: [Undeclared.self], on: db, options: .init(prune: true))

            #expect(
                pruned.lines(check: false).contains("drop       index_undeclared.legacy_1  { legacy: 1 }"))
            #expect(pruned.exitStatus(check: false) == 0)
            #expect(try await listed(Undeclared.collection, on: db)?.map(\.name) == ["_id_", "slug_1"])
        }
    }

    @Test("--check writes nothing")
    func checkWritesNothing() async throws {
        try await withCollection(Checked.collection) { db in
            #expect(try await listed(Checked.collection, on: db) == nil)

            let report = try await IndexPreparer.prepare(
                models: [Checked.self], on: db, options: .init(check: true, prune: true, force: true))

            #expect(report.exitStatus(check: true) == 1)
            let lines = report.lines(check: true)
            #expect(lines.contains("would create  index_check.slug_1  { slug: 1 } unique"))
            #expect(lines.contains("--check: 1 change pending"))
            // Not even the collection was created.
            #expect(try await listed(Checked.collection, on: db) == nil)
        }
    }

    @Test("a unique index over duplicates surfaces the server's error")
    func duplicateKeysSurfaceTheServerError() async throws {
        try await withCollection(Duplicated.collection) { db in
            #expect(try await listed(Duplicated.collection, on: db) == nil)
            _ = try await db.mongo[Duplicated.collection].insert(["_id": ObjectID(), "slug": "same"])
            _ = try await db.mongo[Duplicated.collection].insert(["_id": ObjectID(), "slug": "same"])

            let report = try await IndexPreparer.prepare(models: [Duplicated.self], on: db, options: .init())

            #expect(report.exitStatus(check: false) == 1)
            let error = try #require(report.lines(check: false).first { $0.hasPrefix("error ") })
            #expect(error.contains("index_duplicate.slug_1"))
            #expect(error.contains("E11000"))
            #expect(error.contains("DuplicateKey"))
            #expect(report.lines(check: false).contains("stopped at the error; created before it: nothing"))
            #expect(try await listed(Duplicated.collection, on: db)?.map(\.name) == ["_id_"])
        }
    }

    @Test("prepares models in registration order")
    func preparesModelsInRegistrationOrder() async throws {
        try await withCollection(OrderA.collection) { db in
            // The second collection is reset here and dropped at the end;
            // a failed run leaves it for the next run's reset.
            try? await db.mongo[OrderB.collection].drop()

            let report = try await IndexPreparer.prepare(
                models: [OrderB.self, OrderA.self], on: db, options: .init())

            let creates = report.lines(check: false).filter { $0.hasPrefix("create ") }
            #expect(
                creates == [
                    "create     index_order_b.slug_1  { slug: 1 }",
                    "create     index_order_a.slug_1  { slug: 1 }",
                ])
            try? await db.mongo[OrderB.collection].drop()
        }
    }

    @Test("an option the declaration cannot express is a conflict")
    func anOptionTheDeclarationCannotExpressIsAConflict() async throws {
        try await withCollection(Partial.collection) { db in
            #expect(try await listed(Partial.collection, on: db) == nil)
            var partial = CreateIndexes.Index(named: "slug_1", keys: ["slug": 1])
            partial.unique = true
            partial.partialFilterExpression = ["status": "live"]
            try await db.mongo[Partial.collection].createIndexes([partial])
            let before = try await listed(Partial.collection, on: db)

            let checked = try await IndexPreparer.prepare(
                models: [Partial.self], on: db, options: .init(check: true))

            #expect(checked.exitStatus(check: true) == 1)
            let lines = checked.lines(check: true)
            #expect(
                lines.contains(
                    "conflict   index_partial.slug_1  declared { slug: 1 } unique, live { slug: 1 } unique with partialFilterExpression"
                ), "\(lines)")
            #expect(lines.contains("1 conflict; rerun with --force to drop and recreate (data-affecting)"))
            #expect(!lines.contains("nothing to do"))
            #expect(try await listed(Partial.collection, on: db) == before)

            let plain = try await IndexPreparer.prepare(models: [Partial.self], on: db, options: .init())
            #expect(plain.exitStatus(check: false) == 1)
            #expect(try await listed(Partial.collection, on: db) == before)

            let forced = try await IndexPreparer.prepare(
                models: [Partial.self], on: db, options: .init(force: true))

            let forcedLines = forced.lines(check: false)
            #expect(
                forcedLines.contains(
                    "drop       index_partial.slug_1  { slug: 1 } unique with partialFilterExpression"))
            #expect(forcedLines.contains("create     index_partial.slug_1  { slug: 1 } unique"))
            #expect(forced.exitStatus(check: false) == 0)
            let live = try #require(try await IndexPreparer.liveIndexes(of: Partial.collection, on: db))
            let slug = try #require(live.first { $0.name == "slug_1" })
            #expect(slug.options == [])
            #expect(slug.unique)
            #expect(try await listed(Partial.collection, on: db)?.map(\.name) == ["_id_", "slug_1"])
        }
    }

    @Test("a TTL index of the declared name is a conflict")
    func aTTLIndexOfTheDeclaredNameIsAConflict() async throws {
        try await withCollection(Expiring.collection) { db in
            #expect(try await listed(Expiring.collection, on: db) == nil)
            var ttl = CreateIndexes.Index(named: "createdAt_1", keys: ["createdAt": 1])
            ttl.expireAfterSeconds = 3600
            try await db.mongo[Expiring.collection].createIndexes([ttl])
            let before = try await listed(Expiring.collection, on: db)

            let checked = try await IndexPreparer.prepare(
                models: [Expiring.self], on: db, options: .init(check: true))

            #expect(checked.exitStatus(check: true) == 1)
            let lines = checked.lines(check: true)
            #expect(
                lines.contains(
                    "conflict   index_ttl.createdAt_1  declared { createdAt: 1 }, live { createdAt: 1 } with expireAfterSeconds"
                ), "\(lines)")
            #expect(!lines.contains("nothing to do"))
            #expect(try await listed(Expiring.collection, on: db) == before)
        }
    }

    @Test("two models declaring one name differently write nothing")
    func twoModelsDeclaringOneNameDifferentlyWriteNothing() async throws {
        try await withCollection(SharedA.collection) { db in
            #expect(try await listed(SharedA.collection, on: db) == nil)

            for options in [IndexPrepareOptions(), .init(force: true), .init(check: true)] {
                let report = try await IndexPreparer.prepare(
                    models: [SharedA.self, SharedB.self], on: db, options: options)

                #expect(report.exitStatus(check: options.check) == 1)
                let lines = report.lines(check: options.check)
                #expect(
                    lines.contains(
                        "conflict   index_shared.slug_1  declared { slug: 1 } by SharedA, declared { slug: 1 } unique by SharedB"
                    ), "\(lines)")
                #expect(
                    lines.contains(
                        "1 declaration conflict; fix the models (no flag resolves it); nothing was written"
                    ))
                // Not even the collection was created.
                #expect(try await listed(SharedA.collection, on: db) == nil)
            }
        }
    }

    @Test("two text declarations on one collection write nothing")
    func twoTextDeclarationsOnOneCollectionWriteNothing() async throws {
        try await withCollection(TextA.collection) { db in
            #expect(try await listed(TextA.collection, on: db) == nil)

            for options in [IndexPrepareOptions(), .init(force: true), .init(check: true)] {
                let report = try await IndexPreparer.prepare(
                    models: [TextA.self, TextB.self], on: db, options: options)

                #expect(report.exitStatus(check: options.check) == 1)
                let lines = report.lines(check: options.check)
                #expect(
                    lines.contains(
                        "conflict   index_two_text.title_text  declared text { title: 1 } in english by TextA, declared body_text text { body: 1 } in english by TextB (a collection has one text index)"
                    ), "\(lines)")
                #expect(
                    lines.contains(
                        "1 declaration conflict; fix the models (no flag resolves it); nothing was written"))
                // Not even the collection was created.
                #expect(try await listed(TextA.collection, on: db) == nil)
            }
        }
    }

    @Test("a duplicate declaration is created once")
    func aDuplicateDeclarationIsCreatedOnce() async throws {
        try await withCollection(SharedC.collection) { db in
            #expect(try await listed(SharedC.collection, on: db) == nil)

            let report = try await IndexPreparer.prepare(
                models: [SharedC.self, SharedD.self], on: db, options: .init())

            let lines = report.lines(check: false)
            #expect(
                lines.filter { $0.hasPrefix("create ") } == [
                    "create     index_shared_same.slug_1  { slug: 1 }"
                ],
                "\(lines)")
            #expect(lines.contains("created 1 index"))
            #expect(report.exitStatus(check: false) == 0)
            #expect(try await listed(SharedC.collection, on: db)?.map(\.name) == ["_id_", "slug_1"])

            let second = try await IndexPreparer.prepare(
                models: [SharedC.self, SharedD.self], on: db, options: .init())
            #expect(second.lines(check: false) == ["nothing to do"])
        }
    }
}

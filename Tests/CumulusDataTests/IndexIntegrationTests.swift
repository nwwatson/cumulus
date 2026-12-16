import CumulusTesting
import Foundation
import MongoClient
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `db prepare` against a real server (#106, ADR 0013 §8). Every case owns
// its own model and collection (`index_*`), is its only writer, drops it at
// the start and the end, and asserts through `listIndexes` — the oracle the
// issue names — so cases run in parallel without sharing state.

/// A framework-style TTL declaration (`Index.expiring`, ADR 0070 decision 6).
@Model("index_ttl_declared")
private struct ExpiringDeclared {
    var id: ObjectID
    var expiresAt: Date

    static var indexes: [Index<ExpiringDeclared>] { [.expiring(\.expiresAt, afterSeconds: 0)] }
}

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

// `--force` replacing a conflicting index (#258): each case its own
// collection, as above.
@Model("index_force_refused")
private struct ForceRefused {
    var id: ObjectID
    var handle: String?

    static var indexes: [Index<ForceRefused>] { [Index(\.handle, unique: true)] }
}

@Model("index_force_sparse")
private struct ForceSparse {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<ForceSparse>] { [Index(\.slug, unique: true, sparse: true)] }
}

@Model("index_force_text")
private struct ForceText {
    var id: ObjectID
    var body: String

    static var indexes: [Index<ForceText>] { [.text(\.body)] }
}

@Model("index_force_lost")
private struct ForceLost {
    var id: ObjectID
    var a: String
    var b: String

    static var indexes: [Index<ForceLost>] { [Index(\.a), Index(\.b, unique: true, sparse: true)] }
}

@Model("index_force_pruned")
private struct ForcePruned {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<ForcePruned>] { [Index(\.slug, unique: true)] }
}

@Model("index_force_leftover")
private struct ForceLeftover {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<ForceLeftover>] { [Index(\.slug, unique: true)] }
}

@Model("index_force_named_first")
private struct ForceNamedFirst {
    var id: ObjectID
    var a: String
    var b: String

    static var indexes: [Index<ForceNamedFirst>] { [Index(\.b), Index(\.a, unique: true, sparse: true)] }
}

@Model("index_force_two")
private struct ForceTwo {
    var id: ObjectID
    var a: String
    var b: String

    static var indexes: [Index<ForceTwo>] { [Index(\.a, unique: true), Index(\.b, unique: true)] }
}

@Model("index_force_blocked")
private struct ForceBlocked {
    var id: ObjectID
    var a: String
    var x: String

    static var indexes: [Index<ForceBlocked>] { [Index(\.a)] }
}

// Live indexes named after each other's keys (#269).
@Model("index_force_swap")
private struct ForceSwap {
    var id: ObjectID
    var a: String
    var b: String

    static var indexes: [Index<ForceSwap>] { [Index(\.a), Index(\.b)] }
}

@Model("index_force_swap_cycle")
private struct ForceSwapCycle {
    var id: ObjectID
    var a: String
    var b: String
    var c: String

    static var indexes: [Index<ForceSwapCycle>] { [Index(\.a), Index(\.b), Index(\.c)] }
}

@Model("index_force_swap_chain")
private struct ForceSwapChain {
    var id: ObjectID
    var a: String
    var b: String
    var c: String

    static var indexes: [Index<ForceSwapChain>] { [Index(\.b), Index(\.a)] }
}

@Model("index_force_swap_restored")
private struct ForceSwapRestored {
    var id: ObjectID
    var a: String
    var b: String

    static var indexes: [Index<ForceSwapRestored>] { [Index(\.a, unique: true, sparse: true), Index(\.b)] }
}

@Model("index_force_swap_lost")
private struct ForceSwapLost {
    var id: ObjectID
    var a: String
    var b: String

    static var indexes: [Index<ForceSwapLost>] { [Index(\.a), Index(\.b, unique: true, sparse: true)] }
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

/// `listIndexes` on `collection` as the raw documents the server answers,
/// sorted by name, or `nil` when the collection does not exist — the oracle
/// for option values (`expireAfterSeconds`, `language_override`), which
/// `Listed` drops.
private func rawIndexes(of collection: String, on db: Database) async throws -> [Document]? {
    struct ListIndexes: Encodable { let listIndexes: String }
    do {
        let connection = try await db.mongo.pool.next(for: .basic)
        let reply = try await connection.executeCodable(
            ListIndexes(listIndexes: collection), decodeAs: MongoCursorResponse.self,
            namespace: db.mongo.commandNamespace, sessionId: nil, logMetadata: db.mongo.logMetadata,
            traceLabel: "ListIndexes<\(collection)>")
        return reply.cursor.firstBatch.sorted {
            ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "")
        }
    } catch  where IndexPreparer.isNamespaceNotFound(error) {
        return nil
    }
}

/// Whether any listed index carries the `--force` proof prefix.
private func hasProofIndex(_ collection: String, on db: Database) async throws -> Bool {
    try await listed(collection, on: db)?.contains { $0.name.hasPrefix("cumulus_prepare_") } ?? false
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
            #expect(try await !hasProofIndex(Conflicted.collection, on: db))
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
            #expect(
                report.lines(check: false).contains(
                    "stopped at the error; dropped before it: nothing; created before it: nothing"))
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
            #expect(try await !hasProofIndex(Partial.collection, on: db))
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

    @Test("an expiring declaration is created with its TTL; a second run does nothing (ADR 0070)")
    func anExpiringDeclarationIsCreatedWithItsTTL() async throws {
        try await withCollection(ExpiringDeclared.collection) { db in
            #expect(try await listed(ExpiringDeclared.collection, on: db) == nil)
            let first = try await IndexPreparer.prepare(
                models: [ExpiringDeclared.self], on: db, options: .init())
            #expect(
                first.lines(check: false).contains(
                    "create     index_ttl_declared.expiresAt_1  { expiresAt: 1 } expires after 0s"),
                "\(first.lines(check: false))")
            let raw = try #require(try await rawIndexes(of: ExpiringDeclared.collection, on: db))
            let ttl = try #require(raw.first { $0["name"] as? String == "expiresAt_1" })
            #expect(ttl["expireAfterSeconds"].flatMap(LiveIndex.seconds) == 0)

            let second = try await IndexPreparer.prepare(
                models: [ExpiringDeclared.self], on: db, options: .init())
            #expect(second.lines(check: false) == ["nothing to do"])

            // Another TTL under the declared name is a conflict.
            try await db.mongo[ExpiringDeclared.collection].drop()
            var other = CreateIndexes.Index(named: "expiresAt_1", keys: ["expiresAt": 1])
            other.expireAfterSeconds = 60
            try await db.mongo[ExpiringDeclared.collection].createIndexes([other])
            let checked = try await IndexPreparer.prepare(
                models: [ExpiringDeclared.self], on: db, options: .init(check: true))
            #expect(checked.exitStatus(check: true) == 1)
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

    // MARK: --force replacing an index (#258)

    @Test("a refused --force rebuild drops nothing")
    func aRefusedForceRebuildDropsNothing() async throws {
        try await withCollection(ForceRefused.collection) { db in
            let collection = db.mongo[ForceRefused.collection]
            #expect(try await listed(ForceRefused.collection, on: db) == nil)
            var sparse = CreateIndexes.Index(named: "handle_1", keys: ["handle": 1])
            sparse.unique = true
            sparse.sparse = true
            try await collection.createIndexes([sparse])
            _ = try await collection.insert(["_id": ObjectID(), "handle": "ada"])
            let blank = ObjectID()
            _ = try await collection.insert(["_id": blank])
            _ = try await collection.insert(["_id": ObjectID()])
            let before = try #require(try await rawIndexes(of: ForceRefused.collection, on: db))

            let refused = try await IndexPreparer.prepare(
                models: [ForceRefused.self], on: db, options: .init(force: true))

            let lines = refused.lines(check: false)
            #expect(refused.exitStatus(check: false) == 1)
            #expect(try await rawIndexes(of: ForceRefused.collection, on: db) == before)
            let error = try #require(lines.first { $0.hasPrefix("error ") }, "\(lines)")
            #expect(error.contains("index_force_refused.handle_1"), "\(error)")
            #expect(error.contains("E11000"), "\(error)")
            #expect(error.contains("cumulus_prepare_handle_1"), "\(error)")
            #expect(
                lines.contains(
                    "stopped at the error; dropped before it: nothing; created before it: nothing"),
                "\(lines)")
            #expect(!lines.contains { $0.hasPrefix("drop ") || $0.hasPrefix("dropped ") }, "\(lines)")

            _ = try await collection.deleteOne(where: ["_id": blank])
            let forced = try await IndexPreparer.prepare(
                models: [ForceRefused.self], on: db, options: .init(force: true))

            let forcedLines = forced.lines(check: false)
            #expect(forced.exitStatus(check: false) == 0, "\(forcedLines)")
            #expect(
                forcedLines.contains("drop       index_force_refused.handle_1  { handle: 1 } unique sparse"),
                "\(forcedLines)")
            #expect(
                forcedLines.contains("create     index_force_refused.handle_1  { handle: 1 } unique"),
                "\(forcedLines)")
            #expect(
                try await listed(ForceRefused.collection, on: db) == [
                    Listed(name: "_id_", keys: ["_id"], unique: nil, sparse: nil),
                    Listed(name: "handle_1", keys: ["handle"], unique: true, sparse: nil),
                ])
            #expect(try await !hasProofIndex(ForceRefused.collection, on: db))
        }
    }

    @Test("a sparse rebuild the server refuses is put back")
    func aSparseRebuildTheServerRefusesIsPutBack() async throws {
        try await withCollection(ForceSparse.collection) { db in
            let collection = db.mongo[ForceSparse.collection]
            #expect(try await listed(ForceSparse.collection, on: db) == nil)
            var ttl = CreateIndexes.Index(named: "slug_1", keys: ["slug": 1])
            ttl.expireAfterSeconds = 3600
            try await collection.createIndexes([ttl])
            _ = try await collection.insert(["_id": ObjectID(), "slug": "same"])
            _ = try await collection.insert(["_id": ObjectID(), "slug": "same"])
            let before = try #require(try await rawIndexes(of: ForceSparse.collection, on: db))

            let report = try await IndexPreparer.prepare(
                models: [ForceSparse.self], on: db, options: .init(force: true))

            let lines = report.lines(check: false)
            #expect(report.exitStatus(check: false) == 1)
            #expect(
                lines.contains("drop       index_force_sparse.slug_1  { slug: 1 } with expireAfterSeconds"))
            let error = try #require(lines.first { $0.hasPrefix("error ") }, "\(lines)")
            #expect(error.contains("index_force_sparse.slug_1"), "\(error)")
            #expect(error.contains("E11000"), "\(error)")
            #expect(
                lines.contains("restore    index_force_sparse.slug_1  { slug: 1 } with expireAfterSeconds"),
                "\(lines)")
            #expect(
                lines.contains(
                    "stopped at the error; dropped before it: index_force_sparse.slug_1 (restored); "
                        + "created before it: nothing"), "\(lines)")
            #expect(lines.contains("restored 1 index"), "\(lines)")
            // The option's value came back, not only its name.
            #expect(try await rawIndexes(of: ForceSparse.collection, on: db) == before)
        }
    }

    @Test("a text rebuild the server refuses is put back")
    func aTextRebuildTheServerRefusesIsPutBack() async throws {
        try await withCollection(ForceText.collection) { db in
            let collection = db.mongo[ForceText.collection]
            #expect(try await listed(ForceText.collection, on: db) == nil)
            var text = CreateIndexes.Index(named: "body_text", keys: ["body": "text"])
            text.languageOverride = "lang"
            try await collection.createIndexes([text])
            // Legal while the override is `lang`; the declared index reads
            // `language`, and the server knows no Klingon.
            _ = try await collection.insert(["_id": ObjectID(), "body": "x", "language": "klingon"])
            let before = try #require(try await rawIndexes(of: ForceText.collection, on: db))

            let report = try await IndexPreparer.prepare(
                models: [ForceText.self], on: db, options: .init(force: true))

            let lines = report.lines(check: false)
            #expect(report.exitStatus(check: false) == 1)
            let error = try #require(lines.first { $0.hasPrefix("error ") }, "\(lines)")
            #expect(
                error.contains("17262") || error.contains("language override unsupported"), "\(error)")
            #expect(
                lines.contains(
                    "restore    index_force_text.body_text  text { body: 1 } in english overridden by lang"),
                "\(lines)")
            #expect(try await rawIndexes(of: ForceText.collection, on: db) == before)
            #expect(try await !hasProofIndex(ForceText.collection, on: db))
        }
    }

    @Test("a dropped index the server will not take back is reported as lost")
    func aDroppedIndexTheServerWillNotTakeBackIsLost() async throws {
        try await withCollection(ForceLost.collection) { db in
            let collection = db.mongo[ForceLost.collection]
            #expect(try await listed(ForceLost.collection, on: db) == nil)
            // `b_1` over `a`: the live side of both declarations — of `a_1`
            // by keys, of `b_1` by name.
            try await collection.createIndex(named: "b_1", keys: ["a": 1])
            _ = try await collection.insert(["_id": ObjectID(), "a": "x", "b": "same"])
            _ = try await collection.insert(["_id": ObjectID(), "a": "y", "b": "same"])

            let report = try await IndexPreparer.prepare(
                models: [ForceLost.self], on: db, options: .init(force: true))

            let lines = report.lines(check: false)
            #expect(report.exitStatus(check: false) == 1)
            #expect(lines.contains("drop       index_force_lost.b_1  { a: 1 }"), "\(lines)")
            #expect(lines.contains("create     index_force_lost.a_1  { a: 1 }"), "\(lines)")
            let error = try #require(lines.first { $0.hasPrefix("error ") }, "\(lines)")
            #expect(error.contains("index_force_lost.b_1"), "\(error)")
            #expect(error.contains("E11000"), "\(error)")
            // `a_1` now holds `{ a: 1 }`, so the old `b_1` cannot come back.
            let lost = try #require(lines.first { $0.hasPrefix("lost ") }, "\(lines)")
            #expect(
                lost.hasPrefix(
                    "lost       index_force_lost.b_1  { a: 1 }; dropped, and the server refused to put it back: "
                ),
                "\(lost)")
            #expect(lost.contains("code 85"), "\(lost)")
            #expect(!lines.contains { $0.hasPrefix("restore ") || $0.hasPrefix("restored ") }, "\(lines)")
            #expect(
                lines.contains(
                    "stopped at the error; dropped before it: index_force_lost.b_1; "
                        + "created before it: index_force_lost.a_1"), "\(lines)")
            #expect(try await listed(ForceLost.collection, on: db)?.map(\.name) == ["_id_", "a_1"])
        }
    }

    @Test("a refused rebuild puts back a live index another declaration is named after")
    func aRefusedRebuildPutsBackALiveIndexAnotherDeclarationIsNamedAfter() async throws {
        try await withCollection(ForceNamedFirst.collection) { db in
            let collection = db.mongo[ForceNamedFirst.collection]
            #expect(try await listed(ForceNamedFirst.collection, on: db) == nil)
            // `b_1` over `a`: the live side of both declarations — of `b_1`
            // by name, declared first, and of `a_1` by keys.
            try await collection.createIndex(named: "b_1", keys: ["a": 1])
            _ = try await collection.insert(["_id": ObjectID(), "a": "same", "b": "x"])
            _ = try await collection.insert(["_id": ObjectID(), "a": "same", "b": "y"])
            let before = try #require(try await rawIndexes(of: ForceNamedFirst.collection, on: db))

            let report = try await IndexPreparer.prepare(
                models: [ForceNamedFirst.self], on: db, options: .init(force: true))

            let lines = report.lines(check: false)
            #expect(report.exitStatus(check: false) == 1)
            #expect(lines.contains("drop       index_force_named_first.b_1  { a: 1 }"), "\(lines)")
            let error = try #require(lines.first { $0.hasPrefix("error ") }, "\(lines)")
            #expect(error.contains("index_force_named_first.a_1"), "\(error)")
            #expect(error.contains("E11000"), "\(error)")
            #expect(lines.contains("restore    index_force_named_first.b_1  { a: 1 }"), "\(lines)")
            #expect(!lines.contains { $0.hasPrefix("lost ") || $0.hasPrefix("create ") }, "\(lines)")
            #expect(
                lines.contains(
                    "stopped at the error; dropped before it: index_force_named_first.b_1 (restored); "
                        + "created before it: nothing"), "\(lines)")
            #expect(lines.contains("restored 1 index"), "\(lines)")
            // Also proves the proof for `b_1` was dropped.
            #expect(try await rawIndexes(of: ForceNamedFirst.collection, on: db) == before)
        }
    }

    @Test("a refused proof stops before any of the collection's swaps")
    func aRefusedProofStopsBeforeAnyOfTheCollectionsSwaps() async throws {
        try await withCollection(ForceTwo.collection) { db in
            let collection = db.mongo[ForceTwo.collection]
            #expect(try await listed(ForceTwo.collection, on: db) == nil)
            var a = CreateIndexes.Index(named: "a_1", keys: ["a": 1])
            a.unique = true
            a.sparse = true
            try await collection.createIndexes([a])
            try await collection.createIndex(named: "b_1", keys: ["b": 1])
            // `a_1`'s proof passes; `b_1`'s is refused.
            _ = try await collection.insert(["_id": ObjectID(), "a": "x", "b": "same"])
            _ = try await collection.insert(["_id": ObjectID(), "a": "y", "b": "same"])
            let before = try #require(try await rawIndexes(of: ForceTwo.collection, on: db))

            let report = try await IndexPreparer.prepare(
                models: [ForceTwo.self], on: db, options: .init(force: true))

            let lines = report.lines(check: false)
            #expect(report.exitStatus(check: false) == 1)
            let error = try #require(lines.first { $0.hasPrefix("error ") }, "\(lines)")
            #expect(error.contains("index_force_two.b_1"), "\(error)")
            #expect(error.contains("E11000"), "\(error)")
            #expect(error.contains("cumulus_prepare_b_1"), "\(error)")
            #expect(
                lines.contains(
                    "stopped at the error; dropped before it: nothing; created before it: nothing"),
                "\(lines)")
            #expect(!lines.contains { $0.hasPrefix("drop ") || $0.hasPrefix("create ") }, "\(lines)")
            // Proving and swapping `a_1` before proving `b_1` would change
            // `a_1`; a proof left standing would add `cumulus_prepare_a_1`.
            #expect(try await rawIndexes(of: ForceTwo.collection, on: db) == before)
        }
    }

    @Test("a proof still standing when the run stops is dropped")
    func aProofStillStandingWhenTheRunStopsIsDropped() async throws {
        try await withCollection(ForceBlocked.collection) { db in
            let collection = db.mongo[ForceBlocked.collection]
            #expect(try await listed(ForceBlocked.collection, on: db) == nil)
            // `other` holds the declared keys under another name, so the
            // proof of `a_1` passes and its create is refused (code 85).
            try await collection.createIndex(named: "a_1", keys: ["x": 1])
            try await collection.createIndex(named: "other", keys: ["a": 1])
            _ = try await collection.insert(["_id": ObjectID(), "a": "v", "x": "w"])
            let before = try #require(try await rawIndexes(of: ForceBlocked.collection, on: db))

            let report = try await IndexPreparer.prepare(
                models: [ForceBlocked.self], on: db, options: .init(force: true))

            let lines = report.lines(check: false)
            #expect(report.exitStatus(check: false) == 1)
            let error = try #require(lines.first { $0.hasPrefix("error ") }, "\(lines)")
            #expect(error.contains("index_force_blocked.a_1"), "\(error)")
            #expect(error.contains("code 85"), "\(error)")
            #expect(lines.contains("restore    index_force_blocked.a_1  { x: 1 }"), "\(lines)")
            #expect(
                lines.contains("undeclared index_force_blocked.other  { a: 1 } (kept; --prune drops it)"),
                "\(lines)")
            #expect(
                lines.contains(
                    "stopped at the error; dropped before it: index_force_blocked.a_1 (restored); "
                        + "created before it: nothing"), "\(lines)")
            #expect(try await rawIndexes(of: ForceBlocked.collection, on: db) == before)
        }
    }

    @Test("the stop line names a drop made before the error")
    func theStopLineNamesADropMadeBeforeTheError() async throws {
        try await withCollection(ForcePruned.collection) { db in
            let collection = db.mongo[ForcePruned.collection]
            #expect(try await listed(ForcePruned.collection, on: db) == nil)
            try await collection.createIndex(named: "legacy_1", keys: ["legacy": 1])
            _ = try await collection.insert(["_id": ObjectID(), "slug": "same"])
            _ = try await collection.insert(["_id": ObjectID(), "slug": "same"])

            let report = try await IndexPreparer.prepare(
                models: [ForcePruned.self], on: db, options: .init(prune: true))

            let lines = report.lines(check: false)
            #expect(report.exitStatus(check: false) == 1)
            #expect(
                lines.contains(
                    "stopped at the error; dropped before it: index_force_pruned.legacy_1; "
                        + "created before it: nothing"), "\(lines)")
            #expect(try await listed(ForcePruned.collection, on: db)?.map(\.name) == ["_id_"])
        }
    }

    @Test("a leftover proof index does not block a plain prepare")
    func aLeftoverProofIndexDoesNotBlockAPlainPrepare() async throws {
        try await withCollection(ForceLeftover.collection) { db in
            let collection = db.mongo[ForceLeftover.collection]
            #expect(try await listed(ForceLeftover.collection, on: db) == nil)
            var proof = CreateIndexes.Index(named: "cumulus_prepare_slug_1", keys: ["slug": 1])
            proof.unique = true
            proof.partialFilterExpression = ["_id": ["$exists": true]]
            try await collection.createIndexes([proof])

            let plain = try await IndexPreparer.prepare(
                models: [ForceLeftover.self], on: db, options: .init())

            let lines = plain.lines(check: false)
            #expect(plain.exitStatus(check: false) == 0, "\(lines)")
            #expect(lines.contains("create     index_force_leftover.slug_1  { slug: 1 } unique"), "\(lines)")
            #expect(
                lines.contains(
                    "undeclared index_force_leftover.cumulus_prepare_slug_1  "
                        + "{ slug: 1 } unique with partialFilterExpression (kept; --prune drops it)"),
                "\(lines)")
            #expect(!lines.contains { $0.hasPrefix("conflict ") }, "\(lines)")

            let forced = try await IndexPreparer.prepare(
                models: [ForceLeftover.self], on: db, options: .init(force: true))

            let forcedLines = forced.lines(check: false)
            #expect(forced.exitStatus(check: false) == 0, "\(forcedLines)")
            #expect(
                forcedLines.contains(
                    "drop       index_force_leftover.cumulus_prepare_slug_1  "
                        + "{ slug: 1 } unique with partialFilterExpression"), "\(forcedLines)")
            #expect(try await listed(ForceLeftover.collection, on: db)?.map(\.name) == ["_id_", "slug_1"])
        }
    }

    // MARK: --force and live indexes named after each other's keys (#269)

    @Test("--force resolves two live indexes named after each other's keys")
    func forceResolvesTwoLiveIndexesNamedAfterEachOthersKeys() async throws {
        try await withCollection(ForceSwap.collection) { db in
            let name = ForceSwap.collection
            let collection = db.mongo[name]
            #expect(try await listed(name, on: db) == nil)
            try await collection.createIndex(named: "a_1", keys: ["b": 1])
            try await collection.createIndex(named: "b_1", keys: ["a": 1])
            _ = try await collection.insert(["_id": ObjectID(), "a": "x", "b": "y"])
            let before = try #require(try await rawIndexes(of: name, on: db))

            let plain = try await IndexPreparer.prepare(models: [ForceSwap.self], on: db, options: .init())

            let plainLines = plain.lines(check: false)
            #expect(plain.exitStatus(check: false) == 1)
            #expect(
                plainLines.contains("conflict   \(name).a_1  declared { a: 1 }, live { b: 1 }"),
                "\(plainLines)")
            #expect(
                plainLines.contains("conflict   \(name).b_1  declared { b: 1 }, live { a: 1 }"),
                "\(plainLines)")
            #expect(
                plainLines.contains("2 conflicts; rerun with --force to drop and recreate (data-affecting)"),
                "\(plainLines)")
            #expect(try await rawIndexes(of: name, on: db) == before)

            let forced = try await IndexPreparer.prepare(
                models: [ForceSwap.self], on: db, options: .init(force: true))

            let lines = forced.lines(check: false)
            #expect(forced.exitStatus(check: false) == 0, "\(lines)")
            #expect(lines.contains("drop       \(name).a_1  { b: 1 }"), "\(lines)")
            #expect(lines.contains("drop       \(name).b_1  { a: 1 }"), "\(lines)")
            #expect(lines.contains("create     \(name).a_1  { a: 1 }"), "\(lines)")
            #expect(lines.contains("create     \(name).b_1  { b: 1 }"), "\(lines)")
            #expect(
                !lines.contains {
                    $0.hasPrefix("error ") || $0.hasPrefix("restore") || $0.hasPrefix("lost ")
                },
                "\(lines)")
            #expect(
                try await listed(name, on: db) == [
                    Listed(name: "_id_", keys: ["_id"], unique: nil, sparse: nil),
                    Listed(name: "a_1", keys: ["a"], unique: nil, sparse: nil),
                    Listed(name: "b_1", keys: ["b"], unique: nil, sparse: nil),
                ])
            #expect(try await !hasProofIndex(name, on: db))

            let again = try await IndexPreparer.prepare(models: [ForceSwap.self], on: db, options: .init())
            #expect(again.lines(check: false) == ["nothing to do"])
        }
    }

    @Test("--force resolves three live indexes named in a cycle")
    func forceResolvesThreeLiveIndexesNamedInACycle() async throws {
        try await withCollection(ForceSwapCycle.collection) { db in
            let name = ForceSwapCycle.collection
            let collection = db.mongo[name]
            #expect(try await listed(name, on: db) == nil)
            try await collection.createIndex(named: "a_1", keys: ["b": 1])
            try await collection.createIndex(named: "b_1", keys: ["c": 1])
            try await collection.createIndex(named: "c_1", keys: ["a": 1])
            _ = try await collection.insert(["_id": ObjectID(), "a": "x", "b": "y", "c": "z"])

            let forced = try await IndexPreparer.prepare(
                models: [ForceSwapCycle.self], on: db, options: .init(force: true))

            let lines = forced.lines(check: false)
            #expect(forced.exitStatus(check: false) == 0, "\(lines)")
            #expect(
                try await listed(name, on: db) == [
                    Listed(name: "_id_", keys: ["_id"], unique: nil, sparse: nil),
                    Listed(name: "a_1", keys: ["a"], unique: nil, sparse: nil),
                    Listed(name: "b_1", keys: ["b"], unique: nil, sparse: nil),
                    Listed(name: "c_1", keys: ["c"], unique: nil, sparse: nil),
                ])
            #expect(try await !hasProofIndex(name, on: db))
        }
    }

    @Test("--force resolves a chain whose blocked index is declared first")
    func forceResolvesAChainWhoseBlockedIndexIsDeclaredFirst() async throws {
        try await withCollection(ForceSwapChain.collection) { db in
            let name = ForceSwapChain.collection
            let collection = db.mongo[name]
            #expect(try await listed(name, on: db) == nil)
            // `b_1 { b: 1 }`, declared first, is refused by `a_1 { b: 1 }`
            // until that is dropped too.
            try await collection.createIndex(named: "a_1", keys: ["b": 1])
            try await collection.createIndex(named: "b_1", keys: ["c": 1])
            _ = try await collection.insert(["_id": ObjectID(), "a": "x", "b": "y", "c": "z"])

            let forced = try await IndexPreparer.prepare(
                models: [ForceSwapChain.self], on: db, options: .init(force: true))

            let lines = forced.lines(check: false)
            #expect(forced.exitStatus(check: false) == 0, "\(lines)")
            #expect(
                try await listed(name, on: db) == [
                    Listed(name: "_id_", keys: ["_id"], unique: nil, sparse: nil),
                    Listed(name: "a_1", keys: ["a"], unique: nil, sparse: nil),
                    Listed(name: "b_1", keys: ["b"], unique: nil, sparse: nil),
                ])
            #expect(try await !hasProofIndex(name, on: db))
        }
    }

    @Test("a refused create puts back every index dropped for it")
    func aRefusedCreatePutsBackEveryIndexDroppedForIt() async throws {
        try await withCollection(ForceSwapRestored.collection) { db in
            let name = ForceSwapRestored.collection
            let collection = db.mongo[name]
            #expect(try await listed(name, on: db) == nil)
            try await collection.createIndex(named: "a_1", keys: ["b": 1])
            try await collection.createIndex(named: "b_1", keys: ["a": 1])
            // `a_1 { a: 1 } unique sparse` is refused; it is not proved.
            _ = try await collection.insert(["_id": ObjectID(), "a": "same", "b": "x"])
            _ = try await collection.insert(["_id": ObjectID(), "a": "same", "b": "y"])
            let before = try #require(try await rawIndexes(of: name, on: db))

            let report = try await IndexPreparer.prepare(
                models: [ForceSwapRestored.self], on: db, options: .init(force: true))

            let lines = report.lines(check: false)
            #expect(report.exitStatus(check: false) == 1)
            let error = try #require(lines.first { $0.hasPrefix("error ") }, "\(lines)")
            #expect(error.contains("\(name).a_1"), "\(error)")
            #expect(error.contains("E11000"), "\(error)")
            #expect(lines.contains("restore    \(name).a_1  { b: 1 }"), "\(lines)")
            #expect(lines.contains("restore    \(name).b_1  { a: 1 }"), "\(lines)")
            #expect(!lines.contains { $0.hasPrefix("lost ") || $0.hasPrefix("create ") }, "\(lines)")
            #expect(
                lines.contains(
                    "stopped at the error; dropped before it: \(name).a_1 (restored), \(name).b_1 (restored); "
                        + "created before it: nothing"), "\(lines)")
            #expect(lines.contains("restored 2 indexes"), "\(lines)")
            // Also proves the proof of `b_1` was dropped.
            #expect(try await rawIndexes(of: name, on: db) == before)
        }
    }

    @Test("a replaced index is not put back when a later create is refused")
    func aReplacedIndexIsNotPutBackWhenALaterCreateIsRefused() async throws {
        try await withCollection(ForceSwapLost.collection) { db in
            let name = ForceSwapLost.collection
            let collection = db.mongo[name]
            #expect(try await listed(name, on: db) == nil)
            try await collection.createIndex(named: "a_1", keys: ["b": 1])
            try await collection.createIndex(named: "b_1", keys: ["a": 1])
            // `a_1 { a: 1 }` is created; `b_1 { b: 1 } unique sparse` is
            // refused, and `b_1 { a: 1 }` cannot come back beside `a_1`.
            _ = try await collection.insert(["_id": ObjectID(), "a": "x", "b": "same"])
            _ = try await collection.insert(["_id": ObjectID(), "a": "y", "b": "same"])

            let report = try await IndexPreparer.prepare(
                models: [ForceSwapLost.self], on: db, options: .init(force: true))

            let lines = report.lines(check: false)
            #expect(report.exitStatus(check: false) == 1)
            #expect(lines.contains("create     \(name).a_1  { a: 1 }"), "\(lines)")
            let error = try #require(lines.first { $0.hasPrefix("error ") }, "\(lines)")
            #expect(error.contains("\(name).b_1"), "\(error)")
            #expect(error.contains("E11000"), "\(error)")
            let lost = lines.filter { $0.hasPrefix("lost ") }
            #expect(lost.count == 1, "\(lines)")
            #expect(
                lost.first?.hasPrefix(
                    "lost       \(name).b_1  { a: 1 }; dropped, and the server refused to put it back: ")
                    == true,
                "\(lines)")
            #expect(lost.first?.contains("code 85") == true, "\(lines)")
            #expect(!lines.contains { $0.hasPrefix("restore") }, "\(lines)")
            #expect(!lines.contains { $0.contains("code 86") }, "\(lines)")
            #expect(
                lines.contains(
                    "stopped at the error; dropped before it: \(name).a_1, \(name).b_1; "
                        + "created before it: \(name).a_1"), "\(lines)")
            let after = try #require(try await listed(name, on: db))
            #expect(after.map(\.name) == ["_id_", "a_1"])
            #expect(after.first { $0.name == "a_1" }?.keys == ["a"])
        }
    }
}

import CumulusTesting
import Foundation
import MongoClient
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// Text search against a real server (#108, ADR 0016): `db prepare` creating
// and reading back a text index, and `Query.text(_:)` as a filter that keeps
// the query's sort. Every case owns a `text_*` collection, is its only
// writer, and drops it at the start and the end.

@Model("text_posts")
private struct Post: Equatable {
    var id: ObjectID
    var title: String
    var subtitle: String?
    var bodyPlain: String
    var publishedAt: Date

    static var indexes: [Index<Post>] {
        [
            Index(\.publishedAt),
            .text(\.title, \.subtitle, \.bodyPlain, weights: [\.title: 10, \.subtitle: 5]),
        ]
    }
}

@Model("text_prepare")
private struct PreparedPost {
    var id: ObjectID
    var title: String
    var subtitle: String?
    var bodyPlain: String

    static var indexes: [Index<PreparedPost>] {
        [.text(\.title, \.subtitle, \.bodyPlain, weights: [\.title: 10, \.subtitle: 5])]
    }
}

@Model("text_other_name")
private struct OtherNamePost {
    var id: ObjectID
    var title: String
    var subtitle: String?
    var bodyPlain: String

    static var indexes: [Index<OtherNamePost>] {
        [.text(\.title, \.subtitle, \.bodyPlain, weights: [\.title: 10, \.subtitle: 5])]
    }
}

@Model("text_compound")
private struct CompoundPost {
    var id: ObjectID
    var title: String
    var subtitle: String?
    var bodyPlain: String

    static var indexes: [Index<CompoundPost>] {
        [.text(\.title, \.subtitle, \.bodyPlain, weights: [\.title: 10, \.subtitle: 5])]
    }
}

@Model("text_weights")
private struct WeightedPost {
    var id: ObjectID
    var title: String
    var subtitle: String?
    var bodyPlain: String

    static var indexes: [Index<WeightedPost>] {
        [.text(\.title, \.subtitle, \.bodyPlain, weights: [\.title: 10, \.subtitle: 5])]
    }
}

/// The three probe documents, newest first, with whole-second dates (BSON
/// stores milliseconds) three, two and one days back:
///
/// | title               | subtitle | bodyPlain                         |
/// |---------------------|----------|-----------------------------------|
/// | Swift on the server | vapor    | Building with Vapor and MongoDB   |
/// | Swifts migrate      | —        | Birds, not code                   |
/// | Mongo notes         | indexes  | Text indexes and $text with vapor |
///
/// "Swift on the server" is the newest (one day back).
private struct Seed {
    func posts() -> [Post] {
        let now = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
        let day: TimeInterval = 86_400
        return [
            Post(
                id: ObjectID(), title: "Swift on the server", subtitle: "vapor",
                bodyPlain: "Building with Vapor and MongoDB", publishedAt: now - day),
            Post(
                id: ObjectID(), title: "Swifts migrate", subtitle: nil, bodyPlain: "Birds, not code",
                publishedAt: now - 2 * day),
            Post(
                id: ObjectID(), title: "Mongo notes", subtitle: "indexes",
                bodyPlain: "Text indexes and $text with vapor", publishedAt: now - 3 * day),
        ]
    }
}

/// `listIndexes` on `collection` as the raw documents the server answers,
/// or `nil` when the collection does not exist — the one oracle that shows
/// every key, `textIndexVersion` included.
private func rawIndexes(of collection: String, on db: Database) async throws -> [Document]? {
    struct ListIndexes: Encodable { let listIndexes: String }
    do {
        let connection = try await db.mongo.pool.next(for: .basic)
        let reply = try await connection.executeCodable(
            ListIndexes(listIndexes: collection), decodeAs: MongoCursorResponse.self,
            namespace: db.mongo.commandNamespace, sessionId: nil, logMetadata: db.mongo.logMetadata,
            traceLabel: "ListIndexes<\(collection)>")
        return reply.cursor.firstBatch
    } catch  where IndexPreparer.isNamespaceNotFound(error) {
        return nil
    }
}

/// The listed index names, sorted, through MongoKitten's own decoder — an
/// oracle independent of `IndexPreparer`.
private func listedNames(_ collection: String, on db: Database) async throws -> [String]? {
    do {
        return try await db.mongo[collection].listIndexes().drain().map(\.name).sorted()
    } catch  where IndexPreparer.isNamespaceNotFound(error) {
        return nil
    }
}

/// A listed number as `Int` — the server answers `Int32`.
private func int(_ value: Primitive) -> Int? {
    switch value {
    case let value as Int32: Int(value)
    case let value as Int: value
    case let value as Double: Int(exactly: value)
    default: nil
    }
}

/// Connects, resets `collection`, runs `body`, and drops it again.
private func withCollection(
    _ collection: String, _ body: (Database) async throws -> Void
) async throws {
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

/// `withCollection` on `text_posts`, with its indexes prepared and the
/// three seed posts inserted.
private func withPosts(_ body: (Database) async throws -> Void) async throws {
    try await withCollection(Post.collection) { db in
        let report = try await IndexPreparer.prepare(models: [Post.self], on: db, options: .init())
        #expect(report.exitStatus(check: false) == 0, "\(report.lines(check: false))")
        _ = try await db.mongo[Post.collection].insertManyEncoded(Seed().posts())
        try await body(db)
    }
}

private let declaredLine =
    "text { bodyPlain: 1, subtitle: 5, title: 10 } in english"

@Suite(
    "Text search against MongoDB", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct TextSearchIntegrationTests {
    // MARK: Search

    @Test("a one-word search returns exactly the matching posts, in the query's sort")
    func oneWordSearchIsNewestFirst() async throws {
        try await withPosts { db async throws in
            let newest = try await Post.sort(\.publishedAt, .descending).text("swift").all(on: db)
            #expect(newest.map(\.title) == ["Swift on the server", "Swifts migrate"])
            // The query's sort orders the matches, not a relevance score.
            let oldest = try await Post.sort(\.publishedAt).text("swift").all(on: db)
            #expect(oldest.map(\.title) == ["Swifts migrate", "Swift on the server"])
        }
    }

    @Test("a two-word search returns only the posts holding both words")
    func twoWordSearchRequiresBothWords() async throws {
        try await withPosts { db async throws in
            let byDate = Post.sort(\.publishedAt, .descending)
            // `vapor` is matched through the subtitle.
            #expect(try await byDate.text("swift vapor").all(on: db).map(\.title) == ["Swift on the server"])
            #expect(try await byDate.text("vapor swift").all(on: db).map(\.title) == ["Swift on the server"])
            // No post holds both. (Not `swift mongo`: a quoted token matches
            // as a substring, and "MongoDB" holds "mongo".)
            #expect(try await byDate.text("swift notes").all(on: db).isEmpty)
        }
    }

    @Test("operators in the search are inert")
    func operatorsAreInert() async throws {
        try await withPosts { db async throws in
            let byDate = Post.sort(\.publishedAt, .descending)
            #expect(try await byDate.text("-swift").all(on: db).isEmpty)
            #expect(
                try await byDate.text("\"swift\"").all(on: db).map(\.title) == [
                    "Swift on the server", "Swifts migrate",
                ])
        }
    }

    @Test("every terminal honours the search")
    func terminalsHonourTheFilter() async throws {
        try await withPosts { db async throws in
            let vapor = Post.sort(\.publishedAt, .descending).text("vapor")
            #expect(try await vapor.count(on: db) == 2)
            #expect(try await vapor.exists(on: db))
            #expect(try await vapor.first(on: db)?.title == "Swift on the server")
            #expect(try await vapor.find(\.title, "Mongo notes", on: db).title == "Mongo notes")
            await #expect(throws: ModelNotFound<Post>.self) {
                try await vapor.find(\.title, "Swifts migrate", on: db)
            }
            #expect(try await vapor.count(groupedBy: \.subtitle, on: db) == ["vapor": 1, "indexes": 1])
        }
    }

    @Test("skip and limit page through a search")
    func pagingComposes() async throws {
        try await withPosts { db async throws in
            let vapor = Query<Post>().text("vapor").sort(\.publishedAt, .descending)
            #expect(try await vapor.skip(1).limit(1).all(on: db).map(\.title) == ["Mongo notes"])
            #expect(try await vapor.skip(2).exists(on: db) == false)
        }
    }

    @Test("a blank search issues no command and matches nothing")
    func blankSearchIssuesNoCommand() async throws {
        // Half one: a handle whose pool is closed. The driver refuses any
        // command on it at once (`MongoError`, `.connectionClosed`), so a
        // terminal that returns cleanly sent nothing.
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)
            await db.close()
            // Positive control: the handle demonstrably fails when touched.
            await #expect(throws: (any Error).self) { try await Post.all(on: db) }

            for blank in ["", "   ", "\""] {
                let query = Post.sort(\.publishedAt, .descending).text(blank)
                #expect(try await query.all(on: db) == [])
                #expect(try await query.first(on: db) == nil)
                #expect(try await query.count(on: db) == 0)
                #expect(try await query.exists(on: db) == false)
                #expect(try await query.skip(5).exists(on: db) == false)
                #expect(try await query.count(groupedBy: \.subtitle, on: db) == [:])
                await #expect(throws: ModelNotFound<Post>.self) {
                    try await query.find(\.title, "x", on: db)
                }
                // #295, ADR 0046: the write and the walks send nothing either.
                #expect(try await query.updateAll(.set(\.title, to: "x"), on: db) == 0)
                var batches = 0
                for try await _ in query.batches(of: 2, on: db) { batches += 1 }
                #expect(batches == 0)
                var posts = 0
                for try await _ in query.each(on: db) { posts += 1 }
                #expect(posts == 0)
            }
        }

        // Half two: on a live, seeded handle, blank is none, not everything.
        try await withPosts { db async throws in
            #expect(try await Post.sort(\.publishedAt, .descending).text("").all(on: db) == [])
            #expect(
                try await Post.sort(\.publishedAt, .descending).text("swift").all(on: db).isEmpty == false)
        }
    }

    // MARK: db prepare

    @Test("db prepare creates the text index once")
    func dbPrepareCreatesTheTextIndexOnce() async throws {
        try await withCollection(PreparedPost.collection) { db in
            #expect(try await rawIndexes(of: PreparedPost.collection, on: db) == nil)

            let report = try await IndexPreparer.prepare(
                models: [PreparedPost.self], on: db, options: .init())

            #expect(report.exitStatus(check: false) == 0)
            let lines = report.lines(check: false)
            #expect(
                lines.contains(
                    "create     text_prepare.title_text_subtitle_text_bodyPlain_text  \(declaredLine)"),
                "\(lines)")
            #expect(
                try await listedNames(PreparedPost.collection, on: db) == [
                    "_id_", "title_text_subtitle_text_bodyPlain_text",
                ])
            let raw = try #require(
                try await rawIndexes(of: PreparedPost.collection, on: db)?.first {
                    $0["name"] as? String == "title_text_subtitle_text_bodyPlain_text"
                })
            let key = try #require(raw["key"] as? Document)
            #expect(key.keys == ["_fts", "_ftsx"])
            #expect(key["_fts"] as? String == "text")
            #expect(int(try #require(key["_ftsx"])) == 1)
            let weights = try #require(raw["weights"] as? Document)
            #expect(weights.keys == ["bodyPlain", "subtitle", "title"])
            #expect(weights.values.map { int($0) } == [1, 5, 10])
            #expect(raw["default_language"] as? String == "english")
            #expect(raw["language_override"] as? String == "language")
            #expect(int(try #require(raw["textIndexVersion"])) == 3)

            let live = try #require(try await IndexPreparer.liveIndexes(of: PreparedPost.collection, on: db))
            let text = try #require(live.first { $0.name == "title_text_subtitle_text_bodyPlain_text" })
            #expect(text.keys == TextIndexSettings.keys)
            #expect(text.options == [])
            #expect(text.text?.weights == ["bodyPlain": 1, "subtitle": 5, "title": 10])

            let second = try await IndexPreparer.prepare(
                models: [PreparedPost.self], on: db, options: .init())
            #expect(second.lines(check: false) == ["nothing to do"])
            #expect(second.exitStatus(check: false) == 0)

            let checked = try await IndexPreparer.prepare(
                models: [PreparedPost.self], on: db, options: .init(check: true))
            #expect(checked.exitStatus(check: true) == 0)
        }
    }

    @Test("a live text index under another name is a conflict; --force replaces it")
    func aLiveTextIndexUnderAnotherNameIsAConflict() async throws {
        try await withCollection(OtherNamePost.collection) { db in
            #expect(try await listedNames(OtherNamePost.collection, on: db) == nil)
            try await db.mongo[OtherNamePost.collection].createIndexes([
                CreateIndexes.Index(named: "body_text", keys: ["bodyPlain": "text"])
            ])
            let before = try await rawIndexes(of: OtherNamePost.collection, on: db)

            let checked = try await IndexPreparer.prepare(
                models: [OtherNamePost.self], on: db, options: .init(check: true))

            #expect(checked.exitStatus(check: true) == 1)
            let lines = checked.lines(check: true)
            #expect(
                lines.contains(
                    "conflict   text_other_name.title_text_subtitle_text_bodyPlain_text  declared \(declaredLine), "
                        + "live body_text text { bodyPlain: 1 } in english"), "\(lines)")
            #expect(try await rawIndexes(of: OtherNamePost.collection, on: db) == before)

            let forced = try await IndexPreparer.prepare(
                models: [OtherNamePost.self], on: db, options: .init(force: true))

            let forcedLines = forced.lines(check: false)
            #expect(
                forcedLines.contains("drop       text_other_name.body_text  text { bodyPlain: 1 } in english")
            )
            #expect(
                forcedLines.contains(
                    "create     text_other_name.title_text_subtitle_text_bodyPlain_text  \(declaredLine)"),
                "\(forcedLines)")
            #expect(forced.exitStatus(check: false) == 0)
            #expect(
                try await listedNames(OtherNamePost.collection, on: db) == [
                    "_id_", "title_text_subtitle_text_bodyPlain_text",
                ])
            #expect(
                try await listedNames(OtherNamePost.collection, on: db)?
                    .contains { $0.hasPrefix(IndexPlan.proofPrefix) } == false)

            let again = try await IndexPreparer.prepare(
                models: [OtherNamePost.self], on: db, options: .init())
            #expect(again.lines(check: false) == ["nothing to do"])
        }
    }

    @Test("a live compound text index under another name is a conflict; --force replaces it")
    func aLiveCompoundTextIndexUnderAnotherNameIsAConflict() async throws {
        // The prefix and suffix shapes; the server refuses the declared
        // create beside either with 67, not 85, and their key lists never
        // equal the declared one's.
        let shapes: [(keys: Document, name: String, braces: String)] = [
            (
                ["publishedAt": 1, "bodyPlain": "text"], "publishedAt_1_bodyPlain_text",
                "{ publishedAt: 1, _fts: text, _ftsx: 1 }"
            ),
            (
                ["bodyPlain": "text", "publishedAt": 1], "bodyPlain_text_publishedAt_1",
                "{ _fts: text, _ftsx: 1, publishedAt: 1 }"
            ),
        ]
        for shape in shapes {
            try await withCollection(CompoundPost.collection) { db in
                #expect(try await listedNames(CompoundPost.collection, on: db) == nil)
                try await db.mongo[CompoundPost.collection].createIndexes([
                    CreateIndexes.Index(named: shape.name, keys: shape.keys)
                ])
                // The name is the server's own default for that key order.
                #expect(try await listedNames(CompoundPost.collection, on: db) == ["_id_", shape.name])
                let before = try await rawIndexes(of: CompoundPost.collection, on: db)
                let liveLine = "\(shape.braces) text { bodyPlain: 1 } in english"
                let conflictLine =
                    "conflict   text_compound.title_text_subtitle_text_bodyPlain_text  declared \(declaredLine), "
                    + "live \(shape.name) \(liveLine)"

                let checked = try await IndexPreparer.prepare(
                    models: [CompoundPost.self], on: db, options: .init(check: true))
                #expect(checked.exitStatus(check: true) == 1)
                let checkedLines = checked.lines(check: true)
                #expect(checkedLines.contains(conflictLine), "\(checkedLines)")
                #expect(!checkedLines.contains { $0.contains("undeclared") }, "\(checkedLines)")
                #expect(!checkedLines.contains { $0.contains("would create") }, "\(checkedLines)")
                #expect(try await rawIndexes(of: CompoundPost.collection, on: db) == before)

                let plain = try await IndexPreparer.prepare(
                    models: [CompoundPost.self], on: db, options: .init())
                #expect(plain.exitStatus(check: false) == 1)
                #expect(plain.error == nil, "\(plain.lines(check: false))")
                #expect(!plain.lines(check: false).contains { $0.contains("error") })
                #expect(try await rawIndexes(of: CompoundPost.collection, on: db) == before)

                let pruned = try await IndexPreparer.prepare(
                    models: [CompoundPost.self], on: db, options: .init(prune: true))
                #expect(pruned.exitStatus(check: false) == 1)
                #expect(pruned.lines(check: false).contains(conflictLine), "\(pruned.lines(check: false))")
                #expect(try await rawIndexes(of: CompoundPost.collection, on: db) == before)

                let forced = try await IndexPreparer.prepare(
                    models: [CompoundPost.self], on: db, options: .init(force: true))
                let forcedLines = forced.lines(check: false)
                #expect(
                    forcedLines.contains("drop       text_compound.\(shape.name)  \(liveLine)"),
                    "\(forcedLines)")
                #expect(
                    forcedLines.contains(
                        "create     text_compound.title_text_subtitle_text_bodyPlain_text  \(declaredLine)"),
                    "\(forcedLines)")
                #expect(forced.exitStatus(check: false) == 0)
                #expect(
                    try await listedNames(CompoundPost.collection, on: db) == [
                        "_id_", "title_text_subtitle_text_bodyPlain_text",
                    ])
                #expect(
                    try await listedNames(CompoundPost.collection, on: db)?
                        .contains { $0.hasPrefix(IndexPlan.proofPrefix) } == false)

                let again = try await IndexPreparer.prepare(
                    models: [CompoundPost.self], on: db, options: .init())
                #expect(again.lines(check: false) == ["nothing to do"])
            }
        }
    }

    @Test("a text index with other weights is a conflict")
    func aTextIndexWithOtherWeightsIsAConflict() async throws {
        try await withCollection(WeightedPost.collection) { db in
            #expect(try await listedNames(WeightedPost.collection, on: db) == nil)
            var other = CreateIndexes.Index(
                named: "title_text_subtitle_text_bodyPlain_text",
                keys: ["title": "text", "subtitle": "text", "bodyPlain": "text"])
            other.weights = ["title": 1]
            try await db.mongo[WeightedPost.collection].createIndexes([other])
            let before = try await rawIndexes(of: WeightedPost.collection, on: db)

            let checked = try await IndexPreparer.prepare(
                models: [WeightedPost.self], on: db, options: .init(check: true))

            #expect(checked.exitStatus(check: true) == 1)
            let lines = checked.lines(check: true)
            #expect(
                lines.contains(
                    "conflict   text_weights.title_text_subtitle_text_bodyPlain_text  declared \(declaredLine), "
                        + "live text { bodyPlain: 1, subtitle: 1, title: 1 } in english"), "\(lines)")

            let plain = try await IndexPreparer.prepare(models: [WeightedPost.self], on: db, options: .init())
            #expect(plain.exitStatus(check: false) == 1)
            #expect(try await rawIndexes(of: WeightedPost.collection, on: db) == before)
        }
    }
}

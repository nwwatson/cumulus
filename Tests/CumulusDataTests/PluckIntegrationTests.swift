import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `Query.pluck` against a real server (#515, ADR 0102). The suite is the only
// writer of `pluck_probe` and drops it at the start and the end of every
// case. Raw documents stand for ones stored before a field existed.

@Embedded
private struct PluckFont: Equatable {
    var family = "Inter"
    var weight: Int?
    var size: Int
}

@Embedded
private struct PluckTheme: Equatable {
    var name = "plain"
    var font: PluckFont = PluckFont(family: "Default", weight: 7, size: 1)
}

private let answer = 42

@Model("pluck_probe")
private struct Probe: Equatable {
    static let limit = 5

    var id: ObjectID
    var slug: String
    var loves: Int = 3
    var score: Int = limit + 1
    var luck: Int? = answer
    var note: String?
    var tags: [String] = []
    var status: Status = .draft
    var token: String = UUID().uuidString
    var theme: PluckTheme = PluckTheme(name: "whole")
    var required: PluckTheme
    var maybe: PluckTheme?

    enum Status: String, Codable, Sendable { case draft, live }

    static var indexes: [Index<Probe>] { [.text(\.slug)] }
}

private func probe(_ slug: String, loves: Int, note: String? = nil) -> Probe {
    Probe(
        id: ObjectID(), slug: slug, loves: loves, note: note, tags: [slug], status: .live,
        required: PluckTheme(name: "r-\(slug)", font: PluckFont(size: loves)))
}

private func withProbes(_ body: (Database, [Probe]) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async { try? await db.mongo[Probe.collection].drop() }
        await drop()
        do {
            let probes = [probe("a", loves: 1, note: "x"), probe("b", loves: 2), probe("c", loves: 2)]
            try await Probe.insert(probes, on: db)
            try await body(db, probes)
        } catch {
            await drop()
            throw error
        }
        await drop()
    }
}

/// Replaces every probe with one raw document.
private func store(_ document: Document, on db: Database) async throws {
    try await Query<Probe>().deleteAllProbes(on: db)
    try await db.mongo[Probe.collection].insert(document)
}

extension Query where M == Probe {
    fileprivate func deleteAllProbes(on db: Database) async throws {
        _ = try await db.mongo[Probe.collection].deleteAll(where: [:] as Document)
    }
}

@Suite(
    "pluck integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct PluckIntegrationTests {
    @Test("one field comes back typed, in sort order, duplicates kept")
    func oneField() async throws {
        try await withProbes { db, probes async throws in
            let ids = try await Query<Probe>().sort(\.slug, .descending).pluck(\.id, on: db)
            #expect(ids == probes.reversed().map(\.id))
            let loves: [Int] = try await Query<Probe>().sort(\.slug).pluck(\.loves, on: db)
            #expect(loves == [1, 2, 2])
            // `Set(…)` around the call must infer its element (ADR 0102 §1).
            let distinct = Set(try await Query<Probe>().pluck(\.loves, on: db))
            #expect(distinct == [1, 2])
        }
    }

    @Test("two and more fields come back as tuples in the order asked for")
    func severalFields() async throws {
        try await withProbes { db, probes async throws in
            let pairs = try await Query<Probe>().sort(\.slug).pluck(\.id, \.loves, on: db)
            #expect(pairs.map(\.0) == probes.map(\.id))
            #expect(pairs.map(\.1) == [1, 2, 2])

            let rows = try await Probe.where(\.slug == "a")
                .pluck(\.note, \.slug, \.status, \.tags, \.required.name, on: db)
            let row = try #require(rows.first)
            #expect(rows.count == 1)
            #expect(row.0 == "x")
            #expect(row.1 == "a")
            #expect(row.2 == .live)
            #expect(row.3 == ["a"])
            #expect(row.4 == "r-a")
        }
    }

    @Test("filter, skip and limit apply")
    func filterSkipAndLimitApply() async throws {
        try await withProbes { db, _ async throws in
            #expect(try await Probe.where(\.loves == 2).sort(\.slug).pluck(\.slug, on: db) == ["b", "c"])
            #expect(try await Query<Probe>().sort(\.slug).skip(1).limit(1).pluck(\.slug, on: db) == ["b"])
            #expect(try await Probe.where(\.slug == "zzz").pluck(\.slug, on: db).isEmpty)
        }
    }

    @Test("embedded fields, a whole embedded value, and one inside the other in one call")
    func embeddedFields() async throws {
        try await withProbes { db, probes async throws in
            let query = Query<Probe>().sort(\.slug)
            #expect(try await query.pluck(\.required.font.size, on: db) == [1, 2, 2])
            #expect(try await query.pluck(\.required, on: db) == probes.map(\.required))
            // The server refuses a projection holding both paths.
            let rows = try await query.pluck(\.required, \.required.name, \.required.font.size, on: db)
            #expect(rows.map(\.0) == probes.map(\.required))
            #expect(rows.map(\.1) == ["r-a", "r-b", "r-c"])
            #expect(rows.map(\.2) == [1, 2, 2])
        }
    }

    @Test("a nil optional is nil, and the key is missing in storage")
    func nilOptional() async throws {
        try await withProbes { db, _ async throws in
            #expect(try await Query<Probe>().sort(\.slug).pluck(\.note, on: db) == ["x", nil, nil])
        }
    }

    /// What `pluck` gives for `keyPath` on a stored document equals what a
    /// whole read gives.
    private func agrees<V: Decodable & Sendable & Equatable>(
        _ keyPath: KeyPath<Probe, V> & Sendable, _ expected: V, on db: Database
    ) async throws {
        let plucked = try await Query<Probe>().pluck(keyPath, on: db)
        #expect(plucked == [expected], "\(keyPath)")
        let whole = try await Query<Probe>().all(on: db).map { $0[keyPath: keyPath] }
        #expect(plucked == whole, "\(keyPath)")
    }

    @Test("missing keys read as in a whole read: declared default, then nil", arguments: [false, true])
    func missingKeysReadAsDefaults(storedAsNull: Bool) async throws {
        try await withProbes { db, _ async throws in
            var document: Document = [
                "_id": ObjectID(), "slug": "old",
                "required": ["font": ["size": 9] as Document] as Document,
            ]
            if storedAsNull {
                for key in ["loves", "score", "luck", "note", "tags", "status", "theme", "maybe"] {
                    document[key] = Null()
                }
            }
            try await store(document, on: db)

            try await agrees(\.loves, 3, on: db)
            try await agrees(\.score, 6, on: db)
            try await agrees(\.luck, 42, on: db)
            try await agrees(\.note, nil, on: db)
            try await agrees(\.tags, [], on: db)
            try await agrees(\.status, .draft, on: db)
            try await agrees(\.maybe, nil, on: db)
            // The whole sub-document is missing: the parent's default speaks.
            try await agrees(\.theme, PluckTheme(name: "whole"), on: db)
            try await agrees(\.theme.name, "whole", on: db)
            try await agrees(\.theme.font.family, "Default", on: db)
            try await agrees(\.theme.font.weight, 7, on: db)
            // It is stored without some keys: its own type's defaults do.
            try await agrees(\.required.name, "plain", on: db)
            try await agrees(\.required.font.family, "Inter", on: db)
            try await agrees(\.required.font.weight, nil, on: db)
            try await agrees(\.required.font.size, 9, on: db)
        }
    }

    @Test("a sub-document missing inside a stored one takes the middle type's default")
    func missingMiddleSubDocument() async throws {
        try await withProbes { db, _ async throws in
            try await store(
                [
                    "_id": ObjectID(), "slug": "old", "required": [:] as Document,
                    "theme": ["name": "t"] as Document,
                ], on: db)
            try await agrees(\.theme.font.family, "Default", on: db)
            try await agrees(\.required.font.size, 1, on: db)
            try await agrees(\.theme.name, "t", on: db)
        }
    }

    @Test("a default is evaluated for each document, as a whole read evaluates it")
    func defaultsAreEvaluatedPerDocument() async throws {
        try await withProbes { db, _ async throws in
            _ = try await db.mongo[Probe.collection].updateMany(
                where: [:] as Document, to: ["$unset": ["token": ""] as Document] as Document)
            let tokens = Set(try await Query<Probe>().pluck(\.token, on: db))
            #expect(tokens.count == 3)
        }
    }

    @Test("a missing field with no default throws, naming the model and the key")
    func missingRequiredFieldThrows() async throws {
        try await withProbes { db, _ async throws in
            try await store(["_id": ObjectID(), "loves": 1], on: db)
            let error = await #expect(throws: PluckFailed<Probe>.self) {
                try await Query<Probe>().pluck(\.slug, on: db)
            }
            #expect(error?.field == "slug")
            #expect(
                error?.description
                    == "pluck on Probe: a document in \"pluck_probe\" has no \"slug\", which is not optional "
                    + "and has no default. Give the property a default, or store the field.")

            // An optional or a defaulted field inside a missing required
            // sub-document does not hide that the document cannot be read.
            for field in [\Probe.required.name, \Probe.required.font.family] {
                let nested = await #expect(throws: PluckFailed<Probe>.self) {
                    try await Query<Probe>().pluck(field, on: db)
                }
                #expect(nested?.field == "required")
            }
            await #expect(throws: PluckFailed<Probe>.self) {
                try await Query<Probe>().pluck(\.required.font.weight, on: db)
            }
        }
    }

    @Test("a stored value of another type throws")
    func wrongTypeThrows() async throws {
        try await withProbes { db, _ async throws in
            try await store(["_id": ObjectID(), "slug": "x", "loves": "many"], on: db)
            await #expect(throws: (any Error).self) { try await Query<Probe>().pluck(\.loves, on: db) }
        }
    }

    @Test("a blank text search returns nothing")
    func blankSearch() async throws {
        try await withProbes { db, _ async throws in
            #expect(try await Query<Probe>().text(" ").pluck(\.id, on: db).isEmpty)
            #expect(try await Query<Probe>().text(" ").pluck(\.id, \.slug, on: db).isEmpty)
        }
    }

    @Test("a KeyPath that is not a stored field traps")
    func computedKeyPathTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let db = try await TestDatabase.connect(to: TestDatabase.url)
            _ = try await Query<Probe>().pluck(\.slug.count, on: db)
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Probe has no stored field for"))
        #else
            _ = result
        #endif
    }
}

/// What is sent, which needs no database.
@Suite("pluck projection")
struct PluckProjectionTests {
    @Test("only the named fields are asked for, and _id only when named")
    func projection() {
        #expect(Query<Probe>.pluckProjection(["slug"]) == ["slug": Int32(1), "_id": Int32(0)])
        #expect(Query<Probe>.pluckProjection(["_id", "loves"]) == ["_id": Int32(1), "loves": Int32(1)])
        #expect(
            Query<Probe>.pluckProjection(["theme.name", "theme", "themes", "slug", "slug"])
                == ["theme": Int32(1), "themes": Int32(1), "slug": Int32(1), "_id": Int32(0)])
    }

    @Test("the id's own default is never a stand-in for a stored _id")
    func idHasNoDefault() {
        #expect(!MintsID.fieldDefaults.contains { $0.path.string == "_id" || $0.path.string == "id" })
        #expect(MintsID.fieldDefaults.map(\.path.string) == ["position"])
    }
}

@Model("mints_id")
private struct MintsID {
    var id: ObjectID = ObjectID()
    var position: Int = 0
}

import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// The query builder against a real server (#104, ADR 0013 §3–§5, §9): what
// the unit suites pin as documents, this suite pins as results. Its own
// model; no other suite touches its collection.
@Embedded private struct SEO: Equatable {
    var title = ""
}

@Model("articles")
private struct Article: Equatable {
    var id: ObjectID
    var title: String
    var status: Status = .draft
    var publishedAt: Date?
    var position: Int = 0
    var tags: [String] = []
    var authorID: ObjectID
    var categoryID: ObjectID?
    var seo: SEO = SEO()

    enum Status: String, Codable, Sendable { case draft, scheduled, published }
}

/// Ten documents, `position` 0…9, in one collection:
///
/// | pos | status    | publishedAt     | author | tags            | category |
/// |-----|-----------|-----------------|--------|-----------------|----------|
/// | 0   | published | past            | A      | swift, vapor    | one      |
/// | 1   | published | past            | B      | swift           | one      |
/// | 2   | published | past            | A      | mongo           | —        |
/// | 3   | scheduled | past            | B      | —               | —        |
/// | 4   | scheduled | past            | A      | vapor           | two      |
/// | 5   | draft     | past            | A      | —               | —        |
/// | 6   | scheduled | future          | B      | swift           | —        |
/// | 7   | published | future          | A      | —               | —        |
/// | 8   | draft     | (key absent)    | B      | —               | —        |
/// | 9   | draft     | null (raw)      | A      | —               | —        |
///
/// Position 3's SEO title is `"hero"`. Dates are whole seconds (BSON
/// stores milliseconds) so they round-trip exactly.
private struct Seed {
    let authorA = ObjectID()
    let authorB = ObjectID()
    let categoryOne = ObjectID()
    let categoryTwo = ObjectID()
    let ids = (0..<10).map { _ in ObjectID() }

    func articles() -> [Article] {
        let now = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
        let day: TimeInterval = 86_400
        let statuses: [Article.Status] = [
            .published, .published, .published, .scheduled, .scheduled, .draft, .scheduled, .published,
            .draft,
        ]
        let dates: [Date?] = (0..<6).map { now - Double(10 - $0) * day } + [now + day, now + 2 * day, nil]
        let authors = [authorA, authorB, authorA, authorB, authorA, authorA, authorB, authorA, authorB]
        let tags: [[String]] = [
            ["swift", "vapor"], ["swift"], ["mongo"], [], ["vapor"], [], ["swift"], [], [],
        ]
        let categories: [ObjectID?] = [categoryOne, categoryOne, nil, nil, categoryTwo, nil, nil, nil, nil]
        return (0..<9).map { i in
            Article(
                id: ids[i], title: "t\(i)", status: statuses[i], publishedAt: dates[i], position: i,
                tags: tags[i], authorID: authors[i], categoryID: categories[i],
                seo: SEO(title: i == 3 ? "hero" : ""))
        }
    }

    /// Resets the collection and writes the ten documents; position 9 is a
    /// raw document so its `publishedAt` is an explicit BSON null.
    func insert(into db: Database) async throws {
        let collection = db.mongo[Article.collection]
        try await collection.deleteAll(where: [:])
        _ = try await collection.insertManyEncoded(articles())
        _ = try await collection.insert([
            "_id": ids[9], "title": "t9", "status": "draft", "position": 9, "authorID": authorA,
            "publishedAt": Null(),
        ])
    }

    func positions(_ articles: [Article]) -> Set<Int> {
        Set(articles.map(\.position))
    }
}

@Suite(
    "Query against MongoDB", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct QueryIntegrationTests {
    /// Connects a fresh app, seeds the collection, and runs `body`.
    private func withSeed(_ body: (Database, Seed) async throws -> Void) async throws {
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)
            let seed = Seed()
            try await seed.insert(into: db)
            try await body(db, seed)
        }
    }

    @Test("sort, skip and limit page through in order")
    func sortSkipLimit() async throws {
        try await withSeed { db, _ async throws in
            let page = try await Article.sort(\.position).skip(3).limit(4).all(on: db)
            #expect(page.map(\.position) == [3, 4, 5, 6])
            let reversed = try await Article.sort(\.position, .descending).limit(3).skip(1).all(on: db)
            #expect(reversed.map(\.position) == [8, 7, 6])
            #expect(try await Article.all(on: db).count == 10)
        }
    }

    @Test("sort keys apply in call order")
    func sortKeysInCallOrder() async throws {
        try await withSeed { db, _ async throws in
            let sorted = try await Article.sort(\.authorID).sort(\.position, .descending).all(on: db)
            let byAuthor = Dictionary(grouping: sorted, by: \.authorID)
            for group in byAuthor.values {
                #expect(group.map(\.position) == group.map(\.position).sorted(by: >))
            }
            // The primary key groups each author's documents contiguously.
            #expect(sorted.map(\.authorID).chunked().count == 2)
        }
    }

    @Test("exists honours skip")
    func existsHonoursSkip() async throws {
        try await withSeed { db, _ async throws in
            #expect(try await Query<Article>().skip(9).exists(on: db))
            #expect(try await Query<Article>().skip(10).exists(on: db) == false)
            #expect(try await Article.where(\.title == "nope").exists(on: db) == false)
        }
    }

    @Test("first follows the sort and is nil on a miss")
    func firstFollowsSort() async throws {
        try await withSeed { db, _ async throws in
            #expect(try await Article.sort(\.position, .descending).first(on: db)?.position == 9)
            #expect(try await Article.sort(\.position).limit(5).first(on: db)?.position == 0)
            #expect(try await Article.where(\.title == "nope").first(on: db) == nil)
        }
    }

    @Test("find returns the match or throws ModelNotFound naming the whole filter")
    func findHitAndMiss() async throws {
        try await withSeed { db, seed async throws in
            let found = try await Article.find(\.title, "t3", on: db)
            #expect(found.id == seed.ids[3])
            #expect(try await Article.find(\.id, seed.ids[4], on: db).position == 4)
            #expect(try await Article.find(\.categoryID, seed.categoryTwo, on: db).position == 4)

            let error = await #expect(throws: ModelNotFound<Article>.self) {
                try await Article.where(\.status == .published).find(\.title, "t3", on: db)
            }
            #expect(error?.status == .notFound)
            #expect(error?.filter.contains("status") == true)
            #expect(error?.filter.contains("title") == true)
        }
    }

    @Test("count applies the filter and ignores skip and limit")
    func countIgnoresLimit() async throws {
        try await withSeed { db, _ async throws in
            #expect(try await Article.count(on: db) == 10)
            #expect(try await Query<Article>().skip(2).limit(3).count(on: db) == 10)
            #expect(try await Article.where(\.status == .draft).limit(1).count(on: db) == 3)
        }
    }

    @Test("count(groupedBy:) is the per-key total")
    func countGroupedBy() async throws {
        try await withSeed { db, seed async throws in
            let byAuthor = try await Query<Article>().count(groupedBy: \.authorID, on: db)
            #expect(byAuthor == [seed.authorA: 6, seed.authorB: 4])

            let live = try await Article.where(\.status == .published).count(groupedBy: \.authorID, on: db)
            #expect(live == [seed.authorA: 3, seed.authorB: 1])

            let byCategory = try await Query<Article>().count(groupedBy: \.categoryID, on: db)
            #expect(byCategory == [seed.categoryOne: 2, seed.categoryTwo: 1, nil: 7])
        }
    }

    @Test("an optional field's range excludes missing and null values")
    func optionalComparison() async throws {
        try await withSeed { db, seed async throws in
            // Position 8 was encoded from a nil: the key is absent, not null.
            let raw = try #require(try await db.mongo[Article.collection].findOne(["_id": seed.ids[8]]))
            #expect(raw.keys.contains("publishedAt") == false)
            let rawNull = try #require(try await db.mongo[Article.collection].findOne(["_id": seed.ids[9]]))
            #expect(rawNull["publishedAt"] is Null)

            let published = try await Article.where(\.publishedAt <= .now).all(on: db)
            #expect(seed.positions(published) == [0, 1, 2, 3, 4, 5])
            let future = try await Article.where(\.publishedAt > .now).all(on: db)
            #expect(seed.positions(future) == [6, 7])

            #expect(seed.positions(try await Article.where(\.publishedAt == nil).all(on: db)) == [8, 9])
            #expect(seed.positions(try await Article.where(\.publishedAt != nil).all(on: db)) == Set(0...7))
            #expect(
                seed.positions(try await Article.where(.exists(\.publishedAt)).all(on: db))
                    == Set(0...7).union([9]))
        }
    }

    @Test("the live scope's shape: status in a set and published in the past")
    func liveScope() async throws {
        try await withSeed { db, seed async throws in
            let live = Article.where(.in(\.status, [.published, .scheduled]), \.publishedAt <= .now)
            #expect(seed.positions(try await live.all(on: db)) == [0, 1, 2, 3, 4])
            #expect(
                seed.positions(try await Article.where(.in(\.status, [.published, .scheduled])).all(on: db))
                    == [0, 1, 2, 3, 4, 6, 7])
            #expect(
                seed.positions(try await Article.where(.notIn(\.status, [.draft])).all(on: db)) == [
                    0, 1, 2, 3, 4, 6, 7,
                ])
            #expect(try await live.where(\.id != seed.ids[0]).count(on: db) == 4)
        }
    }

    @Test("array, embedded and or predicates match")
    func arrayEmbeddedOr() async throws {
        try await withSeed { db, seed async throws in
            #expect(
                seed.positions(try await Article.where(.contains(\.tags, "swift")).all(on: db)) == [0, 1, 6])
            #expect(
                seed.positions(try await Article.where(.containsAny(\.tags, ["mongo", "vapor"])).all(on: db))
                    == [0, 2, 4])
            #expect(seed.positions(try await Article.where(\.seo.title == "hero").all(on: db)) == [3])
            #expect(
                seed.positions(try await Article.where(.or(\.position < 1, \.position >= 9)).all(on: db)) == [
                    0, 9,
                ])
            #expect(
                seed.positions(try await Article.where(.in(\.categoryID, [seed.categoryTwo])).all(on: db))
                    == [4])
            #expect(try await Article.where(\.id == seed.ids[2]).all(on: db).map(\.position) == [2])
            let noCategory: ObjectID? = nil
            #expect(try await Article.where(\.id == noCategory).all(on: db).isEmpty)
        }
    }

    @Test("byID keys a batched load")
    func byIDKeysABatchedLoad() async throws {
        try await withSeed { db, seed async throws in
            let wanted = [seed.ids[1], seed.ids[5]]
            let byID = try await Article.where(.in(\.id, wanted)).all(on: db).byID()
            #expect(byID.count == 2)
            #expect(byID[seed.ids[5]]?.position == 5)
        }
    }
}

extension Array where Element: Equatable {
    /// Runs of equal adjacent elements.
    fileprivate func chunked() -> [[Element]] {
        reduce(into: []) { runs, element in
            if runs.last?.last == element {
                runs[runs.count - 1].append(element)
            } else {
                runs.append([element])
            }
        }
    }
}

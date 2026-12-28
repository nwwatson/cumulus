import Foundation
import MongoKitten
import Testing
import Vapor

@testable import CumulusData

// A private model exercising every field shape the query builder handles:
// plain, optional, enum, array, reference id and embedded (#104, ADR 0013).
@Embedded private struct SEO: Equatable {
    var title = ""
}

@Model("articles")
private struct Article: Equatable {
    var id: ObjectID
    var title: String
    var status: Status = .draft
    var publishedAt: Date?
    var featured: Bool = false
    var position: Int = 0
    var tags: [String] = []
    var authorID: ObjectID
    var categoryID: ObjectID?
    var seo: SEO = SEO()

    enum Status: String, Codable, Sendable { case draft, scheduled, published }

    // Unit-only: never prepared. `text(_:)` needs a declared text index.
    static var indexes: [Index<Article>] { [.text(\.title, \.seo.title)] }
}

// No text index: `Plain.where(…).text(_:)` traps naming the model (ADR
// 0016 §3) — documented on `Query.text`, not pinned by an exit test.
@Model("unsearchable")
private struct Plain {
    var id: ObjectID
    var title: String
}

private let date = Date(timeIntervalSince1970: 1_700_000_000)
private let someID = ObjectID()
private let presentID: ObjectID? = someID
private let absentID: ObjectID? = nil

@Suite("Condition documents")
struct ConditionDocumentTests {
    // One statement per case: a single array literal of ~30 operator
    // expressions is more than the type checker solves in reasonable time.
    fileprivate static let cases: [(Condition<Article>, Document)] = {
        var cases: [(Condition<Article>, Document)] = []
        cases.append((\.title == "a", ["title": "a"]))
        cases.append((\.featured != true, ["featured": ["$ne": true] as Document]))
        cases.append((\.position < 3, ["position": ["$lt": 3] as Document]))
        cases.append((\.position <= 3, ["position": ["$lte": 3] as Document]))
        cases.append((\.position > 3, ["position": ["$gt": 3] as Document]))
        cases.append((\.position >= 3, ["position": ["$gte": 3] as Document]))
        cases.append((\.publishedAt == date, ["publishedAt": date]))
        cases.append((\.publishedAt != date, ["publishedAt": ["$ne": date] as Document]))
        cases.append((\.publishedAt < date, ["publishedAt": ["$lt": date] as Document]))
        cases.append((\.publishedAt <= date, ["publishedAt": ["$lte": date] as Document]))
        cases.append((\.publishedAt > date, ["publishedAt": ["$gt": date] as Document]))
        cases.append((\.publishedAt >= date, ["publishedAt": ["$gte": date] as Document]))
        cases.append((\.publishedAt == nil, ["publishedAt": Null()]))
        cases.append((\.publishedAt != nil, ["publishedAt": ["$ne": Null()] as Document]))
        cases.append((\.status == .published, ["status": "published"]))
        cases.append((\.id == someID, ["_id": someID]))
        cases.append((\.id == presentID, ["_id": someID]))
        cases.append((\.id == absentID, ["_id": ["$in": [] as Document] as Document]))
        cases.append((\.categoryID == someID, ["categoryID": someID]))
        cases.append((\.categoryID == nil, ["categoryID": Null()]))
        cases.append((\.seo.title == "x", ["seo.title": "x"]))
        cases.append(
            (
                .in(\.status, [.published, .scheduled]),
                ["status": ["$in": ["published", "scheduled"] as Document] as Document]
            ))
        cases.append((.in(\.categoryID, [someID]), ["categoryID": ["$in": [someID] as Document] as Document]))
        cases.append((.notIn(\.status, [.draft]), ["status": ["$nin": ["draft"] as Document] as Document]))
        cases.append((.contains(\.tags, "swift"), ["tags": "swift"]))
        cases.append(
            (.containsAny(\.tags, ["a", "b"]), ["tags": ["$in": ["a", "b"] as Document] as Document]))
        cases.append(
            (.containsNone(\.tags, ["a", "b"]), ["tags": ["$nin": ["a", "b"] as Document] as Document]))
        cases.append((.contains(\.title, "a.b"), ["title": ["$regex": "a\\.b"] as Document]))
        cases.append(
            (
                .contains(\.title, "News", caseSensitive: false),
                ["title": ["$regex": "News", "$options": "i"] as Document]
            ))
        cases.append((.exists(\.publishedAt), ["publishedAt": ["$exists": true] as Document]))
        cases.append(
            (
                .or(\.featured == true, \.position == 0),
                ["$or": [["featured": true] as Document, ["position": 0] as Document] as Document]
            ))
        return cases
    }()

    @Test("each operator and factory emits its filter fragment", arguments: cases)
    fileprivate func emitsItsFragment(condition: Condition<Article>, expected: Document) {
        #expect(condition.document == expected)
    }

    /// `list` encodes the values one by one. It must send what encoding the
    /// whole Swift array sends.
    @Test("a list is the same BSON array the encoder makes of it")
    func listIsTheEncodedArray() throws {
        enum Status: String, Codable { case draft, published }
        struct Pair: Codable { var a: Int, b: [String] }
        func check(_ values: [some Encodable], sourceLocation: SourceLocation = #_sourceLocation) throws {
            let list = Condition<Article>.list(\.title, "$in", values).document
            let array = try #require(try BSONEncoder().encodePrimitive(values))
            let expected: Document = ["title": ["$in": array] as Document]
            #expect(list.makeData() == expected.makeData(), sourceLocation: sourceLocation)
        }
        try check([String]())
        try check((0..<120).map { "tag-\($0)" })
        try check([1, -2, .max])
        try check([1.5, 0])
        try check([true, false])
        try check([ObjectID(), ObjectID()])
        try check([Date(timeIntervalSince1970: 1_700_000_000.25)])
        try check([Status.draft, .published])
        try check([Pair(a: 1, b: ["x", "y"]), Pair(a: 2, b: [])])
        try check([["a"], ["b", "c"]])
        try check(["a", nil, "b"] as [String?])
        try check([nil, Status.draft] as [Status?])
    }

    @Test("the description is the fragment")
    func descriptionIsTheFragment() {
        let condition: Condition<Article> = \.title == "a"
        #expect(condition.description == #"["title": "a"]"#)
    }
}

@Suite("Substring pattern escaping")
struct LiteralPatternTests {
    @Test(
        "every metacharacter, NUL and a metacharacter with a mark attached are escaped",
        arguments: [
            ("plain", "plain"), ("", ""), ("\\", "\\\\"), ("^", "\\^"), ("$", "\\$"), (".", "\\."),
            ("|", "\\|"), ("?", "\\?"), ("*", "\\*"), ("+", "\\+"), ("(", "\\("), (")", "\\)"),
            ("[", "\\["), ("]", "\\]"), ("{", "\\{"), ("}", "\\}"), ("-", "\\-"), ("/", "\\/"),
            ("#", "\\#"), ("a\0b", "a\\x00b"), (".\u{301}", "\\.\u{301}"),
            ("*\u{FE0F}\u{20E3}", "\\*\u{FE0F}\u{20E3}"), ("é", "é"),
        ])
    func escapes(text: String, pattern: String) {
        #expect(Condition<Article>.literalPattern(text) == pattern)
    }
}

@Suite("Query composition")
struct QueryCompositionTests {
    @Test("an empty query has an empty filter")
    func emptyFilter() {
        #expect(Query<Article>().filter == [:])
        #expect(Query<Article>().sortDocument == [:])
    }

    @Test("one condition is the filter as is")
    func oneCondition() {
        #expect(Article.where(\.featured == true).filter == ["featured": true])
    }

    @Test("several conditions AND under $and")
    func severalConditionsAnd() {
        let query = Article.where(\.featured == true, \.position > 2)
        #expect(
            query.filter == [
                "$and": [["featured": true] as Document, ["position": ["$gt": 2] as Document] as Document]
                    as Document
            ])
    }

    @Test("repeated where calls AND like one call with every condition")
    func repeatedWhereCallsAnd() {
        let chained = Article.where(\.featured == true).where(\.position > 2)
        let single = Article.where(\.featured == true, \.position > 2)
        #expect(chained.filter == single.filter)
    }

    @Test("two conditions on one field are both kept")
    func samFieldConditionsAreKept() {
        let query = Article.where(\.position >= 2, \.position <= 5)
        #expect(
            query.filter == [
                "$and": [
                    ["position": ["$gte": 2] as Document] as Document,
                    ["position": ["$lte": 5] as Document] as Document,
                ] as Document
            ])
    }

    @Test("a scope-shaped query with a variadic mix of operators and factories")
    func scopeShapedQuery() {
        let featured = someID
        let query = Article.where(.in(\.status, [.published, .scheduled]), \.publishedAt <= .now)
            .where(\.id != featured)
        #expect(query.conditions.count == 3)
    }

    @Test("sort keys keep call order, ascending by default")
    func sortKeysKeepCallOrder() {
        let query = Article.sort(\.position).sort(\.title)
        #expect(query.sortDocument == ["position": Int32(1), "title": Int32(1)])
        #expect(query.sortDocument.keys == ["position", "title"])
        let reversed = Query<Article>().sort(\.title).sort(\.position)
        #expect(reversed.sortDocument.keys == ["title", "position"])
    }

    @Test("descending sorts are -1")
    func descendingSort() {
        let query = Article.sort(\.publishedAt, .descending).sort(\.seo.title)
        #expect(query.sortDocument == ["publishedAt": Int32(-1), "seo.title": Int32(1)])
    }

    @Test("skip and limit compose in any order")
    func skipAndLimitCommute() {
        let a = Query<Article>().skip(5).limit(10)
        let b = Query<Article>().limit(10).skip(5)
        #expect(a.skipCount == 5 && a.limitCount == 10)
        #expect(a.skipCount == b.skipCount && a.limitCount == b.limitCount)
        #expect(a.description == b.description)
    }

    @Test("a later limit replaces an earlier one")
    func laterLimitReplaces() {
        #expect(Query<Article>().limit(10).limit(3).limitCount == 3)
        #expect(Query<Article>().skip(10).skip(3).skipCount == 3)
    }

    @Test("builders return new values and leave the original alone")
    func buildersDoNotMutate() {
        let base = Article.where(\.featured == true)
        _ = base.where(\.position > 1).sort(\.title).skip(1).limit(2)
        #expect(base.conditions.count == 1)
        #expect(base.sortDocument == [:])
        #expect(base.skipCount == nil && base.limitCount == nil)
    }

    @Test("description renders filter, sort, skip and limit")
    func descriptionRendersEverything() {
        let query = Article.where(\.status == .published, \.position >= 2)
            .sort(\.publishedAt, .descending).sort(\.title)
            .skip(20).limit(10)
        #expect(
            query.description
                == #"Query<Article>(filter: ["$and": [["status": "published"], ["position": ["$gte": 2]]]], "#
                + #"sort: ["publishedAt": -1, "title": 1], skip: 20, limit: 10)"#
        )
        #expect(
            Query<Article>().description == "Query<Article>(filter: [], sort: [], skip: none, limit: none)")
    }

    @Test("a query is Sendable")
    func queryIsSendable() async {
        let query = Article.where(\.featured == true)
        // Compile-time pin: capturing it in a @Sendable closure compiles.
        let task = Task { @Sendable in query.conditions.count }
        #expect(await task.value == 1)
    }

    // MARK: Text search (#108, ADR 0016 §3)

    @Test(
        "every whitespace token is sent as a quoted phrase without its quotes",
        arguments: [
            ("swift", "\"swift\""),
            ("swift vapor", "\"swift\" \"vapor\""),
            ("  swift\t\nvapor  ", "\"swift\" \"vapor\""),
            ("\"swift\" -vapor", "\"swift\" \"-vapor\""),
            ("a\"b", "\"ab\""),
        ])
    func searchStringQuotesEveryToken(input: String, expected: String) {
        #expect(Query<Article>.searchString(input) == expected)
    }

    @Test("a search with no token left is blank", arguments: ["", "   ", "\"", "\" \""])
    func searchStringIsNilWhenBlank(input: String) {
        #expect(Query<Article>.searchString(input) == nil)
    }

    @Test("text adds a top-level $text key beside the other conditions")
    func textAddsATopLevelTextKey() {
        let search: Document = ["$search": "\"swift\""]
        let alone = Query<Article>().text("swift").filter
        #expect(alone == ["$text": search])

        let one = Article.where(\.title == "a").text("swift").filter
        #expect(one == ["title": "a", "$text": search])
        #expect(one.keys.count == 2)

        let two = Article.where(\.title == "a", \.position > 2).text("swift").filter
        #expect(
            two == [
                "$and": [["title": "a"] as Document, ["position": ["$gt": 2] as Document] as Document]
                    as Document,
                "$text": search,
            ])
        for filter in [alone, one, two] {
            #expect(filter.keys.last == "$text")
        }
    }

    @Test("text does not change the sort, skip or limit")
    func textDoesNotChangeTheSort() {
        let after = Article.sort(\.publishedAt, .descending).skip(10).limit(5).text("x")
        #expect(after.sortDocument == ["publishedAt": Int32(-1)])
        #expect(after.skipCount == 10 && after.limitCount == 5)
        let before = Query<Article>().text("x").sort(\.publishedAt, .descending).skip(10).limit(5)
        #expect(before.filter == after.filter)
        #expect(before.sortDocument == after.sortDocument)
        #expect(before.description == after.description)
    }

    @Test("a second text call replaces the first")
    func aSecondTextCallReplacesTheFirst() {
        #expect(
            Query<Article>().text("a").text("b").filter["$text"] as? Document == ["$search": "\"b\""])
        #expect(Query<Article>().text("a").text("").isKnownEmpty)
        #expect(!Query<Article>().text("").text("a").isKnownEmpty)
    }

    @Test("a blank search is known-empty and sends no $text")
    func blankSearchIsKnownEmpty() {
        for blank in ["", "  ", "\""] {
            let query = Article.where(\.title == "a").text(blank)
            #expect(query.isKnownEmpty)
            #expect(query.filter["$text"] == nil)
            #expect(query.description.contains("filter: <blank text search>"), "\(query.description)")
        }
        #expect(!Query<Article>().text("a").isKnownEmpty)
        #expect(!Query<Article>().isKnownEmpty)
    }

    @Test("a text query is Sendable")
    func textQueryIsSendable() async {
        let query = Article.where(\.featured == true).text("swift")
        // Compile-time pin: capturing it in a @Sendable closure compiles.
        let task = Task { @Sendable in query.filter.keys.count }
        #expect(await task.value == 2)
    }
}

@Suite("count(groupedBy:) pipeline")
struct GroupPipelineTests {
    @Test("is one $match and one $group with $sum")
    func matchGroupSum() throws {
        let pipeline = try Article.where(\.status == .published).groupPipeline(for: \.authorID)
        #expect(
            pipeline == [
                ["$match": ["status": "published"] as Document],
                ["$group": ["_id": "$authorID", "count": ["$sum": Int32(1)] as Document] as Document],
            ])
    }

    @Test("an unfiltered query matches everything; embedded paths are dotted")
    func unfilteredEmbedded() throws {
        let pipeline = try Query<Article>().groupPipeline(for: \.seo.title)
        #expect(pipeline[0] == ["$match": [:] as Document])
        #expect(
            pipeline[1]["$group"] as? Document == [
                "_id": "$seo.title", "count": ["$sum": Int32(1)] as Document,
            ])
    }
}

@Suite("byID")
struct ByIDTests {
    private func article(_ id: ObjectID, _ title: String) -> Article {
        Article(id: id, title: title, authorID: someID)
    }

    @Test("keys models by id")
    func keysByID() {
        let ids = [ObjectID(), ObjectID(), ObjectID()]
        let articles = ids.enumerated().map { article($1, "a\($0)") }
        let byID = articles.byID()
        #expect(byID.count == 3)
        for (index, id) in ids.enumerated() {
            #expect(byID[id]?.title == "a\(index)")
        }
    }

    @Test("a duplicate id keeps the first model")
    func duplicateKeepsFirst() {
        let id = ObjectID()
        let byID = [article(id, "first"), article(id, "second")].byID()
        #expect(byID.count == 1)
        #expect(byID[id]?.title == "first")
    }
}

@Suite("ModelNotFound")
struct ModelNotFoundTests {
    @Test("is a 404 AbortError naming the model and the filter")
    func namesModelAndFilter() {
        let error = ModelNotFound(query: Article.where(\.title == "x"))
        #expect(error.status == .notFound)
        #expect((error as any Error as? any AbortError)?.status == .notFound)
        #expect(error.reason.contains("Article"))
        #expect(error.reason.contains("title"))
        #expect(error.reason == #"No Article matches ["title": "x"]"#)
        #expect(error.description == error.reason)
    }
}

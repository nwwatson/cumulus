import MongoKitten
import Testing

@testable import CumulusData

// How a raw `listIndexes` document becomes a `LiveIndex` (#106): the
// shapes below are copied from what MongoDB 8.0 lists for each kind of
// index. No server.

@Suite("Live index decoding")
struct LiveIndexTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let label: String
        let document: Document
        let name: String
        let keys: [IndexKey]
        let unique: Bool
        let sparse: Bool
        let options: [String]
        var text: TextIndexSettings? = nil
        var caseInsensitive = false
        var expireAfterSeconds: Int? = nil
        var testDescription: String { label }
    }

    static let textKeys = [IndexKey(path: "_fts", order: 0), IndexKey(path: "_ftsx", order: 1)]

    static let cases: [Case] = [
        Case(
            label: "the _id index", document: ["v": 2, "key": ["_id": 1] as Document, "name": "_id_"],
            name: "_id_", keys: [IndexKey(path: "_id", order: 1)], unique: false, sparse: false, options: []),
        Case(
            label: "partial unique",
            document: [
                "v": 2, "key": ["slug": 1] as Document, "name": "slug_1", "unique": true,
                "partialFilterExpression": ["status": "live"] as Document,
            ],
            name: "slug_1", keys: [IndexKey(path: "slug", order: 1)], unique: true, sparse: false,
            options: ["partialFilterExpression"]),
        Case(
            label: "TTL as Int32",
            document: [
                "v": 2, "key": ["createdAt": 1] as Document, "name": "createdAt_1",
                "expireAfterSeconds": Int32(3600),
            ],
            name: "createdAt_1", keys: [IndexKey(path: "createdAt", order: 1)], unique: false, sparse: false,
            options: ["expireAfterSeconds"], expireAfterSeconds: 3600),
        Case(
            label: "TTL as Int",
            document: [
                "v": 2, "key": ["createdAt": 1] as Document, "name": "createdAt_1",
                "expireAfterSeconds": 3600,
            ],
            name: "createdAt_1", keys: [IndexKey(path: "createdAt", order: 1)], unique: false, sparse: false,
            options: ["expireAfterSeconds"], expireAfterSeconds: 3600),
        Case(
            label: "TTL as Double",
            document: [
                "v": 2, "key": ["expiresAt": 1] as Document, "name": "expiresAt_1", "expireAfterSeconds": 0.0,
            ],
            name: "expiresAt_1", keys: [IndexKey(path: "expiresAt", order: 1)], unique: false, sparse: false,
            options: ["expireAfterSeconds"], expireAfterSeconds: 0),
        Case(
            label: "hidden",
            document: ["v": 2, "key": ["slug": 1] as Document, "name": "slug_1", "hidden": true],
            name: "slug_1", keys: [IndexKey(path: "slug", order: 1)], unique: false, sparse: false,
            options: ["hidden"]),
        Case(
            label: "collation",
            document: [
                "v": 2, "key": ["slug": 1] as Document, "name": "slug_1",
                "collation": ["locale": "en", "caseLevel": false, "strength": 3] as Document,
            ],
            name: "slug_1", keys: [IndexKey(path: "slug", order: 1)], unique: false, sparse: false,
            options: ["collation"]),
        // `Index(…, caseInsensitive: true)`'s collation as MongoDB lists it:
        // every default filled in, plus the ICU version (ADR 0056 §1).
        Case(
            label: "case-insensitive collation",
            document: [
                "v": 2, "key": ["name": 1] as Document, "name": "name_1", "unique": true,
                "collation": [
                    "locale": "en", "caseLevel": false, "caseFirst": "off", "strength": Int32(2),
                    "numericOrdering": false, "alternate": "non-ignorable", "maxVariable": "punct",
                    "normalization": false, "backwards": false, "version": "57.1",
                ] as Document,
            ],
            name: "name_1", keys: [IndexKey(path: "name", order: 1)], unique: true, sparse: false,
            options: [], caseInsensitive: true),
        Case(
            label: "a strength-2 collation with another option stays an option",
            document: [
                "v": 2, "key": ["name": 1] as Document, "name": "name_1",
                "collation": ["locale": "en", "strength": Int32(2), "numericOrdering": true] as Document,
            ],
            name: "name_1", keys: [IndexKey(path: "name", order: 1)], unique: false, sparse: false,
            options: ["collation"]),
        Case(
            label: "text",
            document: [
                "v": 2, "key": ["_fts": "text", "_ftsx": 1] as Document, "name": "body_text",
                "weights": ["body": 1] as Document, "default_language": "english",
                "language_override": "language", "textIndexVersion": 3,
            ],
            name: "body_text", keys: textKeys, unique: false, sparse: false, options: [],
            text: TextIndexSettings(
                fields: ["body"], weights: ["body": 1], defaultLanguage: "english",
                languageOverride: "language")),
        // The probe's three-field index, as MongoDB 8.0 lists it: weights
        // alphabetical, as Int32.
        Case(
            label: "three-field text",
            document: [
                "v": 2, "key": ["_fts": "text", "_ftsx": Int32(1)] as Document,
                "name": "title_text_subtitle_text_bodyPlain_text",
                "weights": ["bodyPlain": Int32(1), "subtitle": Int32(5), "title": Int32(10)] as Document,
                "default_language": "english", "language_override": "language", "textIndexVersion": Int32(3),
            ],
            name: "title_text_subtitle_text_bodyPlain_text", keys: textKeys, unique: false, sparse: false,
            options: [],
            text: TextIndexSettings(
                fields: ["bodyPlain", "subtitle", "title"],
                weights: ["bodyPlain": 1, "subtitle": 5, "title": 10],
                defaultLanguage: "english", languageOverride: "language")),
        Case(
            label: "text weights as Int and Double",
            document: [
                "v": 2, "key": ["_fts": "text", "_ftsx": 1] as Document, "name": "a_text_b_text",
                "weights": ["a": 2, "b": 3.0] as Document, "default_language": "english",
                "language_override": "language", "textIndexVersion": 3,
            ],
            name: "a_text_b_text", keys: textKeys, unique: false, sparse: false, options: [],
            text: TextIndexSettings(
                fields: ["a", "b"], weights: ["a": 2, "b": 3], defaultLanguage: "english",
                languageOverride: "language")),
        Case(
            label: "text language and override read through",
            document: [
                "v": 2, "key": ["_fts": "text", "_ftsx": 1] as Document, "name": "body_text",
                "weights": ["body": 1] as Document, "default_language": "spanish",
                "language_override": "lang",
                "textIndexVersion": 3,
            ],
            name: "body_text", keys: textKeys, unique: false, sparse: false, options: [],
            text: TextIndexSettings(
                fields: ["body"], weights: ["body": 1], defaultLanguage: "spanish", languageOverride: "lang")),
        Case(
            label: "text without language keys reads Mongo's defaults",
            document: [
                "v": 2, "key": ["_fts": "text", "_ftsx": 1] as Document, "name": "body_text",
                "weights": ["body": 1] as Document,
            ],
            name: "body_text", keys: textKeys, unique: false, sparse: false, options: [],
            text: TextIndexSettings(
                fields: ["body"], weights: ["body": 1], defaultLanguage: "english",
                languageOverride: "language")),
        Case(
            label: "partial text",
            document: [
                "v": 2, "key": ["_fts": "text", "_ftsx": 1] as Document, "name": "body_text",
                "weights": ["body": 1] as Document, "default_language": "english",
                "language_override": "language", "textIndexVersion": 3,
                "partialFilterExpression": ["status": "live"] as Document,
            ],
            name: "body_text", keys: textKeys, unique: false, sparse: false,
            options: ["partialFilterExpression"],
            text: TextIndexSettings(
                fields: ["body"], weights: ["body": 1], defaultLanguage: "english",
                languageOverride: "language")),
        Case(
            label: "a stray weights key on a non-text index is an option",
            document: [
                "v": 2, "key": ["slug": 1] as Document, "name": "slug_1", "weights": ["slug": 1] as Document,
            ],
            name: "slug_1", keys: [IndexKey(path: "slug", order: 1)], unique: false, sparse: false,
            options: ["weights"]),
        Case(
            label: "compound text",
            document: [
                "v": 2, "key": ["a": 1, "_fts": "text", "_ftsx": 1] as Document, "name": "a_1_body_text",
                "weights": ["body": 1] as Document, "default_language": "english",
                "language_override": "language", "textIndexVersion": 3,
            ],
            name: "a_1_body_text", keys: [IndexKey(path: "a", order: 1)] + textKeys, unique: false,
            sparse: false, options: [],
            text: TextIndexSettings(
                fields: ["body"], weights: ["body": 1], defaultLanguage: "english",
                languageOverride: "language")),
        Case(
            label: "2dsphere",
            document: [
                "v": 2, "key": ["loc": "2dsphere"] as Document, "name": "loc_2dsphere",
                "2dsphereIndexVersion": 3,
            ],
            name: "loc_2dsphere", keys: [IndexKey(path: "loc", order: 0)], unique: false, sparse: false,
            options: ["2dsphereIndexVersion"]),
        Case(
            label: "legacy background is neutral",
            document: ["v": 2, "key": ["slug": 1] as Document, "name": "slug_1", "background": true],
            name: "slug_1", keys: [IndexKey(path: "slug", order: 1)], unique: false, sparse: false,
            options: []),
        Case(
            label: "explicit sparse false",
            document: ["v": 2, "key": ["slug": 1] as Document, "name": "slug_1", "sparse": false],
            name: "slug_1", keys: [IndexKey(path: "slug", order: 1)], unique: false, sparse: false,
            options: []),
        Case(
            label: "ns is ignored",
            document: ["v": 1, "key": ["slug": 1] as Document, "name": "slug_1", "ns": "prose.posts"],
            name: "slug_1", keys: [IndexKey(path: "slug", order: 1)], unique: false, sparse: false,
            options: []),
        Case(
            label: "key orders as Int32, Int, Double and descending",
            document: [
                "v": 2, "key": ["a": Int32(1), "b": 1, "c": 1.0, "d": Int32(-1)] as Document,
                "name": "a_1_b_1_c_1_d_-1",
            ],
            name: "a_1_b_1_c_1_d_-1",
            keys: [
                IndexKey(path: "a", order: 1), IndexKey(path: "b", order: 1), IndexKey(path: "c", order: 1),
                IndexKey(path: "d", order: -1),
            ],
            unique: false, sparse: false, options: []),
    ]

    @Test("decodes a listed index", arguments: cases)
    func decodes(_ testCase: Case) throws {
        let index = try LiveIndex(listed: testCase.document, collection: "posts")
        #expect(index.collection == "posts")
        #expect(index.name == testCase.name)
        #expect(index.keys == testCase.keys)
        #expect(index.unique == testCase.unique)
        #expect(index.sparse == testCase.sparse)
        #expect(index.options == testCase.options)
        #expect(index.text == testCase.text)
        #expect(index.caseInsensitive == testCase.caseInsensitive)
        #expect(index.expireAfterSeconds == testCase.expireAfterSeconds)
    }

    @Test("an index without a name or a key document is unreadable")
    func unreadable() {
        #expect(throws: UnreadableIndexError.self) {
            try LiveIndex(listed: ["v": 2, "key": ["slug": 1] as Document], collection: "posts")
        }
        #expect(throws: UnreadableIndexError.self) {
            try LiveIndex(listed: ["v": 2, "name": "x"], collection: "posts")
        }
    }
}

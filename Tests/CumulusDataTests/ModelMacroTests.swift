import CumulusData
import CumulusView
import Foundation
import MongoKitten
import Testing

@Embedded
private struct Nested: Equatable {
    var depth = 0
}

@Embedded
private struct Typography: Equatable {
    var headingFont = "Playfair Display"
    var headingFontSize = 2.25
    var nested: Nested = Nested()
}

/// Every field type ADR 0013's models use, so one round trip covers them.
@Model("kitchens")
private struct Kitchen: Equatable {
    var id: ObjectID
    var name: String
    var subtitle: String?
    var servings: Int = 4
    var rating: Double
    var open: Bool = true
    var openedAt: Date
    var ownerID: ObjectID
    var tagIDs: [ObjectID] = []
    var status: Status = .draft
    var typography: Typography
    var optionalTypography: Typography?
    var notes: SafeHTML

    enum Status: String, Codable, Sendable { case draft, published }
}

/// BSON stores `Date` at millisecond precision, so fixtures use whole
/// seconds — `Date()` would not come back equal.
private let openedAt = Date(timeIntervalSince1970: 1_700_000_000)

private func kitchen() -> Kitchen {
    Kitchen(
        id: ObjectID(), name: "Test Kitchen", subtitle: nil, servings: 6, rating: 4.5, open: false,
        openedAt: openedAt, ownerID: ObjectID(), tagIDs: [ObjectID(), ObjectID()], status: .published,
        typography: Typography(headingFont: "Inter", headingFontSize: 3, nested: Nested(depth: 2)),
        optionalTypography: Typography(), notes: SafeHTML(trusted: "<em>x</em>"))
}

/// The smallest document `Kitchen` decodes from: every field without a
/// default or an optional type.
private func minimalDocument() -> Document {
    [
        "_id": ObjectID(), "name": "Bare", "rating": 1.0, "openedAt": openedAt, "ownerID": ObjectID(),
        "typography": [:] as Document, "notes": "<p>hi</p>",
    ]
}

/// Declaration shapes the macro must expand around: a hand-written `Model`
/// conformance (no second one is added), a qualified and defaulted `id`, and
/// properties named like the generated locals. Building this file is the
/// proof; the macro-expansion tests do not run on Linux.
@Model("shapes")
private struct Shape: Model, Equatable {
    var id: CumulusData.ObjectID = ObjectID()
    var c: String
    var decoder: Int = 1
    var encoder: Int = 2
}

@Embedded
private struct Pair: Embedded, Equatable {
    var c: String = "c"
}

/// Only `Codable` is written, so the macro must still add `Model`.
@Model("plain")
private struct Plain: Codable {
    var id: ObjectID
}

@Suite("@Model declaration shapes")
struct ModelMacroShapeTests {
    @Test func handWrittenConformanceCompilesAndRoundTrips() throws {
        let original = Shape(c: "x", decoder: 3, encoder: 4)
        let document = try BSONEncoder().encode(original)
        #expect(document["_id"] is ObjectId)
        #expect(document["c"] as? String == "x")
        #expect(try BSONDecoder().decode(Shape.self, from: document) == original)
        #expect(Shape.fieldPath(\Shape.c)?.string == "c")
        #expect(Shape.fieldPath(\Shape.id)?.string == "_id")

        let pair = try BSONDecoder().decode(Pair.self, from: [:] as Document)
        #expect(pair == Pair())
        #expect(Pair.fieldPath(\Pair.c)?.string == "c")
    }

    @Test func defaultedIDIsOmittedFromTheMemberwiseInitializer() {
        #expect(Shape(c: "a").id != Shape(c: "a").id)
    }

    /// The default mints an id for a new value; a stored document always has
    /// `_id`, so a decode without it must throw, not mint a second id.
    @Test func defaultedIDIsStillRequiredOnDecode() throws {
        var document = try BSONEncoder().encode(Shape(c: "x"))
        document["_id"] = nil
        #expect(throws: (any Error).self) {
            try BSONDecoder().decode(Shape.self, from: document)
        }
    }

    @Test func codableOnlyStructStillGetsTheModelConformance() {
        let type: any Model.Type = Plain.self
        #expect(type.collection == "plain")
    }
}

@Suite("@Model at runtime")
struct ModelMacroRuntimeTests {
    @Test func memberwiseInitializerSurvives() {
        let id = ObjectID()
        let bare = Kitchen(
            id: id, name: "n", rating: 1, openedAt: openedAt, ownerID: id, typography: Typography(),
            notes: SafeHTML(trusted: ""))
        #expect(bare.servings == 4)
        #expect(bare.subtitle == nil)
        #expect(bare.typography.headingFont == "Playfair Display")
    }

    @Test(
        arguments: [
            (\Kitchen.id, "_id"), (\Kitchen.name, "name"), (\Kitchen.subtitle, "subtitle"),
            (\Kitchen.servings, "servings"), (\Kitchen.rating, "rating"), (\Kitchen.open, "open"),
            (\Kitchen.openedAt, "openedAt"), (\Kitchen.ownerID, "ownerID"), (\Kitchen.tagIDs, "tagIDs"),
            (\Kitchen.status, "status"), (\Kitchen.typography, "typography"),
            (\Kitchen.optionalTypography, "optionalTypography"), (\Kitchen.notes, "notes"),
            (\Kitchen.typography.headingFont, "typography.headingFont"),
            (\Kitchen.typography.nested, "typography.nested"),
            (\Kitchen.typography.nested.depth, "typography.nested.depth"),
            // Array elements and optional chains have no path (ADR 0013 §2,
            // §6); an optional `@Embedded` cannot be diagnosed at compile
            // time, so this `nil` is the pinned behaviour.
            (\Kitchen.tagIDs.count, nil), (\Kitchen.optionalTypography?.headingFont, nil),
            (\Kitchen.name.count, nil),
        ] as [(PartialKeyPath<Kitchen> & Sendable, String?)])
    fileprivate func fieldPathTable(keyPath: PartialKeyPath<Kitchen> & Sendable, expected: String?) {
        #expect(Kitchen.fieldPath(keyPath)?.string == expected)
    }

    @Test func roundTripsThroughBSON() throws {
        let original = kitchen()
        let document = try BSONEncoder().encode(original)

        #expect(document["_id"] is ObjectId)
        #expect(document["id"] == nil)
        #expect(!document.keys.contains("subtitle"), "a nil optional leaves its key out")
        #expect(document["notes"] as? String == "<em>x</em>")
        #expect(document["status"] as? String == "published")
        #expect(try BSONDecoder().decode(Kitchen.self, from: document) == original)
    }

    @Test func appliesDefaultsToMissingKeys() throws {
        let decoded = try BSONDecoder().decode(Kitchen.self, from: minimalDocument())
        #expect(decoded.servings == 4)
        #expect(decoded.open == true)
        #expect(decoded.tagIDs == [])
        #expect(decoded.status == .draft)
        #expect(decoded.typography == Typography())

        var partial = minimalDocument()
        partial["typography"] = ["headingFont": "Inter", "nested": [:] as Document] as Document
        let embedded = try BSONDecoder().decode(Kitchen.self, from: partial)
        #expect(embedded.typography.headingFont == "Inter")
        #expect(embedded.typography.headingFontSize == 2.25)
        #expect(embedded.typography.nested.depth == 0)
    }

    @Test func missingOptionalIsNil() throws {
        let decoded = try BSONDecoder().decode(Kitchen.self, from: minimalDocument())
        #expect(decoded.subtitle == nil)
        #expect(decoded.optionalTypography == nil)
    }

    /// `BSONDecoder` throws its own `BSONValueNotFound`, not a
    /// `DecodingError`, but names the key; the generated `init(from:)` is
    /// decoder-agnostic, so `JSONDecoder` shows the `DecodingError` shape.
    @Test func missingRequiredKeyNamesTheKey() throws {
        var document = minimalDocument()
        document["name"] = nil
        let bsonError = #expect(throws: (any Error).self) {
            try BSONDecoder().decode(Kitchen.self, from: document)
        }
        #expect(String(describing: bsonError).contains("\"name\""))

        var json = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(kitchen())) as? [String: Any])
        json["name"] = nil
        let data = try JSONSerialization.data(withJSONObject: json)
        let jsonError = #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Kitchen.self, from: data)
        }
        guard case .keyNotFound(let key, _) = jsonError else {
            Issue.record("expected keyNotFound, got \(String(describing: jsonError))")
            return
        }
        #expect(key.stringValue == "name")
    }
}

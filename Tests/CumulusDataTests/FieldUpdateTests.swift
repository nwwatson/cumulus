import Foundation
import MongoKitten
import Testing

@testable import CumulusData

// The update document `FieldUpdate` builds for `Query.updateAll` (#295, ADR
// 0046 §2; #350, ADR 0054 §1; #392, ADR 0066), with no database:
// `$set`/`$unset`, `$addToSet`/`$pull`, `$inc`, dotted embedded paths, and
// merging several changes into one document. The `_id` and overlapping-path
// traps are preconditions, tested as exit tests in `UpdateAllTrapTests`.

@Embedded private struct ShapeSEO: Equatable {
    var title = ""
    var description = ""
    var hits = 0
}

@Model("field_update_shape")
private struct Shape: Equatable {
    var id: ObjectID
    var title: String
    var note: String?
    var seo: ShapeSEO
    var tags: [String]
    var views: Int
}

@Suite("FieldUpdate")
struct FieldUpdateTests {
    @Test("set on a non-optional field is a $set of the value")
    func setNonOptional() throws {
        #expect(try FieldUpdate<Shape>.set(\.title, to: "a").document == ["$set": ["title": "a"] as Document])
    }

    @Test("set on an optional field to nil is an $unset, never a null")
    func setOptionalToNilUnsets() throws {
        #expect(try FieldUpdate<Shape>.set(\.note, to: nil).document == ["$unset": ["note": ""] as Document])
        let none: String? = nil
        #expect(try FieldUpdate<Shape>.set(\.note, to: none).document == ["$unset": ["note": ""] as Document])
    }

    @Test("set on an optional field to a value is a $set of the unwrapped value")
    func setOptionalToValue() throws {
        #expect(try FieldUpdate<Shape>.set(\.note, to: "x").document == ["$set": ["note": "x"] as Document])
        let some: String? = "y"
        #expect(try FieldUpdate<Shape>.set(\.note, to: some).document == ["$set": ["note": "y"] as Document])
    }

    @Test("an embedded KeyPath sets its dotted path")
    func embeddedPathIsDotted() throws {
        let change = FieldUpdate<Shape>.set(\.seo.title, to: "t")
        #expect(change.path == "seo.title")
        #expect(try change.document == ["$set": ["seo.title": "t"] as Document])
    }

    @Test("several changes merge into one $set and one $unset")
    func changesMerge() throws {
        let update = try FieldUpdate<Shape>.updateDocument([
            .set(\.title, to: "a"), .set(\.note, to: nil), .set(\.seo.title, to: "t"),
        ])
        #expect(
            update == [
                "$set": ["title": "a", "seo.title": "t"] as Document,
                "$unset": ["note": ""] as Document,
            ])
    }

    @Test("with nothing unset, there is no $unset key")
    func noEmptyOperator() throws {
        let update = try FieldUpdate<Shape>.updateDocument([.set(\.title, to: "a"), .set(\.note, to: "x")])
        #expect(update == ["$set": ["title": "a", "note": "x"] as Document])
        #expect(!update.keys.contains("$unset"))
        #expect(!update.keys.contains("$inc"))
    }

    @Test("sibling embedded leaves share a prefix but do not overlap")
    func siblingLeavesDoNotTrap() throws {
        let update = try FieldUpdate<Shape>.updateDocument([
            .set(\.seo.title, to: "t"), .set(\.seo.description, to: "d"),
        ])
        #expect(update == ["$set": ["seo.title": "t", "seo.description": "d"] as Document])
    }

    @Test("addToSet and pull are $addToSet and $pull of the one element (ADR 0054)")
    func arrayChanges() throws {
        #expect(
            try FieldUpdate<Shape>.addToSet(\.tags, "a").document == ["$addToSet": ["tags": "a"] as Document])
        #expect(try FieldUpdate<Shape>.pull(\.tags, "a").document == ["$pull": ["tags": "a"] as Document])
    }

    @Test("array changes merge beside $set into one update document")
    func arrayChangesMergeWithSet() throws {
        let update = try FieldUpdate<Shape>.updateDocument([.set(\.title, to: "a"), .addToSet(\.tags, "x")])
        #expect(update == ["$set": ["title": "a"] as Document, "$addToSet": ["tags": "x"] as Document])
    }

    @Test("increment is an $inc of the Int amount, negative for a decrement (ADR 0066)")
    func incrementIsAnInc() throws {
        #expect(
            try FieldUpdate<Shape>.increment(\.views, by: 1).document == ["$inc": ["views": 1] as Document])
        #expect(
            try FieldUpdate<Shape>.increment(\.views, by: -2).document == ["$inc": ["views": -2] as Document])
        let inc = try FieldUpdate<Shape>.increment(\.views, by: 1).document["$inc"] as? Document
        // `Int` is BSON's int64 primitive.
        #expect(inc?["views"] is Int)
    }

    @Test("an embedded increment has its dotted path")
    func embeddedIncrementIsDotted() throws {
        let change = FieldUpdate<Shape>.increment(\.seo.hits, by: 1)
        #expect(change.path == "seo.hits")
        #expect(try change.document == ["$inc": ["seo.hits": 1] as Document])
    }

    @Test("increments merge into one $inc beside $set")
    func incrementsMergeBesideSet() throws {
        let update = try FieldUpdate<Shape>.updateDocument([
            .set(\.title, to: "a"), .increment(\.views, by: 1), .increment(\.seo.hits, by: 2),
        ])
        #expect(
            update == [
                "$set": ["title": "a"] as Document,
                "$inc": ["views": 1, "seo.hits": 2] as Document,
            ])
        #expect(update.keys.filter { $0 == "$inc" }.count == 1)
    }

    @Test("description renders the update document")
    func descriptionIsTheDocument() throws {
        let change = FieldUpdate<Shape>.set(\.title, to: "a")
        #expect(try change.description == change.document.debugDescription)
    }
}

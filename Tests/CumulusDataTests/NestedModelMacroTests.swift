import CumulusData
import Foundation
import MongoKitten
import Testing

// #191: `@Model` and `@Embedded` structs nested in another type, naming that
// type's members bare in property types (`Kind`) and defaults (`o`). The
// macros extend `Outer.Inner`/`Outer.M`, and an extension of a nested type
// cannot see the enclosing type's members — so this file compiling is the
// proof that the expansion spells neither. It is the only such proof on
// Linux, where `CumulusDataMacrosTests` does not run.
struct Outer {
    enum Kind: String, Codable {
        case a
        case b
    }

    static let o = 3

    @Embedded
    struct Inner {
        var k: Kind = .a
        var x: Int = o
    }

    @Model("nested_models")
    struct M {
        var id: ObjectID
        var k: Kind
        var ks: [Kind] = []
        var ko: Kind?
        var x: Int = o
        var inner: Inner = Inner()
        var inners: [Inner] = []
        var byKind: [String: Kind] = [:]
    }
}

// #191 review: an enclosing type that declares its own `Date`. In `M`'s body
// `createdAt: Date` means `DateOuter.Date`, which is not a timestamp (ADR 0026
// §8) — the generated stamper must compile and leave it alone, while
// `updatedAt: Foundation.Date` is still stamped.
struct DateOuter {
    struct Date: Codable, Sendable, Equatable {
        var raw: String
    }

    @Model("nested_dates")
    struct M {
        var id: ObjectID
        var createdAt: Date
        var updatedAt: Foundation.Date
    }
}

@Suite("@Model and @Embedded nested in another type")
struct NestedModelMacroTests {
    @Test func enclosingTypeNamesResolve() throws {
        let empty = try BSONDecoder().decode(Outer.Inner.self, from: Document())
        #expect(empty.k == .a)
        #expect(empty.x == 3)

        let stored = try BSONDecoder().decode(Outer.Inner.self, from: ["k": "b", "x": 9] as Document)
        #expect(stored.k == .b)
        #expect(stored.x == 9)

        let id = ObjectID()
        let sparse = try BSONDecoder().decode(Outer.M.self, from: ["_id": id, "k": "b"] as Document)
        #expect(sparse.id == id)
        #expect(sparse.k == .b)
        #expect(sparse.ks == [])
        #expect(sparse.ko == nil)
        #expect(sparse.x == 3)
        #expect(sparse.inner.k == .a)
        #expect(sparse.inners.isEmpty)
        #expect(sparse.byKind.isEmpty)

        let full = try BSONDecoder().decode(
            Outer.M.self,
            from: ["_id": id, "k": "a", "ks": ["b", "a"], "ko": "b", "x": 1, "inner": ["k": "b"]]
                as Document)
        #expect(full.k == .a)
        #expect(full.ks == [.b, .a])
        #expect(full.ko == .b)
        #expect(full.x == 1)
        #expect(full.inner.k == .b)
        #expect(full.inner.x == 3)
    }

    @Test func nestedModelKeepsItsMemberwiseInitializerAndPaths() {
        let model = Outer.M(id: ObjectID(), k: .a)
        #expect(model.x == 3)
        #expect(Outer.M.fieldPath(\Outer.M.inner.x) == "inner.x")
    }

    @Test func enclosingTypeDateIsNotStamped() {
        var model = DateOuter.M(
            id: ObjectID(), createdAt: DateOuter.Date(raw: "r"), updatedAt: .distantPast)
        model.stampTimestamps(at: Foundation.Date(timeIntervalSince1970: 5), creating: true)
        #expect(model.createdAt == DateOuter.Date(raw: "r"))
        #expect(model.updatedAt.timeIntervalSince1970 == 5)
    }
}

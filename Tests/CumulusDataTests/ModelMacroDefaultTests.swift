import CumulusData
import Foundation
import MongoKitten
import Testing

// File-scope names a default can mean. `c` and `decoder` are also the names
// `init(from:)` gives its locals; the macro never copies a default into
// `init(from:)`, so the defaults below must still mean these constants.
private let c = 5
private let decoder = 7
private let e = 13

/// A default runs as the property's own initial value, never copied into
/// `init(from:)`, so it may name a static bare wherever it is declared — in
/// the body or in an extension (`late`) — or reach one through an expression.
@Model("static_defaults")
private struct StaticDefaults {
    static let d = 3, f = 4
    static var `default`: Int { 9 }

    var id: ObjectID
    var x: Int = d
    var y: Int = `default`
    var z: Int = e
    var w: Int? = f
    var q: Int = Self.late
    var r: Int = late
    var t: Int = d + 1
}

extension StaticDefaults {
    static let late = 11
}

@Embedded
private struct StaticEmbedded {
    static let d = "three"
    static let c = 1
    var x: String = d
    var n: Int = c
}

@Model("shadowing_defaults")
private struct ShadowingDefaults {
    var id: ObjectID
    var x: Int = c
    var y: Int = decoder + 1
    var s: String = "\(c)"
    var encoder: Int = 2
}

@Embedded
private struct ShadowingEmbedded {
    var x: Int = c
}

@Suite("@Model defaults that name other declarations")
struct ModelMacroDefaultTests {
    @Test func staticMemberDefaultsApply() throws {
        let document: Document = ["_id": ObjectID()]
        let model = try BSONDecoder().decode(StaticDefaults.self, from: document)
        #expect(model.x == 3)
        #expect(model.y == 9)
        #expect(model.z == 13)
        #expect(model.w == 4)
        #expect(model.q == 11)
        #expect(model.r == 11)
        #expect(model.t == 4)

        let embedded = try BSONDecoder().decode(StaticEmbedded.self, from: Document())
        #expect(embedded.x == "three")
        #expect(embedded.n == 1)
    }

    @Test func defaultsNamingGeneratedLocalsApply() throws {
        let missing = try BSONDecoder().decode(
            ShadowingDefaults.self, from: ["_id": ObjectID()] as Document)
        #expect(missing.x == 5)
        #expect(missing.y == 8)
        #expect(missing.s == "5")
        #expect(missing.encoder == 2)

        let full = try BSONDecoder().decode(
            ShadowingDefaults.self,
            from: ["_id": ObjectID(), "x": 1, "y": 2, "s": "stored", "encoder": 3] as Document)
        #expect(full.x == 1)
        #expect(full.y == 2)
        #expect(full.s == "stored")
        #expect(full.encoder == 3)

        let embedded = try BSONDecoder().decode(ShadowingEmbedded.self, from: Document())
        #expect(embedded.x == 5)
    }
}

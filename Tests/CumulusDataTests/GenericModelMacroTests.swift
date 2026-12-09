import CumulusData
import Foundation
import MongoKitten
import Testing

// #191 review: `@Model` and `@Embedded` on a generic struct. The generated
// `init(from:)` declares local generic helpers; had their parameter been
// spelled `T`, it would shadow the struct's own `T` and the expansion would
// fail to compile. The macros name it with `makeUniqueName`. The structs'
// parameter must stay named `T` — that is the collision this file proves
// cannot happen, on both platforms.
@Embedded
struct GenericBox<T: Codable & Sendable> {
    var value: T
    var n: Int = 1
    var maybe: T?
}

@Model("generic_models")
struct GenericModel<T: Codable & Sendable> {
    var id: ObjectID
    var value: T
    var n: Int = 1
}

@Suite("@Model and @Embedded on a generic struct")
struct GenericModelMacroTests {
    @Test func parameterNamedTDecodes() throws {
        let sparse = try BSONDecoder().decode(GenericBox<String>.self, from: ["value": "v"] as Document)
        #expect(sparse.value == "v")
        #expect(sparse.n == 1)
        #expect(sparse.maybe == nil)

        let stored = try BSONDecoder().decode(
            GenericBox<Int>.self, from: ["value": 4, "n": 9, "maybe": 2] as Document)
        #expect(stored.value == 4)
        #expect(stored.n == 9)
        #expect(stored.maybe == 2)

        let id = ObjectID()
        let model = try BSONDecoder().decode(
            GenericModel<String>.self, from: ["_id": id, "value": "x"] as Document)
        #expect(model.id == id)
        #expect(model.value == "x")
        #expect(model.n == 1)

        #expect(GenericModel<String>.fieldPath(\GenericModel<String>.value) == "value")
    }
}

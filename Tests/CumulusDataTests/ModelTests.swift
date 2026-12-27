import Testing

@testable import CumulusData

// Hand conformances, not `@Model`: they pin M0's pluralized `collection`
// default, which only a conformance that omits `collection` reaches.
// `fieldPath(_:)` has no default since #102 (ADR 0013 §2), and
// `readonlyFields` none since #376 (ADR 0062): `@Model` emits it, so a hand
// conformance declares it.
private struct Post: Model {
    var id = ObjectID()
    static var fieldKeyPaths: [PartialKeyPath<Post>] { [] }
    static var fieldDefaults: [FieldDefault<Post>] { [] }
    static func fieldPath(_ keyPath: PartialKeyPath<Post>) -> FieldPath? { nil }
    static var readonlyFields: [PartialKeyPath<Post>] { [] }
}
private struct Category: Model {
    var id = ObjectID()
    static var fieldKeyPaths: [PartialKeyPath<Category>] { [] }
    static var fieldDefaults: [FieldDefault<Category>] { [] }
    static func fieldPath(_ keyPath: PartialKeyPath<Category>) -> FieldPath? { nil }
    static var readonlyFields: [PartialKeyPath<Category>] { [] }
}

@Suite("Model defaults")
struct ModelTests {
    @Test func defaultCollectionNamesArePluralized() {
        #expect(Post.collection == "posts")
        #expect(Category.collection == "categories")
    }
}

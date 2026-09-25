import Testing

@testable import CumulusData

// Hand conformances, not `@Model`: they pin M0's pluralized `collection`
// default, which only a conformance that omits `collection` reaches.
// `fieldPath(_:)` has no default since #102 (ADR 0013 §2).
private struct Post: Model {
    var id = ObjectID()
    static func fieldPath(_ keyPath: PartialKeyPath<Post>) -> FieldPath? { nil }
}
private struct Category: Model {
    var id = ObjectID()
    static func fieldPath(_ keyPath: PartialKeyPath<Category>) -> FieldPath? { nil }
}

@Suite("Model defaults")
struct ModelTests {
    @Test func defaultCollectionNamesArePluralized() {
        #expect(Post.collection == "posts")
        #expect(Category.collection == "categories")
    }
}

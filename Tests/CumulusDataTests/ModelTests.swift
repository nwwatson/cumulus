import Testing

@testable import CumulusData

private struct Post: Model {}
private struct Category: Model {}

@Suite("Model defaults")
struct ModelTests {
    @Test func defaultCollectionNamesArePluralized() {
        #expect(Post.collection == "posts")
        #expect(Category.collection == "categories")
    }
}

// Compile-fail fixture for CompileFailTests (#295, ADR 0046 §1): `updateAll`
// with no change must not compile — the signature takes a first change plus a
// variadic rest. The line marked `COMPILE-FAIL` is the one error; the test
// also typechecks this file with that line removed, which must succeed
// warning-free.
// Excluded from the CumulusDataTests target in Package.swift.
import CumulusData

struct Post: Model {
    var id: ObjectID
    var title: String
    static var fieldKeyPaths: [PartialKeyPath<Post>] { [] }
    static var fieldDefaults: [FieldDefault<Post>] { [] }
    static func fieldPath(_ keyPath: PartialKeyPath<Post>) -> FieldPath? {
        keyPath == \Post.id ? "_id" : keyPath == \Post.title ? "title" : nil
    }
    static var readonlyFields: [PartialKeyPath<Post>] { [] }
}

func retitle(on db: Database) async throws {
    try await Post.where(\.title == "a").updateAll(.set(\.title, to: "b"), on: db)
    try await Post.where(\.title == "a").updateAll(on: db)  // COMPILE-FAIL
}

// Compile-fail fixture for CompileFailTests (#392, ADR 0066 §1):
// `FieldUpdate.increment` takes a `KeyPath<M, Int>` only, so incrementing a
// `String` field must not compile. The line marked `COMPILE-FAIL` is the one
// error; the test also typechecks this file with that line removed, which
// must succeed warning-free.
// Excluded from the CumulusDataTests target in Package.swift.
import CumulusData

struct Post: Model {
    var id: ObjectID
    var title: String
    var lovesCount: Int
    static var fieldKeyPaths: [PartialKeyPath<Post>] { [] }
    static var fieldDefaults: [FieldDefault<Post>] { [] }
    static func fieldPath(_ keyPath: PartialKeyPath<Post>) -> FieldPath? {
        switch keyPath {
        case \Post.id: "_id"
        case \Post.title: "title"
        case \Post.lovesCount: "lovesCount"
        default: nil
        }
    }
    static var readonlyFields: [PartialKeyPath<Post>] { [] }
}

func count(on db: Database) async throws {
    try await Post.where(\.title == "a").updateAll(.increment(\.lovesCount, by: 1), on: db)
    try await Post.where(\.title == "a").updateAll(.increment(\.title, by: 1), on: db)  // COMPILE-FAIL
}

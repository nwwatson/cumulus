// Compile-fail fixture for CompileFailTests (#480, ADR 0076 §1):
// `count(groupedBy:per:on:)` has exactly two overloads, on `KeyPath<M, Date>`
// and `KeyPath<M, Date?>`, so bucketing a `String` field by day must not
// compile. The line marked `COMPILE-FAIL` is the one error; the test also
// typechecks this file with that line removed, which must succeed
// warning-free — the `Date` and `Date?` calls are the positive control and
// pin that the two overloads are not ambiguous.
// Excluded from the CumulusDataTests target in Package.swift.
import CumulusData
import Foundation

struct Post: Model {
    var id: ObjectID
    var title: String
    var createdAt: Date
    var confirmedAt: Date?
    static var fieldKeyPaths: [PartialKeyPath<Post>] { [] }
    static var fieldDefaults: [FieldDefault<Post>] { [] }
    static func fieldPath(_ keyPath: PartialKeyPath<Post>) -> FieldPath? {
        switch keyPath {
        case \Post.id: "_id"
        case \Post.title: "title"
        case \Post.createdAt: "createdAt"
        case \Post.confirmedAt: "confirmedAt"
        default: nil
        }
    }
    static var readonlyFields: [PartialKeyPath<Post>] { [] }
}

func buckets(on db: Database) async throws {
    _ = try await Post.where().count(groupedBy: \.createdAt, per: .day, on: db)
    _ = try await Post.where().count(groupedBy: \.confirmedAt, per: .month, on: db)
    _ = try await Post.where().count(groupedBy: \.title, per: .day, on: db)  // COMPILE-FAIL
}

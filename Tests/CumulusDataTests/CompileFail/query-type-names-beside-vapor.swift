// Must-compile fixture for CompileFailTests (#139, ADR 0023 Decision 5):
// `Condition` and `SortDirection` are spellable in a file that imports
// CumulusData, Foundation and Vapor. Unlike the other fixtures it has no
// `COMPILE-FAIL` line; it must typecheck warning-free. Its last line fails if
// CumulusData ever declares `SortOrder` or `Predicate` again (Decision 3: no
// aliases), because Foundation's two names would turn ambiguous. It must not
// import MongoKitten, whose `FieldPath` clashes with CumulusData's. Excluded
// from the CumulusDataTests target in Package.swift.
import CumulusData
import Foundation
import Vapor

struct Post: Model {
    var id: ObjectID
    var title: String
    var publishedAt: Date?
    static var fieldKeyPaths: [PartialKeyPath<Post>] { [] }
    static var fieldDefaults: [FieldDefault<Post>] { [] }
    static func fieldPath(_ keyPath: PartialKeyPath<Post>) -> FieldPath? {
        keyPath == \Post.id
            ? "_id" : keyPath == \Post.title ? "title" : keyPath == \Post.publishedAt ? "publishedAt" : nil
    }
    static var readonlyFields: [PartialKeyPath<Post>] { [] }
}

func neighbour(
    _ condition: Condition<Post>, _ direction: SortDirection, on req: Request
) async throws -> Post? {
    try await Post.where(condition).sort(\.publishedAt, direction).first(on: req.db)
}

func direction(_ raw: String) -> SortDirection {
    raw == "desc" ? .descending : .ascending
}

func titled(_ title: String) -> Condition<Post> {
    \.title == title
}

func foundationNamesStillResolve(_ order: SortOrder = .forward, _ predicate: Predicate<Int>? = nil) {}

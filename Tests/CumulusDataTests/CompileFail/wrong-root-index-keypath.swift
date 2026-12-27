// Compile-fail fixture for CompileFailTests (#106, ADR 0013 §8): an index
// key rooted at another model must not compile. The line marked
// `COMPILE-FAIL` is the one error; the test also typechecks this file with
// that line removed, which must succeed warning-free — which also proves a
// hand-written conformance needs no `indexes` of its own. Excluded from the
// CumulusDataTests target in Package.swift.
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

    static var indexes: [Index<Post>] {
        [
            Index(\.title),
            Index(\Category.name),  // COMPILE-FAIL
        ]
    }
}

struct Category: Model {
    var id: ObjectID
    var name: String
    static var fieldKeyPaths: [PartialKeyPath<Category>] { [] }
    static var fieldDefaults: [FieldDefault<Category>] { [] }
    static func fieldPath(_ keyPath: PartialKeyPath<Category>) -> FieldPath? {
        keyPath == \Category.id ? "_id" : keyPath == \Category.name ? "name" : nil
    }
    static var readonlyFields: [PartialKeyPath<Category>] { [] }
}

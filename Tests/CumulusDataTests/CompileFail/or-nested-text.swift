// Compile-fail fixture for CompileFailTests (#108, ADR 0016 §3): a text
// search nested in `or` must not compile. `$text` under `$or` is a server
// error in Mongo itself; Cumulus makes it unspellable, because `text` is a
// `Query` method and `Condition.or` takes `Condition`s. The line marked
// `COMPILE-FAIL` is the one error; the test also typechecks this file with
// that line removed, which must succeed warning-free. Excluded from the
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

    static var indexes: [Index<Post>] { [.text(\.title)] }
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

func searches() -> [Query<Post>] {
    [
        Post.where(\.title == "x").text("swift"),
        Post.where(.or(\.title == "x", Post.where(\.title == "y").text("swift"))),  // COMPILE-FAIL
    ]
}

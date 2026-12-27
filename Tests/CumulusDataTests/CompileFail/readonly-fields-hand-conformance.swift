// Compile-fail fixture for CompileFailTests (#376, ADR 0062 §1): `Model` has
// no default `readonlyFields`, so a hand-written conformance without one does
// not conform. This is the pin that fails if the `[]` default is ever put
// back. The line marked `COMPILE-FAIL` is the one error; the test also
// typechecks this file with that line removed, which must succeed
// warning-free. Excluded from the CumulusDataTests target in Package.swift.
import CumulusData

struct Post {
    var id: ObjectID
    var title: String
    static var fieldKeyPaths: [PartialKeyPath<Post>] { [] }
    static var fieldDefaults: [FieldDefault<Post>] { [] }
    static func fieldPath(_ keyPath: PartialKeyPath<Post>) -> FieldPath? {
        keyPath == \Post.id ? "_id" : keyPath == \Post.title ? "title" : nil
    }
}

extension Post: Model {}  // COMPILE-FAIL

// Compile-fail fixture for CompileFailTests (#376, ADR 0062 §2): a
// `readonlyFields` in the struct body whose type is inferred
// (`[WritableKeyPath<Post, Date?>]`) would miss the `Model` requirement, so
// `@Model` refuses it at its name. The line marked `COMPILE-FAIL` is the one
// error; the test also typechecks this file with that line removed, which
// must succeed warning-free — which also proves the real `@Model` plugin
// expanded. Excluded from the CumulusDataTests target in Package.swift.
import CumulusData
import Foundation

@Model("posts")
struct Post {
    var id: ObjectID
    var at: Date?

    static let readonlyFields = [\Post.at]  // COMPILE-FAIL
}

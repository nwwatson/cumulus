// Compile-fail fixture for CompileFailTests (#376, ADR 0062 §1): a
// `readonlyFields` declared in an extension collides with the one `@Model`
// emits, so it cannot be silently ignored. The line marked `COMPILE-FAIL` is
// the one error; the test also typechecks this file with that line removed,
// which must succeed warning-free — which also proves the real `@Model`
// plugin expanded. Excluded from the CumulusDataTests target in
// Package.swift.
import CumulusData
import Foundation

@Model("posts")
struct Post {
    var id: ObjectID
    var at: Date?
}

extension Post {
    static let readonlyFields = [\Post.at]  // COMPILE-FAIL
}

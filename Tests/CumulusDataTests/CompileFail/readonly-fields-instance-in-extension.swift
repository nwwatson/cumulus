// Compile-fail fixture for CompileFailTests (#376, ADR 0062 §1): an instance
// `readonlyFields` declared in an extension collides with the unavailable
// instance twin `@Model` emits, so it cannot be silently ignored. The line
// marked `COMPILE-FAIL` is the one error; the test also typechecks this file
// with that line removed, which must succeed warning-free — which also proves
// the real `@Model` plugin expanded. Excluded from the CumulusDataTests
// target in Package.swift.
import CumulusData
import Foundation

@Model("posts")
struct Post {
    var id: ObjectID
    var at: Date?
}

extension Post {
    var readonlyFields: [PartialKeyPath<Post>] { [\.at] }  // COMPILE-FAIL
}

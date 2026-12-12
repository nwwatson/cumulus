// Must-compile fixture for CompileFailTests (#362, ADR 0060): a file that
// imports only CumulusData can store a `[ObjectID: …]` or a `Set<ObjectID>`
// in a struct without Swift 6.4's "cannot use conformance of 'ObjectId' to
// 'Hashable' … 'BSON' was not imported by this file" warning. A generated
// template prop is such a stored property. Like `query-type-names-beside-
// vapor.swift` it has no `COMPILE-FAIL` line; it must typecheck warning-free.
// It must not import MongoKitten or BSON. Excluded from the CumulusDataTests
// target in Package.swift.
import CumulusData

struct LabelRows {
    let counts: [ObjectID: Int]
    let selected: Set<ObjectID>
}

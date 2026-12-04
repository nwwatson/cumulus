/// An insert the server rejected — thrown by `insert(on:)` and
/// `insert(_:on:)` when the server accepts the command but refuses a
/// document, most often a duplicate `_id` or unique-index key (code 11000).
///
/// `create(on:)` throws it too, but turns a duplicate on a declared
/// single-field unique index into ``ValidationFailed``; a duplicate `_id`, a
/// duplicate on a compound or undeclared index, and every other refusal
/// still arrive here.
///
/// Rails analogue: `ActiveRecord::RecordNotUnique` (from `create!`). The
/// driver reports a refused document as a `writeErrors` entry on a reply
/// whose `ok` is 1, not as a thrown error, so Cumulus raises this one; it
/// carries plain `Int`/`String` values and no driver type (ADR 0013 §12).
public struct InsertFailed<M: Model>: Error, Sendable, CustomStringConvertible {
    /// One refused document.
    public struct Failure: Sendable, Equatable {
        /// The document's position in the array that was inserted (0 for
        /// `insert(on:)`).
        public let index: Int
        /// The server's error code; 11000 is a duplicate key.
        public let code: Int
        /// The server's message (`E11000 duplicate key error …`).
        public let message: String

        package init(index: Int, code: Int, message: String) {
            self.index = index
            self.code = code
            self.message = message
        }
    }

    /// The document the server refused. Inserts are ordered, so the server
    /// stops at the first refusal and this holds exactly one entry.
    public let failures: [Failure]

    package init(failures: [Failure]) {
        self.failures = failures
    }

    /// `Insert into Post failed: [0] E11000 duplicate key error …`.
    public var description: String {
        let lines = failures.map { "[\($0.index)] \($0.message) (code \($0.code))" }
        return "Insert into \(M.self) failed: " + lines.joined(separator: "; ")
    }
}

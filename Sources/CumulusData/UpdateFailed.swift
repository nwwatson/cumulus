/// A `save(on:)` the server refused — most often a compound unique-index key
/// another document already holds (code 11000).
///
/// A duplicate on a declared single-field unique index is thrown as
/// ``ValidationFailed`` instead; a duplicate on a compound or undeclared
/// index, and every other refusal, arrives here.
///
/// Rails analogue: `ActiveRecord::RecordNotUnique` from `save!`. Like
/// ``InsertFailed``, it exists because the driver reports a refused write
/// as a `writeErrors` entry on a reply whose `ok` is 1, not as a thrown
/// error; it carries plain `Int`/`String` values and no driver type (ADR
/// 0013 §12). The document is unchanged on the server, and the model value
/// that was saved is unstamped: it holds what it was given plus whatever
/// its hooks changed (ADR 0026 §2).
public struct UpdateFailed<M: Model>: Error, Sendable, CustomStringConvertible {
    /// The `_id` of the document whose replacement was refused.
    public let id: ObjectID
    /// The server's error code; 11000 is a duplicate key.
    public let code: Int
    /// The server's message. On an update it is prefixed (`Plan executor
    /// error during update :: caused by :: E11000 duplicate key error …`),
    /// so search it rather than matching its start.
    public let message: String

    package init(id: ObjectID, code: Int, message: String) {
        self.id = id
        self.code = code
        self.message = message
    }

    /// `Update of Post _id 65f… failed: … E11000 duplicate key error … (code 11000)`.
    public var description: String {
        "Update of \(M.self) _id \(id.hexString) failed: \(message) (code \(code))"
    }
}

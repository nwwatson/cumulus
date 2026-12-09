/// An `updateAll(_:_:on:)` the server refused — for example code 11000 when
/// the change collides under a unique index.
///
/// Every refusal arrives here, a duplicate on a declared single-field unique
/// index included: it is not ``ValidationFailed``, because `updateAll` runs
/// no validation, and not ``UpdateFailed``, whose `id` names one document.
///
/// Rails analogue: `ActiveRecord::RecordNotUnique` and friends raised from
/// `update_all`. Like ``UpdateFailed``, it exists because the driver reports
/// a refused write as a `writeErrors` entry on a reply whose `ok` is 1, not
/// as a thrown error; it carries plain `Int`/`String` values and no driver
/// type (ADR 0013 §12, ADR 0046 §1).
///
/// One `updateMany` is atomic per document, not across documents: documents
/// the server updated before the one it refused **stay updated**.
public struct UpdateAllFailed<M: Model>: Error, Sendable, CustomStringConvertible {
    /// The query whose update was refused; its `description` shows the filter.
    public let query: Query<M>
    /// The server's error code; 11000 is a duplicate key.
    public let code: Int
    /// The server's message. On an update it is prefixed (`Plan executor
    /// error during update :: caused by :: E11000 duplicate key error …`),
    /// so search it rather than matching its start.
    public let message: String

    package init(query: Query<M>, code: Int, message: String) {
        self.query = query
        self.code = code
        self.message = message
    }

    /// `updateAll on Post failed for Query<Post>(filter: …): … E11000 duplicate key error … (code 11000)`.
    public var description: String {
        "updateAll on \(M.self) failed for \(query): \(message) (code \(code))"
    }
}

/// A `deleteAll(force:on:)` the server refused, for example code 27 for a
/// text search on a collection whose text index was never created.
///
/// Like ``UpdateAllFailed``, it exists because the driver reports a refused
/// write as a `writeErrors` entry on a reply whose `ok` is 1, not as a thrown
/// error. Ignoring it would read as "0 deleted" for a delete that never ran
/// (ADR 0100 §4). It carries plain `Int`/`String` values and no driver type
/// (ADR 0013 §12).
///
/// Rails analogue: `ActiveRecord::StatementInvalid` raised from `delete_all`.
public struct DeleteAllFailed<M: Model>: Error, Sendable, CustomStringConvertible {
    /// The query whose delete was refused; its `description` shows the filter.
    public let query: Query<M>
    /// The server's error code; 27 is a missing index.
    public let code: Int
    /// The server's message.
    public let message: String

    package init(query: Query<M>, code: Int, message: String) {
        self.query = query
        self.code = code
        self.message = message
    }

    /// `deleteAll on Post failed for Query<Post>(filter: …): text index required … (code 27)`.
    public var description: String {
        "deleteAll on \(M.self) failed for \(query): \(message) (code \(code))"
    }
}

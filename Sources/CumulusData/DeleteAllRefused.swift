/// A `deleteAll(force:on:)` that Cumulus did not send, because its query has
/// no conditions and would delete every document in the collection (ADR 0100
/// §2). Nothing was deleted.
///
/// It is thrown rather than trapped because conditions are often added at run
/// time (`if let since { query = query.where(…) }`): one that goes missing
/// fails that request, not the server.
///
/// Rails has no analogue: `PostView.delete_all` empties the table.
public struct DeleteAllRefused<M: Model>: Error, Sendable, CustomStringConvertible {
    package init() {}

    /// Names the model and its collection, and says how to go on.
    public var description: String {
        "deleteAll on \(M.self) has no conditions and would delete every document in "
            + "\"\(M.collection)\"; nothing was deleted. Add a condition with where(…), "
            + "or pass force: true to delete them all."
    }
}

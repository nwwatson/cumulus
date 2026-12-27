/// A query that Cumulus did not send, because it asks for something that
/// cannot be done (ADR 0112). It is thrown where the query runs
/// (`updateAll(_:_:on:)`, the first step of a `batches(of:on:)` loop, …), so
/// the mistake fails that request or job and not the server.
///
/// ```swift
/// try await Post.sort(\.createdAt).limit(10).deleteAll(on: db)   // throws; nothing is deleted
/// ```
///
/// A KeyPath that cannot be queried is ``UnqueryableField`` instead.
///
/// Rails analogue: the `ArgumentError` or `ActiveRecord::StatementInvalid` of
/// the same mistake. The divergence: `update_all` honours a `limit`, which
/// MongoDB's `updateMany` cannot (ADR 0046 §1).
public struct InvalidQuery<M: Model>: Error, Sendable, CustomStringConvertible {
    /// What the query asks for that cannot be done.
    public enum Reason: Sendable, Hashable {
        /// `skip` or `limit` on a query for `method`, which would ignore them
        /// and touch every match (ADR 0046 §1, §3; ADR 0100).
        case skipOrLimit(method: String)
        /// A batch size that is not positive (ADR 0046 §3).
        case batchSize(Int)
        /// An `updateAll` that changes `_id`, which MongoDB refuses.
        case changesID
        /// An `updateAll` with two changes to one path, or to a path and one
        /// inside it (ADR 0046 §2).
        case overlappingChanges(FieldPath, FieldPath)
        /// `text(_:)` on a model whose `indexes` has no `.text` (ADR 0016).
        case noTextIndex
        /// A value for the field at the path that does not encode as BSON,
        /// with the encoder's message.
        case unencodableValue(FieldPath, message: String)
    }

    public let reason: Reason

    package init(_ reason: Reason) {
        self.reason = reason
    }

    /// Names the model, and says what is wrong and what to do.
    public var description: String {
        switch reason {
        case .skipOrLimit(let method):
            "\(M.self): \(method) cannot honour skip or limit; remove them from the query."
        case .batchSize(let size):
            "\(M.self): batches(of:) needs a positive size, got \(size)."
        case .changesID:
            "\(M.self): updateAll cannot change `_id`; MongoDB refuses a change to a document's _id."
        case .overlappingChanges(let first, let second):
            "\(M.self): updateAll changes `\(first)` and `\(second)` in one call; use one change for them."
        case .noTextIndex:
            "\(M.self) declares no text index: add .text(\\.field, …) to its indexes before calling text(_:)."
        case .unencodableValue(let path, let message):
            "\(M.self).\(path): the value does not encode as BSON: \(message)"
        }
    }
}

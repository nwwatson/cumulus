import CumulusCore
import Vapor

/// No document matched — thrown by `find(_:_:on:)`, and by `save(on:)` when
/// the model's `_id` is not in the collection (never inserted, or deleted
/// since it was read). Answered with a 404 by Vapor's stock
/// `ErrorMiddleware` because it is an `AbortError` with status `.notFound`.
///
/// Rails analogue: `ActiveRecord::RecordNotFound`, which Rails turns into a
/// 404 through `rescue_responses`; here the error carries its own status, so
/// CumulusCore needs no knowledge of CumulusData (ADR 0013 §4).
public struct ModelNotFound<M: Model>: AbortError, Sendable, CustomStringConvertible {
    /// The filter the `find` sent, rendered as text
    /// (`["$and": [["status": "published"], ["slug": "hello"]]]`) — the
    /// scope's conditions as well as the found field.
    public let filter: String

    package init(query: Query<M>) {
        self.filter = query.filter.debugDescription
    }

    /// No document has this `_id`; the filter reads `["_id": ObjectId(…)]`.
    package init(id: ObjectID) {
        // Nothing resolves `\.id` through the `Model.id` requirement, so the
        // `_id` fragment is appended raw, as `firstOrInsert` does.
        var query = Query<M>()
        query.conditions.append(["_id": id])
        self.init(query: query)
    }

    /// Always `.notFound`.
    public var status: HTTPResponseStatus { .notFound }

    /// `No Post matches ["slug": "hello"]`.
    public var reason: String { "No \(M.self) matches \(filter)" }

    public var description: String { reason }
}

/// Inside `Group(errors: .json)`: a 404 whose message names the model only
/// (`Post not found`), never the filter, which holds the scope's conditions
/// (ADR 0070 decision 4).
extension ModelNotFound: JSONErrorDescribing {
    package var message: String { "\(M.self) not found" }
}

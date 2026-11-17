import Vapor

/// No document matched a `find` — thrown by `find(_:_:on:)`, and answered
/// with a 404 by Vapor's stock `ErrorMiddleware` because it is an
/// `AbortError` with status `.notFound`.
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

    /// Always `.notFound`.
    public var status: HTTPResponseStatus { .notFound }

    /// `No Post matches ["slug": "hello"]`.
    public var reason: String { "No \(M.self) matches \(filter)" }

    public var description: String { reason }
}

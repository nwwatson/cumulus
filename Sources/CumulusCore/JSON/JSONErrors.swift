import Vapor

/// The body every JSON error answers with: `{"error": "<message>"}`, Prose's
/// shape (ADR 0070 decision 4). Tests decode it.
///
/// Rails analogue: `render json: { error: e.message }` in a `rescue_from`
/// block (`Api::V1::BaseController`).
///
/// ```swift
/// #expect(try res.content.decode(JSONErrorBody.self) == JSONErrorBody(error: "Invalid API token"))
/// ```
public struct JSONErrorBody: Codable, Sendable, Equatable {
    /// The message.
    public var error: String

    /// A body holding `error`.
    public init(error: String) {
        self.error = error
    }
}

/// How a `Group` answers the errors its routes throw (ADR 0070 decision 4).
///
/// Rails analogue: the `rescue_from … render json: { error: … }` list in
/// `Api::V1::BaseController`, declared once for a group of routes instead
/// of per controller.
///
/// ```swift
/// Group(before: RateLimit(60, per: .seconds(60), name: "api"), RequireAPIToken(),
///       formToken: .skip, errors: .json) {
///     apiPosts
/// }
/// ```
///
/// With `.json`, every error a route in the group throws — the param that
/// does not parse, any filter's, the action's, an `acceptingBody` route's
/// 413 — answers `{"error": "<message>"}` (``JSONErrorBody``) with its
/// status and headers, whatever the request's `Accept` says:
///
/// | Thrown | Status | `error` |
/// |---|---|---|
/// | `JSONBodyError`, `FormError` | theirs | their fixed reason |
/// | any other `DecodingError` | 400 | "The request body could not be read." |
/// | `ModelNotFound<Post>` | 404 | "Post not found" |
/// | `ValidationFailed<M>` | 422 | the full messages as one sentence ("A, B, and C") |
/// | `AttachmentRefused` | 422 | "The file must be a JPEG, PNG, GIF or WebP image" (or the pixel limit's) |
/// | any other `AbortError` (`Abort`) | its status | its `reason` |
/// | anything else | 500 | "Internal server error", in every environment |
///
/// A thrown redirect (a status below 400) is answered as it would be
/// outside the group. The error is logged with the request's method and
/// path, never a header or the query string. A URL no route matches, and
/// the form-token check's 422 page, which is returned rather than thrown,
/// keep their HTML answers (ADR 0039, ADR 0032). Like `formToken: .skip`,
/// it is inherited by inner groups and cannot be turned off inside one.
public enum ErrorFormat: Sendable, Hashable {
    /// `{"error": "<message>"}` for every thrown error.
    case json
}

/// An error from a target CumulusCore cannot see (CumulusData's
/// `ModelNotFound` and `ValidationFailed`, ADR 0013 §4) that says how a
/// JSON error group answers it. Not app-visible API: the mapping is the
/// framework's (ADR 0070 decision 4).
package protocol JSONErrorDescribing: Error {
    /// The answer's status.
    var status: HTTPResponseStatus { get }
    /// The `error` text: fixed, holding no filter, no query and no input.
    var message: String { get }
}

/// The handler wrap of a route inside `Group(errors: .json)`, outermost of
/// all, so the form token's, an upload's and a deferred body's thrown
/// errors are caught too (ADR 0070 decision 4).
enum JSONErrors {
    static func wrapping(_ handler: @escaping RouteHandler.Handler) -> RouteHandler.Handler {
        { req in
            do {
                return try await handler(req)
            } catch {
                guard let answer = answer(for: error) else { throw error }
                // Vapor's error middleware logs an error it answers; this
                // answers it, so it logs it the same way. Method and path
                // only: a header or the query string can hold a credential.
                req.logger.report(
                    error: error, metadata: ["method": "\(req.method.rawValue)", "path": "\(req.url.path)"])
                let response = Response(status: answer.status, headers: answer.headers)
                try response.content.encode(JSONErrorBody(error: answer.message), as: .json)
                return response
            }
        }
    }

    /// The status, headers and message for `error`, by ``ErrorFormat``'s
    /// table; `nil` for a status below 400, which is rethrown untouched.
    static func answer(
        for error: any Error
    ) -> (status: HTTPResponseStatus, headers: HTTPHeaders, message: String)? {
        switch error {
        case let described as any JSONErrorDescribing:
            return (described.status, [:], described.message)
        case is DecodingError:
            // Vapor makes `DecodingError` an `AbortError` whose reason quotes
            // the rejected input, so it is matched before `AbortError`.
            return (.badRequest, [:], "The request body could not be read.")
        case let abort as any AbortError:
            guard abort.status.code >= 400 else { return nil }
            return (abort.status, abort.headers, abort.reason)
        default:
            return (.internalServerError, [:], "Internal server error")
        }
    }
}

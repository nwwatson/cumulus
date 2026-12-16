import Vapor

/// What a write action (`create`, `update`, `destroy`, a member `POST`) may
/// return: a ``FormOutcome`` for a browser form, or a ``JSONResponse`` for
/// a JSON client (ADR 0070 decision 2).
///
/// Rails analogue: none. Rails lets any action render anything; Cumulus
/// types a write action's answer so that a 200 page answering a form does
/// not compile (ADR 0027 decision 4), and widens that type by exactly one
/// JSON answer.
///
/// ```swift
/// func create(_ req: Request) async throws -> any WriteResponse {
///     guard let tag = try await Tag.where(\.name == name).first(on: req.db) else {
///         return JSONResponse.status(.unprocessableEntity, TagErrors(errors: ["Name can't be blank"]))
///     }
///     return JSONResponse.ok(TagChoice(tag))
/// }
/// ```
///
/// Exactly two types conform, `FormOutcome` and `JSONResponse`. App code
/// never conforms a type of its own: a conformance would let a page answer
/// a form again.
public protocol WriteResponse: AsyncResponseEncodable, Sendable {}

extension FormOutcome: WriteResponse {}

/// A typed JSON answer with an explicit status (ADR 0070 decision 1).
///
/// Rails analogue: `render json: value, status: :created`, and
/// `head :no_content` for ``noContent``.
///
/// ```swift
/// func create(_ req: Request) async throws -> JSONResponse<PostJSON> {
///     let input = try req.json(PostInput.self)
///     var post = Post(title: input.title)
///     try await post.create(on: req.db)
///     return .created(PostJSON(post))
/// }
/// ```
///
/// The body is encoded with Vapor's global JSON encoder, the one
/// `FormOutcome`'s `json:` twin uses, so `Content-Type` is
/// `application/json; charset=utf-8`, a `Date` is ISO 8601 without a
/// fraction (`2026-12-16T10:30:00Z`, Ruby's `Time#iso8601`), and key names
/// are the body's `CodingKeys` (`byte_size` for `byteSize`).
///
/// A 4xx can be returned or thrown. Inside `Group(errors: .json)` a thrown
/// `Abort` or `ValidationFailed` answers `{"error": …}` (see
/// ``ErrorFormat``); return ``status(_:_:)`` when the endpoint has its own
/// error shape, such as `{"errors": […]}`. `Body` is one type, so an action
/// that answers two shapes is declared `-> any WriteResponse` and returns
/// either `JSONResponse`.
public struct JSONResponse<Body: Encodable & Sendable>: WriteResponse {
    /// The answer's status.
    public var status: HTTPStatus

    /// Headers sent with the answer: `X-Total-Count`, `Link`,
    /// `Retry-After`. `Content-Type` is set when the body is encoded.
    public var headers: HTTPHeaders

    /// The body, or `nil` for ``noContent``.
    private let body: Body?

    private init(status: HTTPStatus, body: Body?) {
        self.status = status
        self.headers = HTTPHeaders()
        self.body = body
    }

    /// `body` with a 200. Rails analogue: `render json: body`.
    public static func ok(_ body: Body) -> JSONResponse {
        JSONResponse(status: .ok, body: body)
    }

    /// `body` with a 201. Rails analogue: `render json: body, status: :created`.
    public static func created(_ body: Body) -> JSONResponse {
        JSONResponse(status: .created, body: body)
    }

    /// `body` with any status: a returned 404 or 422 whose shape is the
    /// endpoint's own (`{"errors": […]}`). Rails analogue:
    /// `render json: body, status: :unprocessable_entity`.
    public static func status(_ status: HTTPStatus, _ body: Body) -> JSONResponse {
        JSONResponse(status: status, body: body)
    }

    public func encodeResponse(for request: Request) async throws -> Response {
        let response = Response(status: status, headers: headers)
        if let body {
            try response.content.encode(body, as: .json)
        }
        return response
    }
}

extension JSONResponse where Body == Never {
    /// A 204 with no body and no `Content-Type`. Rails analogue:
    /// `head :no_content`.
    public static var noContent: JSONResponse {
        JSONResponse(status: .noContent, body: nil)
    }
}

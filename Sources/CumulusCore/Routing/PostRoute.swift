import Vapor

/// One `POST` route for a caller that sends no form token — a webhook, or a
/// mail provider's one-click unsubscribe POST (RFC 8058) — whose action may
/// answer with any type, a 200 page included.
///
/// Rails analogue: `post "unsubscribe" => "unsubscribes#create"` with
/// `skip_forgery_protection only: :create`.
///
/// ```swift
/// Group(formToken: .skip) {
///     Get("unsubscribe", UnsubscribesController.show)
///     PostRoute("unsubscribe", UnsubscribesController.create)   // answers 200: RFC 8058 forbids a redirect
///     PostRoute("webhooks/stripe", StripeWebhooks.receive)
/// }
/// ```
///
/// A `PostRoute` boots only inside `Group(formToken: .skip)`; anywhere else the
/// table is refused with ``RouteError/postChecksFormToken(path:file:line:)``
/// (ADR 0044). A route that checks the form token serves a browser form, and
/// Turbo requires a form to be answered with a redirect, so those routes stay
/// on ``Resource``/``Resources`` and ``FormOutcome``. A browser form posting
/// here and expecting the 200 page sets `data-turbo="false"`.
///
/// Collection actions only: the pattern has no `:placeholder`. The enclosing
/// groups' filters still run, as under every `.skip` group.
///
/// Named `PostRoute`, not `Post`, so an app whose model is `Post` keeps that
/// name unqualified in its routes and tests (ADR 0048).
public struct PostRoute<C: Controller>: RouteContent {
    let pattern: String
    let segments: [PendingRoute.Segment]
    let file: String
    let line: Int
    let action: @Sendable (Request) async throws -> Response
    /// Set by ``acceptingUploads(upTo:)``.
    var uploadLimit: Int?
    /// Set by ``acceptingBody(upTo:)``.
    var bodyLimit: Int?

    // Keep this `some` initializer and the `any` one beside it separate, for
    // the reason `Get` gives (#194, #208).
    /// Serves a collection action — `(Request)`, such as
    /// `UnsubscribesController.create` — at `pattern`, which has no
    /// placeholder.
    public init(
        _ pattern: String,
        _ action: @escaping @Sendable (C) -> @Sendable (Request) async throws -> some AsyncResponseEncodable,
        file: String = #fileID, line: Int = #line
    ) {
        let bound = action(C())
        self.init(
            pattern: pattern, file: file, line: line,
            erased: { req in try await bound(req).encodeResponse(for: req) })
    }

    /// Serves a collection action declared `-> any AsyncResponseEncodable`,
    /// so it can answer with different types (a page, or a
    /// ``FormOutcome`` redirect), at `pattern`, which has no placeholder.
    public init(
        _ pattern: String,
        _ action: @escaping @Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable,
        file: String = #fileID, line: Int = #line
    ) {
        self.init(pattern: pattern, file: file, line: line, erased: RouteHandler.bind(action, to: C()))
    }

    private init(
        pattern: String, file: String, line: Int,
        erased: @escaping @Sendable (Request) async throws -> Response
    ) {
        self.pattern = pattern
        self.segments = PendingRoute.parse(pattern)
        self.file = file
        self.line = line
        self.action = erased
    }

    /// The pattern's path: `/unsubscribe`. Rails analogue: `unsubscribe_path`.
    public func path() -> RoutePath {
        RoutePath.joining(
            segments.map {
                switch $0 {
                case .constant(let value): value
                case .parameter(let name): ":\(name)"
                }
            })
    }

    /// Accepts `multipart/form-data` bodies of up to `limit` on this POST
    /// (ADR 0069 decision 4, ADR 0079): a file input reaches the action as an
    /// ``UploadedFile`` field of its Draft. Every other route keeps the 1 MiB
    /// form limit and answers a multipart body with a 415.
    ///
    /// ```swift
    /// Group(formToken: .skip) {
    ///     PostRoute("api/v1/assets", Api.AssetsController.create).acceptingUploads(upTo: "10mb")
    /// }
    /// ```
    ///
    /// The body is read whole before the form token, `_method`, the filters
    /// and the action (under `Group(formToken: .skip)` there is no token
    /// check). File parts are spooled to `storage/tmp/uploads/` and removed
    /// when the request ends; text parts are kept in memory, 1 MiB together
    /// at most. So an unauthenticated request costs at most `limit` in disk
    /// writes. In memory it costs at most 1 MiB of text parts and file-part
    /// names and types, plus 16 KiB of header bytes for the part being read,
    /// plus Vapor's buffered chunks (high-water mark 20), plus the reader's own
    /// copies of the chunk it is handling: a few times that one chunk's size,
    /// whatever the route's limit, freed before the next chunk is read. A body
    /// over `limit` is a 413 before any filter runs. A URL-encoded or JSON body
    /// is still collected up to 1 MiB.
    ///
    /// Rails analogue: none in Rails itself, which parses multipart on every
    /// route; the limit is nginx's `client_max_body_size` for one location.
    public func acceptingUploads(upTo limit: ByteCount) -> Self {
        var copy = self
        copy.uploadLimit = limit.value
        return copy
    }

    /// Collects a body of up to `limit` on this POST *after* the filters,
    /// for a large JSON body from an authenticated client, such as MCP's
    /// 16 MiB (ADR 0070 decision 10). Every other route collects at most
    /// 1 MiB before anything runs.
    ///
    /// ```swift
    /// Group(before: RateLimit(60, per: .seconds(60), name: "mcp"), RequireAPIToken(),
    ///       formToken: .skip, errors: .json) {
    ///     PostRoute("mcp", Mcp.SessionsController.handle).acceptingBody(upTo: "16mb")
    /// }
    /// ```
    ///
    /// The route streams its body; the filters run with the body unread
    /// (`req.body.data` is `nil` in a filter), so a request a `RateLimit`
    /// or a token filter refuses never makes the server hold it. Then a
    /// `Content-Length` or a body over `limit` is a 413, and the action
    /// reads the body with `req.json` as on any route. It boots only inside
    /// `Group(formToken: .skip)`, and not beside ``acceptingUploads(upTo:)``
    /// (``RouteError/bodyChecksFormToken(path:file:line:)``,
    /// ``RouteError/bodyAndUploads(path:file:line:)``).
    ///
    /// Rails analogue: none in Rails itself, which reads the body before
    /// any `before_action`; Prose's MCP controller checks
    /// `MAX_REQUEST_BYTES` in the action.
    public func acceptingBody(upTo limit: ByteCount) -> Self {
        var copy = self
        copy.bodyLimit = limit.value
        return copy
    }

    public func collect(into registrar: inout RouteRegistrar) {
        var route = PendingRoute(
            method: .POST, segments: segments, expectedPlaceholders: 0, pattern: pattern,
            controller: String(describing: C.self), action: nil, file: file, line: line,
            filters: registrar.filters, parameter: nil, constraint: nil,
            handler: RouteHandler.collection(
                filters: registrar.filters, deferredBody: bodyLimit, action: action))
        route.requiresSkippedFormToken = true
        route.uploadLimit = uploadLimit
        route.bodyLimit = bodyLimit
        registrar.routes.append(route)
    }
}

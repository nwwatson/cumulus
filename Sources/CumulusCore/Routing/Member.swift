import Vapor

/// One custom write action on a member of a ``Resources``: a `POST` that
/// checks the form token and answers with ``FormOutcome``, or with
/// ``JSONResponse`` for a JSON client (any ``WriteResponse``, ADR 0070).
///
/// Rails analogue: `resources :newsletters do member { post :send_newsletter } end`,
/// and its helper `send_newsletter_newsletter_path(newsletter)`.
///
/// ```swift
/// static let newsletters = Resources(in: admin, index: NewslettersController.index, show: NewslettersController.show)
/// static let sendNewsletter = Member(
///     of: newsletters, post: "send_newsletter", NewslettersController.sendNewsletter)
/// Routes.sendNewsletter.path(newsletter.id)  // "/admin/newsletters/<id>/send_newsletter"
/// ```
///
/// The parent is a value, not a block (ADR 0057): the route reads the
/// parent's base path, its `param` name and its `P`, so nothing is retyped.
/// The action takes the parsed value as its second argument, and a value
/// that does not parse as `P` is a 404 before any filter runs. The segment
/// is written out because Swift cannot read a method's name from a function
/// value; the `routeTable` row names the declaration site, as a `Get` row
/// does.
///
/// The route is its own `static let`, listed in `body` (ADR 0010 §6), and
/// its filters are the ones of the group it is listed in, not its parent's:
/// list it beside the parent. Under `Group(formToken: .skip)` the check is
/// off, as for every route there.
///
/// `POST` only. A member `GET` is a ``Get`` (`Get("admin/newsletters/:id/preview", …)`).
/// When the parent declares `new`, the member value `"new"` is unreachable:
/// the literal `new` wins (ADR 0037, ADR 0057 decision 7).
public struct Member<C: Controller, P: LosslessStringConvertible & Sendable>: RouteContent {
    /// The parent's base: its namespace's segments, then its own.
    let base: [String]
    /// The parent's placeholder name.
    let param: String
    /// The literal segments after the member value.
    let suffix: [String]
    let action: @Sendable (Request, P) async throws -> Response
    let file: String
    let line: Int
    /// Set by ``acceptingUploads(upTo:)``.
    var uploadLimit: Int?
    /// Set by ``acceptingBody(upTo:)``.
    var bodyLimit: Int?

    /// Serves `action` at `POST <parent>/:<param>/<segment>`. `segment` is
    /// literal; a `/` in it makes more than one segment
    /// (`"memberships/comp"`). `file` and `line` locate the declaration in
    /// `app.cumulus.routeTable`.
    public init<Parent: Controller>(
        of parent: Resources<Parent, P>,
        post segment: String,
        _ action: @escaping @Sendable (C) -> @Sendable (Request, P) async throws -> any WriteResponse,
        file: String = #fileID, line: Int = #line
    ) {
        self.base = parent.base
        self.param = parent.param
        self.suffix = segment.split(separator: "/").map(String.init)
        self.action = RouteHandler.bind(action, to: C())
        self.file = file
        self.line = line
    }

    /// The member's path, `value` percent-encoded:
    /// `/admin/newsletters/42/send_newsletter`. Rails analogue:
    /// `send_newsletter_admin_newsletter_path(newsletter)`.
    public func path(_ value: P) -> RoutePath {
        RoutePath.joining(base + [RoutePath.encodeSegment(value.description)] + suffix)
    }

    /// Accepts `multipart/form-data` bodies of up to `limit` on this member POST
    /// (ADR 0069 decision 4, ADR 0079): a file input reaches the action as an
    /// ``UploadedFile`` field of its Draft. Every other route keeps the 1 MiB
    /// form limit and answers a multipart body with a 415.
    ///
    /// ```swift
    /// static let importSubscribers = Member(
    ///     of: newsletters, post: "import", NewslettersController.importSubscribers
    /// ).acceptingUploads(upTo: "10mb")
    /// ```
    ///
    /// The body is read whole before the form token, the param, the filters
    /// and the action. File parts are spooled to `storage/tmp/uploads/` and
    /// removed when the request ends; text parts are kept in memory, 1 MiB
    /// together at most. So an unauthenticated request costs at most
    /// `limit` in disk writes. In memory it costs at most 1 MiB of text parts
    /// and file-part names and types, plus 16 KiB of header bytes for the part
    /// being read, plus Vapor's buffered chunks (high-water mark 20), plus the
    /// reader's own copies of the chunk it is handling: a few times that one
    /// chunk's size, whatever the route's limit, freed before the next chunk is
    /// read. A body over `limit` is a 413 before any filter runs. A URL-encoded
    /// or JSON body is still collected up to 1 MiB.
    ///
    /// Rails analogue: none in Rails itself, which parses multipart on every
    /// route; the limit is nginx's `client_max_body_size` for one location.
    public func acceptingUploads(upTo limit: ByteCount) -> Self {
        var copy = self
        copy.uploadLimit = limit.value
        return copy
    }

    /// Collects a body of up to `limit` on this member POST *after* the filters,
    /// for a large JSON body from an authenticated client, such as MCP's
    /// 16 MiB (ADR 0070 decision 10). Every other route collects at most
    /// 1 MiB before anything runs.
    ///
    /// ```swift
    /// static let importPosts = Member(of: apiPosts, post: "import", Api.PostsController.importPosts)
    ///     .acceptingBody(upTo: "16mb")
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
        let segments: [PendingRoute.Segment] =
            base.map { .constant($0) } + [.parameter(param)] + suffix.map { .constant($0) }
        var route = PendingRoute(
            method: .POST, segments: segments, expectedPlaceholders: 1,
            pattern: String(PendingRoute.display(segments).dropFirst()),
            controller: String(describing: C.self), action: nil, file: file, line: line,
            filters: registrar.filters, parameter: String(describing: P.self), constraint: nil,
            handler: RouteHandler.member(
                placeholder: param, constraint: nil, filters: registrar.filters, deferredBody: bodyLimit,
                action: action))
        route.uploadLimit = uploadLimit
        route.bodyLimit = bodyLimit
        registrar.routes.append(route)
    }
}

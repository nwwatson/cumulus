import CumulusView
import Vapor

/// What a write action (`create`, `update`, `destroy`) answers: a redirect,
/// the form again with its errors, or Turbo Streams with a redirect for
/// every other request. A redirect or an invalid answer can carry a JSON
/// twin for a client that asks for JSON.
///
/// Rails analogue: `redirect_to …, status: :see_other`,
/// `render :new, status: :unprocessable_entity`, and a `respond_to` block
/// answering `format.turbo_stream` or `format.json`, and `format.html`.
/// Write actions must return this type, so returning a plain page does not
/// compile: Turbo treats a 200 page answering a form as an error (ADR 0027
/// decision 4).
///
/// | Outcome | Turbo Stream request | Other requests |
/// |---|---|---|
/// | ``redirect(to:notice:alert:)`` | 303 | 303 |
/// | ``invalid(_:)`` | 422 page | 422 page |
/// | ``stream(_:orRedirect:notice:alert:)`` | 200 stream | 303 |
///
/// (ADR 0063 decision 3.) With `json:`, a request whose `Accept` ranks
/// `application/json` above `text/html` gets the value instead: 200 for
/// ``redirect(to:notice:alert:json:)``, 422 for ``invalid(_:json:)``
/// (ADR 0063 decision 6).
///
/// ```swift
/// func create(_ req: Request) async throws -> FormOutcome {
///     guard let post = try await savePost(req) else {
///         return .invalid(render(PostsNew(errors: ["Title can't be blank"])))
///     }
///     return .redirect(to: Routes.posts.path(post.slug), notice: "Post created.")
/// }
/// ```
public struct FormOutcome: AsyncResponseEncodable, Sendable {
    private enum Kind: Sendable {
        case redirect(RoutePath)
        case invalid(@Sendable (Request) async throws -> Response)
        case stream([TurboStream], RoutePath)
    }

    private let kind: Kind

    /// The flash messages a redirect leaves for the next rendered page.
    let notice: String?
    let alert: String?

    /// The JSON twin's body, encoded when a request asks for JSON; `nil`
    /// when the action gave none.
    private var json: (@Sendable (Request) throws -> Response)? = nil

    private init(kind: Kind, notice: String?, alert: String?) {
        self.kind = kind
        self.notice = notice
        self.alert = alert
    }

    /// Sends the browser to `path` with a 303. Rails analogue:
    /// `redirect_to path, notice: "…", status: :see_other`.
    ///
    /// `notice` and `alert` go into `req.flash`, so the next rendered page
    /// shows them as `context.flash` (ADR 0029 decision 2). Each one given
    /// replaces that field of anything already in `req.flash`; the other
    /// field is kept.
    public static func redirect(
        to path: RoutePath, notice: String? = nil, alert: String? = nil
    ) -> FormOutcome {
        FormOutcome(kind: .redirect(path), notice: notice, alert: alert)
    }

    /// ``redirect(to:notice:alert:)``, or `json` with a 200 to a request
    /// whose `Accept` ranks `application/json` above `text/html` (by q-value,
    /// counting wildcards; ADR 0039 decision 1's rule). Rails analogue:
    /// `respond_to { |f| f.html { redirect_to path, notice: "…" }; f.json { render json: … } }`.
    ///
    /// The action saves once and returns both answers; there is no branch
    /// to forget (ADR 0063 decision 6). The JSON answer is
    /// `application/json; charset=utf-8`, encoded with Vapor's JSON encoder
    /// (`ContentConfiguration`), so key names are the value's `CodingKeys`.
    /// It ignores `notice` and `alert` and leaves `req.flash` alone: no page
    /// follows it. Turbo's and a browser's `Accept` get the 303.
    ///
    /// ```swift
    /// return .redirect(
    ///     to: Routes.adminPosts.editPath(post.slug), notice: "Post updated.",
    ///     json: SavedPost(slug: post.slug, url: …, editURL: …))
    /// ```
    public static func redirect<JSON: Encodable & Sendable>(
        to path: RoutePath, notice: String? = nil, alert: String? = nil, json: JSON
    ) -> FormOutcome {
        var outcome = redirect(to: path, notice: notice, alert: alert)
        outcome.json = Self.encoder(json, status: .ok)
        return outcome
    }

    /// Shows `page` with a 422, whatever status `render` was given. Rails
    /// analogue: `render :new, status: :unprocessable_entity`.
    public static func invalid<Page: Template>(_ page: Rendered<Page>) -> FormOutcome {
        FormOutcome(
            kind: .invalid { req in try await page.encodeResponse(for: req) }, notice: nil, alert: nil)
    }

    /// ``invalid(_:)``, or `json` with a 422 to a request whose `Accept`
    /// ranks `application/json` above `text/html` (ADR 0039 decision 1's
    /// rule). Rails analogue:
    /// `respond_to { |f| f.html { render :edit, status: :unprocessable_entity }; f.json { render json: { errors: … }, status: :unprocessable_entity } }`.
    ///
    /// The page is not rendered for a JSON request. See
    /// ``redirect(to:notice:alert:json:)`` for the encoding.
    ///
    /// ```swift
    /// return .invalid(render(AdminPostsEdit(…)), json: ["errors": failed.errors.fullMessages])
    /// ```
    public static func invalid<Page: Template, JSON: Encodable & Sendable>(
        _ page: Rendered<Page>, json: JSON
    ) -> FormOutcome {
        var outcome = invalid(page)
        outcome.json = Self.encoder(json, status: .unprocessableEntity)
        return outcome
    }

    /// Encodes `value` as the JSON answer with `status`.
    private static func encoder<JSON: Encodable & Sendable>(_ value: JSON, status: HTTPStatus)
        -> @Sendable (Request) throws -> Response
    {
        { _ in
            let response = Response(status: status)
            try response.content.encode(value, as: .json)
            return response
        }
    }

    /// Answers a Turbo request with `streams`, and every other request with
    /// a 303 to `path`.
    ///
    /// Rails analogue:
    /// `respond_to { |f| f.turbo_stream { render turbo_stream: […] }; f.html { redirect_to path } }`.
    /// The action returns both answers and the request's `Accept` picks
    /// one, so there is no branch to forget (ADR 0063 decision 2):
    ///
    /// - When `Accept` names `text/vnd.turbo-stream.html` with a non-zero
    ///   `q` (Turbo sends it with every non-GET form), the answer is 200
    ///   with `Content-Type: text/vnd.turbo-stream.html; charset=utf-8` and
    ///   the streams written back to back. It is 200 for a failure too
    ///   (a form replaced with its errors): Turbo applies a stream at any
    ///   status. Each template renders with the request's `RenderContext`
    ///   — asset paths and the form token, so a streamed form still posts —
    ///   and no layout.
    /// - Otherwise (JavaScript off, no `Accept`, `*/*`) it is exactly
    ///   ``redirect(to:notice:alert:)``: a 303 with the flash written.
    ///
    /// `notice` and `alert` are for the redirect only (ADR 0063 decision 5).
    /// The stream answer ignores them, shows an empty `context.flash`, and
    /// leaves a flash the browser sent for the next rendered page. A stream
    /// shows a message by putting it in the streamed markup.
    ///
    /// With no streams it answers a Turbo request 200 with an empty body,
    /// which Turbo ignores.
    ///
    /// ```swift
    /// return .stream(
    ///     .append("comments", CommentRow(comment: comment)),
    ///     orRedirect: Routes.posts.path(post.slug).anchor("comment_\(comment.id.hexString)"))
    /// ```
    public static func stream(
        _ streams: TurboStream..., orRedirect path: RoutePath, notice: String? = nil, alert: String? = nil
    ) -> FormOutcome {
        FormOutcome(kind: .stream(streams, path), notice: notice, alert: alert)
    }

    public func encodeResponse(for request: Request) async throws -> Response {
        if let json, !ErrorPagesMiddleware.prefersHTML(request.headers.accept) {
            return try json(request)
        }
        switch kind {
        case .redirect(let path):
            return redirect(to: path, for: request)
        case .invalid(let encode):
            let response = try await encode(request)
            response.status = .unprocessableEntity
            return response
        case .stream(let streams, let path):
            guard request.acceptsTurboStream else { return redirect(to: path, for: request) }
            return try streamResponse(streams, for: request)
        }
    }

    /// The 303 to `path`, writing `notice` and `alert` into `req.flash`.
    /// `.redirect` and the fallback of `.stream` share it so they cannot
    /// drift.
    private func redirect(to path: RoutePath, for request: Request) -> Response {
        if notice != nil || alert != nil {
            let earlier = request.flash
            request.flash = FlashMessages(notice: notice ?? earlier.notice, alert: alert ?? earlier.alert)
        }
        return Response(status: .seeOther, headers: ["Location": path.description])
    }

    /// The 200 stream answer. The context's flash is empty and the incoming
    /// flash is not consumed: no page follows a stream (ADR 0063
    /// decision 4). The bytes go straight into the body, as `Rendered`'s do.
    private func streamResponse(_ streams: [TurboStream], for request: Request) throws -> Response {
        let context = try request.application.assets.renderContext(
            for: request, csrfToken: request.signedCookies[FormToken.cookieName])
        var buffer = HTMLBuffer()
        for stream in streams {
            stream.render(into: &buffer, context: context)
        }
        let body = buffer.withUnsafeBytes { request.byteBufferAllocator.buffer(bytes: $0) }
        let response = Response(status: .ok, body: .init(buffer: body))
        response.headers.contentType = .turboStream
        return response
    }
}

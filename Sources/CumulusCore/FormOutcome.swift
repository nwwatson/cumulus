import CumulusView
import Vapor

/// What a write action (`create`, `update`, `destroy`) answers: a redirect,
/// or the form again with its errors.
///
/// Rails analogue: `redirect_to …, status: :see_other` and
/// `render :new, status: :unprocessable_entity`. Write actions must return
/// this type, so returning a plain page does not compile: Turbo treats a 200
/// answer to a form as an error (ADR 0027 decision 4).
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
    }

    private let kind: Kind

    /// The flash messages a redirect leaves for the next rendered page.
    let notice: String?
    let alert: String?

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

    /// Shows `page` with a 422, whatever status `render` was given. Rails
    /// analogue: `render :new, status: :unprocessable_entity`.
    public static func invalid<Page: Template>(_ page: Rendered<Page>) -> FormOutcome {
        FormOutcome(
            kind: .invalid { req in try await page.encodeResponse(for: req) }, notice: nil, alert: nil)
    }

    public func encodeResponse(for request: Request) async throws -> Response {
        switch kind {
        case .redirect(let path):
            if notice != nil || alert != nil {
                let earlier = request.flash
                request.flash = FlashMessages(notice: notice ?? earlier.notice, alert: alert ?? earlier.alert)
            }
            return Response(status: .seeOther, headers: ["Location": path.description])
        case .invalid(let encode):
            let response = try await encode(request)
            response.status = .unprocessableEntity
            return response
        }
    }
}

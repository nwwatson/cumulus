import CumulusView
import Vapor

/// A compiled template waiting to become an HTTP response.
///
/// Rails analogue: `ActionController`'s `render` / implicit render. Rendering
/// is deferred to `encodeResponse(for:)` rather than done inside `render(_:)`
/// itself: the framework holds the request exactly where it builds the
/// `RenderContext` (M1 fills the asset paths and the importmap from `app.cumulus.assets` here, ADR 0011;
/// M2 fills `flash` and the form token here, ADRs 0029 and 0028, without any
/// action signature changing) —
/// the request itself never reaches a template. Branching between rendering
/// and, say, a redirect is an M2 concern; a `Rendered` is always exactly one
/// outcome.
public struct Rendered<Page: Template>: AsyncResponseEncodable, Sendable {
    /// The template to render.
    public let page: Page

    /// The response's status code.
    public let status: HTTPStatus

    /// Messages for this page only, given to `render(_:status:notice:alert:)`.
    let notice: String?
    let alert: String?

    /// Renders `page` into an `HTMLBuffer` and copies its bytes straight
    /// into a `.buffer` response body — never a `String`. Vapor's serializer
    /// writes a `.buffer` body as-is; a `.string` body would be re-copied
    /// into a `ByteBuffer` at serialization time, so `.buffer` is the one
    /// that avoids the extra copy.
    ///
    /// The page shows the flash the browser sent, which the response then
    /// deletes, merged per field with this render's `notice` and `alert`
    /// (this render's win). A message set with `req.flash` in this request is
    /// for the next page and is not shown (ADR 0029 decision 2).
    ///
    /// The page's form token is the `form_token` cookie's: the one this
    /// request set (`StartFormToken`, `req.resetFormToken()`) if any, else
    /// the one the browser sent. With neither, `context.csrfTokenField` and
    /// `context.csrfMetaTags` are empty (ADR 0029 decision 7).
    public func encodeResponse(for request: Request) async throws -> Response {
        let incoming = request.incomingFlash
        request.consumeFlash()
        let flash = FlashMessages(notice: notice ?? incoming.notice, alert: alert ?? incoming.alert)
        var buffer = HTMLBuffer()
        page.render(
            into: &buffer,
            context: try request.application.cumulus.assets.renderContext(
                for: request, flash: flash, csrfToken: request.signedCookies[FormToken.cookieName]))
        let body = buffer.withUnsafeBytes { request.byteBufferAllocator.buffer(bytes: $0) }
        let response = Response(status: status, body: .init(buffer: body))
        response.headers.contentType = .html
        return response
    }
}

extension Controller {
    /// Renders `page` into a response.
    ///
    /// Rails analogue: `render` / the implicit render at the end of an
    /// action. Returns a `Rendered<Page>`, whose `encodeResponse(for:)` does
    /// the actual rendering when Vapor encodes the response.
    ///
    /// `notice` and `alert` show on this page only, as `context.flash`
    /// (Rails analogue: `flash.now`). A failed form uses `alert:`:
    ///
    /// ```swift
    /// return .invalid(render(AdminSessionsNew(), alert: "Invalid email or password."))
    /// ```
    public func render<Page: Template>(
        _ page: Page, status: HTTPStatus = .ok, notice: String? = nil, alert: String? = nil
    ) -> Rendered<Page> {
        Rendered(page: page, status: status, notice: notice, alert: alert)
    }
}

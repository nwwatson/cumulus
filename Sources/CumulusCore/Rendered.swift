import CumulusView
import Vapor

/// A compiled template waiting to become an HTTP response.
///
/// Rails analogue: `ActionController`'s `render` / implicit render. Rendering
/// is deferred to `encodeResponse(for:)` rather than done inside `render(_:)`
/// itself: the framework holds the request exactly where it builds the
/// `RenderContext` (M1 fills the asset paths and the importmap from `app.assets` here, ADR 0011;
/// M2 CSRF/flash fill it in there without any action signature changing) —
/// the request itself never reaches a template. Branching between rendering
/// and, say, a redirect is an M2 concern; a `Rendered` is always exactly one
/// outcome.
public struct Rendered<Page: Template>: AsyncResponseEncodable, Sendable {
    /// The template to render.
    public let page: Page

    /// The response's status code.
    public let status: HTTPStatus

    /// Renders `page` into an `HTMLBuffer` and copies its bytes straight
    /// into a `.buffer` response body — never a `String`. Vapor's serializer
    /// writes a `.buffer` body as-is; a `.string` body would be re-copied
    /// into a `ByteBuffer` at serialization time, so `.buffer` is the one
    /// that avoids the extra copy.
    public func encodeResponse(for request: Request) async throws -> Response {
        var buffer = HTMLBuffer()
        page.render(into: &buffer, context: try request.application.assets.renderContext(for: request))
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
    public func render<Page: Template>(_ page: Page, status: HTTPStatus = .ok) -> Rendered<Page> {
        Rendered(page: page, status: status)
    }
}

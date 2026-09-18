import CumulusView
import Vapor

/// A compiled template waiting to become an HTTP response.
///
/// Rails analogue: `ActionController`'s `render` / implicit render. Rendering
/// is deferred to `encodeResponse(for:)` rather than done inside `render(_:)`
/// itself: the framework holds the request exactly where it builds the
/// `RenderContext` (M0 builds the empty `RenderContext()`; M1 asset paths and
/// M2 CSRF/flash fill it in there without any action signature changing) —
/// the request itself never reaches a template. Branching between rendering
/// and, say, a redirect is an M2 concern; a `Rendered` is always exactly one
/// outcome.
public struct Rendered<Page: Template>: AsyncResponseEncodable, Sendable {
    /// The template to render.
    public let page: Page

    /// The response's status code.
    public let status: HTTPStatus

    public func encodeResponse(for request: Request) async throws -> Response {
        let html = page.renderedHTML(context: RenderContext())
        let response = Response(status: status, body: .init(string: html))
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

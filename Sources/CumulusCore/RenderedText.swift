import CumulusView
import Vapor

/// A compiled `.txt` template waiting to become an HTTP response.
///
/// Rails analogue: `render plain:`, or rendering a `*.text.erb` template.
/// It follows `Rendered`'s contract exactly (ADR 0006, extended by ADR 0012):
/// rendering is deferred to `encodeResponse(for:)`, the body is a `.buffer`
/// copied straight from the buffer's bytes, and the status comes from
/// `render(_:status:)`. The `Content-Type` is `text/plain; charset=utf-8`.
public struct RenderedText<Document: TextTemplate>: AsyncResponseEncodable, Sendable {
    /// The template to render.
    public let document: Document

    /// The response's status code.
    public let status: HTTPStatus

    /// Renders `document` into a `TextBuffer` and copies its bytes straight
    /// into a `.buffer` response body — never a `String`, as `Rendered` does.
    public func encodeResponse(for request: Request) async throws -> Response {
        var buffer = TextBuffer()
        document.render(
            into: &buffer, context: try request.application.cumulus.assets.renderContext(for: request))
        let body = buffer.withUnsafeBytes { request.byteBufferAllocator.buffer(bytes: $0) }
        let response = Response(status: status, body: .init(buffer: body))
        response.headers.contentType = .plainText
        return response
    }
}

extension Controller {
    /// Renders a plain-text `document` — a compiled `.txt` template — into a
    /// response.
    ///
    /// Rails analogue: `render plain:` / rendering a `.text.erb` template.
    /// The same spelling as the HTML `render(_:status:)`; Swift picks this
    /// overload because the template's type is a `TextTemplate` (ADR 0012).
    public func render<Document: TextTemplate>(_ document: Document, status: HTTPStatus = .ok)
        -> RenderedText<Document>
    {
        RenderedText(document: document, status: status)
    }
}

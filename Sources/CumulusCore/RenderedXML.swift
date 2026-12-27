import CumulusView
import Vapor

/// A compiled `.xml` or `.rss` template waiting to become an HTTP response.
///
/// Rails analogue: `render` inside `respond_to { |format| format.xml }`.
/// It follows `Rendered`'s contract exactly (ADR 0006, extended by ADR 0012):
/// rendering is deferred to `encodeResponse(for:)`, where the framework
/// builds the `RenderContext`; the body is a `.buffer` copied straight from
/// the buffer's bytes; the status comes from `render(_:status:)`. Only the
/// `Content-Type` differs, and it is a fact of `Document`'s type, not of the
/// call site: `.rss` is `application/rss+xml; charset=utf-8` and `.xml` is
/// `application/xml; charset=utf-8`.
public struct RenderedXML<Document: XMLTemplate>: AsyncResponseEncodable, Sendable {
    /// The template to render.
    public let document: Document

    /// The response's status code.
    public let status: HTTPStatus

    /// Renders `document` into an `XMLBuffer` and copies its bytes straight
    /// into a `.buffer` response body — never a `String`, as `Rendered` does.
    public func encodeResponse(for request: Request) async throws -> Response {
        var buffer = XMLBuffer()
        document.render(
            into: &buffer, context: try request.application.cumulus.assets.renderContext(for: request))
        let body = buffer.withUnsafeBytes { request.byteBufferAllocator.buffer(bytes: $0) }
        let response = Response(status: status, body: .init(buffer: body))
        response.headers.contentType = Self.contentType
        return response
    }

    /// The header `Document.mediaType` names. Vapor has `.xml` but no RSS
    /// constant, so the RSS type is built here with the same `charset`.
    static var contentType: HTTPMediaType {
        switch Document.mediaType {
        case .xml: .xml
        case .rss: HTTPMediaType(type: "application", subType: "rss+xml", parameters: ["charset": "utf-8"])
        }
    }
}

extension Controller {
    /// Renders an XML `document` — a compiled `.xml` or `.rss` template —
    /// into a response.
    ///
    /// Rails analogue: `render` for `format.xml`. The same spelling as the
    /// HTML `render(_:status:)`: Swift picks this overload because the
    /// template's type is an `XMLTemplate`, so there is no `as:` argument and
    /// a feed cannot be served as HTML (ADR 0012).
    public func render<Document: XMLTemplate>(_ document: Document, status: HTTPStatus = .ok)
        -> RenderedXML<Document>
    {
        RenderedXML(document: document, status: status)
    }
}

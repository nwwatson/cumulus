/// A compiled `.xml` or `.rss` template (ADR 0012).
///
/// The CumulusTemplates compiler emits one struct per file, exactly as it
/// does for `.html` (`Template`), but conforming here and rendering into an
/// `XMLBuffer` — so a feed cannot be rendered as HTML, nor an HTML page as a
/// feed, and `SafeHTML` cannot reach the document raw.
///
/// Rails analogue: a `*.xml.builder` template selected by `format.xml` in
/// `respond_to`. The divergence is that the format is a fact of the type,
/// fixed when the template compiles, rather than negotiated per request.
public protocol XMLTemplate: Sendable {
    /// Which XML document this is — `.xml` or `.rss` — emitted by the
    /// compiler from the file's extension. `RenderedXML` (CumulusCore) maps
    /// it to the response's `Content-Type`.
    static var mediaType: XMLMediaType { get }

    /// Appends this template's XML to `buffer`.
    func render(into buffer: inout XMLBuffer, context: RenderContext)
}

extension XMLTemplate {
    /// Renders this template to a `String`.
    ///
    /// Byte-identical to what a `RenderedXML` response carries for the same
    /// template and context; the response path itself skips the `String`.
    ///
    /// Rails analogue: `render_to_string`.
    public func renderedXML(context: RenderContext = RenderContext()) -> String {
        var buffer = XMLBuffer()
        render(into: &buffer, context: context)
        return buffer.content
    }
}

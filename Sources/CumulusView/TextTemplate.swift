/// A compiled `.txt` template (ADR 0012).
///
/// The CumulusTemplates compiler emits one struct per file, as for `.html`
/// (`Template`), but conforming here and rendering into a `TextBuffer`,
/// whose interpolations append verbatim.
///
/// Rails analogue: a `*.text.erb` template, or `render plain:`.
public protocol TextTemplate: Sendable {
    /// Appends this template's text to `buffer`.
    func render(into buffer: inout TextBuffer, context: RenderContext)
}

extension TextTemplate {
    /// Renders this template to a `String`.
    ///
    /// Byte-identical to what a `RenderedText` response carries for the same
    /// template and context; the response path itself skips the `String`.
    ///
    /// Rails analogue: `render_to_string`.
    public func renderedText(context: RenderContext = RenderContext()) -> String {
        var buffer = TextBuffer()
        render(into: &buffer, context: context)
        return buffer.content
    }
}

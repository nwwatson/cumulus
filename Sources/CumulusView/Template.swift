/// A compiled template.
///
/// The CumulusTemplates compiler emits one struct per `.html` file: its typed
/// `@template(…)` props become stored properties and its body becomes
/// `render(into:context:)` (ADR 0004). Components are templates invoked by
/// other templates; layouts are templates that wrap a body.
///
/// Rails analogue: the method ERB compiles a template into — with
/// ViewComponent's shape, since a Cumulus template is a value with typed
/// props rather than a script reading ivars. The divergence is where the
/// props come from: Swift type-checks them at build time, so a missing or
/// mistyped prop is a compile error, not a `nil` in production.
public protocol Template: Sendable {
    /// Appends this template's HTML to `buffer`.
    ///
    /// Rendering is buffer-passing at every layer — templates, components and
    /// layouts all append to the one buffer rather than returning strings to
    /// be concatenated (ADR 0004).
    func render(into buffer: inout HTMLBuffer, context: RenderContext)
}

extension Template {
    /// Renders this template to a `String`.
    ///
    /// Convenience for tests, mailers, and anything else rendering without a
    /// request in hand. `Rendered` (CumulusCore) does not call this method
    /// when it encodes a response: it renders into an `HTMLBuffer` of its
    /// own and copies the bytes straight into the response body, skipping
    /// the `String`. The two paths render the same bytes either way — this
    /// method is byte-identical to what a response carries for the same
    /// template and context.
    ///
    /// Rails analogue: `render_to_string`.
    public func renderedHTML(context: RenderContext = RenderContext()) -> String {
        var buffer = HTMLBuffer()
        render(into: &buffer, context: context)
        return buffer.content
    }
}

/// A compiled template. The CumulusTemplates compiler emits one struct per
/// .html file: its typed props become stored properties, its body becomes
/// `render(into:context:)`. Components are templates invoked by other
/// templates; layouts are templates that wrap a body.
public protocol Template: Sendable {
    func render(into buffer: inout HTMLBuffer, context: RenderContext)
}

/// Per-request rendering state (request info, CSRF token, flash, etc. —
/// grows with the milestones; deliberately minimal today).
public struct RenderContext: Sendable {
    public init() {}
}

extension Template {
    /// Convenience for tests and non-request rendering.
    public func renderedHTML(context: RenderContext = RenderContext()) -> String {
        var buffer = HTMLBuffer()
        render(into: &buffer, context: context)
        return buffer.content
    }
}

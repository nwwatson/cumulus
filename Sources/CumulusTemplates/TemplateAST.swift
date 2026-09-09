/// A parsed template: the tree #4 walks to emit Swift and #8 reads positions
/// out of.
///
/// The ERB analogue is `ERB::Compiler`'s compiled source string — the
/// divergence is that Cumulus keeps a tree, because generated Swift needs the
/// body of a layout or a component nested inside a closure rather than
/// appended in sequence (ADR 0004).
///
/// A template with no `@template` header is representable: most of the corpus
/// has none, and whether a header is *required* to compile is codegen's call,
/// at the point it must emit a struct's stored properties.
public struct TemplateAST: Equatable, Sendable {
    /// The template's top-level nodes, in source order. `@template` and
    /// `@layout` stay in place here; `header` and `layout` find them.
    public let nodes: [TemplateNode]

    public init(nodes: [TemplateNode]) {
        self.nodes = nodes
    }

    /// The props the template declares, or `nil` when it declares no header.
    /// Empty means `@template()` — declared and taking nothing.
    public var header: [TemplateProp]? {
        for node in nodes {
            if case .header(let props) = node.kind { return props }
        }
        return nil
    }

    /// The raw Swift of the template's `@layout(…)`, or `nil` when it declares
    /// none. The Rails analogue is `layout "public"`.
    public var layout: String? {
        for node in nodes {
            if case .layout(let swift) = node.kind { return swift }
        }
        return nil
    }
}

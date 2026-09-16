/// The body a wrapping template renders: a page's markup inside its layout,
/// or the children between a component's tags (ADR 0004).
///
/// Rails analogue: the block behind `yield` in a layout, and ViewComponent's
/// `content`. The divergence is that the slot is a typed member of the
/// generated struct rather than a runtime `@view_flow` lookup, so a template
/// that declares no slot rejects a body at compile time.
///
/// A closure rather than `any Template` or a pre-rendered `SafeHTML`: a page
/// body is not a named template, so an existential would force codegen to
/// synthesize a struct per body just to capture the enclosing scope (`@for`
/// variables and all), which a closure captures for free; and a `SafeHTML`
/// would be an intermediate `String` per layer, where rendering stays
/// buffer-passing at every layer instead.
public struct Slot: Sendable {
    private let body: @Sendable (inout HTMLBuffer, RenderContext) -> Void

    /// Wraps the closure that appends the body to the buffer it is handed.
    ///
    /// Codegen writes `Slot { buffer, context in … }`, naming the parameters
    /// after `render(into:context:)`'s own so the emitted statements read the
    /// same inside the slot as outside it.
    public init(_ body: @escaping @Sendable (inout HTMLBuffer, RenderContext) -> Void) {
        self.body = body
    }

    /// The slot that renders nothing — the default a slot-declaring
    /// template's memberwise init gives `children`, which is what makes
    /// `<Card title="Empty" />` and `@layout(Layouts.Public(title: …))` legal
    /// without a `children:` argument.
    public static let empty = Slot { _, _ in }

    /// Appends the body to `buffer`. What `@children` emits.
    ///
    /// Rails analogue: `yield`.
    public func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        body(&buffer, context)
    }
}

/// A template that wraps a body. Codegen emits this conformance for any
/// template whose `@template` header declares `children: Slot` (ADR 0004).
///
/// Rails analogue: a layout (`layout "public"` plus `yield`), and a
/// ViewComponent that renders `content`. The divergence is that a page names
/// its layout as a Swift value — `@layout(Layouts.Public(title: post.title))`
/// — and hands it the body by assigning `children`, so the layout's own props
/// are type-checked like any other template's.
public protocol Layout: Template {
    /// The body this template renders wherever it writes `@children`.
    var children: Slot { get set }
}

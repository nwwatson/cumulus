import Testing

@testable import CumulusView

/// The runtime half of layouts (#6, ADR 0004): a `Slot` is a buffer-passing
/// closure, and a `Layout` is a `Template` holding one.
@Suite("Slot")
struct SlotTests {
    /// Stands in for what codegen emits for `@template(title: String,
    /// children: Slot)`: a `var` with a default, so the memberwise init takes
    /// `children:` last and optionally.
    private struct Page: Layout {
        let title: String
        var children: Slot = .empty

        func render(into buffer: inout HTMLBuffer, context: RenderContext) {
            buffer.raw("<main>")
            buffer.text(title)
            children.render(into: &buffer, context: context)
            buffer.raw("</main>")
        }
    }

    @Test("the empty slot appends nothing")
    func emptyRendersNothing() {
        var buffer = HTMLBuffer()
        buffer.raw("<main>")
        Slot.empty.render(into: &buffer, context: RenderContext())

        #expect(buffer.content == "<main>")
    }

    @Test("a slot appends into the caller's buffer, escaping as the buffer does")
    func appendsIntoTheCallersBuffer() {
        var buffer = HTMLBuffer()
        buffer.raw("<main>")
        let slot = Slot { buffer, _ in
            buffer.raw("<b>")
            buffer.text("a & b")
        }
        slot.render(into: &buffer, context: RenderContext())

        #expect(buffer.content == "<main><b>a &amp; b")
    }

    @Test("a layout constructed without children renders an empty slot until one is assigned")
    func layoutConformanceDefaultsChildren() {
        var page = Page(title: "t")
        #expect(page.renderedHTML() == "<main>t</main>")

        page.children = Slot { buffer, _ in buffer.raw("<p>body</p>") }
        #expect(page.renderedHTML() == "<main>t<p>body</p></main>")
    }

    /// Under Swift 6 strict concurrency this only compiles if `Slot` is
    /// `Sendable` — the criterion as a build failure rather than a review note.
    @Test func valuesCrossAConcurrencyBoundary() async {
        let slot = Slot { buffer, _ in buffer.raw("<p>x</p>") }
        let context = RenderContext()

        let html = await Task { @Sendable () -> String in
            var page = Page(title: "t")
            page.children = slot
            var buffer = HTMLBuffer()
            page.render(into: &buffer, context: context)
            return buffer.content
        }.value

        #expect(html == "<main>t<p>x</p></main>")
    }
}

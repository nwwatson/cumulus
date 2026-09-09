import Testing

@testable import CumulusView

@Suite("Template")
struct TemplateTests {
    private struct Page: Template {
        let title: String
        let body: SafeHTML
        let subtitle: String?
        let views: Int

        func render(into buffer: inout HTMLBuffer, context: RenderContext) {
            buffer.raw("<h1>")
            buffer.text(title)
            buffer.raw("</h1>")
            buffer.text(subtitle)
            buffer.raw("<p>")
            buffer.text(body)
            buffer.text(views)
            buffer.raw("</p>")
        }
    }

    private static let page = Page(
        title: "Nick & co",
        body: SafeHTML(trusted: "<em>rich</em>"),
        subtitle: nil,
        views: 3
    )

    @Test func renderedHTMLMatchesAnExplicitContext() {
        var buffer = HTMLBuffer()
        Self.page.render(into: &buffer, context: RenderContext())
        #expect(Self.page.renderedHTML() == buffer.content)
        #expect(Self.page.renderedHTML() == "<h1>Nick &amp; co</h1><p><em>rich</em>3</p>")
    }

    @Test func renderedHTMLAcceptsAContextArgument() {
        #expect(Self.page.renderedHTML(context: RenderContext()) == Self.page.renderedHTML())
    }

    /// Under Swift 6 strict concurrency this only compiles if `Template`
    /// values, `HTMLBuffer`, and `RenderContext` are `Sendable` — the
    /// acceptance criterion as a build failure rather than a review note.
    @Test func valuesCrossAConcurrencyBoundary() async {
        let page = Self.page
        let context = RenderContext()
        var seed = HTMLBuffer()
        seed.raw("<main>")
        let buffer = seed

        let html = await Task { @Sendable () -> String in
            var buffer = buffer
            page.render(into: &buffer, context: context)
            buffer.raw("</main>")
            return buffer.content
        }.value

        #expect(html == "<main><h1>Nick &amp; co</h1><p><em>rich</em>3</p></main>")
    }
}

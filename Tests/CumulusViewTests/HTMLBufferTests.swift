import Testing

@testable import CumulusView

@Suite("HTMLBuffer")
struct HTMLBufferTests {
    @Test func escapesInterpolatedText() {
        var buffer = HTMLBuffer()
        buffer.text("<script>alert(\"x\") & 'y'</script>")
        #expect(buffer.content == "&lt;script&gt;alert(&quot;x&quot;) &amp; &#39;y&#39;&lt;/script&gt;")
    }

    @Test func safeHTMLPassesThroughUnescaped() {
        var buffer = HTMLBuffer()
        buffer.raw(SafeHTML(trusted: "<em>rich text</em>"))
        #expect(buffer.content == "<em>rich text</em>")
    }

    @Test func templatesRenderEscapedProps() {
        struct Hello: Template {
            let name: String

            func render(into buffer: inout HTMLBuffer, context: RenderContext) {
                buffer.raw("<h1>")
                buffer.text(name)
                buffer.raw("</h1>")
            }
        }

        #expect(Hello(name: "Nick & co").renderedHTML() == "<h1>Nick &amp; co</h1>")
    }
}

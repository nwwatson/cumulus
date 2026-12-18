import Testing

@testable import CumulusView

/// `<turbo-stream>` markup (#394, ADR 0063 decision 1), rendered from
/// hand-written templates with no request.
@Suite("TurboStream")
struct TurboStreamTests {
    /// A component that escapes its one value, as compiled templates do.
    private struct Row: Template {
        let text: String

        func render(into buffer: inout HTMLBuffer, context: RenderContext) {
            buffer.raw("<li>")
            buffer.text(text)
            buffer.raw("</li>")
        }
    }

    /// A component that writes the form token and an asset path.
    private struct TokenForm: Template {
        func render(into buffer: inout HTMLBuffer, context: RenderContext) {
            buffer.raw("<form>")
            buffer.text(context.csrfTokenField)
            buffer.raw("<img src=\"")
            buffer.escaped(context.assetPath("a.css"))
            buffer.raw("\"></form>")
        }
    }

    private func rendered(_ streams: TurboStream..., context: RenderContext = RenderContext()) -> String {
        var buffer = HTMLBuffer()
        for stream in streams { stream.render(into: &buffer, context: context) }
        return buffer.content
    }

    @Test("append and replace render one turbo-stream element each")
    func streamActionsRender() {
        #expect(
            rendered(.append("comments", Row(text: "Hi")))
                == #"<turbo-stream action="append" target="comments"><template><li>Hi</li></template></turbo-stream>"#
        )
        #expect(
            rendered(.replace("comment_form", Row(text: "Hi")))
                == #"<turbo-stream action="replace" target="comment_form"><template><li>Hi</li></template></turbo-stream>"#
        )
    }

    @Test("the target is attribute-escaped")
    func targetIsAttributeEscaped() {
        #expect(
            rendered(.append(#"a"b<c&d"#, Row(text: "x")))
                == #"<turbo-stream action="append" target="a&quot;b&lt;c&amp;d"><template><li>x</li></template></turbo-stream>"#
        )
    }

    @Test("remove renders a turbo-stream element with no template")
    func removeRendersWithNoTemplate() {
        #expect(
            rendered(.remove("ai-empty-state"))
                == #"<turbo-stream action="remove" target="ai-empty-state"></turbo-stream>"#
        )
    }

    @Test("remove's target is attribute-escaped")
    func removeTargetIsAttributeEscaped() {
        #expect(
            rendered(.remove(#"a"b<c&d"#))
                == #"<turbo-stream action="remove" target="a&quot;b&lt;c&amp;d"></turbo-stream>"#
        )
    }

    @Test("a remove and an append render back to back, in order")
    func removeRendersInOrderWithOthers() {
        #expect(
            rendered(.remove("e"), .append("a", Row(text: "1")))
                == #"<turbo-stream action="remove" target="e"></turbo-stream>"#
                + #"<turbo-stream action="append" target="a"><template><li>1</li></template></turbo-stream>"#
        )
    }

    @Test("the template's markup is written raw, and a value it escaped stays escaped once")
    func templateHTMLIsWrittenRaw() {
        let html = rendered(.replace("t", Row(text: "a<b & c")))
        #expect(html.contains("<template><li>a&lt;b &amp; c</li></template>"))
        #expect(!html.contains("&lt;li&gt;"))
        #expect(!html.contains("&amp;lt;"))
    }

    @Test("two streams render back to back, in order")
    func streamsRenderInOrder() {
        #expect(
            rendered(.append("a", Row(text: "1")), .replace("b", Row(text: "2")))
                == #"<turbo-stream action="append" target="a"><template><li>1</li></template></turbo-stream>"#
                + #"<turbo-stream action="replace" target="b"><template><li>2</li></template></turbo-stream>"#
        )
    }

    @Test("the template renders with the context it is given")
    func rendersWithTheGivenContext() {
        let context = RenderContext(assetPaths: ["a.css": "/assets/a-123.css"], csrfToken: "tok")
        #expect(
            rendered(.replace("f", TokenForm()), context: context)
                == #"<turbo-stream action="replace" target="f"><template><form>"#
                + #"<input type="hidden" name="authenticity_token" value="tok" autocomplete="off">"#
                + #"<img src="/assets/a-123.css"></form></template></turbo-stream>"#
        )
    }

    @Test("append(_:text:) writes the text escaped inside <template>, never as markup")
    func textChunkIsEscaped() {
        let html = rendered(.append("x", text: "<img src=x onerror=alert(1)>"))
        #expect(
            html
                == #"<turbo-stream action="append" target="x"><template>"#
                + "&lt;img src=x onerror=alert(1)&gt;</template></turbo-stream>")
        // Nothing between <template> and </template> opens a tag.
        let inner = html.split(separator: "<template>")[1].split(separator: "</template>")[0]
        #expect(!inner.contains("<"))
    }

    @Test("TurboStreamSource writes the subscription's path attribute-escaped")
    func streamSourceMarkup() {
        let source = TurboStreamSource(subscription: StreamSubscription(path: #"/streams?s=a&b"c"#))
        #expect(
            source.renderedHTML()
                == #"<turbo-stream-source src="/streams?s=a&amp;b&quot;c"></turbo-stream-source>"#)
    }
}

import CumulusTesting
import CumulusView
import Testing

/// `RenderedTurboStreams` (#394, ADR 0063 decision 7) against what
/// `TurboStream` writes, and against bodies that are not streams.
@Suite("RenderedTurboStreams")
struct RenderedTurboStreamsTests {
    /// Writes its markup as given.
    private struct Markup: Template {
        let html: SafeHTML

        init(_ html: String) { self.html = SafeHTML(trusted: html) }

        func render(into buffer: inout HTMLBuffer, context: RenderContext) {
            buffer.raw(html)
        }
    }

    private func rendered(_ streams: TurboStream...) -> String {
        var buffer = HTMLBuffer()
        for stream in streams { stream.render(into: &buffer, context: RenderContext()) }
        return buffer.content
    }

    @Test("one stream reads back as its action, target and html")
    func oneStream() throws {
        let streams = try RenderedTurboStreams(rendered(.append("comments", Markup("<li>Hi</li>"))))
        #expect(streams.count == 1)
        #expect(streams[0].action == "append")
        #expect(streams[0].target == "comments")
        #expect(streams[0].html == "<li>Hi</li>")
    }

    @Test("two streams read back in order")
    func twoStreams() throws {
        let streams = try RenderedTurboStreams(
            rendered(.append("a", Markup("<li>1</li>")), .replace("b", Markup("<p>2</p>"))))
        #expect(streams.map(\.action) == ["append", "replace"])
        #expect(streams.map(\.target) == ["a", "b"])
        #expect(streams.map(\.html) == ["<li>1</li>", "<p>2</p>"])
    }

    @Test("a remove reads back as its action and target, with empty html")
    func removeReadsBack() throws {
        let streams = try RenderedTurboStreams(rendered(.remove("ai-empty-state")))
        #expect(streams.count == 1)
        #expect(streams[0].action == "remove")
        #expect(streams[0].target == "ai-empty-state")
        #expect(streams[0].html == "")
    }

    @Test("a remove between other streams reads back in order")
    func removeAmongOthers() throws {
        let streams = try RenderedTurboStreams(
            rendered(.append("a", Markup("<li>1</li>")), .remove("e"), .replace("b", Markup("<p>2</p>"))))
        #expect(streams.map(\.action) == ["append", "remove", "replace"])
        #expect(streams.map(\.target) == ["a", "e", "b"])
        #expect(streams.map(\.html) == ["<li>1</li>", "", "<p>2</p>"])
    }

    @Test("a remove's escaped target is decoded")
    func removeEscapedTargetIsDecoded() throws {
        let streams = try RenderedTurboStreams(rendered(.remove(#"a"b<c&d'e>"#)))
        #expect(streams[0].target == #"a"b<c&d'e>"#)
    }

    @Test("an escaped target is decoded, and the html is returned as written")
    func escapedTargetIsDecoded() throws {
        let streams = try RenderedTurboStreams(rendered(.replace(#"a"b<c&d'e>"#, Markup("<b>a&amp;b</b>"))))
        #expect(streams[0].target == #"a"b<c&d'e>"#)
        #expect(streams[0].html == "<b>a&amp;b</b>")
    }

    @Test("content holding its own template element is read whole")
    func nestedTemplate() throws {
        let inner = #"<div><template id="x"><p>t</p></template><template>u</template></div>"#
        let streams = try RenderedTurboStreams(
            rendered(.append("a", Markup(inner)), .append("b", Markup("<template\n>v</template>"))))
        #expect(streams.map(\.html) == [inner, "<template\n>v</template>"])
    }

    @Test("a template-like name that is not template does not count as an opening")
    func templateLikeName() throws {
        let inner = "<templates>x"
        let streams = try RenderedTurboStreams(rendered(.append("a", Markup(inner))))
        #expect(streams[0].html == inner)
    }

    @Test("an empty body is an empty collection")
    func emptyBody() throws {
        let streams = try RenderedTurboStreams("")
        #expect(streams.isEmpty)
        #expect(streams.map(\.action) == [])
    }

    @Test(
        "a body that is not streams throws",
        arguments: [
            "<!DOCTYPE html><html><body><p>page</p></body></html>",
            #"<turbo-stream action="append" target="a"><template>x</template></turbo-stream>tail"#,
            #"<turbo-stream action="append" target="a"><template>x</template></turbo-stream>"#
                + "\n"
                + #"<turbo-stream action="append" target="b"><template>y</template></turbo-stream>"#,
            " " + #"<turbo-stream action="append" target="a"><template>x</template></turbo-stream>"#,
            #"<turbo-stream action="append" target="a"><template>x</template>"#,
            #"<turbo-stream action="append" target="a"><template>x"#,
            #"<turbo-stream action="append" target="a"><template><template>x</template></turbo-stream>"#,
            #"<turbo-stream action="append" target="a"#,
            #"<turbo-stream target="a" action="append"><template>x</template></turbo-stream>"#,
            #"<turbo-stream action="remove" target="a"><template>x</template></turbo-stream>"#,
            #"<turbo-stream action="append" target="a"></turbo-stream>"#,
            #"<turbo-stream action="remove" target="a">"#,
            #"<turbo-stream action="remove" target="a"></turbo-stream>tail"#,
        ])
    func notStreamsThrows(body: String) {
        #expect(throws: (any Error).self) { try RenderedTurboStreams(body) }
    }
}

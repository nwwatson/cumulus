import Testing

@testable import CumulusView

@Suite("XMLTemplate and TextTemplate")
struct XMLTemplateTests {
    private struct Feed: XMLTemplate {
        static let mediaType: XMLMediaType = .rss

        let title: String
        let summary: String?
        let count: Int

        func render(into buffer: inout XMLBuffer, context: RenderContext) {
            buffer.raw("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<title>")
            buffer.text(title)
            buffer.raw("</title>")
            buffer.text(summary)
            buffer.raw("<count>")
            buffer.text(count)
            buffer.raw("</count>")
        }
    }

    private struct Sitemap: XMLTemplate {
        static let mediaType: XMLMediaType = .xml

        func render(into buffer: inout XMLBuffer, context: RenderContext) {
            buffer.raw("<urlset/>")
        }
    }

    private struct Robots: TextTemplate {
        let sitemapURL: String

        func render(into buffer: inout TextBuffer, context: RenderContext) {
            buffer.raw("User-agent: *\nSitemap: ")
            buffer.text(sitemapURL)
            buffer.raw("\n")
        }
    }

    private static let feed = Feed(title: "Nick & co", summary: nil, count: 3)
    private static let robots = Robots(sitemapURL: "https://x.test/sitemap.xml?a&b")

    @Test func renderedXMLMatchesAnExplicitContext() {
        var buffer = XMLBuffer()
        Self.feed.render(into: &buffer, context: RenderContext())
        #expect(Self.feed.renderedXML() == buffer.content)
        #expect(Self.feed.renderedXML(context: RenderContext()) == Self.feed.renderedXML())
        #expect(
            Self.feed.renderedXML()
                == "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<title>Nick &amp; co</title><count>3</count>")
    }

    @Test func renderedTextMatchesAnExplicitContext() {
        var buffer = TextBuffer()
        Self.robots.render(into: &buffer, context: RenderContext())
        #expect(Self.robots.renderedText() == buffer.content)
        #expect(Self.robots.renderedText(context: RenderContext()) == Self.robots.renderedText())
        #expect(Self.robots.renderedText() == "User-agent: *\nSitemap: https://x.test/sitemap.xml?a&b\n")
    }

    /// Under Swift 6 strict concurrency this only compiles if the template
    /// values, both buffers, and `RenderContext` are `Sendable`.
    @Test func valuesCrossAConcurrencyBoundary() async {
        let feed = Self.feed
        let robots = Self.robots
        let context = RenderContext()
        var xmlSeed = XMLBuffer()
        xmlSeed.raw("<rss>")
        let xmlBuffer = xmlSeed
        var textSeed = TextBuffer()
        textSeed.raw("# robots\n")
        let textBuffer = textSeed

        let rendered = await Task { @Sendable () -> (String, String) in
            var xml = xmlBuffer
            feed.render(into: &xml, context: context)
            var text = textBuffer
            robots.render(into: &text, context: context)
            return (xml.content, text.content)
        }.value

        #expect(rendered.0.hasPrefix("<rss><?xml"))
        #expect(rendered.1 == "# robots\nUser-agent: *\nSitemap: https://x.test/sitemap.xml?a&b\n")
    }

    /// `mediaType` is a static requirement: it is readable from the type
    /// alone, before any value exists — which is what lets the extension,
    /// not the call site, fix the content type (ADR 0012).
    @Test func mediaTypeIsAStaticRequirement() {
        func mediaType<Document: XMLTemplate>(of _: Document.Type) -> XMLMediaType {
            Document.mediaType
        }
        #expect(mediaType(of: Feed.self) == .rss)
        #expect(mediaType(of: Sitemap.self) == .xml)
    }
}

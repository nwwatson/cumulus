import Testing

@testable import CumulusView

@Suite("TextBuffer")
struct TextBufferTests {
    /// A `text/plain` body is not parsed as markup, so `text` escapes
    /// nothing — an `&` in a URL stays an `&` (ADR 0012).
    @Test func textAppendsVerbatim() {
        var buffer = TextBuffer()
        buffer.text("a & b <c> \"d\" 'e' https://x.test/?a=1&b=2 naïve 日本")
        buffer.text(3)
        buffer.text("<b>"[...])
        #expect(buffer.content == "a & b <c> \"d\" 'e' https://x.test/?a=1&b=2 naïve 日本3<b>")
    }

    @Test func optionalNilRendersNothing() {
        var none = TextBuffer()
        none.text(Int?.none)
        none.text(String?.none)
        #expect(none.content == "")

        var some = TextBuffer()
        some.text(Int?(3))
        some.text(String?("&"))
        #expect(some.content == "3&")
        #expect(!some.content.contains("Optional"))
    }

    @Test func rawAndTextShareOneByteStream() {
        var buffer = TextBuffer()
        buffer.raw("User-agent: *\nSitemap: ")
        buffer.text("https://x.test/sitemap.xml?a&b")
        buffer.raw("\n")
        #expect(buffer.content == "User-agent: *\nSitemap: https://x.test/sitemap.xml?a&b\n")
        #expect(buffer.withUnsafeBytes { Array($0) } == Array(buffer.content.utf8))
    }
}

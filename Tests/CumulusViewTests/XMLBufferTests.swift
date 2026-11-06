import Foundation
import Testing

@testable import CumulusView

@Suite("XMLBuffer")
struct XMLBufferTests {
    /// The "no duplicate escaper" proof (ADR 0012): `XMLBuffer.text` must
    /// produce exactly what `HTMLBuffer.escape` does for the five characters
    /// and for non-ASCII either side of them.
    @Test func escapesTheFiveEntitiesLikeHTMLBuffer() {
        let input = "<script>alert(\"x\") & 'y'</script> é&é 😀<日本>"
        var buffer = XMLBuffer()
        buffer.text(input)
        #expect(buffer.content == HTMLBuffer.escape(input))
        #expect(
            buffer.content
                == "&lt;script&gt;alert(&quot;x&quot;) &amp; &#39;y&#39;&lt;/script&gt; é&amp;é 😀&lt;日本&gt;")
    }

    @Test func rawAppendsStaticStringsVerbatim() {
        var buffer = XMLBuffer()
        buffer.raw("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<rss version='2.0'>a & b résumé 😀")
        #expect(
            buffer.content == "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<rss version='2.0'>a & b résumé 😀")
        #expect(buffer.withUnsafeBytes { Array($0) } == Array(buffer.content.utf8))
    }

    @Test func optionalNilRendersNothing() {
        var none = XMLBuffer()
        none.text(String?.none)
        none.text(Int?.none)
        #expect(none.content == "")

        var some = XMLBuffer()
        some.text(String?("a & b"))
        some.text(Int?(7))
        #expect(some.content == "a &amp; b7")
        #expect(!some.content.contains("Optional"))
    }

    /// A `description` containing markup pins the order: describe, then escape.
    @Test func customStringConvertibleIsEscaped() {
        struct Money: CustomStringConvertible {
            let cents: Int
            var description: String { "<\(cents)>" }
        }

        var buffer = XMLBuffer()
        buffer.text(42)
        buffer.text(true)
        buffer.text("a<b"[...])
        buffer.text(Money(cents: 99))
        #expect(buffer.content == "42truea&lt;b&lt;99&gt;")
    }

    #if canImport(Darwin)
        /// A bridged `NSString` holding non-ASCII has no contiguous UTF-8
        /// storage, so it takes the shared escaper's fallback path — the same
        /// case `HTMLBuffer bridged strings` covers.
        @Test func bridgedNonASCIIStringEscapes() {
            let bridged = NSString(string: "日本語&<é>") as String
            var buffer = XMLBuffer()
            buffer.text(bridged)
            #expect(buffer.content == "日本語&amp;&lt;é&gt;")
            #expect(buffer.content == HTMLBuffer.escape("日本語&<é>"))
        }
    #endif
}

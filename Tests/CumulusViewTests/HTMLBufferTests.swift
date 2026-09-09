import Foundation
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

@Suite("HTMLBuffer static chunks")
struct HTMLBufferStaticChunkTests {
    @Test func staticChunksAppendVerbatim() {
        var buffer = HTMLBuffer()
        buffer.raw("<p class=\"card\" data-x='y'>a & b\nrésumé 😀</p>")
        #expect(buffer.content == "<p class=\"card\" data-x='y'>a & b\nrésumé 😀</p>")
    }

    @Test func interleavedRawAndTextPreserveOrder() {
        var buffer = HTMLBuffer()
        buffer.raw("<h1>")
        buffer.text("Nick & co")
        buffer.raw("</h1><p>")
        buffer.raw(SafeHTML(trusted: "<em>ok</em>"))
        buffer.text("<end>")
        buffer.raw("</p>")
        #expect(buffer.content == "<h1>Nick &amp; co</h1><p><em>ok</em>&lt;end&gt;</p>")
    }
}

/// Byte-level escaping must never split a multi-byte scalar, so the rows put
/// non-ASCII either side of an escape byte on purpose.
private let escapingRows: [(input: String, expected: String)] = [
    ("&", "&amp;"),
    ("<", "&lt;"),
    (">", "&gt;"),
    ("\"", "&quot;"),
    ("'", "&#39;"),
    ("&<>\"'", "&amp;&lt;&gt;&quot;&#39;"),
    ("plain text, no escapes", "plain text, no escapes"),
    ("", ""),
    ("é&é", "é&amp;é"),
    ("😀&😀", "😀&amp;😀"),
    ("e\u{301}&e\u{301}", "e\u{301}&amp;e\u{301}"),
    ("日本語&日本語", "日本語&amp;日本語"),
    ("&é", "&amp;é"),
    ("é&", "é&amp;"),
]

@Suite("HTMLBuffer escaping")
struct HTMLBufferEscapingTests {
    @Test(arguments: escapingRows)
    func escapesTheFiveCharacters(row: (input: String, expected: String)) {
        var buffer = HTMLBuffer()
        buffer.text(row.input)
        #expect(buffer.content == row.expected)
    }

    @Test(arguments: escapingRows)
    func escapeFunctionMatchesTextOverload(row: (input: String, expected: String)) {
        var buffer = HTMLBuffer()
        buffer.text(row.input)
        #expect(HTMLBuffer.escape(row.input) == buffer.content)
    }

    @Test func handlesInputLongerThanTheDefaultReservation() {
        let unit = "abc&déf<"
        let input = String(repeating: unit, count: 100_000)
        let expected = String(repeating: "abc&amp;déf&lt;", count: 100_000)
        var buffer = HTMLBuffer()
        buffer.text(input)
        #expect(buffer.content == expected)
    }

    @Test func escapingIsIdempotentPerAppendNotAcrossAppends() {
        var buffer = HTMLBuffer()
        buffer.text("a&b")
        buffer.text("c<d")
        #expect(buffer.content == "a&amp;bc&lt;d")
    }
}

@Suite("HTMLBuffer interpolation")
struct HTMLBufferInterpolationTests {
    /// A `description` containing `<` pins the order: describe, then escape.
    private struct Money: CustomStringConvertible {
        let cents: Int
        var description: String { "<\(cents)>" }
    }

    @Test func stringIsEscaped() {
        var buffer = HTMLBuffer()
        buffer.text("a & b")
        #expect(buffer.content == "a &amp; b")
    }

    @Test func safeHTMLIsRawAndMatchesRawOverload() {
        var text = HTMLBuffer()
        text.text(SafeHTML(trusted: "<em>ok</em>"))
        var raw = HTMLBuffer()
        raw.raw(SafeHTML(trusted: "<em>ok</em>"))
        #expect(text.content == "<em>ok</em>")
        #expect(text.content == raw.content)
    }

    @Test func describableValuesAreDescribedThenEscaped() {
        var buffer = HTMLBuffer()
        buffer.text(42)
        buffer.text(1.5)
        buffer.text(true)
        buffer.text("a<b"[...])
        buffer.text(Character("<"))
        buffer.text(Money(cents: 99))
        #expect(buffer.content == "421.5truea&lt;b&lt;&lt;99&gt;")
    }

    @Test func optionalStringRendersValueOrNothing() {
        var some = HTMLBuffer()
        some.text(String?("a & b"))
        #expect(some.content == "a &amp; b")

        var none = HTMLBuffer()
        none.text(String?.none)
        #expect(none.content == "")
    }

    @Test func optionalDescribableRendersValueOrNothing() {
        var some = HTMLBuffer()
        some.text(Int?(42))
        #expect(some.content == "42")

        var none = HTMLBuffer()
        none.text(Int?.none)
        #expect(none.content == "")
    }

    @Test func optionalSafeHTMLRendersRawOrNothing() {
        var some = HTMLBuffer()
        some.text(SafeHTML?(SafeHTML(trusted: "<em>ok</em>")))
        #expect(some.content == "<em>ok</em>")

        var none = HTMLBuffer()
        none.text(SafeHTML?.none)
        #expect(none.content == "")
    }

    @Test func optionalsNeverRenderTheOptionalWrapper() {
        var buffer = HTMLBuffer()
        buffer.text(Int?(7))
        buffer.text(String?("x"))
        #expect(!buffer.content.contains("Optional"))
    }
}

#if canImport(Darwin)
    @Suite("HTMLBuffer bridged strings")
    struct HTMLBufferBridgedStringTests {
        /// Darwin `NSString`-backed strings have no contiguous UTF-8 storage,
        /// so they take the escaper's fallback path. Same bytes out. The
        /// bridge itself is Darwin-only, hence the guard.
        @Test(arguments: escapingRows)
        func bridgedStringsEscapeIdentically(row: (input: String, expected: String)) {
            let bridged = NSString(string: row.input) as String
            var buffer = HTMLBuffer()
            buffer.text(bridged)
            #expect(buffer.content == row.expected)
        }
    }
#endif

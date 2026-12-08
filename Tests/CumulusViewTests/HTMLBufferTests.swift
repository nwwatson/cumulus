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

    @Test func bytesMatchContentUTF8() {
        var buffer = HTMLBuffer()
        buffer.raw("<p>")
        buffer.text("a<b & \"c\" 'd' naïve — 日本")
        buffer.raw("</p>")
        #expect(buffer.withUnsafeBytes { Array($0) } == Array(buffer.content.utf8))
        #expect(buffer.withUnsafeBytes { $0.count } == buffer.content.utf8.count)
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
        #expect(HTMLBuffer.escape(input) == expected)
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

/// ADR 0038: `escaped` is what generated code calls in `<title>`/`<textarea>`
/// content and attribute values. For every type it accepts it writes exactly
/// what `text` writes; its `SafeHTML` overloads are unavailable, which
/// `CompileFailTests` (the `view-escaped-` fixtures) pins.
@Suite("HTMLBuffer escaped")
struct HTMLBufferEscapedTests {
    @Test func stringMatchesText() {
        var escaped = HTMLBuffer()
        escaped.escaped(#"<a href="x">'&'</a>"#)
        var text = HTMLBuffer()
        text.text(#"<a href="x">'&'</a>"#)
        #expect(escaped.content == "&lt;a href=&quot;x&quot;&gt;&#39;&amp;&#39;&lt;/a&gt;")
        #expect(escaped.content == text.content)
    }

    @Test func intMatchesText() {
        var escaped = HTMLBuffer()
        escaped.escaped(42)
        var text = HTMLBuffer()
        text.text(42)
        #expect(escaped.content == "42")
        #expect(escaped.content == text.content)
    }

    @Test func optionalStringRendersValueOrNothing() {
        var some = HTMLBuffer()
        some.escaped(String?("a & b"))
        #expect(some.content == "a &amp; b")

        var none = HTMLBuffer()
        none.escaped(String?.none)
        #expect(none.content == "")
    }

    /// `SafeCSS` is `CustomStringConvertible`, so `style={ css }` keeps
    /// compiling — and is escaped there, not written raw.
    @Test func safeCSSIsEscapedNotRaw() {
        var escaped = HTMLBuffer()
        escaped.escaped(SafeCSS(trusted: #""Playfair Display", serif"#))
        var text = HTMLBuffer()
        text.text(SafeCSS(trusted: #""Playfair Display", serif"#))
        #expect(escaped.content == "&quot;Playfair Display&quot;, serif")
        #expect(escaped.content == text.content)
    }
}

#if canImport(Darwin)
    @Suite("HTMLBuffer bridged strings")
    struct HTMLBufferBridgedStringTests {
        /// A `String` with no contiguous UTF-8 storage takes the escaper's
        /// fallback path, which must produce the same bytes as the fast one.
        ///
        /// Not every bridged string reaches it: a pure-ASCII `NSString` is
        /// contiguous after bridging, so only the non-ASCII rows exercise the
        /// fallback. `someRowIsNonContiguous` guards that at least one still
        /// does. The bridge itself is Darwin-only, hence the `#if`.
        @Test(arguments: escapingRows)
        func bridgedStringsEscapeIdentically(row: (input: String, expected: String)) {
            let bridged = NSString(string: row.input) as String
            var buffer = HTMLBuffer()
            buffer.text(bridged)
            #expect(buffer.content == row.expected)
        }

        /// Fails loudly if the corpus stops covering the fallback — whether
        /// because the rows changed or because the stdlib started handing back
        /// contiguous storage for every bridged string.
        @Test func someRowIsNonContiguous() {
            let nonContiguous = escapingRows.filter { row in
                let bridged = NSString(string: row.input) as String
                return bridged.utf8.withContiguousStorageIfAvailable { _ in true } == nil
            }
            #expect(!nonContiguous.isEmpty)
        }
    }
#endif

/// `</` rows for `css(_:)`: every one written `<\/`, and nothing else touched.
/// Non-ASCII sits either side of the rewrite so a scalar split would show.
private let cssCloserRows: [(input: String, expected: String)] = [
    ("</style>", #"<\/style>"#),
    ("</STYLE>", #"<\/STYLE>"#),
    ("a</b</c", #"a<\/b<\/c"#),
    ("<", "<"),
    ("/", "/"),
    ("<<//", #"<<\//"#),
    ("é</日本", #"é<\/日本"#),
]

/// Interpolation inside `<style>` (ADR 0021, #165): trusted by type, written
/// without HTML escaping, and never able to spell the element's closer.
@Suite("HTMLBuffer css")
struct HTMLBufferCSSTests {
    @Test func safeCSSIsWrittenByteForByte() {
        var buffer = HTMLBuffer()
        buffer.css(SafeCSS(trusted: "\"Playfair Display\", Georgia, serif; a & b > 'c'"))
        #expect(buffer.content == "\"Playfair Display\", Georgia, serif; a & b > 'c'")
        #expect(!buffer.content.contains("&quot;"))
    }

    @Test(arguments: cssCloserRows)
    func closerIsAlwaysEscaped(row: (input: String, expected: String)) {
        var buffer = HTMLBuffer()
        buffer.css(SafeCSS(trusted: row.input))
        #expect(buffer.content == row.expected)
    }

    @Test func optionalSafeCSSRendersValueOrNothing() {
        var none = HTMLBuffer()
        none.css(SafeCSS?.none)
        #expect(none.content == "")

        var some = HTMLBuffer()
        some.css(SafeCSS?(SafeCSS(trusted: "a</b")))
        var plain = HTMLBuffer()
        plain.css(SafeCSS(trusted: "a</b"))
        #expect(some.content == plain.content)
    }

    /// `Float(0.1)` is the reason the floating-point overload describes the
    /// value itself rather than converting it to `Double` first.
    @Test func numbersAreWrittenAsTheirDescription() {
        var buffer = HTMLBuffer()
        buffer.css(700)
        buffer.raw(" ")
        buffer.css(UInt8(255))
        buffer.raw(" ")
        buffer.css(2.5)
        buffer.raw(" ")
        buffer.css(Float(0.1))
        #expect(buffer.content == "700 255 2.5 0.1")
    }

    /// A rewrite inside each value alone would let `{ a }{ b }` spell the
    /// closer across two calls, so `css` also reads the buffer's last byte.
    @Test func closerCannotBeSpelledAcrossTwoCalls() {
        var buffer = HTMLBuffer()
        buffer.css(SafeCSS(trusted: "a<"))
        buffer.css(SafeCSS(trusted: "/style>"))
        #expect(buffer.content == #"a<\/style>"#)
        #expect(!buffer.content.contains("</style"))
    }

    /// An empty value appends nothing and leaves a trailing `<` in place, so
    /// the next call still sees it.
    @Test func emptySafeCSSAppendsNothingAndKeepsTheTrailingLessThan() {
        var buffer = HTMLBuffer()
        buffer.raw("a<")
        buffer.css(SafeCSS(trusted: ""))
        #expect(buffer.content == "a<")
        buffer.css(SafeCSS(trusted: "/style>"))
        #expect(buffer.content == #"a<\/style>"#)
    }

    /// `nil` and empty values between the `<` and the `/` write nothing, so
    /// the carry survives them.
    @Test func closerCannotBeSpelledAcrossNilAndEmptyCalls() {
        var buffer = HTMLBuffer()
        buffer.css(SafeCSS(trusted: "a<"))
        buffer.css(nil as SafeCSS?)
        buffer.css(SafeCSS(trusted: ""))
        buffer.css(SafeCSS(trusted: "/style>"))
        #expect(buffer.content == #"a<\/style>"#)
    }

    @Test func aLeadingSlashAfterAnythingButALessThanIsUntouched() {
        var buffer = HTMLBuffer()
        buffer.raw("<style>")
        buffer.css(SafeCSS(trusted: "/* x */"))
        #expect(buffer.content == "<style>/* x */")
    }
}

#if canImport(Darwin)
    @Suite("HTMLBuffer css bridged strings")
    struct HTMLBufferCSSBridgedStringTests {
        /// A bridged, non-ASCII `NSString` exposes no contiguous UTF-8, so
        /// `css` takes its fallback copy and must write the same bytes.
        @Test func bridgedValueTakesTheFallbackAndMatches() {
            let bridged = NSString(string: "é</日本") as String
            #expect(bridged.utf8.withContiguousStorageIfAvailable { _ in true } == nil)

            var buffer = HTMLBuffer()
            buffer.css(SafeCSS(trusted: bridged))
            #expect(buffer.content == #"é<\/日本"#)
        }
    }
#endif

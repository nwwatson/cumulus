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

    // MARK: - XML-forbidden characters (ADR 0022)

    /// The 29 C0 controls XML 1.0 forbids: U+0000-U+0008, U+000B, U+000C,
    /// U+000E-U+001F.
    private static let forbiddenControls: [UInt32] =
        Array(0x00...0x08) + [0x0B, 0x0C] + Array(0x0E...0x1F)

    /// Everything XML 1.0 forbids that a Swift `String` can hold: the 29
    /// controls plus U+FFFE and U+FFFF.
    private static let allForbidden: [UInt32] = forbiddenControls + [0xFFFE, 0xFFFF]

    private static func rendered(_ value: String) -> String {
        var buffer = XMLBuffer()
        buffer.text(value)
        return buffer.content
    }

    private static func scalar(_ code: UInt32) -> String {
        String(Character(Unicode.Scalar(code)!))
    }

    @Test func forbiddenListHasTwentyNineControls() {
        #expect(Self.forbiddenControls.count == 29)
    }

    @Test(arguments: XMLBufferTests.forbiddenControls)
    func forbiddenControlsBecomeReplacementCharacter(code: UInt32) {
        let input = "a" + Self.scalar(code) + "b"
        #expect(Self.rendered(input) == "a\u{FFFD}b")
    }

    @Test(
        arguments: [
            (0x08, true), (0x09, false), (0x0A, false), (0x0B, true), (0x0C, true),
            (0x0D, false), (0x0E, true), (0x1F, true), (0x20, false), (0x7F, false),
        ] as [(UInt32, Bool)])
    func controlBoundaries(code: UInt32, replaced: Bool) {
        let input = Self.scalar(code)
        #expect(Self.rendered(input) == (replaced ? "\u{FFFD}" : input))
    }

    @Test(arguments: [0xFFFE, 0xFFFF] as [UInt32])
    func nonCharactersFFFEAndFFFFAreReplaced(code: UInt32) {
        #expect(Self.rendered("x" + Self.scalar(code) + "y") == "x\u{FFFD}y")
    }

    /// Neighbours of the `EF BF BE/BF` look-ahead, other noncharacters, and
    /// the C1 controls Builder transliterates to Windows-1252 (not copied).
    @Test(
        arguments: [
            0xFFFD, 0xFFFC, 0xFFBE, 0xEFBE, 0xFDD0, 0x1FFFE, 0x1FFFF, 0x10FFFF, 0x80, 0x85, 0x9F,
        ] as [UInt32])
    func otherScalarsPassThrough(code: UInt32) {
        let input = "a" + Self.scalar(code) + "b"
        #expect(Self.rendered(input) == input)
    }

    @Test func allThreeOverloadsSubstitute() {
        struct Described: CustomStringConvertible {
            var description: String { "d\u{0B}e" }
        }

        var buffer = XMLBuffer()
        buffer.text("a\u{0B}b")
        buffer.text(String?.some("c\u{00}d"))
        buffer.text(String?.none)
        buffer.text(Described())
        buffer.text("s\u{1F}t"[...])
        #expect(buffer.content == "a\u{FFFD}bc\u{FFFD}dd\u{FFFD}es\u{FFFD}t")
    }

    @Test func mixedWithEscapablesAndMultiByteNeighbours() {
        #expect(
            Self.rendered("é\u{0B}<a&\u{00}\"'\u{1F}😀\u{FFFE}日")
                == "é\u{FFFD}&lt;a&amp;\u{FFFD}&quot;&#39;\u{FFFD}😀\u{FFFD}日")
        #expect(Self.rendered("\u{01}\u{02}") == "\u{FFFD}\u{FFFD}")
        #expect(Self.rendered("\u{01}abc") == "\u{FFFD}abc")
        #expect(Self.rendered("abc\u{01}") == "abc\u{FFFD}")
        #expect(Self.rendered("\u{FFFF}") == "\u{FFFD}")
        #expect(Self.rendered("\u{FFFE}\u{FFFF}\u{FFFD}") == "\u{FFFD}\u{FFFD}\u{FFFD}")
    }

    @Test func longInputIsSubstitutedThroughout() {
        let chunk = "ab\u{0B}é&\u{FFFF}"
        let count = HTMLBuffer.defaultCapacity
        let input = String(repeating: chunk, count: count)
        let expected = String(repeating: "ab\u{FFFD}é&amp;\u{FFFD}", count: count)
        #expect(Self.rendered(input) == expected)
    }

    #if canImport(Darwin)
        /// The bridged-`NSString` fallback path takes the same mode.
        @Test func bridgedStringSubstitutes() {
            let bridged = NSString(string: "日本\u{0B}語\u{FFFE}&") as String
            #expect(Self.rendered(bridged) == Self.rendered("日本\u{0B}語\u{FFFE}&"))
            #expect(Self.rendered(bridged) == "日本\u{FFFD}語\u{FFFD}&amp;")
        }
    #endif

    /// Builder 3.3.0 on Ruby 3.4.4 returns
    /// `<title>ctl\u{FFFD}x\u{FFFD}y\u{FFFD}z</title>` for this input; the
    /// replay command and its output are in ADR 0022.
    @Test func matchesBuilderForTheIssuePin() {
        #expect(Self.rendered("ctl\u{0B}x\u{00}y\u{1F}z") == "ctl\u{FFFD}x\u{FFFD}y\u{FFFD}z")
    }

    /// HTMLBuffer is unchanged: it still emits every one of these bytes,
    /// and only the five entities differ from the input.
    @Test func htmlBufferIsUnchanged() {
        let controls = Self.allForbidden.map(Self.scalar).joined()
        let input = controls + "&<>\"'"
        let expected = controls + "&amp;&lt;&gt;&quot;&#39;"
        #expect(HTMLBuffer.escape(input) == expected)
        var buffer = HTMLBuffer()
        buffer.text(input)
        #expect(buffer.content == expected)
    }

    @Test func rawStaysVerbatim() {
        var buffer = XMLBuffer()
        buffer.raw("a\u{0B}b")
        #expect(buffer.content == "a\u{0B}b")
    }

    @Test func substitutedDocumentsAreWellFormed() {
        let bad = Self.allForbidden.map(Self.scalar).joined() + "&<>\"'"
        var element = XMLBuffer()
        element.raw("<a>")
        element.text(bad)
        element.raw("</a>")
        #expect(isWellFormedXML(element.content))

        var attribute = XMLBuffer()
        attribute.raw("<a b=\"")
        attribute.text(bad)
        attribute.raw("\"/>")
        #expect(isWellFormedXML(attribute.content))
    }

    /// Negative control: the parser check has teeth. Element text only: Linux's
    /// parser accepts these inside attribute values.
    @Test func rawForbiddenElementTextDoesNotParse() {
        for code in Self.allForbidden {
            #expect(!isWellFormedXML("<a>" + Self.scalar(code) + "</a>"), "U+\(String(code, radix: 16))")
        }
    }
}

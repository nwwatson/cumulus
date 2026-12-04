import Testing

@testable import CumulusView

/// Character reference decoding (WHATWG HTML 13.2.5.72–80). Every comparison
/// is on UTF-8 bytes, never `String ==` (canonically equivalent strings
/// compare equal).
@Suite("HTMLSanitizer character references")
struct HTMLCharacterReferenceTests {
    static func text(_ input: String) -> [UInt8] {
        HTMLCharacterReferences.decode(ArraySlice(input.utf8), in: .text)
    }

    static func attribute(_ input: String) -> [UInt8] {
        HTMLCharacterReferences.decode(ArraySlice(input.utf8), in: .attribute)
    }

    @Test(
        "numeric references, decimal and hex, with and without a semicolon",
        arguments: [
            ("&#58;", ":"), ("&#58", ":"), ("&#x3a;", ":"), ("&#x3A", ":"), ("&#X3a;", ":"),
            ("&#0000058;", ":"), ("&#x00003a", ":"), ("&#106;", "j"), ("&#x1F600;", "\u{1F600}"),
            ("&#58x", ":x"), ("&#x3ag", ":g"),
        ])
    func numeric(input: String, expected: String) {
        #expect(Self.text(input) == Array(expected.utf8))
        #expect(Self.attribute(input) == Array(expected.utf8))
    }

    @Test(
        "zero, surrogates and values past U+10FFFF become U+FFFD",
        arguments: ["&#0;", "&#x0;", "&#xD800;", "&#xDFFF;", "&#x110000;", "&#99999999999999999999;"])
    func replacementCharacter(input: String) {
        #expect(Self.text(input) == Array("\u{FFFD}".utf8))
    }

    @Test(
        "0x80-0x9F use the spec's Windows-1252 table",
        arguments: [
            ("&#x80;", "\u{20AC}"), ("&#150;", "\u{2013}"), ("&#x9F;", "\u{0178}"),
            ("&#x81;", "\u{81}"), ("&#x9D;", "\u{9D}"),
        ])
    func windows1252(input: String, expected: String) {
        #expect(Self.text(input) == Array(expected.utf8))
    }

    @Test("&# and &#x with no digits are text", arguments: ["&#", "&#;", "&#x", "&#x;", "&#xg;", "&#a"])
    func numericWithoutDigits(input: String) {
        #expect(Self.text(input) == Array(input.utf8))
    }

    @Test(
        "named references, longest match",
        arguments: [
            ("&amp;", "&"), ("&colon;", ":"), ("&Tab;", "\t"), ("&NewLine;", "\n"), ("&lt;", "<"),
            ("&notin;", "\u{2209}"), ("&notit;", "\u{AC}it;"), ("&nbsp;", "\u{A0}"),
            ("&amp", "&"), ("&ampx", "&x"), ("&CounterClockwiseContourIntegral;", "\u{2233}"),
            ("&NotEqualTilde;", "\u{2242}\u{338}"),
        ])
    func named(input: String, expected: String) {
        #expect(Self.text(input) == Array(expected.utf8))
    }

    @Test("an unknown name leaves the & as text", arguments: ["&bogus;", "&colon", "&;", "& ", "&", "&&"])
    func unknownNames(input: String) {
        #expect(Self.text(input) == Array(input.utf8))
    }

    @Test("in an attribute, a legacy match followed by = or an alphanumeric is not decoded")
    func attributeRule() {
        #expect(Self.attribute("?a=1&copy=2") == Array("?a=1&copy=2".utf8))
        #expect(Self.attribute("&notit") == Array("&notit".utf8))
        #expect(Self.attribute("&amp=") == Array("&amp=".utf8))
        // With a semicolon, or followed by anything else, it is decoded.
        #expect(Self.attribute("&copy;=2") == Array("\u{A9}=2".utf8))
        #expect(Self.attribute("&copy-2") == Array("\u{A9}-2".utf8))
        // In text the same input is decoded.
        #expect(Self.text("?a=1&copy=2") == Array("?a=1\u{A9}=2".utf8))
    }

    @Test("decoding works on bytes, so a combining mark does not hide an &")
    func combiningMark() {
        #expect(Self.text("&\u{338}amp;") == Array("&\u{338}amp;".utf8))
        #expect(Self.text("&amp;\u{301}") == Array("&\u{301}".utf8))
    }
}

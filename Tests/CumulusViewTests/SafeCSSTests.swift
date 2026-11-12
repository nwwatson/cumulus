import Testing

@testable import CumulusView

/// `SafeCSS` is trust by type for the content of `<style>` (ADR 0021, #165).
@Suite("SafeCSS")
struct SafeCSSTests {
    @Test func descriptionIsTheTrustedStringUnchanged() {
        let css = SafeCSS(trusted: "\"Playfair Display\", Georgia, serif </style>")
        #expect(css.description == "\"Playfair Display\", Georgia, serif </style>")
    }

    @Test func equalStringsAreEqualAndHashEqual() {
        let first = SafeCSS(trusted: "red")
        let second = SafeCSS(trusted: "red")
        #expect(first == second)
        #expect(first.hashValue == second.hashValue)
        #expect(first != SafeCSS(trusted: "blue"))
    }

    /// The `style="…"` path ADR 0021 relies on: through `text(_:)` a
    /// `SafeCSS` is an ordinary describable value and is HTML-escaped, which
    /// is correct in an attribute value because the browser decodes it.
    @Test func textEscapesASafeCSSLikeAnyDescribableValue() {
        var buffer = HTMLBuffer()
        buffer.text(SafeCSS(trusted: "\"Playfair Display\", Georgia, serif"))
        #expect(buffer.content == "&quot;Playfair Display&quot;, Georgia, serif")
    }
}

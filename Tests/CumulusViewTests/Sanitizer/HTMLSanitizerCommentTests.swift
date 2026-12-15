import Testing

@testable import CumulusView

/// ADR 0065: `HTMLSanitizer.comment`, Prose's `sanitize_markdown`. Each case
/// is also checked against the comment grammar of `CanonicalGrammarChecker`,
/// as a fixed point, and with nothing left to remove in the output.
@Suite("HTMLSanitizer comment preset")
struct HTMLSanitizerCommentTests {
    typealias Removal = HTMLSanitizer.Removal
    static let comment = HTMLSanitizer.comment

    /// `<a rel="nofollow noopener" target="_blank"`: how every kept `a`
    /// starts.
    static let link = "<a rel=\"nofollow noopener\" target=\"_blank\""

    /// The 15 names of ADR 0065 decision 2, typed again here.
    static let kept = [
        "p", "strong", "em", "a", "code", "pre", "ul", "ol", "li", "blockquote", "br", "h1", "h2", "h3",
        "del",
    ]

    /// Expects `input` to sanitize to `expected` with exactly `removals`, and
    /// the output to be inert under the comment grammar, a fixed point, and
    /// free of removals.
    static func expectComment(
        _ input: String, _ expected: String, removals: [Removal.Kind] = [],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        expectSanitized(input, expected, with: comment, sourceLocation: sourceLocation)
        let output = comment.sanitize(input).value
        #expect(
            comment.removals(in: input).map(\.kind) == removals, "removals in \(input)",
            sourceLocation: sourceLocation)
        #expect(
            CanonicalGrammarChecker.violations(in: output, grammar: .comment) == [], "grammar: \(output)",
            sourceLocation: sourceLocation)
        #expect(
            Array(comment.sanitize(output).value.utf8) == Array(output.utf8), "not a fixed point: \(output)",
            sourceLocation: sourceLocation)
        #expect(
            comment.removals(in: output) == [], "removals in output \(output)", sourceLocation: sourceLocation
        )
    }

    /// How many times `needle` occurs in `haystack`, by UTF-8 bytes.
    static func occurrences(of needle: String, in haystack: String) -> Int {
        let bytes = Array(haystack.utf8)
        let target = Array(needle.utf8)
        return bytes.indices.filter { bytes[$0...].starts(with: target) }.count
    }

    // MARK: - The allowlist

    @Test("the comment preset keeps exactly Prose's list; everything else goes by ADR 0031's rules")
    func commentPresetAllowlist() {
        #expect(SanitizerAllowlist.commentKeptElementNames.count == 15)
        #expect(SanitizerAllowlist.commentKeptElementNames == Self.kept)

        // Each kept element round-trips, with `title`.
        for name in Self.kept {
            switch name {
            case "br":
                Self.expectComment("a<br>b", "a<br>b")
                Self.expectComment("a<br title=\"t\">b", "a<br title=\"t\">b")
            case "a":
                Self.expectComment("<a>t</a>", Self.link + ">t</a>")
                Self.expectComment("<a title=\"t\">t</a>", Self.link + " title=\"t\">t</a>")
            default:
                Self.expectComment("<\(name)>t</\(name)>", "<\(name)>t</\(name)>")
                Self.expectComment("<\(name) title=\"t\">t</\(name)>", "<\(name) title=\"t\">t</\(name)>")
            }
        }
        Self.expectComment("<a href=\"/x\">t</a>", Self.link + " href=\"/x\">t</a>")

        // Stripped: the tag goes, the text stays.
        for name in ["div", "span", "h4", "turbo-frame", "b", "i", "figure"] {
            Self.expectComment("a<\(name) class=\"x\">b</\(name)>c", "abc", removals: [.element(name)])
        }
        Self.expectComment(
            "<table><tr><td>x</td></tr></table>", "x",
            removals: [.element("table"), .element("tr"), .element("td")])

        // Dropped with their content.
        for name in ["script", "style", "svg", "math", "template", "noscript", "textarea"] {
            Self.expectComment("a<\(name)>b<p>c</p></\(name)>d", "ad", removals: [.element(name)])
        }
        // No embeds: even the YouTube source goes, content and all.
        Self.expectComment(
            "a<iframe src=\"https://www.youtube.com/embed/abc\"></iframe>d", "ad",
            removals: [.element("iframe")])
        Self.expectComment(
            "a<iframe src=\"https://www.youtube.com/embed/abc\">b<p>c</p></iframe>d", "ad",
            removals: [.element("iframe")])
        Self.expectComment("a<plaintext>b</plaintext><p>c</p>", "a", removals: [.element("plaintext")])

        // Void: nothing is left, and a stray end tag is ignored.
        Self.expectComment("a<img src=\"/a.png\" alt=\"x\">b</img>c", "abc", removals: [.element("img")])
        Self.expectComment("a<hr>b</hr>c", "abc", removals: [.element("hr")])
        Self.expectComment("a<embed src=\"x.swf\">b", "ab", removals: [.element("embed")])
        Self.expectComment("<img src=x onerror=alert(1)>", "", removals: [.element("img")])

        // Attributes outside the list are dropped and reported.
        Self.expectComment(
            "<code class=\"language-swift\">x</code>", "<code>x</code>",
            removals: [.attribute(element: "code", name: "class")])
        Self.expectComment(
            "<h2 id=\"getting-started\">x</h2>", "<h2>x</h2>",
            removals: [.attribute(element: "h2", name: "id")])
        Self.expectComment(
            "<p lang=\"en\" style=\"color: red\" data-turbo-method=\"delete\" onclick=\"x\">x</p>",
            "<p>x</p>",
            removals: [
                .attribute(element: "p", name: "lang"), .attribute(element: "p", name: "style"),
                .attribute(element: "p", name: "data-turbo-method"),
                .attribute(element: "p", name: "onclick"),
            ])
        Self.expectComment(
            "<a name=\"x\" src=\"/x\">x</a>", Self.link + ">x</a>",
            removals: [.attribute(element: "a", name: "name"), .attribute(element: "a", name: "src")])
        Self.expectComment(
            "<blockquote cite=\"https://example.com/\">x</blockquote>", "<blockquote>x</blockquote>",
            removals: [.attribute(element: "blockquote", name: "cite")])
        Self.expectComment(
            "<del datetime=\"2026-12-15\" cite=\"/x\">x</del>", "<del>x</del>",
            removals: [
                .attribute(element: "del", name: "datetime"), .attribute(element: "del", name: "cite"),
            ])
        Self.expectComment(
            "<p href=\"/x\">x</p>", "<p>x</p>", removals: [.attribute(element: "p", name: "href")])
    }

    // MARK: - rel and target

    @Test(
        "every surviving a carries rel=\"nofollow noopener\" and target=\"_blank\", whatever the input said")
    func commentLinksGetRelAndTarget() {
        // Written whether or not href survived.
        Self.expectComment("<a>x</a>", Self.link + ">x</a>")
        Self.expectComment("<a href=\"/x\">x</a>", Self.link + " href=\"/x\">x</a>")
        Self.expectComment(
            "<a href=\"javascript:alert(1)\">x</a>", Self.link + ">x</a>",
            removals: [.attribute(element: "a", name: "href")])

        // The preset's own values, in any case or spelling: not removals.
        Self.expectComment(
            "<a REL=\"NoFollow NoOpener\" href=\"/x\">x</a>", Self.link + " href=\"/x\">x</a>")
        Self.expectComment("<a target=_BLANK>x</a>", Self.link + ">x</a>")
        Self.expectComment("<a rel=\"nofollow&#32;noopener\">x</a>", Self.link + ">x</a>")
        Self.expectComment(
            "<a rel=\"nofollow noopener\" target=\"_blank\" href=\"/x\">x</a>",
            Self.link + " href=\"/x\">x</a>")

        // Any other value is replaced and reported, in source order.
        for value in [
            "rel=\"author\"", "rel=\"noopener nofollow\"", "rel=\"nofollow  noopener\"", "rel", "rel=\"\"",
        ] {
            Self.expectComment(
                "<a \(value)>x</a>", Self.link + ">x</a>", removals: [.attribute(element: "a", name: "rel")])
        }
        for value in ["target=\"_self\"", "target=\"_top\""] {
            Self.expectComment(
                "<a \(value)>x</a>", Self.link + ">x</a>",
                removals: [.attribute(element: "a", name: "target")])
        }
        Self.expectComment(
            "<a target=\"_top\" rel=\"opener\">x</a>", Self.link + ">x</a>",
            removals: [.attribute(element: "a", name: "target"), .attribute(element: "a", name: "rel")])

        // A repeat is reported once, by the first-occurrence rule.
        Self.expectComment(
            "<a rel=\"nofollow noopener\" rel=\"opener\">x</a>", Self.link + ">x</a>",
            removals: [.attribute(element: "a", name: "rel")])

        // The fixed pair comes first, then the kept attributes in source order.
        Self.expectComment("<a title=\"t\" href=\"/x\">x</a>", Self.link + " title=\"t\" href=\"/x\">x</a>")

        // Not on any other element.
        Self.expectComment(
            "<p rel=\"x\" target=\"y\">x</p>", "<p>x</p>",
            removals: [.attribute(element: "p", name: "rel"), .attribute(element: "p", name: "target")])

        // Exactly one pair per `a`.
        for input in [
            "<a>x</a>", "<a REL=\"NoFollow NoOpener\" target=_BLANK>x</a>",
            "<a rel=\"nofollow noopener\" rel=\"opener\" target=\"_top\" target=\"_blank\">x</a>",
        ] {
            let output = Self.comment.sanitize(input).value
            #expect(Self.occurrences(of: " rel=\"", in: output) == 1, "\(output)")
            #expect(Self.occurrences(of: " target=\"", in: output) == 1, "\(output)")
        }
    }

    // MARK: - Pins

    @Test("the rich-text sanitizer still drops rel and target and writes neither")
    func richTextUnchanged() {
        let input = "<a href=\"/x\" rel=\"nofollow noopener\" target=\"_blank\">x</a>"
        expectSanitized(input, "<a href=\"/x\">x</a>")
        #expect(
            HTMLSanitizer().removals(in: input).map(\.kind) == [
                .attribute(element: "a", name: "rel"), .attribute(element: "a", name: "target"),
            ])
    }

    @Test("the fixed pair counts against the byte limit")
    func byteLimit() {
        let small = HTMLSanitizer(policy: .comment, embeds: [], maximumDepth: 256, maximumBytes: 64)
        let output = small.sanitize("<a><a><a>").value
        #expect(Array(output.utf8) == Array((Self.link + "></a>").utf8), "\(output)")
        #expect(Array(small.sanitize(output).value.utf8) == Array(output.utf8))
        #expect(small.removals(in: output) == [])
        #expect(small.removals(in: "<a><a><a>").map(\.kind) == [.truncated])
    }
}

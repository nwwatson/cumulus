import Testing

@testable import CumulusTemplates

/// The context scanner (#5): where in the surrounding markup a text run leaves
/// the emitter, so codegen knows whether an interpolation sits in element
/// text, in an attribute value, or somewhere it must be refused.
@Suite("Markup context")
struct MarkupContextTests {
    @Test(
        "a text run leaves the scanner in the state its last character implies",
        arguments: [
            ("<p>hello", MarkupContext.State.text),
            ("<a href=", .attributeValueStart),
            ("<a href= ", .attributeValueStart),
            ("<a href=\"", .quotedValue(quote: "\"")),
            ("<a title='", .quotedValue(quote: "'")),
            ("<a href=\"x\"", .tag),
            ("<a href=foo", .unquotedValue),
            ("<a href=foo ", .tag),
            ("<a>", .text),
            ("<br/>", .text),
            ("<", .elementName),
            ("</", .elementName),
            ("<h", .elementName),
            ("</a", .elementName),
            ("a < ", .text),
            ("<!DOCTYPE html>", .text),
            ("<!-- <a href=", .comment),
            ("<!-- x --> ", .text),
            // Amendment 4: a region start tag forks — one path in the region,
            // one in data (inline SVG) — and the two report different states.
            ("<script>if (a<b) x=", .ambiguous),
            ("<script>x</SCRIPT>", .text),
            ("<script>x</script><a href=", .attributeValueStart),
            ("<style>.a{color:red}</style>", .text),
            ("<p data-x='<a href='", .tag),
            ("<textarea>a < b", .ambiguous),
            // CRLF is one grapheme cluster and neither "\r" nor "\n", so a
            // Character-based whitespace test would miss it entirely.
            ("<a href=foo\r\n", .tag),
            ("<a href=\r\n", .attributeValueStart),
            ("<a href=\"x\"\r\nclass=", .attributeValueStart),
        ]
    )
    func scans(text: String, expected: MarkupContext.State) {
        var context = MarkupContext()
        context.scan(text)

        #expect(context.state == expected)
    }

    /// Every expectation here is taken from the WHATWG tokenizer state the
    /// text ends in (HTML §13.2.5), not from what the scanner happens to do.
    @Test(
        "the scanner follows the HTML tokenizer's states",
        arguments: [
            // Attribute states: `=` with no name starts an attribute *named* `=`.
            ("<a =", MarkupContext.State.tag),
            ("<a x =", .attributeValueStart),
            ("<a/=", .tag),
            ("<a x/=", .tag),
            ("<a x=\"y\"=", .tag),
            ("<a x=\"y\"z=", .attributeValueStart),
            // The tag name takes every scalar but whitespace, `/` and `>`.
            ("<a=", .elementName),
            ("<a\"x=", .elementName),
            // Markup declarations, comments and bogus comments.
            ("<!", .comment),
            ("<!-", .comment),
            ("<![CDATA", .comment),
            ("<!x", .comment),
            ("<!>", .text),
            ("<!->", .text),
            ("<!DOCTYPE html PUBLIC \"a>", .text),
            ("<!-->", .text),
            ("<!--->", .text),
            ("<!-- x --!>", .text),
            ("<!-- x --!", .comment),
            ("<!-- x --", .comment),
            ("<!-- x ---", .comment),
            ("<!-- <!-->", .text),
            ("<?x", .comment),
            ("<?x>", .text),
            ("</ x", .comment),
            ("</<script>", .text),
            ("</1<!-- >", .text),
            ("</>", .text),
            ("<<a", .elementName),
            ("<1", .text),
            // Script data, its appropriate end tag, and the `<!--` poison.
            ("<script>", .ambiguous),
            ("<script>x</script>", .text),
            ("<script>x</scripts>", .ambiguous),
            ("<script><!--", .ambiguous),
            ("<script><!-- x --></script>", .ambiguous),
            ("<script><!-x</script>", .text),
            // Both paths are in an element name here — the RCDATA path mid
            // end tag, the data path in an end tag's name — so they report
            // one state while remaining two paths (the verdicts table pins
            // what codegen does with them).
            ("<title>x</tit", .elementName),
            // CDATA in foreign content, forked with the bogus comment it is
            // in HTML content.
            ("<svg><![CDATA[ x ]]>", .text),
            ("<svg><![CDATA[ x ]]]>", .text),
            ("<svg><![CDATA[ x ]]", .comment),
        ]
    )
    func followsTheTokenizer(text: String, expected: MarkupContext.State) {
        var context = MarkupContext()
        context.scan(text)

        #expect(context.state == expected)
    }

    @Test(
        "a run boundary is not a token boundary — scanning is incremental",
        arguments: [
            ("<a hr", "ef=", MarkupContext.State.attributeValueStart),
            // The raw-text closer is matched across runs too, deliberately.
            ("<script></scr", "ipt>", .text),
            ("<!-", "- x -->", .text),
        ]
    )
    func scanIsIncremental(first: String, second: String, expected: MarkupContext.State) {
        var split = MarkupContext()
        split.scan(first)
        split.scan(second)

        var whole = MarkupContext()
        whole.scan(first + second)

        #expect(split.state == whole.state)
        #expect(split.state == expected)
    }

    @Test("a fresh context starts in element text")
    func startsInText() {
        #expect(MarkupContext().state == .text)
    }

    // MARK: The join (#5, amendment 1)

    /// Also the pin that leaving a tag clears the tag fields: two contexts
    /// back in element text after different elements have to be *one* path,
    /// or every directive arm would look like a disagreement.
    @Test("contexts that end in the same place union to a single path")
    func unionOfEqualContextsHasOneState() {
        var first = MarkupContext()
        first.scan("<p>x</p>")
        var second = MarkupContext()
        second.scan("<div>y</div>")

        let joined = first.union(second)

        #expect(joined.state == .text)
        #expect(joined == MarkupContext())
    }

    @Test("contexts that end in different places union to an ambiguous one")
    func unionOfDisagreeingContextsIsAmbiguous() {
        #expect(Self.disagreeing.state == .ambiguous)
    }

    @Test("ambiguity clears when the paths reconverge")
    func ambiguityResolvesOnReconvergence() {
        var joined = Self.disagreeing
        joined.scan("y\">")

        #expect(joined.state == .text)
    }

    @Test("subset is by path, not by reported state")
    func subsetIsByPath() {
        var text = MarkupContext()
        text.scan("<p>x</p>")
        var inTag = MarkupContext()
        inTag.scan("<a href=")

        #expect(text.isSubset(of: MarkupContext()))
        #expect(!inTag.isSubset(of: MarkupContext()))
        #expect(text.isSubset(of: Self.disagreeing.union(text)))
    }

    /// `<a href="` against `<a href=` — a quote opened on one path only.
    static var disagreeing: MarkupContext {
        var quoted = MarkupContext()
        quoted.scan("<a href=\"")
        var unquoted = MarkupContext()
        unquoted.scan("<a href=")
        return quoted.union(unquoted)
    }

    // MARK: The unknown path (#5, amendment 2)

    /// What a loop whose body is not state-neutral leaves behind: a path that
    /// ignores every scalar, so nothing that follows can clear it.
    @Test("the unknown context ignores every scalar and stays ambiguous")
    func unknownIgnoresEveryScalarAndStaysAmbiguous() {
        var unknown = MarkupContext.unknown

        #expect(unknown.state == .ambiguous)
        unknown.scan("</p><a href=\"")
        #expect(unknown.state == .ambiguous)
        #expect(!unknown.isSubset(of: MarkupContext()))
        #expect(unknown.isSubset(of: .unknown))
    }

    /// An `@if` with a non-neutral loop in one arm joins the unknown path, and
    /// the rest of the file is ambiguous however well-formed it looks.
    @Test("a union that holds the unknown path stays ambiguous")
    func unionWithUnknownIsAmbiguous() {
        var joined = MarkupContext().union(.unknown)

        #expect(joined.state == .ambiguous)
        joined.scan("<p>x</p>")
        #expect(joined.state == .ambiguous)
    }

    // MARK: Verdicts (#5, amendment 4)

    @Test(
        "the verdict is the emission every path agrees on, or the refusal that wins",
        arguments: [
            // ADR 0038: `<title>`/`<textarea>` content and a quoted
            // attribute value are escaped; element text and `<noscript>`
            // content stay plain.
            ("<title>", MarkupContext.Verdict.escaped),
            ("<textarea>", .escaped),
            ("<textarea><a x=\"", .escaped),
            ("<svg><title>", .escaped),
            ("<noscript><title>", .escaped),
            ("<noscript><textarea>", .escaped),
            ("<a title=\"", .escaped),
            ("<a title='", .escaped),
            ("<noscript>", .plain),
            ("<noscript><p>", .plain),
            ("<p>", .plain),
            ("<title>x</title>", .plain),
            ("<textarea>x</textarea><p>", .plain),
            // ADR 0021: `<style>` content is CSS, on the RAWTEXT path beside
            // element text — HTML and inline SVG alike, which the scanner
            // cannot tell apart — and beside `<noscript>` content.
            ("<style>.a ", .css),
            ("<svg><style>.a ", .css),
            ("<noscript><style>.a ", .css),
            ("<noscript><img src=\"", .escaped),
            ("<!-->", .plain),
            ("<a href=", .quoted),
            ("<script>x</script ><a href=", .quoted),
            ("<script>x</script/><a href=", .quoted),
            ("<svg><![CDATA[ x ]]><b href=", .quoted),
            ("<svg><![CDATA[ x ]]]><b href=", .quoted),
            ("<svg><title>x</title></svg><a href=", .quoted),
            ("<script>", .refuse(.script)),
            ("<script>var m = '", .refuse(.script)),
            ("<svg><script><b href=", .refuse(.script)),
            ("<script>x</scripts><a href=", .refuse(.script)),
            ("<script><!-- x --></script><a href=", .refuse(.script)),
            ("<script><!--<script></script><a x=\"</script><b href=", .refuse(.script)),
            ("<!-- ", .refuse(.comment)),
            ("<!-- x --", .refuse(.comment)),
            ("<!-- <a href=", .refuse(.comment)),
            ("<!", .refuse(.comment)),
            ("<!-", .refuse(.comment)),
            ("<![CDATA", .refuse(.comment)),
            ("<!DOCTYPE ", .refuse(.comment)),
            ("<?x ", .refuse(.comment)),
            ("<svg><![CDATA[ ", .refuse(.comment)),
            // A comment refusal beats the CDATA path's `quoted`.
            ("<svg><![CDATA[ > <!-- ]]> <b href=", .refuse(.comment)),
            ("<title>x<", .refuse(.elementName)),
            ("<title>x</tit", .refuse(.elementName)),
            ("<title>x</title", .refuse(.elementName)),
            ("<style>x</sty", .refuse(.elementName)),
            ("<a ", .refuse(.tag)),
            ("<", .refuse(.elementName)),
            // A script refusal beats the data path's disagreement.
            ("<script>if (a<b) x=", .refuse(.script)),
            ("<style>a<b x=", .ambiguous(.textElement)),
            ("<textarea><a x=\" </textarea><b href=", .ambiguous(.textElement)),
            ("<noscript><img src=", .ambiguous(.textElement)),
            // ADR 0021: a css path beside anything but element text or
            // `<noscript>` content is the text-element disagreement.
            ("<title><style>", .ambiguous(.textElement)),
            ("<style>a<b x=\"", .ambiguous(.textElement)),
            // ADR 0021: the other RAWTEXT/PLAINTEXT elements are refused
            // whatever the other reading says.
            ("<plaintext><a href=", .refuse(.rawText(closer: "</plaintext"))),
            ("<xmp>", .refuse(.rawText(closer: "</xmp"))),
            ("<iframe>", .refuse(.rawText(closer: "</iframe"))),
            ("<noembed>", .refuse(.rawText(closer: "</noembed"))),
            ("<noframes>", .refuse(.rawText(closer: "</noframes"))),
            ("<plaintext>", .refuse(.rawText(closer: "</plaintext"))),
            ("<iframe src=", .quoted),
            ("<xmp>x</xmp><a href=", .quoted),
        ]
    )
    func verdicts(text: String, expected: MarkupContext.Verdict) {
        var context = MarkupContext()
        context.scan(text)

        #expect(context.verdict == expected)
    }

    /// XML and RSS run the same scanner over an `XMLBuffer`, which has no
    /// `css` and no `escaped`, so ADR 0021's and ADR 0038's splits are
    /// HTML-only: there every text element's content, and a quoted value,
    /// keeps the plain verdict.
    @Test(
        "the uniform verdict keeps every text element plain",
        arguments: ["<style>.a ", "<xmp>", "<title>", "<textarea>", "<a title=\""]
    )
    func uniformVerdictKeepsTextElementsPlain(text: String) {
        var context = MarkupContext()
        context.scan(text)

        #expect(context.uniformVerdict == .plain)
    }

    @Test(
        "a region's two paths reconverge at its end tag",
        arguments: [
            "<script>if (a<b) x=\"y\"</script>",
            "<title>a<b x=\"y\"</title>",
            "<textarea>a<b x=\"y\"</textarea>",
            "<style>a<b x=\"y\"</style>",
            "<svg><![CDATA[ a > b ]]>",
        ]
    )
    func regionPathsReconvergeAtTheEndTag(text: String) {
        var context = MarkupContext()
        context.scan(text)

        #expect(context == MarkupContext())
    }

    /// The one path that must not reconverge: script data after `<!--` is not
    /// modelled, so the scanner never learns where that script ends.
    @Test("a script whose content contains <!-- never rejoins")
    func scriptWithCommentNeverRejoins() {
        var context = MarkupContext()
        context.scan("<script><!-- x --></script><p>")

        #expect(context != MarkupContext())
        #expect(context.verdict == .refuse(.script))
    }

    @Test("the unknown path's verdict is the arms ambiguity")
    func unknownVerdictIsArmsAmbiguity() {
        #expect(MarkupContext.unknown.verdict == .ambiguous(.arms))
        #expect(MarkupContext().union(.unknown).verdict == .ambiguous(.arms))
    }

    /// `]]]>` closes a CDATA section; a restart-on-mismatch matcher for `]]>`
    /// drops to one bracket at the third `]` and misses the `>`.
    @Test("the CDATA closer is the spec's three states, not a restart matcher")
    func cdataCloserIsNotTheRestartMatcher() {
        var context = MarkupContext()
        context.scan("<svg><![CDATA[ x ]]]><b href=")

        #expect(context.verdict == .quoted)
    }

    // MARK: Element text (#6)

    /// Where `@children` may sit: a slot emits markup, not an escaped value,
    /// so it needs every path in element text. The text-element rows
    /// (`<title>`, `<textarea>`, `<style>`, `<noscript>`, `<plaintext>`) are
    /// the ones that separate this predicate from the verdict, which accepts
    /// an escaped value in the first four (plain, or css in `<style>`) and
    /// refuses one in `<plaintext>` for a different reason (ADR 0021).
    @Test(
        "element text is every path in the data state",
        arguments: [
            ("", true),
            ("<p>hello", true),
            ("<a>", true),
            ("<br/>", true),
            ("<!-- x -->", true),
            ("<!-->", true),
            ("<!DOCTYPE html>", true),
            ("<script>x</script>", true),
            ("<style>.a{}</style>", true),
            ("<svg><title>x</title></svg>", true),
            ("<svg><![CDATA[ x ]]>", true),
            ("<a href=\"", false),
            ("<a href=", false),
            ("<a href=x", false),
            ("<a ", false),
            ("<", false),
            ("</", false),
            ("<!-- ", false),
            ("<!", false),
            ("<script>", false),
            ("<script><!-- x --></script><p>", false),
            ("<title>", false),
            ("<textarea>", false),
            ("<style>", false),
            ("<noscript>", false),
            ("<plaintext>", false),
            ("<title>x</tit", false),
        ]
    )
    func isElementText(text: String, expected: Bool) {
        var context = MarkupContext()
        context.scan(text)

        #expect(context.isElementText == expected)
    }

    /// The `@if x { <a title=" }` shape with no `@else`: neither existing
    /// surface answers "may markup go here?" — the collapsed state is only a
    /// report, and the verdict is escaped, because one path is in a quoted
    /// value (ADR 0038).
    @Test("element text is false when any path disagrees")
    func isElementTextIsFalseWhenAnyPathDisagrees() {
        var quoted = MarkupContext()
        quoted.scan("<a title=\"")
        let joined = MarkupContext().union(quoted)

        #expect(joined.state == .ambiguous)
        #expect(joined.verdict == .escaped)
        #expect(joined.isElementText == false)
    }

    /// ADR 0038: when arms disagree, the stricter emission wins — an escaped
    /// path beside element text is escaped, in either order; `<noscript>`
    /// content beside element text stays plain; and the escaped verdict never
    /// papers over a quoted or css disagreement.
    @Test(
        "joined arms take the stricter emission, in either order",
        arguments: [
            ("", "<a title=\"", MarkupContext.Verdict.escaped),
            ("", "<title>", .escaped),
            ("", "<noscript>", .plain),
            ("<a href=", "<a title=\"", .ambiguous(.arms)),
            ("<a title=\"", "<style>", .ambiguous(.textElement)),
        ]
    )
    func joinedArmsTakeTheStricterEmission(
        first: String,
        second: String,
        expected: MarkupContext.Verdict
    ) {
        var a = MarkupContext()
        a.scan(first)
        var b = MarkupContext()
        b.scan(second)

        #expect(a.union(b).verdict == expected)
        #expect(b.union(a).verdict == expected)
    }

    @Test("element text is false on the unknown path")
    func isElementTextIsFalseOnTheUnknownPath() {
        #expect(MarkupContext.unknown.isElementText == false)
        #expect(MarkupContext.unknown.union(MarkupContext()).isElementText == false)
    }

    @Test("element text returns when the paths reconverge")
    func isElementTextReturnsOnReconvergence() {
        var joined = Self.disagreeing
        #expect(joined.isElementText == false)

        joined.scan("y\">")
        #expect(joined.isElementText == true)
    }

    @Test("an empty run leaves the state alone")
    func emptyRunIsANoOp() {
        var context = MarkupContext()
        context.scan("<a href=")
        context.scan("")

        #expect(context.state == .attributeValueStart)
    }
}

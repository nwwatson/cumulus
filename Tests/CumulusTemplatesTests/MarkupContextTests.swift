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
            ("<script>if (a<b) x=", .rawText(closer: "</script")),
            ("<script>x</SCRIPT>", .text),
            ("<script>x</script><a href=", .attributeValueStart),
            ("<style>.a{color:red}</style>", .text),
            ("<p data-x='<a href='", .tag),
            ("<textarea>a < b", .text),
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

    @Test("an empty run leaves the state alone")
    func emptyRunIsANoOp() {
        var context = MarkupContext()
        context.scan("<a href=")
        context.scan("")

        #expect(context.state == .attributeValueStart)
    }
}

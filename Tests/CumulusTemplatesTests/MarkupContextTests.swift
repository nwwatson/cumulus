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
            ("</a", .tag),
            ("<!DOCTYPE html>", .text),
            ("<!-- <a href=", .comment),
            ("<!-- x --> ", .text),
            ("<script>if (a<b) x=", .rawText(closer: "</script")),
            ("<SCRIPT>", .rawText(closer: "</script")),
            ("<script>x</script><a href=", .attributeValueStart),
            ("<style>.a{color:red}</style>", .text),
            ("<p data-x='<a href='", .tag),
            ("<textarea>a < b", .text),
        ]
    )
    func scans(text: String, expected: MarkupContext.State) {
        var context = MarkupContext()
        context.scan(text)

        #expect(context.state == expected)
    }

    @Test("a run boundary is not a token boundary — scanning is incremental")
    func scanIsIncremental() {
        var split = MarkupContext()
        split.scan("<a hr")
        split.scan("ef=")

        var whole = MarkupContext()
        whole.scan("<a href=")

        #expect(split.state == whole.state)
        #expect(split.state == .attributeValueStart)
    }

    @Test("a fresh context starts in element text")
    func startsInText() {
        #expect(MarkupContext().state == .text)
    }

    @Test("an empty run leaves the state alone")
    func emptyRunIsANoOp() {
        var context = MarkupContext()
        context.scan("<a href=")
        context.scan("")

        #expect(context.state == .attributeValueStart)
    }
}

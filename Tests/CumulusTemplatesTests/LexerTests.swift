import Foundation
import Testing

@testable import CumulusTemplates

/// One row of the lexer table: source in, expected token kinds out.
///
/// Positions are asserted separately (`Lexer positions`) so a row stays
/// readable as the token *stream* it is meant to pin — including the payload
/// position a raw-Swift token carries, which a row writes `.unpinned`.
struct LexCase: Sendable, CustomTestStringConvertible {
    let name: String
    let source: String
    let expected: [TokenKind]

    var testDescription: String { name }
}

extension RawSwift {
    /// A payload whose *position* this expectation deliberately does not pin,
    /// so a token-stream row stays about the stream. Payload positions are
    /// asserted in `Lexer positions`, and the reader compares tokens through
    /// `unpinningPayloadPosition`.
    static func unpinned(_ source: String) -> RawSwift {
        RawSwift(source: source, position: SourcePosition(line: 0, column: 0, offset: -1))
    }
}

extension TokenKind {
    /// The same kind with a raw-Swift payload position replaced by the
    /// `.unpinned` sentinel, for the suites that pin the stream rather than
    /// positions.
    var unpinningPayloadPosition: TokenKind {
        switch self {
        case .templateHeader(let raw): return .templateHeader(.unpinned(raw.source))
        case .layout(let raw): return .layout(.unpinned(raw.source))
        case .slot(let raw): return .slot(.unpinned(raw.source))
        case .fill(let raw): return .fill(.unpinned(raw.source))
        default: return self
        }
    }
}

@Suite("Lexer")
struct LexerTests {
    static let cases: [LexCase] = [
        LexCase(
            name: "text and escaped braces",
            source: #"css: \{ color: red; \}"#,
            expected: [.text("css: { color: red; }")]
        ),
        LexCase(
            name: "interpolation",
            source: "<h1>{ post.title }</h1>",
            expected: [.text("<h1>"), .interpolation("post.title"), .text("</h1>")]
        ),
        LexCase(
            name: "brace inside a Swift string literal in an interpolation",
            source: #"<p>{ separator ?? "}" }</p>"#,
            expected: [.text("<p>"), .interpolation(#"separator ?? "}""#), .text("</p>")]
        ),
        LexCase(
            name: "brace inside a Swift comment in an interpolation",
            source: "{ /* } */ post.title }",
            expected: [.interpolation("/* } */ post.title")]
        ),
        LexCase(
            name: "template header",
            source: "@template(post: Post, currentUser: User?)\n<h1>hi</h1>",
            expected: [
                .templateHeader(.unpinned("post: Post, currentUser: User?")),
                .text("\n<h1>hi</h1>"),
            ]
        ),
        LexCase(
            name: "layout declaration",
            source: "@layout(Layouts.Public(title: post.title))\n",
            expected: [
                .layout(.unpinned("Layouts.Public(title: post.title)")), .text("\n"),
            ]
        ),
        LexCase(
            name: "children directive",
            source: "<main>@children</main>",
            expected: [.text("<main>"), .children, .text("</main>")]
        ),
        LexCase(
            name: "named slot",
            source: "<head>@slot(head)</head>",
            expected: [.text("<head>"), .slot(.unpinned("head")), .text("</head>")]
        ),
        LexCase(
            name: "fill block",
            source: "@fill(head) {\n<meta>\n}",
            expected: [.fill(.unpinned("head")), .blockOpen, .text("\n<meta>\n"), .blockClose]
        ),
        LexCase(
            name: "whitespace before a fill's brace is tolerated",
            source: "@fill(head)\n{x}",
            expected: [.fill(.unpinned("head")), .blockOpen, .text("x"), .blockClose]
        ),
        LexCase(
            name: "slot and fill without a paren stay text",
            source: "<p>@slot head, email @fill</p>",
            expected: [.text("<p>@slot head, email @fill</p>")]
        ),
        LexCase(
            name: "a brace inside a fill body closes the fill, not the enclosing block",
            source: "@if a {@fill(head) {x}y}",
            expected: [
                .directive(keyword: .if, control: "a"),
                .blockOpen,
                .fill(.unpinned("head")),
                .blockOpen,
                .text("x"),
                .blockClose,
                .text("y"),
                .blockClose,
            ]
        ),
        LexCase(
            name: "an at-sign that is not a directive stays text",
            source: "<p>nick@example.com</p>\n<style>@media print \\{ a \\}</style>",
            expected: [.text("<p>nick@example.com</p>\n<style>@media print { a }</style>")]
        ),
        LexCase(
            name: "a keyword followed by more identifier characters stays text",
            source: "<p>@iffy @children_of</p>",
            expected: [.text("<p>@iffy @children_of</p>")]
        ),
        LexCase(
            name: "if / else if / else chain",
            source: "@if let user = currentUser {<p>hi</p>} @else if guest {x} @else {y}",
            expected: [
                .directive(keyword: .if, control: "let user = currentUser"),
                .blockOpen,
                .text("<p>hi</p>"),
                .blockClose,
                .text(" "),
                .directive(keyword: .else, control: "if guest"),
                .blockOpen,
                .text("x"),
                .blockClose,
                .text(" "),
                .directive(keyword: .else, control: ""),
                .blockOpen,
                .text("y"),
                .blockClose,
            ]
        ),
        LexCase(
            name: "for block",
            source: "@for tag in post.tags where tag.visible {<a>{ tag.name }</a>}",
            expected: [
                .directive(keyword: .for, control: "tag in post.tags where tag.visible"),
                .blockOpen,
                .text("<a>"),
                .interpolation("tag.name"),
                .text("</a>"),
                .blockClose,
            ]
        ),
        LexCase(
            name: "while block",
            source: "@while queue.hasNext {<li>x</li>}",
            expected: [
                .directive(keyword: .while, control: "queue.hasNext"),
                .blockOpen,
                .text("<li>x</li>"),
                .blockClose,
            ]
        ),
        LexCase(
            name: "switch, case and default blocks",
            source: "@switch post.status {@case .draft {<b>d</b>}@default {<b>p</b>}}",
            expected: [
                .directive(keyword: .switch, control: "post.status"),
                .blockOpen,
                .directive(keyword: .case, control: ".draft"),
                .blockOpen,
                .text("<b>d</b>"),
                .blockClose,
                .directive(keyword: .default, control: ""),
                .blockOpen,
                .text("<b>p</b>"),
                .blockClose,
                .blockClose,
            ]
        ),
        LexCase(
            name: "nested blocks",
            source: "@for a in b {@if a.ok {<p>y</p>}}",
            expected: [
                .directive(keyword: .for, control: "a in b"),
                .blockOpen,
                .directive(keyword: .if, control: "a.ok"),
                .blockOpen,
                .text("<p>y</p>"),
                .blockClose,
                .blockClose,
            ]
        ),
        LexCase(
            name: "a brace in the control expression's Swift does not open the block",
            source: #"@if tags.contains(where: { $0.name == "{" }) {<p>y</p>}"#,
            expected: [
                .directive(keyword: .if, control: #"tags.contains(where: { $0.name == "{" })"#),
                .blockOpen,
                .text("<p>y</p>"),
                .blockClose,
            ]
        ),
        LexCase(
            name: "component, self-closing with typed attributes",
            source: "<CommentRow comment={ c } depth={ 0 } />",
            expected: [
                .componentOpen(name: "CommentRow"),
                .componentAttribute(name: "comment", value: .expression("c")),
                .componentAttribute(name: "depth", value: .expression("0")),
                .componentTagEnd(selfClosing: true),
            ]
        ),
        LexCase(
            name:
                "non-ASCII numeric heads are legal Swift labels, so they are legal attribute names",
            source: "<Card ²x=\"y\" Ⅻy={ 1 } ٣z='z' />",
            expected: [
                .componentOpen(name: "Card"),
                .componentAttribute(name: "²x", value: .literal("y")),
                .componentAttribute(name: "Ⅻy", value: .expression("1")),
                .componentAttribute(name: "٣z", value: .literal("z")),
                .componentTagEnd(selfClosing: true),
            ]
        ),
        LexCase(
            name: "component with children and a string-literal attribute",
            source: "<Card title=\"Recent\" subtitle='x'><p>body</p></Card>",
            expected: [
                .componentOpen(name: "Card"),
                .componentAttribute(name: "title", value: .literal("Recent")),
                .componentAttribute(name: "subtitle", value: .literal("x")),
                .componentTagEnd(selfClosing: false),
                .text("<p>body</p>"),
                .componentClose(name: "Card"),
            ]
        ),
        LexCase(
            name: "whitespace around a component attribute's '=' is HTML-legal",
            source: "<Card title = \"Recent\" limit ={ 3 } depth= { 0 } />",
            expected: [
                .componentOpen(name: "Card"),
                .componentAttribute(name: "title", value: .literal("Recent")),
                .componentAttribute(name: "limit", value: .expression("3")),
                .componentAttribute(name: "depth", value: .expression("0")),
                .componentTagEnd(selfClosing: true),
            ]
        ),
        LexCase(
            name: "a newline around a component attribute's '=' is HTML-legal",
            source: "<Card\n  title\n  =\n  \"Recent\"\n  limit\n  =\n  { 3 }\n/>",
            expected: [
                .componentOpen(name: "Card"),
                .componentAttribute(name: "title", value: .literal("Recent")),
                .componentAttribute(name: "limit", value: .expression("3")),
                .componentTagEnd(selfClosing: true),
            ]
        ),
        LexCase(
            name: "a brace in a component attribute's Swift does not end it",
            source: #"<Card title={ tags.map { $0.name }.joined() } />"#,
            expected: [
                .componentOpen(name: "Card"),
                .componentAttribute(
                    name: "title",
                    value: .expression("tags.map { $0.name }.joined()")
                ),
                .componentTagEnd(selfClosing: true),
            ]
        ),
        LexCase(
            name: "a directive block inside component children",
            source: "<Card title=\"x\">@for p in posts {<p>{ p.title }</p>}</Card>",
            expected: [
                .componentOpen(name: "Card"),
                .componentAttribute(name: "title", value: .literal("x")),
                .componentTagEnd(selfClosing: false),
                .directive(keyword: .for, control: "p in posts"),
                .blockOpen,
                .text("<p>"),
                .interpolation("p.title"),
                .text("</p>"),
                .blockClose,
                .componentClose(name: "Card"),
            ]
        ),
        LexCase(
            name: "doctype, comments, script and style pass through untouched",
            source: """
                <!DOCTYPE html>
                <!-- a comment with <angles> and 'quotes' -->
                <script>if (a < b && c > d) alert("hi");</script>
                <style>.a \\{ color: red; \\}</style>
                <a href="/x?a=1&b=2" data-x='<y>'>go</a>
                """,
            expected: [
                .text(
                    """
                    <!DOCTYPE html>
                    <!-- a comment with <angles> and 'quotes' -->
                    <script>if (a < b && c > d) alert("hi");</script>
                    <style>.a { color: red; }</style>
                    <a href="/x?a=1&b=2" data-x='<y>'>go</a>
                    """
                )
            ]
        ),
        LexCase(
            name: "a lowercase tag is not a component",
            source: "<div></div><x-widget />",
            expected: [.text("<div></div><x-widget />")]
        ),
        LexCase(
            name: "trailing closure inside an interpolation",
            source: "{ items.map { $0.name } }",
            expected: [.interpolation("items.map { $0.name }")]
        ),
    ]

    @Test(arguments: cases)
    func lexes(_ testCase: LexCase) throws {
        let tokens = try Lexer(source: testCase.source).tokenize()
        #expect(tokens.map { $0.kind.unpinningPayloadPosition } == testCase.expected)
    }

    @Test func aSingleLineInterpolationIsTrimmed() throws {
        #expect(try Lexer(source: "{ post.title }").tokenize().map(\.kind) == [.interpolation("post.title")])
    }

    /// The leading run's newlines survive so codegen's `buffer.text(` statement
    /// spans the same lines and `#sourceLocation` reports the expression's own
    /// line; its spaces and the whole trailing run do not.
    @Test func anInterpolationKeepsItsLeadingNewlines() throws {
        #expect(
            try Lexer(source: "{\n  post.title }").tokenize().map(\.kind) == [.interpolation("\npost.title")]
        )
        #expect(
            try Lexer(source: "{ \n\n post.title  }").tokenize().map(\.kind) == [
                .interpolation("\n\npost.title")
            ]
        )
    }

    /// One row per trim call site: a CRLF template, the token stream it must
    /// lex to, and its LF twin, whose token and payload positions it must match.
    struct CRLFCase: Sendable, CustomTestStringConvertible {
        let name: String
        let source: String
        let expected: [TokenKind]

        var testDescription: String { name }
        /// The same template with every CRLF written as LF.
        var lineFeedTwin: String { source.replacingOccurrences(of: "\r\n", with: "\n") }
    }

    static let crlfCases: [CRLFCase] = [
        CRLFCase(
            name: "interpolation keeps its leading CRLF as-is",
            source: "{\r\n  post.title\r\n}",
            expected: [.interpolation("\r\npost.title")]
        ),
        CRLFCase(
            name: "a blank interpolation stays blank",
            source: "{\r\n}",
            expected: [.interpolation("")]
        ),
        CRLFCase(
            name: "directive clause",
            source: "@if x\r\n{\r\n}",
            expected: [.directive(keyword: .if, control: "x"), .blockOpen, .text("\r\n"), .blockClose]
        ),
        CRLFCase(
            name: "template header argument list",
            source: "@template(\r\npost: Post\r\n)",
            expected: [.templateHeader(.unpinned("post: Post"))]
        ),
        CRLFCase(
            name: "component attribute expression",
            source: "<Card title={ 3\r\n } />",
            expected: [
                .componentOpen(name: "Card"),
                .componentAttribute(name: "title", value: .expression("3")),
                .componentTagEnd(selfClosing: true),
            ]
        ),
    ]

    /// `"\r\n"` is one `Character`, so trimming by `isNewline` — the rule the
    /// cursor counts lines by — rather than by `"\n"`/`"\r"` is what strips it.
    @Test(arguments: crlfCases)
    func carriageReturnLineFeedIsTrimmedFromPayloads(_ testCase: CRLFCase) throws {
        let tokens = try Lexer(source: testCase.source).tokenize()
        let twin = try Lexer(source: testCase.lineFeedTwin).tokenize()
        #expect(tokens.map { $0.kind.unpinningPayloadPosition } == testCase.expected)
        #expect(tokens.map(\.position) == twin.map(\.position))
        #expect(tokens.map(\.kind.payloadPosition) == twin.map(\.kind.payloadPosition))
    }
}

extension TokenKind {
    /// The position a raw-Swift payload carries, or `nil` for every other kind.
    fileprivate var payloadPosition: SourcePosition? {
        switch self {
        case .templateHeader(let raw), .layout(let raw): return raw.position
        default: return nil
        }
    }
}

@Suite("Lexer positions")
struct LexerPositionTests {
    @Test func tokensCarryLineAndColumn() throws {
        let tokens = try Lexer(source: "<h1>\n  { post.title }\n</h1>").tokenize()
        #expect(
            tokens.map(\.position) == [
                SourcePosition(line: 1, column: 1, offset: 0),
                SourcePosition(line: 2, column: 3, offset: 7),
                SourcePosition(line: 2, column: 17, offset: 21),
            ])
    }

    @Test func aMultiLineExpressionPushesLaterTokensDown() throws {
        let source = """
            { posts.map {
                $0.title
            }.joined() }<p>after</p>
            """
        let tokens = try Lexer(source: source).tokenize()
        #expect(
            tokens.map(\.position) == [
                SourcePosition(line: 1, column: 1, offset: 0),
                SourcePosition(line: 3, column: 13, offset: 39),
            ])
    }

    @Test func directiveTokensCarryTheirOwnPositions() throws {
        let tokens = try Lexer(source: "<div>\n  @if a {\n    <p>x</p>\n  }\n</div>").tokenize()
        #expect(
            tokens.map(\.position.description) == [
                "1:1", "2:3", "2:9", "2:10", "4:3", "4:4",
            ])
    }

    @Test func newlinesAroundAnAttributeEqualsKeepPositionsHonest() throws {
        let source = "<Card\n  title\n  =\n  \"Recent\"\n  limit\n  =\n  { 3 }\n/>"
        let tokens = try Lexer(source: source).tokenize()
        #expect(
            tokens.map(\.position.description) == [
                "1:1", "2:3", "5:3", "8:1",
            ])
    }

    @Test("a raw-Swift payload carries where the payload starts, not the '@'")
    func rawSwiftPayloadsCarryTheirOwnStart() throws {
        let tokens = try Lexer(source: "@template(post: Post)\n@layout(Public())").tokenize()
        #expect(
            tokens.map(\.position.description) == ["1:1", "1:22", "2:1"])
        guard case .templateHeader(let header) = tokens[0].kind,
            case .layout(let layout) = tokens[2].kind
        else {
            Issue.record("expected a header and a layout token")
            return
        }
        #expect(header.position == SourcePosition(line: 1, column: 11, offset: 10))
        #expect(layout.position == SourcePosition(line: 2, column: 9, offset: 30))
    }

    @Test("a multi-line header's payload starts on the line its first prop is on")
    func aMultiLineHeaderPayloadStartsWhereTheFirstPropIs() throws {
        let tokens = try Lexer(source: "@template(\n  post: Post\n)").tokenize()
        guard case .templateHeader(let header) = tokens[0].kind else {
            Issue.record("expected a header token")
            return
        }
        #expect(tokens[0].position == SourcePosition(line: 1, column: 1, offset: 0))
        #expect(header.source == "post: Post")
        #expect(header.position == SourcePosition(line: 2, column: 3, offset: 13))
    }

    @Test("a multi-line layout's payload starts where its Swift does")
    func aMultiLineLayoutPayloadStartsWhereItsSwiftDoes() throws {
        let source = """
            @layout(
                Layouts.Public(
                    title: post.title
                )
            )
            """
        let tokens = try Lexer(source: source).tokenize()
        guard case .layout(let layout) = tokens[0].kind else {
            Issue.record("expected a layout token")
            return
        }
        #expect(layout.position == SourcePosition(line: 2, column: 5, offset: 13))
        #expect(layout.source == "Layouts.Public(\n        title: post.title\n    )")
    }

    @Test("an empty argument list positions its payload at the closing paren")
    func anEmptyArgumentListPositionsItsPayloadAtTheCloser() throws {
        guard
            case .templateHeader(let inline) =
                try Lexer(source: "@template()").tokenize()[0].kind,
            case .templateHeader(let wrapped) =
                try Lexer(source: "@template(\n)").tokenize()[0].kind
        else {
            Issue.record("expected header tokens")
            return
        }
        #expect(inline.source.isEmpty)
        #expect(inline.position == SourcePosition(line: 1, column: 11, offset: 10))
        #expect(wrapped.source.isEmpty)
        #expect(wrapped.position == SourcePosition(line: 2, column: 1, offset: 11))
    }

    @Test func carriageReturnLineFeedIsOneLineBreak() throws {
        let tokens = try Lexer(source: "<h1>\r\n{ a }\r\n<p>{ b }").tokenize()
        #expect(tokens.map(\.position.line) == [1, 2, 2, 3])
    }
}

@Suite("Lexer errors")
struct LexerErrorTests {
    private func error(_ source: String) throws -> LexError {
        try #require(
            #expect(throws: LexError.self) {
                _ = try Lexer(source: source).tokenize()
            }
        )
    }

    @Test func unterminatedInterpolationPointsAtTheOpeningBrace() throws {
        #expect(
            try error("<h1>\n{ post.title")
                == .unterminatedInterpolation(position: SourcePosition(line: 2, column: 1, offset: 5))
        )
    }

    @Test func unterminatedTemplateHeaderNamesTheConstruct() throws {
        let thrown = try error("@template(post: Post\n<h1>x</h1>")
        #expect(
            thrown
                == .unterminatedArgumentList(
                    construct: .template,
                    position: SourcePosition(line: 1, column: 1, offset: 0)
                )
        )
        #expect(thrown.message.contains("@template(…)"))
    }

    @Test func unterminatedLayoutNamesTheConstruct() throws {
        #expect(
            try error("@layout(Layouts.Public(title: t)")
                == .unterminatedArgumentList(
                    construct: .layout,
                    position: SourcePosition(line: 1, column: 1, offset: 0)
                )
        )
    }

    @Test func unterminatedSwiftStringLiteralInAnExpression() throws {
        #expect(
            try error("<p>{ \"oops }</p>")
                == .unterminatedStringLiteral(position: SourcePosition(line: 1, column: 6, offset: 5))
        )
    }

    @Test func strayClosingBraceInText() throws {
        #expect(
            try error("oops }")
                == .unmatchedClosingBrace(position: SourcePosition(line: 1, column: 6, offset: 5))
        )
    }

    @Test func directiveWithoutABlock() throws {
        #expect(
            try error("@if user.isAdmin")
                == .directiveMissingBlock(
                    keyword: .if,
                    position: SourcePosition(line: 1, column: 1, offset: 0)
                )
        )
    }

    @Test func componentAttributeWithoutAValue() throws {
        let thrown = try error("<Card featured />")
        #expect(
            thrown
                == .componentAttributeMissingValue(
                    attribute: "featured",
                    component: "Card",
                    position: SourcePosition(line: 1, column: 7, offset: 6)
                )
        )
        #expect(thrown.message.contains("featured"))
    }

    @Test func componentAttributeNameStartingWithADigit() throws {
        let thrown = try error("<Card 1x=\"y\" />")
        #expect(
            thrown
                == .componentAttributeInvalidName(
                    attribute: "1x",
                    component: "Card",
                    position: SourcePosition(line: 1, column: 7, offset: 6)
                )
        )
        #expect(thrown.message.contains("1x"))
        // The name is the earlier fault in reading order, so it wins over the
        // missing value.
        #expect(
            try error("<Card 1x />")
                == .componentAttributeInvalidName(
                    attribute: "1x",
                    component: "Card",
                    position: SourcePosition(line: 1, column: 7, offset: 6)
                )
        )
    }

    @Test func unterminatedComponentTag() throws {
        #expect(
            try error("<Card title=\"x\"")
                == .unterminatedComponentTag(
                    name: "Card",
                    position: SourcePosition(line: 1, column: 1, offset: 0)
                )
        )
    }

    @Test func unterminatedComponentCloseTag() throws {
        #expect(
            try error("<Card>x</Card")
                == .unterminatedComponentTag(
                    name: "Card",
                    position: SourcePosition(line: 1, column: 8, offset: 7)
                )
        )
    }

    @Test func unterminatedAttributeExpressionPointsAtItsOpeningBrace() throws {
        let thrown = try error("<Card title={ x")
        #expect(
            thrown
                == .unterminatedAttributeExpression(
                    attribute: "title",
                    component: "Card",
                    position: SourcePosition(line: 1, column: 13, offset: 12)
                )
        )
        #expect(thrown.message.contains("title"))
    }

    @Test func unterminatedSlotNamesTheConstruct() throws {
        let thrown = try error("<head>@slot(head</head>")
        #expect(
            thrown
                == .unterminatedArgumentList(
                    construct: .slot,
                    position: SourcePosition(line: 1, column: 7, offset: 6)
                )
        )
        #expect(thrown.message.contains("@slot(…)"))
    }

    @Test func unterminatedFillNamesTheConstruct() throws {
        #expect(
            try error("@fill(head {")
                == .unterminatedArgumentList(
                    construct: .fill,
                    position: SourcePosition(line: 1, column: 1, offset: 0)
                )
        )
    }

    @Test func aFillWithoutABlock() throws {
        let thrown = try error("@layout(A())\n@fill(head)<p>x</p>")
        #expect(
            thrown
                == .fillMissingBlock(
                    name: "head",
                    position: SourcePosition(line: 2, column: 1, offset: 13)
                )
        )
        #expect(thrown.message == "'@fill(head)' is missing its '{' block")
    }

    @Test func anUnclosedFillPointsAtWhereItOpened() throws {
        let thrown = try error("@layout(A())\n@fill(head) {\n<p>x</p>\n")
        #expect(
            thrown
                == .unclosedFill(
                    name: "head",
                    position: SourcePosition(line: 2, column: 1, offset: 13)
                )
        )
        #expect(thrown.message == "Unclosed '@fill(head)' block — expected '}'")
    }

    @Test(
        "an else without its @ is named, whatever its block holds",
        arguments: [
            "@if a { x } else { y }",
            "@if a { x } else{ y }",
            "@if a { x } else\n{ y }",
            "@if a { x } else {\n  <p>Don't</p>\n}",
            "@if a { x } else {\n  <p>never closed</p>",
        ]
    )
    func elseMissingAtSign(source: String) throws {
        let thrown = try error(source)
        #expect(
            thrown
                == .elseMissingAtSign(
                    isElseIf: false,
                    position: SourcePosition(line: 1, column: 13, offset: 12)
                )
        )
        #expect(thrown.message == "'else' is missing its '@' — write '@else'")
    }

    @Test func elseIfMissingAtSign() throws {
        let thrown = try error("@if a {\n  x\n}\nelse if b < c {\n  y\n}")
        #expect(
            thrown
                == .elseMissingAtSign(
                    isElseIf: true,
                    position: SourcePosition(line: 4, column: 1, offset: 14)
                )
        )
        #expect(thrown.message == "'else if' is missing its '@' — write '@else if'")
    }

    @Test func elseMissingAtSignAfterAnElseIfArm() throws {
        #expect(
            try error("@if a { x } @else if b { y } else { z }")
                == .elseMissingAtSign(
                    isElseIf: false,
                    position: SourcePosition(line: 1, column: 30, offset: 29)
                )
        )
    }

    @Test(
        "the word else is text where it cannot be a forgotten arm",
        arguments: [
            "@if a { x } or else { y }",
            "@if a { x } else nothing",
            "@if a { x } elsewhere { y }",
            "@if a { x } else iffy { y }",
            "@if a { x } else if you like,\n{ y }",
            #"@if a { x } { "else" } { y }"#,
            "@for a in b { x } else { y }",
            "or else { y }",
        ]
    )
    func elseAsText(source: String) throws {
        #expect(throws: Never.self) { try Lexer(source: source).tokenize() }
    }

    @Test func unclosedBlockPointsAtWhereItOpened() throws {
        #expect(
            try error("<div>\n@for a in b {\n  <p>x</p>\n")
                == .unclosedBlock(
                    keyword: .for,
                    position: SourcePosition(line: 2, column: 1, offset: 6)
                )
        )
    }
}

/// The acceptance check: whole templates, not single constructs.
///
/// `layout-basic`, `component-children` and `layout-named-slot-filled` are
/// full goldens, pinned end to end by the golden harness. These tests
/// additionally assert the ADR 0004 and ADR 0009 token kinds their inputs
/// produce by hand, so the shapes are checked
/// independently of the golden files — a golden refresh cannot silently move
/// them.
@Suite("Lexer full syntax")
struct LexerFullSyntaxTests {
    private func kinds(ofGolden path: String) throws -> [TokenKind] {
        let url = GoldenCorpus.goldens.appendingPathComponent(path)
        let source = try String(contentsOf: url, encoding: .utf8)
        return try Lexer(source: source).tokenize().map { $0.kind.unpinningPayloadPosition }
    }

    @Test("the template from issue #2")
    func issueExample() throws {
        let source = #"""
            @template(post: Post, currentUser: User?)
            @layout(Layouts.Public(title: post.title))

            <article>
              <h1>{ post.title }</h1>
              @if let user = currentUser { <p>Hi { user.name }</p> }
              @for tag in post.tags { <a href={ tagPath(tag) }>{ tag.name }</a> }
              <CommentRow comment={ comment } depth={ 0 } />
              <p>Braces in prose are written \{ and \}.</p>
            </article>
            """#

        #expect(
            try Lexer(source: source).tokenize().map({ $0.kind.unpinningPayloadPosition }) == [
                .templateHeader(.unpinned("post: Post, currentUser: User?")),
                .text("\n"),
                .layout(.unpinned("Layouts.Public(title: post.title)")),
                .text("\n\n<article>\n  <h1>"),
                .interpolation("post.title"),
                .text("</h1>\n  "),
                .directive(keyword: .if, control: "let user = currentUser"),
                .blockOpen,
                .text(" <p>Hi "),
                .interpolation("user.name"),
                .text("</p> "),
                .blockClose,
                .text("\n  "),
                .directive(keyword: .for, control: "tag in post.tags"),
                .blockOpen,
                .text(" <a href="),
                .interpolation("tagPath(tag)"),
                .text(">"),
                .interpolation("tag.name"),
                .text("</a> "),
                .blockClose,
                .text("\n  "),
                .componentOpen(name: "CommentRow"),
                .componentAttribute(name: "comment", value: .expression("comment")),
                .componentAttribute(name: "depth", value: .expression("0")),
                .componentTagEnd(selfClosing: true),
                .text("\n  <p>Braces in prose are written { and }.</p>\n</article>"),
            ]
        )
    }

    @Test("the layout-basic page, pinned by ADR 0004")
    func layoutBasicPage() throws {
        #expect(
            try kinds(ofGolden: "layout-basic/input.html") == [
                .templateHeader(.unpinned("post: Post")),
                .text("\n"),
                .layout(.unpinned("Layouts.Public(title: post.title)")),
                .text("\n<article>\n  <h1 class=\"post-detail__title\">"),
                .interpolation("post.title"),
                .text("</h1>\n  "),
                .directive(keyword: .if, control: "let subtitle = post.subtitle"),
                .blockOpen,
                .text("\n    <p class=\"post-detail__subtitle\">"),
                .interpolation("subtitle"),
                .text("</p>\n  "),
                .blockClose,
                .text("\n</article>\n"),
            ]
        )
    }

    @Test("the layout-basic layout, pinned by ADR 0004")
    func layoutBasicLayout() throws {
        #expect(
            try kinds(ofGolden: "layout-basic/layouts/public.html") == [
                .templateHeader(.unpinned("title: String, children: Slot")),
                .text("\n<!DOCTYPE html>\n<html>\n  <head><title>"),
                .interpolation("title"),
                .text("</title></head>\n  <body><main class=\"site-main\">"),
                .children,
                .text("</main></body>\n</html>\n"),
            ]
        )
    }

    @Test("the component-children page, pinned by ADR 0004")
    func componentChildrenPage() throws {
        #expect(
            try kinds(ofGolden: "component-children/input.html") == [
                .templateHeader(.unpinned("posts: [Post]")),
                .text("\n"),
                .componentOpen(name: "Card"),
                .componentAttribute(name: "title", value: .literal("Recent")),
                .componentTagEnd(selfClosing: false),
                .text("\n  "),
                .directive(keyword: .for, control: "post in posts"),
                .blockOpen,
                .text("\n    <p class=\"card__row\">"),
                .interpolation("post.title"),
                .text("</p>\n  "),
                .blockClose,
                .text("\n"),
                .componentClose(name: "Card"),
                .text("\n"),
                .componentOpen(name: "Card"),
                .componentAttribute(name: "title", value: .literal("Empty")),
                .componentTagEnd(selfClosing: true),
                .text("\n"),
            ]
        )
    }

    @Test("the component-children component, pinned by ADR 0004")
    func componentChildrenComponent() throws {
        #expect(
            try kinds(ofGolden: "component-children/components/card.html") == [
                .templateHeader(.unpinned("title: String, children: Slot")),
                .text("\n<section class=\"card\">\n  <h2 class=\"card__title\">"),
                .interpolation("title"),
                .text("</h2>\n  <div class=\"card__body\">"),
                .children,
                .text("</div>\n</section>\n"),
            ]
        )
    }

    @Test("the layout-named-slot-filled page, pinned by ADR 0009")
    func layoutNamedSlotFilledPage() throws {
        #expect(
            try kinds(ofGolden: "layout-named-slot-filled/input.html") == [
                .templateHeader(.unpinned("post: Post")),
                .text("\n"),
                .layout(.unpinned("Layouts.Page(title: post.title)")),
                .text("\n"),
                .fill(.unpinned("head")),
                .blockOpen,
                .text(#"\#n  <meta name="description" content="#),
                .interpolation("post.title"),
                .text(
                    #">\#n  <script type="application/ld+json">{"@type":"Article","headline":"static"}</script>\#n  <link rel="canonical" href="#
                ),
                .interpolation("post.title"),
                .text(">\n"),
                .blockClose,
                .text("\n<!-- a comment may sit between fills -->\n"),
                .fill(.unpinned("sidebar")),
                .blockOpen,
                .text(#"\#n  <p class="sidebar__title">"#),
                .interpolation("post.title"),
                .text("</p>\n"),
                .blockClose,
                .text(#"\#n<article>\#n  <h1 class="post-detail__title">"#),
                .interpolation("post.title"),
                .text("</h1>\n</article>\n"),
            ]
        )
    }

    @Test("the layout-named-slot-filled layout, pinned by ADR 0009")
    func layoutNamedSlotFilledLayout() throws {
        #expect(
            try kinds(ofGolden: "layout-named-slot-filled/layouts/page.html") == [
                .templateHeader(.unpinned("title: String, head: Slot?, sidebar: Slot?, children: Slot")),
                .text("\n<!DOCTYPE html>\n<html>\n  <head>\n    <title>"),
                .interpolation("title"),
                .text(
                    #"</title>\#n    <meta name="viewport" content="width=device-width,initial-scale=1">\#n    "#
                ),
                .slot(.unpinned("head")),
                .text("\n  </head>\n  <body>\n    "),
                .directive(keyword: .if, control: "let sidebar"),
                .blockOpen,
                .text(#"\#n      <aside class="layout__sidebar">"#),
                .slot(.unpinned("sidebar")),
                .text("</aside>\n    "),
                .blockClose,
                .text(#"\#n    <main class="site-main">"#),
                .children,
                .text("</main>\n  </body>\n</html>\n"),
            ]
        )
    }
}

/// The lexer per template format (ADR 0012): `.txt` runs with the markup
/// scanner off, and every non-HTML format drops the lines that hold only
/// directive syntax — the `@template(…)` line included (`LineTrimmer`).
@Suite("Lexer formats")
struct LexerFormatTests {
    private func kinds(_ source: String, _ format: TemplateFormat) throws -> [TokenKind] {
        try Lexer(source: source, format: format).tokenize().map { $0.kind.unpinningPayloadPosition }
    }

    /// The robots template ADR 0012 ports, byte for byte.
    static let robots = """
        @template(blockCrawlers: Bool, sitemapURL: String)
        User-agent: *
        @if blockCrawlers {
        Disallow: /
        } @else {
        Allow: /
        Disallow: /admin/
        Disallow: /mcp
        }

        Sitemap: { sitemapURL }

        """

    @Test("text mode lexes a capitalised tag as text")
    func textModeTreatsCapitalisedTagsAsText() throws {
        #expect(
            try kinds(#"<Card title="x">hi</Card> <Robot/>"#, .txt) == [
                .text(#"<Card title="x">hi</Card> <Robot/>"#)
            ]
        )
    }

    @Test("text mode keeps directives, interpolations and brace escapes")
    func textModeKeepsDirectivesInterpolationsAndEscapes() throws {
        #expect(
            try kinds(#"a \{b\} { x } @if y {z}"#, .txt) == [
                .text("a {b} "),
                .interpolation("x"),
                .text(" "),
                .directive(keyword: .if, control: "y"),
                .blockOpen,
                .text("z"),
                .blockClose,
            ]
        )
    }

    @Test("text mode keeps the lexer's errors")
    func textModeKeepsLexErrors() {
        #expect(
            throws: LexError.unterminatedInterpolation(
                position: SourcePosition(line: 1, column: 3, offset: 2))
        ) {
            try Lexer(source: "a { b", format: .txt).tokenize()
        }
    }

    /// Codegen, not the lexer, refuses a component in XML — with ADR 0012's
    /// "components are HTML-only" rather than a buffer-type mismatch.
    @Test("XML mode still lexes a capitalised tag as a component")
    func xmlModeStillLexesComponents() throws {
        #expect(
            try kinds("<Card />", .rss) == [
                .componentOpen(name: "Card"),
                .componentTagEnd(selfClosing: true),
            ]
        )
    }

    @Test("the line break that ends the @template line is dropped")
    func headerLineBreakIsDropped() throws {
        let tokens = try Lexer(source: "@template(a: Int)\n<?xml?>\n", format: .xml).tokenize()
        #expect(
            tokens.map { $0.kind.unpinningPayloadPosition } == [
                .templateHeader(.unpinned("a: Int")),
                .text("<?xml?>\n"),
            ]
        )
        #expect(tokens[1].position == SourcePosition(line: 2, column: 1, offset: 18))
    }

    @Test("a directive-only line is dropped with its indentation and line break")
    func directiveOnlyLineIsDroppedWithItsIndentation() throws {
        let tokens = try Lexer(source: "<a>\n  @if x {\n  <b/>\n  }\n</a>\n", format: .xml).tokenize()
        #expect(
            tokens.map(\.kind) == [
                .text("<a>\n"),
                .directive(keyword: .if, control: "x"),
                .blockOpen,
                .text("  <b/>\n"),
                .blockClose,
                .text("</a>\n"),
            ]
        )
        #expect(tokens[3].position == SourcePosition(line: 3, column: 1, offset: 14))
        #expect(tokens[5].position == SourcePosition(line: 5, column: 1, offset: 25))
    }

    /// `} @else {` lexes as `}`, a `" "` text token, `@else` and `{`: the
    /// space is part of the directive line, not content on it.
    @Test("a } @else { line, space token included, is dropped")
    func elseLineWithSpaceTokenIsDropped() throws {
        #expect(
            try kinds("@if x {\na\n} @else {\nb\n}\n", .txt) == [
                .directive(keyword: .if, control: "x"),
                .blockOpen,
                .text("a\n"),
                .blockClose,
                .text(" "),
                .directive(keyword: .else, control: ""),
                .blockOpen,
                .text("b\n"),
                .blockClose,
            ]
        )
    }

    @Test("a closing brace alone on its line is dropped")
    func closingBraceAloneIsDropped() throws {
        #expect(
            try kinds("@if x {\na\n}\nb", .txt) == [
                .directive(keyword: .if, control: "x"),
                .blockOpen,
                .text("a\n"),
                .blockClose,
                .text("b"),
            ]
        )
    }

    @Test("a directive with text after it on its line is kept")
    func directiveFollowedByTextOnItsLineIsKept() throws {
        #expect(
            try kinds("@if x { a\n}\n", .txt) == [
                .directive(keyword: .if, control: "x"),
                .blockOpen,
                .text(" a\n"),
                .blockClose,
            ]
        )
        #expect(
            try kinds("x @for i in xs {\ny\n}\n", .txt) == [
                .text("x "),
                .directive(keyword: .for, control: "i in xs"),
                .blockOpen,
                .text("\ny\n"),
                .blockClose,
            ]
        )
    }

    /// An interpolation is output, not directive syntax: its line stays.
    @Test("a line holding only an interpolation is kept")
    func interpolationOnlyLineIsKept() throws {
        #expect(
            try kinds("a\n  { x }\nb\n", .txt) == [
                .text("a\n  "),
                .interpolation("x"),
                .text("\nb\n"),
            ]
        )
    }

    /// Exactly one line break goes with a directive line: a blank line after
    /// it is the author's and stays.
    @Test("a blank line after a directive line is kept")
    func secondBlankLineIsKept() throws {
        let tokens = try Lexer(source: "@template(a: Int)\n\n<?xml?>", format: .rss).tokenize()
        #expect(tokens.map(\.kind).dropFirst() == [.text("\n<?xml?>")])
        #expect(tokens[1].position == SourcePosition(line: 2, column: 1, offset: 18))
    }

    /// `\r\n` is one `Character`, so it is one line break and one step of
    /// `offset`, exactly as `Cursor` counts it.
    @Test("a CRLF line break goes with its directive line")
    func crlfLineBreakIsDropped() throws {
        let tokens = try Lexer(source: "@template(a: Int)\r\n@if a > 0 {\r\nx\r\n}\r\n", format: .txt)
            .tokenize()
        #expect(
            tokens.map { $0.kind.unpinningPayloadPosition } == [
                .templateHeader(.unpinned("a: Int")),
                .directive(keyword: .if, control: "a > 0"),
                .blockOpen,
                .text("x\r\n"),
                .blockClose,
            ]
        )
        #expect(tokens[3].position == SourcePosition(line: 3, column: 1, offset: 30))
    }

    @Test("a directive line at the end of the file needs no line break")
    func groupAtEndOfFileWithoutNewline() throws {
        #expect(
            try kinds("@if x {\na\n  }", .txt) == [
                .directive(keyword: .if, control: "x"),
                .blockOpen,
                .text("a\n"),
                .blockClose,
            ]
        )
        #expect(
            try kinds("@if x {\na\n}  \t", .txt) == [
                .directive(keyword: .if, control: "x"),
                .blockOpen,
                .text("a\n"),
                .blockClose,
            ]
        )
    }

    @Test("the text after a dropped line break starts on the next line")
    func followingTextPositionAdvances() throws {
        let tokens = try Lexer(source: "@template(a: Int) \t \nx { a }", format: .txt).tokenize()
        #expect(tokens[1].kind == .text("x "))
        #expect(tokens[1].position == SourcePosition(line: 2, column: 1, offset: 21))
        #expect(tokens[2].position == SourcePosition(line: 2, column: 3, offset: 23))
    }

    @Test("the robots template trims to ADR 0012's bytes")
    func robotsTraceMatchesTheADR() throws {
        #expect(
            try kinds(Self.robots, .txt) == [
                .templateHeader(.unpinned("blockCrawlers: Bool, sitemapURL: String")),
                .text("User-agent: *\n"),
                .directive(keyword: .if, control: "blockCrawlers"),
                .blockOpen,
                .text("Disallow: /\n"),
                .blockClose,
                .text(" "),
                .directive(keyword: .else, control: ""),
                .blockOpen,
                .text("Allow: /\nDisallow: /admin/\nDisallow: /mcp\n"),
                .blockClose,
                .text("\nSitemap: "),
                .interpolation("sitemapURL"),
                .text("\n"),
            ]
        )
    }

    /// HTML keeps today's whitespace (ADR 0012 rejected unifying it).
    @Test("HTML mode is untouched")
    func htmlModeIsUntouched() throws {
        let html = try Lexer(source: Self.robots, format: .html).tokenize()
        #expect(html == (try Lexer(source: Self.robots).tokenize()))
        #expect(html[1].kind == .text("\nUser-agent: *\n"))
        #expect(html.count == 14)
    }
}

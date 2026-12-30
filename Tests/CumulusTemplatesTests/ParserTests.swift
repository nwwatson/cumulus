import Foundation
import Testing

@testable import CumulusTemplates

/// The AST's own contract, before any parsing: the shapes #4 walks compose,
/// compare, and carry positions.
@Suite("Template AST")
struct TemplateASTTests {
    /// `Goldens/layout-basic/input.html`, hand-built. The fixture is a full
    /// golden; this tree asserts what it must parse to independently of the
    /// golden files, so a golden refresh cannot silently move it.
    static let layoutBasic = TemplateAST(nodes: [
        TemplateNode(
            kind: .header(props: [
                TemplateProp(
                    label: "post",
                    type: "Post",
                    isOptional: false,
                    position: SourcePosition(line: 1, column: 11, offset: 10)
                )
            ]),
            position: SourcePosition(line: 1, column: 1, offset: 0)
        ),
        TemplateNode(
            kind: .layout(swift: "Layouts.Public(title: post.title)"),
            position: SourcePosition(line: 2, column: 1, offset: 22)
        ),
    ])

    @Test func nodesCompareByValue() {
        #expect(Self.layoutBasic == Self.layoutBasic)
        #expect(Self.layoutBasic.nodes[0] != Self.layoutBasic.nodes[1])
    }

    @Test func theRootFindsTheHoistedNodes() throws {
        #expect(Self.layoutBasic.header?.count == 1)
        #expect(Self.layoutBasic.header?.first?.label == "post")
        #expect(Self.layoutBasic.layout == "Layouts.Public(title: post.title)")
        #expect(TemplateAST(nodes: []).header == nil)
        #expect(TemplateAST(nodes: []).layout == nil)
    }

    @Test func everyNodeCarriesThePositionOfItsOpeningToken() {
        #expect(Self.layoutBasic.nodes.map(\.position.description) == ["1:1", "2:1"])
    }

    @Test func anElseChainKnowsItsOwnArmPositions() {
        let arm = ElseBranch.elseIf(
            condition: "isPreview",
            children: [],
            next: .elseBlock(children: [], position: SourcePosition(line: 6, column: 3, offset: 60)),
            position: SourcePosition(line: 4, column: 3, offset: 40)
        )
        #expect(arm.position.description == "4:3")
        guard case .elseIf(_, _, let next, _) = arm else { return }
        #expect(next?.position.description == "6:3")
    }
}

/// A position no assertion in the structural table cares about. Positions are
/// pinned in `Parser positions`, so a table row stays readable as the *tree*
/// it exists to pin.
let anywhere = SourcePosition(line: 0, column: 0, offset: 0)

func text(_ value: String) -> TemplateNode {
    TemplateNode(kind: .text(value), position: anywhere)
}

func interpolation(_ swift: String) -> TemplateNode {
    TemplateNode(kind: .interpolation(swift: swift), position: anywhere)
}

func layout(_ swift: String) -> TemplateNode {
    TemplateNode(kind: .layout(swift: swift), position: anywhere)
}

func header(_ props: [TemplateProp]) -> TemplateNode {
    TemplateNode(kind: .header(props: props), position: anywhere)
}

func prop(_ label: String, _ type: String, optional: Bool = false) -> TemplateProp {
    TemplateProp(label: label, type: type, isOptional: optional, position: anywhere)
}

func directive(
    _ keyword: DirectiveKeyword,
    _ condition: String,
    _ children: [TemplateNode],
    else elseBranch: ElseBranch? = nil
) -> TemplateNode {
    TemplateNode(
        kind: .directive(
            keyword: keyword,
            condition: condition,
            children: children,
            elseBranch: elseBranch
        ),
        position: anywhere
    )
}

func component(
    _ name: String,
    _ attributes: [ComponentAttribute] = [],
    _ children: [TemplateNode] = []
) -> TemplateNode {
    TemplateNode(
        kind: .component(name: name, attributes: attributes, children: children),
        position: anywhere
    )
}

func attribute(_ name: String, _ value: ComponentAttributeValue) -> ComponentAttribute {
    ComponentAttribute(name: name, value: value, position: anywhere)
}

let childrenNode = TemplateNode(kind: .children, position: anywhere)

func slot(_ name: String) -> TemplateNode {
    TemplateNode(kind: .slot(name: name), position: anywhere)
}

func fill(_ name: String, _ children: [TemplateNode]) -> TemplateNode {
    TemplateNode(kind: .fill(name: name, children: children), position: anywhere)
}

extension TemplateNode {
    /// The same tree with every position flattened to `anywhere`, so a
    /// structural assertion compares structure only.
    var structure: TemplateNode {
        TemplateNode(kind: kind.structure, position: anywhere)
    }
}

extension NodeKind {
    var structure: NodeKind {
        switch self {
        case .text, .interpolation, .layout, .children, .slot:
            return self
        case .fill(let name, let children):
            return .fill(name: name, children: children.map(\.structure))
        case .header(let props):
            return .header(
                props: props.map {
                    TemplateProp(
                        label: $0.label,
                        type: $0.type,
                        isOptional: $0.isOptional,
                        position: anywhere
                    )
                })
        case .directive(let keyword, let condition, let children, let elseBranch):
            return .directive(
                keyword: keyword,
                condition: condition,
                children: children.map(\.structure),
                elseBranch: elseBranch?.structure
            )
        case .component(let name, let attributes, let children):
            return .component(
                name: name,
                attributes: attributes.map {
                    ComponentAttribute(name: $0.name, value: $0.value, position: anywhere)
                },
                children: children.map(\.structure)
            )
        }
    }
}

extension ElseBranch {
    var structure: ElseBranch {
        switch self {
        case .elseIf(let condition, let children, let next, _):
            return .elseIf(
                condition: condition,
                children: children.map(\.structure),
                next: next?.structure,
                position: anywhere
            )
        case .elseBlock(let children, _):
            return .elseBlock(children: children.map(\.structure), position: anywhere)
        }
    }
}

/// One row of the parser table: template source in, tree out.
struct ParseCase: Sendable, CustomTestStringConvertible {
    let name: String
    let source: String
    let expected: [TemplateNode]

    var testDescription: String { name }
}

@Suite("Parser")
struct ParserTests {
    static let cases: [ParseCase] = [
        ParseCase(
            name: "plain text",
            source: "<section class=\"card\">\n  <a href=\"/posts\">Posts</a>\n</section>\n",
            expected: [text("<section class=\"card\">\n  <a href=\"/posts\">Posts</a>\n</section>\n")]
        ),
        ParseCase(
            name: "escaped braces stay in one text node",
            source: #"<style>.banner \{ color: red; \}</style>"#,
            expected: [text("<style>.banner { color: red; }</style>")]
        ),
        ParseCase(
            name: "interpolation",
            source: "<h1>{ post.title }</h1>",
            expected: [text("<h1>"), interpolation("post.title"), text("</h1>")]
        ),
        ParseCase(
            name: "header with several props",
            source: "@template(post: Post, currentUser: User?, tags: [String])\n",
            expected: [
                header([
                    prop("post", "Post"),
                    prop("currentUser", "User?", optional: true),
                    prop("tags", "[String]"),
                ]),
                text("\n"),
            ]
        ),
        ParseCase(
            name: "header, layout and a rendered slot",
            source: "@template(title: String, children: Slot)\n<main>@children</main>",
            expected: [
                header([prop("title", "String"), prop("children", "Slot")]),
                text("\n<main>"),
                childrenNode,
                text("</main>"),
            ]
        ),
        ParseCase(
            name: "an if block with no else",
            source: "@if user.isAdmin {\n  <p>hi</p>\n}",
            expected: [directive(.if, "user.isAdmin", [text("\n  <p>hi</p>\n")])]
        ),
        ParseCase(
            name: "if / else",
            source: "@if a {x} @else {y}",
            expected: [
                directive(
                    .if,
                    "a",
                    [text("x")],
                    else: .elseBlock(children: [text("y")], position: anywhere)
                )
            ]
        ),
        ParseCase(
            name: "if / else if / else is one node with a two-arm chain",
            source: "@if let user = currentUser {\n  <p>Hi</p>\n} @else if isPreview {\n"
                + "  <p>Preview</p>\n} @else {\n  <a>Sign in</a>\n}\n",
            expected: [
                directive(
                    .if,
                    "let user = currentUser",
                    [text("\n  <p>Hi</p>\n")],
                    else: .elseIf(
                        condition: "isPreview",
                        children: [text("\n  <p>Preview</p>\n")],
                        next: .elseBlock(children: [text("\n  <a>Sign in</a>\n")], position: anywhere),
                        position: anywhere
                    )
                ),
                text("\n"),
            ]
        ),
        ParseCase(
            name: "a for loop containing a conditional",
            source: "<ul>\n  @for tag in post.tags where tag.visible {\n    <li>{ tag.name }</li>\n"
                + "    @if tag.isNew {\n      <span>new</span>\n    }\n  }\n</ul>\n",
            expected: [
                text("<ul>\n  "),
                directive(
                    .for,
                    "tag in post.tags where tag.visible",
                    [
                        text("\n    <li>"),
                        interpolation("tag.name"),
                        text("</li>\n    "),
                        directive(.if, "tag.isNew", [text("\n      <span>new</span>\n    ")]),
                        text("\n  "),
                    ]
                ),
                text("\n</ul>\n"),
            ]
        ),
        ParseCase(
            name: "blocks nested three deep",
            source: "@if a {@for b in c {@while d {x}}}",
            expected: [
                directive(
                    .if,
                    "a",
                    [directive(.for, "b in c", [directive(.while, "d", [text("x")])])]
                )
            ]
        ),
        ParseCase(
            name: "switch with two cases and a default",
            source: "@switch post.status {\n  @case .draft {\n    <p>d</p>\n  }\n"
                + "  @case .live {\n    <p>l</p>\n  }\n  @default {\n    <p>o</p>\n  }\n}",
            expected: [
                directive(
                    .switch,
                    "post.status",
                    [
                        directive(.case, ".draft", [text("\n    <p>d</p>\n  ")]),
                        directive(.case, ".live", [text("\n    <p>l</p>\n  ")]),
                        directive(.default, "", [text("\n    <p>o</p>\n  ")]),
                    ]
                )
            ]
        ),
        ParseCase(
            name: "a self-closing component has no children",
            source: "<Divider />",
            expected: [component("Divider")]
        ),
        ParseCase(
            name: "attributes of both value kinds",
            source: "<Card title=\"Recent\" limit={ 3 } />",
            expected: [
                component(
                    "Card",
                    [attribute("title", .literal("Recent")), attribute("limit", .expression("3"))]
                )
            ]
        ),
        ParseCase(
            name: "a component with children",
            source: "<Card title=\"Recent\">\n  <p>{ post.title }</p>\n</Card>",
            expected: [
                component(
                    "Card",
                    [attribute("title", .literal("Recent"))],
                    [
                        text("\n  <p>"),
                        interpolation("post.title"),
                        text("</p>\n"),
                    ]
                )
            ]
        ),
        ParseCase(
            name: "a component containing a directive block",
            source: "<Card title=\"Recent\">@for post in posts {<p>x</p>}</Card>",
            expected: [
                component(
                    "Card",
                    [attribute("title", .literal("Recent"))],
                    [directive(.for, "post in posts", [text("<p>x</p>")])]
                )
            ]
        ),
        ParseCase(
            name: "a directive block containing a component",
            source: "@for post in posts {<CommentRow comment={ post } depth={ 0 } />}",
            expected: [
                directive(
                    .for,
                    "post in posts",
                    [
                        component(
                            "CommentRow",
                            [
                                attribute("comment", .expression("post")),
                                attribute("depth", .expression("0")),
                            ]
                        )
                    ]
                )
            ]
        ),
        ParseCase(
            name: "a named slot inside an element",
            source: "<head>@slot(head)</head>",
            expected: [text("<head>"), slot("head"), text("</head>")]
        ),
        ParseCase(
            name: "a fill holding a directive",
            source: "@fill(head) {@if a {<p>x</p>}}",
            expected: [fill("head", [directive(.if, "a", [text("<p>x</p>")])])]
        ),
        ParseCase(
            name: "two fills",
            source: "@fill(head) {<meta>}\n@fill(sidebar) {<p>x</p>}",
            expected: [
                fill("head", [text("<meta>")]),
                text("\n"),
                fill("sidebar", [text("<p>x</p>")]),
            ]
        ),
        ParseCase(
            name: "a component nested inside a component",
            source: "<Card><Row><Cell /></Row></Card>",
            expected: [component("Card", [], [component("Row", [], [component("Cell")])])]
        ),
    ]

    @Test(arguments: cases)
    func parses(_ testCase: ParseCase) throws {
        let tokens = try Lexer(source: testCase.source).tokenize()
        let ast = try Parser(tokens: tokens).parse()
        #expect(ast.nodes.map(\.structure) == testCase.expected)
    }

    @Test func theRootExposesTheHeaderAndLayout() throws {
        let source = "@template(post: Post)\n@layout(Layouts.Public(title: post.title))\n<p>x</p>"
        let ast = try Parser(tokens: Lexer(source: source).tokenize()).parse()
        #expect(ast.header?.map(\.label) == ["post"])
        #expect(ast.layout == "Layouts.Public(title: post.title)")
    }

    @Test("whitespace between a block's '}' and its '@else' is dropped")
    func whitespaceBetweenArmsIsDropped() throws {
        let ast = try Parser(tokens: Lexer(source: "@if a {x}\n\n  @else {y}").tokenize()).parse()
        // Emitting it would put a buffer append between '}' and 'else' in the
        // generated Swift, which does not compile.
        #expect(ast.nodes.count == 1)
        #expect(
            ast.nodes.map(\.structure) == [
                directive(
                    .if,
                    "a",
                    [text("x")],
                    else: .elseBlock(children: [text("y")], position: anywhere)
                )
            ])
    }

    @Test("only '@if' takes an else branch")
    func onlyIfChains() throws {
        let ast = try Parser(tokens: Lexer(source: "@if a {x} @else if b {y}").tokenize()).parse()
        guard case .directive(_, _, _, let branch) = try #require(ast.nodes.first).kind else {
            return
        }
        guard case .elseIf(_, _, let next, _) = try #require(branch) else { return }
        #expect(next == nil)
    }
}

/// Positions are the contract #8 inherits: a diagnostic points at the line a
/// developer must edit, and codegen maps generated Swift back with
/// `#sourceLocation`, so a position dropped here is a wrong caret there.
@Suite("Parser positions")
struct ParserPositionTests {
    private func parse(_ source: String) throws -> TemplateAST {
        try Parser(tokens: Lexer(source: source).tokenize()).parse()
    }

    @Test func everyNodeCarriesItsOpeningTokensPosition() throws {
        let source = """
            @template(post: Post)
            @layout(Layouts.Public(title: post.title))
            <main>@children</main>
            <h1>{ post.title }</h1>
            """
        let ast = try parse(source)
        #expect(
            ast.nodes.map(\.position.description) == [
                "1:1", "1:22", "2:1", "2:43", "3:7", "3:16", "4:5", "4:19",
            ])
    }

    @Test func aDirectivesArmsCarryTheirOwnElsePositions() throws {
        let source = "<p>x</p>\n@if a {\n  y\n} @else if b {\n  z\n} @else {\n  w\n}"
        let ast = try parse(source)
        let node = try #require(ast.nodes.last)
        #expect(node.position.description == "2:1")

        guard case .directive(_, _, let children, let branch) = node.kind else { return }
        #expect(children.map(\.position.description) == ["2:8"])

        guard case .elseIf(_, let armChildren, let next, let elsePosition) = try #require(branch)
        else { return }
        #expect(elsePosition.description == "4:3")
        #expect(armChildren.map(\.position.description) == ["4:15"])
        #expect(try #require(next).position.description == "6:3")
    }

    @Test func nestedNodesKeepTheirOwnLines() throws {
        let source =
            "@for post in posts {\n  <Card title=\"Recent\" limit={ 3 }>\n    { post.title }\n"
            + "  </Card>\n}"
        let ast = try parse(source)
        guard case .directive(_, _, let children, _) = try #require(ast.nodes.first).kind else {
            return
        }
        #expect(children.map(\.position.description) == ["1:21", "2:3", "4:10"])

        guard case .component(_, let attributes, let inner) = children[1].kind else { return }
        #expect(attributes.map(\.position.description) == ["2:9", "2:24"])
        #expect(inner.map(\.position.description) == ["2:36", "3:5", "3:19"])
    }

    @Test func propsCarryTheirPositionInsideTheHeader() throws {
        let ast = try parse("@template(post: Post, currentUser: User?)")
        #expect(ast.header?.map(\.position.description) == ["1:11", "1:23"])
    }

    @Test("a gap after '@template(' shifts the first prop's column")
    func whitespaceAfterTheParenIsNotPartOfTheFirstProp() throws {
        let ast = try parse("@template(  post: Post)")
        #expect(ast.header?.map(\.position.description) == ["1:13"])
        #expect(ast.header?.map(\.position.offset) == [12])
    }

    @Test("a multi-line header reports each prop on its own line")
    func propsInAMultiLineHeaderCarryTheirOwnLines() throws {
        let source = """
            @template(
              post: Post,
              currentUser: User?
            )
            <h1>x</h1>
            """
        let ast = try parse(source)
        #expect(ast.header?.map(\.position.description) == ["2:3", "3:3"])
        #expect(ast.header?.map(\.position.offset) == [13, 27])
    }

    @Test("a multi-line header below other content keeps its base line")
    func propsInAMultiLineHeaderAfterFillerKeepTheirBaseLine() throws {
        let source = """
            <p>filler</p>
            <p>filler</p>
            @template(
                post: Post,
                currentUser: User?
            )
            """
        let ast = try parse(source)
        #expect(ast.header?.map(\.position.description) == ["4:5", "5:5"])
        #expect(ast.header?.map(\.position.offset) == [43, 59])
    }

    @Test("tabs and non-ASCII in a multi-line header still count characters")
    func propsInAMultiLineHeaderCountCharactersNotBytes() throws {
        let source = "@template(\n\tpost: Post,\n\tnaïve: Café?\n)\n"
        let ast = try parse(source)
        let props = try #require(ast.header)
        #expect(props.map(\.label) == ["post", "naïve"])
        #expect(props.map(\.position.description) == ["2:2", "3:2"])
        #expect(props.map(\.position.offset) == [12, 25])
        #expect(props.map(\.isOptional) == [false, true])
    }
}

/// One `@Test` per `ParseError`, asserting the whole error value including its
/// position — a diagnostic that points at the wrong line is a wrong
/// diagnostic, and #8 formats these numbers verbatim.
@Suite("Parser errors")
struct ParserErrorTests {
    private func error(_ source: String) throws -> ParseError {
        let tokens = try Lexer(source: source).tokenize()
        return try #require(
            #expect(throws: ParseError.self) {
                _ = try Parser(tokens: tokens).parse()
            }
        )
    }

    private func error(tokens: [Token]) throws -> ParseError {
        try #require(
            #expect(throws: ParseError.self) {
                _ = try Parser(tokens: tokens).parse()
            }
        )
    }

    @Test func aMismatchedClosingTagNamesBothTagsAndBothLines() throws {
        let thrown = try error("<Card>\n  <Row>\n</Card>")
        #expect(
            thrown
                == .mismatchedComponentClose(
                    expected: "Row",
                    expectedPosition: SourcePosition(line: 2, column: 3, offset: 9),
                    found: "Card",
                    position: SourcePosition(line: 3, column: 1, offset: 15)
                )
        )
        #expect(thrown.message.contains("</Card>"))
        #expect(thrown.message.contains("<Row>"))
        #expect(thrown.message.contains("2:3"))
        #expect(thrown.position.description == "3:1")
    }

    @Test func anUnclosedComponentPointsAtWhereItOpened() throws {
        #expect(
            try error("<section>\n  <Card title=\"Recent\">\n</section>\n")
                == .unclosedComponent(
                    name: "Card",
                    position: SourcePosition(line: 2, column: 3, offset: 12)
                )
        )
    }

    @Test func aClosingTagThatClosesNothing() throws {
        #expect(
            try error("<p>x</p>\n</Card>")
                == .unexpectedComponentClose(
                    name: "Card",
                    position: SourcePosition(line: 2, column: 1, offset: 9)
                )
        )
    }

    @Test func aClosingTagCrossingIntoABlockNamesBothEnds() throws {
        let thrown = try error("<Card>\n  @if x {\n</Card>\n  }")
        #expect(
            thrown
                == .componentCloseCrossesBlockOpen(
                    name: "Card",
                    openPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    block: .directive(.if),
                    blockPosition: SourcePosition(line: 2, column: 3, offset: 9),
                    position: SourcePosition(line: 3, column: 1, offset: 17)
                )
        )
        #expect(
            thrown.message == "'</Card>' is inside the '@if' block opened at 2:3, but its <Card> "
                + "opened at 1:1, outside it — a component must open and close inside one block"
        )
        #expect(thrown.position.description == "3:1")
    }

    /// The same crossing written on one line, where the message's old claim —
    /// `expected '</Card>'` — was visibly false: the closing tag is right
    /// there, at 1:14.
    @Test func theMirrorCrossingOnOneLine() throws {
        let thrown = try error("<Card>@if a {</Card>}")
        #expect(
            thrown
                == .componentCloseCrossesBlockOpen(
                    name: "Card",
                    openPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    block: .directive(.if),
                    blockPosition: SourcePosition(line: 1, column: 7, offset: 6),
                    position: SourcePosition(line: 1, column: 14, offset: 13)
                )
        )
        #expect(!thrown.message.contains("expected"))
    }

    /// #64: a closing tag inside a block that names no open component is the
    /// fault, not the innermost open component — the old fall-through blamed
    /// `<Card>` and, with `</Card>` on screen, said `expected '</Card>'`.
    @Test func aClosingTagInsideABlockThatMatchesNothingNamesItself() throws {
        let thrown = try error("<Card>@if a {</Row>}</Card>")
        #expect(
            thrown
                == .unexpectedComponentClose(
                    name: "Row",
                    position: SourcePosition(line: 1, column: 14, offset: 13)
                )
        )
        #expect(thrown.message == "'</Row>' closes nothing — no <Row> is open")
        #expect(thrown.position.description == "1:14")
        #expect(!thrown.message.contains("expected"))
    }

    /// Same fault with nothing after the block: the closer is still the
    /// first fault in stream order, so it gets the same message. The parser
    /// is single-shot, so the still-open `<Card>` is reported on the next
    /// compile, once `</Row>` is fixed — not folded into this error.
    @Test func theSameClosingTagWithNothingAfterItIsStillTheFault() throws {
        let thrown = try error("<Card>@if a {</Row>}")
        #expect(
            thrown
                == .unexpectedComponentClose(
                    name: "Row",
                    position: SourcePosition(line: 1, column: 14, offset: 13)
                )
        )
        #expect(thrown.message == "'</Row>' closes nothing — no <Row> is open")
        #expect(thrown.position.description == "1:14")
    }

    /// A closer inside a block may match an *outer* open component rather
    /// than the innermost one; every open component is an ancestor of the
    /// innermost block, so "opened outside it" holds for the outer match too.
    @Test func aClosingTagCrossingIntoABlockMayNameAnOuterComponent() throws {
        let thrown = try error("<Outer><Card>@if a {</Outer>}</Card></Outer>")
        #expect(
            thrown
                == .componentCloseCrossesBlockOpen(
                    name: "Outer",
                    openPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    block: .directive(.if),
                    blockPosition: SourcePosition(line: 1, column: 14, offset: 13),
                    position: SourcePosition(line: 1, column: 21, offset: 20)
                )
        )
        #expect(
            thrown.message
                == "'</Outer>' is inside the '@if' block opened at 1:14, but its <Outer> "
                + "opened at 1:1, outside it — a component must open and close inside one block"
        )
        #expect(thrown.position.description == "1:21")
    }

    /// Outside any block, a wrong closing tag is unchanged by #64 — this is
    /// `.componentChildren`, a branch this issue does not touch.
    @Test func aMismatchedClosingTagOutsideABlockIsUnchanged() throws {
        let thrown = try error("<Card></Row></Card>")
        #expect(
            thrown
                == .mismatchedComponentClose(
                    expected: "Card",
                    expectedPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    found: "Row",
                    position: SourcePosition(line: 1, column: 7, offset: 6)
                )
        )
        #expect(
            thrown.message
                == "Mismatched closing tag '</Row>' — expected '</Card>' to close the <Card> opened at 1:1"
        )
        #expect(thrown.position.description == "1:7")
    }

    @Test func aComponentCrossingOutOfABlockNamesTheComponentAndTheBlock() throws {
        let thrown = try error("@if x {\n  <Card>\n}\n</Card>")
        #expect(
            thrown
                == .componentCrossesBlockClose(
                    name: "Card",
                    block: .directive(.if),
                    blockPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    position: SourcePosition(line: 2, column: 3, offset: 10)
                )
        )
        #expect(
            thrown.message == "<Card> is still open where the '@if' block opened at 1:1 closes — "
                + "a component must open and close inside one block"
        )
        #expect(thrown.position.description == "2:3")
    }

    /// #141: a `@fill` is a block too, so a component that crosses its braces
    /// is blamed on the fill — not on a directive further out, whose braces
    /// the component does not cross.
    @Test func aComponentCrossingOutOfAFillNamesTheInnermostFill() throws {
        let thrown = try error("@if a { @fill(h) { <Card> } }")
        #expect(
            thrown
                == .componentCrossesBlockClose(
                    name: "Card",
                    block: .fill(name: "h"),
                    blockPosition: SourcePosition(line: 1, column: 9, offset: 8),
                    position: SourcePosition(line: 1, column: 20, offset: 19)
                )
        )
        #expect(
            thrown.message == "<Card> is still open where the '@fill(h)' block opened at 1:9 closes — "
                + "a component must open and close inside one block"
        )
    }

    /// The mirror: here the `<Card>` opened *inside* the `@if`, so blaming
    /// the `@if` said "opened outside it" of a component that was not.
    @Test func aClosingTagCrossingIntoAFillNamesTheInnermostFill() throws {
        let thrown = try error("@if a { <Card> @fill(h) { </Card> } }")
        #expect(
            thrown
                == .componentCloseCrossesBlockOpen(
                    name: "Card",
                    openPosition: SourcePosition(line: 1, column: 9, offset: 8),
                    block: .fill(name: "h"),
                    blockPosition: SourcePosition(line: 1, column: 16, offset: 15),
                    position: SourcePosition(line: 1, column: 27, offset: 26)
                )
        )
    }

    /// A fill leaves the stack when it closes: what follows it inside the
    /// `@if` is the `@if`'s again.
    @Test func aClosedFillIsNoLongerTheInnermostBlock() throws {
        let thrown = try error("@if a { @fill(h) { x } <Card> }")
        #expect(
            thrown
                == .componentCrossesBlockClose(
                    name: "Card",
                    block: .directive(.if),
                    blockPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    position: SourcePosition(line: 1, column: 24, offset: 23)
                )
        )
    }

    @Test func anElseWithNoIf() throws {
        #expect(
            try error("@else {y}")
                == .danglingElse(position: SourcePosition(line: 1, column: 1, offset: 0))
        )
        #expect(
            try error("@for a in b {x}\n@else {y}")
                == .danglingElse(position: SourcePosition(line: 2, column: 1, offset: 16))
        )
    }

    @Test func contentBetweenAnIfAndItsElseBreaksTheChain() throws {
        let thrown = try error("@if a {x} <p>y</p> @else {z}")
        #expect(
            thrown
                == .elseSeparatedFromIf(
                    ifPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    position: SourcePosition(line: 1, column: 20, offset: 19)
                )
        )
        #expect(
            thrown.message == "'@else' is separated from its '@if' by content — the '@if' at 1:1 "
                + "is closed; only whitespace may sit between the '}' that closes its last arm "
                + "and '@else'"
        )
    }

    /// A chain that already ends in a bare `@else` has no slot for another
    /// arm, whatever sits between — so the fault is the full chain, not the
    /// separation, and not a missing `@if`.
    @Test func anElseAfterATerminalElseSaysTheChainIsFull() throws {
        let thrown = try error("@if a {x} @else {y} @else {z}")
        #expect(
            thrown
                == .elseAfterTerminalElse(
                    ifPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    terminalElsePosition: SourcePosition(line: 1, column: 11, offset: 10),
                    position: SourcePosition(line: 1, column: 21, offset: 20)
                )
        )
        #expect(
            thrown.message == "'@else' has nothing to attach to — the '@if' at 1:1 already ends "
                + "with the '@else' at 1:11"
        )
        // Nothing at all between the arms, where "separated by content" was
        // most obviously false.
        #expect(
            try error("@if a {x}@else {y}@else {z}")
                == .elseAfterTerminalElse(
                    ifPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    terminalElsePosition: SourcePosition(line: 1, column: 10, offset: 9),
                    position: SourcePosition(line: 1, column: 19, offset: 18)
                )
        )
        // The terminal arm is the tail of the chain, not its first arm.
        #expect(
            try error("@if a {x} @else if b {y} @else {z} @else {w}")
                == .elseAfterTerminalElse(
                    ifPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    terminalElsePosition: SourcePosition(line: 1, column: 26, offset: 25),
                    position: SourcePosition(line: 1, column: 36, offset: 35)
                )
        )
    }

    /// Content between a full chain and a further `@else` does not make the
    /// content the fault: removing it would not give the arm a slot.
    @Test func contentAfterATerminalElseIsStillAFullChain() throws {
        #expect(
            try error("@if a {x} @else {y} <p>q</p> @else {z}")
                == .elseAfterTerminalElse(
                    ifPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    terminalElsePosition: SourcePosition(line: 1, column: 11, offset: 10),
                    position: SourcePosition(line: 1, column: 30, offset: 29)
                )
        )
    }

    /// An `@else if` after a terminal `@else` is the same missing slot, and
    /// gets the same sentence — the clause is never the earlier fault.
    @Test func anElseIfAfterATerminalElseIsTheSameFault() throws {
        let thrown = try error("@if a {x} @else {y} @else if c {z}")
        #expect(
            thrown
                == .elseAfterTerminalElse(
                    ifPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    terminalElsePosition: SourcePosition(line: 1, column: 11, offset: 10),
                    position: SourcePosition(line: 1, column: 21, offset: 20)
                )
        )
        #expect(
            thrown.message == "'@else' has nothing to attach to — the '@if' at 1:1 already ends "
                + "with the '@else' at 1:11"
        )
    }

    /// The other side of the fork: a chain ending in `@else if` still has a
    /// free slot, so content between it and an `@else` really is the fault.
    @Test func aChainEndingInElseIfIsStillSeparation() throws {
        let thrown = try error("@if a {x} @else if b {y} <p>q</p> @else {z}")
        #expect(
            thrown
                == .elseSeparatedFromIf(
                    ifPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    position: SourcePosition(line: 1, column: 35, offset: 34)
                )
        )
        #expect(
            thrown.message == "'@else' is separated from its '@if' by content — the '@if' at 1:1 "
                + "is closed; only whitespace may sit between the '}' that closes its last arm "
                + "and '@else'"
        )
    }

    @Test func anElseAfterACommentNamesTheIfItIsSeparatedFrom() throws {
        let thrown = try error("@if a { x }\n<!-- c -->\n@else { y }")
        #expect(
            thrown
                == .elseSeparatedFromIf(
                    ifPosition: SourcePosition(line: 1, column: 1, offset: 0),
                    position: SourcePosition(line: 3, column: 1, offset: 23)
                )
        )
        #expect(
            thrown.message == "'@else' is separated from its '@if' by content — the '@if' at 1:1 "
                + "is closed; only whitespace may sit between the '}' that closes its last arm "
                + "and '@else'"
        )
        #expect(thrown.position.description == "3:1")
    }

    @Test func anElseSeparatedByAnotherDirectiveIsStillDangling() throws {
        #expect(
            try error("@if a {x}\n@for b in c {d}\n@else {e}")
                == .danglingElse(position: SourcePosition(line: 3, column: 1, offset: 26))
        )
    }

    @Test func anElseClauseThatIsNotAnIf() throws {
        let thrown = try error("@if a { x } @else foo { y }")
        #expect(
            thrown
                == .malformedElseClause(
                    clause: "foo",
                    position: SourcePosition(line: 1, column: 13, offset: 12)
                )
        )
        #expect(thrown.message == "Malformed '@else' clause 'foo' — write '@else' or '@else if …'")
        #expect(
            try error("@if a { x } @else ifx { y }")
                == .malformedElseClause(
                    clause: "ifx",
                    position: SourcePosition(line: 1, column: 13, offset: 12)
                )
        )
        // A clause that does begin with `if` is Swift's to judge, including
        // the empty condition ADR 0002 hands to swiftc at the template line.
        #expect(try elseBranch(of: "@if a { x } @else if b { y }") == .elseIf(condition: "b"))
        #expect(try elseBranch(of: "@if a { x } @else if { y }") == .elseIf(condition: ""))
    }

    /// An `@else` with a clause and no `@if` at all is refused before the
    /// clause is ever read: the chain it would belong to does not exist.
    @Test func aDanglingElseWithAClauseIsStillDangling() throws {
        #expect(
            try error("@else foo { y }")
                == .danglingElse(position: SourcePosition(line: 1, column: 1, offset: 0))
        )
    }

    /// The shape of the first `@if`'s else arm, ignoring its children.
    private enum ElseShape: Equatable {
        case elseIf(condition: String)
        case elseBlock
    }

    private func elseBranch(of source: String) throws -> ElseShape {
        let ast = try Parser(tokens: Lexer(source: source).tokenize()).parse()
        let kind = try #require(ast.nodes.first?.kind)
        guard case .directive(_, _, _, let branch) = kind, let branch else {
            Issue.record("no directive with an else branch in \(source)")
            return .elseBlock
        }
        switch branch {
        case .elseIf(let condition, _, _, _):
            return .elseIf(condition: condition)
        case .elseBlock:
            return .elseBlock
        }
    }

    @Test func aCaseOutsideASwitch() throws {
        #expect(
            try error("@case .draft {x}")
                == .caseOutsideSwitch(
                    keyword: .case,
                    position: SourcePosition(line: 1, column: 1, offset: 0)
                )
        )
        #expect(
            try error("@if a {\n  @default {x}\n}")
                == .caseOutsideSwitch(
                    keyword: .default,
                    position: SourcePosition(line: 2, column: 3, offset: 10)
                )
        )
    }

    @Test func markupDirectlyInsideASwitch() throws {
        #expect(
            try error("@switch s {\n  <p>x</p>\n  @case .a {y}\n}")
                == .contentOutsideSwitchCase(position: SourcePosition(line: 1, column: 12, offset: 11))
        )
        #expect(
            try error("@switch s {\n  @if a {y}\n}")
                == .contentOutsideSwitchCase(position: SourcePosition(line: 2, column: 3, offset: 14))
        )
    }

    @Test func aSecondHeaderOrLayout() throws {
        #expect(
            try error("@template(a: A)\n@template(b: B)\n")
                == .duplicateHeader(position: SourcePosition(line: 2, column: 1, offset: 16))
        )
        #expect(
            try error("@layout(A())\n@layout(B())\n")
                == .duplicateLayout(position: SourcePosition(line: 2, column: 1, offset: 13))
        )
    }

    @Test func aHeaderOrLayoutBelowTheTopLevel() throws {
        #expect(
            try error("@if a {\n  @template(b: B)\n}")
                == .headerNotAtTopLevel(position: SourcePosition(line: 2, column: 3, offset: 10))
        )
        #expect(
            try error("@if a {\n  @layout(B())\n}")
                == .layoutNotAtTopLevel(position: SourcePosition(line: 2, column: 3, offset: 10))
        )
        #expect(
            try error("<Card>@layout(B())</Card>")
                == .layoutNotAtTopLevel(position: SourcePosition(line: 1, column: 7, offset: 6))
        )
    }

    @Test("a prop named layout is refused with a message naming @layout and the remedy")
    func aLayoutPropIsReserved() throws {
        let thrown = try error("@template(layout: String)\n<p>{ layout }</p>")
        #expect(
            thrown
                == .reservedPropName(
                    label: "layout",
                    position: SourcePosition(line: 1, column: 11, offset: 10)
                )
        )
        #expect(thrown.message.contains("'layout'"))
        #expect(thrown.message.contains("@layout"))
        #expect(thrown.message.contains("rename"))
    }

    @Test(
        "a prop named buffer or context is refused with a message naming the parameter and the remedy",
        arguments: ["buffer", "context"]
    )
    func aRendersParameterNameIsReserved(_ label: String) throws {
        let thrown = try error("@template(\(label): String)\n<p>{ \(label) }</p>")
        #expect(
            thrown
                == .reservedPropName(
                    label: label,
                    position: SourcePosition(line: 1, column: 11, offset: 10)
                )
        )
        #expect(thrown.message.contains("'\(label)'"))
        #expect(thrown.message.contains("render(into:context:)"))
        #expect(thrown.message.contains("rename"))
    }

    @Test("a malformed prop in a multi-line header points at its own line")
    func aMalformedPropInAMultiLineHeaderPointsAtItsOwnLine() throws {
        #expect(
            try error("@template(\n    post: Post,\n    oops\n)")
                == .malformedProp(
                    source: "oops",
                    position: SourcePosition(line: 3, column: 5, offset: 31)
                )
        )
    }

    @Test func aMalformedHeaderIsADiagnosticNotACrash() throws {
        #expect(
            try error("@template(post)\n<h1>x</h1>")
                == .malformedProp(
                    source: "post",
                    position: SourcePosition(line: 1, column: 11, offset: 10)
                )
        )
        #expect(
            try error("@template(post: Post = x)")
                == .propDefaultValueUnsupported(
                    label: "post",
                    position: SourcePosition(line: 1, column: 11, offset: 10)
                )
        )
        #expect(
            try error("@template(children: String)")
                == .reservedPropName(
                    label: "children",
                    position: SourcePosition(line: 1, column: 11, offset: 10)
                )
        )
    }

    /// `Lexer` never emits these — it rejects a stray `}` itself and only
    /// emits `blockOpen` behind a directive — but `Parser` is `init(tokens:)`,
    /// so a hand-built stream must get a diagnostic rather than an index
    /// crash.
    @Test func aHandBuiltStreamIsDiagnosedRatherThanCrashing() throws {
        let at = SourcePosition(line: 4, column: 2, offset: 30)
        #expect(
            try error(tokens: [Token(kind: .blockClose, position: at)])
                == .unexpectedBlockClose(position: at)
        )
        #expect(
            try error(tokens: [Token(kind: .blockOpen, position: at)])
                == .unexpectedBlockOpen(position: at)
        )
        #expect(
            try error(tokens: [Token(kind: .componentTagEnd(selfClosing: true), position: at)])
                == .componentTagTokenOutsideTag(position: at)
        )
        #expect(
            try error(tokens: [
                Token(kind: .directive(keyword: .if, control: "a"), position: at)
            ]) == .unclosedDirectiveBlock(keyword: .if, position: at)
        )
    }

    @Test func aMalformedSlotName() throws {
        let dotted = try error("<main>@slot(head.x)</main>")
        #expect(
            dotted
                == .malformedSlotName(
                    construct: .slot,
                    source: "head.x",
                    position: SourcePosition(line: 1, column: 13, offset: 12)
                )
        )
        #expect(
            dotted.message
                == "Malformed '@slot(head.x)' — write '@slot(name)' with one identifier naming a Slot? prop"
        )
        #expect(
            try error("<main>@slot()</main>")
                == .malformedSlotName(
                    construct: .slot,
                    source: "",
                    position: SourcePosition(line: 1, column: 13, offset: 12)
                )
        )
        let spaced = try error("@fill(a b) {}")
        #expect(
            spaced
                == .malformedSlotName(
                    construct: .fill,
                    source: "a b",
                    position: SourcePosition(line: 1, column: 7, offset: 6)
                )
        )
        #expect(spaced.message.contains("'@fill(name)'"))
    }

    @Test func aHeaderOrLayoutInsideAFill() throws {
        #expect(
            try error("@fill(head) {\n  @template(b: B)\n}")
                == .headerNotAtTopLevel(position: SourcePosition(line: 2, column: 3, offset: 16))
        )
        #expect(
            try error("@fill(head) {\n  @layout(B())\n}")
                == .layoutNotAtTopLevel(position: SourcePosition(line: 2, column: 3, offset: 16))
        )
    }

    @Test func aFillOrSlotDirectlyInsideASwitch() throws {
        #expect(
            try error("@switch s {\n  @fill(head) {x}\n}")
                == .contentOutsideSwitchCase(position: SourcePosition(line: 2, column: 3, offset: 14))
        )
        #expect(
            try error("@switch s {\n  @slot(head)\n}")
                == .contentOutsideSwitchCase(position: SourcePosition(line: 2, column: 3, offset: 14))
        )
    }

    /// A fill is not an `@if`, so an `@else` after one attaches to nothing.
    @Test func anElseAfterAFillIsDangling() throws {
        #expect(
            try error("@fill(x) {}\n@else {}")
                == .danglingElse(position: SourcePosition(line: 2, column: 1, offset: 12))
        )
    }

    /// `Lexer` never emits a `@fill` without its block, nor leaves one open
    /// at the end of the stream; a hand-built stream gets a diagnostic.
    @Test func aHandBuiltUnclosedFillIsDiagnosed() throws {
        let at = SourcePosition(line: 2, column: 1, offset: 13)
        let name = RawSwift(source: "head", position: SourcePosition(line: 2, column: 7, offset: 19))
        #expect(
            try error(tokens: [Token(kind: .fill(name), position: at)])
                == .unclosedFill(name: "head", position: at)
        )
        #expect(
            try error(tokens: [
                Token(kind: .fill(name), position: at),
                Token(kind: .blockOpen, position: at),
                Token(kind: .text("x"), position: at),
            ]) == .unclosedFill(name: "head", position: at)
        )
        #expect(
            ParseError.unclosedFill(name: "head", position: at).message
                == "Unclosed '@fill(head)' block — expected '}'"
        )
    }

    @Test func anEmptyStreamParsesToAnEmptyTree() throws {
        #expect(try Parser(tokens: []).parse() == TemplateAST(nodes: []))
    }
}

/// The acceptance check: whole templates, not single constructs.
///
/// `layout-basic`, `component-children` and `layout-named-slot-filled` are
/// full goldens, pinned end to end by the golden harness. These tests
/// additionally assert the ADR 0004 and ADR 0009 trees their inputs must
/// produce by hand, so the shapes are checked
/// independently of the golden files — a golden refresh cannot silently move
/// them.
@Suite("Parser full syntax")
struct ParserFullSyntaxTests {
    private func parse(golden path: String) throws -> TemplateAST {
        let url = GoldenCorpus.goldens.appendingPathComponent(path)
        let source = try String(contentsOf: url, encoding: .utf8)
        return try Parser(tokens: Lexer(source: source).tokenize()).parse()
    }

    @Test("layout-basic/input.html — the page that declares a layout")
    func layoutBasicPage() throws {
        let ast = try parse(golden: "layout-basic/input.html")
        #expect(
            ast.nodes.map(\.structure) == [
                header([prop("post", "Post")]),
                text("\n"),
                layout("Layouts.Public(title: post.title)"),
                text("\n<article>\n  <h1 class=\"post-detail__title\">"),
                interpolation("post.title"),
                text("</h1>\n  "),
                directive(
                    .if,
                    "let subtitle = post.subtitle",
                    [
                        text("\n    <p class=\"post-detail__subtitle\">"),
                        interpolation("subtitle"),
                        text("</p>\n  "),
                    ]
                ),
                text("\n</article>\n"),
            ])
        // The nesting is the point: #6 wraps the body in a `Slot` closure, so
        // the conditional's body has to already be *inside* the conditional.
        #expect(ast.layout == "Layouts.Public(title: post.title)")
        #expect(ast.header?.map(\.label) == ["post"])
    }

    @Test("layout-basic/layouts/public.html — the layout that renders the slot")
    func layoutBasicLayout() throws {
        let ast = try parse(golden: "layout-basic/layouts/public.html")
        #expect(
            ast.nodes.map(\.structure) == [
                header([prop("title", "String"), prop("children", "Slot")]),
                text("\n<!DOCTYPE html>\n<html>\n  <head><title>"),
                interpolation("title"),
                text("</title></head>\n  <body><main class=\"site-main\">"),
                childrenNode,
                text("</main></body>\n</html>\n"),
            ])
        #expect(ast.header?.map(\.type) == ["String", "Slot"])
        #expect(ast.layout == nil)
    }

    @Test("component-children/input.html — a component call with children")
    func componentChildrenCall() throws {
        let ast = try parse(golden: "component-children/input.html")
        #expect(
            ast.nodes.map(\.structure) == [
                header([prop("posts", "[Post]")]),
                text("\n"),
                component(
                    "Card",
                    [attribute("title", .literal("Recent"))],
                    [
                        text("\n  "),
                        directive(
                            .for,
                            "post in posts",
                            [
                                text("\n    <p class=\"card__row\">"),
                                interpolation("post.title"),
                                text("</p>\n  "),
                            ]
                        ),
                        text("\n"),
                    ]
                ),
                text("\n"),
                component("Card", [attribute("title", .literal("Empty"))]),
                text("\n"),
            ])
    }

    @Test("component-children/components/card.html — the component that declares the slot")
    func componentChildrenDefinition() throws {
        let ast = try parse(golden: "component-children/components/card.html")
        #expect(
            ast.nodes.map(\.structure) == [
                header([prop("title", "String"), prop("children", "Slot")]),
                text("\n<section class=\"card\">\n  <h2 class=\"card__title\">"),
                interpolation("title"),
                text("</h2>\n  <div class=\"card__body\">"),
                childrenNode,
                text("</div>\n</section>\n"),
            ])
    }

    @Test("layout-named-slot-filled/input.html — a page filling two named slots, pinned by ADR 0009")
    func layoutNamedSlotFilledPage() throws {
        let ast = try parse(golden: "layout-named-slot-filled/input.html")
        #expect(
            ast.nodes.map(\.structure) == [
                header([prop("post", "Post")]),
                text("\n"),
                layout("Layouts.Page(title: post.title)"),
                text("\n"),
                fill(
                    "head",
                    [
                        text(#"\#n  <meta name="description" content="#),
                        interpolation("post.title"),
                        text(
                            #">\#n  <script type="application/ld+json">{"@type":"Article","headline":"static"}</script>\#n  <link rel="canonical" href="#
                        ),
                        interpolation("post.title"),
                        text(">\n"),
                    ]
                ),
                text("\n<!-- a comment may sit between fills -->\n"),
                fill(
                    "sidebar",
                    [
                        text(#"\#n  <p class="sidebar__title">"#),
                        interpolation("post.title"),
                        text("</p>\n"),
                    ]
                ),
                text(#"\#n<article>\#n  <h1 class="post-detail__title">"#),
                interpolation("post.title"),
                text("</h1>\n</article>\n"),
            ])
    }

    @Test(
        "layout-named-slot-filled/layouts/page.html — a layout rendering two named slots, pinned by ADR 0009")
    func layoutNamedSlotFilledLayout() throws {
        let ast = try parse(golden: "layout-named-slot-filled/layouts/page.html")
        #expect(
            ast.nodes.map(\.structure) == [
                header([
                    prop("title", "String"),
                    prop("head", "Slot?", optional: true),
                    prop("sidebar", "Slot?", optional: true),
                    prop("children", "Slot"),
                ]),
                text("\n<!DOCTYPE html>\n<html>\n  <head>\n    <title>"),
                interpolation("title"),
                text(
                    #"</title>\#n    <meta name="viewport" content="width=device-width,initial-scale=1">\#n    "#
                ),
                slot("head"),
                text("\n  </head>\n  <body>\n    "),
                directive(
                    .if,
                    "let sidebar",
                    [
                        text(#"\#n      <aside class="layout__sidebar">"#),
                        slot("sidebar"),
                        text("</aside>\n    "),
                    ]
                ),
                text(#"\#n    <main class="site-main">"#),
                childrenNode,
                text("</main>\n  </body>\n</html>\n"),
            ])
        #expect(ast.layout == nil)
    }
}

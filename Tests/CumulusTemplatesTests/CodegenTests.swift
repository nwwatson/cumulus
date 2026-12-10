import Testing

@testable import CumulusTemplates

/// Codegen (#4): one AST in, one Swift `Template` struct out.
@Suite("Template type names")
struct TemplateTypeNameTests {
    @Test(
        "a view path becomes an UpperCamelCase type name",
        arguments: [
            ("posts/show.html", "PostsShow"),
            ("admin/posts/index.html", "AdminPostsIndex"),
            ("components/comment_row.html", "CommentRow"),
            ("posts/show", "PostsShow"),
            ("directive-for", "DirectiveFor"),
            ("2fa/setup.html", "_2faSetup"),
            ("feed.rss.html", "FeedRss"),
            ("posts/RSS.html", "PostsRSS"),
            ("posts/commentRow.html", "PostsCommentRow"),
        ]
    )
    func derivesName(path: String, expected: String) throws {
        #expect(try TemplateTypeName.derive(fromViewPath: path).qualified == expected)
    }

    /// A component is invoked by its bare name (`<Card …>`), so only a leading
    /// `components/` segment is dropped — nowhere else, and not a file that
    /// merely starts with the word.
    @Test(
        "a leading components/ directory names the bare type",
        arguments: [
            ("components/card.html", "Card"),
            ("components/forms/field.html", "FormsField"),
            ("admin/components/x.html", "AdminComponentsX"),
            ("components.html", "Components"),
        ]
    )
    func componentDirectoryIsStripped(path: String, expected: String) throws {
        #expect(try TemplateTypeName.derive(fromViewPath: path).qualified == expected)
    }

    /// A layout is named in Swift (`@layout(Layouts.Public(…))`), so a leading
    /// `layouts/` segment names the rest of the path flat inside the `Layouts`
    /// namespace — only the first segment, and only that exact spelling.
    @Test(
        "a leading layouts/ directory names the type inside Layouts",
        arguments: [
            ("layouts/public.html", "Layouts.Public"),
            ("layouts/admin/base.html", "Layouts.AdminBase"),
            ("layouts/comment_row.html", "Layouts.CommentRow"),
            ("admin/layouts/x.html", "AdminLayoutsX"),
            ("layouts.html", "Layouts"),
            ("Layouts/public.html", "LayoutsPublic"),
            ("components/layouts/x.html", "LayoutsX"),
            ("layouts/components/x.html", "Layouts.ComponentsX"),
        ]
    )
    func layoutDirectoryNamesANamespacedType(path: String, expected: String) throws {
        #expect(try TemplateTypeName.derive(fromViewPath: path).qualified == expected)
    }

    @Test("a layouts/ path splits into the namespace and the bare name")
    func layoutNameCarriesItsNamespace() throws {
        let name = try TemplateTypeName.derive(fromViewPath: "layouts/public.html")
        #expect(name == TemplateTypeName(namespace: "Layouts", name: "Public"))
        #expect(try TemplateTypeName.derive(fromViewPath: "posts/show.html").namespace == nil)
    }

    /// ADR 0012 extends ADR 0007: the type is the view path minus its template
    /// extension, whichever of the four it is — and only the last one.
    @Test(
        "any template extension is dropped, and only the last one",
        arguments: [
            ("feeds/index.rss", "FeedsIndex"),
            ("robots/index.txt", "RobotsIndex"),
            ("sitemaps/index.xml", "SitemapsIndex"),
            ("posts/show.html", "PostsShow"),
            ("a/b.rss.html", "ABRss"),
            ("a/b.html.rss", "ABHtml"),
        ]
    )
    func templateExtensionIsDropped(path: String, expected: String) throws {
        #expect(try TemplateTypeName.derive(fromViewPath: path).qualified == expected)
    }

    /// Refusing a non-HTML layout is the compiler's job (`htmlOnlyDirectory`),
    /// not the name's: `derive` stays a pure function of the path.
    @Test("a non-HTML path under layouts/ still derives a Layouts name")
    func nonHTMLLayoutPathStillDerives() throws {
        #expect(try TemplateTypeName.derive(fromViewPath: "layouts/feed.xml").qualified == "Layouts.Feed")
        #expect(try TemplateTypeName.derive(fromViewPath: "components/card.txt").qualified == "Card")
    }

    @Test(
        "the format is read from the view path's last extension",
        arguments: [
            ("posts/show.html", TemplateFormat.html),
            ("feeds/index.rss", .rss),
            ("sitemaps/index.xml", .xml),
            ("robots/index.txt", .txt),
            ("a/b.rss.html", .html),
            ("posts/show", .html),
            ("notes.json", .html),
        ]
    )
    func formatFromViewPath(path: String, expected: TemplateFormat) {
        #expect(TemplateFormat(viewPath: path) == expected)
    }

    @Test("the format's derived properties")
    func formatProperties() {
        #expect(TemplateFormat.extensions == [".html", ".xml", ".rss", ".txt"])
        #expect(TemplateFormat.html.isHTML && !TemplateFormat.html.trimsDirectiveLines)
        #expect(TemplateFormat.allCases.filter(\.trimsDirectiveLines) == [.xml, .rss, .txt])
        #expect(TemplateFormat.allCases.filter(\.scansMarkup) == [.html, .xml, .rss])
        #expect(TemplateFormat.allCases.map(\.mediaType) == [nil, "xml", "rss", nil])
    }

    @Test("a layouts/ path with nothing nameable after the prefix is rejected")
    func rejectsUnnameableLayoutPath() {
        #expect(throws: CodegenError.unnameablePath(path: "layouts/.html")) {
            try TemplateTypeName.derive(fromViewPath: "layouts/.html")
        }
    }

    @Test("a path with nothing nameable in it is rejected")
    func rejectsUnnameablePath() {
        #expect(throws: CodegenError.unnameablePath(path: "///.html")) {
            try TemplateTypeName.derive(fromViewPath: "///.html")
        }
    }

    @Test("codegen errors are diagnostics like every other stage's")
    func errorsAreDiagnostics() {
        let position = Self.position
        let error: any TemplateDiagnostic = CodegenError.componentOutsideContent(
            name: "Card",
            position: position
        )
        #expect(error.position == position)
        #expect(error.message.hasPrefix("'<Card>'"))
        #expect(error.message.contains("element content"))
    }

    @Test(
        "the attribute-context errors are diagnostics too",
        arguments: [
            CodegenError.interpolationInsideTag(position: Self.position),
            CodegenError.partialUnquotedAttributeValue(position: Self.position),
            CodegenError.interpolationInAmbiguousContext(position: Self.position),
            CodegenError.interpolationAsElementName(position: Self.position),
            CodegenError.interpolationInComment(position: Self.position),
            CodegenError.interpolationInScript(position: Self.position),
            CodegenError.interpolationInTextElement(position: Self.position),
            CodegenError.interpolationInRawText(position: Self.position),
            CodegenError.undeclaredChildren(position: Self.position),
            CodegenError.childrenOutsideContent(position: Self.position),
            CodegenError.componentOutsideContent(name: "Card", position: Self.position),
            CodegenError.slotPassedAsAttribute(component: "Card", position: Self.position),
        ]
    )
    func attributeErrorsAreDiagnostics(error: CodegenError) {
        let diagnostic: any TemplateDiagnostic = error

        #expect(diagnostic.position == Self.position)
        #expect(!diagnostic.message.isEmpty)
        #expect(!diagnostic.message.hasSuffix("."))
    }

    @Test("an undeclared @children names the declaration it is missing")
    func undeclaredChildrenNamesTheDeclaration() {
        let message = CodegenError.undeclaredChildren(position: Self.position).message

        #expect(message.contains("'@children'"))
        #expect(message.contains("children: Slot"))
    }

    @Test("a @children outside element content says where it may sit, text elements included")
    func childrenOutsideContentNamesTheRegions() {
        let message = CodegenError.childrenOutsideContent(position: Self.position).message

        #expect(message.contains("'@children'"))
        #expect(message.contains("element content"))
        for region in ["attribute value", "comment", "<script>", "<title>", "<textarea>", "<style>"] {
            #expect(message.contains(region))
        }
    }

    static let position = SourcePosition(line: 4, column: 2, offset: 30)
}

@Suite("Codegen structure")
struct CodegenStructureTests {
    @Test("a headerless template emits a struct with no stored properties")
    func headerlessTemplate() throws {
        let swift = try emit(TemplateAST(nodes: []), typeName: "PlainHtml")

        #expect(!swift.contains("let "))
        #expect(swift.contains("import CumulusView\n"))
        #expect(swift.contains("struct PlainHtml: Template {\n"))
        #expect(swift.contains("func render(into buffer: inout HTMLBuffer, context: RenderContext) {"))
    }

    @Test("header props become let properties under a pragma carrying their line")
    func headerProps() throws {
        let ast = TemplateAST(nodes: [
            TemplateNode(
                kind: .header(props: [
                    TemplateProp(
                        label: "post",
                        type: "Post",
                        isOptional: false,
                        position: SourcePosition(line: 1, column: 11, offset: 10)
                    ),
                    TemplateProp(
                        label: "currentUser",
                        type: "User?",
                        isOptional: true,
                        position: SourcePosition(line: 2, column: 3, offset: 30)
                    ),
                ]),
                position: SourcePosition(line: 1, column: 1, offset: 0)
            )
        ])

        #expect(
            try emit(ast, typeName: "PostsShow").contains(
                """
                struct PostsShow: Template {
                #sourceLocation(file: "posts/show.html", line: 1)
                    let post: Post
                #sourceLocation(file: "posts/show.html", line: 2)
                    let currentUser: User?
                #sourceLocation()

                    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
                    }
                }
                """
            )
        )
    }

    @Test("the file is headed by its provenance and ends in exactly one newline")
    func fileFraming() throws {
        let swift = try emit(TemplateAST(nodes: []), typeName: "PlainHtml")

        #expect(
            swift.hasPrefix(
                """
                // Generated by CumulusTemplates from posts/show.html — do not edit.
                // swift-format-ignore-file
                import Foundation
                import CumulusData
                import CumulusView

                """
            )
        )
        #expect(swift.hasSuffix("}\n"))
        #expect(!swift.hasSuffix("}\n\n"))
    }

    @Test("a source path containing a quote or a backslash is escaped in the pragma")
    func escapesSourceFileInPragma() throws {
        let node = TemplateNode(
            kind: .interpolation(swift: "post.title"),
            position: SourcePosition(line: 1, column: 1, offset: 0)
        )
        let swift = try TemplateCodegen(
            ast: TemplateAST(nodes: [node]),
            typeName: TemplateTypeName(name: "Fixture"),
            sourceFile: #"odd"dir\show.html"#
        ).emit()

        #expect(swift.contains(##"#sourceLocation(file: "odd\"dir\\show.html", line: 1)"##))
    }

    /// The lexer keeps an interpolation's leading newlines, so the statement
    /// spans lines and swiftc counts `post.title` onto the line after the `{`.
    @Test("a multi-line interpolation spans generated lines under one pragma")
    func aMultiLineInterpolationSpansGeneratedLines() throws {
        let node = TemplateNode(
            kind: .interpolation(swift: "\npost.title"),
            position: SourcePosition(line: 3, column: 5, offset: 30)
        )
        let swift = try emit(TemplateAST(nodes: [node]), typeName: "PostsShow")

        #expect(
            swift.contains(
                """
                #sourceLocation(file: "posts/show.html", line: 3)
                        buffer.text(
                post.title)
                #sourceLocation()
                """
            )
        )
    }

    private func emit(_ ast: TemplateAST, typeName: String) throws -> String {
        try TemplateCodegen(
            ast: ast, typeName: TemplateTypeName(name: typeName), sourceFile: "posts/show.html"
        ).emit()
    }
}

/// The conformance, buffer and `mediaType` each format emits, and which
/// formats judge markup context (ADR 0012).
@Suite("Codegen formats")
struct CodegenFormatTests {
    private func codegen(_ source: String, _ format: TemplateFormat, typeName: String) throws
        -> TemplateCodegen
    {
        TemplateCodegen(
            ast: try Parser(tokens: Lexer(source: source, format: format).tokenize()).parse(),
            typeName: TemplateTypeName(name: typeName),
            sourceFile: "view.\(format.rawValue)",
            format: format
        )
    }

    /// `mediaType` is codegen's line, not the template's, so it sits before
    /// the first prop pragma and carries none.
    @Test("an .rss template is an XMLTemplate with an rss mediaType")
    func rssEmitsXMLTemplateWithRssMediaType() throws {
        let swift = try codegen(
            "@template(posts: [Post])\n<?xml version=\"1.0\"?>\n", .rss, typeName: "FeedsIndex"
        ).emit()

        #expect(
            swift.contains(
                """
                struct FeedsIndex: XMLTemplate {
                    static let mediaType: XMLMediaType = .rss
                #sourceLocation(file: "view.rss", line: 1)
                    let posts: [Post]
                #sourceLocation()

                    func render(into buffer: inout XMLBuffer, context: RenderContext) {
                        buffer.raw("<?xml version=\\"1.0\\"?>\\n")
                    }
                }
                """
            )
        )
    }

    @Test("an .xml template is an XMLTemplate with an xml mediaType")
    func xmlEmitsXMLTemplateWithXmlMediaType() throws {
        let swift = try codegen("<urlset/>", .xml, typeName: "SitemapsIndex").emit()

        #expect(
            swift.contains(
                """
                struct SitemapsIndex: XMLTemplate {
                    static let mediaType: XMLMediaType = .xml

                    func render(into buffer: inout XMLBuffer, context: RenderContext) {
                """
            )
        )
    }

    @Test("a .txt template is a TextTemplate with no mediaType")
    func txtEmitsTextTemplate() throws {
        let swift = try codegen("@template(a: Int)\nx", .txt, typeName: "RobotsIndex").emit()

        #expect(
            swift.contains(
                """
                struct RobotsIndex: TextTemplate {
                #sourceLocation(file: "view.txt", line: 1)
                    let a: Int
                #sourceLocation()

                    func render(into buffer: inout TextBuffer, context: RenderContext) {
                        buffer.raw("x")
                    }
                }
                """
            )
        )
        #expect(!swift.contains("mediaType"))
    }

    /// A `text/plain` body is not markup, so no interpolation is judged
    /// against a markup context or quoted; XML keeps the HTML rules.
    @Test("a .txt template never consults the markup context")
    func txtIgnoresMarkupContext() throws {
        let source = "@template(x: String)\na <b { x } <!-- { x } -->\n"
        let text = try codegen(source, .txt, typeName: "T").compile()
        let swift = try #require(text.swift)
        #expect(swift.contains("buffer.raw(\"a <b \")"))
        #expect(!swift.contains("\\\""))

        #expect(
            try codegen(source, .xml, typeName: "T").errors() == [
                .interpolationInsideTag(position: SourcePosition(line: 2, column: 6, offset: 26)),
                .interpolationInsideTag(position: SourcePosition(line: 2, column: 17, offset: 37)),
            ]
        )
    }

    /// ADR 0021's split is HTML-only: `XMLBuffer` has no `css`, and XML
    /// reads no element's content as RAWTEXT.
    @Test("an XML template keeps text for style and xmp content")
    func xmlKeepsTextInsideTextElements() throws {
        let swift = try codegen(
            "@template(a: String)\n<style>{ a }</style><xmp>{ a }</xmp>", .rss, typeName: "T"
        ).emit()

        #expect(swift.ranges(of: "buffer.text(a)").count == 2)
        #expect(!swift.contains("buffer.css"))
    }

    /// ADR 0038's split is HTML-only too: `XMLBuffer` has no `escaped`, so a
    /// compiler-quoted value, a quoted value and `<title>` content stay `text`
    /// in XML and RSS, and a `.txt` body is never judged at all.
    @Test(
        "a non-HTML template keeps text in text-only positions",
        arguments: [TemplateFormat.rss, .xml, .txt]
    )
    func nonHTMLKeepsTextInTextOnlyPositions(format: TemplateFormat) throws {
        let swift = try codegen(
            "@template(x: String, y: String, z: String)\n<a href={ x } title=\"{ y }\"><title>{ z }</title></a>",
            format,
            typeName: "T"
        ).emit()

        #expect(!swift.contains("buffer.escaped"))
        for name in ["x", "y", "z"] {
            #expect(swift.contains("buffer.text(\(name))"))
        }
    }

    @Test("an XML template quotes a whole unquoted attribute value as HTML does")
    func xmlKeepsAttributeQuoting() throws {
        let swift = try codegen("@template(x: String)\n<link href={ x }/>", .rss, typeName: "T").emit()

        #expect(swift.contains(#"buffer.raw("<link href=\"")"#))
        #expect(swift.contains("buffer.text(x)"))
        #expect(swift.contains(#"buffer.raw("\"/>")"#))
    }

    /// One HTML-only construct, the format it is written in, and every
    /// diagnostic the file gets — `line:col message` — in walk order. Each
    /// source ends in a second refusal (`@children`), which proves the walk
    /// records the first and keeps going.
    struct HTMLOnlyCase: Sendable, CustomTestStringConvertible {
        let source: String
        let format: TemplateFormat
        let expected: [String]

        var testDescription: String { "\(format.rawValue): \(source.split(separator: "\n")[0])" }
    }

    static let htmlOnlyCases: [HTMLOnlyCase] = [
        HTMLOnlyCase(
            source: "<Card title=\"x\" />\n@children",
            format: .rss,
            expected: [
                "1:1 '<Card>' is HTML-only — a .rss template cannot call a component; write the markup inline",
                "2:1 '@children' is HTML-only — a .rss template declares no slots",
            ]
        ),
        HTMLOnlyCase(
            source: "@layout(Layouts.Public(title: \"t\"))\n@children",
            format: .rss,
            expected: [
                "1:1 '@layout(…)' is HTML-only — a .rss template has no layout; write the whole document here",
                "2:1 '@children' is HTML-only — a .rss template declares no slots",
            ]
        ),
        HTMLOnlyCase(
            source: "@layout(Layouts.Public(title: \"t\"))\n@children",
            format: .txt,
            expected: [
                "1:1 '@layout(…)' is HTML-only — a .txt template has no layout; write the whole document here",
                "2:1 '@children' is HTML-only — a .txt template declares no slots",
            ]
        ),
        HTMLOnlyCase(
            source: "@children\n@children",
            format: .xml,
            expected: [
                "1:1 '@children' is HTML-only — a .xml template declares no slots",
                "2:1 '@children' is HTML-only — a .xml template declares no slots",
            ]
        ),
        HTMLOnlyCase(
            source: "@slot(head)\n@children",
            format: .txt,
            expected: [
                "1:1 '@slot(head)' is HTML-only — a .txt template declares no slots",
                "2:1 '@children' is HTML-only — a .txt template declares no slots",
            ]
        ),
        HTMLOnlyCase(
            source: "@slot(head)\n@children",
            format: .rss,
            expected: [
                "1:1 '@slot(head)' is HTML-only — a .rss template declares no slots",
                "2:1 '@children' is HTML-only — a .rss template declares no slots",
            ]
        ),
        HTMLOnlyCase(
            source: "@fill(head) { x }\n@children",
            format: .rss,
            expected: [
                "1:1 '@fill(head)' is HTML-only — a .rss template declares no slots",
                "2:1 '@children' is HTML-only — a .rss template declares no slots",
            ]
        ),
        HTMLOnlyCase(
            source: "@fill(head) { x }\n@children",
            format: .txt,
            expected: [
                "1:1 '@fill(head)' is HTML-only — a .txt template declares no slots",
                "2:1 '@children' is HTML-only — a .txt template declares no slots",
            ]
        ),
        HTMLOnlyCase(
            source: "@template(head: Slot?, children: Slot)\n@children",
            format: .rss,
            expected: [
                "1:11 'head: Slot?' is HTML-only — a .rss template declares no slots",
                "1:24 'children: Slot' is HTML-only — a .rss template declares no slots",
                "2:1 '@children' is HTML-only — a .rss template declares no slots",
            ]
        ),
        HTMLOnlyCase(
            source: "@template(head: Slot?, children: Slot)\n@children",
            format: .txt,
            expected: [
                "1:11 'head: Slot?' is HTML-only — a .txt template declares no slots",
                "1:24 'children: Slot' is HTML-only — a .txt template declares no slots",
                "2:1 '@children' is HTML-only — a .txt template declares no slots",
            ]
        ),
    ]

    @Test("an HTML-only construct is refused, once, and the walk goes on", arguments: htmlOnlyCases)
    func htmlOnlyConstructIsRefused(_ htmlOnly: HTMLOnlyCase) throws {
        let output = try codegen(htmlOnly.source, htmlOnly.format, typeName: "T").compile()

        #expect(output.swift == nil)
        #expect(output.errors.map { "\($0.position) \($0.message)" } == htmlOnly.expected)
        // A refused `children: Slot` or `head: Slot?` is not also an unused one.
        #expect(output.warnings.isEmpty)
    }

    /// In `.txt` a capitalised tag is text (the scanner is off), so there is
    /// no component to refuse.
    @Test("a .txt template's capitalised tag is text, not a refused component")
    func txtComponentTagIsText() throws {
        let swift = try codegen("<Card title=\"x\" />", .txt, typeName: "T").emit()
        #expect(swift.contains(#"buffer.raw("<Card title=\"x\" />")"#))
    }

    @Test("the HTML-only messages name each construct and format")
    func htmlOnlyMessages() {
        let position = SourcePosition(line: 1, column: 1, offset: 0)
        let component = CodegenError.htmlOnlyConstruct(
            construct: .component(name: "Card"), format: .xml, position: position)
        #expect(
            component.message
                == "'<Card>' is HTML-only — a .xml template cannot call a component; write the markup inline"
        )
        #expect(
            CodegenError.htmlOnlyDirectory(path: "components/x.rss", format: .rss).message
                == """
                'components/x.rss' is HTML-only territory — components and layouts are .html; move the \
                file out of components/
                """
        )
        #expect(
            CodegenError.htmlOnlyDirectory(path: "layouts/feed.txt", format: .txt).message
                == """
                'layouts/feed.txt' is HTML-only territory — components and layouts are .html; move the \
                file out of layouts/
                """
        )
        #expect(CodegenError.htmlOnlyDirectory(path: "layouts/feed.txt", format: .txt).position == position)
    }

    /// `<?` opens a bogus comment (ADR 0005), so the XML prolog is refused
    /// exactly as before; only the message grew to say so.
    @Test("an interpolation in the <?xml …?> prolog is refused, and the message names it")
    func prologInterpolationIsRefusedAsAComment() throws {
        let errors = try codegen(
            "@template(enc: String)\n<?xml version=\"1.0\" encoding=\"{ enc }\"?>", .xml, typeName: "T"
        ).errors()

        let brace = SourcePosition(line: 2, column: 31, offset: 53)
        #expect(errors == [.interpolationInComment(position: brace)])
        #expect(
            errors.first?.message == """
                An interpolation cannot sit inside a comment, a <!DOCTYPE>, a <![CDATA[ section, the <! \
                that opens one, or a <?…?> instruction such as <?xml …?> — a runtime value could complete \
                the closer together with the text after it, so move the interpolation outside or delete it
                """
        )
    }

    /// The tripwire beside the goldens: spelling `.html` out changes nothing.
    @Test("the HTML format is byte-identical to the default")
    func htmlFormatIsByteIdentical() throws {
        let source = try String(
            contentsOf: GoldenCorpus.goldens.appendingPathComponent("template-header/input.html"),
            encoding: .utf8
        )
        let expected = try String(
            contentsOf: GoldenCorpus.goldens.appendingPathComponent("template-header/expected.swift"),
            encoding: .utf8
        )
        let explicit = TemplateCodegen(
            ast: try Parser(tokens: Lexer(source: source, format: .html).tokenize()).parse(),
            typeName: TemplateTypeName(name: "TemplateHeader"),
            sourceFile: "template-header.html",
            format: .html
        ).compile()

        #expect(explicit.swift == expected)
        #expect(explicit.warnings.isEmpty)
    }
}

/// A template declaring `children: Slot` is a `Layout` (#6, ADR 0004).
@Suite("Codegen slot props")
struct CodegenSlotPropsTests {
    @Test("children becomes a defaulted var, and the struct conforms to Layout")
    func childrenIsADefaultedVar() throws {
        let swift = try emit([prop("title", "String", line: 1), prop("children", "Slot", line: 2)])

        #expect(
            swift.contains(
                """
                struct Page: Layout {
                #sourceLocation(file: "page.html", line: 1)
                    let title: String
                #sourceLocation(file: "page.html", line: 2)
                    var children: Slot = .empty
                #sourceLocation()

                    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
                """
            )
        )
    }

    /// So the memberwise init always ends in `children: Slot = .empty`, which
    /// a component call site in another file (#7) can rely on.
    @Test("children is emitted last wherever the header declares it, under its own pragma")
    func childrenIsHoistedLast() throws {
        let swift = try emit([
            prop("children", "Slot", line: 1),
            prop("title", "String", line: 2),
            prop("count", "Int", line: 3),
        ])

        #expect(
            swift.contains(
                """
                struct Page: Layout {
                #sourceLocation(file: "page.html", line: 2)
                    let title: String
                #sourceLocation(file: "page.html", line: 3)
                    let count: Int
                #sourceLocation(file: "page.html", line: 1)
                    var children: Slot = .empty
                #sourceLocation()
                """
            )
        )
    }

    @Test("a header without children emits only lets and conforms to Template")
    func headerWithoutChildrenIsATemplate() throws {
        let swift = try emit([prop("title", "String", line: 1)])

        #expect(swift.contains("struct Page: Template {\n"))
        #expect(!swift.contains("var "))
        #expect(!swift.contains("Layout"))
    }

    private func prop(_ label: String, _ type: String, line: Int) -> TemplateProp {
        TemplateProp(
            label: label,
            type: type,
            isOptional: false,
            position: SourcePosition(line: line, column: 11, offset: 10)
        )
    }

    private func emit(_ props: [TemplateProp]) throws -> String {
        let header = TemplateNode(
            kind: .header(props: props),
            position: SourcePosition(line: 1, column: 1, offset: 0)
        )
        return try TemplateCodegen(
            ast: TemplateAST(nodes: [header]),
            typeName: TemplateTypeName(name: "Page"),
            sourceFile: "page.html"
        ).emit()
    }
}

/// A `layouts/` template is declared inside CumulusView's `Layouts` namespace
/// (#47, ADR 0007): the struct is wrapped in `extension Layouts { … }`.
@Suite("Codegen namespace")
struct CodegenNamespaceTests {
    static let slotLayout: [TemplateNode] = [
        TemplateNode(
            kind: .header(props: [
                TemplateProp(
                    label: "title",
                    type: "String",
                    isOptional: false,
                    position: SourcePosition(line: 1, column: 11, offset: 10)
                ),
                TemplateProp(
                    label: "children",
                    type: "Slot",
                    isOptional: false,
                    position: SourcePosition(line: 1, column: 26, offset: 25)
                ),
            ]),
            position: SourcePosition(line: 1, column: 1, offset: 0)
        ),
        TemplateNode(kind: .text("<main>"), position: SourcePosition(line: 2, column: 1, offset: 40)),
        TemplateNode(kind: .children, position: SourcePosition(line: 2, column: 7, offset: 46)),
        TemplateNode(kind: .text("</main>"), position: SourcePosition(line: 2, column: 16, offset: 55)),
    ]

    @Test("a namespaced name wraps the struct in an extension, with pragmas left at column 0")
    func namespacedNameEmitsAnExtension() throws {
        let swift = try TemplateCodegen(
            ast: TemplateAST(nodes: Self.slotLayout),
            typeName: TemplateTypeName(namespace: "Layouts", name: "Public"),
            sourceFile: "layouts.public.html"
        ).emit()

        #expect(
            swift == """
                // Generated by CumulusTemplates from layouts.public.html — do not edit.
                // swift-format-ignore-file
                import Foundation
                import CumulusData
                import CumulusView

                extension Layouts {
                    struct Public: Layout {
                #sourceLocation(file: "layouts.public.html", line: 1)
                        let title: String
                #sourceLocation(file: "layouts.public.html", line: 1)
                        var children: Slot = .empty
                #sourceLocation()

                        func render(into buffer: inout HTMLBuffer, context: RenderContext) {
                            buffer.raw("<main>")
                #sourceLocation(file: "layouts.public.html", line: 2)
                            children.render(into: &buffer, context: context)
                #sourceLocation()
                            buffer.raw("</main>")
                        }
                    }
                }

                """
        )
    }

    /// Pinned against a literal, so a stray indent cannot slip into the flat
    /// path: every golden that is not a `layouts/` companion depends on it.
    @Test("a name with no namespace emits the flat struct, byte for byte")
    func flatNameEmitsNoExtension() throws {
        let swift = try TemplateCodegen(
            ast: TemplateAST(nodes: Self.slotLayout),
            typeName: TemplateTypeName(name: "LayoutsPublic"),
            sourceFile: "layouts.public.html"
        ).emit()

        #expect(
            swift == """
                // Generated by CumulusTemplates from layouts.public.html — do not edit.
                // swift-format-ignore-file
                import Foundation
                import CumulusData
                import CumulusView

                struct LayoutsPublic: Layout {
                #sourceLocation(file: "layouts.public.html", line: 1)
                    let title: String
                #sourceLocation(file: "layouts.public.html", line: 1)
                    var children: Slot = .empty
                #sourceLocation()

                    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
                        buffer.raw("<main>")
                #sourceLocation(file: "layouts.public.html", line: 2)
                        children.render(into: &buffer, context: context)
                #sourceLocation()
                        buffer.raw("</main>")
                    }
                }

                """
        )
    }

    /// Only the start of each emitted statement moves: the continuation lines
    /// of a multi-line expression are the developer's Swift, verbatim, and a
    /// multi-line string literal inside one depends on their indentation.
    @Test("the wrapper indents statements, not the continuation lines of a developer's expression")
    func wrapperLeavesExpressionContinuationsAlone() throws {
        let node = TemplateNode(
            kind: .interpolation(swift: "\npost.title"),
            position: SourcePosition(line: 3, column: 5, offset: 30)
        )
        let swift = try TemplateCodegen(
            ast: TemplateAST(nodes: [node]),
            typeName: TemplateTypeName(namespace: "Layouts", name: "Public"),
            sourceFile: "layouts.public.html"
        ).emit()

        #expect(
            swift.contains(
                """
                #sourceLocation(file: "layouts.public.html", line: 3)
                            buffer.text(
                post.title)
                #sourceLocation()
                """
            )
        )
    }
}

/// `@layout(expr)` wraps the whole body in the layout's slot (#6, ADR 0004).
@Suite("Codegen layouts")
struct CodegenLayoutTests {
    @Test("a layout is constructed from its expression, handed the body, then rendered")
    func layoutWrapsTheBody() throws {
        let swift = try emit([
            node(.layout(swift: "Layouts.Public(title: post.title)"), line: 2),
            node(.text("<article>"), line: 3),
            node(.interpolation(swift: "post.title"), line: 3),
            node(.text("</article>"), line: 3),
        ])

        #expect(
            swift.contains(
                """
                    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
                #sourceLocation(file: "page.html", line: 2)
                        var layout = Layouts.Public(title: post.title)
                #sourceLocation()
                        layout.children = Slot { buffer, context in
                            buffer.raw("<article>")
                #sourceLocation(file: "page.html", line: 3)
                            buffer.text(post.title)
                #sourceLocation()
                            buffer.raw("</article>")
                        }
                        layout.render(into: &buffer, context: context)
                    }
                }

                """
            )
        )
    }

    @Test("text on both sides of the header and the layout is one literal inside the slot")
    func textAroundTheLayoutCoalesces() throws {
        let swift = try emit([
            node(.text("<!-- page -->\n"), line: 1),
            node(.header(props: []), line: 2),
            node(.text("\n"), line: 2),
            node(.layout(swift: "Outer()"), line: 3),
            node(.text("\n<p>x</p>\n"), line: 3),
        ])

        #expect(
            swift.contains(
                """
                        layout.children = Slot { buffer, context in
                            buffer.raw("<!-- page -->\\n\\n\\n<p>x</p>\\n")
                        }
                """
            )
        )
        #expect(swift.split(separator: "\n").filter { $0.contains("buffer.raw(") }.count == 1)
    }

    @Test("a layout with no body hands it an empty closure")
    func emptyBody() throws {
        let swift = try emit([node(.layout(swift: "Outer()"), line: 1)])

        #expect(
            swift.contains(
                """
                        layout.children = Slot { buffer, context in
                        }
                        layout.render(into: &buffer, context: context)
                """
            )
        )
    }

    @Test("a template without @layout renders its body directly")
    func noLayoutRendersBare() throws {
        let swift = try emit([node(.text("<p>x</p>"), line: 1)])

        #expect(!swift.contains("layout"))
        #expect(!swift.contains("Slot"))
        #expect(
            swift.contains(
                """
                    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
                        buffer.raw("<p>x</p>")
                    }
                """
            )
        )
    }

    private func node(_ kind: NodeKind, line: Int) -> TemplateNode {
        TemplateNode(kind: kind, position: SourcePosition(line: line, column: 1, offset: 0))
    }

    private func emit(_ nodes: [TemplateNode]) throws -> String {
        try TemplateCodegen(
            ast: TemplateAST(nodes: nodes),
            typeName: TemplateTypeName(name: "Page"),
            sourceFile: "page.html"
        ).emit()
    }
}

/// `@children` renders the slot, and only where every path is in element
/// content (#6, ADR 0004).
@Suite("Codegen children")
struct CodegenChildrenTests {
    private static let position = SourcePosition(line: 3, column: 10, offset: 20)

    @Test("@children is one buffer-passing statement under a pragma pair")
    func emitsOneStatement() throws {
        let swift = try emit([.text("<main>"), .children, .text("</main>")])

        #expect(
            swift.contains(
                """
                        buffer.raw("<main>")
                #sourceLocation(file: "fixture.html", line: 3)
                        children.render(into: &buffer, context: context)
                #sourceLocation()
                        buffer.raw("</main>")
                """
            )
        )
    }

    @Test("@children twice renders the slot twice")
    func twiceEmitsTwoStatements() throws {
        let swift = try emit([.text("<header>"), .children, .text("</header><footer>"), .children])

        let renders = swift.split(separator: "\n").filter {
            $0 == "        children.render(into: &buffer, context: context)"
        }
        #expect(renders.count == 2)
    }

    @Test("@children inside an @if is emitted at the arm's indentation")
    func insideADirective() throws {
        let swift = try emit([directive(.if, "a", [.text("<p>"), .children, .text("</p>")])])

        #expect(swift.contains("\n            children.render(into: &buffer, context: context)\n"))
    }

    @Test("@children with no header at all is an undeclared slot")
    func undeclaredWithoutAHeader() {
        #expect(throws: CodegenError.undeclaredChildren(position: Self.position)) {
            try TemplateCodegen(
                ast: TemplateAST(nodes: [node(.text("<main>")), node(.children)]),
                typeName: TemplateTypeName(name: "Fixture"),
                sourceFile: "fixture.html"
            ).emit()
        }
    }

    @Test("@children with a header that does not declare children is an undeclared slot")
    func undeclaredWithAHeader() {
        let header = node(
            .header(props: [
                TemplateProp(label: "title", type: "String", isOptional: false, position: Self.position)
            ])
        )
        #expect(throws: CodegenError.undeclaredChildren(position: Self.position)) {
            try TemplateCodegen(
                ast: TemplateAST(nodes: [header, node(.text("<main>")), node(.children)]),
                typeName: TemplateTypeName(name: "Fixture"),
                sourceFile: "fixture.html"
            ).emit()
        }
    }

    @Test(
        "@children anywhere but element content is refused",
        arguments: [
            "<a title=\"",  // a quoted value, where an escaped { expr } is legal
            "<a title=x",
            "<a href=",
            "<div ",
            "<",
            "<!-- ",
            "<!",
            "<!DOCTYPE ",
            "<![CDATA[",
            "<script>",
            "<script><!-- x --></script><p>",
            // Text elements: the verdict there is plain, but a slot's markup
            // would render as the element's text.
            "<title>",
            "<textarea>",
            "<style>",
            "<noscript>",
            "<title>x</tit",
        ]
    )
    func refusedOutsideElementContent(prefix: String) {
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([.text(prefix), .children])
        }
    }

    @Test("@children after an @if with no @else that opens a quote is refused")
    func refusedAfterAnIfThatOpensAQuote() {
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([directive(.if, "x", [.text("<a title=\"")]), .children])
        }
    }

    @Test("@children after arms that leave the markup in different places is refused")
    func refusedAfterDisagreeingArms() {
        let chain = NodeKind.directive(
            keyword: .if,
            condition: "x",
            children: [node(.text("<a>"))],
            elseBranch: .elseBlock(children: [node(.text("<a title=\""))], position: Self.position)
        )
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([chain, .children])
        }
    }

    @Test("@children after @switch arms that leave the markup in different places is refused")
    func refusedAfterDisagreeingSwitchArms() throws {
        // `@case`/`@default` arms are each scanned from the state the
        // `@switch` was entered in and their exits are unioned, exactly as
        // `@if` arms are (ADR 0008). Swift's `switch` is exhaustive and the
        // parser admits nothing but arms, so there is no implicit empty arm
        // to join. The same pair is refused in both orders: a join that kept
        // only the first arm's exit would pass one and fail the other.
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([
                directive(
                    .switch,
                    "s",
                    [
                        directive(.case, ".published", [.text("<a title=\"")]),
                        directive(.default, "", [.text("<a>")]),
                    ]
                ),
                .children,
            ])
        }
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([
                directive(
                    .switch,
                    "s",
                    [
                        directive(.case, ".published", [.text("<a>")]),
                        directive(.default, "", [.text("<a title=\"")]),
                    ]
                ),
                .children,
            ])
        }

        let swift = try emit([
            directive(
                .switch,
                "s",
                [
                    directive(.case, ".published", [.text("<span class=\"badge\">Published</span>")]),
                    directive(.default, "", [.text("<em>Draft</em>")]),
                ]
            ),
            .children,
        ])
        #expect(swift.contains("children.render("))
    }

    @Test("@children after a loop that is not state-neutral is refused")
    func refusedAfterANonNeutralLoop() {
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([directive(.for, "i in xs", [.text("<b title=\"")]), .children])
        }
    }

    @Test("@children inside an @if arm opened in a quoted value is refused")
    func refusedInsideAnArmInAQuotedValue() {
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([.text("<a title=\""), directive(.if, "x", [.children]), .text("\">")])
        }
    }

    @Test(
        "@children where every path is back in element content compiles",
        arguments: ["<p>", "<!-- x -->", "<!-->", "<script>x</script>", "<svg><title>x</title></svg>"]
    )
    func acceptedInElementContent(prefix: String) throws {
        #expect(try emit([.text(prefix), .children]).contains("children.render("))
    }

    @Test("@children after arms that agree compiles")
    func acceptedAfterAgreeingArms() throws {
        let swift = try emit([directive(.if, "x", [.text("<p>a</p>")]), .children])
        #expect(swift.contains("children.render("))
    }

    @Test("@children after a state-neutral loop compiles")
    func acceptedAfterANeutralLoop() throws {
        let swift = try emit([directive(.for, "i in xs", [.text("<li>x</li>")]), .children])
        #expect(swift.contains("children.render("))
    }

    // Inside a loop body: iteration two enters the body in the state iteration
    // one left, so a `@children` that is in element text on the first pass is
    // refused when the body does not return there — as an interpolation is.

    @Test(
        "@children inside a loop body that is not state-neutral is refused",
        arguments: [(DirectiveKeyword.for, "x in xs"), (.while, "more")]
    )
    func refusedInsideANonNeutralLoopBody(keyword: DirectiveKeyword, condition: String) {
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([directive(keyword, condition, [.children, .text("<a title=\"")])])
        }
    }

    @Test("@children inside an @if inside a non-neutral loop body is refused")
    func refusedInsideANonNeutralLoopBodyNestedInAnIf() {
        let body = [directive(.if, "c", [.children, .text("<a title=\"")])]
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([directive(.for, "x in xs", body)])
        }
    }

    @Test("@children inside an @else arm inside a non-neutral loop body is refused")
    func refusedInsideANonNeutralLoopBodyNestedInAnElse() {
        let chain = NodeKind.directive(
            keyword: .if,
            condition: "c",
            children: [node(.text("<p>"))],
            elseBranch: .elseBlock(
                children: [node(.children), node(.text("<a title=\""))],
                position: Self.position
            )
        )
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([directive(.for, "x in xs", [chain])])
        }
    }

    @Test("the loop rule is about the body's exit, not the text around @children")
    func refusedInsideANonNeutralLoopBodyThatLeavesACommentOpen() {
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([directive(.for, "x in xs", [.text("<p>"), .children, .text("</p><!--")])])
        }
    }

    @Test("in a non-neutral loop body the first hazard in source order is reported")
    func firstHazardInSourceOrderWins() {
        // Both hazards sit in element text on the first pass, so neither is
        // refused by its own lexical check; only the loop rule decides.
        #expect(throws: CodegenError.interpolationInAmbiguousContext(position: Self.position)) {
            try emit([
                directive(
                    .for, "x in xs", [.interpolation(swift: "x"), .children, .text("<a title=\"")])
            ])
        }
        #expect(throws: CodegenError.childrenOutsideContent(position: Self.position)) {
            try emit([
                directive(
                    .for, "x in xs", [.children, .text("<a title=\""), .interpolation(swift: "x")])
            ])
        }
    }

    @Test("@children inside a state-neutral loop body compiles")
    func acceptedInsideANeutralLoopBody() throws {
        let swift = try emit([directive(.for, "x in xs", [.text("<li>"), .children, .text("</li>")])])
        #expect(swift.contains("\n            children.render("))
    }

    @Test("a neutral loop nested in a neutral loop keeps the outer body neutral")
    func nestedNeutralLoopInsideANeutralLoop() throws {
        let inner = directive(.for, "y in ys", [.text("<li>"), .children, .text("</li>")])
        let swift = try emit([directive(.for, "x in xs", [inner])])
        #expect(swift.contains("children.render("))
    }

    @Test("markup after @children is judged from the state before it")
    func contextCarriesAcrossChildren() throws {
        let swift = try emit([
            .text("<p>"), .children, .text("<a href="), .interpolation(swift: "x"), .text(">"),
        ])

        #expect(swift.contains(#"buffer.raw("<a href=\"")"#))
        #expect(swift.contains(#"buffer.raw("\">")"#))
    }

    private func directive(_ keyword: DirectiveKeyword, _ condition: String, _ children: [NodeKind])
        -> NodeKind
    {
        .directive(
            keyword: keyword,
            condition: condition,
            children: children.map { node($0) },
            elseBranch: nil
        )
    }

    private func node(_ kind: NodeKind) -> TemplateNode {
        TemplateNode(kind: kind, position: Self.position)
    }

    /// The nodes after a header declaring `children: Slot`.
    private func emit(_ kinds: [NodeKind]) throws -> String {
        let header = node(
            .header(props: [
                TemplateProp(label: "children", type: "Slot", isOptional: false, position: Self.position)
            ])
        )
        return try TemplateCodegen(
            ast: TemplateAST(nodes: [header] + kinds.map { node($0) }),
            typeName: TemplateTypeName(name: "Fixture"),
            sourceFile: "fixture.html"
        ).emit()
    }
}

/// The zero-occurrence warning (#6, ADR 0004): a value, not a thrown error.
@Suite("Codegen warnings")
struct CodegenWarningTests {
    private static let propPosition = SourcePosition(line: 1, column: 25, offset: 24)
    private static let position = SourcePosition(line: 3, column: 1, offset: 40)

    @Test("a declared slot that is never rendered warns at its declaration")
    func unusedChildrenWarns() {
        let warnings = codegen([.text("<main></main>")]).warnings()

        #expect(warnings == [.unusedChildren(position: Self.propPosition)])
        #expect(warnings.first?.position == Self.propPosition)
        #expect(warnings.first?.message.contains("children: Slot") == true)
        #expect(warnings.first?.message.contains("'@children'") == true)
    }

    @Test("a slot rendered at top level does not warn")
    func usedAtTopLevel() {
        #expect(codegen([.text("<main>"), .children]).warnings().isEmpty)
    }

    @Test("a slot rendered twice does not warn")
    func usedTwice() {
        #expect(codegen([.children, .children]).warnings().isEmpty)
    }

    @Test("a slot rendered only inside an @else arm does not warn")
    func usedInsideAnElseArm() {
        let chain = NodeKind.directive(
            keyword: .if,
            condition: "x",
            children: [node(.text("<p>none</p>"))],
            elseBranch: .elseBlock(children: [node(.children)], position: Self.position)
        )
        #expect(codegen([chain]).warnings().isEmpty)
    }

    @Test("a slot rendered only inside a @switch case does not warn")
    func usedInsideASwitchCase() {
        let arm = node(
            .directive(keyword: .case, condition: ".a", children: [node(.children)], elseBranch: nil)
        )
        let switchNode = NodeKind.directive(
            keyword: .switch,
            condition: "x",
            children: [arm],
            elseBranch: nil
        )
        #expect(codegen([switchNode]).warnings().isEmpty)
    }

    @Test("a template that declares no slot does not warn, even with @children in it")
    func undeclaredDoesNotWarn() {
        let codegen = TemplateCodegen(
            ast: TemplateAST(nodes: [node(.text("<main>")), node(.children)]),
            typeName: TemplateTypeName(name: "Fixture"),
            sourceFile: "fixture.html"
        )
        #expect(codegen.warnings().isEmpty)
    }

    private func node(_ kind: NodeKind) -> TemplateNode {
        TemplateNode(kind: kind, position: Self.position)
    }

    /// A template whose header declares `title: String, children: Slot`.
    private func codegen(_ kinds: [NodeKind]) -> TemplateCodegen {
        let header = TemplateNode(
            kind: .header(props: [
                TemplateProp(
                    label: "title",
                    type: "String",
                    isOptional: false,
                    position: SourcePosition(line: 1, column: 11, offset: 10)
                ),
                TemplateProp(label: "children", type: "Slot", isOptional: false, position: Self.propPosition),
            ]),
            position: SourcePosition(line: 1, column: 1, offset: 0)
        )
        return TemplateCodegen(
            ast: TemplateAST(nodes: [header] + kinds.map { node($0) }),
            typeName: TemplateTypeName(name: "Fixture"),
            sourceFile: "fixture.html"
        )
    }
}

@Suite("Codegen text")
struct CodegenTextTests {
    @Test(
        "text is encoded as a single-line Swift string literal",
        arguments: [
            (#"say "hi""#, #"say \"hi\""#),
            (#"a\b"#, #"a\\b"#),
            ("line\nnext", #"line\nnext"#),
            ("a\tb", #"a\tb"#),
            ("a\rb", #"a\rb"#),
            ("a\u{0}b", #"a\0b"#),
            ("a\u{1}b", #"a\u{01}b"#),
            (#"\("#, #"\\("#),
            ("résumé 😀", "résumé 😀"),
            (##"a"#b"##, ##"a\"#b"##),
        ]
    )
    func encodesLiteral(text: String, encoded: String) throws {
        #expect(try emit([.text(text)]).contains("        buffer.raw(\"\(encoded)\")\n"))
    }

    @Test("adjacent text nodes coalesce into one literal append")
    func coalescesAdjacentText() throws {
        let swift = try emit([.text("<p>"), .text("hi"), .text("</p>")])

        #expect(swift.contains("        buffer.raw(\"<p>hi</p>\")\n"))
        #expect(appendCount(in: swift) == 1)
    }

    @Test("a header between two text nodes does not break coalescing")
    func coalescesAcrossHeader() throws {
        let swift = try emit([.text("<!DOCTYPE html>\n"), .header(props: []), .text("<title>")])

        #expect(swift.contains(#"        buffer.raw("<!DOCTYPE html>\n<title>")"#))
        #expect(appendCount(in: swift) == 1)
    }

    @Test("DEL is escaped — swiftc rejects an unprintable ASCII scalar in a literal")
    func escapesDelete() throws {
        let swift = try emit([.text("a\u{7F}b")])

        #expect(swift.contains(#"        buffer.raw("a\u{7F}b")"#))
        #expect(!swift.unicodeScalars.contains("\u{7F}"))
    }

    @Test("an empty text node emits nothing")
    func skipsEmptyText() throws {
        #expect(try !emit([.text("")]).contains("buffer.raw("))
    }

    /// How many `buffer.raw` statements the file holds — coalescing is
    /// counted, not just spelled.
    private func appendCount(in swift: String) -> Int {
        swift.split(separator: "\n").filter { $0.contains("buffer.raw(") }.count
    }

    private func emit(_ kinds: [NodeKind]) throws -> String {
        let nodes = kinds.map {
            TemplateNode(kind: $0, position: SourcePosition(line: 1, column: 1, offset: 0))
        }
        return try TemplateCodegen(
            ast: TemplateAST(nodes: nodes),
            typeName: TemplateTypeName(name: "Fixture"),
            sourceFile: "fixture.html"
        ).emit()
    }
}

@Suite("Codegen directives")
struct CodegenDirectiveTests {
    @Test("an interpolation is an escaped append under a pragma pair")
    func interpolation() throws {
        let node = TemplateNode(
            kind: .interpolation(swift: "post.title"),
            position: SourcePosition(line: 7, column: 5, offset: 40)
        )

        #expect(
            try emit([node]).contains(
                """
                #sourceLocation(file: "fixture.html", line: 7)
                        buffer.text(post.title)
                #sourceLocation()
                """
            )
        )
    }

    @Test(
        "a control-flow directive is its keyword, its clause verbatim, and a block",
        arguments: [
            (DirectiveKeyword.if, "let user = currentUser", "if let user = currentUser {"),
            (.for, "tag in post.tags where tag.visible", "for tag in post.tags where tag.visible {"),
            (.while, "index < 3", "while index < 3 {"),
        ]
    )
    func directiveOpeners(
        keyword: DirectiveKeyword,
        condition: String,
        opener: String
    ) throws {
        let node = directive(keyword, condition, children: [])

        #expect(
            try emit([node]).contains(
                """
                #sourceLocation(file: "fixture.html", line: 3)
                        \(opener)
                #sourceLocation()
                        }
                """
            )
        )
    }

    @Test("an if/else-if/else chain closes each arm on the arm's own line")
    func elseChain() throws {
        let node = TemplateNode(
            kind: .directive(
                keyword: .if,
                condition: "a",
                children: [text("A")],
                elseBranch: .elseIf(
                    condition: "b",
                    children: [text("B")],
                    next: .elseBlock(
                        children: [text("C")],
                        position: SourcePosition(line: 6, column: 3, offset: 20)
                    ),
                    position: SourcePosition(line: 4, column: 3, offset: 10)
                )
            ),
            position: SourcePosition(line: 3, column: 1, offset: 0)
        )

        #expect(
            try emit([node]).contains(
                """
                #sourceLocation(file: "fixture.html", line: 3)
                        if a {
                #sourceLocation()
                            buffer.raw("A")
                #sourceLocation(file: "fixture.html", line: 4)
                        } else if b {
                #sourceLocation()
                            buffer.raw("B")
                #sourceLocation(file: "fixture.html", line: 6)
                        } else {
                #sourceLocation()
                            buffer.raw("C")
                        }
                """
            )
        )
    }

    @Test("a switch emits its arms as case labels, with no braces of their own")
    func switchArms() throws {
        let node = directive(
            .switch,
            "status",
            children: [
                directive(.case, ".draft", children: [text("draft")]),
                directive(.default, "", children: []),
            ]
        )

        #expect(
            try emit([node]).contains(
                """
                #sourceLocation(file: "fixture.html", line: 3)
                        switch status {
                            case .draft:
                #sourceLocation()
                                buffer.raw("draft")
                #sourceLocation(file: "fixture.html", line: 3)
                            default:
                #sourceLocation()
                                break
                        }
                """
            )
        )
    }

    @Test("a switch opens with no reset — a switch body holds only case labels")
    func switchOpener() throws {
        let node = directive(.switch, "status", children: [])

        #expect(
            try emit([node]).contains(
                """
                #sourceLocation(file: "fixture.html", line: 3)
                        switch status {
                        }
                """
            )
        )
    }

    @Test("a case that renders something needs no break")
    func nonEmptyCaseHasNoBreak() throws {
        let node = directive(
            .switch,
            "status",
            children: [directive(.case, ".draft", children: [text("draft")])]
        )

        #expect(try !emit([node]).contains("break"))
    }

    @Test("nesting indents by one level per block")
    func nestedDirectives() throws {
        let node = directive(
            .if,
            "a",
            children: [directive(.for, "tag in tags", children: [text("x")])]
        )

        #expect(
            try emit([node]).contains(
                """
                        if a {
                #sourceLocation()
                #sourceLocation(file: "fixture.html", line: 3)
                            for tag in tags {
                #sourceLocation()
                                buffer.raw("x")
                            }
                        }
                """
            )
        )
    }

    private func text(_ value: String) -> TemplateNode {
        TemplateNode(kind: .text(value), position: SourcePosition(line: 3, column: 1, offset: 0))
    }

    private func directive(
        _ keyword: DirectiveKeyword,
        _ condition: String,
        children: [TemplateNode]
    ) -> TemplateNode {
        TemplateNode(
            kind: .directive(
                keyword: keyword,
                condition: condition,
                children: children,
                elseBranch: nil
            ),
            position: SourcePosition(line: 3, column: 1, offset: 0)
        )
    }

    private func emit(_ nodes: [TemplateNode]) throws -> String {
        try TemplateCodegen(
            ast: TemplateAST(nodes: nodes),
            typeName: TemplateTypeName(name: "Fixture"),
            sourceFile: "fixture.html"
        ).emit()
    }
}

/// A capitalized tag is a call on the component's generated struct, its body a
/// `Slot` closure (#7, ADR 0004). Codegen checks placement and the one reserved
/// attribute; names, labels and types are Swift's to check.
@Suite("Codegen components")
struct CodegenComponentTests {
    private static let position = SourcePosition(line: 5, column: 1, offset: 40)
    private static let attributePosition = SourcePosition(line: 5, column: 7, offset: 46)

    @Test("a childless call is one statement under a pragma pair")
    func childlessCallIsOneStatement() throws {
        let swift = try emit([card([literal("title", "x"), expression("limit", "3")])])

        #expect(
            swift.contains(
                """
                #sourceLocation(file: "fixture.html", line: 5)
                        Card(title: "x", limit: 3).render(into: &buffer, context: context)
                #sourceLocation()
                """
            )
        )
    }

    @Test("a call with no attributes emits empty parentheses")
    func noAttributesEmitsEmptyParens() throws {
        let swift = try emit([.component(name: "Divider", attributes: [], children: [])])

        #expect(swift.contains("\n        Divider().render(into: &buffer, context: context)\n"))
    }

    @Test(
        "a literal attribute is encoded as a Swift string literal, entities untouched",
        arguments: [
            (#"He said "hi" \ done"#, #""He said \"hi\" \\ done""#),
            ("a\nb", #""a\nb""#),
            ("A &amp; B", #""A &amp; B""#),
        ]
    )
    func literalIsEncoded(text: String, encoded: String) throws {
        let swift = try emit([card([literal("title", text)])])

        #expect(swift.contains("Card(title: \(encoded)).render(into: &buffer, context: context)"))
    }

    @Test("children become a trailing Slot argument whose closure holds the body")
    func childrenBecomeATrailingSlotArgument() throws {
        let swift = try emit([card([literal("title", "x")], [.text("<p>x</p>")])])

        #expect(
            swift.contains(
                """
                #sourceLocation(file: "fixture.html", line: 5)
                        Card(title: "x", children: Slot { buffer, context in
                #sourceLocation()
                            buffer.raw("<p>x</p>")
                        }).render(into: &buffer, context: context)
                """
            )
        )
        #expect(
            try emit([card([], [.text("<p>x</p>")])]).contains(
                "        Card(children: Slot { buffer, context in\n"))
    }

    /// `<Divider>\n</Divider>` must reach swiftc as a `children:` argument, so a
    /// slotless component's "extra argument" error fires.
    @Test("a whitespace-only body is still children")
    func whitespaceOnlyBodyIsStillChildren() throws {
        let swift = try emit([card([], [.text("\n")])])

        #expect(swift.contains("Card(children: Slot { buffer, context in"))
        #expect(swift.contains(#"            buffer.raw("\n")"#))
    }

    @Test("the body is walked one indent deeper, and a nested call's body one more")
    func bodyIsWalkedAtOneMoreIndent() throws {
        let badge = NodeKind.component(name: "Badge", attributes: [], children: [node(.text("<b>"))])
        let swift = try emit([card([], [.interpolation(swift: "x"), badge])])

        #expect(
            swift.contains(
                """
                        Card(children: Slot { buffer, context in
                #sourceLocation()
                #sourceLocation(file: "fixture.html", line: 5)
                            buffer.text(x)
                #sourceLocation()
                #sourceLocation(file: "fixture.html", line: 5)
                            Badge(children: Slot { buffer, context in
                #sourceLocation()
                                buffer.raw("<b>")
                            }).render(into: &buffer, context: context)
                        }).render(into: &buffer, context: context)
                """
            )
        )
    }

    @Test("text around a call is two runs with the call between them")
    func textAroundACallIsTwoRuns() throws {
        let swift = try emit([.text("<a>"), card([]), .text("</a>")])

        #expect(
            swift.contains(
                """
                        buffer.raw("<a>")
                #sourceLocation(file: "fixture.html", line: 5)
                        Card().render(into: &buffer, context: context)
                #sourceLocation()
                        buffer.raw("</a>")
                """
            )
        )
    }

    @Test("children passed as an attribute is refused at the attribute")
    func childrenAttributeIsRefused() {
        let attribute = ComponentAttribute(
            name: "children",
            value: .expression("body"),
            position: Self.attributePosition
        )
        let expected = CodegenError.slotPassedAsAttribute(component: "Card", position: Self.attributePosition)

        #expect(codegen([card([literal("title", "x"), attribute])]).errors() == [expected])
        #expect(codegen([card([attribute], [.text("<p>x</p>")])]).errors() == [expected])
    }

    @Test(
        "a component anywhere but element content is refused",
        arguments: [
            "<a title=\"",
            "<a title=x",
            "<a href=",
            "<div ",
            "<",
            "<!-- ",
            "<!DOCTYPE ",
            "<script>",
            "<script><!-- x --></script><p>",
            "<title>",
            "<textarea>",
            "<style>",
            "<noscript>",
            "<title>x</tit",
        ]
    )
    func refusedOutsideElementContent(preceding: String) {
        #expect(codegen([.text(preceding), card([])]).errors() == [refusal])
    }

    @Test("a component after an @if with no @else that opens a quote is refused")
    func refusedAfterAnIfThatOpensAQuote() {
        #expect(codegen([directive(.if, "x", [.text("<a title=\"")]), card([])]).errors() == [refusal])
    }

    @Test("a component after arms that leave the markup in different places is refused")
    func refusedAfterDisagreeingArms() {
        let chain = NodeKind.directive(
            keyword: .if,
            condition: "x",
            children: [node(.text("<a>"))],
            elseBranch: .elseBlock(children: [node(.text("<a title=\""))], position: Self.position)
        )
        #expect(codegen([chain, card([])]).errors() == [refusal])
    }

    @Test("a component after @switch arms that leave the markup in different places is refused")
    func refusedAfterDisagreeingSwitchArms() throws {
        // `@case`/`@default` arms are each scanned from the state the
        // `@switch` was entered in and their exits are unioned, exactly as
        // `@if` arms are (ADR 0008); the component then asks the same
        // question `@children` does of the joined state. The same pair is
        // refused in both orders: a join that kept only the first arm's
        // exit would pass one and fail the other.
        let quotedFirst = directive(
            .switch,
            "s",
            [
                directive(.case, ".published", [.text("<a title=\"")]),
                directive(.default, "", [.text("<a>")]),
            ]
        )
        #expect(codegen([quotedFirst, card([])]).errors() == [refusal])

        let textFirst = directive(
            .switch,
            "s",
            [
                directive(.case, ".published", [.text("<a>")]),
                directive(.default, "", [.text("<a title=\"")]),
            ]
        )
        #expect(codegen([textFirst, card([])]).errors() == [refusal])

        let agreeing = directive(
            .switch,
            "s",
            [
                directive(.case, ".published", [.text("<span class=\"badge\">Published</span>")]),
                directive(.default, "", [.text("<em>Draft</em>")]),
            ]
        )
        #expect(try emit([agreeing, card([])]).contains("Card().render("))
    }

    @Test("a component inside an @if arm opened in a quoted value is refused")
    func refusedInsideAnArmInAQuotedValue() {
        let nodes: [NodeKind] = [.text("<a title=\""), directive(.if, "x", [card([])]), .text("\">")]
        #expect(codegen(nodes).errors() == [refusal])
    }

    @Test(
        "a component where every path is in element text compiles",
        arguments: ["<p>", "<!-- x -->", "<script>x</script>", "<svg><title>x</title></svg>"]
    )
    func acceptedWhereEveryPathIsText(preceding: String) throws {
        #expect(try emit([.text(preceding), card([])]).contains("Card().render("))
    }

    @Test("a component after agreeing arms or a neutral loop compiles")
    func acceptedAfterAgreeingArmsAndNeutralLoops() throws {
        #expect(try emit([directive(.if, "x", [.text("<p>a</p>")]), card([])]).contains("Card().render("))
        #expect(
            try emit([directive(.for, "i in xs", [.text("<li>x</li>")]), card([])]).contains("Card().render(")
        )
    }

    @Test("markup after a component is judged from the state before it")
    func contextIsCarriedAcrossTheNode() throws {
        let swift = try emit([
            .text("<p>"), card([]), .text("<a href="), .interpolation(swift: "x"), .text(">"),
        ])

        #expect(swift.contains(#"buffer.raw("<a href=\"")"#))
        #expect(swift.contains(#"buffer.raw("\">")"#))
    }

    @Test("the body is scanned from element text, and its refusals are reported")
    func bodyIsScannedFromElementText() throws {
        let swift = try emit([
            .text("<p>"), card([], [.text("<a href="), .interpolation(swift: "x"), .text(">")]),
        ])
        #expect(swift.contains(#"            buffer.raw("<a href=\"")"#))

        #expect(
            codegen([card([], [.text("<!-- "), .interpolation(swift: "x")])]).errors() == [
                .interpolationInComment(position: Self.position)
            ]
        )
    }

    @Test("the body's exit state does not leak to the caller")
    func bodyExitDoesNotLeakToTheCaller() throws {
        let swift = try emit([
            .text("<p>"), card([], [.text("<a title=\"")]),
            .text("<b href="), .interpolation(swift: "y"), .text(">"),
        ])

        #expect(swift.contains(#"buffer.raw("<b href=\"")"#))
        #expect(swift.contains("buffer.escaped(y)"))
    }

    @Test("@children inside a component body renders the enclosing template's slot")
    func childrenInsideAComponentBodyRendersTheEnclosingSlot() throws {
        let codegen = codegen([card([], [.children])], declaringChildren: true)
        let swift = try codegen.emit()

        #expect(
            swift.contains(
                """
                        Card(children: Slot { buffer, context in
                #sourceLocation()
                #sourceLocation(file: "fixture.html", line: 5)
                            children.render(into: &buffer, context: context)
                #sourceLocation()
                        }).render(into: &buffer, context: context)
                """
            )
        )
        #expect(codegen.warnings().isEmpty)
    }

    // MARK: Loops

    @Test(
        "a component inside a loop body that is not state-neutral is refused",
        arguments: [(DirectiveKeyword.for, "x in xs"), (.while, "more")]
    )
    func refusedInsideANonNeutralLoopBody(keyword: DirectiveKeyword, condition: String) {
        let nodes = [directive(keyword, condition, [card([]), .text("<a title=\"")])]
        #expect(codegen(nodes).errors() == [refusal])
    }

    /// The body is scanned from a fresh context on every iteration, so an
    /// interpolation inside it is not part of the outer loop's closure.
    @Test("a hazard inside a component body is not the enclosing loop's hazard")
    func hazardInsideTheComponentBodyIsNotTheLoopsHazard() {
        let nodes = [
            directive(.for, "x in xs", [card([], [.interpolation(swift: "x")]), .text("<a title=\"")])
        ]
        #expect(codegen(nodes).errors() == [refusal])
    }

    /// The component after the open quote is refused by its own placement
    /// check while the body is walked; the loop rule then reports the first
    /// hazard in source order, the interpolation, not the component.
    @Test("in a non-neutral loop body the first hazard in source order is reported")
    func firstHazardInSourceOrderWins() {
        let nodes = [
            directive(.for, "x in xs", [.interpolation(swift: "x"), .text("<a title=\""), card([])])
        ]
        #expect(
            codegen(nodes).errors() == [
                refusal, .interpolationInAmbiguousContext(position: Self.position),
            ]
        )
    }

    @Test("a component inside a state-neutral loop body compiles at the loop's indent")
    func acceptedInsideANeutralLoopBody() throws {
        let swift = try emit([directive(.for, "x in xs", [.text("<li>"), card([]), .text("</li>")])])
        #expect(swift.contains("\n            Card().render(into: &buffer, context: context)\n"))
    }

    // MARK: Helpers

    private var refusal: CodegenError {
        .componentOutsideContent(name: "Card", position: Self.position)
    }

    private func card(_ attributes: [ComponentAttribute], _ children: [NodeKind] = []) -> NodeKind {
        .component(name: "Card", attributes: attributes, children: children.map { node($0) })
    }

    private func literal(_ name: String, _ value: String) -> ComponentAttribute {
        ComponentAttribute(name: name, value: .literal(value), position: Self.attributePosition)
    }

    private func expression(_ name: String, _ swift: String) -> ComponentAttribute {
        ComponentAttribute(name: name, value: .expression(swift), position: Self.attributePosition)
    }

    private func directive(_ keyword: DirectiveKeyword, _ condition: String, _ children: [NodeKind])
        -> NodeKind
    {
        .directive(
            keyword: keyword,
            condition: condition,
            children: children.map { node($0) },
            elseBranch: nil
        )
    }

    private func node(_ kind: NodeKind) -> TemplateNode {
        TemplateNode(kind: kind, position: Self.position)
    }

    private func codegen(_ kinds: [NodeKind], declaringChildren: Bool = false) -> TemplateCodegen {
        let header = node(
            .header(props: [
                TemplateProp(label: "children", type: "Slot", isOptional: false, position: Self.position)
            ])
        )
        return TemplateCodegen(
            ast: TemplateAST(nodes: (declaringChildren ? [header] : []) + kinds.map { node($0) }),
            typeName: TemplateTypeName(name: "Fixture"),
            sourceFile: "fixture.html"
        )
    }

    private func emit(_ kinds: [NodeKind]) throws -> String {
        try codegen(kinds).emit()
    }
}

/// The attribute-value half of the escaping policy (#5): the escaper's five
/// entities are enough inside quotes, so codegen supplies the quotes an
/// unquoted `name={ expr }` is missing, and refuses every interpolation
/// inside a tag that quoting cannot make whole.
@Suite("Codegen attribute context")
struct CodegenAttributeContextTests {
    private static let position = SourcePosition(line: 3, column: 10, offset: 20)

    @Test("an unquoted attribute value is wrapped in the quotes it lacks")
    func unquotedAttributeIsQuoted() throws {
        let swift = try emit([.text("<a href="), .interpolation(swift: "x"), .text(">")])

        #expect(
            swift.contains(
                """
                        buffer.raw("<a href=\\"")
                #sourceLocation(file: "fixture.html", line: 3)
                        buffer.escaped(x)
                #sourceLocation()
                        buffer.raw("\\">")
                """
            )
        )
        #expect(appendCount(in: swift) == 2)
    }

    @Test("whitespace between the equals sign and the value is kept")
    func whitespaceAfterEqualsIsKept() throws {
        let swift = try emit([.text("<a href= "), .interpolation(swift: "x"), .text(">")])

        #expect(swift.contains(#"buffer.raw("<a href= \"")"#))
    }

    @Test("a quote opened inside a block is closed inside that block")
    func closingQuoteFlushesAloneAtBlockEnd() throws {
        let swift = try emit([
            .text("<a"),
            .directive(
                keyword: .if,
                condition: "a",
                children: [
                    node(.text(" href=")),
                    node(.interpolation(swift: "y")),
                ],
                elseBranch: nil
            ),
            .text(">"),
        ])

        #expect(
            swift.contains(
                """
                            buffer.escaped(y)
                #sourceLocation()
                            buffer.raw("\\"")
                        }
                """
            )
        )
    }

    @Test("a quoted attribute value is emitted exactly as it was before")
    func quotedAttributeIsUntouched() throws {
        let swift = try emit([.text("<a href=\""), .interpolation(swift: "x"), .text("\">")])

        #expect(swift.contains(#"buffer.raw("<a href=\"")"#))
        #expect(swift.contains(#"buffer.raw("\">")"#))
        #expect(appendCount(in: swift) == 2)
    }

    @Test("an interpolation in element text is emitted exactly as it was before")
    func textInterpolationIsUntouched() throws {
        let swift = try emit([.text("<h1>"), .interpolation(swift: "post.title"), .text("</h1>")])

        #expect(swift.contains(#"buffer.raw("<h1>")"#))
        #expect(swift.contains("buffer.text(post.title)"))
        #expect(swift.contains(#"buffer.raw("</h1>")"#))
    }

    @Test("an interpolation in attribute-name position is refused")
    func interpolationInAttributeNamePositionIsRejected() {
        #expect(throws: CodegenError.interpolationInsideTag(position: Self.position)) {
            try emit([.text("<div "), .interpolation(swift: "attrs")])
        }
    }

    @Test("an interpolation that continues an unquoted value is refused")
    func interpolationInPartialUnquotedValueIsRejected() {
        #expect(throws: CodegenError.interpolationInsideTag(position: Self.position)) {
            try emit([.text("<a href=/t/"), .interpolation(swift: "slug")])
        }
    }

    @Test("an auto-quoted value followed by more of the same value is refused")
    func unquotedValueFollowedByTextIsRejected() {
        #expect(throws: CodegenError.partialUnquotedAttributeValue(position: Self.position)) {
            try emit([.text("<a href="), .interpolation(swift: "base"), .text("/posts>")])
        }
    }

    /// `href={ a }{ b }` is caught by the sibling check on the *first*
    /// interpolation — which is why the message is the one that says to quote
    /// the whole value, rather than the in-a-tag one the second would raise.
    @Test("two interpolations in one unquoted value are refused")
    func unquotedValueFollowedByInterpolationIsRejected() {
        #expect(throws: CodegenError.partialUnquotedAttributeValue(position: Self.position)) {
            try emit([
                .text("<a href="), .interpolation(swift: "a"), .interpolation(swift: "b"),
            ])
        }
    }

    @Test("an auto-quoted value may be the last node in its block")
    func unquotedValueMayEndTheBlock() throws {
        let swift = try emit([.text("<a href="), .interpolation(swift: "x")])

        #expect(swift.contains(#"buffer.raw("\"")"#))
    }

    /// `encoded` is the tail as codegen writes it into a Swift literal — a
    /// CRLF tail is `\r\n` in the generated source, not two raw control
    /// characters.
    @Test(
        "a self-closing tail ends an auto-quoted value",
        arguments: [("/>", "/>"), (" />", " />"), ("\r\n/>", "\\r\\n/>")]
    )
    func selfClosingTailIsAccepted(tail: String, encoded: String) throws {
        let swift = try emit([.text("<input value="), .interpolation(swift: "x"), .text(tail)])

        #expect(swift.contains("buffer.raw(\"\\\"\(encoded)\")"))
    }

    /// Was `scriptContentIsNotATag`, which expected plain emission. Inverted by
    /// amendment 4: no interpolation is legal inside `<script>` at all.
    @Test("an interpolation inside script content with markup in it is refused")
    func interpolationInsideScriptWithMarkupIsRefused() {
        #expect(throws: CodegenError.interpolationInScript(position: Self.position)) {
            try emit([
                .text("<script>if (a<b) f("), .interpolation(swift: "n"), .text(");</script>"),
            ])
        }
    }

    // MARK: Directive arms (#5, amendment 1)

    @Test("arms that leave the tag in different places refuse the interpolation after them")
    func mismatchedArmsBeforeAnInterpolationAreRefused() {
        #expect(throws: CodegenError.interpolationInAmbiguousContext(position: Self.position)) {
            try emit([
                .text("<a"),
                directive(
                    .if,
                    "external",
                    [.text(" href=\"https://x/ ")],
                    else: elseBlock([.text(" href=/local/ ")])
                ),
                .interpolation(swift: "path"),
                .text("\">"),
            ])
        }
    }

    @Test("an empty arm against an arm that opens an attribute is refused")
    func emptyArmAgainstAnAttributeStartIsRefused() {
        #expect(throws: CodegenError.interpolationInAmbiguousContext(position: Self.position)) {
            try emit([
                .text("<a "),
                directive(.if, "x", [], else: elseBlock([.text("href=")])),
                .interpolation(swift: "y"),
                .text(">"),
            ])
        }
    }

    @Test("a loop body that opens a quote refuses the interpolation after the loop")
    func loopThatOpensAQuoteRefusesTheInterpolationAfterIt() {
        #expect(throws: CodegenError.interpolationInAmbiguousContext(position: Self.position)) {
            try emit([
                directive(.for, "i in xs", [.text("<b title=\"")]),
                .interpolation(swift: "y"),
                .text("\">"),
            ])
        }
    }

    /// The second-iteration hazard: the body is entered again in the state the
    /// first pass left, so `y` would land in tag position on pass two.
    @Test("a loop body that moves the markup and interpolates is refused")
    func loopBodyThatMovesTheMarkupAndInterpolatesIsRefused() {
        #expect(throws: CodegenError.interpolationInAmbiguousContext(position: Self.position)) {
            try emit([
                .text("<b"),
                directive(.for, "i in xs", [.text(" title=\""), .interpolation(swift: "y")]),
            ])
        }
    }

    /// A body that is not state-neutral but interpolates nowhere is not
    /// diagnosed — only an interpolation decided against the wrong state is.
    /// Since amendment 2 it is also the poison-without-a-consumer positive:
    /// the loop leaves an unknown context behind it, and nothing reads it.
    @Test("a loop body that moves the markup without interpolating compiles")
    func loopBodyThatMovesTheMarkupWithoutInterpolatingCompiles() throws {
        let swift = try emit([
            .text("<b"),
            directive(.for, "i in xs", [.text(" title=\"x\"")]),
            .text(">"),
        ])

        #expect(swift.contains("for i in xs {"))
    }

    @Test("an @if with no @else joins the arm the template did not write")
    func ifWithoutElseJoinsTheEmptyArm() throws {
        #expect(throws: CodegenError.interpolationInAmbiguousContext(position: Self.position)) {
            try emit([
                .text("<a"),
                directive(.if, "x", [.text(" href=\"")]),
                .interpolation(swift: "y"),
            ])
        }

        let swift = try emit([
            .text("<a"),
            directive(.if, "x", [.text(" href=\"")], else: elseBlock([.text(" href=\"")])),
            .interpolation(swift: "y"),
        ])

        #expect(swift.contains("buffer.escaped(y)"))
    }

    @Test("an @else if chain with no terminal @else joins the empty arm too")
    func elseIfChainWithoutTerminalElseJoinsTheEmptyArm() {
        #expect(throws: CodegenError.interpolationInAmbiguousContext(position: Self.position)) {
            try emit([
                .text("<a"),
                directive(
                    .if,
                    "x",
                    [.text(" href=\"")],
                    else: elseIf("y", [.text(" href=\"")])
                ),
                .interpolation(swift: "z"),
            ])
        }
    }

    /// Swift's `switch` is exhaustive and the parser lets nothing but arms
    /// inside one, so a `@switch` has no implicit empty arm to join.
    @Test("switch arms are joined, and no empty arm is invented")
    func switchArmsAreJoined() throws {
        #expect(throws: CodegenError.interpolationInAmbiguousContext(position: Self.position)) {
            try emit([
                .text("<a"),
                directive(
                    .switch,
                    "s",
                    [
                        directive(.case, "a", [.text(" href=\"")]),
                        directive(.case, "b", [.text(" href=")]),
                    ]
                ),
                .interpolation(swift: "y"),
            ])
        }

        let swift = try emit([
            .text("<a"),
            directive(
                .switch,
                "s",
                [
                    directive(.case, "a", [.text(" href=\"")]),
                    directive(.case, "b", [.text(" href=\"")]),
                ]
            ),
            .interpolation(swift: "y"),
        ])

        #expect(swift.contains("buffer.escaped(y)"))
    }

    /// The false positive the fork also fixes: `href=@if x {{ a }}@else{{ b }}`
    /// — each arm supplies a whole value and quotes its own.
    @Test("each arm of a conditional attribute value quotes its own value")
    func alternativeWholeValuesInsideArmsAreQuoted() throws {
        let swift = try emit([
            .text("<a href="),
            directive(
                .if,
                "x",
                [.interpolation(swift: "a")],
                else: elseBlock([.interpolation(swift: "b")])
            ),
            .text(">"),
        ])

        #expect(appendCount(in: swift) == 6)

        let lines = swift.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for name in ["a", "b"] {
            let index = try #require(lines.firstIndex { $0.contains("buffer.escaped(\(name))") })
            #expect(lines[index - 2].contains(#"buffer.raw("\"")"#))
            #expect(lines[index + 2].contains(#"buffer.raw("\"")"#))
        }
    }

    /// Disagreement alone is never diagnosed — only an interpolation reached
    /// while the paths disagree.
    @Test("arms that disagree with no interpolation after them compile")
    func mismatchedArmsWithoutAnInterpolationCompile() throws {
        let swift = try emit([
            .text("<a"),
            directive(
                .if,
                "external",
                [.text(" href=\"https://x/ ")],
                else: elseBlock([.text(" href=/local/ ")])
            ),
            .text("y\">"),
        ])

        #expect(swift.contains("} else {"))
    }

    @Test("ambiguity clears when the arms' paths reconverge")
    func reconvergedArmsAreNotAmbiguous() throws {
        let swift = try emit([
            .text("<a"),
            directive(.if, "x", [.text(" href=\"")], else: elseBlock([.text(" href=")])),
            .text("y\">"),
            .interpolation(swift: "z"),
        ])

        #expect(swift.contains("buffer.text(z)"))
        // Four runs — `<a`, one per arm, and `y">`: no quote was inserted
        // around `z`, which is back in element text on both paths.
        #expect(appendCount(in: swift) == 4)
    }

    // MARK: CRLF (#5, amendment 1)

    @Test("a CRLF ends an auto-quoted attribute value")
    func unquotedValueEndsAtCRLF() throws {
        let swift = try emit([
            .text("<input value="),
            .interpolation(swift: "x"),
            .text("\r\n  class=\"y\">"),
        ])

        #expect(swift.contains(#"buffer.raw("\"\r\n  class=\"y\">")"#))
    }

    @Test("a CRLF inside a tag is whitespace, not the start of a value")
    func crlfInsideATagIsWhitespace() throws {
        let swift = try emit([
            .text("<a href=foo\r\nclass="),
            .interpolation(swift: "y"),
            .text(">"),
        ])

        #expect(swift.contains(#"buffer.raw("<a href=foo\r\nclass=\"")"#))
        #expect(swift.contains(#"buffer.raw("\">")"#))
    }

    // MARK: Loops and element names (#5, amendment 2)

    /// The reviewer's first pass-2 reproduction: one pass leaves a comment
    /// open, so a second pass reaches `<p x=` *inside* it and the markup after
    /// the loop is in neither the entry state nor the one-pass exit state.
    @Test("a loop body that leaves a comment open refuses the interpolation after it")
    func loopThatLeavesACommentOpenRefusesTheInterpolationAfterIt() {
        #expect(throws: CodegenError.interpolationInAmbiguousContext(position: Self.position)) {
            try emit([
                directive(.for, "i in xs", [.text(" <!--><p x= ")]),
                .text("<!--"),
                .interpolation(swift: "y"),
                .text("-->"),
            ])
        }
    }

    /// The second reproduction, which pins that the *auto-quote* path is
    /// poisoned too: on a second pass the inserted `"` closes an open value
    /// and `y` lands in tag position.
    @Test("a loop body that leaves a quote open refuses the auto-quote after it")
    func loopThatLeavesAQuoteOpenRefusesTheAutoQuoteAfterIt() {
        #expect(throws: CodegenError.interpolationInAmbiguousContext(position: Self.position)) {
            try emit([
                directive(.for, "i in xs", [.text("<a x='y\" z=\"")]),
                .text("'<b x="),
                .interpolation(swift: "y"),
                .text(">"),
            ])
        }
    }

    @Test("@while takes the same loop rule as @for")
    func whileTakesTheLoopRule() {
        #expect(throws: CodegenError.interpolationInAmbiguousContext(position: Self.position)) {
            try emit([
                directive(.while, "more", [.text(" <!--><p x= ")]),
                .text("<!--"),
                .interpolation(swift: "y"),
                .text("-->"),
            ])
        }
    }

    /// `<{ tag }>`, `</{ tag }>` and `<h{ level }>`: no quoting rescues the
    /// element-name position, so it gets its own remedy rather than the
    /// attribute one.
    @Test(
        "an interpolation standing in for an element name is refused",
        arguments: [("<", "tag"), ("</", "tag"), ("<h", "level"), ("<a=", "z")]
    )
    func elementNameInterpolationIsRefused(prefix: String, expression: String) {
        #expect(throws: CodegenError.interpolationAsElementName(position: Self.position)) {
            try emit([.text(prefix), .interpolation(swift: expression), .text(">")])
        }
    }

    /// The ordinary loop: the body ends where it began, so every iteration
    /// count leaves the entry state and what follows compiles as before.
    @Test("a state-neutral loop leaves the context where it entered")
    func neutralLoopLeavesTheContextWhereItEntered() throws {
        let swift = try emit([
            directive(
                .for,
                "i in xs",
                [.text("<li>"), .interpolation(swift: "i"), .text("</li>")]
            ),
            .interpolation(swift: "z"),
        ])

        #expect(swift.contains("buffer.text(z)"))
        #expect(!swift.contains("\\\""))
    }

    /// `a < { b }`: the space returns the scanner to element text, so this is
    /// not the element-name position and nothing is refused.
    @Test("a less-than followed by a space is element text")
    func lessThanFollowedBySpaceIsText() throws {
        let swift = try emit([.text("a < "), .interpolation(swift: "b")])

        #expect(swift.contains("buffer.text(b)"))
        #expect(!swift.contains("\\\""))
    }

    /// Two arms that end inside *different* tag names are different paths, but
    /// they report the same state and rejoin at the first attribute.
    @Test("arms that end in different tag names rejoin at the first attribute")
    func differentTagNamesRejoinAtTheFirstAttribute() throws {
        let swift = try emit([
            directive(.if, "x", [.text("<a")], else: elseBlock([.text("<b")])),
            .text(" href="),
            .interpolation(swift: "z"),
            .text(">"),
        ])

        #expect(swift.contains(#"buffer.raw(" href=\"")"#))
        #expect(swift.contains("buffer.escaped(z)"))
    }

    // MARK: Comments, scripts, CDATA and text elements (#5, amendment 4)

    @Test(
        "an interpolation that would finish a comment opener is refused",
        arguments: ["<!", "<!-", "<![CDA"]
    )
    func commentPrefixIsRefused(prefix: String) {
        #expect(throws: CodegenError.interpolationInComment(position: Self.position)) {
            try emit([.text(prefix), .interpolation(swift: "x"), .text("-->")])
        }
    }

    @Test(
        "an interpolation inside a comment, bogus comment, DOCTYPE or CDATA section is refused",
        arguments: [
            "<!-- ", "<!-- x -", "<!-- x --", "<?", "</ ", "<!DOCTYPE ", "<svg><![CDATA[ ",
        ]
    )
    func interpolationInsideACommentIsRefused(prefix: String) {
        #expect(throws: CodegenError.interpolationInComment(position: Self.position)) {
            try emit([.text(prefix), .interpolation(swift: "x"), .text("> <a href=\"z\">")])
        }
    }

    /// Decision 9's row 8: in HTML content `<![CDATA[` is a bogus comment that
    /// ends at the first `>`, so the `<!--` after it opens a real comment.
    @Test("a CDATA section is not assumed to be foreign content")
    func cdataInForeignContentIsNotAssumed() {
        #expect(throws: CodegenError.interpolationInComment(position: Self.position)) {
            try emit([
                .text("<svg><![CDATA[ > <!-- ]]> <b href="), .interpolation(swift: "z"),
                .text(">"),
            ])
        }
    }

    @Test(
        "an interpolation inside a script, on any browser reading, is refused",
        arguments: [
            "<script>",
            "<script>var m = '",
            "<svg><script><b href=",
            "<script>x</scripts><a href=",
            "<script><!--<script></script><a x=\"</script><b href=",
        ]
    )
    func interpolationInsideScriptIsRefused(prefix: String) {
        #expect(throws: CodegenError.interpolationInScript(position: Self.position)) {
            try emit([.text(prefix), .interpolation(swift: "z"), .text(">")])
        }
    }

    @Test("a script whose content contains <!-- refuses every interpolation after it")
    func scriptCommentPoisonsThePage() {
        #expect(throws: CodegenError.interpolationInScript(position: Self.position)) {
            try emit([
                .text("<script><!-- x --></script><a href="), .interpolation(swift: "z"),
                .text(">"),
            ])
        }
    }

    /// Prose's `layouts/application.html.erb` as written in ERB. The port
    /// moves the value onto `<html data-theme-mode={ themeMode }>`.
    @Test("the Prose theme script, as ERB writes it, is refused")
    func proseThemeScriptIsRefused() {
        #expect(throws: CodegenError.interpolationInScript(position: Self.position)) {
            try emit([
                .text("<script>var mode = '"), .interpolation(swift: "theme"),
                .text("';</script>"),
            ])
        }
    }

    @Test(
        "an interpolation inside a partly matched end tag of a text element is refused",
        arguments: ["<title>x<", "<title>x</tit", "<style>x</sty", "<title>x</title"]
    )
    func endTagPrefixInsideATextElementIsRefused(prefix: String) {
        #expect(throws: CodegenError.interpolationAsElementName(position: Self.position)) {
            try emit([.text(prefix), .interpolation(swift: "x"), .text(">")])
        }
    }

    @Test(
        "an equals sign with no attribute name before it starts a name, not a value",
        arguments: ["<a =", "<a/=", "<a x=\"y\"="]
    )
    func equalsWithoutAnAttributeNameIsRefused(prefix: String) {
        #expect(throws: CodegenError.interpolationInsideTag(position: Self.position)) {
            try emit([.text(prefix), .interpolation(swift: "z"), .text(">")])
        }
    }

    @Test("RCDATA content that opens a quote on the markup reading is refused")
    func rcdataThatOpensAQuoteIsNotAssumed() {
        #expect(throws: CodegenError.interpolationInTextElement(position: Self.position)) {
            try emit([
                .text("<textarea><a x=\" </textarea><b href="), .interpolation(swift: "z"),
                .text("> \">"),
            ])
        }
    }

    @Test("RAWTEXT content inside inline SVG is not assumed to be text")
    func rawTextInsideForeignContentIsNotAssumed() {
        #expect(throws: CodegenError.interpolationInTextElement(position: Self.position)) {
            try emit([
                .text("<svg><style><b href="), .interpolation(swift: "z"),
                .text("></style></svg>"),
            ])
        }
    }

    @Test("an unquoted source inside noscript is refused")
    func noscriptUnquotedSourceIsRefused() {
        #expect(throws: CodegenError.interpolationInTextElement(position: Self.position)) {
            try emit([
                .text("<noscript><img src="), .interpolation(swift: "x"),
                .text("></noscript>"),
            ])
        }
    }

    @Test(
        "every spelling of a comment's end ends the comment",
        arguments: ["<!-->", "<!--->", "<!-- x --!>", "<!-- x -->"]
    )
    func commentClosersEndTheComment(comment: String) throws {
        let swift = try emit([
            .text(comment + "<a href="), .interpolation(swift: "z"), .text(">"),
        ])

        #expect(swift.contains("href=\\\"\")"))
    }

    /// `p4-10`: a scanner that left the comment late would quote `z` inside
    /// what a browser reads as the quoted value `x="--> <b href=`.
    @Test("an abruptly closed comment does not lure a quote into a value")
    func abruptCommentDoesNotLureAQuote() throws {
        let swift = try emit([
            .text("<!--> <a x=\"--> <b href="), .interpolation(swift: "z"), .text(">\">"),
        ])

        #expect(swift.contains("buffer.escaped(z)"))
        #expect(appendCount(in: swift) == 2)
        #expect(swift.contains(#"buffer.raw("<!--> <a x=\"--> <b href=")"#))
    }

    @Test(
        "a bogus comment ends at the next greater-than",
        arguments: ["</ <script>", "</<script>", "<? <script>", "<!x <script>"]
    )
    func bogusCommentEndsAtTheNextGreaterThan(prefix: String) throws {
        let swift = try emit([
            .text(prefix + "<a href="), .interpolation(swift: "z"), .text("></script>"),
        ])

        #expect(swift.contains("href=\\\"\")"))
    }

    /// ADR 0038: `<title>` and `<textarea>` content, and a quoted value inside
    /// `<noscript>`, are text-only positions, emitted as `escaped`.
    @Test(
        "text element content with no markup before the interpolation is escaped",
        arguments: [
            ("<title>", "</title>"),
            ("<textarea>", "</textarea>"),
            ("<noscript><img src=\"", "\"></noscript>"),
        ]
    )
    func textElementContentWithoutMarkupIsEscaped(before: String, after: String) throws {
        let swift = try emit([.text(before), .interpolation(swift: "x"), .text(after)])

        // No quote was inserted on either side: the runs are the source text.
        let encoded = { (text: String) in
            String(text.flatMap { $0 == "\"" ? ["\\", "\""] : [$0] })
        }
        #expect(swift.contains("buffer.escaped(x)"))
        #expect(!swift.contains("buffer.text(x)"))
        #expect(appendCount(in: swift) == 2)
        #expect(swift.contains("buffer.raw(\"\(encoded(before))\")"))
        #expect(swift.contains("buffer.raw(\"\(encoded(after))\")"))
    }

    /// ADR 0038: with scripting off a browser parses `<noscript>` content as
    /// markup, so trusted markup is meaningful there and the call stays `text`.
    @Test("noscript content with no markup before the interpolation is plain")
    func noscriptContentWithoutMarkupIsPlain() throws {
        let swift = try emit([.text("<noscript>"), .interpolation(swift: "x"), .text("</noscript>")])

        #expect(swift.contains("buffer.text(x)"))
        #expect(!swift.contains("buffer.escaped(x)"))
        #expect(appendCount(in: swift) == 2)
        #expect(swift.contains(#"buffer.raw("<noscript>")"#))
        #expect(swift.contains(#"buffer.raw("</noscript>")"#))
    }

    /// ADR 0038: every text-only position — a compiler-quoted value, a quoted
    /// value, `<title>` and `<textarea>` content — is `escaped`; element text
    /// and `<noscript>` content are `text`.
    @Test("text-only positions are escaped, element text and noscript content are text")
    func textOnlyPositionsAreEscaped() throws {
        let swift = try emit([
            .text("<title>"), .interpolation(swift: "a"), .text("</title><textarea>"),
            .interpolation(swift: "b"), .text("</textarea><input value="),
            .interpolation(swift: "c"), .text("><p title=\""), .interpolation(swift: "d"),
            .text("\">"), .interpolation(swift: "e"), .text("</p><noscript>"),
            .interpolation(swift: "f"), .text("</noscript>"),
        ])

        for name in ["a", "b", "c", "d"] {
            #expect(swift.contains("buffer.escaped(\(name))"))
            #expect(!swift.contains("buffer.text(\(name))"))
        }
        for name in ["e", "f"] {
            #expect(swift.contains("buffer.text(\(name))"))
            #expect(!swift.contains("buffer.escaped(\(name))"))
        }
    }

    /// ADR 0021: inside `<style>` the value is CSS, so the call is `css` —
    /// overload resolution then accepts only `SafeCSS` and numbers. The
    /// braces are literal text by the time the tree is hand-built.
    @Test("style content is emitted as css, with the runs around it untouched")
    func styleContentIsEmittedAsCSS() throws {
        let swift = try emit([
            .text("<style>.a { color: "), .interpolation(swift: "x"), .text(" }</style>"),
        ])

        #expect(swift.contains("buffer.css(x)"))
        #expect(!swift.contains("buffer.text(x)"))
        #expect(appendCount(in: swift) == 2)
        #expect(swift.contains(#"buffer.raw("<style>.a { color: ")"#))
        #expect(swift.contains(#"buffer.raw(" }</style>")"#))
    }

    @Test(
        "an interpolation inside a RAWTEXT or PLAINTEXT element other than style is refused",
        arguments: ["xmp", "iframe", "noembed", "noframes", "plaintext"]
    )
    func rawTextElementContentIsRefused(element: String) {
        #expect(throws: CodegenError.interpolationInRawText(position: Self.position)) {
            try emit([.text("<\(element)>"), .interpolation(swift: "x"), .text("</\(element)>")])
        }
    }

    @Test("an attribute on an iframe is still an ordinary attribute value")
    func iframeAttributeIsStillQuoted() throws {
        let swift = try emit([.text("<iframe src="), .interpolation(swift: "z"), .text("></iframe>")])

        #expect(swift.contains(#"buffer.raw("<iframe src=\"")"#))
        #expect(swift.contains("buffer.escaped(z)"))
        #expect(swift.contains(#"buffer.raw("\"></iframe>")"#))
    }

    /// ADR 0021: a css reading beside one that is neither element text nor
    /// `<noscript>` content — RCDATA, or a quoted value — has no emission that
    /// is right on both.
    @Test(
        "style content beside a reading that is not element text is refused",
        arguments: [
            ("<title><style>", "</style></title>"),
            ("<style>a<b x=\"", "\"></style>"),
        ]
    )
    func styleBesideANonTextReadingIsRefused(before: String, after: String) {
        #expect(throws: CodegenError.interpolationInTextElement(position: Self.position)) {
            try emit([.text(before), .interpolation(swift: "x"), .text(after)])
        }
    }

    /// The braces are literal text by the time the tree is hand-built — in a
    /// template they are written `\{ \}`.
    @Test("a static script with markup in it rejoins at its end tag")
    func staticScriptWithMarkupRejoins() throws {
        let swift = try emit([
            .text("<script>if (a<b) { x = 1 }</script><a href="), .interpolation(swift: "z"),
            .text(">"),
        ])

        #expect(swift.contains(#"</script><a href=\"")"#))
    }

    @Test("a data attribute on a script tag, and a tag after the script, are quoted")
    func dataAttributeOnScriptTagIsQuoted() throws {
        let swift = try emit([
            .text("<script src=\"/a.js\" data-comment-edit-comment-id-value="),
            .interpolation(swift: "id"),
            .text("></script><a href="),
            .interpolation(swift: "z"),
            .text(">"),
        ])

        #expect(swift.contains(#"data-comment-edit-comment-id-value=\"")"#))
        #expect(swift.contains(#"buffer.raw("\"></script><a href=\"")"#))
    }

    @Test("a loop over whole script elements is state-neutral")
    func loopOverWholeScriptElementsIsNeutral() throws {
        let swift = try emit([
            directive(
                .for,
                "s in xs",
                [.text(" <script src="), .interpolation(swift: "s"), .text("></script> ")]
            ),
            .text("<p>"),
            .interpolation(swift: "y"),
            .text("</p>"),
        ])

        #expect(swift.contains("buffer.text(y)"))
        #expect(swift.contains(#"buffer.raw("<p>")"#))
    }

    @Test("a loop over whole comments is state-neutral")
    func loopOverWholeCommentsIsNeutral() throws {
        let swift = try emit([
            directive(
                .for,
                "i in xs",
                [
                    .text(" <!-- static --><li>"), .interpolation(swift: "i"),
                    .text("</li> "),
                ]
            ),
            .text("<p>"),
            .interpolation(swift: "y"),
            .text("</p>"),
        ])

        #expect(swift.contains("buffer.text(y)"))
        #expect(swift.contains(#"buffer.raw("<p>")"#))
    }

    @Test("an SVG title rejoins before the next tag")
    func svgTitleRejoinsBeforeTheNextTag() throws {
        let swift = try emit([
            .text("<svg><title>x</title></svg><a href="), .interpolation(swift: "z"),
            .text(">"),
        ])

        #expect(swift.contains(#"</svg><a href=\"")"#))
    }

    @Test("a CDATA section closes at ]]]>")
    func cdataTripleBracketCloses() throws {
        let swift = try emit([
            .text("<svg><![CDATA[ x ]]]></svg><a href="), .interpolation(swift: "z"),
            .text(">"),
        ])

        #expect(swift.contains(#"</svg><a href=\"")"#))
    }

    private func directive(
        _ keyword: DirectiveKeyword,
        _ condition: String,
        _ children: [NodeKind],
        else elseBranch: ElseBranch? = nil
    ) -> NodeKind {
        .directive(
            keyword: keyword,
            condition: condition,
            children: children.map { node($0) },
            elseBranch: elseBranch
        )
    }

    private func elseBlock(_ children: [NodeKind]) -> ElseBranch {
        .elseBlock(children: children.map { node($0) }, position: Self.position)
    }

    private func elseIf(
        _ condition: String,
        _ children: [NodeKind],
        next: ElseBranch? = nil
    ) -> ElseBranch {
        .elseIf(
            condition: condition,
            children: children.map { node($0) },
            next: next,
            position: Self.position
        )
    }
    private func appendCount(in swift: String) -> Int {
        swift.split(separator: "\n").filter { $0.contains("buffer.raw(") }.count
    }

    private func node(_ kind: NodeKind) -> TemplateNode {
        TemplateNode(kind: kind, position: Self.position)
    }

    private func emit(_ kinds: [NodeKind]) throws -> String {
        try TemplateCodegen(
            ast: TemplateAST(nodes: kinds.map { node($0) }),
            typeName: TemplateTypeName(name: "Fixture"),
            sourceFile: "fixture.html"
        ).emit()
    }
}

/// Codegen records every refusal it reaches and keeps walking (#8); `emit()`
/// still throws, and throws the first of them.
@Suite("Codegen collected errors")
struct CodegenCollectedErrorsTests {
    private static func position(_ line: Int, _ column: Int) -> SourcePosition {
        SourcePosition(line: line, column: column, offset: 0)
    }

    /// `<div { a }>x</div>` then `<{ b }>y`: attribute-name position, then
    /// element-name position.
    private let twoRefusals: [TemplateNode] = [
        TemplateNode(kind: .text("<div "), position: position(1, 1)),
        TemplateNode(kind: .interpolation(swift: "a"), position: position(1, 6)),
        TemplateNode(kind: .text(">x</div>\n<"), position: position(1, 11)),
        TemplateNode(kind: .interpolation(swift: "b"), position: position(2, 2)),
        TemplateNode(kind: .text(">y"), position: position(2, 7)),
    ]

    @Test("errors() returns every refusal in source order")
    func errorsReturnsEveryRefusalInSourceOrder() {
        #expect(
            codegen(twoRefusals).errors() == [
                .interpolationInsideTag(position: Self.position(1, 6)),
                .interpolationAsElementName(position: Self.position(2, 2)),
            ]
        )
    }

    @Test("emit() still throws the first recorded error")
    func emitStillThrowsTheFirstRecordedError() {
        #expect(throws: CodegenError.interpolationInsideTag(position: Self.position(1, 6))) {
            try codegen(twoRefusals).emit()
        }
    }

    /// The one control-flow decision collection adds: a refused loop records
    /// its hazard and still leaves `MarkupContext.unknown` behind it, so the
    /// interpolation after it is refused too rather than decided against a
    /// one-pass exit state.
    @Test("a non-neutral loop records the hazard and poisons what follows")
    func aNonNeutralLoopRecordsTheHazardAndPoisonsWhatFollows() {
        let nodes = [
            TemplateNode(kind: .text("<b"), position: Self.position(1, 1)),
            TemplateNode(
                kind: .directive(
                    keyword: .for,
                    condition: "i in xs",
                    children: [
                        TemplateNode(kind: .text(" title=\""), position: Self.position(1, 17)),
                        TemplateNode(kind: .interpolation(swift: "y"), position: Self.position(1, 25)),
                    ],
                    elseBranch: nil
                ),
                position: Self.position(1, 3)
            ),
            TemplateNode(kind: .interpolation(swift: "z"), position: Self.position(2, 1)),
        ]

        #expect(
            codegen(nodes).errors() == [
                .interpolationInAmbiguousContext(position: Self.position(1, 25)),
                .interpolationInAmbiguousContext(position: Self.position(2, 1)),
            ]
        )
    }

    /// A refused interpolation is never scanned, exactly as before collection:
    /// `name={ x }` after it on the same tag is still a whole unquoted value.
    @Test("a refused interpolation does not move the scanner")
    func aRefusedInterpolationDoesNotMoveTheScanner() {
        let nodes = [
            TemplateNode(kind: .text("<div "), position: Self.position(1, 1)),
            TemplateNode(kind: .interpolation(swift: "a"), position: Self.position(1, 6)),
            TemplateNode(kind: .text(" name="), position: Self.position(1, 11)),
            TemplateNode(kind: .interpolation(swift: "x"), position: Self.position(1, 17)),
            TemplateNode(kind: .text(">"), position: Self.position(1, 22)),
        ]

        #expect(codegen(nodes).errors() == [.interpolationInsideTag(position: Self.position(1, 6))])
    }

    /// One pass yields errors, warnings and Swift together, so Swift exists
    /// exactly when the error list it came with is empty — and `emit()` and
    /// `errors()` are views of that same pass.
    @Test("compile() returns Swift only when it returns no errors")
    func compileReturnsOutputOnlyWithoutErrors() throws {
        let refused = codegen(twoRefusals).compile()
        #expect(refused.swift == nil)
        #expect(refused.errors.count == 2)
        #expect(refused.errors == codegen(twoRefusals).errors())
        #expect(throws: refused.errors[0]) { try codegen(twoRefusals).emit() }

        let clean = codegen([
            TemplateNode(kind: .text("<h1>"), position: Self.position(1, 1)),
            TemplateNode(kind: .interpolation(swift: "title"), position: Self.position(1, 5)),
            TemplateNode(kind: .text("</h1>"), position: Self.position(1, 14)),
        ])
        let output = clean.compile()
        #expect(output.errors.isEmpty)
        #expect(output.warnings.isEmpty)
        let swift = try #require(output.swift)
        #expect(try clean.emit() == swift)
        #expect(clean.errors().isEmpty)
    }

    private func codegen(_ nodes: [TemplateNode]) -> TemplateCodegen {
        TemplateCodegen(
            ast: TemplateAST(nodes: nodes), typeName: TemplateTypeName(name: "Fixture"),
            sourceFile: "fixture.html")
    }
}

/// Named slots (#29, ADR 0009): `name: Slot?` declared, `@slot(name)`
/// rendered, `@fill(name) { … }` filled from a page's `@layout(…)` preamble.
/// Most cases compile template source so the positions are the lexer's own.
@Suite("Codegen named slots")
struct CodegenNamedSlotTests {
    private static let position = SourcePosition(line: 3, column: 10, offset: 20)

    // MARK: Declaration

    @Test("a Slot? prop is a var defaulted to nil, in declaration order, before the hoisted children")
    func namedSlotPropsAreDefaultedVarsInDeclarationOrder() throws {
        let swift = try emit("@template(title: String, children: Slot, head: Slot?, count: Int)\n@children")

        #expect(
            swift.contains(
                """
                struct Page: Layout {
                #sourceLocation(file: "page.html", line: 1)
                    let title: String
                #sourceLocation(file: "page.html", line: 1)
                    var head: Slot? = nil
                #sourceLocation(file: "page.html", line: 1)
                    let count: Int
                #sourceLocation(file: "page.html", line: 1)
                    var children: Slot = .empty
                #sourceLocation()
                """
            )
        )
    }

    // MARK: @slot

    @Test("@slot emits the optional-promoted render under its pragma")
    func slotEmitsTheOptionalPromotedRender() throws {
        let swift = try emit("@template(head: Slot?)\n<head>@slot(head)</head>")

        #expect(
            swift.contains(
                """
                        buffer.raw("\\n<head>")
                #sourceLocation(file: "page.html", line: 2)
                        (head as Slot?)?.render(into: &buffer, context: context)
                #sourceLocation()
                        buffer.raw("</head>")
                """
            )
        )
        #expect(!swift.contains("self.head"))
    }

    @Test("@slot of a name the header does not declare as Slot? is refused")
    func slotOfAnUndeclaredNameIsRefused() throws {
        let errors = try errors("@template(title: String)\n<main>@slot(head)</main>")

        #expect(errors == [.undeclaredSlot(name: "head", position: at(2, 7, 31))])
        #expect(
            errors.first?.message
                == "'@slot(head)' renders a slot this template does not declare — add head: Slot? "
                + "to its @template header"
        )
        #expect(
            try self.errors("<main>@slot(head)</main>") == [
                .undeclaredSlot(name: "head", position: at(1, 7, 6))
            ])
    }

    /// Text-exact, like `children: Slot`: `Optional<Slot>` is an ordinary prop.
    @Test("Optional<Slot> does not declare a named slot")
    func slotOfAnOptionalGenericSpellingIsNotANamedSlot() throws {
        #expect(
            try errors("@template(head: Optional<Slot>)\n<main>@slot(head)</main>")
                == [.undeclaredSlot(name: "head", position: at(2, 7, 38))]
        )
        #expect(
            try emit("@template(head: Optional<Slot>)\n<p>x</p>").contains("    let head: Optional<Slot>\n"))
    }

    @Test("@slot(children) is refused in favour of @children")
    func slotNamedChildrenIsRefused() throws {
        let errors = try errors("@template(children: Slot)\n<main>@slot(children)</main>")

        #expect(errors == [.childrenNamedInSlot(construct: .slot, position: at(2, 7, 32))])
        #expect(
            errors.first?.message
                == "'@slot(children)' is not how the default slot is rendered — write '@children'"
        )
    }

    @Test(
        "@slot anywhere but element content is refused",
        arguments: ["<a title=\"", "<!-- ", "<title>", "<script>", "<div "]
    )
    func slotIsRefusedOutsideElementContent(prefix: String) {
        #expect(throws: CodegenError.slotOutsideContent(name: "head", position: Self.position)) {
            try emit([.text(prefix), .slot(name: "head")])
        }
    }

    @Test("@slot after arms that leave the markup in different places is refused, in both orders")
    func slotIsRefusedAfterDisagreeingArms() {
        for (first, second) in [("<a>", "<a title=\""), ("<a title=\"", "<a>")] {
            let chain = NodeKind.directive(
                keyword: .if,
                condition: "x",
                children: [node(.text(first))],
                elseBranch: .elseBlock(children: [node(.text(second))], position: Self.position)
            )
            #expect(throws: CodegenError.slotOutsideContent(name: "head", position: Self.position)) {
                try emit([chain, .slot(name: "head")])
            }
        }
    }

    @Test("the slot-outside-content message names @slot, not @children")
    func slotOutsideContentMessageNamesTheSlot() {
        let message = CodegenError.slotOutsideContent(name: "head", position: Self.position).message
        #expect(message.hasPrefix("'@slot(head)' renders markup, so it can only sit in element content"))
        #expect(!message.contains("@children"))
    }

    @Test(
        "@slot inside a loop body that is not state-neutral is refused",
        arguments: [(DirectiveKeyword.for, "x in xs"), (.while, "more")]
    )
    func slotInsideANonNeutralLoopBodyIsRefused(keyword: DirectiveKeyword, condition: String) {
        let loop = NodeKind.directive(
            keyword: keyword,
            condition: condition,
            children: [node(.slot(name: "head")), node(.text("<a title=\""))],
            elseBranch: nil
        )
        #expect(throws: CodegenError.slotOutsideContent(name: "head", position: Self.position)) {
            try emit([loop])
        }
    }

    @Test("@slot inside @if let of the same name reads the unwrapped local")
    func slotInsideIfLetReadsTheLocal() throws {
        let swift = try emit("@template(sidebar: Slot?)\n@if let sidebar {<aside>@slot(sidebar)</aside>}")

        #expect(swift.contains("if let sidebar {"))
        #expect(swift.contains("\n            (sidebar as Slot?)?.render(into: &buffer, context: context)\n"))
    }

    // MARK: @fill emission

    @Test("fills are assigned in source order, each under its @fill's pragma, before children")
    func fillsAreAssignedInSourceOrderBeforeChildren() throws {
        let swift = try emit(
            """
            @template(post: Post)
            @layout(Layouts.Page(title: post.title))
            @fill(head) {<meta>}
            @fill(sidebar) {<p>{ post.title }</p>}
            <article></article>
            """
        )

        #expect(
            swift.contains(
                """
                #sourceLocation(file: "page.html", line: 2)
                        var layout = Layouts.Page(title: post.title)
                #sourceLocation()
                #sourceLocation(file: "page.html", line: 3)
                        layout.head = Slot { buffer, context in
                #sourceLocation()
                            buffer.raw("<meta>")
                        }
                #sourceLocation(file: "page.html", line: 4)
                        layout.sidebar = Slot { buffer, context in
                #sourceLocation()
                            buffer.raw("<p>")
                #sourceLocation(file: "page.html", line: 4)
                            buffer.text(post.title)
                #sourceLocation()
                            buffer.raw("</p>")
                        }
                        layout.children = Slot { buffer, context in
                            buffer.raw("\\n\\n\\n\\n<article></article>")
                        }
                        layout.render(into: &buffer, context: context)
                """
            )
        )
    }

    @Test("a fill body is walked from a fresh context and its exit is discarded")
    func fillBodyIsWalkedFromAFreshContext() throws {
        let swift = try emit(
            """
            @template(post: Post)
            @layout(Layouts.Page(title: post.title))
            @fill(head) {<!-- unclosed}
            <p>{ post.title }</p>
            """
        )

        // Had the fill's open comment leaked into the page body, the
        // interpolation would be refused as inside a comment.
        #expect(swift.contains("buffer.raw(\"<!-- unclosed\")"))
        #expect(swift.contains("buffer.raw(\"\\n\\n\\n<p>\")\n#sourceLocation(file: \"page.html\", line: 4)"))
        #expect(swift.contains("buffer.text(post.title)"))
    }

    /// A nested layout adds to its own caller's slot: the `@slot` inside the
    /// fill renders this template's `head`, then the fill's own markup.
    @Test("@slot inside a fill body renders this template's slot")
    func slotInsideAFillBodyRendersThisTemplatesSlot() throws {
        let source = """
            @template(head: Slot?, children: Slot)
            @layout(Layouts.Outer())
            @fill(head) {@slot(head)<meta>}
            <main>@children</main>
            """
        let swift = try emit(source)

        #expect(
            swift.contains(
                """
                        layout.head = Slot { buffer, context in
                #sourceLocation()
                #sourceLocation(file: "page.html", line: 3)
                            (head as Slot?)?.render(into: &buffer, context: context)
                #sourceLocation()
                            buffer.raw("<meta>")
                        }
                """
            )
        )
        #expect(try codegen(source).warnings().isEmpty)
    }

    /// A fill nested in the body is never walked inline: nothing inside it
    /// is judged or emitted where it is written, so the placement is the only
    /// error. (A misplaced *top-level* fill is still emitted in the preamble,
    /// so its body's own refusals are reported beside the placement.)
    @Test("a misplaced fill is not emitted inline")
    func fillsAreNotEmittedInline() throws {
        #expect(
            try errors("@layout(A())\n@if a {@fill(head) {@children}}")
                == [.fillOutOfPlace(name: "head", position: at(2, 8, 20))]
        )
        #expect(
            try errors("@template(t: String)\n@fill(head) {@children}")
                == [.fillWithoutLayout(name: "head", position: at(2, 1, 21))]
        )
    }

    // MARK: @fill placement

    @Test("@fill(children) is refused — the body is the children")
    func fillNamedChildrenIsRefused() throws {
        let errors = try errors("@layout(A())\n@fill(children) {<p>x</p>}\n<p>y</p>")

        #expect(errors == [.childrenNamedInSlot(construct: .fill, position: at(2, 1, 13))])
        #expect(
            errors.first?.message
                == "'@fill(children)' is not how the default slot is filled — the markup below "
                + "'@layout(…)' is the children"
        )
    }

    @Test("a fill in a file with no @layout is refused")
    func fillWithoutLayoutIsRefused() throws {
        let errors = try errors("@template(title: String)\n@fill(head) {<p>x</p>}\n<p>y</p>")

        #expect(errors == [.fillWithoutLayout(name: "head", position: at(2, 1, 25))])
        #expect(
            errors.first?.message
                == "'@fill(head)' fills a slot of a layout, but this template declares no "
                + "'@layout(…)' — add one above it, or remove the fill"
        )
    }

    @Test("a fill above the @layout is out of place")
    func fillBeforeLayoutIsOutOfPlace() throws {
        let errors = try errors("@fill(head) {x}\n@layout(A())\n<p>y</p>")

        #expect(errors == [.fillOutOfPlace(name: "head", position: at(1, 1, 0))])
        #expect(
            errors.first?.message
                == "'@fill(head)' must sit at the top level of the file, after '@layout(…)' and before "
                + "the page's markup — move it to just below '@layout(…)'; content that depends "
                + "on a condition or a loop goes inside the fill"
        )
    }

    @Test(
        "a fill after body content is out of place",
        arguments: ["<p>y</p>", "{ y }", "<Card />", "@if a {y}", "<!-- open"]
    )
    func fillAfterBodyContentIsOutOfPlace(content: String) throws {
        let source = "@layout(A())\n\(content)\n@fill(head) {x}"
        #expect(
            try errors(source) == [.fillOutOfPlace(name: "head", position: position(of: "@fill", in: source))]
        )
    }

    @Test("whitespace and comments between @layout and fills keep them in place")
    func fillAfterWhitespaceAndACommentIsInPlace() throws {
        let source = """
            @layout(A())

            <!-- the head -->
            @fill(head) {x}
              <!-- a --><!-- b -->\t
            @fill(sidebar) {y}
            <p>z</p>
            """
        #expect(try errors(source).isEmpty)
        #expect(try emit(source).contains("layout.sidebar = Slot {"))
    }

    @Test(
        "a fill inside a directive is out of place",
        arguments: [
            "@if a {@fill(head) {x}}",
            "@if a {y} @else {@fill(head) {x}}",
            "@if a {y} @else if b {@fill(head) {x}}",
            "@for i in xs {@fill(head) {x}}",
            "@while more {@fill(head) {x}}",
            "@switch s {@case .a {@fill(head) {x}}}",
        ]
    )
    func fillInsideADirectiveIsOutOfPlace(directive: String) throws {
        let source = "@layout(A())\n\(directive)"
        #expect(
            try errors(source) == [.fillOutOfPlace(name: "head", position: position(of: "@fill", in: source))]
        )
    }

    @Test("a fill inside a fill is out of place")
    func fillInsideAFillIsOutOfPlace() throws {
        let source = "@layout(A())\n@fill(head) {@fill(sidebar) {x}}"
        #expect(
            try errors(source)
                == [.fillOutOfPlace(name: "sidebar", position: position(of: "@fill(sidebar)", in: source))]
        )
    }

    @Test("a fill inside a component body is refused as a component fill")
    func fillInsideAComponentBodyIsRefusedAsSuch() throws {
        let source = "@layout(A())\n<Card>@fill(head) {x}</Card>"
        let errors = try errors(source)

        #expect(
            errors == [
                .fillInComponentBody(
                    name: "head", component: "Card", position: position(of: "@fill", in: source))
            ]
        )
        #expect(
            errors.first?.message
                == "'@fill(head)' inside <Card> is not supported — pass a component's named slot as a "
                + "value (head={ … }) until a Prose component needs a fill block (ADR 0009)"
        )
    }

    /// The innermost enclosing construct decides, in both nestings.
    @Test("a fill's innermost enclosing construct decides which refusal it gets")
    func fillInsideADirectiveInsideAComponentBodyIsOutOfPlace() throws {
        let inArm = "@layout(A())\n<Card>@if a {@fill(head) {x}}</Card>"
        #expect(
            try errors(inArm) == [.fillOutOfPlace(name: "head", position: position(of: "@fill", in: inArm))])

        let inCard = "@layout(A())\n@if a {<Card>@fill(head) {x}</Card>}"
        #expect(
            try errors(inCard) == [
                .fillInComponentBody(
                    name: "head", component: "Card", position: position(of: "@fill", in: inCard))
            ]
        )
    }

    @Test("a second fill of one name is refused, naming the first")
    func duplicateFillNamesTheFirst() throws {
        let errors = try errors("@layout(A())\n@fill(head) {a}\n@fill(head) {b}\n<p>x</p>")

        #expect(
            errors == [
                .duplicateFill(name: "head", firstPosition: at(2, 1, 13), position: at(3, 1, 29))
            ]
        )
        #expect(
            errors.first?.message
                == "'@fill(head)' fills a slot already filled at 2:1 — a slot is filled once; merge the "
                + "two blocks"
        )
    }

    // MARK: Warnings

    @Test("a declared slot that is never rendered or passed on warns at its declaration")
    func anUnrenderedSlotWarnsAtItsDeclaration() throws {
        let warnings = try codegen("@template(title: String, head: Slot?)\n<h1>{ title }</h1>").warnings()

        #expect(warnings == [.unusedSlot(name: "head", position: at(1, 26, 25))])
        #expect(
            warnings.first?.message
                == "This template declares head: Slot? but never renders '@slot(head)' or passes it on, "
                + "so a fill its caller writes is discarded — add @slot(head) where the content belongs, "
                + "or remove the declaration"
        )
    }

    @Test("a slot rendered only inside a fill does not warn")
    func aSlotRenderedInsideAFillDoesNotWarn() throws {
        #expect(
            try codegen("@template(head: Slot?)\n@layout(Outer())\n@fill(head) {@slot(head)}\n<p>x</p>")
                .warnings().isEmpty
        )
    }

    @Test("a slot passed on in the @layout expression does not warn")
    func aSlotPassedOnInTheLayoutExpressionDoesNotWarn() throws {
        #expect(
            try codegen(
                "@template(title: String, head: Slot?)\n@layout(Layouts.Public(title: title, head: head))\n<p>x</p>"
            )
            .warnings().isEmpty
        )
    }

    @Test("a slot passed as a component attribute does not warn")
    func aSlotPassedAsAnAttributeDoesNotWarn() throws {
        #expect(try codegen("@template(header: Slot?)\n<Card header={ header } />").warnings().isEmpty)
    }

    @Test("a slot tested with @if let does not warn")
    func aSlotTestedWithIfLetDoesNotWarn() throws {
        #expect(try codegen("@template(head: Slot?)\n@if let head {<p>x</p>}").warnings().isEmpty)
    }

    @Test("a name that merely contains the slot's name is not a use")
    func aLongerIdentifierIsNotAUse() throws {
        #expect(
            try codegen("@template(head: Slot?, header: String)\n<p>{ header }</p>").warnings()
                == [.unusedSlot(name: "head", position: at(1, 11, 10))]
        )
    }

    // MARK: Helpers

    private func at(_ line: Int, _ column: Int, _ offset: Int) -> SourcePosition {
        SourcePosition(line: line, column: column, offset: offset)
    }

    /// Where the first occurrence of `needle` starts, counted in `Character`s
    /// the way the lexer's cursor counts.
    private func position(of needle: String, in source: String) -> SourcePosition {
        let characters = Array(source)
        let target = Array(needle)
        var line = 1
        var column = 1
        for offset in characters.indices {
            if Array(characters[offset..<min(offset + target.count, characters.count)]) == target {
                return SourcePosition(line: line, column: column, offset: offset)
            }
            if characters[offset].isNewline {
                line += 1
                column = 1
            } else {
                column += 1
            }
        }
        Issue.record("'\(needle)' is not in the source")
        return SourcePosition(line: 0, column: 0, offset: 0)
    }

    private func codegen(_ source: String) throws -> TemplateCodegen {
        TemplateCodegen(
            ast: try Parser(tokens: Lexer(source: source).tokenize()).parse(),
            typeName: TemplateTypeName(name: "Page"),
            sourceFile: "page.html"
        )
    }

    private func emit(_ source: String) throws -> String {
        try codegen(source).emit()
    }

    private func errors(_ source: String) throws -> [CodegenError] {
        try codegen(source).errors()
    }

    private func node(_ kind: NodeKind) -> TemplateNode {
        TemplateNode(kind: kind, position: Self.position)
    }

    /// The nodes after a header declaring `head: Slot?`.
    private func emit(_ kinds: [NodeKind]) throws -> String {
        let header = node(
            .header(props: [
                TemplateProp(label: "head", type: "Slot?", isOptional: true, position: Self.position)
            ])
        )
        return try TemplateCodegen(
            ast: TemplateAST(nodes: [header] + kinds.map { node($0) }),
            typeName: TemplateTypeName(name: "Page"),
            sourceFile: "page.html"
        ).emit()
    }
}

import Testing

@testable import CumulusTemplates

/// The single-file driver (#8): lexer → parser → type name → codegen, with
/// every diagnostic it can see and Swift only when there is no error.
@Suite("Template compiler")
struct TemplateCompilerTests {
    private static func position(_ line: Int, _ column: Int) -> SourcePosition {
        SourcePosition(line: line, column: column, offset: 0)
    }

    @Test("a lex error is the only diagnostic and yields no Swift")
    func aLexErrorIsTheOnlyDiagnosticAndYieldsNoSwift() throws {
        let result = TemplateCompiler(source: "<h1>{ post.title", path: "posts/show.html").compile()

        #expect(result.swift == nil)
        #expect(result.hasErrors)
        #expect(result.errors.count == 1)
        let error = try #require(result.errors.first as? LexError)
        #expect(error == .unterminatedInterpolation(position: SourcePosition(line: 1, column: 5, offset: 4)))
        #expect(result.warnings.isEmpty)
        #expect(result.diagnostics.count == 1)
    }

    @Test("a parse error is the only diagnostic and yields no Swift")
    func aParseErrorIsTheOnlyDiagnosticAndYieldsNoSwift() throws {
        let result = TemplateCompiler(source: "@else { x }", path: "posts/show.html").compile()

        #expect(result.swift == nil)
        #expect(result.errors.count == 1)
        let error = try #require(result.errors.first as? ParseError)
        #expect(error == .danglingElse(position: SourcePosition(line: 1, column: 1, offset: 0)))
        #expect(result.diagnostics.map(\.severity) == [.error])
    }

    @Test("an unnameable path is reported and codegen is skipped")
    func anUnnameablePathIsReportedAndCodegenIsSkipped() throws {
        // `<div { a }>` would be a codegen error; skipping codegen means only
        // the path is reported.
        let result = TemplateCompiler(source: "<div { a }>", path: "///.html").compile()

        #expect(result.swift == nil)
        #expect(result.errors.count == 1)
        let error = try #require(result.errors.first as? CodegenError)
        #expect(error == .unnameablePath(path: "///.html"))
    }

    @Test("every codegen error is reported")
    func codegenErrorsAreAllReported() {
        let result = TemplateCompiler(
            source: "@template(a: String, b: String)\n<div { a }>x</div>\n<p { b }>y</p>",
            path: "posts/show.html"
        ).compile()

        #expect(result.swift == nil)
        #expect(result.errors.compactMap { $0 as? CodegenError }.count == 2)
        #expect(result.diagnostics.map(\.position.line) == [2, 3])
        #expect(result.diagnostics.allSatisfy { $0.severity == .error })
    }

    @Test("warnings are reported alongside errors")
    func warningsAreReportedWithErrors() {
        let result = TemplateCompiler(
            source:
                "@template(children: Slot, attrs: String, tag: String)\n<div { attrs }>x</div>\n<{ tag }>y</p>",
            path: "diagnostic-collected.html"
        ).compile()

        #expect(result.swift == nil)
        #expect(
            result.warnings == [.unusedChildren(position: SourcePosition(line: 1, column: 11, offset: 10))])
        #expect(result.diagnostics.map(\.severity) == [.warning, .error, .error])
        #expect(
            result.diagnostics.map(\.position.description) == ["1:11", "2:6", "3:2"]
        )
    }

    @Test("a clean template yields Swift and no diagnostics")
    func aCleanTemplateYieldsSwiftAndNoDiagnostics() throws {
        let result = TemplateCompiler(
            source: "@template(title: String)\n<h1>{ title }</h1>",
            path: "posts/show.html"
        ).compile()

        let swift = try #require(result.swift)
        #expect(swift.contains("struct PostsShow: Template {"))
        #expect(swift.contains(#"#sourceLocation(file: "posts/show.html", line: 2)"#))
        #expect(!result.hasErrors)
        #expect(result.errors.isEmpty)
        #expect(result.warnings.isEmpty)
        #expect(result.diagnostics.isEmpty)
    }

    @Test("a warning-only template yields Swift and the warning")
    func aWarningOnlyTemplateYieldsSwiftAndTheWarning() {
        let result = TemplateCompiler(
            source: "@template(title: String, children: Slot)\n<h1>{ title }</h1>",
            path: "layouts/public.html"
        ).compile()

        #expect(result.swift != nil)
        #expect(!result.hasErrors)
        #expect(result.diagnostics.map(\.severity) == [.warning])
        #expect(result.diagnostics.first?.position.description == "1:26")
    }

    /// Pinned over every rejected, warning-only, clean and PENDING input in the
    /// corpus, so a stage added later cannot yield `nil` Swift with no error
    /// (or Swift beside one) without this failing.
    @Test("Swift is nil exactly when an error was reported", arguments: GoldenFixture.all)
    func swiftIsNilExactlyWhenAnErrorWasReported(fixture: GoldenFixture) throws {
        let result = TemplateCompiler(source: try fixture.source(), path: "\(fixture.name).html").compile()

        #expect((result.swift == nil) == result.hasErrors)
    }

    @Test("diagnostics carry the path as their file")
    func diagnosticsCarryThePathAsTheirFile() {
        let result = TemplateCompiler(source: "<h1>{ post.title", path: "posts/show.html").compile()

        #expect(result.diagnostics.map(\.file) == ["posts/show.html"])
        #expect(
            Diagnostic.render(result.diagnostics) == """
                posts/show.html:1:5: error: Unterminated '{ … }' interpolation
                    1 | <h1>{ post.title
                      |     ^
                """
        )
    }

    @Test("pragmaFile reaches the pragmas and the header")
    func pragmaFileReachesThePragmasAndTheHeader() throws {
        let result = TemplateCompiler(
            source: "@template(title: String)\n<h1>{ title }</h1>",
            path: "posts/show.html",
            pragmaFile: "posts.show.html"
        ).compile()

        let swift = try #require(result.swift)
        let pragmas = swift.split(separator: "\n").filter { $0.contains("#sourceLocation(file:") }
        #expect(!pragmas.isEmpty)
        #expect(pragmas.allSatisfy { $0.contains(#""posts.show.html""#) })
        #expect(!swift.contains("posts/show.html"))
        let header = try #require(swift.split(separator: "\n").first)
        #expect(header.contains("posts.show.html"))
        #expect(swift.contains("struct PostsShow: Template {"))
    }

    @Test("diagnosticsFile reaches the diagnostics while path names the type")
    func diagnosticsFileReachesTheDiagnostics() throws {
        let failing = TemplateCompiler(
            source: "<h1>{ post.title",
            path: "posts/show.html",
            pragmaFile: "posts.show.html",
            diagnosticsFile: "/abs/app/views/posts/show.html"
        ).compile()

        #expect(failing.diagnostics.map(\.file) == ["/abs/app/views/posts/show.html"])
        #expect(
            Diagnostic.render(failing.diagnostics).hasPrefix(
                "/abs/app/views/posts/show.html:1:5: error: ")
        )

        let clean = TemplateCompiler(
            source: "@template(title: String)\n<h1>{ title }</h1>",
            path: "posts/show.html",
            pragmaFile: "posts.show.html",
            diagnosticsFile: "/abs/app/views/posts/show.html"
        ).compile()
        let swift = try #require(clean.swift)
        #expect(swift.contains("struct PostsShow: Template {"))
    }

    @Test("omitting pragmaFile and diagnosticsFile is the same as passing path", arguments: GoldenFixture.all)
    func defaultsAreThePath(fixture: GoldenFixture) throws {
        let source = try fixture.source()
        let path = "\(fixture.name).html"
        let implicit = TemplateCompiler(source: source, path: path).compile()
        let explicit = TemplateCompiler(
            source: source, path: path, pragmaFile: path, diagnosticsFile: path
        ).compile()

        #expect(implicit.swift == explicit.swift)
        #expect(Diagnostic.render(implicit.diagnostics) == Diagnostic.render(explicit.diagnostics))
    }
}

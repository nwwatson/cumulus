import Testing

@testable import CumulusTemplates

/// Diagnostics (#8): the `file:line:col: severity: message` line an editor
/// parses, plus the source line and a caret under the column.
@Suite("Diagnostic rendering")
struct DiagnosticTests {
    private static func position(_ line: Int, _ column: Int) -> SourcePosition {
        SourcePosition(line: line, column: column, offset: 0)
    }

    @Test("an error renders file:line:col: error: message")
    func errorRendersFileLineColumnSeverityMessage() throws {
        let error = LexError.unclosedBlock(keyword: .if, position: Self.position(14, 8))
        let diagnostic = Diagnostic(error, file: "posts/show.html", source: nil)
        let first = try #require(diagnostic.render().split(separator: "\n").first)

        #expect(first == "posts/show.html:14:8: error: Unclosed '@if' block — expected '}'")
        #expect(diagnostic.severity == .error)
        #expect(diagnostic.description == diagnostic.render())
    }

    @Test("the snippet shows the line and a caret under the column")
    func snippetShowsTheLineAndCaretUnderTheColumn() {
        let source =
            Array(repeating: "", count: 13).joined(separator: "\n") + "\n  @if let user = currentUser {\n"
        let error = LexError.unclosedBlock(keyword: .if, position: Self.position(14, 3))
        let rendered = Diagnostic(error, file: "posts/show.html", source: source).render()

        #expect(
            rendered == """
                posts/show.html:14:3: error: Unclosed '@if' block — expected '}'
                   14 |   @if let user = currentUser {
                      |   ^
                """
        )
    }

    @Test("a warning uses the warning word")
    func warningUsesTheWarningWord() throws {
        let warning = CodegenWarning.unusedChildren(position: Self.position(1, 11))
        let diagnostic = Diagnostic(warning, file: "layouts/public.html", source: "@template(children: Slot)")
        let lines = diagnostic.render().split(separator: "\n", omittingEmptySubsequences: false)

        #expect(diagnostic.severity == .warning)
        #expect(lines.count == 3)
        #expect(lines[0] == "layouts/public.html:1:11: warning: \(warning.message)")
        #expect(lines[1] == "    1 | @template(children: Slot)")
        #expect(lines[2] == "      |           ^")
    }

    @Test("no source means no snippet")
    func noSourceMeansNoSnippet() {
        let error = LexError.unterminatedInterpolation(position: Self.position(2, 5))
        #expect(
            Diagnostic(error, file: "a.html", source: nil).render()
                == "a.html:2:5: error: Unterminated '{ … }' interpolation"
        )
    }

    @Test("a line beyond the source means no snippet")
    func lineBeyondTheSourceMeansNoSnippet() {
        let error = LexError.unterminatedInterpolation(position: Self.position(9, 1))
        let diagnostic = Diagnostic(error, file: "a.html", source: "one\ntwo")

        #expect(diagnostic.snippet == nil)
        #expect(diagnostic.render() == "a.html:9:1: error: Unterminated '{ … }' interpolation")
    }

    @Test("a CRLF source snippets the right line")
    func crlfSourceSnippetsTheRightLine() {
        let error = LexError.unterminatedInterpolation(position: Self.position(2, 2))
        let diagnostic = Diagnostic(error, file: "a.html", source: "a\r\nb{ x")

        #expect(diagnostic.snippet == "b{ x")
        #expect(
            diagnostic.render() == """
                a.html:2:2: error: Unterminated '{ … }' interpolation
                    2 | b{ x
                      |  ^
                """
        )
    }

    @Test("tabs render as one space so the caret aligns")
    func tabsRenderAsOneSpaceSoTheCaretAligns() {
        let error = LexError.unterminatedInterpolation(position: Self.position(1, 3))
        let diagnostic = Diagnostic(error, file: "a.html", source: "\t\t{ x")

        #expect(diagnostic.snippet == "  { x")
        #expect(
            diagnostic.render() == """
                a.html:1:3: error: Unterminated '{ … }' interpolation
                    1 |   { x
                      |   ^
                """
        )
    }

    @Test("a wide line number widens the gutter")
    func wideLineNumbersWidenTheGutter() {
        let diagnostic = Diagnostic(
            severity: .error,
            message: "Boom",
            file: "a.html",
            position: Self.position(123_456, 2),
            snippet: "xy"
        )
        #expect(
            diagnostic.render() == """
                a.html:123456:2: error: Boom
                123456 | xy
                       |  ^
                """
        )
    }

    @Test("collect sorts by position and keeps an error before a warning at the same one")
    func collectSortsByPositionThenKeepsErrorBeforeWarning() {
        let collected = Diagnostic.collect(
            errors: [
                CodegenError.interpolationInsideTag(position: Self.position(3, 2)),
                CodegenError.undeclaredChildren(position: Self.position(1, 11)),
            ],
            warnings: [
                .unusedChildren(position: Self.position(1, 11)),
                .unusedChildren(position: Self.position(1, 1)),
            ],
            file: "a.html",
            source: nil
        )

        #expect(
            collected.map(\.position) == [
                Self.position(1, 1), Self.position(1, 11), Self.position(1, 11), Self.position(3, 2),
            ])
        #expect(collected.map(\.severity) == [.warning, .error, .warning, .error])
        #expect(collected.allSatisfy { $0.file == "a.html" })
    }

    @Test("render joins blocks with one newline")
    func renderJoinsBlocksWithOneNewline() {
        let first = Diagnostic(
            severity: .error, message: "One", file: "a.html", position: Self.position(1, 1), snippet: "x")
        let second = Diagnostic(
            severity: .warning, message: "Two", file: "a.html", position: Self.position(2, 1), snippet: nil)

        #expect(
            Diagnostic.render([first, second]) == """
                a.html:1:1: error: One
                    1 | x
                      | ^
                a.html:2:1: warning: Two
                """
        )
    }
}

/// One problem in one template, ready to print: severity, the template's
/// path, the position to point at, the message, and the source line the
/// position is on.
///
/// `render()` is the product. Its first line is
/// `file:line:column: severity: message` and nothing else, the shape `swiftc`
/// writes, so editors and build-log parsers pick it up; below it sit the
/// source line and a caret under the column:
///
/// ```
/// posts/show.html:14:8: error: Unclosed '@if' block — expected '}'
///    14 |   @if let user = currentUser {
///       |        ^
/// ```
///
/// Rails analogue: `ActionView::Template::Error#annotated_source_code`, which
/// likewise prints the template's lines around the failure. The divergence is
/// that this is reported at build time, for every problem codegen can see,
/// rather than raised at first render.
public struct Diagnostic: Equatable, Sendable, CustomStringConvertible {
    /// How serious a diagnostic is. An error means no Swift is produced; a
    /// warning never stops compilation. The raw values are the wire format:
    /// they are the word `render()` writes after the position.
    public enum Severity: String, Equatable, Sendable {
        case error
        case warning
    }

    public let severity: Severity
    /// One sentence, no trailing period — what follows `severity: `.
    public let message: String
    /// The template's path as the developer sees it — by default the same
    /// string codegen writes into `#sourceLocation(file:)`; the build tool
    /// passes the template's real path here and a unique name to the pragma
    /// — see `PragmaFileName`.
    public let file: String
    /// Where the caret points: the line and column `render()` writes.
    public let position: SourcePosition
    /// The source line `position` is on, line terminator stripped, tabs
    /// rendered as one space so the caret lands where the column says;
    /// `nil` when no source was supplied or the line does not exist.
    public let snippet: String?

    public init(
        severity: Severity,
        message: String,
        file: String,
        position: SourcePosition,
        snippet: String?
    ) {
        self.severity = severity
        self.message = message
        self.file = file
        self.position = position
        self.snippet = snippet
    }

    /// An error from any compiler stage — `LexError`, `ParseError` or
    /// `CodegenError` — with its snippet taken from `source`.
    public init(_ error: any TemplateDiagnostic, file: String, source: String?) {
        self.init(
            severity: .error,
            message: error.message,
            file: file,
            position: error.position,
            snippet: Self.snippet(of: source, line: error.position.line)
        )
    }

    /// A codegen warning, with its snippet taken from `source`.
    public init(_ warning: CodegenWarning, file: String, source: String?) {
        self.init(
            severity: .warning,
            message: warning.message,
            file: file,
            position: warning.position,
            snippet: Self.snippet(of: source, line: warning.position.line)
        )
    }

    /// The diagnostic line, then — when there is a snippet — the source line
    /// under a right-aligned line-number gutter and a caret under the column.
    public func render() -> String {
        let header = "\(file):\(position.line):\(position.column): \(severity.rawValue): \(message)"
        guard let snippet else { return header }

        let number = String(position.line)
        let width = max(5, number.count)
        let gutter = String(repeating: " ", count: width - number.count) + number
        let blank = String(repeating: " ", count: width)
        let caret = String(repeating: " ", count: max(0, position.column - 1)) + "^"
        return "\(header)\n\(gutter) | \(snippet)\n\(blank) | \(caret)"
    }

    public var description: String { render() }

    /// Every diagnostic for one template, ordered by position (stable, so
    /// an error and a warning at the same position keep the order given:
    /// errors first). The one composition rule; `TemplateCompiler` and the
    /// golden harness both call it.
    public static func collect(
        errors: [any TemplateDiagnostic],
        warnings: [CodegenWarning],
        file: String,
        source: String?
    ) -> [Diagnostic] {
        let unsorted =
            errors.map { Diagnostic($0, file: file, source: source) }
            + warnings.map { Diagnostic($0, file: file, source: source) }
        return unsorted.enumerated()
            .sorted { lhs, rhs in
                let left = (lhs.element.position.line, lhs.element.position.column, lhs.offset)
                let right = (rhs.element.position.line, rhs.element.position.column, rhs.offset)
                return left < right
            }
            .map(\.element)
    }

    /// Rendered diagnostics, one block after another with no blank line
    /// between them.
    public static func render(_ diagnostics: [Diagnostic]) -> String {
        diagnostics.map { $0.render() }.joined(separator: "\n")
    }

    /// Line `line` (1-based) of `source`, split on `Character.isNewline` —
    /// the predicate `Cursor` counts lines with, so a `\r\n` is one break and
    /// the numbers agree with every position the lexer hands out.
    private static func snippet(of source: String?, line: Int) -> String? {
        guard let source, line >= 1 else { return nil }
        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard line <= lines.count else { return nil }
        return String(lines[line - 1].map { $0 == "\t" ? " " : $0 })
    }
}

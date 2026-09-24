/// A point in a template's source text.
///
/// Every token and every `LexError` carries one, so a diagnostic can name the
/// template line and column an app developer sees in their editor. The Rails
/// analogue is the `(file, line)` pair ERB threads into the compiled ruby;
/// Cumulus additionally needs the column for its own `Diagnostic` renderer
/// (#8), which prints `file:line:column` and a caret. `#sourceLocation`
/// carries only the line, so a swiftc column is always the generated
/// statement's, never the template's.
///
/// Columns count `Character`s (grapheme clusters), not bytes or UTF-16 code
/// units, so a caret lands where a human counts it in prose. Editors that
/// count UTF-16 will disagree on lines containing emoji or combining marks.
public struct SourcePosition: Equatable, Sendable, CustomStringConvertible {
    /// 1-based line number.
    public let line: Int
    /// 1-based column, counted in `Character`s.
    public let column: Int
    /// 0-based `Character` offset from the start of the source.
    public let offset: Int

    public init(line: Int, column: Int, offset: Int) {
        self.line = line
        self.column = column
        self.offset = offset
    }

    /// `line:column` — the unit #8 formats into `file:line:col: error: …`.
    public var description: String { "\(line):\(column)" }
}

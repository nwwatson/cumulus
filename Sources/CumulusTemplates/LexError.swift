/// A template the lexer could not scan.
///
/// Each case names the construct that failed and carries the position to
/// point at, which is what #8 formats into `file:line:col: error: message`.
/// ERB's analogue is a bare `SyntaxError`; the divergence is that Cumulus
/// reports the template construct, never the Swift inside it — the Swift
/// compiler type-checks that later through `#sourceLocation`.
public enum LexError: TemplateDiagnostic, Equatable, Sendable {
    /// A `{ … }` interpolation that never closes. Position: the opening `{`.
    case unterminatedInterpolation(position: SourcePosition)
    /// `@template(`, `@layout(`, `@slot(` or `@fill(` whose argument list
    /// never closes.
    /// Position: the `@`.
    case unterminatedArgumentList(construct: HeaderConstruct, position: SourcePosition)
    /// A Swift string literal inside a captured expression that never closes.
    /// Position: the opening quote.
    case unterminatedStringLiteral(position: SourcePosition)
    /// A Swift `/* … */` comment inside a captured expression that never
    /// closes. Position: the opening `/*`.
    case unterminatedBlockComment(position: SourcePosition)
    /// A `}` in HTML text with no open block. Position: the brace.
    case unmatchedClosingBrace(position: SourcePosition)
    /// An `else` written without its `@` right after the `}` of an `@if` or
    /// `@else` block: `} else {`, or `} else if x {`. Left as text, its `{`
    /// would open an interpolation and hand the arm's markup to swiftc, whose
    /// error says nothing about the missing `@`. Position: the `else`;
    /// `isElseIf`: which of the two to write instead.
    ///
    /// The cost is a page that really says "else" there, before a `{ … }`:
    /// it writes the word as `{ "else" }`.
    case elseMissingAtSign(isElseIf: Bool, position: SourcePosition)
    /// A directive whose Swift runs to the end of the file without reaching
    /// the `{` that opens its block. Position: the `@`.
    case directiveMissingBlock(keyword: DirectiveKeyword, position: SourcePosition)
    /// A block still open at the end of the template. Position: the `@` of
    /// the directive that opened it, which is the line a developer must edit.
    case unclosedBlock(keyword: DirectiveKeyword, position: SourcePosition)
    /// A `@fill(name)` not followed by the `{` that opens its block.
    /// Position: the `@`.
    case fillMissingBlock(name: String, position: SourcePosition)
    /// A `@fill(name) {` block still open at the end of the template.
    /// Position: the `@` of the `@fill`, which is the line a developer must
    /// edit.
    case unclosedFill(name: String, position: SourcePosition)
    /// A component attribute with no value. Props are typed, so there are no
    /// boolean bare attributes. Position: the attribute name.
    case componentAttributeMissingValue(
        attribute: String,
        component: String,
        position: SourcePosition
    )
    /// A component attribute whose name cannot be a Swift argument label
    /// because it starts with a digit. Position: the attribute name.
    case componentAttributeInvalidName(
        attribute: String,
        component: String,
        position: SourcePosition
    )
    /// A component attribute whose `={ … }` expression never closes.
    /// Position: the opening `{`, which is where the developer must edit —
    /// the tag's missing `>` is a consequence, not the fault.
    case unterminatedAttributeExpression(
        attribute: String,
        component: String,
        position: SourcePosition
    )
    /// A component tag that never reaches `>` or `/>`. Position: the `<`.
    case unterminatedComponentTag(name: String, position: SourcePosition)

    /// Which paren-delimited construct failed: a header, or a named-slot
    /// construct (ADR 0009).
    public enum HeaderConstruct: String, Equatable, Sendable {
        case template
        case layout
        case slot
        case fill

        /// How the construct is written in a template.
        public var syntax: String { "@\(rawValue)(…)" }
    }

    /// Where to point the caret.
    public var position: SourcePosition {
        switch self {
        case .unterminatedInterpolation(let position),
            .unterminatedStringLiteral(let position),
            .unterminatedBlockComment(let position),
            .unmatchedClosingBrace(let position):
            return position
        case .elseMissingAtSign(_, let position),
            .unterminatedArgumentList(_, let position),
            .directiveMissingBlock(_, let position),
            .unclosedBlock(_, let position),
            .fillMissingBlock(_, let position),
            .unclosedFill(_, let position),
            .unterminatedComponentTag(_, let position):
            return position
        case .componentAttributeMissingValue(_, _, let position),
            .componentAttributeInvalidName(_, _, let position),
            .unterminatedAttributeExpression(_, _, let position):
            return position
        }
    }

    /// One sentence naming the construct, with no trailing period, ready to
    /// follow `file:line:col: error: `.
    public var message: String {
        switch self {
        case .unterminatedInterpolation:
            return "Unterminated '{ … }' interpolation"
        case .unterminatedArgumentList(let construct, _):
            return "Unterminated '\(construct.syntax)' — the argument list is never closed"
        case .unterminatedStringLiteral:
            return "Unterminated Swift string literal in a template expression"
        case .unterminatedBlockComment:
            return "Unterminated Swift '/* … */' comment in a template expression"
        case .unmatchedClosingBrace:
            return "Unmatched '}' — escape literal braces as \\}"
        case .elseMissingAtSign(let isElseIf, _):
            let word = isElseIf ? "else if" : "else"
            return "'\(word)' is missing its '@' — write '@\(word)'"
        case .directiveMissingBlock(let keyword, _):
            return "'@\(keyword.rawValue)' is missing its '{' block"
        case .unclosedBlock(let keyword, _):
            return "Unclosed '@\(keyword.rawValue)' block — expected '}'"
        case .fillMissingBlock(let name, _):
            return "'@fill(\(name))' is missing its '{' block"
        case .unclosedFill(let name, _):
            return "Unclosed '@fill(\(name))' block — expected '}'"
        case .componentAttributeMissingValue(let attribute, let component, _):
            return
                "Attribute '\(attribute)' on <\(component)> has no value — component props are "
                + "typed, so write \(attribute)={ expr } or \(attribute)=\"literal\""
        case .componentAttributeInvalidName(let attribute, let component, _):
            return
                "Attribute '\(attribute)' on <\(component)> cannot start with a digit — it becomes "
                + "a Swift argument label, which must start with a letter or '_'"
        case .unterminatedAttributeExpression(let attribute, let component, _):
            return
                "Unterminated '={ … }' expression for attribute '\(attribute)' on "
                + "<\(component)> — expected '}'"
        case .unterminatedComponentTag(let name, _):
            return "Unterminated <\(name)> tag — expected '>' or '/>'"
        }
    }
}

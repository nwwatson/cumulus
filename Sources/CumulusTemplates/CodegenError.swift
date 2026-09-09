/// A template the code generator could not turn into Swift.
///
/// The third sibling of `LexError` and `ParseError`: those name lexical and
/// structural failures, this one names the two ways an otherwise well-formed
/// tree cannot become a `Template` struct today — a construct whose codegen
/// has not landed, and a view path with no type name in it.
///
/// Nothing here is a *type* error. Wrong prop types, unknown members and
/// mistyped conditions are the Swift compiler's job downstream, reached at the
/// template's own line through `#sourceLocation` (ADR 0002).
public enum CodegenError: TemplateDiagnostic, Equatable, Sendable {
    /// A construct the emitter deliberately refuses until its issue lands.
    /// Position: the node's own position, so the message points at the
    /// template line that has to change or wait.
    case notYetSupported(construct: Construct, position: SourcePosition)
    /// A view path that yields no legal Swift identifier (`///.html`).
    /// Position: 1:1 — the fault is the file's name, not anything inside it.
    case unnameablePath(path: String)

    /// A construct `TemplateCodegen` does not emit yet, named as a value
    /// rather than a string so the harness can match on exactly one case.
    public enum Construct: Equatable, Sendable {
        /// `@layout(…)` — awaits #6.
        case layout
        /// `@children` — awaits #6.
        case children
        /// `<Card …>` — awaits #7.
        case component(name: String)
    }

    /// Where to point the caret.
    public var position: SourcePosition {
        switch self {
        case .notYetSupported(_, let position):
            return position
        case .unnameablePath:
            return SourcePosition(line: 1, column: 1, offset: 0)
        }
    }

    /// One sentence naming the construct, with no trailing period, ready to
    /// follow `file:line:col: error: `.
    public var message: String {
        switch self {
        case .notYetSupported(let construct, _):
            switch construct {
            case .layout:
                return "'@layout(…)' is not compiled yet — #6 lands layouts"
            case .children:
                return "'@children' is not compiled yet — #6 lands slots"
            case .component(let name):
                return "'<\(name)>' is not compiled yet — #7 lands components"
            }
        case .unnameablePath(let path):
            return "'\(path)' yields no type name — a view path needs at least one letter or digit"
        }
    }
}

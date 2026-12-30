/// What opened a `{ … }` block: a control-flow directive, or a
/// `@fill(name)` (ADR 0009). The lexer and the parser both track open blocks
/// by it, so a refusal names the block the author wrote.
public enum BlockOpener: Equatable, Sendable {
    case directive(DirectiveKeyword)
    case fill(name: String)

    /// How the opener is written in a template: `@if`, `@fill(head)`.
    public var syntax: String {
        switch self {
        case .directive(let keyword): return "@\(keyword.rawValue)"
        case .fill(let name): return "@fill(\(name))"
        }
    }
}

/// A control-flow directive keyword — the `@`-prefixed sigil that introduces
/// literal Swift (ADR 0002). The ERB analogue is `<% … %>`; the divergence is
/// that what follows is Swift source the lexer never interprets.
public enum DirectiveKeyword: String, Equatable, Sendable, CaseIterable {
    case `if`
    case `else`
    case `for`
    case `while`
    case `switch`
    case `case`
    case `default`
}

/// Lexical tokens for the Cumulus template language (M0 seed: text and
/// interpolation; @-directives, component tags, and the @template header
/// land next — see docs/adr/0002).
public enum Token: Equatable, Sendable {
    case text(String)
    /// `{ expr }` — the Swift expression source, whitespace-trimmed.
    case interpolation(String)
}

public struct LexError: Error, Equatable, Sendable {
    public let message: String
    /// Character offset into the source where the error was detected.
    public let offset: Int

    public init(message: String, offset: Int) {
        self.message = message
        self.offset = offset
    }
}

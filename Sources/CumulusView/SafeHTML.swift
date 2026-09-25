/// HTML that is explicitly trusted for raw output.
///
/// Templates have no raw() escape hatch: `{ expr }` interpolation always
/// escapes, and the ONLY way to emit unescaped markup is to hold a value of
/// this type (e.g. sanitized rich text). That is the framework's XSS policy
/// (ADR 0002).
///
/// Rails analogue: `ActiveSupport::SafeBuffer` and `String#html_safe`. The
/// divergence is the point: Rails carries safety as a *flag* on a string, so
/// any `String` can be laundered into safe markup at any point in a view and
/// the compiler cannot tell. Here safety is a *type*, so a value must be
/// wrapped once, on purpose, and every method that emits raw markup says so
/// in its signature.
///
/// The type stays deliberately awkward to construct. It must **not** gain:
///
/// - `ExpressibleByStringLiteral` — a string literal in template-facing code
///   must bind unambiguously to `StaticString` (see `HTMLBuffer.raw`), and a
///   literal that silently becomes trusted markup is the flag model again.
/// - `CustomStringConvertible` — that would make it eligible for
///   `HTMLBuffer.text`'s escaping overload, so trusted markup would render
///   double-escaped depending on which overload won.
/// - `+`, interpolation builders, or any other convenient way to assemble one
///   from untrusted pieces.
public struct SafeHTML: Sendable, Equatable {
    /// The trusted markup, verbatim.
    public let value: String

    /// The caller asserts this markup is safe (already sanitized or
    /// framework-generated). Name is deliberately loud.
    ///
    /// Rails analogue: `String#html_safe` — with the label at the call site
    /// rather than a method name that reads like a question.
    public init(trusted value: String) {
        self.value = value
    }
}

/// Stored as a bare string — the markup, not its trusted-ness (ADR 0013,
/// Consequences). Decoding re-trusts it on purpose: a document store only
/// ever holds markup the app itself wrote as `SafeHTML` or that the Rails
/// side sanitized before export, so the value that comes back is the value
/// that went in. Rails analogue: an `html_safe` column value read back and
/// marked safe again by the model.
extension SafeHTML: Codable {
    public init(from decoder: any Decoder) throws {
        self.init(trusted: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

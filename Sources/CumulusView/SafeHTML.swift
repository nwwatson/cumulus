/// HTML that is explicitly trusted for raw output.
///
/// Templates have no raw() escape hatch: `{ expr }` interpolation always
/// escapes, and the ONLY way to emit unescaped markup is to hold a value of
/// this type (e.g. sanitized rich text). That is the framework's XSS policy.
public struct SafeHTML: Sendable, Equatable {
    public let value: String

    /// The caller asserts this markup is safe (already sanitized or
    /// framework-generated). Name is deliberately loud.
    public init(trusted value: String) {
        self.value = value
    }
}

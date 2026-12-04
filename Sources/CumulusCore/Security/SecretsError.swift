/// Why `app.cumulus.secrets.configure()` refused to boot (ADR 0029
/// decision 1). The description names the variable and how to make a value;
/// it never contains the value.
public enum SecretsError: Error, Equatable, CustomStringConvertible {
    /// `variable` is unset or empty in an environment other than development
    /// and testing.
    case missing(variable: String, environment: String)

    /// `variable` is set but has fewer than 32 bytes; `bytes` is how many it
    /// has.
    case tooShort(variable: String, bytes: Int)

    public var description: String {
        switch self {
        case .missing(let variable, let environment):
            "\(variable) is not set; the \(environment) environment needs it to sign cookies. "
                + "Set it to a random value of at least 32 bytes, such as the output of `openssl rand -hex 64`."
        case .tooShort(let variable, let bytes):
            "\(variable) has \(bytes) bytes; it must have at least 32 bytes. "
                + "Use a random value such as the output of `openssl rand -hex 64`."
        }
    }
}

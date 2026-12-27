/// A problem with one of the app's secret keys: why
/// `app.cumulus.secrets.configure()` (`SECRET_KEY_BASE`, ADR 0029 decision 1)
/// or `app.cumulus.secrets.configureEncryption()` (`ENCRYPTION_KEY`, ADR 0073
/// decision 2) refused to boot, or that a feature needing a key ran when its
/// call was not made. The description names the variable and how to make a
/// value, or the call to add; it never contains the value.
public enum SecretsError: Error, Equatable, CustomStringConvertible {
    /// `variable` is unset or empty in an environment other than development
    /// and testing.
    case missing(variable: String, environment: String)

    /// `variable` is set but has fewer than 32 bytes; `bytes` is how many it
    /// has.
    case tooShort(variable: String, bytes: Int)

    /// `feature` needs a key whose call was not made: `configure()` for
    /// cookies, form tokens, `SignedMessage` and `secrets.key(for:)`,
    /// `configureEncryption()` for
    /// `EncryptedString`. Thrown when the feature runs (`StartFormToken`
    /// makes it a 500; signing a `SignedMessage` or encrypting and
    /// decrypting an `EncryptedString` throws it to the caller), not at boot.
    case notConfigured(feature: String)

    /// `variable` has the same value as `SECRET_KEY_BASE` outside development
    /// and testing. The two must differ, so that changing `SECRET_KEY_BASE`
    /// to sign everyone out does not also make every stored secret
    /// unreadable (ADR 0073 decision 2).
    case sameAsSecretKeyBase(variable: String)

    public var description: String {
        switch self {
        case .missing(let variable, let environment):
            "\(variable) is not set; the \(environment) environment needs it to \(Self.purpose(of: variable)). "
                + "Set it to a random value of at least 32 bytes, such as the output of `openssl rand -hex 64`."
        case .tooShort(let variable, let bytes):
            "\(variable) has \(bytes) bytes; it must have at least 32 bytes. "
                + "Use a random value such as the output of `openssl rand -hex 64`."
        case .notConfigured(let feature) where feature == Self.encryptedFeature:
            "\(feature) needs the app's encryption key: call try app.cumulus.secrets.configureEncryption() "
                + "in configure. It reads ENCRYPTION_KEY outside development and testing."
        case .notConfigured(let feature):
            "\(feature) needs the app's secret key: call try app.cumulus.secrets.configure() in configure, "
                + "before app.cumulus.routes(_:). It reads SECRET_KEY_BASE outside development and testing."
        case .sameAsSecretKeyBase(let variable):
            "\(variable) has the same value as SECRET_KEY_BASE; it must be a different value, so that "
                + "changing SECRET_KEY_BASE to sign everyone out does not make stored secrets unreadable. "
                + "Use a separate random value such as the output of `openssl rand -hex 64`."
        }
    }

    /// The feature name ``notConfigured(feature:)`` carries for an
    /// `EncryptedString` used without `configureEncryption()`.
    static let encryptedFeature = "EncryptedString"

    /// What `variable` is for, as the end of the ``missing(variable:environment:)``
    /// sentence. `SECRET_KEY_BASE`'s wording is the one ADR 0029 shipped;
    /// the only other variable read is `ENCRYPTION_KEY`.
    private static func purpose(of variable: String) -> String {
        variable == "SECRET_KEY_BASE" ? "sign cookies" : "encrypt EncryptedString fields"
    }
}

import Foundation
import Vapor

extension Application.Cumulus {
    /// The app's secret key, which signs cookies (ADR 0029 decision 1) and
    /// ``SignedMessage`` tokens (ADR 0041 decision 1).
    ///
    /// Rails analogue: `Rails.application.secret_key_base`.
    public var secrets: Secrets {
        Secrets(application: application)
    }

    /// The `app.cumulus.secrets` namespace (see ``Application/Cumulus/secrets``).
    public struct Secrets: Sendable {
        /// The application this namespace configures.
        public let application: Application

        /// Reads `SECRET_KEY_BASE` and turns on signed cookies
        /// (`req.signedCookies`), flash (`req.flash`, `context.flash`), form
        /// tokens (`StartFormToken`, `context.csrfTokenField`) and signed
        /// messages (``SignedMessage/sign(with:now:)``, ``verify(_:as:now:)``).
        ///
        /// Rails analogue: `secret_key_base`, with `cookies.signed` and
        /// `flash` switched on. Call it in `configure`, before
        /// `app.cumulus.routes(_:)`:
        ///
        /// ```swift
        /// try app.cumulus.secrets.configure()        // SECRET_KEY_BASE
        /// if app.environment == .testing { app.passwords.use(.bcrypt(cost: 4)) }
        /// try app.cumulus.routes(Routes.self)
        /// ```
        ///
        /// Passwords are Vapor's `req.password.async`; there is no Cumulus
        /// wrapper. The bcrypt line keeps tests fast (cost 4 instead of 12).
        ///
        /// - Development and testing use a fixed, public key and never read
        ///   the variable; their cookies are not `Secure`.
        /// - Every other environment throws ``SecretsError`` when the variable
        ///   is unset, empty or shorter than 32 bytes
        ///   (`openssl rand -hex 64` makes one). Its cookies are `Secure` and
        ///   named with the `__Host-` prefix.
        /// - `App assets build` reads nothing and turns nothing on (ADR 0018's
        ///   check), so a Docker build stage needs no secrets.
        ///
        /// `routes(_:)` throws when a route is not GET and this was not
        /// called. An app with only GET routes boots without it; signed
        /// cookies and flash then read as empty, writing one logs an error
        /// and sends nothing, `StartFormToken` throws
        /// ``SecretsError/notConfigured(feature:)`` (a 500), signing a
        /// ``SignedMessage`` throws the same error, and verifying one
        /// answers `nil`.
        ///
        /// It installs the middleware that writes the cookies at
        /// `.beginning`, outside Vapor's `ErrorMiddleware`, so a thrown
        /// redirect keeps them. Replacing `app.middleware` wholesale
        /// afterwards removes it. Calling it twice is harmless; the second
        /// call does nothing.
        public func configure() throws {
            try configure(reading: Environment.get("SECRET_KEY_BASE"))
        }

        /// ``configure()`` with `value` in place of the process environment,
        /// so tests need not set a variable every suite would see.
        func configure(reading value: String?) throws {
            guard state == nil else { return }
            if AssetBootHandler.isAssetsCommand(application.environment.arguments) {
                application.storage[SecretsStateKey.self] = .skipped
                application.logger.debug(
                    "assets command: SECRET_KEY_BASE is not read and signed cookies are off")
                return
            }
            let environment = application.environment
            let base: String
            let secure: Bool
            if environment == .development || environment == .testing {
                base = Self.publicDevelopmentKey
                secure = false
            } else {
                guard let value, !value.isEmpty else {
                    throw SecretsError.missing(variable: Self.variable, environment: environment.name)
                }
                guard value.utf8.count >= Self.minimumBytes else {
                    throw SecretsError.tooShort(variable: Self.variable, bytes: value.utf8.count)
                }
                base = value
                secure = true
            }
            application.storage[SecretsStateKey.self] = .ready(
                key: Self.cookieKey(from: base), secure: secure, messages: MessageKeys(base: base))
            application.middleware.use(SignedCookiesMiddleware(), at: .beginning)
        }

        /// What ``configure()`` stored: `nil` when it was not called.
        var state: SecretsState? {
            application.storage[SecretsStateKey.self]
        }

        /// The cookie-signing key, derived from `base` with HKDF so another
        /// use of the same secret gets its own key.
        static func cookieKey(from base: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(
                inputKeyMaterial: SymmetricKey(data: Data(base.utf8)),
                info: Data("cumulus signed cookie".utf8), outputByteCount: 32)
        }

        static let variable = "SECRET_KEY_BASE"
        static let minimumBytes = 32

        /// The key development and testing sign with. It is public on
        /// purpose (ADR 0029 decision 1): those environments must boot with
        /// no setup, and their cookies protect nothing.
        static let publicDevelopmentKey =
            "cumulus-development-and-testing-only-this-key-is-public-never-use-it-in-production"
    }
}

/// Whether, and how, signed cookies and signed messages are on.
enum SecretsState: Sendable {
    /// Signed cookies and signed messages are on: `key` signs cookies,
    /// `secure` adds `Secure` and the `__Host-` prefix, and `messages`
    /// derives the per-purpose keys ``SignedMessage`` tokens are signed with.
    case ready(key: SymmetricKey, secure: Bool, messages: MessageKeys)

    /// `App assets build`: no key was read and signed cookies and signed
    /// messages are off, but write routes may register.
    case skipped
}

private struct SecretsStateKey: StorageKey {
    typealias Value = SecretsState
}

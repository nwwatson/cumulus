import Foundation
import Vapor

extension Application.Cumulus {
    /// The app's secret keys: `SECRET_KEY_BASE`, which signs cookies (ADR
    /// 0029 decision 1) and ``SignedMessage`` tokens (ADR 0041 decision 1)
    /// and gives the app keys of its own (``Secrets/key(for:)``, ADR 0101),
    /// and the separate `ENCRYPTION_KEY`, which encrypts `EncryptedString`
    /// fields (ADR 0073 decision 2). Each is turned on by its own call.
    ///
    /// Rails analogue: `Rails.application.secret_key_base` and
    /// `config.active_record.encryption.primary_key`.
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
        /// Passwords are hashed by ``Vapor/Request/passwordHasher``, with
        /// Vapor's `app.passwords`. The bcrypt line keeps tests fast (cost 4 instead of 12).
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

        /// A 32-byte key for one purpose of the app's own, derived from
        /// `SECRET_KEY_BASE` (ADR 0101): to store a keyed hash of a reader's
        /// address, say, rather than the address.
        ///
        /// ```swift
        /// let key = try req.application.cumulus.secrets.key(for: "post view ip hash")
        /// let hash = HMAC<SHA256>.authenticationCode(for: Data(ip.utf8), using: key)
        /// ```
        ///
        /// Rails analogue: `Rails.application.key_generator.generate_key(salt)`.
        /// The divergence: it returns a `SymmetricKey`, which Crypto's
        /// functions take directly, not raw bytes.
        ///
        /// One purpose always gives the same key under one `SECRET_KEY_BASE`;
        /// two purposes give unrelated keys, and none gives a key Cumulus
        /// signs cookies or ``SignedMessage`` tokens with. Renaming a purpose
        /// changes its key. Development and testing derive from
        /// ``configure()``'s fixed, public key.
        ///
        /// - Write `purpose` out in the app's code; never take it from a
        ///   request. Keys are cached by purpose, so a request-supplied one
        ///   would grow the cache.
        /// - **Not for data that must be read back.** Changing
        ///   `SECRET_KEY_BASE` changes every key. A stored secret belongs in
        ///   an `EncryptedString` field.
        /// - For a token in a URL, use ``SignedMessage``, which also expires.
        ///
        /// - Throws: ``SecretsError/notConfigured(feature:)`` when
        ///   ``configure()`` was not called, or was skipped for
        ///   `App assets build`.
        ///
        /// Traps, as a programming error, when `purpose` is empty.
        public func key(for purpose: String) throws -> SymmetricKey {
            precondition(!purpose.isEmpty, "secrets.key(for:) needs a non-empty purpose (ADR 0101)")
            guard case .ready(_, _, let keys) = state else {
                throw SecretsError.notConfigured(feature: "secrets.key(for:)")
            }
            return keys.appKey(for: purpose)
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

        // MARK: Encryption (ADR 0073)

        /// Reads `ENCRYPTION_KEY` and turns on `EncryptedString` fields:
        /// encrypting one with `EncryptedString(_:for:of:with:)` and reading
        /// it back with `model.decrypt(_:with:)`.
        ///
        /// Rails analogue: `config.active_record.encryption.primary_key`.
        /// Call it in `configure`, beside ``configure()``; the two are
        /// independent, and an app may call either without the other:
        ///
        /// ```swift
        /// try app.cumulus.secrets.configure()             // SECRET_KEY_BASE: cookies, SignedMessage
        /// try app.cumulus.secrets.configureEncryption()   // ENCRYPTION_KEY: EncryptedString fields
        /// ```
        ///
        /// The AES-256 key is derived from the variable with HKDF, so the
        /// variable itself is never used as a key.
        ///
        /// - Development and testing use a fixed, public key and never read
        ///   the variable.
        /// - Every other environment throws ``SecretsError`` when the variable
        ///   is unset or empty (``SecretsError/missing(variable:environment:)``),
        ///   shorter than 32 bytes (``SecretsError/tooShort(variable:bytes:)``;
        ///   `openssl rand -hex 64` makes one), or equal to `SECRET_KEY_BASE`
        ///   (``SecretsError/sameAsSecretKeyBase(variable:)``): changing
        ///   `SECRET_KEY_BASE` signs everyone out, and must not also make
        ///   every stored secret unreadable.
        /// - `App assets build` reads nothing and turns nothing on, so a
        ///   Docker build stage needs no secrets.
        ///
        /// Without this call, encrypting or decrypting throws
        /// ``SecretsError/notConfigured(feature:)`` with the feature
        /// `"EncryptedString"`. Apps made by `cumulus new` do not call it;
        /// add it when a model first declares an `EncryptedString`. It
        /// installs no middleware. Calling it twice is harmless; the second
        /// call does nothing.
        ///
        /// **There is no key rotation.** No previous keys are kept, so a
        /// changed or lost `ENCRYPTION_KEY` makes every stored
        /// `EncryptedString` fail to decrypt (the documents still load).
        /// Back the variable up with the database. When it is lost, the
        /// operator regenerates what it protected — new secrets, encrypted
        /// under the new key, and whatever outside party held the old ones
        /// (a webhook receiver, a server that cached a public key) told of
        /// the change (ADR 0073 decision 7).
        public func configureEncryption() throws {
            try configureEncryption(
                reading: Environment.get(Self.encryptionVariable),
                secretKeyBase: Environment.get(Self.variable))
        }

        /// ``configureEncryption()`` with `value` and `secretKeyBase` in place
        /// of the process environment, so tests need not set a variable every
        /// suite would see. `package` so CumulusData's tests can configure a
        /// second key.
        package func configureEncryption(reading value: String?, secretKeyBase: String?) throws {
            guard encryptionState == nil else { return }
            if AssetBootHandler.isAssetsCommand(application.environment.arguments) {
                application.storage[EncryptionStateKey.self] = .skipped
                application.logger.debug(
                    "assets command: ENCRYPTION_KEY is not read and encrypted fields are off")
                return
            }
            let environment = application.environment
            let base: String
            if environment == .development || environment == .testing {
                base = Self.publicDevelopmentEncryptionKey
            } else {
                guard let value, !value.isEmpty else {
                    throw SecretsError.missing(
                        variable: Self.encryptionVariable, environment: environment.name)
                }
                guard value.utf8.count >= Self.minimumBytes else {
                    throw SecretsError.tooShort(variable: Self.encryptionVariable, bytes: value.utf8.count)
                }
                guard value != secretKeyBase else {
                    throw SecretsError.sameAsSecretKeyBase(variable: Self.encryptionVariable)
                }
                base = value
            }
            application.storage[EncryptionStateKey.self] = .ready(key: Self.encryptionKey(from: base))
        }

        /// What ``configureEncryption()`` stored: `nil` when it was not called.
        var encryptionState: EncryptionState? {
            application.storage[EncryptionStateKey.self]
        }

        /// Encrypts `plaintext` with AES-256-GCM under a fresh random nonce,
        /// authenticating `associatedData`, and returns the sealed box's
        /// combined bytes (nonce ‖ ciphertext ‖ tag). The cipher behind
        /// `EncryptedString`; `Data` in and out so no `Crypto` type leaves
        /// CumulusCore.
        ///
        /// - Throws: ``SecretsError/notConfigured(feature:)`` when
        ///   ``configureEncryption()`` was not called or was skipped.
        package func seal(_ plaintext: Data, authenticating associatedData: Data) throws -> Data {
            let key = try readyEncryptionKey()
            let box = try AES.GCM.seal(
                plaintext, using: key, nonce: AES.GCM.Nonce(), authenticating: associatedData)
            // A 12-byte nonce always has a combined form; only a custom
            // nonce size leaves it `nil`.
            guard let combined = box.combined else {
                preconditionFailure("AES.GCM.seal with a default nonce produced no combined form")
            }
            return combined
        }

        /// Decrypts `combined` (nonce ‖ ciphertext ‖ tag) sealed by
        /// ``seal(_:authenticating:)`` with the same `associatedData`.
        ///
        /// - Throws: ``SecretsError/notConfigured(feature:)`` when
        ///   ``configureEncryption()`` was not called or was skipped;
        ///   ``EncryptionCipherError/malformed`` when the bytes are not a
        ///   sealed box (fewer than 28); ``EncryptionCipherError/notAuthentic``
        ///   when authentication fails. Nothing else, and it never traps.
        package func open(_ combined: Data, authenticating associatedData: Data) throws -> Data {
            let key = try readyEncryptionKey()
            let box: AES.GCM.SealedBox
            do {
                box = try AES.GCM.SealedBox(combined: combined)
            } catch {
                throw EncryptionCipherError.malformed
            }
            do {
                return try AES.GCM.open(box, using: key, authenticating: associatedData)
            } catch {
                throw EncryptionCipherError.notAuthentic
            }
        }

        private func readyEncryptionKey() throws -> SymmetricKey {
            guard case .ready(let key) = encryptionState else {
                throw SecretsError.notConfigured(feature: SecretsError.encryptedFeature)
            }
            return key
        }

        /// The field-encryption key, derived from `base` with HKDF under its
        /// own label, as ``cookieKey(from:)`` is.
        static func encryptionKey(from base: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(
                inputKeyMaterial: SymmetricKey(data: Data(base.utf8)),
                info: Data("cumulus encrypted field".utf8), outputByteCount: 32)
        }

        static let encryptionVariable = "ENCRYPTION_KEY"

        /// The key development and testing encrypt with. It is public on
        /// purpose (ADR 0073 decision 2): those environments must boot with
        /// no setup, and their data protects nothing.
        static let publicDevelopmentEncryptionKey =
            "cumulus-development-and-testing-only-encryption-key-is-public-never-use-it-in-production"
    }
}

/// Why ``Application/Cumulus/Secrets/open(_:authenticating:)`` refused its
/// input. CumulusData maps each case one-to-one onto `DecryptionFailed.Reason`.
package enum EncryptionCipherError: Error, Equatable, Sendable {
    /// The bytes are too short to be a sealed box.
    case malformed

    /// AES-GCM refused the box: another key, altered bytes, or other
    /// associated data.
    case notAuthentic
}

/// Whether `EncryptedString` fields are on. Separate from ``SecretsState``:
/// ``Application/Cumulus/Secrets/configure()`` and
/// ``Application/Cumulus/Secrets/configureEncryption()`` are independent.
enum EncryptionState: Sendable {
    /// `key` encrypts and decrypts every encrypted field.
    case ready(key: SymmetricKey)

    /// `App assets build`: no key was read and encrypted fields are off.
    case skipped
}

private struct EncryptionStateKey: StorageKey {
    typealias Value = EncryptionState
}

/// Whether, and how, signed cookies and signed messages are on.
enum SecretsState: Sendable {
    /// Signed cookies and signed messages are on: `key` signs cookies,
    /// `secure` adds `Secure` and the `__Host-` prefix, and `messages`
    /// derives the per-purpose keys: those ``SignedMessage`` tokens are signed
    /// with, and the app's own.
    case ready(key: SymmetricKey, secure: Bool, messages: MessageKeys)

    /// `App assets build`: no key was read and signed cookies and signed
    /// messages are off, but write routes may register.
    case skipped
}

private struct SecretsStateKey: StorageKey {
    typealias Value = SecretsState
}

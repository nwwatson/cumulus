import CumulusCore
import Foundation
import Vapor

/// A string stored encrypted. Opaque: the only way to the plaintext is
/// `model.decrypt(_:with:)`, with the app's secrets, on the model that holds
/// it. Declare it as a model field for a secret the app itself generates per
/// record — a webhook's signing secret, a generated private key:
///
/// ```swift
/// @Model("webhooks")
/// struct Webhook {
///     var id: ObjectID
///     var signingSecret: EncryptedString        // or `EncryptedString?`
/// }
///
/// let id = ObjectID()                           // mint the id first: it is bound in
/// var webhook = Webhook(
///     id: id,
///     signingSecret: try EncryptedString(
///         secret, for: \Webhook.signingSecret, of: id, with: req.application.cumulus.secrets))
/// try await webhook.create(on: req.db)
///
/// // in the job that signs with it:
/// let secret = try webhook.decrypt(\.signingSecret, with: job.application.cumulus.secrets)
/// ```
///
/// Rails analogue: `encrypts :signing_secret, deterministic: false`. The
/// divergence (ADR 0073):
///
/// - **No transparent attribute.** The value holds only ciphertext; the
///   plaintext is a fresh `String` returned by `decrypt` at the point of use.
///   Decrypt in the job or signer that needs it, never in a controller that
///   renders.
/// - **Bound to its collection, field and document id.** A value copied into
///   another field, document or collection fails to decrypt
///   (``DecryptionFailed/Reason/notAuthentic``). So mint the document's id
///   before encrypting, and pass the field the value is stored in.
/// - **No deterministic mode, no key rotation, no queries.** A random-nonce
///   ciphertext matches nothing, so a query, sort or update (`.set`) on an
///   encrypted field throws ``UnqueryableField`` when it runs (ADR 0111), and
///   an index or validation rule on one traps, naming the model and field.
///   Encrypted fields are written only by `create` and `save`; to replace
///   the secret, assign a new `EncryptedString` and `save`.
///
/// Stored as the BSON string `"v1:"` + base64 of AES-256-GCM's nonce,
/// ciphertext and tag, under the key `configureEncryption()` derives from
/// `ENCRYPTION_KEY`. Decoding a document reads the string and checks nothing
/// more, so a document whose value no longer decrypts still loads. It reads
/// the field as a `String` field would: a document or an array there fails
/// to decode, while a number or `Bool` loads as its text (the driver's
/// adaptive decoding) and `decrypt` rejects it as malformed.
///
/// `Equatable` compares the ciphertext, so two encryptions of one secret are
/// unequal: every encryption uses a fresh random nonce. Printing, `dump` and
/// `debugPrint` show `EncryptedString([redacted])`, and a template cannot
/// render one (`{ webhook.signingSecret }` does not compile). `JSONEncoder`
/// writes the `v1:` ciphertext, never plaintext — still, do not send it.
///
/// **When not to use one:** a secret an operator types in (an API key for a
/// mail or payment service) belongs in an environment variable, not in the
/// database. Never make an `EncryptedString` a property of a form struct (a
/// client could post an old ciphertext of the same field back), and never
/// put the plaintext in the flash, which is signed, not encrypted.
public struct EncryptedString: Codable, Sendable, Equatable, CustomDebugStringConvertible, CustomReflectable {
    // Deliberately not `CustomStringConvertible`: templates render only
    // `String`, `SafeHTML` and `some CustomStringConvertible`, so without the
    // conformance `{ webhook.signingSecret }` has no overload and does not
    // compile. `print` and interpolation fall back to `debugDescription`.

    /// The stored `v1:` string. Never the plaintext.
    fileprivate let stored: String

    private init(stored: String) {
        self.stored = stored
    }

    /// Encrypts `plaintext` for `field` of the document whose id is `id`.
    ///
    /// ```swift
    /// webhook.signingSecret = try EncryptedString(
    ///     secret, for: \Webhook.signingSecret, of: webhook.id, with: req.application.cumulus.secrets)
    /// ```
    ///
    /// The value decrypts only from that field of that document in that
    /// model's collection. A job or command passes
    /// `application.cumulus.secrets`; no `Request` is needed.
    ///
    /// - Throws: `SecretsError.notConfigured(feature: "EncryptedString")` when
    ///   `app.cumulus.secrets.configureEncryption()` was not called.
    public init<M: Model>(
        _ plaintext: String, for field: KeyPath<M, EncryptedString>, of id: ObjectID,
        with secrets: Application.Cumulus.Secrets
    ) throws {
        try self.init(plaintext, model: M.self, path: Self.path(of: field, in: M.self), id: id, with: secrets)
    }

    /// Encrypts `plaintext` for the optional `field` of the document whose
    /// id is `id`, as the non-optional overload does.
    ///
    /// - Throws: `SecretsError.notConfigured(feature: "EncryptedString")` when
    ///   `app.cumulus.secrets.configureEncryption()` was not called.
    public init<M: Model>(
        _ plaintext: String, for field: KeyPath<M, EncryptedString?>, of id: ObjectID,
        with secrets: Application.Cumulus.Secrets
    ) throws {
        try self.init(plaintext, model: M.self, path: Self.path(of: field, in: M.self), id: id, with: secrets)
    }

    private init<M: Model>(
        _ plaintext: String, model: M.Type, path: String, id: ObjectID,
        with secrets: Application.Cumulus.Secrets
    ) throws {
        let combined = try secrets.seal(
            Data(plaintext.utf8),
            authenticating: Self.associatedData(collection: M.collection, path: path, id: id))
        self.init(stored: Self.prefix + combined.base64EncodedString())
    }

    /// Reads the stored string as it is, checking nothing: a value that will
    /// not decrypt still loads, and `decrypt` reports it (ADR 0073 decision 3).
    public init(from decoder: any Decoder) throws {
        self.init(stored: try decoder.singleValueContainer().decode(String.self))
    }

    /// Writes the stored `v1:` string — ciphertext, never plaintext.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(stored)
    }

    /// `EncryptedString([redacted])`: neither plaintext nor ciphertext.
    public var debugDescription: String { "EncryptedString([redacted])" }

    /// A mirror with no children, so `dump` and a containing value's
    /// description show only ``debugDescription``.
    public var customMirror: Mirror { Mirror(self, children: [:]) }

    // MARK: Internals

    /// The format tag every stored value starts with.
    static let prefix = "v1:"

    /// What the cipher authenticates: the value is valid only in this
    /// collection, field and document. Mongo forbids NUL in collection and
    /// field names, so the encoding is unambiguous.
    static func associatedData(collection: String, path: String, id: ObjectID) -> Data {
        Data("cumulus encrypted field\0\(collection)\0\(path)\0\(id.hexString)".utf8)
    }

    /// The BSON path of `field`, resolved with `fieldPath` directly —
    /// `Condition.path` refuses an encrypted field. A KeyPath that is not a
    /// stored field (a computed property, a path through an optional) is a
    /// programmer error (ADR 0013 §2, ADR 0021).
    static func path<M: Model>(of field: PartialKeyPath<M>, in _: M.Type) -> String {
        guard let path = M.fieldPath(field) else {
            preconditionFailure(
                "\(M.self) has no stored field for \(field); an EncryptedString is encrypted and decrypted only as a stored field (ADR 0073)"
            )
        }
        return path.string
    }

    /// Decrypts the stored value, which must have been made for `path` of
    /// `id` in `M`'s collection. The body must be canonical base64, exactly
    /// what `base64EncodedString()` writes: an extra `=` or changed unused
    /// bits decode to the same bytes, so they are refused as malformed.
    fileprivate func plaintext<M: Model>(
        model: M.Type, path: String, id: ObjectID, with secrets: Application.Cumulus.Secrets
    ) throws -> String {
        func failure(_ reason: DecryptionFailed.Reason) -> DecryptionFailed {
            DecryptionFailed(model: "\(M.self)", field: path, id: id, reason: reason)
        }
        guard stored.hasPrefix(Self.prefix) else { throw failure(.malformed) }
        let body = String(stored.dropFirst(Self.prefix.count))
        guard let combined = Data(base64Encoded: body), combined.base64EncodedString() == body
        else { throw failure(.malformed) }
        let bytes: Data
        do {
            bytes = try secrets.open(
                combined, authenticating: Self.associatedData(collection: M.collection, path: path, id: id))
        } catch EncryptionCipherError.malformed {
            throw failure(.malformed)
        } catch EncryptionCipherError.notAuthentic {
            throw failure(.notAuthentic)
        }
        // Failable: invalid UTF-8 is malformed, never U+FFFD substitution.
        guard let text = String(data: bytes, encoding: .utf8) else { throw failure(.malformed) }
        return text
    }
}

extension Model {
    /// The plaintext of the encrypted `field`, decrypted with the app's
    /// secrets. Call it at the point of use — the job or signer that needs
    /// the secret — never in a controller that renders.
    ///
    /// ```swift
    /// let secret = try webhook.decrypt(\.signingSecret, with: job.application.cumulus.secrets)
    /// ```
    ///
    /// Rails analogue: reading an attribute declared with `encrypts`, which
    /// Rails decrypts transparently; here every plaintext read is this
    /// visible call, and the model supplies its own collection, field path
    /// and id.
    ///
    /// - Throws: ``DecryptionFailed`` (``DecryptionFailed/Reason/malformed``
    ///   or ``DecryptionFailed/Reason/notAuthentic``) when the stored value
    ///   does not decrypt; `SecretsError.notConfigured(feature:
    ///   "EncryptedString")` when `configureEncryption()` was not called.
    public func decrypt(
        _ field: KeyPath<Self, EncryptedString>, with secrets: Application.Cumulus.Secrets
    ) throws -> String {
        let path = EncryptedString.path(of: field, in: Self.self)
        return try self[keyPath: field].plaintext(model: Self.self, path: path, id: id, with: secrets)
    }

    /// The plaintext of the optional encrypted `field`, or `nil` when the
    /// field is `nil` (a missing key reads as `nil`); a `nil` field needs no
    /// key. Otherwise as the non-optional overload.
    ///
    /// - Throws: ``DecryptionFailed`` when the stored value does not
    ///   decrypt; `SecretsError.notConfigured(feature: "EncryptedString")`
    ///   when a value is present and `configureEncryption()` was not called.
    public func decrypt(
        _ field: KeyPath<Self, EncryptedString?>, with secrets: Application.Cumulus.Secrets
    ) throws -> String? {
        let path = EncryptedString.path(of: field, in: Self.self)
        guard let value = self[keyPath: field] else { return nil }
        return try value.plaintext(model: Self.self, path: path, id: id, with: secrets)
    }
}

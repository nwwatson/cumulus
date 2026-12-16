import Vapor

/// The stored value of an ``EncryptedString`` field did not decrypt — thrown
/// by `model.decrypt(_:with:)`. It names the model, the field and the
/// document's id; never a value, plaintext or ciphertext.
///
/// The document itself still loaded: decoding never decrypts (ADR 0073
/// decision 4), so after a key change the pages that list and edit the
/// model still render, and only the code that needs the plaintext — a job,
/// a signer — fails. Replace the value with a new `EncryptedString` and
/// `save` to recover.
///
/// An `AbortError` with status 500: a decryption failure in a request is a
/// server fault. The HTTP answer and Vapor's error log line carry only
/// "Internal Server Error" (`AbortError`'s default `reason`); the model,
/// field and id are in ``description``, which a job's failure record and any
/// `"\(error)"` show. Decrypt in jobs and signers, not in controllers.
///
/// Rails analogue: `ActiveRecord::Encryption::Errors::Decryption`, raised
/// when an attribute declared with `encrypts` is read. Rails raises it on
/// attribute read; here it is thrown only by an explicit `decrypt`.
public struct DecryptionFailed: AbortError, Sendable, CustomStringConvertible {
    /// Why the value did not decrypt.
    public enum Reason: Sendable {
        /// The stored value is not an `EncryptedString` in the `v1:` format:
        /// no `v1:` prefix, not base64, too short to be a sealed box, or its
        /// plaintext is not UTF-8. A plain string written into the field by
        /// hand is this — it is never accepted as plaintext.
        case malformed

        /// AES-GCM refused it: the encryption key changed, a byte of the
        /// nonce, ciphertext or tag was altered, or the value was copied from
        /// another field, document or collection. GCM cannot tell these
        /// apart, and neither does this case.
        case notAuthentic
    }

    /// The model's type name (`"Webhook"`).
    public let model: String

    /// The field's BSON path (`"signingSecret"`).
    public let field: String

    /// The `_id` of the document that holds the value.
    public let id: ObjectID

    /// Why it did not decrypt.
    ///
    /// This deliberately shares its name with `AbortError`'s
    /// `reason: String`, which keeps the protocol's default
    /// (`"Internal Server Error"`): on a `DecryptionFailed` value,
    /// `error.reason` is this ``Reason``; through `any AbortError` it is the
    /// default `String`. Declaring a `String` `reason` here as well does not
    /// compile (invalid redeclaration), and is not wanted: the default is
    /// what keeps the detail out of the HTTP answer.
    public let reason: Reason

    package init(model: String, field: String, id: ObjectID, reason: Reason) {
        self.model = model
        self.field = field
        self.id = id
        self.reason = reason
    }

    /// Always `.internalServerError`.
    public var status: HTTPResponseStatus { .internalServerError }

    /// `Webhook.signingSecret of 6761… did not decrypt (not authentic): …`,
    /// with the likely causes; never a value.
    public var description: String {
        let subject = "\(model).\(field) of \(id.hexString) did not decrypt"
        switch reason {
        case .malformed:
            return "\(subject) (malformed): the stored value is not an EncryptedString in the v1: format, "
                + "for example a plain string written into the document by hand"
        case .notAuthentic:
            return "\(subject) (not authentic): the encryption key changed, "
                + "or the stored value was altered or copied from another document or field"
        }
    }
}

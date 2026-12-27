import Foundation
import Synchronization
import Vapor

/// A message the app signs into a URL-safe token that expires, for one
/// purpose: an unsubscribe link, an email-preferences link. The type is the
/// purpose: its stored properties are the payload, and ``purpose`` names the
/// key it is signed with (ADR 0041 decision 1).
///
/// Rails analogue: `Rails.application.message_verifier("unsubscribe")`,
/// with `generate(id, expires_in: 30.days)` and `verified(token)`. Swift has
/// no named verifiers: declare one type per purpose instead.
///
/// ```swift
/// struct UnsubscribeLink: SignedMessage {
///     static let purpose = "unsubscribe"
///     static let lifetime: Duration = .seconds(30 * 24 * 60 * 60)
///     let subscriberID: ObjectID
/// }
///
/// let token = try UnsubscribeLink(subscriberID: id).sign(with: app.cumulus.secrets)
/// let link = req.application.cumulus.secrets.verify(token, as: UnsubscribeLink.self)
/// ```
///
/// **Signed, not encrypted.** Anyone holding the token can read its payload;
/// they cannot change it, extend its expiry or reuse it for another purpose
/// without the token reading as `nil`. Never put a secret in the payload.
///
/// The token is `base64url(body) + "." + base64url(HMAC-SHA256(body))`, where
/// `body` is the JSON `{"m": <payload>, "exp": <unix seconds>}`. It contains
/// only `A–Z a–z 0–9 - _ .`, so it goes in a query string without escaping.
/// Tokens are stored nowhere: changing `SECRET_KEY_BASE` voids every token
/// already sent, and there is no way to revoke one before it expires.
public protocol SignedMessage: Codable, Sendable {
    /// The name the signing key is derived from. Tokens of one purpose never
    /// verify as another. It must not be empty.
    ///
    /// Write it out by hand and never rename it: renaming it invalidates
    /// every token in flight.
    static var purpose: String { get }

    /// How long a token is valid after it is signed, in whole seconds (any
    /// fraction of a second is dropped). Required: there are no tokens that
    /// never expire. It must be at least one second: a shorter one would sign
    /// tokens that are already expired.
    static var lifetime: Duration { get }
}

extension SignedMessage {
    /// Signs this message: URL-safe text, valid for ``lifetime`` from `now`.
    ///
    /// Rails analogue: `message_verifier(purpose).generate(value, expires_in:)`.
    /// Works without a request: a job passes `context.application.cumulus.secrets`,
    /// a controller `req.application.cumulus.secrets`.
    ///
    /// - Throws: ``SecretsError/notConfigured(feature:)`` when
    ///   `app.cumulus.secrets.configure()` was not called, or the
    ///   `EncodingError` that `JSONEncoder` throws for a payload JSON cannot
    ///   hold (such as a non-finite `Double`).
    ///
    /// Traps, as a programming error, when ``purpose`` is empty, when
    /// ``lifetime`` is under one second, or when the expiry does not fit in
    /// 64 bits.
    public func sign(with secrets: Application.Cumulus.Secrets, now: Date = .now) throws -> String {
        try sign(with: secrets, purpose: Self.purpose, now: now)
    }

    /// ``sign(with:now:)`` under `purpose` instead of ``purpose``: for a
    /// framework token whose purpose depends on where it is used, such as a
    /// `Broadcasts` route's path. `purpose` must come from the app's code,
    /// never from a request.
    func sign(with secrets: Application.Cumulus.Secrets, purpose: String, now: Date) throws -> String {
        precondition(!purpose.isEmpty, SignedMessageMessages.emptyPurpose(Self.self))
        precondition(Self.lifetime >= .seconds(1), SignedMessageMessages.shortLifetime(Self.self))
        guard case .ready(_, _, let messages) = secrets.state else {
            throw SecretsError.notConfigured(feature: "SignedMessage")
        }
        let seconds = now.timeIntervalSince1970.rounded(.down) + Double(Self.lifetime.components.seconds)
        guard let exp = Int64(exactly: seconds) else {
            preconditionFailure(SignedMessageMessages.overflowingLifetime(Self.self))
        }
        // Encoding a Codable struct of Codable fields into JSON only fails for
        // values JSON cannot hold (such as a non-finite Double); that throws.
        let body = try JSONEncoder().encode(SignedEnvelope(m: self, exp: exp))
        let mac = HMAC<SHA256>.authenticationCode(for: body, using: messages.key(for: purpose))
        return Base64URL.encode(body) + "." + Base64URL.encode(mac)
    }
}

extension Application.Cumulus.Secrets {
    /// The message `token` carries, or `nil` when it is expired, altered,
    /// truncated, signed for another purpose or under another key, or does
    /// not decode as `M`. Never throws, and never says which check failed.
    /// Also `nil` when secrets were not configured.
    ///
    /// Rails analogue: `message_verifier(purpose).verified(token)`.
    ///
    /// A token expires at exactly its expiry: at `now >= exp` it reads `nil`.
    ///
    /// Traps, as a programming error, when `M.purpose` is empty; nothing in
    /// `token` can make it trap.
    public func verify<M: SignedMessage>(_ token: String, as type: M.Type, now: Date = .now) -> M? {
        verify(token, as: type, purpose: M.purpose, now: now)
    }

    /// ``verify(_:as:now:)`` under `purpose` instead of `M.purpose`, the
    /// counterpart of `SignedMessage.sign(with:purpose:now:)`.
    func verify<M: SignedMessage>(_ token: String, as type: M.Type, purpose: String, now: Date) -> M? {
        precondition(!purpose.isEmpty, SignedMessageMessages.emptyPurpose(M.self))
        guard case .ready(_, _, let messages) = state,
            let dot = token.lastIndex(of: "."),
            let body = Base64URL.decode(token[..<dot]),
            let mac = Base64URL.decode(token[token.index(after: dot)...]),
            // The constant-time comparison: swift-crypto's
            // isValidAuthenticationCode. MAC bytes are never compared with
            // `==`. A MAC of the wrong length answers false; it does not trap.
            HMAC<SHA256>.isValidAuthenticationCode(
                mac, authenticating: body, using: messages.key(for: purpose)),
            // Only now, with the MAC verified, is any JSON parsed.
            let envelope = try? JSONDecoder().decode(SignedEnvelope<M>.self, from: Data(body)),
            now.timeIntervalSince1970 < Double(envelope.exp)
        else { return nil }
        return envelope.m
    }
}

/// The keys derived from `SECRET_KEY_BASE` for one purpose each, on first
/// use, and cached: ``SignedMessage`` tokens' signing keys, and the app's own
/// (``Application/Cumulus/Secrets/key(for:)``, ADR 0101).
///
/// The caches are keyed by purpose only, never by anything read from a token
/// or a request, so they hold at most one key per ``SignedMessage`` type in
/// the app, one per `Broadcasts` route (whose tokens' purpose is the route's
/// path, fixed in the route table) and one per purpose the app's code names.
/// It keeps the secret itself in memory for the life of the app, because
/// purposes are not known at boot; never log or describe it.
final class MessageKeys: Sendable {
    /// The HKDF input key material: the bytes of `SECRET_KEY_BASE`.
    private let material: SymmetricKey

    /// The message keys derived so far, by purpose.
    let derived = Mutex<[String: SymmetricKey]>([:])

    /// The app keys derived so far, by purpose. Apart from ``derived``, so an
    /// app purpose and a message purpose of one name stay two keys.
    private let derivedForApp = Mutex<[String: SymmetricKey]>([:])

    init(base: String) {
        material = SymmetricKey(data: Data(base.utf8))
    }

    /// `HKDF<SHA256>(SECRET_KEY_BASE, info: "cumulus signed message:" + purpose)`,
    /// 32 bytes. The cookie key's info, `"cumulus signed cookie"`, has no
    /// `:`, so no purpose derives it.
    func key(for purpose: String) -> SymmetricKey {
        key(for: purpose, label: "cumulus signed message:", cache: derived)
    }

    /// `HKDF<SHA256>(SECRET_KEY_BASE, info: "cumulus app key:" + purpose)`, 32
    /// bytes. No purpose derives the cookie key or a message key, whose infos
    /// start differently.
    func appKey(for purpose: String) -> SymmetricKey {
        key(for: purpose, label: "cumulus app key:", cache: derivedForApp)
    }

    private func key(
        for purpose: String, label: String, cache: borrowing Mutex<[String: SymmetricKey]>
    ) -> SymmetricKey {
        cache.withLock { keys in
            if let key = keys[purpose] { return key }
            let key = HKDF<SHA256>.deriveKey(
                inputKeyMaterial: material, info: Data((label + purpose).utf8), outputByteCount: 32)
            keys[purpose] = key
            return key
        }
    }
}

/// What a token's body holds: the message and its expiry in unix seconds.
private struct SignedEnvelope<M: SignedMessage>: Codable {
    let m: M
    let exp: Int64
}

/// The precondition messages, so tests can match them.
enum SignedMessageMessages {
    static func emptyPurpose(_ type: Any.Type) -> String {
        "\(type).purpose is empty: a SignedMessage needs a non-empty purpose"
    }

    static func shortLifetime(_ type: Any.Type) -> String {
        "\(type).lifetime is under one second: its tokens would expire as they are signed"
    }

    static func overflowingLifetime(_ type: Any.Type) -> String {
        "\(type).lifetime is too long: the token's expiry does not fit in 64 bits"
    }
}

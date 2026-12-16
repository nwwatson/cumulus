import Foundation
import Vapor

/// How an inbound webhook proves it came from its provider (ADR 0072).
/// Verification runs over the raw request body, before anything parses it:
/// the action decodes the `Data` that ``verify(body:headers:now:)`` returns,
/// so the bytes that were verified are the bytes that are parsed.
///
/// Rails analogue: `Stripe::Webhook.construct_event` and
/// `SendGrid::EventWebhook#verify_signature`, from the vendors' gems. It
/// diverges on purpose: it returns bytes, not a parsed event; each refusal
/// is a typed ``WebhookRefusal/Cause``; an unconfigured value refuses every
/// request; and the Stripe window refuses a future timestamp too.
///
/// ```swift
/// // configure.swift, once at boot
/// let stripe = WebhookSignature.stripe(secret: Environment.get("STRIPE_WEBHOOK_SECRET"))
///
/// // the action, in PostRoute("webhooks/stripe", …) inside Group(formToken: .skip)
/// let body = try req.verifiedWebhookBody(stripe)
/// ```
public struct WebhookSignature: Sendable {
    private enum Scheme: Sendable {
        /// `key` is nil when the secret was nil or blank.
        case stripe(key: SymmetricKey?, tolerance: Duration)
        /// `publicKey` is nil when the key was nil or blank.
        case sendGrid(publicKey: P256.Signing.PublicKey?)
    }

    private let scheme: Scheme

    private init(_ scheme: Scheme) {
        self.scheme = scheme
    }

    /// Stripe's signed webhooks: `Stripe-Signature: t=<unix>,v1=<hex>[,v1=…]`,
    /// HMAC-SHA256 over `"<t>.<body>"` keyed by the secret's UTF-8 bytes
    /// (the whole `whsec_…` string). Any `v1` entry may match (at most the
    /// first 8 are considered); other entries are ignored. When `t` appears
    /// more than once, the first wins. Repeated `Stripe-Signature` lines are
    /// joined with `", "`, in order, and read as one value, as stripe-ruby
    /// sees them behind Puma: the first `t` of any line, and the `v1` entries
    /// of every line (the 8-entry cap counts across them). The timestamp must
    /// be within `tolerance` of now on either side, checked after the
    /// signature.
    ///
    /// A nil, empty or all-whitespace secret makes an unconfigured value that
    /// refuses every request. The secret is otherwise used as given, untrimmed.
    ///
    /// Rails analogue: `Stripe::Webhook.construct_event(payload, header, secret)`.
    public static func stripe(secret: String?, tolerance: Duration = .seconds(300)) -> WebhookSignature {
        guard let secret, !isBlank(secret) else {
            return WebhookSignature(.stripe(key: nil, tolerance: tolerance))
        }
        return WebhookSignature(.stripe(key: SymmetricKey(data: Data(secret.utf8)), tolerance: tolerance))
    }

    /// SendGrid's signed Event Webhook: an ECDSA P-256 signature (base64 DER,
    /// `X-Twilio-Email-Event-Webhook-Signature`) over SHA-256 of the
    /// `X-Twilio-Email-Event-Webhook-Timestamp` value followed by the body.
    /// `publicKey` is the dashboard's base64 DER (SubjectPublicKeyInfo) key;
    /// line breaks in a pasted key are ignored. The timestamp's age is not
    /// checked: SendGrid retries for 24 hours (ADR 0072 decision 4).
    ///
    /// Nil, empty or all-whitespace means unconfigured: every request is
    /// refused. A key that is set but does not parse throws, so a bad paste
    /// refuses boot.
    ///
    /// Rails analogue: `SendGrid::EventWebhook#convert_public_key_to_ecdsa`
    /// and `#verify_signature`.
    ///
    /// - Throws: ``WebhookKeyError/malformed`` when `publicKey` is set but is
    ///   not a base64 DER P-256 public key.
    public static func sendGrid(publicKey: String?) throws(WebhookKeyError) -> WebhookSignature {
        guard let publicKey, !isBlank(publicKey) else { return WebhookSignature(.sendGrid(publicKey: nil)) }
        guard let der = Data(base64Encoded: publicKey, options: .ignoreUnknownCharacters), !der.isEmpty,
            let key = try? P256.Signing.PublicKey(derRepresentation: der)
        else { throw .malformed }
        return WebhookSignature(.sendGrid(publicKey: key))
    }

    /// False when the secret or key was nil or blank: every request is
    /// refused with ``WebhookRefusal/Cause/notConfigured``.
    public var isConfigured: Bool {
        switch scheme {
        case .stripe(let key, _): key != nil
        case .sendGrid(let publicKey): publicKey != nil
        }
    }

    /// The verified body: exactly the readable bytes of `body`, unchanged.
    /// Only `body` and `headers` are read, never the request's content, so
    /// this runs before anything parses the body.
    ///
    /// The checks run in this order: configured, headers, a non-empty body,
    /// the signature, and (Stripe only) the timestamp's tolerance against
    /// `now`. Malformed input of any kind is a refusal, never a trap.
    ///
    /// Rails analogue: the signature check inside
    /// `Stripe::Webhook.construct_event` / `SendGrid::EventWebhook#verify_signature`.
    ///
    /// - Throws: ``WebhookRefusal``, whose ``WebhookRefusal/cause`` says why.
    public func verify(body: ByteBuffer?, headers: HTTPHeaders, now: Date) throws(WebhookRefusal) -> Data {
        switch scheme {
        case .stripe(let key, let tolerance):
            return try verifyStripe(key: key, tolerance: tolerance, body: body, headers: headers, now: now)
        case .sendGrid(let publicKey):
            return try verifySendGrid(publicKey: publicKey, body: body, headers: headers)
        }
    }

    // MARK: Stripe

    static let stripeHeader = "Stripe-Signature"

    /// At most this many `v1` entries are checked, so a header cannot make
    /// the verifier hash the body without bound (ADR 0072 decision 3).
    static let maxStripeCandidates = 8

    /// Reads every `Stripe-Signature` line, in order, joined with `", "` as
    /// Puma 8.0.2 joins repeated fields, so the verdict is stripe-ruby's
    /// behind Prose's server: none is ``WebhookRefusal/Cause/missingHeader(_:)``.
    private func verifyStripe(
        key: SymmetricKey?, tolerance: Duration, body: ByteBuffer?, headers: HTTPHeaders, now: Date
    ) throws(WebhookRefusal) -> Data {
        let refuse = { (cause: WebhookRefusal.Cause) in WebhookRefusal(scheme: "stripe", cause: cause) }
        guard let key else { throw refuse(.notConfigured) }
        // Every Stripe-Signature line, joined as Puma 8.0.2 joins repeated
        // fields (`puma_http11.c` `http_field`) before stripe-ruby reads them.
        let lines = headers[Self.stripeHeader]
        guard !lines.isEmpty else { throw refuse(.missingHeader(Self.stripeHeader)) }
        let header: StripeHeader
        switch StripeHeader.parse(lines.joined(separator: ", ")) {
        case .success(let parsed): header = parsed
        case .failure(let failure): throw refuse(.malformedHeader(failure.rawValue))
        }
        guard let body, body.readableBytes > 0 else { throw refuse(.emptyBody) }
        let bytes = Data(body.readableBytesView)

        var signed = Data("\(header.timestamp).".utf8)
        signed.append(bytes)
        // Named check 2 (#441, ADR 0072 decision 3), 2026-12-16: Apple's
        // documentation for CryptoKit's MessageAuthenticationCode `==` (both
        // overloads), HMAC, HashedAuthenticationCode and the three
        // HMAC.isValidAuthenticationCode overloads, and the macOS SDK's
        // CryptoKit.swiftdoc, were read; none says the comparison is constant
        // time. The ADR's fallback is therefore in use: isValidAuthenticationCode
        // per decoded `v1` entry, at most 8 entries. Hex strings are never
        // compared; an entry that is not 64 hex digits is a non-match.
        let matched = header.signatures.prefix(Self.maxStripeCandidates).contains { candidate in
            guard let mac = hexBytes(candidate), mac.count == 32 else { return false }
            return HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: signed, using: key)
        }
        guard matched else { throw refuse(.signatureMismatch) }

        // Doubles, so no `t` (Int64.max included) can overflow.
        let seconds = Double(tolerance.components.seconds) + Double(tolerance.components.attoseconds) / 1e18
        guard abs(now.timeIntervalSince1970 - Double(header.timestamp)) <= seconds else {
            throw refuse(.timestampOutsideTolerance)
        }
        return bytes
    }

    // MARK: SendGrid

    static let sendGridSignatureHeader = "X-Twilio-Email-Event-Webhook-Signature"
    static let sendGridTimestampHeader = "X-Twilio-Email-Event-Webhook-Timestamp"

    private func verifySendGrid(
        publicKey: P256.Signing.PublicKey?, body: ByteBuffer?, headers: HTTPHeaders
    ) throws(WebhookRefusal) -> Data {
        let refuse = { (cause: WebhookRefusal.Cause) in WebhookRefusal(scheme: "sendGrid", cause: cause) }
        guard let publicKey else { throw refuse(.notConfigured) }
        guard let encoded = headers.first(name: Self.sendGridSignatureHeader) else {
            throw refuse(.missingHeader(Self.sendGridSignatureHeader))
        }
        guard let timestamp = headers.first(name: Self.sendGridTimestampHeader) else {
            throw refuse(.missingHeader(Self.sendGridTimestampHeader))
        }
        // Strict base64: the header is machine-written, unlike a pasted key.
        guard let der = Data(base64Encoded: encoded) else {
            throw refuse(.malformedHeader(MalformedHeader.notBase64.rawValue))
        }
        guard let signature = try? P256.Signing.ECDSASignature(derRepresentation: der) else {
            throw refuse(.malformedHeader(MalformedHeader.notDER.rawValue))
        }
        guard let body, body.readableBytes > 0 else { throw refuse(.emptyBody) }
        let bytes = Data(body.readableBytesView)

        // The timestamp is signed as its raw bytes; it is never parsed or
        // aged (ADR 0072 decision 4). No S normalisation: SendGrid's own
        // high-S fixture verifies on CryptoKit and BoringSSL (named check 1).
        var signed = Data(timestamp.utf8)
        signed.append(bytes)
        guard publicKey.isValidSignature(signature, for: signed) else { throw refuse(.signatureMismatch) }
        return bytes
    }
}

/// A refused webhook: the request is answered with ``status`` and the
/// status's reason phrase, never the cause. The cause goes to the log
/// (``Vapor/Request/verifiedWebhookBody(_:)``).
///
/// Rails analogue: `Stripe::SignatureVerificationError`, rescued to a 400,
/// and SendGrid's `false` from `verify_signature`, answered 401.
public struct WebhookRefusal: AbortError, Sendable {
    /// Why the request was refused. The strings never hold any part of the
    /// request: ``missingHeader(_:)`` holds the header's name, and
    /// ``malformedHeader(_:)`` one of a fixed set of descriptions.
    public enum Cause: Sendable, Equatable {
        /// The secret or key was nil or blank; checked before anything else.
        case notConfigured
        /// The named header is absent.
        case missingHeader(String)
        /// The header did not parse: `t is missing or not a number`,
        /// `no v1 signature`, `signature is not base64` or
        /// `signature is not DER`.
        case malformedHeader(String)
        /// The body is absent, uncollected or zero bytes long.
        case emptyBody
        /// No signature matched the body.
        case signatureMismatch
        /// Stripe's `t` is more than the tolerance away from now, either way.
        case timestampOutsideTolerance
    }

    /// `"stripe"` or `"sendGrid"`.
    public let scheme: String

    /// Why the request was refused; for the log, never the response.
    public let cause: Cause

    init(scheme: String, cause: Cause) {
        self.scheme = scheme
        self.cause = cause
    }

    /// 400 for Stripe and 401 for SendGrid, as Prose answers.
    public var status: HTTPResponseStatus {
        scheme == "stripe" ? .badRequest : .unauthorized
    }

    /// The status's reason phrase and nothing else.
    public var reason: String {
        status.reasonPhrase
    }
}

/// A SendGrid verification key that is set but is not a base64 DER P-256
/// public key. Thrown at boot by ``WebhookSignature/sendGrid(publicKey:)``.
///
/// Rails analogue: the `OpenSSL::PKey::ECError` that
/// `SendGrid::EventWebhook#convert_public_key_to_ecdsa` raises, but at boot
/// rather than on each request.
public enum WebhookKeyError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The key did not decode as base64, or did not parse as DER.
    case malformed

    /// What was expected. Never contains the key.
    public var description: String {
        switch self {
        case .malformed:
            "the SendGrid webhook verification key is not a base64 DER (SubjectPublicKeyInfo) P-256 public key"
        }
    }
}

extension Request {
    /// The raw body, verified by `signature` before anything parses it:
    /// `signature.verify(body: body.data, headers: headers, now: Date())`.
    /// Decode the returned `Data` in the action, never `req.content`, so the
    /// bytes that were verified are the bytes that are parsed.
    ///
    /// On a refusal it logs one warning, `webhook refused`, with `scheme` and
    /// `cause` metadata (never the secret, key, headers, signature or body),
    /// and throws. Throw the refusal straight out of the action: it answers
    /// the scheme's status with no reason in the body.
    ///
    /// Rails analogue: `Stripe::Webhook.construct_event(request.body.read, …)`
    /// and `SendGrid::EventWebhook#verify_signature` in the webhook
    /// controller, which skips forgery protection (here, `PostRoute` in
    /// `Group(formToken: .skip)`).
    public func verifiedWebhookBody(_ signature: WebhookSignature) throws(WebhookRefusal) -> Data {
        do {
            return try signature.verify(body: body.data, headers: headers, now: Date())
        } catch {
            logger.warning(
                "webhook refused",
                metadata: ["scheme": .string(error.scheme), "cause": .string("\(error.cause)")])
            throw error
        }
    }
}

/// A parsed `Stripe-Signature` header, following stripe-ruby
/// `webhook.rb:104-109`: items split on `,` with leading whitespace dropped,
/// each split at its first `=`; items without `=` and unknown keys ignored.
/// The first `t` wins and every `v1` is kept. `value` is every header line
/// joined with `", "` (see `verifyStripe`), so this reads them as one.
private struct StripeHeader {
    let timestamp: Int64
    let signatures: [Substring]

    static func parse(_ value: String) -> Result<StripeHeader, MalformedHeader> {
        var timestamp: Substring?
        var signatures: [Substring] = []
        for rawItem in value.split(separator: ",", omittingEmptySubsequences: false) {
            let item = rawItem.drop {
                $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" || $0 == "\u{0B}" || $0 == "\u{0C}"
            }
            guard let equals = item.firstIndex(of: "=") else { continue }
            let key = item[..<equals]
            let entry = item[item.index(after: equals)...]
            if key == "t", timestamp == nil {
                timestamp = entry
            } else if key == "v1" {
                signatures.append(entry)
            }
        }
        guard let timestamp, !timestamp.isEmpty, timestamp.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
            let seconds = Int64(timestamp)
        else { return .failure(.badTimestamp) }
        guard !signatures.isEmpty else { return .failure(.noSignature) }
        return .success(StripeHeader(timestamp: seconds, signatures: signatures))
    }
}

/// The closed set of ``WebhookRefusal/Cause/malformedHeader(_:)``
/// descriptions. Never any part of the request.
private enum MalformedHeader: String, Error {
    case badTimestamp = "t is missing or not a number"
    case noSignature = "no v1 signature"
    case notBase64 = "signature is not base64"
    case notDER = "signature is not DER"
}

/// Whether `value` is empty or only whitespace.
private func isBlank(_ value: String) -> Bool {
    value.allSatisfy(\.isWhitespace)
}

/// The bytes `hex` spells (upper or lower case), or nil on an odd length or
/// a character that is not a hex digit.
private func hexBytes(_ hex: Substring) -> [UInt8]? {
    let digits = Array(hex.utf8)
    guard digits.count.isMultiple(of: 2) else { return nil }
    var bytes: [UInt8] = []
    bytes.reserveCapacity(digits.count / 2)
    var index = 0
    while index < digits.count {
        guard let high = hexValue(digits[index]), let low = hexValue(digits[index + 1]) else { return nil }
        bytes.append(high << 4 | low)
        index += 2
    }
    return bytes
}

private func hexValue(_ digit: UInt8) -> UInt8? {
    switch digit {
    case UInt8(ascii: "0")...UInt8(ascii: "9"): digit - UInt8(ascii: "0")
    case UInt8(ascii: "a")...UInt8(ascii: "f"): digit - UInt8(ascii: "a") + 10
    case UInt8(ascii: "A")...UInt8(ascii: "F"): digit - UInt8(ascii: "A") + 10
    default: nil
    }
}

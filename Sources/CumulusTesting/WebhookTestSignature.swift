import Foundation
import Vapor

/// The headers a provider would send, for request tests of a webhook action
/// that calls `req.verifiedWebhookBody(_:)` (ADR 0072 decision 8).
///
/// Rails analogue: `Stripe::Webhook::Signature.generate_header`, which
/// stripe-ruby ships "for signing payloads in unit tests". SendGrid's gem has
/// no signer; this one signs as SendGrid does.
///
/// ```swift
/// let body = Data(#"{"id":"evt_1"}"#.utf8)
/// let header = WebhookTestSignature.stripe(body: body, secret: "whsec_test")
/// try await app.testing().test(.POST, "webhooks/stripe",
///     headers: ["Stripe-Signature": header], body: ByteBuffer(data: body)) { … }
/// ```
public enum WebhookTestSignature {
    /// A `Stripe-Signature` value, `t=<at>,v1=<hex HMAC-SHA256(secret, "<t>.<body>")>`,
    /// in lowercase hex. `t` is `at` in whole unix seconds.
    ///
    /// Rails analogue: `Stripe::Webhook::Signature.generate_header(at, compute_signature(at, body, secret))`.
    public static func stripe(body: some DataProtocol, secret: String, at: Date = Date()) -> String {
        let t = Int(at.timeIntervalSince1970)
        var signed = Data("\(t).".utf8)
        signed.append(contentsOf: body)
        let mac = HMAC<SHA256>.authenticationCode(for: signed, using: SymmetricKey(data: Data(secret.utf8)))
        return "t=\(t),v1=\(lowercaseHex(mac))"
    }

    /// Both SendGrid headers, `X-Twilio-Email-Event-Webhook-Signature` (the
    /// base64 DER ECDSA signature) and `X-Twilio-Email-Event-Webhook-Timestamp`
    /// (`at` in whole unix seconds), signed with `privateKey` over the
    /// timestamp followed by `body`. The matching key for
    /// `WebhookSignature.sendGrid(publicKey:)` is
    /// `privateKey.publicKey.derRepresentation.base64EncodedString()`.
    ///
    /// Rails analogue: none in the gem; SendGrid signs its Event Webhook so.
    public static func sendGrid(
        body: some DataProtocol, privateKey: P256.Signing.PrivateKey, at: Date = Date()
    ) throws -> HTTPHeaders {
        let timestamp = String(Int(at.timeIntervalSince1970))
        var signed = Data(timestamp.utf8)
        signed.append(contentsOf: body)
        let signature = try privateKey.signature(for: signed)
        return [
            "X-Twilio-Email-Event-Webhook-Signature": signature.derRepresentation.base64EncodedString(),
            "X-Twilio-Email-Event-Webhook-Timestamp": timestamp,
        ]
    }

    private static func lowercaseHex(_ bytes: some Sequence<UInt8>) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var hex: [UInt8] = []
        for byte in bytes {
            hex.append(digits[Int(byte >> 4)])
            hex.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: hex, as: UTF8.self)
    }
}

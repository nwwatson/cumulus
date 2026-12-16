import CumulusTesting
import Foundation
import Testing
import Vapor

@testable import CumulusCore

// MARK: - Vectors

/// The Stripe fixtures' secrets and timestamp (Fixtures/webhooks/README.md).
private let stripeSecret = "whsec_test_cumulus_441"
private let stripeOldSecret = "whsec_test_cumulus_441_old"
private let stripeT: Int64 = 1_765_843_200
private let stripeNow = Date(timeIntervalSince1970: TimeInterval(stripeT))

/// sendgrid-ruby `spec/fixtures/event_webhook.rb` at tag 6.7.0; `PAYLOAD` is
/// `Fixtures/webhooks/sendgrid-gem-payload.bin`.
enum SendGridGemFixture {
    static let publicKey =
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE83T4O/n84iotIvIW4mdBgQ/7dAfSmpqIM8kF9mN1flpVKS3GRqe62gw+2fNNRaINXvVpiglSI8eNEc6wEA3F+g=="
    static let failingPublicKey =
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEqTxd43gyp8IOEto2LdIfjRQrIbsd4SXZkLW6jDutdhXSJCWHw8REntlo7aNDthvj+y7GjUuFDb/R1NGe1OPzpA=="
    static let signature =
        "MEUCIGHQVtGj+Y3LkG9fLcxf3qfI10QysgDWmMOVmxG0u6ZUAiEAyBiXDWzM+uOe5W0JuG+luQAbPIqHh89M15TluLtEZtM="
    static let failingSignature =
        "MEUCIQCtIHJeH93Y+qpYeWrySphQgpNGNr/U+UyUlBkU6n7RAwIgJTz2C+8a8xonZGi6BpSzoQsbVRamr2nlxFDWYNH3j/0="
    static let timestamp = "1600112502"
}

/// n/2 for P-256, big-endian: an S above it is "high".
private let p256HalfOrder: [UInt8] = hexToBytes(
    "7FFFFFFF800000007FFFFFFFFFFFFFFFDE737D56D38BCF4279DCE5617E3192A8")

/// The timestamp of the OpenSSL-made pair.
private let openSSLTimestamp = "1765843200"

private let signatureHeader = "X-Twilio-Email-Event-Webhook-Signature"
private let timestampHeader = "X-Twilio-Email-Event-Webhook-Timestamp"

// MARK: - Helpers

private func hexToBytes(_ hex: String) -> [UInt8] {
    var bytes: [UInt8] = []
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        bytes.append(UInt8(hex[index..<next], radix: 16) ?? 0)
        index = next
    }
    return bytes
}

private func hex(_ bytes: some Sequence<UInt8>) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
}

/// `HMAC-SHA256(secret, "<t>.<body>")` in lowercase hex, computed here, for
/// timestamps `WebhookTestSignature` cannot take (`Int64.max`).
private func stripeMAC(t: String, body: Data, secret: String) -> String {
    var signed = Data("\(t).".utf8)
    signed.append(body)
    return hex(HMAC<SHA256>.authenticationCode(for: signed, using: SymmetricKey(data: Data(secret.utf8))))
}

/// The refusal `verify` throws, or nil when it returns.
func webhookRefusal(
    _ signature: WebhookSignature, body: ByteBuffer?, headers: HTTPHeaders, now: Date = stripeNowForTests
) -> WebhookRefusal? {
    do {
        _ = try signature.verify(body: body, headers: headers, now: now)
        return nil
    } catch {
        return error
    }
}

let stripeNowForTests = Date(timeIntervalSince1970: 1_765_843_200)

private func buffer(_ data: Data) -> ByteBuffer {
    ByteBuffer(bytes: data)
}

private func sendGridHeaders(signature: String, timestamp: String) -> HTTPHeaders {
    [signatureHeader: signature, timestampHeader: timestamp]
}

/// The v1 value in the fixture's header.
private func fixtureV1() throws -> String {
    let header = try webhookFixtureLine("stripe-header.txt")
    let range = try #require(header.range(of: "v1="))
    return String(header[range.upperBound...])
}

// MARK: - Suite

@Suite("WebhookSignature (ADR 0072)")
struct WebhookSignatureTests {
    @Test("stripe-ruby 19.6.2's headers verify, with any v1 in any order among unknown entries")
    func stripeVectorsFromStripeRuby() throws {
        let payload = try webhookFixture("stripe-payload.json")
        let body = buffer(payload)
        let header = try webhookFixtureLine("stripe-header.txt")
        let stripe = WebhookSignature.stripe(secret: stripeSecret)

        let verified = try stripe.verify(body: body, headers: ["Stripe-Signature": header], now: stripeNow)
        #expect(verified == payload)

        let twoSecrets = try webhookFixtureLine("stripe-header-two-secrets.txt")
        for secret in [stripeSecret, stripeOldSecret] {
            let verified = try WebhookSignature.stripe(secret: secret)
                .verify(body: body, headers: ["Stripe-Signature": twoSecrets], now: stripeNow)
            #expect(verified == payload)
        }

        let good = try fixtureV1()
        let wrong = String(repeating: "ab", count: 32)
        let shapes = [
            "v1=\(wrong),secret=whsec_nope,t=\(stripeT),destination=we_123,v0=\(good),payload=x,v1=\(good)",
            "v1=\(good),t=\(stripeT),v1=\(wrong)",
            "t=\(stripeT),v1=\(good.uppercased())",
            "t=\(stripeT), v1=\(wrong), v1=\(good)",
            "junk,t=\(stripeT),,v1=\(good),=,novalue",
        ]
        for shape in shapes {
            #expect(
                webhookRefusal(stripe, body: body, headers: ["Stripe-Signature": shape], now: stripeNow)
                    == nil)
        }

        // At most 8 v1 entries are considered.
        let seven = Array(repeating: "v1=\(wrong)", count: 7).joined(separator: ",")
        let eighth = "t=\(stripeT),\(seven),v1=\(good)"
        #expect(
            webhookRefusal(stripe, body: body, headers: ["Stripe-Signature": eighth], now: stripeNow) == nil)
        let ninth = "t=\(stripeT),\(seven),v1=\(wrong),v1=\(good)"
        let refused = webhookRefusal(stripe, body: body, headers: ["Stripe-Signature": ninth], now: stripeNow)
        #expect(refused?.cause == .signatureMismatch)
    }

    @Test("Stripe's t must be within the tolerance on both sides, checked after the signature")
    func stripeToleranceWindow() throws {
        let payload = Data(#"{"id":"evt_tolerance"}"#.utf8)
        let header = WebhookTestSignature.stripe(body: payload, secret: stripeSecret, at: stripeNow)
        let stripe = WebhookSignature.stripe(secret: stripeSecret)
        func refusal(_ offset: TimeInterval, _ signature: WebhookSignature = stripe) -> WebhookRefusal? {
            webhookRefusal(
                signature, body: buffer(payload), headers: ["Stripe-Signature": header],
                now: stripeNow.addingTimeInterval(offset))
        }
        for offset in [299.0, 300, -299, -300, 0] {
            #expect(refusal(offset) == nil, "now - t = \(offset)")
        }
        for offset in [301.0, -301, 300.5, 86_400, -86_400] {
            #expect(refusal(offset)?.cause == .timestampOutsideTolerance, "now - t = \(offset)")
            #expect(refusal(offset)?.status == .badRequest)
        }

        let short = WebhookSignature.stripe(secret: stripeSecret, tolerance: .seconds(10))
        #expect(refusal(10, short) == nil)
        #expect(refusal(-10, short) == nil)
        #expect(refusal(11, short)?.cause == .timestampOutsideTolerance)
        #expect(refusal(-11, short)?.cause == .timestampOutsideTolerance)

        let forged = "t=\(stripeT),v1=\(String(repeating: "0", count: 64))"
        let expired = webhookRefusal(
            stripe, body: buffer(payload), headers: ["Stripe-Signature": forged],
            now: stripeNow.addingTimeInterval(10_000))
        #expect(expired?.cause == .signatureMismatch)
    }

    /// Each verdict is stripe-ruby 19.6.2's on the same header lines joined
    /// with `", "`, as Puma 8.0.2 joins repeated fields
    /// (`ext/puma_http11/puma_http11.c:185-195`), run with `tolerance: nil`
    /// so only the signature decides (every `t` here is inside the window).
    /// From `Tests/CumulusCoreTests`, with stripe 19.6.2 on `GEM_PATH`:
    ///
    ///     ruby -rstripe -e '
    ///     p = File.binread("Fixtures/webhooks/stripe-payload.json"); s = "whsec_test_cumulus_441"; t = 1765843200; o = t + 60
    ///     g = Stripe::Webhook::Signature.compute_signature(Time.at(t), p, s); w = "ab" * 32
    ///     [["t=#{t},t=#{o},v1=#{g}"], ["t=#{o},t=#{t},v1=#{g}"], ["t=#{t},v1=#{w}", "v1=#{g}"],
    ///      ["v1=#{g}", "t=#{t}"], ["t=#{o},v1=#{w}", "t=#{t},v1=#{g}"]].each do |lines|
    ///       Stripe::Webhook::Signature.verify_header(p, lines.join(", "), s, tolerance: nil); puts "verifies"
    ///     rescue Stripe::SignatureVerificationError => e then puts "refused: #{e.message}"
    ///     end'
    ///
    /// It printed, in order: verifies, refused, verifies, verifies, refused
    /// (both refusals `No signatures found matching the expected signature
    /// for payload`).
    @Test("the first t wins, and every Stripe-Signature line's v1 counts, as stripe-ruby behind Puma")
    func stripeDuplicateTimestampAndHeaders() throws {
        let payload = try webhookFixture("stripe-payload.json")
        let stripe = WebhookSignature.stripe(secret: stripeSecret)
        let other = stripeT + 60
        let good = stripeMAC(t: "\(stripeT)", body: payload, secret: stripeSecret)
        let wrong = String(repeating: "ab", count: 32)
        func refusal(_ lines: String...) -> WebhookRefusal? {
            let headers = HTTPHeaders(lines.map { ("Stripe-Signature", $0) })
            return webhookRefusal(stripe, body: buffer(payload), headers: headers, now: stripeNow)
        }

        // One line, two `t`: the first wins.
        #expect(refusal("t=\(stripeT),t=\(other),v1=\(good)") == nil)
        #expect(refusal("t=\(other),t=\(stripeT),v1=\(good)")?.cause == .signatureMismatch)

        // Two lines: the second line's v1 counts.
        #expect(refusal("t=\(stripeT),v1=\(wrong)", "v1=\(good)") == nil)
        // Two lines: the second line holds the only t.
        #expect(refusal("v1=\(good)", "t=\(stripeT)") == nil)
        // Two lines, each with a t: the first line's t wins.
        #expect(
            refusal("t=\(other),v1=\(wrong)", "t=\(stripeT),v1=\(good)")?.cause == .signatureMismatch)
    }

    @Test("sendgrid-ruby 6.7.0's high-S fixture and an OpenSSL-made pair verify, at any age")
    func sendGridVectors() throws {
        let payload = try webhookFixture("sendgrid-gem-payload.bin")
        #expect(payload.count == 327)
        #expect(payload.suffix(2) == Data([0x0D, 0x0A]))

        // Named check 1 (ADR 0072 decision 3): the fixture's S is high, so
        // this keeps testing that no backend enforces low-S.
        let der = try #require(Data(base64Encoded: SendGridGemFixture.signature))
        let raw = try P256.Signing.ECDSASignature(derRepresentation: der).rawRepresentation
        let s = Array(raw[raw.startIndex + 32..<raw.startIndex + 64])
        #expect(p256HalfOrder.lexicographicallyPrecedes(s), "the fixture's s must be above n/2")

        let sendGrid = try WebhookSignature.sendGrid(publicKey: SendGridGemFixture.publicKey)
        let headers = sendGridHeaders(
            signature: SendGridGemFixture.signature, timestamp: SendGridGemFixture.timestamp)
        for now in [
            Date(timeIntervalSince1970: 1_600_112_502), stripeNow, Date(timeIntervalSince1970: 4_000_000_000),
        ] {
            let verified = try sendGrid.verify(body: buffer(payload), headers: headers, now: now)
            #expect(verified == payload)
        }

        let openSSLPayload = try webhookFixture("openssl-payload.bin")
        let openSSL = try WebhookSignature.sendGrid(publicKey: webhookFixtureLine("openssl-public-key.b64"))
        let openSSLHeaders = sendGridHeaders(
            signature: try webhookFixtureLine("openssl-signature.b64"), timestamp: openSSLTimestamp)
        let verified = try openSSL.verify(body: buffer(openSSLPayload), headers: openSSLHeaders, now: Date())
        #expect(verified == openSSLPayload)
    }

    @Test("a forged signature is refused")
    func forgedSignatureRefused() throws {
        let payload = try webhookFixture("stripe-payload.json")
        var generator = SplitMix64(seed: 441)
        let randomMAC = hex((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        let stripe = WebhookSignature.stripe(secret: stripeSecret)
        let forged = webhookRefusal(
            stripe, body: buffer(payload), headers: ["Stripe-Signature": "t=\(stripeT),v1=\(randomMAC)"])
        #expect(forged?.cause == .signatureMismatch)
        #expect(forged?.status == .badRequest)

        let sgPayload = try webhookFixture("sendgrid-gem-payload.bin")
        let sendGrid = try WebhookSignature.sendGrid(publicKey: SendGridGemFixture.publicKey)
        let otherKey = P256.Signing.PrivateKey()
        let otherSignature = try otherKey.signature(for: Data("other bytes".utf8)).derRepresentation
        for signature in [otherSignature.base64EncodedString(), SendGridGemFixture.failingSignature] {
            let refused = webhookRefusal(
                sendGrid, body: buffer(sgPayload),
                headers: sendGridHeaders(signature: signature, timestamp: SendGridGemFixture.timestamp))
            #expect(refused?.cause == .signatureMismatch)
            #expect(refused?.status == .unauthorized)
        }
    }

    @Test("a header signed with another secret is refused")
    func otherSecretRefused() throws {
        let payload = try webhookFixture("stripe-payload.json")
        let header = try webhookFixtureLine("stripe-header.txt")
        let refused = webhookRefusal(
            .stripe(secret: "whsec_someone_else"), body: buffer(payload),
            headers: ["Stripe-Signature": header])
        #expect(refused?.cause == .signatureMismatch)
    }

    @Test("sendgrid-ruby's FAILING_PUBLIC_KEY refuses the valid signature")
    func otherKeyRefused() throws {
        let payload = try webhookFixture("sendgrid-gem-payload.bin")
        let refused = webhookRefusal(
            try .sendGrid(publicKey: SendGridGemFixture.failingPublicKey), body: buffer(payload),
            headers: sendGridHeaders(
                signature: SendGridGemFixture.signature, timestamp: SendGridGemFixture.timestamp))
        #expect(refused?.cause == .signatureMismatch)
    }

    @Test("600 KB of CRLF, non-ASCII and NUL verifies as the same bytes; one changed bit is refused")
    func verifiesExactRawBytes() throws {
        var payload = Data()
        var line = 0
        while payload.count < 600 * 1024 {
            payload.append(Data("{\"line\":\(line),\"text\":\"Café résumé — naïve ✓ 日本語\"}\r\n".utf8))
            line += 1
        }
        payload.append(0x00)
        payload.append(Data("end\r\n".utf8))
        #expect(payload.count > 600 * 1024)

        let stripe = WebhookSignature.stripe(secret: stripeSecret)
        let stripeHeaders: HTTPHeaders = [
            "Stripe-Signature": WebhookTestSignature.stripe(
                body: payload, secret: stripeSecret, at: stripeNow)
        ]
        let key = P256.Signing.PrivateKey()
        let sendGrid = try WebhookSignature.sendGrid(
            publicKey: key.publicKey.derRepresentation.base64EncodedString())
        let sendGridHeaders = try WebhookTestSignature.sendGrid(body: payload, privateKey: key, at: stripeNow)

        #expect(try stripe.verify(body: buffer(payload), headers: stripeHeaders, now: stripeNow) == payload)
        #expect(
            try sendGrid.verify(body: buffer(payload), headers: sendGridHeaders, now: stripeNow) == payload)

        // oneChangedByteRefused, both schemes.
        for offset in [0, payload.count / 2, payload.count - 1] {
            var changed = payload
            changed[changed.startIndex + offset] ^= 0x01
            #expect(
                webhookRefusal(stripe, body: buffer(changed), headers: stripeHeaders)?.cause
                    == .signatureMismatch)
            #expect(
                webhookRefusal(sendGrid, body: buffer(changed), headers: sendGridHeaders)?.cause
                    == .signatureMismatch)
        }

        var otherTimestamp = sendGridHeaders
        otherTimestamp.replaceOrAdd(name: timestampHeader, value: String(stripeT + 1))
        #expect(
            webhookRefusal(sendGrid, body: buffer(payload), headers: otherTimestamp)?.cause
                == .signatureMismatch)
    }

    /// One row of ``malformedSignatureHeaders(_:)``.
    struct MalformedRow: Sendable, CustomTestStringConvertible {
        enum Scheme: Sendable { case stripe, sendGrid }
        enum Body: Sendable { case none, empty, bytes }

        let name: String
        let scheme: Scheme
        let headers: HTTPHeaders
        var body: Body = .bytes
        let cause: WebhookRefusal.Cause

        var testDescription: String { name }
    }

    static let rowBody = Data(#"{"id":"evt_malformed"}"#.utf8)

    static let malformedRows: [MalformedRow] = {
        let t = String(stripeT)
        let good = stripeMAC(t: t, body: rowBody, secret: stripeSecret)
        let badT = WebhookRefusal.Cause.malformedHeader("t is missing or not a number")
        let noV1 = WebhookRefusal.Cause.malformedHeader("no v1 signature")
        let notBase64 = WebhookRefusal.Cause.malformedHeader("signature is not base64")
        let notDER = WebhookRefusal.Cause.malformedHeader("signature is not DER")
        let maxT = String(Int64.max)
        let goodMaxT = stripeMAC(t: maxT, body: rowBody, secret: stripeSecret)
        func stripe(_ name: String, _ value: String, _ cause: WebhookRefusal.Cause) -> MalformedRow {
            MalformedRow(
                name: "stripe: \(name)", scheme: .stripe, headers: ["Stripe-Signature": value], cause: cause)
        }
        func sendGrid(_ name: String, _ headers: HTTPHeaders, _ cause: WebhookRefusal.Cause) -> MalformedRow {
            MalformedRow(name: "sendGrid: \(name)", scheme: .sendGrid, headers: headers, cause: cause)
        }
        let validSG = sendGridHeaders(
            signature: SendGridGemFixture.signature, timestamp: SendGridGemFixture.timestamp)
        func der(_ bytes: [UInt8]) -> HTTPHeaders {
            sendGridHeaders(
                signature: Data(bytes).base64EncodedString(), timestamp: SendGridGemFixture.timestamp)
        }
        return [
            MalformedRow(
                name: "stripe: no header", scheme: .stripe, headers: [:],
                cause: .missingHeader("Stripe-Signature")),
            stripe("empty header", "", badT),
            stripe("t=abc", "t=abc,v1=\(good)", badT),
            stripe("t=", "t=,v1=\(good)", badT),
            stripe("t=0x10", "t=0x10,v1=\(good)", badT),
            stripe("t=1_000", "t=1_000,v1=\(good)", badT),
            stripe("t=-5", "t=-5,v1=\(good)", badT),
            stripe("t=+5", "t=+5,v1=\(good)", badT),
            stripe("t with a space", "t= 5,v1=\(good)", badT),
            stripe("20-digit t", "t=12345678901234567890,v1=\(good)", badT),
            stripe("no t", "v1=\(good)", badT),
            stripe("t=1 alone", "t=1", noV1),
            stripe("t=1 and v0 only", "t=1,v0=\(good)", noV1),
            stripe("odd-length hex", "t=\(t),v1=\(good.dropLast())", .signatureMismatch),
            stripe("non-hex", "t=\(t),v1=\(String(repeating: "zz", count: 32))", .signatureMismatch),
            stripe("62 digits", "t=\(t),v1=\(good.dropLast(2))", .signatureMismatch),
            stripe("66 digits", "t=\(t),v1=\(good)00", .signatureMismatch),
            stripe("empty v1", "t=\(t),v1=", .signatureMismatch),
            stripe("t = Int64.max, correctly signed", "t=\(maxT),v1=\(goodMaxT)", .timestampOutsideTolerance),
            MalformedRow(
                name: "stripe: nil body", scheme: .stripe, headers: ["Stripe-Signature": "t=\(t),v1=\(good)"],
                body: .none, cause: .emptyBody),
            MalformedRow(
                name: "stripe: empty body", scheme: .stripe,
                headers: ["Stripe-Signature": "t=\(t),v1=\(good)"],
                body: .empty, cause: .emptyBody),
            sendGrid(
                "no signature header", [timestampHeader: SendGridGemFixture.timestamp],
                .missingHeader(signatureHeader)),
            sendGrid(
                "no timestamp header", [signatureHeader: SendGridGemFixture.signature],
                .missingHeader(timestampHeader)),
            sendGrid("no headers", [:], .missingHeader(signatureHeader)),
            sendGrid(
                "signature %%%", sendGridHeaders(signature: "%%%", timestamp: SendGridGemFixture.timestamp),
                notBase64),
            sendGrid(
                "signature with a line break",
                sendGridHeaders(
                    signature: SendGridGemFixture.signature.replacingOccurrences(of: "+", with: "\n+"),
                    timestamp: SendGridGemFixture.timestamp), notBase64),
            sendGrid("DER [0x30]", der([0x30]), notDER),
            sendGrid("DER 70 x 0xFF", der(Array(repeating: 0xFF, count: 70)), notDER),
            sendGrid("empty DER", der([]), notDER),
            MalformedRow(
                name: "sendGrid: nil body", scheme: .sendGrid, headers: validSG, body: .none,
                cause: .emptyBody),
            MalformedRow(
                name: "sendGrid: empty body", scheme: .sendGrid, headers: validSG, body: .empty,
                cause: .emptyBody),
        ]
    }()

    @Test("malformed input is a typed refusal, never a trap", arguments: malformedRows)
    func malformedSignatureHeaders(_ row: MalformedRow) throws {
        let signature: WebhookSignature
        switch row.scheme {
        case .stripe: signature = .stripe(secret: stripeSecret)
        case .sendGrid: signature = try .sendGrid(publicKey: SendGridGemFixture.publicKey)
        }
        let body: ByteBuffer? =
            switch row.body {
            case .none: nil
            case .empty: ByteBuffer()
            case .bytes: buffer(Self.rowBody)
            }
        let refused = try #require(
            webhookRefusal(signature, body: body, headers: row.headers, now: stripeNow))
        #expect(refused.cause == row.cause)
        #expect(refused.status == (row.scheme == .stripe ? .badRequest : .unauthorized))
        #expect(refused.scheme == (row.scheme == .stripe ? "stripe" : "sendGrid"))
        #expect(refused.reason == refused.status.reasonPhrase)
    }

    @Test("random headers are always a WebhookRefusal: none verifies, none traps")
    func randomHeadersNeverTrap() throws {
        var generator = SplitMix64(seed: 0x0441_0072)
        let tokens = [
            "t=", "v1=", "v0=", ",", "=", " ", ", ", "\t", "1765843200", "0", "9", "-", "+", "abcdef",
            "ABCDEF",
            "0123456789abcdef", String(repeating: "9", count: 25), String(stripeT), "x", "secret=", "%",
        ]
        func randomScalar() -> String {
            while true {
                if let scalar = Unicode.Scalar(UInt32.random(in: 0...0x10_FFFF, using: &generator)) {
                    return String(Character(scalar))
                }
            }
        }
        let stripe = WebhookSignature.stripe(secret: stripeSecret)
        let body = buffer(Self.rowBody)
        for _ in 0..<2_000 {
            var header = ""
            for _ in 0..<Int.random(in: 0...24, using: &generator) {
                if Int.random(in: 0..<8, using: &generator) == 0 {
                    header += randomScalar()
                } else {
                    header += tokens[Int.random(in: 0..<tokens.count, using: &generator)]
                }
            }
            #expect(
                webhookRefusal(stripe, body: body, headers: ["Stripe-Signature": header]) != nil, "\(header)")
        }

        let sendGrid = try WebhookSignature.sendGrid(publicKey: SendGridGemFixture.publicKey)
        func randomBytes(_ range: ClosedRange<Int>) -> [UInt8] {
            (0..<Int.random(in: range, using: &generator)).map { _ in
                UInt8.random(in: .min ... .max, using: &generator)
            }
        }
        func randomASCII(_ range: ClosedRange<Int>) -> String {
            String(
                decoding: (0..<Int.random(in: range, using: &generator)).map { _ in
                    UInt8.random(in: 0x20...0x7E, using: &generator)
                }, as: UTF8.self)
        }
        for _ in 0..<2_000 {
            let signature: String
            switch Int.random(in: 0..<3, using: &generator) {
            case 0: signature = Data(randomBytes(0...80)).base64EncodedString()
            case 1:
                let rest = randomBytes(0...72)
                let prefix: [UInt8] = [0x30, UInt8(truncatingIfNeeded: rest.count), 0x02]
                signature = Data(prefix + rest).base64EncodedString()
            default: signature = randomASCII(0...100)
            }
            let timestamp =
                Bool.random(using: &generator) ? randomASCII(0...20) : SendGridGemFixture.timestamp
            let refused = webhookRefusal(
                sendGrid, body: body, headers: sendGridHeaders(signature: signature, timestamp: timestamp))
            #expect(refused != nil, "\(signature) \(timestamp)")
        }
    }

    @Test("an unconfigured value refuses even a correctly signed request, before reading headers")
    func unconfiguredSecretRefuses() throws {
        let payload = Data(#"{"id":"evt_unconfigured"}"#.utf8)
        let stripeHeaders: HTTPHeaders = [
            "Stripe-Signature": WebhookTestSignature.stripe(
                body: payload, secret: stripeSecret, at: stripeNow)
        ]
        for secret in [nil, "", "  ", "\n\t"] as [String?] {
            let stripe = WebhookSignature.stripe(secret: secret)
            #expect(!stripe.isConfigured)
            for headers in [stripeHeaders, [:]] {
                let refused = webhookRefusal(stripe, body: buffer(payload), headers: headers)
                #expect(refused?.cause == .notConfigured)
                #expect(refused?.status == .badRequest)
            }
        }
        #expect(WebhookSignature.stripe(secret: stripeSecret).isConfigured)
        #expect(WebhookSignature.stripe(secret: " padded ").isConfigured)

        let key = P256.Signing.PrivateKey()
        let sendGridHeaders = try WebhookTestSignature.sendGrid(body: payload, privateKey: key, at: stripeNow)
        for publicKey in [nil, "", "  "] as [String?] {
            let sendGrid = try WebhookSignature.sendGrid(publicKey: publicKey)
            #expect(!sendGrid.isConfigured)
            for headers in [sendGridHeaders, [:]] {
                let refused = webhookRefusal(sendGrid, body: buffer(payload), headers: headers)
                #expect(refused?.cause == .notConfigured)
                #expect(refused?.status == .unauthorized)
            }
        }
        let configured = try WebhookSignature.sendGrid(
            publicKey: key.publicKey.derRepresentation.base64EncodedString())
        #expect(configured.isConfigured)
        #expect(webhookRefusal(configured, body: buffer(payload), headers: sendGridHeaders) == nil)
    }

    @Test("a SendGrid key that is set but does not parse throws WebhookKeyError.malformed")
    func malformedKeyThrows() throws {
        var generator = SplitMix64(seed: 72)
        let randomBytes = Data((0..<91).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        let der = try #require(Data(base64Encoded: SendGridGemFixture.publicKey))
        // One changed byte: the SEQUENCE length, the 0x04 point-format byte,
        // and one inside x. (CryptoKit on macOS does not check the algorithm
        // OIDs, bytes 6-22, so a change there can still parse.)
        let changedDERs = [1, 26, 40].map { offset in
            var changed = der
            changed[changed.startIndex + offset] ^= 0x01
            return changed.base64EncodedString()
        }
        let bad =
            [
                "not base64 !!",
                randomBytes.base64EncodedString(),
                String(SendGridGemFixture.publicKey.prefix(60)),
            ] + changedDERs
        for value in bad {
            #expect(throws: WebhookKeyError.malformed) { try WebhookSignature.sendGrid(publicKey: value) }
        }
        #expect(!WebhookKeyError.malformed.description.contains(SendGridGemFixture.publicKey))
        #expect(WebhookKeyError.malformed.description.contains("base64 DER"))

        var broken = SendGridGemFixture.publicKey
        broken.insert(contentsOf: "\r\n", at: broken.index(broken.startIndex, offsetBy: 40))
        broken.insert(contentsOf: "\n  ", at: broken.index(broken.startIndex, offsetBy: 80))
        #expect(try WebhookSignature.sendGrid(publicKey: broken).isConfigured)
    }

    @Test("configureWebhooks (the ADR's app code) refuses boot on a bad key and warns per unset variable")
    func malformedKeyRefusesBoot() async throws {
        let logs = WebhookLogRecorder()
        let app = try await Application.make(
            .testingApp,
            logger: Logger(label: "cumulus.webhooks.boot") { _ in WebhookLogHandler(recorder: logs) })
        do {
            let bad = ["SENDGRID_WEBHOOK_VERIFICATION_KEY": "not a key", "STRIPE_WEBHOOK_SECRET": "whsec_x"]
            #expect(throws: WebhookKeyError.malformed) {
                try configureWebhooks(app, environment: { bad[$0] })
            }
            #expect(app.storage[WebhookSignaturesKey.self] == nil)

            logs.reset()
            try configureWebhooks(app, environment: { _ in nil })
            let stored = try #require(app.storage[WebhookSignaturesKey.self])
            #expect(!stored.stripe.isConfigured && !stored.sendGrid.isConfigured)
            let warnings = logs.lines.filter { $0.level == .warning }.map(\.message)
            #expect(
                warnings == [
                    "STRIPE_WEBHOOK_SECRET is not set; its webhook refuses every event",
                    "SENDGRID_WEBHOOK_VERIFICATION_KEY is not set; its webhook refuses every event",
                ])
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    @Test("WebhookTestSignature matches stripe-ruby's generate_header byte for byte")
    func testSignersMatchVendorVectors() throws {
        let payload = try webhookFixture("stripe-payload.json")
        let header = WebhookTestSignature.stripe(body: payload, secret: stripeSecret, at: stripeNow)
        #expect(header == (try webhookFixtureLine("stripe-header.txt")))

        let key = P256.Signing.PrivateKey()
        let headers = try WebhookTestSignature.sendGrid(body: payload, privateKey: key, at: stripeNow)
        #expect(headers.first(name: timestampHeader) == String(stripeT))
        let sendGrid = try WebhookSignature.sendGrid(
            publicKey: key.publicKey.derRepresentation.base64EncodedString())
        #expect(try sendGrid.verify(body: buffer(payload), headers: headers, now: Date()) == payload)
    }
}

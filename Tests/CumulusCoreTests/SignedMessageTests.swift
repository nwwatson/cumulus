import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: - Support

/// A message with one `String` field.
private struct Greeting: SignedMessage, Equatable {
    static let purpose = "greeting"
    static let lifetime: Duration = .seconds(60)
    let text: String
}

/// The same fields as ``Greeting``, under another purpose.
private struct OtherGreeting: SignedMessage, Equatable {
    static let purpose = "other_greeting"
    static let lifetime: Duration = .seconds(60)
    let text: String
}

/// A third purpose, for the key cache and the concurrency test.
private struct Third: SignedMessage, Equatable {
    static let purpose = "third"
    static let lifetime: Duration = .seconds(60)
    let text: String
}

/// Two types sharing one purpose, with different fields.
private struct ShapeA: SignedMessage, Equatable {
    static let purpose = "shape"
    static let lifetime: Duration = .seconds(60)
    let text: String
}

private struct ShapeB: SignedMessage, Equatable {
    static let purpose = "shape"
    static let lifetime: Duration = .seconds(60)
    let count: Int
}

/// An empty purpose, which the precondition refuses.
private struct Unnamed: SignedMessage {
    static let purpose = ""
    static let lifetime: Duration = .seconds(60)
}

/// A lifetime whose expiry does not fit in 64 bits.
private struct Eternal: SignedMessage {
    static let purpose = "eternal"
    static let lifetime: Duration = .seconds(Int64.max)
}

/// A zero lifetime, which the precondition refuses.
private struct Instant: SignedMessage {
    static let purpose = "instant"
    static let lifetime: Duration = .zero
}

/// A lifetime under one second, which truncates to zero.
private struct Fleeting: SignedMessage {
    static let purpose = "fleeting"
    static let lifetime: Duration = .milliseconds(999)
}

/// The fixed signing time every test uses; none reads the wall clock.
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// Makes an app in `environment`, configures secrets from `secret` (unless
/// `configure` is false), runs `setup` and `test`, and shuts the app down.
private func withSecretsApp(
    _ environment: Environment = .testingApp, secret: String? = productionSecret, configure: Bool = true,
    setup: (Application) throws -> Void = { _ in }, _ test: (Application) async throws -> Void
) async throws {
    let app = try await Application.make(environment)
    do {
        if configure { try app.cumulus.secrets.configure(reading: secret) }
        try setup(app)
        try await test(app)
    } catch {
        try? await app.asyncShutdown()
        throw error
    }
    try await app.asyncShutdown()
}

/// The cookie key and the message keys `app` was configured with.
private func keys(_ app: Application) throws -> (cookie: SymmetricKey, messages: MessageKeys) {
    guard case .ready(let cookie, _, let messages) = try #require(app.cumulus.secrets.state) else {
        Issue.record("secrets are not ready")
        throw CancellationError()
    }
    return (cookie, messages)
}

/// The decoded body and MAC halves of `token`.
private func halves(_ token: String) throws -> (body: [UInt8], mac: [UInt8]) {
    let dot = try #require(token.lastIndex(of: "."))
    let body = try #require(Base64URL.decode(token[..<dot]))
    let mac = try #require(Base64URL.decode(token[token.index(after: dot)...]))
    return (body, mac)
}

/// A token framed from raw `body` and `mac` bytes.
private func token(body: some Sequence<UInt8>, mac: some Sequence<UInt8>) -> String {
    Base64URL.encode(body) + "." + Base64URL.encode(mac)
}

/// `body` MACed with `key`, in token framing.
private func token(body: [UInt8], key: SymmetricKey) -> String {
    token(body: body, mac: HMAC<SHA256>.authenticationCode(for: body, using: key))
}

/// The bytes of `key`, for comparing keys.
private func bytes(_ key: SymmetricKey) -> [UInt8] {
    key.withUnsafeBytes { Array($0) }
}

/// The payloads the round-trip and URL-safety tests sign.
private let payloads = ["", "x", "xy", "café / crème?&=+", String(repeating: "abcdefghij", count: 20)]

/// How a malformed token is spelled.
enum MalformedToken: String, CaseIterable, Sendable, CustomStringConvertible {
    case empty, dot, oneCharacter, trailingDot, leadingDot, twoDots, nonASCII, padded, standardAlphabet

    var description: String { rawValue }

    /// The text to verify, given a genuine token that contains `-` or `_`.
    func text(from genuine: String) -> String {
        switch self {
        case .empty: ""
        case .dot: "."
        case .oneCharacter: "a"
        case .trailingDot: "a."
        case .leadingDot: ".a"
        case .twoDots: "a.b.c"
        case .nonASCII: "é.é"
        case .padded: genuine.replacingOccurrences(of: ".", with: "=.") + "="
        case .standardAlphabet:
            genuine.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        }
    }
}

// MARK: - Tests

/// `SignedMessage` tokens (ADR 0041 decision 1).
///
/// The MAC is compared in constant time: `Secrets.verify` checks it with
/// `HMAC<SHA256>.isValidAuthenticationCode` (SignedMessage.swift); see the
/// comment there. There is no timing test.
@Suite("SignedMessage")
struct SignedMessageTests {
    @Test("a token round-trips its String payload, with no request in sight", arguments: payloads)
    func tokenRoundTrips(text: String) async throws {
        try await withSecretsApp { app in
            let token = try Greeting(text: text).sign(with: app.cumulus.secrets, now: t0)
            #expect(app.cumulus.secrets.verify(token, as: Greeting.self, now: t0) == Greeting(text: text))
        }
    }

    @Test("a token is URL-safe and reads back from a query string unescaped", arguments: payloads)
    func tokenIsURLSafe(text: String) async throws {
        try await withSecretsApp(setup: { app in
            app.get("verify") { req -> String in
                let token = req.query[String.self, at: "token"] ?? ""
                return req.application.cumulus.secrets.verify(token, as: Greeting.self, now: t0)?.text
                    ?? "<nil>"
            }
        }) { app in
            let token = try Greeting(text: text).sign(with: app.cumulus.secrets, now: t0)
            let alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.")
            #expect(token.allSatisfy(alphabet.contains))
            #expect(token.filter { $0 == "." }.count == 1)
            #expect(token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) == token)
            try await app.testing().test(.GET, "/verify?token=\(token)") { response in
                #expect(response.body.string == text)
            }
        }
    }

    @Test("a token is valid until its expiry, and nil from it on")
    func expiredTokenIsRejected() async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let token = try Greeting(text: "hi").sign(with: secrets, now: t0)
            for offset in [0, 59, 59.999] {
                #expect(secrets.verify(token, as: Greeting.self, now: t0 + offset) != nil, "at +\(offset)")
            }
            for offset in [60, 61, 1e9] {
                #expect(secrets.verify(token, as: Greeting.self, now: t0 + offset) == nil, "at +\(offset)")
            }
        }
    }

    @Test("signing mid-second floors the expiry to the whole second")
    func signingMidSecondFloorsTheExpiry() async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let token = try Greeting(text: "hi").sign(with: secrets, now: t0 + 0.75)
            #expect(secrets.verify(token, as: Greeting.self, now: t0 + 59.9) != nil)
            #expect(secrets.verify(token, as: Greeting.self, now: t0 + 60) == nil)
        }
    }

    @Test("one bit changed in the payload: nil")
    func alteredPayloadIsRejected() async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let genuine = try Greeting(text: "hello").sign(with: secrets, now: t0)
            var (body, mac) = try halves(genuine)
            let at = try #require(body.firstIndex(of: UInt8(ascii: "h")))
            body[at] ^= 1
            #expect(String(decoding: body, as: UTF8.self).contains("iello"))
            #expect(secrets.verify(token(body: body, mac: mac), as: Greeting.self, now: t0) == nil)
            #expect(secrets.verify(genuine, as: Greeting.self, now: t0) != nil)
        }
    }

    @Test("one bit changed in the first, a middle or the last signature byte: nil")
    func alteredSignatureIsRejected() async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let (body, mac) = try halves(try Greeting(text: "hello").sign(with: secrets, now: t0))
            for at in [0, mac.count / 2, mac.count - 1] {
                var altered = mac
                altered[at] ^= 1
                #expect(secrets.verify(token(body: body, mac: altered), as: Greeting.self, now: t0) == nil)
            }
        }
    }

    @Test("the expiry is signed: moving it later invalidates the token")
    func alteredExpiryIsRejected() async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let (body, mac) = try halves(try Greeting(text: "hello").sign(with: secrets, now: t0))
            let text = String(decoding: body, as: UTF8.self)
            let key = try #require(text.range(of: "\"exp\":"))
            let digits = text[key.upperBound...].prefix { $0.isNumber }
            let exp = try #require(Int64(digits))
            #expect(exp == 1_800_000_060)
            for later in [exp + 1, exp + 315_360_000] {
                let altered = text.replacingCharacters(
                    in: key.upperBound..<digits.endIndex, with: String(later))
                let forged = token(body: Array(altered.utf8), mac: mac)
                // When the genuine token is valid, and when only the forged
                // expiry would be.
                for now in [t0, Date(timeIntervalSince1970: Double(later) - 0.5)] {
                    #expect(secrets.verify(forged, as: Greeting.self, now: now) == nil)
                }
            }
        }
    }

    @Test(
        "every other final character of either half: nil",
        arguments: ["", "x", "xy"])
    func finalCharacterTamperIsRejected(text: String) async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let genuine = try Greeting(text: text).sign(with: secrets, now: t0)
            let dot = try #require(genuine.lastIndex(of: "."))
            let bodyHalf = genuine[..<dot]
            let macHalf = genuine[genuine.index(after: dot)...]
            let variants =
                finalCharacterVariants(of: macHalf).map { bodyHalf + "." + $0 }
                + finalCharacterVariants(of: bodyHalf).map { $0 + "." + macHalf }
            #expect(variants.count == 126)
            for variant in variants {
                #expect(secrets.verify(variant, as: Greeting.self, now: t0) == nil, "\(variant)")
            }
        }
    }

    @Test("every proper prefix, and the token without its first character: nil")
    func truncatedTokenIsRejected() async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let genuine = try Greeting(text: "hello").sign(with: secrets, now: t0)
            for length in 0..<genuine.count {
                #expect(secrets.verify(String(genuine.prefix(length)), as: Greeting.self, now: t0) == nil)
            }
            #expect(secrets.verify(String(genuine.dropFirst()), as: Greeting.self, now: t0) == nil)
        }
    }

    @Test("an empty or malformed token: nil, no trap", arguments: MalformedToken.allCases)
    func emptyAndMalformedTokensAreRejected(malformed: MalformedToken) async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let genuine = try #require(
                (0..<100).lazy.map { try? Greeting(text: "a\($0)").sign(with: secrets, now: t0) }
                    .first { $0?.contains(where: { $0 == "-" || $0 == "_" }) == true } ?? nil)
            let text = malformed.text(from: genuine)
            #expect(text != genuine)
            #expect(secrets.verify(text, as: Greeting.self, now: t0) == nil)
        }
    }

    @Test("a token of another purpose with the same fields: nil")
    func otherPurposeIsRejected() async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let greeting = try Greeting(text: "hi").sign(with: secrets, now: t0)
            let other = try OtherGreeting(text: "hi").sign(with: secrets, now: t0)
            #expect(secrets.verify(greeting, as: OtherGreeting.self, now: t0) == nil)
            #expect(secrets.verify(other, as: Greeting.self, now: t0) == nil)
            #expect(secrets.verify(greeting, as: Greeting.self, now: t0) == Greeting(text: "hi"))
            #expect(secrets.verify(other, as: OtherGreeting.self, now: t0) == OtherGreeting(text: "hi"))
        }
    }

    @Test("a token signed under another SECRET_KEY_BASE: nil; the same one verifies statelessly")
    func otherSecretIsRejected() async throws {
        let other = String(repeating: "fedcba9876543210", count: 4)
        try await withSecretsApp(.production()) { first in
            let token = try Greeting(text: "hi").sign(with: first.cumulus.secrets, now: t0)
            try await withSecretsApp(.production(), secret: other) { second in
                #expect(second.cumulus.secrets.verify(token, as: Greeting.self, now: t0) == nil)
            }
            try await withSecretsApp(.production()) { third in
                #expect(
                    third.cumulus.secrets.verify(token, as: Greeting.self, now: t0) == Greeting(text: "hi"))
            }
        }
    }

    @Test("a payload that does not decode as the type: nil, not a crash")
    func payloadThatDoesNotDecodeIsRejected() async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let token = try ShapeA(text: "hi").sign(with: secrets, now: t0)
            #expect(secrets.verify(token, as: ShapeB.self, now: t0) == nil)
            #expect(secrets.verify(token, as: ShapeA.self, now: t0) == ShapeA(text: "hi"))
        }
    }

    @Test(
        "a valid MAC over a body that is not an envelope: nil",
        arguments: [
            "not json", #"{"m":{"text":"x"}}"#, #"{"m":{"text":"x"},"exp":"soon"}"#, #"{"exp":9999999999}"#,
            "[]",
        ])
    func validMacOverABadBodyIsRejected(body: String) async throws {
        try await withSecretsApp { app in
            let key = try keys(app).messages.key(for: Greeting.purpose)
            let forged = token(body: Array(body.utf8), key: key)
            #expect(app.cumulus.secrets.verify(forged, as: Greeting.self, now: t0) == nil)
        }
    }

    @Test("a signed cookie value is not a token, and a token is not a signed cookie")
    func cookieSignatureIsNotAToken() async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let (cookieKey, messages) = try keys(app)
            let genuine = try Greeting(text: "hi").sign(with: secrets, now: t0)
            let (body, _) = try halves(genuine)
            let bodyText = String(decoding: body, as: UTF8.self)

            // (a) The token's body, signed as a cookie value.
            for wireName in ["session_token", "__Host-session_token"] {
                let cookie = SignedCookies.sign(bodyText, wireName: wireName, key: cookieKey)
                #expect(secrets.verify(cookie, as: Greeting.self, now: t0) == nil)
            }
            // (b) Token framing, MACed with the cookie key.
            #expect(secrets.verify(token(body: body, key: cookieKey), as: Greeting.self, now: t0) == nil)
            // (c) A genuine token read as a cookie.
            for wireName in ["session_token", "__Host-session_token"] {
                #expect(SignedCookies.verify(genuine, wireName: wireName, key: cookieKey) == nil)
            }
            // (d) Cookie framing MACed with the message key, read as a cookie;
            // the same framing with the cookie key is the control.
            let value = "v"
            let cookieBytes = Array("session_token=\(value)".utf8)
            let withMessageKey = token(
                body: Array(value.utf8),
                mac: HMAC<SHA256>.authenticationCode(
                    for: cookieBytes, using: messages.key(for: Greeting.purpose)))
            #expect(SignedCookies.verify(withMessageKey, wireName: "session_token", key: cookieKey) == nil)
            let withCookieKey = SignedCookies.sign(value, wireName: "session_token", key: cookieKey)
            #expect(SignedCookies.verify(withCookieKey, wireName: "session_token", key: cookieKey) == value)
            // (e) No purpose derives the cookie key.
            for purpose in [
                "greeting", "cookie", " cookie", "signed cookie", "cumulus signed cookie", ":", "x",
            ] {
                #expect(bytes(messages.key(for: purpose)) != bytes(cookieKey), "\(purpose)")
            }
        }
    }

    @Test("unconfigured secrets: sign throws notConfigured naming SECRET_KEY_BASE, verify is nil")
    func unconfiguredSecrets() async throws {
        let genuine = try await {
            var token = ""
            try await withSecretsApp { app in
                token = try Greeting(text: "hi").sign(with: app.cumulus.secrets, now: t0)
            }
            return token
        }()
        let expected = SecretsError.notConfigured(feature: "SignedMessage")
        #expect(expected.description.contains("SECRET_KEY_BASE"))
        #expect(expected.description.contains("try app.cumulus.secrets.configure()"))
        try await withSecretsApp(configure: false) { app in
            #expect(app.cumulus.secrets.state == nil)
            #expect(throws: expected) { try Greeting(text: "hi").sign(with: app.cumulus.secrets, now: t0) }
            #expect(app.cumulus.secrets.verify(genuine, as: Greeting.self, now: t0) == nil)
        }
        try await withSecretsApp(.production(["App", "assets", "build"]), secret: nil) { app in
            guard case .skipped = app.cumulus.secrets.state else {
                Issue.record("expected the skipped state")
                return
            }
            #expect(throws: expected) { try Greeting(text: "hi").sign(with: app.cumulus.secrets, now: t0) }
            #expect(app.cumulus.secrets.verify(genuine, as: Greeting.self, now: t0) == nil)
        }
    }

    @Test("development and testing share the public key; production does not")
    func developmentAndTestingShareThePublicKey() async throws {
        try await withSecretsApp { testing in
            let token = try Greeting(text: "hi").sign(with: testing.cumulus.secrets, now: t0)
            try await withSecretsApp(.developmentApp, secret: nil) { development in
                #expect(
                    development.cumulus.secrets.verify(token, as: Greeting.self, now: t0)
                        == Greeting(text: "hi"))
            }
            try await withSecretsApp(.production()) { production in
                #expect(production.cumulus.secrets.verify(token, as: Greeting.self, now: t0) == nil)
            }
        }
    }

    @Test("keys are cached per purpose, never per token")
    func keysAreCachedPerPurposeOnly() async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let messages = try keys(app).messages
            #expect(messages.derived.withLock { $0.count } == 0)
            let greeting = try Greeting(text: "hi").sign(with: secrets, now: t0)
            _ = try OtherGreeting(text: "hi").sign(with: secrets, now: t0)
            #expect(messages.derived.withLock { $0.count } == 2)
            for index in 0..<100 {
                let garbage =
                    Base64URL.encode(Array("garbage \(index)".utf8)) + "." + Base64URL.encode([UInt8(index)])
                #expect(secrets.verify(garbage, as: Greeting.self, now: t0) == nil)
                #expect(secrets.verify(garbage, as: Third.self, now: t0) == nil)
            }
            #expect(secrets.verify(greeting, as: Third.self, now: t0) == nil)
            #expect(messages.derived.withLock { Set($0.keys) } == ["greeting", "other_greeting", "third"])
            #expect(bytes(messages.key(for: "greeting")) == bytes(messages.key(for: "greeting")))
        }
    }

    @Test("signing and verifying from 200 concurrent tasks on one app")
    func concurrentSignAndVerify() async throws {
        try await withSecretsApp { app in
            let secrets = app.cumulus.secrets
            let results = try await withThrowingTaskGroup(of: Bool.self) { group in
                for index in 0..<200 {
                    group.addTask {
                        let text = "message \(index)"
                        switch index % 3 {
                        case 0:
                            let token = try Greeting(text: text).sign(with: secrets, now: t0)
                            return secrets.verify(token, as: Greeting.self, now: t0) == Greeting(text: text)
                        case 1:
                            let token = try OtherGreeting(text: text).sign(with: secrets, now: t0)
                            return secrets.verify(token, as: OtherGreeting.self, now: t0)
                                == OtherGreeting(text: text)
                        default:
                            let token = try Third(text: text).sign(with: secrets, now: t0)
                            return secrets.verify(token, as: Third.self, now: t0) == Third(text: text)
                        }
                    }
                }
                return try await group.reduce(into: [Bool]()) { $0.append($1) }
            }
            #expect(results.count == 200)
            #expect(results.allSatisfy { $0 })
        }
    }

    @Test("an empty purpose traps")
    func emptyPurposeTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.testingApp)
            _ = try Unnamed().sign(with: app.cumulus.secrets, now: Date(timeIntervalSince1970: 1_800_000_000))
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains(SignedMessageMessages.emptyPurpose(Unnamed.self)))
        #else
            _ = result
        #endif
    }

    @Test("a lifetime whose expiry overflows 64 bits traps")
    func overflowingLifetimeTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.testingApp)
            try app.cumulus.secrets.configure(reading: nil)
            _ = try Eternal().sign(with: app.cumulus.secrets, now: Date(timeIntervalSince1970: 1_800_000_000))
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains(SignedMessageMessages.overflowingLifetime(Eternal.self)))
        #else
            _ = result
        #endif
    }

    @Test("a zero lifetime traps instead of signing a dead token")
    func zeroLifetimeTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.testingApp)
            try app.cumulus.secrets.configure(reading: nil)
            _ = try Instant().sign(with: app.cumulus.secrets, now: Date(timeIntervalSince1970: 1_800_000_000))
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains(SignedMessageMessages.shortLifetime(Instant.self)))
        #else
            _ = result
        #endif
    }

    @Test("a sub-second lifetime traps instead of signing a dead token")
    func subSecondLifetimeTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.testingApp)
            try app.cumulus.secrets.configure(reading: nil)
            _ = try Fleeting().sign(
                with: app.cumulus.secrets, now: Date(timeIntervalSince1970: 1_800_000_000))
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains(SignedMessageMessages.shortLifetime(Fleeting.self)))
        #else
            _ = result
        #endif
    }
}

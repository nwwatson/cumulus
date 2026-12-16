import Foundation
import Testing
import Vapor

@testable import CumulusCore

// `app.cumulus.secrets.configureEncryption()` and the cipher behind
// `EncryptedString` (ADR 0073 decisions 2 and 3). No Mongo: the field type
// itself is tested in CumulusDataTests.

/// Runs `body` with an app in `environment`, shut down on every path.
private func withEncryptionApp(
    _ environment: Environment, _ body: (Application) async throws -> Void
) async throws {
    let app = try await Application.make(environment)
    do {
        try await body(app)
    } catch {
        try await app.asyncShutdown()
        throw error
    }
    try await app.asyncShutdown()
}

private let plaintext = Data("a webhook signing secret".utf8)
private let associatedData = Data("cumulus encrypted field\0webhooks\0signingSecret\0abc".utf8)
private let validKey = String(repeating: "k", count: 32)

@Suite("Secrets encryption")
struct SecretsEncryptionTests {
    @Test(
        "testing and development use the fixed key and never read the variable",
        arguments: [
            Environment(name: "testing", arguments: ["App"]),
            Environment(name: "development", arguments: ["App"]),
        ])
    func localEnvironmentsUseTheFixedKey(environment: Environment) async throws {
        try await withEncryptionApp(environment) { app in
            try app.cumulus.secrets.configureEncryption(reading: nil, secretKeyBase: nil)
            let sealed = try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
            #expect(try app.cumulus.secrets.open(sealed, authenticating: associatedData) == plaintext)
        }
    }

    @Test(
        "production and staging refuse to boot without a long enough value",
        arguments: ["production", "staging"], [nil, "", String(repeating: "x", count: 31)])
    func otherEnvironmentsRefuse(name: String, value: String?) async throws {
        try await withEncryptionApp(Environment(name: name, arguments: ["App"])) { app in
            let expected: SecretsError =
                switch value {
                case nil, "": .missing(variable: "ENCRYPTION_KEY", environment: name)
                default: .tooShort(variable: "ENCRYPTION_KEY", bytes: 31)
                }
            #expect(throws: expected) {
                try app.cumulus.secrets.configureEncryption(reading: value, secretKeyBase: nil)
            }
            #expect(app.cumulus.secrets.encryptionState == nil)
        }
    }

    @Test("production refuses a value equal to SECRET_KEY_BASE, and boots with another or none")
    func sameAsSecretKeyBaseRefuses() async throws {
        let production = Environment(name: "production", arguments: ["App"])
        try await withEncryptionApp(production) { app in
            #expect(throws: SecretsError.sameAsSecretKeyBase(variable: "ENCRYPTION_KEY")) {
                try app.cumulus.secrets.configureEncryption(reading: validKey, secretKeyBase: validKey)
            }
            #expect(app.cumulus.secrets.encryptionState == nil)
        }
        try await withEncryptionApp(production) { app in
            try app.cumulus.secrets.configureEncryption(
                reading: validKey, secretKeyBase: String(repeating: "s", count: 32))
            _ = try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
        }
        try await withEncryptionApp(production) { app in
            try app.cumulus.secrets.configureEncryption(reading: validKey, secretKeyBase: nil)
            _ = try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
        }
    }

    @Test("development with equal values boots: the variable is never read")
    func sameValueIsFineInDevelopment() async throws {
        try await withEncryptionApp(Environment(name: "development", arguments: ["App"])) { app in
            try app.cumulus.secrets.configureEncryption(reading: validKey, secretKeyBase: validKey)
            _ = try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
        }
    }

    @Test("32 bytes boots in production", arguments: ["production", "staging"])
    func thirtyTwoBytesBoots(name: String) async throws {
        try await withEncryptionApp(Environment(name: name, arguments: ["App"])) { app in
            try app.cumulus.secrets.configureEncryption(reading: validKey, secretKeyBase: nil)
            let sealed = try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
            #expect(try app.cumulus.secrets.open(sealed, authenticating: associatedData) == plaintext)
        }
    }

    @Test("App assets build reads nothing and turns nothing on")
    func assetsBuildReadsNothing() async throws {
        try await withEncryptionApp(.production(["App", "assets", "build"])) { app in
            try app.cumulus.secrets.configureEncryption(reading: nil, secretKeyBase: nil)
            #expect(throws: SecretsError.notConfigured(feature: "EncryptedString")) {
                try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
            }
        }
    }

    @Test("without the call, seal and open throw notConfigured")
    func notConfiguredThrows() async throws {
        try await withEncryptionApp(Environment(name: "testing", arguments: ["App"])) { app in
            #expect(throws: SecretsError.notConfigured(feature: "EncryptedString")) {
                try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
            }
            #expect(throws: SecretsError.notConfigured(feature: "EncryptedString")) {
                try app.cumulus.secrets.open(Data(count: 40), authenticating: associatedData)
            }
        }
    }

    @Test("a second call with another value changes nothing")
    func secondCallIsHarmless() async throws {
        try await withEncryptionApp(Environment(name: "production", arguments: ["App"])) { app in
            try app.cumulus.secrets.configureEncryption(reading: validKey, secretKeyBase: nil)
            let sealed = try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
            try app.cumulus.secrets.configureEncryption(
                reading: String(repeating: "o", count: 32), secretKeyBase: nil)
            #expect(try app.cumulus.secrets.open(sealed, authenticating: associatedData) == plaintext)
        }
    }

    @Test("configureEncryption and configure are independent")
    func independentOfConfigure() async throws {
        try await withEncryptionApp(Environment(name: "testing", arguments: ["App"])) { app in
            try app.cumulus.secrets.configureEncryption(reading: nil, secretKeyBase: nil)
            #expect(app.cumulus.secrets.state == nil)
            _ = try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
        }
        try await withEncryptionApp(Environment(name: "testing", arguments: ["App"])) { app in
            try app.cumulus.secrets.configure(reading: nil)
            #expect(app.cumulus.secrets.encryptionState == nil)
            #expect(throws: SecretsError.notConfigured(feature: "EncryptedString")) {
                try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
            }
        }
    }

    @Test("the error texts name the variable and the remedy, say nothing false, and carry no value")
    func errorTexts() {
        let value = "a-secret-value-nobody-should-see-0123456789"
        for error in [
            SecretsError.missing(variable: "ENCRYPTION_KEY", environment: "production"),
            .tooShort(variable: "ENCRYPTION_KEY", bytes: 31),
        ] {
            let text = error.description
            #expect(text.contains("ENCRYPTION_KEY"))
            #expect(text.contains("at least 32 bytes"))
            #expect(text.contains("openssl rand -hex 64"))
            #expect(!text.contains("sign cookies"))
        }
        let missing = SecretsError.missing(variable: "ENCRYPTION_KEY", environment: "production")
        #expect(missing.description.contains("encrypt EncryptedString fields"))

        let same = SecretsError.sameAsSecretKeyBase(variable: "ENCRYPTION_KEY").description
        #expect(same.contains("ENCRYPTION_KEY"))
        #expect(same.contains("SECRET_KEY_BASE"))
        #expect(same.contains("openssl rand -hex 64"))

        let notConfigured = SecretsError.notConfigured(feature: "EncryptedString").description
        #expect(notConfigured.contains("configureEncryption()"))
        #expect(notConfigured.contains("ENCRYPTION_KEY"))
        #expect(!notConfigured.contains("configure() in configure"))
        #expect(!notConfigured.contains("SECRET_KEY_BASE"))

        for text in [missing.description, same, notConfigured] {
            #expect(!text.contains(value))
        }
    }

    // MARK: The cipher

    @Test("open with other associated data is not authentic")
    func otherAssociatedDataIsNotAuthentic() async throws {
        try await withEncryptionApp(Environment(name: "testing", arguments: ["App"])) { app in
            try app.cumulus.secrets.configureEncryption(reading: nil, secretKeyBase: nil)
            let sealed = try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
            #expect(throws: EncryptionCipherError.notAuthentic) {
                try app.cumulus.secrets.open(sealed, authenticating: Data("other".utf8))
            }
        }
    }

    @Test("fewer than 28 bytes is malformed", arguments: [0, 27])
    func shortInputIsMalformed(count: Int) async throws {
        try await withEncryptionApp(Environment(name: "testing", arguments: ["App"])) { app in
            try app.cumulus.secrets.configureEncryption(reading: nil, secretKeyBase: nil)
            #expect(throws: EncryptionCipherError.malformed) {
                try app.cumulus.secrets.open(Data(count: count), authenticating: associatedData)
            }
        }
    }

    @Test("28 random bytes are not authentic")
    func randomBytesAreNotAuthentic() async throws {
        try await withEncryptionApp(Environment(name: "testing", arguments: ["App"])) { app in
            try app.cumulus.secrets.configureEncryption(reading: nil, secretKeyBase: nil)
            var generator = SystemRandomNumberGenerator()
            let bytes = Data((0..<28).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            #expect(throws: EncryptionCipherError.notAuthentic) {
                try app.cumulus.secrets.open(bytes, authenticating: associatedData)
            }
        }
    }

    @Test("two seals of the same input differ")
    func sealsDiffer() async throws {
        try await withEncryptionApp(Environment(name: "testing", arguments: ["App"])) { app in
            try app.cumulus.secrets.configureEncryption(reading: nil, secretKeyBase: nil)
            let first = try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
            let second = try app.cumulus.secrets.seal(plaintext, authenticating: associatedData)
            #expect(first != second)
            #expect(first.count == plaintext.count + 28)
        }
    }
}

import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// The key `purpose` gives an app booted in `environment` with `secret`.
private func appKey(
    _ purpose: String, environment: Environment = .production(), secret: String? = productionSecret
) async throws -> SymmetricKey {
    let app = try await Application.make(environment)
    do {
        try app.cumulus.secrets.configure(reading: secret)
        let key = try app.cumulus.secrets.key(for: purpose)
        try await app.asyncShutdown()
        return key
    } catch {
        try? await app.asyncShutdown()
        throw error
    }
}

/// `app.cumulus.secrets.key(for:)` (#507, ADR 0101).
@Suite("App keys")
struct AppKeyTests {
    @Test("one purpose under one secret always gives one 32-byte key")
    func keyIsStable() async throws {
        let first = try await appKey("post view ip hash")
        #expect(first.bitCount == 256)
        #expect(try await appKey("post view ip hash") == first)

        // Pinned, so a change to the derivation cannot pass unnoticed: every
        // hash an app has stored would stop matching.
        let expected = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(productionSecret.utf8)),
            info: Data("cumulus app key:post view ip hash".utf8), outputByteCount: 32)
        #expect(first == expected)
    }

    @Test("the second call answers the same key from the cache")
    func repeatedCallsAgree() async throws {
        let app = try await Application.make(.testingApp)
        try app.cumulus.secrets.configure(reading: nil)
        let keys = try (0..<3).map { _ in try app.cumulus.secrets.key(for: "a") }
        #expect(keys.allSatisfy { $0 == keys[0] })
        #expect(try app.cumulus.secrets.key(for: "b") != keys[0])
        #expect(try app.cumulus.secrets.key(for: "a") == keys[0])
        try await app.asyncShutdown()
    }

    @Test("another purpose and another secret each give another key")
    func purposesAndSecretsDiffer() async throws {
        let key = try await appKey("post view ip hash")
        #expect(try await appKey("post view ip hashes") != key)
        #expect(
            try await appKey("post view ip hash", secret: String(repeating: "z", count: 64)) != key)
    }

    @Test(
        "no purpose gives the cookie key or a message key",
        arguments: [
            "greeting", "cumulus signed cookie", "signed cookie", "cumulus signed message:greeting",
        ])
    func neverAFrameworkKey(purpose: String) async throws {
        let app = try await Application.make(.testingApp)
        try app.cumulus.secrets.configure(reading: nil)
        guard case .ready(let cookie, _, let messages) = try #require(app.cumulus.secrets.state) else {
            Issue.record("secrets are not ready")
            return
        }
        // The message key is derived first, so a shared cache would show.
        let message = messages.key(for: "greeting")
        let key = try app.cumulus.secrets.key(for: purpose)
        #expect(key != cookie)
        #expect(key != message)
        #expect(key != messages.key(for: purpose))
        try await app.asyncShutdown()
    }

    @Test("development and testing ignore the variable and share a key production never has")
    func localEnvironmentsUseThePublicKey() async throws {
        let testing = try await appKey("a", environment: .testingApp, secret: productionSecret)
        #expect(try await appKey("a", environment: .testingApp, secret: nil) == testing)
        #expect(try await appKey("a", environment: .developmentApp, secret: nil) == testing)
        #expect(try await appKey("a") != testing)
    }

    @Test("not configured, and skipped for assets build, both throw notConfigured")
    func withoutASecretItThrows() async throws {
        let expected = SecretsError.notConfigured(feature: "secrets.key(for:)")
        #expect(expected.description.contains("try app.cumulus.secrets.configure()"))

        let app = try await Application.make(.testingApp)
        #expect(throws: expected) { try app.cumulus.secrets.key(for: "a") }
        try await app.asyncShutdown()

        await #expect(throws: expected) {
            try await appKey("a", environment: .production(["App", "assets", "build"]), secret: nil)
        }
    }

    @Test("an empty purpose traps")
    func emptyPurposeTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.testingApp)
            try app.cumulus.secrets.configure(reading: nil)
            _ = try app.cumulus.secrets.key(for: "")
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("secrets.key(for:) needs a non-empty purpose"))
        #else
            _ = result
        #endif
    }
}

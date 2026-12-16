import CumulusCore
import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `EncryptedString` against a real server (ADR 0073 decision 8): what is
// stored is ciphertext, a document whose value no longer decrypts still
// loads, and a missing optional reads `nil`. The suite is the only writer of
// `encrypted_probe_hooks` and `encrypted_probe_settings` and drops both at
// the start and the end of every case.

@Model("encrypted_probe_hooks")
private struct ProbeHook {
    var id: ObjectID
    var url: String
    var signingSecret: EncryptedString
}

@Model("encrypted_probe_settings")
private struct ProbeSetting {
    var id: ObjectID
    var privateKey: EncryptedString?
}

/// Distinctive: not a substring of any key, value or collection name here.
private let secret = "zq7-signing-plaintext-41c9e2"

private func drop(_ db: Database) async {
    try? await db.mongo[ProbeHook.collection].drop()
    try? await db.mongo[ProbeSetting.collection].drop()
}

/// Runs `body` with a testing app whose encryption is configured, connected
/// to the test database with both collections empty; drops them after, on
/// the failure path too.
private func withEncryptedProbes(_ body: (Application, Database) async throws -> Void) async throws {
    try await withApp { app in
        try app.cumulus.secrets.configureEncryption()
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        await drop(db)
        do {
            try await body(app, db)
        } catch {
            await drop(db)
            throw error
        }
        await drop(db)
    }
}

private func newHook(with secrets: Application.Cumulus.Secrets, plaintext: String = secret) throws
    -> ProbeHook
{
    let id = ObjectID()
    return ProbeHook(
        id: id, url: "https://example.com/hook",
        signingSecret: try EncryptedString(plaintext, for: \ProbeHook.signingSecret, of: id, with: secrets))
}

/// The `DecryptionFailed` that `body` throws, or a recorded issue.
private func decryptionFailure(
    sourceLocation: SourceLocation = #_sourceLocation, _ body: () throws -> Void
) -> DecryptionFailed? {
    do {
        try body()
        Issue.record("decrypt did not throw", sourceLocation: sourceLocation)
    } catch let error as DecryptionFailed {
        return error
    } catch {
        Issue.record("decrypt threw \(error), not DecryptionFailed", sourceLocation: sourceLocation)
    }
    return nil
}

@Suite(
    "EncryptedString integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct EncryptedStringIntegrationTests {
    @Test("create, load and decrypt; then replace the secret, save, reload and decrypt")
    func roundTrip() async throws {
        try await withEncryptedProbes { app, db in
            let secrets = app.cumulus.secrets
            var hook = try newHook(with: secrets)
            try await hook.create(on: db)

            var loaded = try #require(try await ProbeHook.where(\.id == hook.id).first(on: db))
            #expect(try loaded.decrypt(\.signingSecret, with: secrets) == secret)

            loaded.signingSecret = try EncryptedString(
                "regenerated-secret", for: \ProbeHook.signingSecret, of: loaded.id, with: secrets)
            try await loaded.save(on: db)
            let reloaded = try await ProbeHook.find(\.id, hook.id, on: db)
            #expect(try reloaded.decrypt(\.signingSecret, with: secrets) == "regenerated-secret")
        }
    }

    @Test("a nil optional is not stored and reads nil, as does a document without the key")
    func optionalRoundTrip() async throws {
        try await withEncryptedProbes { app, db in
            let secrets = app.cumulus.secrets
            var setting = ProbeSetting(id: ObjectID(), privateKey: nil)
            try await setting.create(on: db)
            let raw = try #require(try await db.mongo[ProbeSetting.collection].findOne(["_id": setting.id]))
            #expect(raw["privateKey"] == nil)
            let created = try await ProbeSetting.find(\.id, setting.id, on: db)
            let createdKey = try created.decrypt(\.privateKey, with: secrets)
            #expect(createdKey == nil)

            let bareID = ObjectID()
            _ = try await db.mongo[ProbeSetting.collection].insert(["_id": bareID])
            let bare = try await ProbeSetting.find(\.id, bareID, on: db)
            #expect(bare.privateKey == nil)
            let bareKey = try bare.decrypt(\.privateKey, with: secrets)
            #expect(bareKey == nil)

            setting.privateKey = try EncryptedString(
                secret, for: \ProbeSetting.privateKey, of: setting.id, with: secrets)
            try await setting.save(on: db)
            let reloaded = try await ProbeSetting.find(\.id, setting.id, on: db)
            #expect(try reloaded.decrypt(\.privateKey, with: secrets) == secret)
        }
    }

    @Test("the stored value is a v1: string and the plaintext's bytes occur nowhere in the document")
    func storedValueIsCiphertext() async throws {
        try await withEncryptedProbes { app, db in
            var hook = try newHook(with: app.cumulus.secrets)
            try await hook.create(on: db)

            let raw = try #require(try await db.mongo[ProbeHook.collection].findOne(["_id": hook.id]))
            let stored = try #require(raw["signingSecret"] as? String)
            #expect(stored.hasPrefix("v1:"))
            let bytes = raw.makeData()
            #expect(bytes.range(of: Data(secret.utf8)) == nil)
            #expect(bytes.range(of: Data(stored.utf8)) != nil)  // the search itself works
        }
    }

    @Test("a plain string written by hand loads, and decrypt calls it malformed")
    func plaintextInDocumentRejected() async throws {
        try await withEncryptedProbes { app, db in
            var hook = try newHook(with: app.cumulus.secrets)
            try await hook.create(on: db)
            _ = try await db.mongo[ProbeHook.collection].updateOne(
                where: ["_id": hook.id], to: ["$set": ["signingSecret": "abc"] as Document])

            let loaded = try await ProbeHook.find(\.id, hook.id, on: db)
            let error = decryptionFailure {
                _ = try loaded.decrypt(\.signingSecret, with: app.cumulus.secrets)
            }
            #expect(error?.reason == .malformed)
            #expect(error?.field == "signingSecret")
            #expect(error?.id == hook.id)
        }
    }

    @Test("under another key the document loads, and decrypt calls it not authentic")
    func otherKeyFails() async throws {
        try await withEncryptedProbes { app, db in
            var hook = try newHook(with: app.cumulus.secrets)
            try await hook.create(on: db)

            let other = try await Application.make(Environment(name: "production", arguments: ["App"]))
            do {
                try other.cumulus.secrets.configureEncryption(
                    reading: String(repeating: "z", count: 32), secretKeyBase: nil)
                let otherDB = try await other.cumulus.database.connect(to: TestDatabase.url)
                let loaded = try await ProbeHook.find(\.id, hook.id, on: otherDB)
                let error = decryptionFailure {
                    _ = try loaded.decrypt(\.signingSecret, with: other.cumulus.secrets)
                }
                #expect(error?.reason == .notAuthentic)
            } catch {
                try? await other.asyncShutdown()
                throw error
            }
            try await other.asyncShutdown()
        }
    }

    @Test("a field holding a document fails to decode; a number loads as text and is malformed")
    func nonStringFieldFailsToDecode() async throws {
        try await withEncryptedProbes { app, db in
            var hook = try newHook(with: app.cumulus.secrets)
            try await hook.create(on: db)
            _ = try await db.mongo[ProbeHook.collection].updateOne(
                where: ["_id": hook.id], to: ["$set": ["signingSecret": ["v": 1] as Document] as Document])

            let error = await #expect(throws: (any Error).self) {
                _ = try await ProbeHook.find(\.id, hook.id, on: db)
            }
            // A decoding failure, not "no such document".
            #expect(!(error is ModelNotFound<ProbeHook>))

            // The driver's default (adaptive) decoding reads a number, a Bool
            // or an ObjectId into any `String` as its text, so such a value
            // loads, as it would into a `String` field; decrypt then refuses it.
            _ = try await db.mongo[ProbeHook.collection].updateOne(
                where: ["_id": hook.id], to: ["$set": ["signingSecret": 42] as Document])
            let loaded = try await ProbeHook.find(\.id, hook.id, on: db)
            let failure = decryptionFailure {
                _ = try loaded.decrypt(\.signingSecret, with: app.cumulus.secrets)
            }
            #expect(failure?.reason == .malformed)
        }
    }
}

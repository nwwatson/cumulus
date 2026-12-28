import CumulusCore
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `EncryptedString` without a database (ADR 0073 decisions 3–5 and 8): the
// round trip, the format, the bindings, tampering, malformed values,
// redaction and the error. Every call here is made with a bare
// `Application`'s secrets — all a command has — so no `Request` is involved.
// The Mongo cases are in `EncryptedStringIntegrationTests`.

@Model("encrypted_probe_hooks")
private struct Hook: Equatable {
    var id: ObjectID
    var name: String
    var signingSecret: EncryptedString
    var backupSecret: EncryptedString
}

/// A second collection with a field of the same BSON name as
/// `Hook.signingSecret`, so a value moved between them differs only in its
/// collection.
@Model("encrypted_probe_settings")
private struct Setting: Equatable {
    var id: ObjectID
    var signingSecret: EncryptedString?
}

private let secret = "whsec-9f3c1e7a-distinctive-plaintext"
private let backup = "bkp-4d2b8a06-other-plaintext"

/// Runs `body` with the secrets of a testing app; encryption is configured
/// unless `configured` is `false`.
private func withSecrets(
    configured: Bool = true, _ body: (Application.Cumulus.Secrets) async throws -> Void
) async throws {
    try await withApp { app in
        if configured {
            try app.cumulus.secrets.configureEncryption()
        }
        try await body(app.cumulus.secrets)
    }
}

/// The stored `v1:` string, read through `Codable` as the database would.
private func stored(_ value: EncryptedString) throws -> String {
    try JSONDecoder().decode(String.self, from: JSONEncoder().encode(value))
}

/// An `EncryptedString` holding `string` as stored, built through `Codable`
/// as a loaded document's would be.
private func encrypted(storing string: String) throws -> EncryptedString {
    try JSONDecoder().decode(EncryptedString.self, from: JSONEncoder().encode(string))
}

private func hook(_ id: ObjectID = ObjectID(), with secrets: Application.Cumulus.Secrets) throws -> Hook {
    Hook(
        id: id, name: "probe",
        signingSecret: try EncryptedString(secret, for: \Hook.signingSecret, of: id, with: secrets),
        backupSecret: try EncryptedString(backup, for: \Hook.backupSecret, of: id, with: secrets))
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

@Suite("EncryptedString")
struct EncryptedStringTests {
    @Test("a value encrypts and decrypts without a database")
    func roundTripsWithoutADatabase() async throws {
        try await withSecrets { secrets in
            let hook = try hook(with: secrets)
            #expect(try hook.decrypt(\.signingSecret, with: secrets) == secret)
            #expect(try hook.decrypt(\.backupSecret, with: secrets) == backup)
        }
    }

    @Test("an empty string encrypts and decrypts")
    func emptyStringRoundTrips() async throws {
        try await withSecrets { secrets in
            var hook = try hook(with: secrets)
            hook.signingSecret = try EncryptedString("", for: \Hook.signingSecret, of: hook.id, with: secrets)
            #expect(try hook.decrypt(\.signingSecret, with: secrets) == "")
        }
    }

    @Test("the same value encrypts differently every time, and both decrypt")
    func sameValueEncryptsDifferently() async throws {
        try await withSecrets { secrets in
            let id = ObjectID()
            let first = try hook(id, with: secrets)
            let second = try hook(id, with: secrets)
            #expect(try stored(first.signingSecret) != stored(second.signingSecret))
            #expect(first.signingSecret != second.signingSecret)
            #expect(try first.decrypt(\.signingSecret, with: secrets) == secret)
            #expect(try second.decrypt(\.signingSecret, with: secrets) == secret)
        }
    }

    @Test("the stored form is v1: and base64 of nonce, ciphertext and tag")
    func storedFormIsVersionedBase64() async throws {
        try await withSecrets { secrets in
            let value = try stored(hook(with: secrets).signingSecret)
            #expect(value.hasPrefix("v1:"))
            let body = try #require(Data(base64Encoded: String(value.dropFirst(3))))
            #expect(body.count == secret.utf8.count + 28)
            #expect(!value.contains(secret))
        }
    }

    @Test(
        "a changed byte of the nonce, the ciphertext or the tag is not authentic",
        arguments: ["nonce", "ciphertext", "tag"])
    func tamperedCiphertextFails(part: String) async throws {
        try await withSecrets { secrets in
            var hook = try hook(with: secrets)
            var body = try #require(Data(base64Encoded: String(try stored(hook.signingSecret).dropFirst(3))))
            let index =
                switch part {
                case "nonce": 0
                case "ciphertext": 12
                default: body.count - 1
                }
            body[index] ^= 0x01
            hook.signingSecret = try encrypted(storing: "v1:" + body.base64EncodedString())
            let error = decryptionFailure { _ = try hook.decrypt(\.signingSecret, with: secrets) }
            #expect(error?.reason == .notAuthentic)
        }
    }

    @Test("a value moved to another field of the same document is not authentic")
    func ciphertextBoundToField() async throws {
        try await withSecrets { secrets in
            var hook = try hook(with: secrets)
            hook.backupSecret = hook.signingSecret
            let error = decryptionFailure { _ = try hook.decrypt(\.backupSecret, with: secrets) }
            #expect(error?.reason == .notAuthentic)
            #expect(error?.field == "backupSecret")
        }
    }

    @Test("a value moved to the same field of another document is not authentic")
    func ciphertextBoundToDocument() async throws {
        try await withSecrets { secrets in
            let original = try hook(with: secrets)
            var other = try hook(with: secrets)
            other.signingSecret = original.signingSecret
            let error = decryptionFailure { _ = try other.decrypt(\.signingSecret, with: secrets) }
            #expect(error?.reason == .notAuthentic)
            #expect(error?.id == other.id)
        }
    }

    @Test("a value moved to a same-named field of the same id in another collection is not authentic")
    func ciphertextBoundToCollection() async throws {
        try await withSecrets { secrets in
            let hook = try hook(with: secrets)
            // Same id, same BSON field name: only the collection differs.
            #expect(Hook.fieldPath(\Hook.signingSecret) == Setting.fieldPath(\Setting.signingSecret))
            let setting = Setting(id: hook.id, signingSecret: hook.signingSecret)
            let error = decryptionFailure { _ = try setting.decrypt(\.signingSecret, with: secrets) }
            #expect(error?.reason == .notAuthentic)
            #expect(error?.model == "Setting")
        }
    }

    @Test(
        "a stored value that is not v1: base64 of a sealed box is malformed",
        arguments: [
            "abc", "", "v1:", "v1:not base64!", "v1:" + Data(count: 27).base64EncodedString(),
            "v2:" + Data(count: 40).base64EncodedString(),
        ])
    func malformedValuesAreRejected(value: String) async throws {
        try await withSecrets { secrets in
            var hook = try hook(with: secrets)
            hook.signingSecret = try encrypted(storing: value)
            let error = decryptionFailure { _ = try hook.decrypt(\.signingSecret, with: secrets) }
            #expect(error?.reason == .malformed)
        }
    }

    @Test(
        "a sealed value re-encoded as non-canonical base64 is malformed",
        arguments: ["extra padding", "unused bits"])
    func nonCanonicalBase64IsMalformed(alteration: String) async throws {
        try await withSecrets { secrets in
            var hook = try hook(with: secrets)
            // One byte of plaintext seals to 29 bytes; 29 mod 3 is 2, so the
            // base64 ends in one `=` and its last data character carries two
            // unused bits.
            hook.signingSecret = try EncryptedString(
                "x", for: \Hook.signingSecret, of: hook.id, with: secrets)
            #expect(try hook.decrypt(\.signingSecret, with: secrets) == "x")
            let body = String(try stored(hook.signingSecret).dropFirst(3))
            #expect(body.hasSuffix("=") && !body.hasSuffix("=="))
            let altered: String
            switch alteration {
            case "extra padding":
                altered = body + "="
            default:
                let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
                var characters = Array(body)
                let last = characters.count - 2
                let index = try #require(alphabet.firstIndex(of: characters[last]))
                characters[last] = alphabet[index ^ 0x01]
                altered = String(characters)
            }
            // Foundation decodes the altered body to the same bytes.
            #expect(Data(base64Encoded: altered) == Data(base64Encoded: body))
            hook.signingSecret = try encrypted(storing: "v1:" + altered)
            let error = decryptionFailure { _ = try hook.decrypt(\.signingSecret, with: secrets) }
            #expect(error?.reason == .malformed)
        }
    }

    @Test("a valid v2: body is still malformed: only v1: is read")
    func otherVersionIsMalformed() async throws {
        try await withSecrets { secrets in
            var hook = try hook(with: secrets)
            let body = try stored(hook.signingSecret).dropFirst(3)
            hook.signingSecret = try encrypted(storing: "v2:" + body)
            let error = decryptionFailure { _ = try hook.decrypt(\.signingSecret, with: secrets) }
            #expect(error?.reason == .malformed)
        }
    }

    @Test("an authentic value whose plaintext is not UTF-8 is malformed")
    func nonUTF8PlaintextIsMalformed() async throws {
        try await withSecrets { secrets in
            var hook = try hook(with: secrets)
            let combined = try secrets.seal(
                Data([0xFF, 0xFE]),
                authenticating: EncryptedString.associatedData(
                    collection: Hook.collection, path: "signingSecret", id: hook.id))
            hook.signingSecret = try encrypted(storing: "v1:" + combined.base64EncodedString())
            let error = decryptionFailure { _ = try hook.decrypt(\.signingSecret, with: secrets) }
            #expect(error?.reason == .malformed)
        }
    }

    @Test("a nil optional decrypts to nil, with or without a key", arguments: [true, false])
    func optionalNilDecryptsToNil(configured: Bool) async throws {
        try await withSecrets(configured: configured) { secrets in
            let setting = Setting(id: ObjectID(), signingSecret: nil)
            let plaintext = try setting.decrypt(\.signingSecret, with: secrets)
            #expect(plaintext == nil)
        }
    }

    @Test("an optional field encrypts and decrypts")
    func optionalRoundTripsWithoutADatabase() async throws {
        try await withSecrets { secrets in
            var setting = Setting(id: ObjectID(), signingSecret: nil)
            setting.signingSecret = try EncryptedString(
                secret, for: \Setting.signingSecret, of: setting.id, with: secrets)
            #expect(try setting.decrypt(\.signingSecret, with: secrets) == secret)
        }
    }

    @Test("without configureEncryption, encrypting and decrypting throw notConfigured")
    func notConfiguredThrows() async throws {
        try await withSecrets(configured: false) { secrets in
            let notConfigured = SecretsError.notConfigured(feature: "EncryptedString")
            #expect(throws: notConfigured) {
                try EncryptedString(secret, for: \Hook.signingSecret, of: ObjectID(), with: secrets)
            }
            #expect(throws: notConfigured) {
                try EncryptedString(secret, for: \Setting.signingSecret, of: ObjectID(), with: secrets)
            }
            let body = "v1:" + Data(count: 40).base64EncodedString()
            let hook = Hook(
                id: ObjectID(), name: "probe", signingSecret: try encrypted(storing: body),
                backupSecret: try encrypted(storing: body))
            #expect(throws: notConfigured) { try hook.decrypt(\.signingSecret, with: secrets) }
            let setting = Setting(id: ObjectID(), signingSecret: try encrypted(storing: body))
            #expect(throws: notConfigured) { try setting.decrypt(\.signingSecret, with: secrets) }
        }
    }

    @Test(
        "print, interpolation, describing, reflecting, dump and debugPrint show neither plaintext nor ciphertext"
    )
    func encryptedValueIsRedacted() async throws {
        try await withSecrets { secrets in
            let hook = try hook(with: secrets)
            let setting = Setting(
                id: hook.id,
                signingSecret: try EncryptedString(
                    secret, for: \Setting.signingSecret, of: hook.id, with: secrets))
            let ciphertexts =
                try [stored(hook.signingSecret), stored(hook.backupSecret)]
                + [stored(try #require(setting.signingSecret))]
            let forbidden = [secret, backup] + ciphertexts + ciphertexts.map { String($0.dropFirst(3)) }

            func forms(_ value: Any) -> [String] {
                var dumped = ""
                dump(value, to: &dumped)
                var debugPrinted = ""
                debugPrint(value, to: &debugPrinted)
                var printed = ""
                print(value, to: &printed)
                return [
                    "\(value)", String(describing: value), String(reflecting: value), dumped, debugPrinted,
                    printed,
                ]
            }

            let marker = "EncryptedString([redacted])"
            let valueForms = forms(hook.signingSecret)
            #expect("\(hook.signingSecret)" == marker)
            #expect(String(describing: hook.signingSecret) == marker)
            #expect(String(reflecting: hook.signingSecret) == marker)
            for form in valueForms {
                #expect(form.contains(marker), "\(form)")
            }
            for form in valueForms + forms(hook) + forms(setting) + forms(setting.signingSecret as Any) {
                for value in forbidden {
                    #expect(!form.contains(value), "\(form)")
                }
            }
            #expect(forms(hook).allSatisfy { $0.contains(marker) })
            #expect(forms(setting).allSatisfy { $0.contains(marker) })
        }
    }

    @Test("DecryptionFailed names the model, field and id, and no value")
    func decryptionFailedNamesNoValue() async throws {
        try await withSecrets { secrets in
            var hook = try hook(with: secrets)
            let ciphertext = try stored(hook.signingSecret)
            hook.backupSecret = hook.signingSecret
            let notAuthentic = try #require(
                decryptionFailure { _ = try hook.decrypt(\.backupSecret, with: secrets) })
            #expect(
                notAuthentic.description
                    == "Hook.backupSecret of \(hook.id.hexString) did not decrypt (not authentic): the encryption key "
                    + "changed, or the stored value was altered or copied from another document or field")

            hook.signingSecret = try encrypted(storing: "abc")
            let malformed = try #require(
                decryptionFailure { _ = try hook.decrypt(\.signingSecret, with: secrets) })
            #expect(
                malformed.description
                    == "Hook.signingSecret of \(hook.id.hexString) did not decrypt (malformed): the stored value is "
                    + "not an EncryptedString in the v1: format, for example a plain string written into the "
                    + "document by hand")

            for error in [notAuthentic, malformed] {
                #expect(error.model == "Hook")
                #expect(!error.description.contains(secret))
                #expect(!error.description.contains(ciphertext))
                #expect(!error.description.contains(String(ciphertext.dropFirst(3))))
                #expect(!String(reflecting: error).contains(secret))
            }
            // Without the id, whose random hex digits can hold "abc".
            #expect(
                !malformed.description.replacingOccurrences(of: hook.id.hexString, with: "").contains("abc"))
        }
    }

    @Test("DecryptionFailed is a 500 whose AbortError reason carries no detail")
    func decryptionFailedIsA500WithoutDetail() {
        let error = DecryptionFailed(
            model: "Hook", field: "signingSecret", id: ObjectID(), reason: .notAuthentic)
        #expect(error.status == .internalServerError)
        #expect((error as any AbortError).reason == "Internal Server Error")
        #expect(error.reason == .notAuthentic)
    }

    @Test("JSONEncoder writes no plaintext, and the decoded model still decrypts")
    func encryptedValueNotInJSON() async throws {
        try await withSecrets { secrets in
            let hook = try hook(with: secrets)
            let json = try JSONEncoder().encode(hook)
            let text = String(decoding: json, as: UTF8.self)
            #expect(!text.contains(secret))
            #expect(!text.contains(backup))
            let decoded = try JSONDecoder().decode(Hook.self, from: json)
            #expect(decoded == hook)
            #expect(try decoded.decrypt(\.signingSecret, with: secrets) == secret)
        }
    }

    @Test("a value equals itself after a JSON round trip")
    func equalityComparesCiphertext() async throws {
        try await withSecrets { secrets in
            let value = try hook(with: secrets).signingSecret
            #expect(try encrypted(storing: stored(value)) == value)
        }
    }
}

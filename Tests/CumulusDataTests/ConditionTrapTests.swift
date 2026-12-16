import Foundation
import Testing

@testable import CumulusData

@Embedded
private struct Glaze {
    var colour = "clear"
}

@Model("pots")
private struct Pot {
    var id: ObjectID
    var glaze: Glaze?
}

/// A model with encrypted fields (ADR 0073 decision 6): every KeyPath to one
/// traps in `Condition.path`; `readonlyFields` resolves without it.
@Model("vaults")
private struct Vault {
    var id: ObjectID
    var label: String
    var secret: EncryptedString
    var optionalSecret: EncryptedString?

    static var readonlyFields: [PartialKeyPath<Vault>] { [\.secret] }
}

/// An `EncryptedString` built the way a loaded document's is; exit-test
/// bodies cannot capture, so each builds its own.
private func storedValue() throws -> EncryptedString {
    try JSONDecoder().decode(EncryptedString.self, from: Data("\"v1:AAAA\"".utf8))
}

// The trap fires in every configuration, so the exit half is unconditional.
// A `preconditionFailure` message prints in debug builds only (ADR 0021), so
// the stderr assertion is a debug-configuration pin.
@Suite("Unresolvable KeyPath trap")
struct ConditionTrapTests {
    @Test("Condition.path traps on a path through an optional @Embedded")
    func pathThroughAnOptionalEmbeddedTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Condition<Pot>.path(\Pot.glaze?.colour)
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Pot has no stored field for"))
        #else
            _ = result
        #endif
    }

    @Test("the == operator reaches the same trap")
    func operatorThroughAnOptionalEmbeddedTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = \Pot.glaze?.colour == "blue"
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Pot has no stored field for"))
        #else
            _ = result
        #endif
    }

    // MARK: Encrypted fields (ADR 0073 decision 6)

    @Test("== on an encrypted field traps, naming the model and field")
    func queryOnEncryptedFieldTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = \Vault.secret == (try storedValue())
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Vault.secret is an EncryptedString"))
        #else
            _ = result
        #endif
    }

    @Test("== nil on an optional encrypted field traps")
    func nilQueryOnEncryptedFieldTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = \Vault.optionalSecret == nil
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Vault.optionalSecret is an EncryptedString"))
        #else
            _ = result
        #endif
    }

    @Test(".set on an encrypted field traps")
    func setOnEncryptedFieldTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = FieldUpdate<Vault>.set(\.secret, to: try storedValue())
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Vault.secret is an EncryptedString"))
        #else
            _ = result
        #endif
    }

    @Test(".sort on an encrypted field traps")
    func sortOnEncryptedFieldTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Vault.where(\.label == "a").sort(\.secret)
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Vault.secret is an EncryptedString"))
        #else
            _ = result
        #endif
    }

    @Test("an Index on an encrypted field traps")
    func indexOnEncryptedFieldTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Index<Vault>(\.secret)
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Vault.secret is an EncryptedString"))
        #else
            _ = result
        #endif
    }

    @Test("presence on an optional encrypted field traps")
    func presenceOnEncryptedFieldTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = ValidationRule<Vault>.presence(\.optionalSecret)
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Vault.optionalSecret is an EncryptedString"))
        #else
            _ = result
        #endif
    }

    @Test("unique on an encrypted field traps")
    func uniqueOnEncryptedFieldTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = ValidationRule<Vault>.unique(\.secret)
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("Vault.secret is an EncryptedString"))
        #else
            _ = result
        #endif
    }

    @Test("a plain field of the same model resolves, and readonlyFields may name an encrypted field")
    func plainFieldBesideEncryptedOneResolves() {
        #expect(Condition<Vault>.path(\Vault.label) == "label")
        #expect(Vault.readonlyFieldsProblem == nil)
        #expect(Vault.readonlyFieldNames == ["secret"])
    }
}

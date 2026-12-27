import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// The mistakes in a search, a value, a validation rule and an encrypted field
// that compile, and must fail one request and not the server (#697, ADR 0112).
// `updateAll`, `batches` and `deleteAll` are in their own suites.

private struct Unencodable: Codable, Equatable, Sendable {
    struct Refused: Error {}
    init() {}
    init(from decoder: any Decoder) throws {}
    func encode(to encoder: any Encoder) throws { throw Refused() }
}

@Model("invalid_write_probe")
private struct Probe {
    var id: ObjectID = ObjectID()
    var title: String
    var secret: EncryptedString?
    var odd: Unencodable?

    var shout: String { title.uppercased() }
    var hidden: EncryptedString? { secret }
}

/// Models that differ in their one rule, over one collection.
private protocol RuledProbe: Model {
    init(title: String)
}

@Model("invalid_write_probe")
private struct ComputedRule: RuledProbe {
    var id: ObjectID = ObjectID()
    var title: String
    var shout: String { title.uppercased() }
    init(title: String) { self.title = title }
    static var validations: [ValidationRule<ComputedRule>] { [.presence(\.shout)] }
}

@Model("invalid_write_probe")
private struct ComputedUnique: RuledProbe {
    var id: ObjectID = ObjectID()
    var title: String
    var shout: String { title.uppercased() }
    init(title: String) { self.title = title }
    static var validations: [ValidationRule<ComputedUnique>] {
        [.unique(\.shout, caseSensitive: false)]
    }
}

@Model("invalid_write_probe")
private struct EncryptedRule: RuledProbe {
    var id: ObjectID = ObjectID()
    var title: String
    var secret: EncryptedString?
    init(title: String) { self.title = title }
    static var validations: [ValidationRule<EncryptedRule>] { [.presence(\.secret)] }
}

@Model("invalid_write_probe")
private struct ComputedError: RuledProbe {
    var id: ObjectID = ObjectID()
    var title: String
    var shout: String { title.uppercased() }
    init(title: String) { self.title = title }
    static var validations: [ValidationRule<ComputedError>] {
        [.custom { _, errors, _ in errors.add(\.shout, "is too loud") }]
    }
}

@Suite("Mistakes in a write, without a database")
struct InvalidWriteTests {
    @Test("a value that does not encode is a problem of its condition, and names the field")
    func unencodableValue() throws {
        let conditions = [
            \Probe.odd == Unencodable(), \Probe.odd != Unencodable(), .in(\.odd, [Unencodable()]),
            .or(\.title == "a", \.odd == Unencodable()),
        ]
        for condition in conditions {
            let problem = try #require(condition.problem as? InvalidQuery<Probe>)
            #expect(problem.description.hasPrefix("Probe.odd: the value does not encode as BSON"))
        }
        let change = FieldUpdate<Probe>.set(\.odd, to: Unencodable())
        #expect(throws: InvalidQuery<Probe>.self) { try FieldUpdate<Probe>.updateDocument([change]) }
    }

    @Test("a text search without a text index is a problem of the query, blank or not")
    func noTextIndex() {
        for search in ["swift", " "] {
            let problem = Query<Probe>().text(search).problem as? InvalidQuery<Probe>
            #expect(problem?.reason == .noTextIndex)
        }
    }

    @Test("an error on a field that cannot hold one is kept as a problem, and reading it is empty")
    func errorsOnUnstoredField() {
        var errors = ValidationErrors<Probe>()
        errors.add(\.shout, "is too loud")
        #expect(errors.problem?.reason == .notStored)
        #expect(errors[\.shout] == [])
        #expect(errors[\.title] == [])
    }

    @Test("encrypting for, or decrypting, a property that is not stored throws")
    func encryptedKeyPath() async throws {
        try await withApp { app in
            let secrets = app.cumulus.secrets
            #expect(throws: UnqueryableField<Probe>.self) {
                try EncryptedString("x", for: \Probe.hidden, of: ObjectID(), with: secrets)
            }
            #expect(throws: UnqueryableField<Probe>.self) {
                try Probe(title: "a").decrypt(\.hidden, with: secrets)
            }
        }
    }
}

@Suite(
    "Mistakes in a write, against MongoDB", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct InvalidWriteIntegrationTests {
    @Test("a bad rule fails create and save, and nothing is written")
    func badRuleFailsTheWrite() async throws {
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)
            try? await db.mongo[Probe.collection].drop()

            func expectRefused<M: RuledProbe>(_ model: M.Type) async throws {
                var fresh = M(title: "new")
                await #expect(throws: UnqueryableField<M>.self) { try await fresh.create(on: db) }
                #expect(try await M.count(on: db) == 0)
                try await fresh.insert(on: db)
                await #expect(throws: UnqueryableField<M>.self) { try await fresh.save(on: db) }
                try await fresh.delete(on: db)
            }
            try await expectRefused(ComputedRule.self)
            try await expectRefused(ComputedUnique.self)
            try await expectRefused(EncryptedRule.self)
            try await expectRefused(ComputedError.self)

            await #expect(throws: InvalidQuery<Probe>.self) {
                try await Query<Probe>().text("swift").all(on: db)
            }
            try? await db.mongo[Probe.collection].drop()
        }
    }
}

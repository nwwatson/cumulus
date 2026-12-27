import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// A query on a KeyPath that names no queryable field throws when it runs, and
// never stops the process (#694, ADR 0111). The integration suite is the only
// writer of `unqueryable_probe` and drops it around its one case.

@Embedded
private struct Preview {
    var title = ""
}

@Model("unqueryable_probe")
private struct Probe {
    var id: ObjectID
    var body: String
    var visits: Int = 0
    var tags: [String] = []
    var preview: Preview?
    var secret: EncryptedString?
    var seenAt: Date = Date(timeIntervalSince1970: 0)

    var words: Int { body.split(separator: " ").count }
    var labels: [String] { tags }
    var day: Date { seenAt }
    var night: Date? { seenAt }

    static var indexes: [Index<Probe>] { [.text(\.body)] }
}

extension Optional where Wrapped == any Error {
    fileprivate var unqueryable: UnqueryableField<Probe>? { self as? UnqueryableField<Probe> }
}

private func problem(_ body: () async throws -> Void) async -> UnqueryableField<Probe>? {
    await #expect(throws: UnqueryableField<Probe>.self) { try await body() }
}

@Suite("Unqueryable fields, without a database")
struct UnqueryableFieldTests {
    @Test("building a query on a field that is not stored does not stop the process")
    func buildingIsSafe() {
        #expect((\Probe.words > 3).problem.unqueryable?.reason == .notStored)
        #expect((\Probe.preview?.title == "a").problem.unqueryable?.reason == .notStored)
        #expect((\Probe.preview?.title == nil).problem.unqueryable?.reason == .notStored)
        #expect(Condition<Probe>.exists(\.words).problem.unqueryable?.reason == .notStored)
        #expect(Condition<Probe>.in(\.words, [1]).problem.unqueryable?.reason == .notStored)
        #expect(Condition<Probe>.contains(\.labels, "a").problem.unqueryable?.reason == .notStored)
        #expect(Condition<Probe>.contains(\.preview?.title, "a").problem.unqueryable?.reason == .notStored)
        #expect(Probe.sort(\.words).problem.unqueryable?.reason == .notStored)
        #expect(Probe.where(\.words == 1).problem.unqueryable?.reason == .notStored)
        #expect(Query<Probe>().where(\.words == 1).problem.unqueryable?.reason == .notStored)
        #expect(FieldUpdate<Probe>.set(\.words, to: 1).problem.unqueryable?.reason == .notStored)
    }

    @Test("an encrypted field is refused with its own reason")
    func encryptedField() throws {
        let value = try JSONDecoder().decode(EncryptedString.self, from: Data("\"v1:AAAA\"".utf8))
        let unqueryable = try #require((\Probe.secret == nil).problem.unqueryable)
        #expect(unqueryable.reason == .encrypted)
        #expect(unqueryable.description.contains(#"\Probe.secret is an EncryptedString"#))
        #expect((\Probe.secret == value).problem.unqueryable?.reason == .encrypted)
        #expect(Probe.sort(\.secret).problem.unqueryable?.reason == .encrypted)
        #expect(FieldUpdate<Probe>.set(\.secret, to: value).problem.unqueryable?.reason == .encrypted)
    }

    @Test("a stored field has no problem, and neither does an optional embedded value as a whole")
    func storedFields() {
        #expect((\Probe.visits == 1).problem == nil)
        #expect(Condition<Probe>.exists(\.preview).problem == nil)
        #expect(Probe.where(\.visits == 1).sort(\.body).problem == nil)
    }

    @Test("the first problem stays, through .or and through later calls")
    func firstProblemStays() {
        let either = Condition<Probe>.or(\.visits == 1, \.words == 2)
        #expect(either.problem.unqueryable?.reason == .notStored)
        // Not `{$or: [{visits: 1}, …]}`: nothing of it may match.
        #expect(either.document == ["$expr": false])
        let query = Probe.where(\.visits == 1, either).where(\.body == "a").sort(\.secret).limit(1)
        #expect(query.problem.unqueryable?.reason == .notStored)
    }

    @Test("the messages name the model, and the descriptions show them")
    func messages() throws {
        let query = Probe.sort(\.words)
        let message = try #require(query.problem.unqueryable).description
        #expect(message.hasPrefix(#"Probe has no stored field for \Probe."#))
        #expect(query.description == "Query<Probe>(<\(message)>)")
        #expect((\Probe.words == 1).description == "<\(message)>")
        #expect(FieldUpdate<Probe>.set(\.words, to: 1).description == "<\(message)>")
    }

    @Test("a change that cannot be sent is never left out of the update")
    func updateDocumentThrows() {
        #expect(throws: UnqueryableField<Probe>.self) {
            try FieldUpdate<Probe>.updateDocument([.set(\.visits, to: 1), .set(\.words, to: 1)])
        }
    }
}

@Suite(
    "Unqueryable fields, against MongoDB", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct UnqueryableFieldIntegrationTests {
    @Test("every terminal throws, blank search or not, and no document changes")
    func everyTerminalThrows() async throws {
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)
            func drop() async { try? await db.mongo[Probe.collection].drop() }
            await drop()
            do {
                try await Probe.insert(
                    [Probe(id: ObjectID(), body: "one two"), Probe(id: ObjectID(), body: "three")], on: db)
                let bad = [
                    Probe.where(\.words == 2), Probe.where(\.preview?.title == "a"),
                    Probe.where(\.secret == nil), Probe.where(.or(\.visits == 0, \.words == 2)),
                    Probe.sort(\.words), Probe.where(\.words == 2).text(" "),
                ]
                for query in bad { await expectEveryTerminalThrows(query, on: db) }
                await expectFieldArgumentsThrow(on: db)

                #expect(try await Probe.count(on: db) == 2)
                #expect(try await Probe.where(\.visits == 0).count(on: db) == 2)
            } catch {
                await drop()
                throw error
            }
            await drop()
        }
    }

    /// A query that is already wrong, through terminals whose own arguments
    /// are fine.
    private func expectEveryTerminalThrows(_ query: Query<Probe>, on db: Database) async {
        _ = await problem { _ = try await query.all(on: db) }
        _ = await problem { _ = try await query.first(on: db) }
        _ = await problem { _ = try await query.find(\.visits, 0, on: db) }
        _ = await problem { _ = try await query.count(on: db) }
        _ = await problem { _ = try await query.exists(on: db) }
        _ = await problem { _ = try await query.pluck(\.id, on: db) }
        _ = await problem { _ = try await query.pluck(\.id, \.visits, on: db) }
        _ = await problem { _ = try await query.count(groupedBy: \.visits, on: db) }
        _ = await problem { _ = try await query.count(groupedByElementOf: \.tags, on: db) }
        _ = await problem { _ = try await query.count(groupedBy: \.seenAt, per: .day, on: db) }
        _ = await problem { _ = try await query.countDistinct(\.visits, on: db) }
        _ = await problem { _ = try await query.countDistinct(\.visits, groupedBy: \.body, on: db) }
        _ = await problem { for try await _ in query.batches(of: 1, on: db) {} }
        _ = await problem { for try await _ in query.each(on: db) {} }
        _ = await problem { try await query.updateAll(.set(\.visits, to: 9), on: db) }
        _ = await problem { try await query.deleteAll(on: db) }
        _ = await problem { try await query.deleteAll(force: true, on: db) }
        _ = await problem {
            _ = try await query.firstOrInsert(on: db) { Probe(id: ObjectID(), body: "new") }
        }
    }

    /// Terminals given a field that cannot be queried, on a query that is
    /// otherwise fine.
    private func expectFieldArgumentsThrow(on db: Database) async {
        let query = Query<Probe>()
        _ = await problem { _ = try await Probe.find(\.words, 2, on: db) }
        _ = await problem { _ = try await query.pluck(\.words, on: db) }
        _ = await problem { _ = try await query.pluck(\.id, \.visits, \.words, on: db) }
        _ = await problem { _ = try await query.count(groupedBy: \.words, on: db) }
        _ = await problem { _ = try await query.count(groupedByElementOf: \.labels, on: db) }
        _ = await problem { _ = try await query.count(groupedBy: \.day, per: .day, on: db) }
        _ = await problem { _ = try await query.count(groupedBy: \.night, per: .day, on: db) }
        _ = await problem { _ = try await query.countDistinct(\.words, on: db) }
        _ = await problem { _ = try await query.countDistinct(\.visits, groupedBy: \.words, on: db) }
        _ = await problem {
            try await query.updateAll(.set(\.visits, to: 9), .increment(\.words, by: 1), on: db)
        }
    }

    @Test("in an app, the request gets a 500 and the next one is answered")
    func requestFailsAndServerLives() async throws {
        try await withApp { app in
            _ = try await app.cumulus.database.connect(to: TestDatabase.url)
            app.get("bad") { req in try await Probe.sort(\.words).all(on: req.db).count.description }
            app.get("good") { _ in "ok" }
            try await app.testing().test(.GET, "bad") { res async in
                #expect(res.status == .internalServerError)
            }
            try await app.testing().test(.GET, "good") { res async in
                #expect(res.status == .ok)
            }
        }
    }
}

import ConsoleKit
import CumulusTesting
import Foundation
import MongoKitten
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `firstOrInsert(on:_:)`, `Seeder` and `App db seed` against a real server
// (#127, ADR 0025). The suite is the only writer of `seed_probe_*` and
// drops them at the start and the end of every case.

@Model("seed_probe_entries")
private struct Entry: Equatable {
    var id: ObjectID
    var slug: String
    var title: String

    static var indexes: [Index<Entry>] { [Index(\.slug, unique: true)] }
}

@Model("seed_probe_labels")
private struct Label: Equatable {
    var id: ObjectID
    var name: String
}

private let probeCollections = [Entry.collection, Label.collection]

private struct SeedFixtureFailed: Error, CustomStringConvertible {
    var description: String { "SeedFixtureFailed: no such fixture" }
}

/// A flag a `@Sendable` seeds function can set.
private final class Calls: Sendable {
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }
    func record() { count.withLock { $0 += 1 } }
}

/// A console that records what a command prints.
private final class CapturingConsole: Console {
    private let recorded = Mutex<[String]>([])
    private let info = Mutex<[AnySendableHashable: any Sendable]>([:])

    var lines: [String] { recorded.withLock { $0 } }

    var userInfo: [AnySendableHashable: any Sendable] {
        get { info.withLock { $0 } }
        set { info.withLock { $0 = newValue } }
    }

    var size: (width: Int, height: Int) { (80, 24) }

    func input(isSecure: Bool) -> String { "" }

    func output(_ output: ConsoleText, newLine: Bool) {
        recorded.withLock { $0.append(output.description) }
    }

    func report(error: String, newLine: Bool) {
        recorded.withLock { $0.append(error) }
    }

    func clear(_ type: ConsoleClear) {}
}

private func dropProbes(_ db: Database) async {
    for collection in probeCollections {
        try? await db.mongo[collection].drop()
    }
}

/// Connects `app`, drops the probe collections around `body`.
private func withProbes(
    in app: Application, _ body: (Database) async throws -> Void
) async throws {
    let db = try await app.cumulus.database.connect(to: TestDatabase.url)
    await dropProbes(db)
    do {
        try await body(db)
    } catch {
        await dropProbes(db)
        throw error
    }
    await dropProbes(db)
}

private func withProbes(_ body: (Application, Database) async throws -> Void) async throws {
    try await withApp { app in
        try await withProbes(in: app) { db in try await body(app, db) }
    }
}

/// A production app (its arguments given explicitly; `.production`'s
/// default arguments are the test runner's), shut down after `body`.
private func withProductionProbes(_ body: (Application, Database) async throws -> Void) async throws {
    let app = try await Application.make(Environment(name: "production", arguments: ["App"]))
    do {
        try await withProbes(in: app) { db in try await body(app, db) }
    } catch {
        try await app.asyncShutdown()
        throw error
    }
    try await app.asyncShutdown()
}

/// The data set the `Seeder` cases register: two entries and a label.
@Sendable private func probeSeeds(_ app: Application, _ db: Database) async throws {
    for slug in ["one", "two"] {
        _ = try await Entry.where(\.slug == slug).firstOrInsert(on: db) {
            Entry(id: ObjectID(), slug: slug, title: slug.capitalized)
        }
    }
    _ = try await Label.where(\.name == "swift").firstOrInsert(on: db) {
        Label(id: ObjectID(), name: "swift")
    }
}

@Suite(
    "Seed integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct SeedIntegrationTests {
    // MARK: firstOrInsert

    @Test("firstOrInsert inserts when nothing matches and returns the inserted document")
    func insertsWhenNothingMatches() async throws {
        try await withProbes { _, db async throws in
            let made = Entry(id: ObjectID(), slug: "hello", title: "Hello")
            let returned = try await Entry.where(\.slug == "hello").firstOrInsert(on: db) { made }
            #expect(returned == made)
            #expect(try await Entry.count(on: db) == 1)
            #expect(try await Entry.find(\.slug, "hello", on: db) == made)
        }
    }

    @Test("firstOrInsert returns the stored document untouched and never calls make")
    func returnsTheStoredDocumentUntouched() async throws {
        try await withProbes { _, db async throws in
            let stored = Entry(id: ObjectID(), slug: "hello", title: "Stored title")
            try await stored.insert(on: db)

            var called = false
            let returned = try await Entry.where(\.slug == "hello").firstOrInsert(on: db) {
                called = true
                return Entry(id: ObjectID(), slug: "hello", title: "Edited seed title")
            }
            #expect(!called)
            #expect(returned == stored)
            #expect(try await Entry.count(on: db) == 1)
            #expect(try await Entry.find(\.slug, "hello", on: db).title == "Stored title")
        }
    }

    @Test("a made document the query does not match throws SeedMismatch, after the insert")
    func mismatchThrowsAfterTheInsert() async throws {
        try await withProbes { _, db async throws in
            let made = Entry(id: ObjectID(), slug: "goodbye", title: "Goodbye")
            let error = await #expect(throws: SeedMismatch<Entry>.self) {
                _ = try await Entry.where(\.slug == "hello").firstOrInsert(on: db) { made }
            }
            #expect(error?.id == made.id)
            #expect(error?.filter == #"["slug": "hello"]"#)
            #expect(error?.description.contains("Entry") == true)
            #expect(error?.description.contains(#"["slug": "hello"]"#) == true)
            // The ADR's stated behaviour: the document is already written.
            #expect(try await Entry.find(\.id, made.id, on: db) == made)
        }
    }

    @Test("the check ignores skip, so a skipping query does not mismatch")
    func checkIgnoresSkip() async throws {
        try await withProbes { _, db async throws in
            let made = Entry(id: ObjectID(), slug: "hello", title: "Hello")
            let returned = try await Entry.where(\.slug == "hello").skip(1).firstOrInsert(on: db) { made }
            #expect(returned == made)
            #expect(try await Entry.count(on: db) == 1)
        }
    }

    @Test("a duplicate on a unique index surfaces as InsertFailed")
    func uniqueIndexIsTheBackstop() async throws {
        try await withProbes { _, db async throws in
            _ = try await IndexPreparer.prepare(models: [Entry.self], on: db, options: IndexPrepareOptions())
            try await Entry(id: ObjectID(), slug: "taken", title: "First").insert(on: db)

            // The guard asks about a title nobody has; the made document
            // reuses a slug the unique index already holds.
            let error = await #expect(throws: InsertFailed<Entry>.self) {
                _ = try await Entry.where(\.title == "Second").firstOrInsert(on: db) {
                    Entry(id: ObjectID(), slug: "taken", title: "Second")
                }
            }
            #expect(error?.failures.map(\.code) == [11000])
            #expect(try await Entry.count(on: db) == 1)
        }
    }

    // MARK: Seeder

    @Test("running the seeds twice changes no count, and both reports read the same")
    func seederIsIdempotent() async throws {
        try await withProbes { app, db async throws in
            app.cumulus.models = [Entry.self, Label.self]
            app.cumulus.seeds = probeSeeds

            let first = try await Seeder.run(application: app, database: db, allowProduction: false)
            let second = try await Seeder.run(application: app, database: db, allowProduction: false)

            #expect(first.lines == ["seeded: seed_probe_entries 2, seed_probe_labels 1"])
            #expect(second.lines == first.lines)
            #expect(try await Entry.count(on: db) == 2)
            #expect(try await Label.count(on: db) == 1)
        }
    }

    @Test("a collection registered twice is reported once, at its first position")
    func sharedCollectionReportedOnce() async throws {
        try await withProbes { app, db async throws in
            app.cumulus.models = [Label.self, Entry.self, Label.self]
            app.cumulus.seeds = probeSeeds
            let report = try await Seeder.run(application: app, database: db, allowProduction: false)
            #expect(report.lines == ["seeded: seed_probe_labels 1, seed_probe_entries 2"])
        }
    }

    @Test("no models registered: the function still runs, and the line says so")
    func noModelsRegistered() async throws {
        try await withProbes { app, db async throws in
            app.cumulus.seeds = probeSeeds
            let report = try await Seeder.run(application: app, database: db, allowProduction: false)
            #expect(report.lines == ["seeded: no models registered in app.cumulus.models"])
            #expect(try await Entry.count(on: db) == 2)
        }
    }

    @Test("production is refused without the flag, having called nothing")
    func productionIsRefused() async throws {
        try await withProductionProbes { app, db async throws in
            let calls = Calls()
            app.cumulus.models = [Entry.self, Label.self]
            app.cumulus.seeds = { app, db in
                calls.record()
                try await probeSeeds(app, db)
            }

            let error = await #expect(throws: SeedRefused.self) {
                _ = try await Seeder.run(application: app, database: db, allowProduction: false)
            }
            guard case .production? = error else {
                Issue.record("expected SeedRefused.production, got \(String(describing: error))")
                return
            }
            #expect(calls.value == 0)
            #expect(try await Entry.count(on: db) == 0)
            #expect(try await Label.count(on: db) == 0)

            let report = try await Seeder.run(application: app, database: db, allowProduction: true)
            #expect(calls.value == 1)
            #expect(report.lines == ["seeded: seed_probe_entries 2, seed_probe_labels 1"])
        }
    }

    @Test("a throwing function is SeedRefused.failed; its earlier writes stay and a re-run completes")
    func throwingFunctionIsFailed() async throws {
        try await withProbes { app, db async throws in
            app.cumulus.models = [Entry.self, Label.self]
            app.cumulus.seeds = { _, db in
                _ = try await Entry.where(\.slug == "one").firstOrInsert(on: db) {
                    Entry(id: ObjectID(), slug: "one", title: "One")
                }
                throw SeedFixtureFailed()
            }

            let error = await #expect(throws: SeedRefused.self) {
                _ = try await Seeder.run(application: app, database: db, allowProduction: false)
            }
            guard case .failed(let underlying)? = error else {
                Issue.record("expected SeedRefused.failed, got \(String(describing: error))")
                return
            }
            #expect(underlying is SeedFixtureFailed)
            #expect(error?.description.contains("SeedFixtureFailed: no such fixture") == true)
            #expect(try await Entry.count(on: db) == 1)

            app.cumulus.seeds = probeSeeds
            let report = try await Seeder.run(application: app, database: db, allowProduction: false)
            #expect(report.lines == ["seeded: seed_probe_entries 2, seed_probe_labels 1"])
        }
    }

    @Test("no function registered is not an error, in development or in production")
    func unregisteredIsNotAnError() async throws {
        try await withProbes { app, db async throws in
            app.cumulus.models = [Entry.self]
            let report = try await Seeder.run(application: app, database: db, allowProduction: false)
            #expect(report == .notRegistered)
            #expect(report.lines == ["no seeds registered in app.cumulus.seeds"])
        }
        try await withProductionProbes { app, db async throws in
            app.cumulus.models = [Entry.self]
            let report = try await Seeder.run(application: app, database: db, allowProduction: false)
            #expect(report == .notRegistered)
        }
    }

    // MARK: App db seed

    @Test("App db seed is registered with the connection and prints the seeded line")
    func commandPrintsTheSeededLine() async throws {
        try await withProbes { app, _ async throws in
            app.cumulus.models = [Entry.self, Label.self]
            app.cumulus.seeds = probeSeeds
            let group = try #require(app.asyncCommands.commands["db"])

            for _ in 0..<2 {
                let console = CapturingConsole()
                var context = CommandContext(
                    console: console, input: CommandInput(arguments: ["App", "seed"]))
                context.application = app
                try await group.run(using: &context)
                #expect(console.lines == ["seeded: seed_probe_entries 2, seed_probe_labels 1"])
            }
        }
    }

    @Test("App db seed with nothing registered prints the not-registered line")
    func commandPrintsNotRegistered() async throws {
        try await withProbes { app, _ async throws in
            let group = try #require(app.asyncCommands.commands["db"])
            let console = CapturingConsole()
            var context = CommandContext(console: console, input: CommandInput(arguments: ["App", "seed"]))
            context.application = app
            try await group.run(using: &context)
            #expect(console.lines == ["no seeds registered in app.cumulus.seeds"])
        }
    }
}

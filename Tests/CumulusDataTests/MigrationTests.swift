import ConsoleKit
import CumulusTesting
import Foundation
import MongoKitten
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// Data migrations (#703, ADR 0119). Each case runs in a database of its
// own, because the names in `cumulus_migrations` are one per database.

/// The app's model after the change: `slug` is required and unique.
@Model("migration_posts")
private struct Post: Equatable {
    var id: ObjectID
    var title: String
    var slug: String
    var body: String

    static var indexes: [Index<Post>] { [Index(\.slug, unique: true)] }
}

// Not private: `@Model` does not compile inside a private type.
struct AddSlugs: Migration {
    /// The posts as stored before it.
    @Model("migration_posts")
    struct Post {
        var id: ObjectID
        var title: String
        var slug: String?
    }

    func run(on db: Database) async throws {
        for try await post in Post.where(\.slug == nil).each(on: db) {
            try await Post.where(\.id == post.id, \.slug == nil)
                .updateAll(.set(\.slug, to: post.title.lowercased()), on: db)
        }
    }
}

/// What the migrations below did, in order. Keyed by database name, since a
/// migration is made by the runner and cannot be handed anything.
private enum Journal {
    private static let entries = Mutex<[String: [String]]>([:])
    static func add(_ entry: String, _ db: Database) {
        entries.withLock { $0[db.name, default: []].append(entry) }
    }
    static func read(_ db: Database) -> [String] { entries.withLock { $0[db.name] ?? [] } }
}

private struct First: Migration {
    func run(on db: Database) async throws { Journal.add("first", db) }
}

private struct Second: Migration {
    func run(on db: Database) async throws { Journal.add("second", db) }
}

/// Throws the first time and not the second.
private struct FailsOnce: Migration {
    struct Broken: Error, CustomStringConvertible { var description: String { "half of it broke" } }

    func run(on db: Database) async throws {
        Journal.add("fails", db)
        if Journal.read(db).count(where: { $0 == "fails" }) == 1 { throw Broken() }
    }
}

private struct Slow: Migration {
    func run(on db: Database) async throws {
        Journal.add("slow starts", db)
        try await Task.sleep(for: .milliseconds(400))
        Journal.add("slow ends", db)
    }
}

/// Runs until it is cancelled.
private struct Endless: Migration {
    func run(on db: Database) async throws {
        Journal.add("endless starts", db)
        do { try await Task.sleep(for: .seconds(60)) } catch {
            Journal.add("endless cancelled", db)
            throw error
        }
    }
}

private struct Saves: Migration {
    func run(on db: Database) async throws {
        guard var post = try await AddSlugs.Post.where(\.title == "Hello").first(on: db) else { return }
        try await post.save(on: db)
    }
}

private struct SameName: Migration {
    static var name: String { "First" }
    func run(on db: Database) async throws {}
}

private struct NoName: Migration {
    static var name: String { "" }
    func run(on db: Database) async throws {}
}

private final class Lines: Sendable {
    private let recorded = Mutex<[String]>([])
    var all: [String] { recorded.withLock { $0 } }
    @Sendable func add(_ line: String) { recorded.withLock { $0.append(line) } }
}

/// A console that records what a command prints.
private final class CapturingConsole: Console {
    let lines = Lines()
    private let info = Mutex<[AnySendableHashable: any Sendable]>([:])
    var userInfo: [AnySendableHashable: any Sendable] {
        get { info.withLock { $0 } }
        set { info.withLock { $0 = newValue } }
    }
    var size: (width: Int, height: Int) { (80, 24) }
    func input(isSecure: Bool) -> String { "" }
    func output(_ output: ConsoleText, newLine: Bool) { lines.add(output.description) }
    func report(error: String, newLine: Bool) { lines.add(error) }
    func clear(_ type: ConsoleClear) {}
}

/// The lines with the time a migration took replaced by `(…)`.
private func untimed(_ lines: [String]) -> [String] {
    lines.map { $0.replacing(#/\(\d+\.\d s\)/#, with: "(…)") }
}

/// An app connected to a new database, which is dropped after `body`.
private func withDatabase(_ body: (Application, Database) async throws -> Void) async throws {
    var url = try #require(URLComponents(string: TestDatabase.url))
    url.path = "/cumulus_migrations_\(ObjectID().hexString.suffix(12))"
    let address = try #require(url.string)
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: address)
        do {
            try await body(app, db)
        } catch {
            try? await db.mongo.drop()
            throw error
        }
        try await db.mongo.drop()
    }
}

@Suite("Migration list")
struct MigrationListTests {
    @Test("a name defaults to the type's, and two equal names or an empty one are a problem")
    func names() {
        #expect(First.name == "First")
        #expect(migrationsProblem([First.self, Second.self]) == nil)
        #expect(
            migrationsProblem([First.self, SameName.self])
                == "app.cumulus.migrations: two migrations are named First (ADR 0119)")
        #expect(migrationsProblem([NoName.self])?.hasSuffix("has an empty name") == true)
    }

    @Test("--check lists what is pending, then counts it")
    func checkLines() {
        #expect(MigrationRunner.checkLines([]) == [])
        #expect(
            MigrationRunner.checkLines([First.self, Second.self]) == [
                "would migrate First", "would migrate Second", "--check: 2 migrations pending",
            ])
    }

    @Test("the development warning names the pending migrations")
    func warning() {
        #expect(MissingIndexesBootHandler.warning(forPending: []) == nil)
        #expect(
            MissingIndexesBootHandler.warning(forPending: [First.self])
                == "1 migration pending (First); run `cumulus db prepare`")
    }
}

@Suite(
    "Migrations against MongoDB",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() },
    .timeLimit(.minutes(2)))
struct MigrationIntegrationTests {
    @Test("each runs once, in the order of the list; one added later runs alone")
    func onceInOrder() async throws {
        try await withDatabase { _, db async throws in
            let runner = MigrationRunner(db: db)
            #expect(try await runner.pending([Second.self]).count == 1)
            #expect(try await runner.run([Second.self]) == 1)
            #expect(try await runner.run([First.self, Second.self]) == 1)
            #expect(try await runner.run([First.self, Second.self]) == 0)
            #expect(Journal.read(db) == ["second", "first"])
            #expect(try await runner.run([]) == 0)

            let record = try #require(
                try await db.mongo[MigrationStore.collection].findOne(["_id": "First"]))
            #expect(Set(record.keys) == ["_id", "startedAt", "finishedAt"])
        }
    }

    @Test("a failure stops the run, later ones wait, and the next run starts it again")
    func failurePartway() async throws {
        try await withDatabase { _, db async throws in
            let runner = MigrationRunner(db: db)
            let list: [any Migration.Type] = [First.self, FailsOnce.self, Second.self]
            let failure = await #expect(throws: MigrationFailed.self) { _ = try await runner.run(list) }
            #expect(
                failure?.lines == [
                    "error      FailsOnce  half of it broke",
                    "stopped at the error; what FailsOnce wrote before it stays, and the next run starts "
                        + "FailsOnce again",
                ])
            #expect(Journal.read(db) == ["first", "fails"])
            #expect(try await runner.pending(list).map { $0.name } == ["FailsOnce", "Second"])

            // At once: the failed run gave its claim back.
            let lines = Lines()
            #expect(try await runner.run(list, print: lines.add) == 2)
            #expect(Journal.read(db) == ["first", "fails", "fails", "second"])
            #expect(!lines.all.contains { $0.hasPrefix("waiting") })
        }
    }

    @Test("of two runners at once one runs it, and the other waits before it goes on")
    func twoRunners() async throws {
        try await withDatabase { _, db async throws in
            var runner = MigrationRunner(db: db)
            runner.pollInterval = .milliseconds(20)
            let runners = runner
            let lines = Lines()
            async let one = runners.run([Slow.self, Second.self], print: lines.add)
            async let two = runners.run([Slow.self, Second.self], print: lines.add)
            let counts = try await [one, two]
            #expect(counts.reduce(0, +) == 2)
            #expect(Journal.read(db) == ["slow starts", "slow ends", "second"])
            #expect(lines.all.contains("waiting    Slow is running in another process"))
        }
    }

    @Test("a claim is renewed while its migration runs longer than the lease")
    func renews() async throws {
        try await withDatabase { _, db async throws in
            var runner = MigrationRunner(db: db)
            runner.lease = 0.2
            runner.renewInterval = .milliseconds(30)
            runner.pollInterval = .milliseconds(10)
            let runners = runner
            async let one = runners.run([Slow.self])
            async let two = runners.run([Slow.self])
            #expect(try await one + two == 1)
            #expect(Journal.read(db) == ["slow starts", "slow ends"])
        }
    }

    @Test("a dead runner's claim is taken over once its lease has run out, and it can record nothing")
    func takesOver() async throws {
        try await withDatabase { _, db async throws in
            let store = MigrationStore(db: db)
            let now = Date()
            let dead = ObjectID()
            #expect(try await store.claim("First", as: dead, at: now, until: now + 60) == .claimed)
            #expect(try await store.claim("First", as: ObjectID(), at: now + 59, until: now + 119) == .held)

            var runner = MigrationRunner(db: db)
            runner.clock = { now + 61 }
            #expect(try await runner.run([First.self]) == 1)
            #expect(Journal.read(db) == ["first"])
            #expect(try await store.renew("First", claim: dead, until: now + 200) == false)
            #expect(try await store.finish("First", claim: dead, at: now + 200) == false)
            #expect(
                try await store.claim("First", as: ObjectID(), at: now + 900, until: now + 960) == .finished)
        }
    }

    @Test("a runner that lost its claim cancels its migration and waits for the other")
    func losesItsClaim() async throws {
        try await withDatabase { _, db async throws in
            var runner = MigrationRunner(db: db)
            runner.renewInterval = .milliseconds(30)
            runner.pollInterval = .milliseconds(20)
            let runners = runner
            let lines = Lines()
            async let count = runners.run([Endless.self], print: lines.add)
            while Journal.read(db).isEmpty { try await Task.sleep(for: .milliseconds(10)) }

            // Another runner takes the claim, and then finishes.
            let records = db.mongo[MigrationStore.collection]
            let other = ObjectID()
            _ = try await records.updateOne(
                where: ["_id": "Endless"], to: ["$set": ["claim": other] as Document])
            while !lines.all.contains(where: { $0.hasPrefix("waiting") }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(try await MigrationStore(db: db).finish("Endless", claim: other, at: Date()))

            #expect(try await count == 0)
            #expect(Journal.read(db) == ["endless starts", "endless cancelled"])
            #expect(
                lines.all == [
                    "migrating  Endless", "lost       Endless was taken over by another process",
                    "waiting    Endless is running in another process",
                ])
        }
    }

    @Test("save throws in a migration, keeps the document whole, and works outside one")
    func saveIsRefused() async throws {
        try await withDatabase { _, db async throws in
            let post = Post(id: ObjectID(), title: "Hello", slug: "hello", body: "Kept")
            try await post.insert(on: db)
            let failure = await #expect(throws: MigrationFailed.self) {
                _ = try await MigrationRunner(db: db).run([Saves.self])
            }
            #expect(
                failure?.underlying as? SaveInMigration == SaveInMigration(model: "Post", migration: "Saves"))
            #expect(try await Post.all(on: db) == [post])

            var changed = post
            changed.title = "Changed"
            try await changed.save(on: db)
            #expect(try await Post.all(on: db) == [changed])
        }
    }

    // MARK: The commands

    private func run(_ command: String..., in app: Application) async throws -> [String] {
        let group = try #require(app.asyncCommands.commands["db"])
        let console = CapturingConsole()
        var context = CommandContext(console: console, input: CommandInput(arguments: ["App"] + command))
        context.application = app
        try await group.run(using: &context)
        return untimed(console.lines.all)
    }

    @Test("db prepare fills the field, then builds the unique index that needs it")
    func prepareMigratesFirst() async throws {
        try await withDatabase { app, db async throws in
            let raw = db.mongo[Post.collection]
            for title in ["One", "Two"] {
                _ = try await raw.insert(["_id": ObjectID(), "title": title, "body": "Text"])
            }
            app.cumulus.models = [Post.self]
            app.cumulus.migrations = [AddSlugs.self]

            #expect(
                try await run("prepare", in: app) == [
                    "migrating  AddSlugs", "migrated   AddSlugs (…)", "ran 1 migration",
                    "create     migration_posts.slug_1  { slug: 1 } unique", "created 1 index",
                ])
            let posts = try await Query<Post>().sort(\.title).all(on: db)
            #expect(posts.map(\.slug) == ["one", "two"])
            #expect(posts.map(\.body) == ["Text", "Text"])
            #expect(try await run("prepare", in: app) == ["nothing to do"])
        }
    }

    @Test("db prepare with only a migration to do does not say there was nothing to do")
    func prepareWithoutIndexes() async throws {
        try await withDatabase { app, db async throws in
            app.cumulus.models = [AddSlugs.Post.self]
            app.cumulus.migrations = [First.self]
            #expect(
                try await run("prepare", in: app) == [
                    "migrating  First", "migrated   First (…)", "ran 1 migration",
                ])
        }
    }

    @Test("db migrate runs what is pending and creates no index")
    func migrateCommand() async throws {
        try await withDatabase { app, db async throws in
            app.cumulus.models = [Post.self]
            #expect(
                try await run("migrate", in: app) == ["no migrations registered in app.cumulus.migrations"])
            app.cumulus.migrations = [First.self, Second.self]
            #expect(
                try await run("migrate", in: app) == [
                    "migrating  First", "migrated   First (…)", "migrating  Second", "migrated   Second (…)",
                    "ran 2 migrations",
                ])
            #expect(try await run("migrate", in: app) == ["nothing to do"])
            #expect(try await run("migrate", "--check", in: app) == ["nothing to do"])
            #expect(try await IndexPreparer.liveIndexes(of: Post.collection, on: db) == nil)
        }
    }
}

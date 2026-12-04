import CumulusCore
import CumulusTesting
import Foundation
import MongoKitten
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// The write hooks — `beforeValidation`, `beforeSave`, `beforeCreate` — in
// `create(on:)` and `save(on:)` against a real server (#205, ADR 0026
// decisions 1, 2 and 5). The suite is the only writer of the `hook_*`
// collections and drops them at the start and the end of every case; it is
// also the only user of `journal`, which `withHooks` clears.
//
// `Probe` ports Prose's `Sluggable`, `Post`'s two `before_save`s and
// `Session`'s `before_create`. `Slug` is app code (ADR 0026's example marks
// it so, ADR 0030 declares it in the app): it lives here, not in `Sources/`.

/// Prose's slug rule, as an app would write it (`concerns/sluggable.rb`).
private enum Slug {
    static var format: Regex<Substring> { /[a-z0-9]+(?:-[a-z0-9]+)*/ }

    /// The `attempt`th candidate for `base`: `base`, `base-1`, `base-2`, …
    static func candidate(_ base: String, attempt: Int) -> String {
        attempt == 0 ? base : "\(base)-\(attempt)"
    }

    /// The first candidate from `title` that no probe other than `id` holds;
    /// `""` when `title` parameterizes to nothing.
    static func unique(from title: String, excluding id: ObjectID, on db: Database) async throws -> String {
        let base = title.parameterized
        guard !base.isEmpty else { return base }
        var attempt = 0
        while try await Probe.where(\.slug == candidate(base, attempt: attempt), \.id != id).exists(on: db) {
            attempt += 1
        }
        return candidate(base, attempt: attempt)
    }
}

/// Prose's `reading_time_minutes`: words over 238, rounded up, at least 1.
private func readingTime(words: Int) -> Int {
    max(Int((Double(words) / 238.0).rounded(.up)), 1)
}

/// What every hook and the probe's `.custom` rule append to, as
/// `"<phase> <operation>"`.
private let journal = Mutex<[String]>([])

private func record(_ phase: String, _ write: WriteContext) {
    journal.withLock { $0.append("\(phase) \(write.operation)") }
}

private var recorded: [String] { journal.withLock { $0 } }

/// What `beforeCreate` saw: the collection's size and its own `updatedAt`.
private struct Observation: Sendable, Equatable {
    var count: Int
    var updatedAt: Date
}

private let observation = Mutex<Observation?>(nil)

private struct Boom: Error, Equatable {
    var phase: String
}

@Model("hook_probe")
private struct Probe: Equatable {
    var id: ObjectID
    var title: String
    var slug: String = ""
    var bodyPlain: String = ""
    var readingTimeMinutes: Int = 0
    var expiresAt: Date?
    var createdAt: Date
    var updatedAt: Date

    static let boomInBeforeValidation = "Boom in beforeValidation"
    static let boomInBeforeSave = "Boom in beforeSave"
    static let boomInBeforeCreate = "Boom in beforeCreate"

    static var indexes: [Index<Probe>] { [Index(\.slug, unique: true)] }

    static var validations: [ValidationRule<Probe>] {
        [
            .presence(\.title),
            .length(\.title, max: 40),
            .presence(\.slug),
            .format(\.slug, Slug.format, message: "must be URL-safe"),
            .unique(\.slug),
            .custom { _, _, write in record("validate", write) },
        ]
    }

    mutating func beforeValidation(_ write: WriteContext) async throws {
        record("beforeValidation", write)
        if title == Self.boomInBeforeValidation { throw Boom(phase: "beforeValidation") }
        let blank = slug.allSatisfy(\.isWhitespace)
        let titled = !title.allSatisfy(\.isWhitespace)
        if blank && titled {
            slug = try await Slug.unique(from: title, excluding: id, on: write.db)
        }
    }

    mutating func beforeSave(_ write: WriteContext) async throws {
        record("beforeSave", write)
        if title == Self.boomInBeforeSave { throw Boom(phase: "beforeSave") }
        readingTimeMinutes = readingTime(words: bodyPlain.split(whereSeparator: \.isWhitespace).count)
    }

    mutating func beforeCreate(_ write: WriteContext) async throws {
        record("beforeCreate", write)
        let count = try await Probe.count(on: write.db)
        observation.withLock { $0 = Observation(count: count, updatedAt: updatedAt) }
        if title == Self.boomInBeforeCreate { throw Boom(phase: "beforeCreate") }
        if expiresAt == nil { expiresAt = write.now.addingTimeInterval(14 * 24 * 60 * 60) }
    }
}

/// No hooks: the defaults run.
@Model("hook_bare_probe")
private struct Bare: Equatable {
    var id: ObjectID
    var title: String
}

/// A hook spelt without `async` or `throws`.
@Model("hook_plain_probe")
private struct Plain: Equatable {
    var id: ObjectID
    var title: String
    var saves: Int = 0

    mutating func beforeSave(_ write: WriteContext) {
        record("plain beforeSave", write)
        saves += 1
    }
}

/// The User/Identity shape: `beforeValidation` writes another collection on
/// create (Prose's `IdentityBacked`, `before_validation … on: :create`).
@Model("hook_owner_probe")
private struct Owner: Equatable {
    var id: ObjectID
    var name: String

    static var validations: [ValidationRule<Owner>] { [.presence(\.name)] }

    mutating func beforeValidation(_ write: WriteContext) async throws {
        guard write.operation == .create else { return }
        try await Companion(id: ObjectID(), ownerID: id).insert(on: write.db)
    }
}

@Model("hook_companion_probe")
private struct Companion: Equatable {
    var id: ObjectID
    var ownerID: ObjectID
}

private let given = Date(timeIntervalSince1970: 1_500_000_000)
private let t1 = Date(timeIntervalSince1970: 1_700_000_000)
private let t2 = Date(timeIntervalSince1970: 1_700_000_100)
private let fourteenDays: TimeInterval = 14 * 24 * 60 * 60

private func withHooks(_ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async {
            try? await db.mongo[Probe.collection].drop()
            try? await db.mongo[Bare.collection].drop()
            try? await db.mongo[Plain.collection].drop()
            try? await db.mongo[Owner.collection].drop()
            try? await db.mongo[Companion.collection].drop()
        }
        await drop()
        journal.withLock { $0 = [] }
        observation.withLock { $0 = nil }
        do {
            _ = try await IndexPreparer.prepare(models: [Probe.self], on: db, options: .init())
            try await body(db)
        } catch {
            await drop()
            throw error
        }
        await drop()
    }
}

private func probe(_ title: String, slug: String = "", body: String = "") -> Probe {
    Probe(id: ObjectID(), title: title, slug: slug, bodyPlain: body, createdAt: given, updatedAt: given)
}

private func words(_ count: Int) -> String {
    Array(repeating: "word", count: count).joined(separator: " ")
}

@Suite(
    "Hook integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct HookIntegrationTests {
    // MARK: Order

    @Test("create runs beforeValidation, validate, beforeSave, beforeCreate, in that order")
    func createRunsTheHooksInOrder() async throws {
        try await withHooks { db async throws in
            var post = probe("Hello World")
            try await post.create(on: db.withClock { t1 })
            #expect(
                recorded == [
                    "beforeValidation create", "validate create", "beforeSave create", "beforeCreate create",
                ])
        }
    }

    @Test("the write comes after every hook: beforeCreate sees no document and an unstamped value")
    func theWriteComesLast() async throws {
        try await withHooks { db async throws in
            var post = probe("Hello World")
            try await post.create(on: db.withClock { t1 })
            #expect(observation.withLock { $0 } == Observation(count: 0, updatedAt: given))
            let stored = try await Probe.find(\.id, post.id, on: db)
            #expect(stored.updatedAt == t1)
            #expect(stored == post)
        }
    }

    @Test("a validation failure stops before beforeSave and beforeCreate")
    func validationFailureStopsTheHooks() async throws {
        try await withHooks { db async throws in
            var post = probe(" ")
            await #expect(throws: ValidationFailed<Probe>.self) {
                try await post.create(on: db.withClock { t1 })
            }
            #expect(recorded == ["beforeValidation create", "validate create"])
            #expect(try await Probe.count(on: db) == 0)
        }
    }

    // MARK: Mutation persisted

    @Test("the slug beforeValidation sets is validated, written and returned")
    func generatedSlugIsValidatedAndWritten() async throws {
        try await withHooks { db async throws in
            var post = probe("Hello World")
            try await post.create(on: db.withClock { t1 })
            #expect(post.slug == "hello-world")
            let stored = try await Probe.find(\.id, post.id, on: db)
            #expect(stored.slug == "hello-world")
            #expect(stored == post)
        }
    }

    @Test("the rules read the hook's output: a title that parameterizes to nothing fails presence")
    func rulesReadTheHooksOutput() async throws {
        try await withHooks { db async throws in
            var post = probe("!!!")
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await post.create(on: db.withClock { t1 })
            }
            #expect(error?.errors.fullMessages == ["Slug can't be blank"])
            #expect(try await Probe.count(on: db) == 0)
        }
    }

    @Test("what beforeSave and beforeCreate set is stored; write.now is the stamped instant")
    func beforeSaveAndBeforeCreateChangesAreStored() async throws {
        try await withHooks { db async throws in
            var post = probe("Hello", body: words(239))
            try await post.create(on: db.withClock { t1 })
            #expect(post.readingTimeMinutes == 2)
            #expect(post.expiresAt == t1.addingTimeInterval(fourteenDays))
            #expect(post.createdAt == t1)
            let stored = try await Probe.find(\.id, post.id, on: db)
            #expect(stored.readingTimeMinutes == 2)
            #expect(stored.expiresAt == t1.addingTimeInterval(fourteenDays))
        }
    }

    @Test("after a validation failure the value keeps what its hooks set and is unstamped")
    func failedValueKeepsHookChanges() async throws {
        try await withHooks { db async throws in
            var post = probe(String(repeating: "Long ", count: 10))
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await post.create(on: db.withClock { t1 })
            }
            #expect(error?.errors.fullMessages == ["Title is too long (maximum is 40 characters)"])
            #expect(post.slug == Array(repeating: "long", count: 10).joined(separator: "-"))
            #expect(post.createdAt == given)
            #expect(post.updatedAt == given)
            #expect(try await Probe.count(on: db) == 0)
        }
    }

    // MARK: Abort

    @Test(
        "a throwing hook on create aborts: the same error, nothing written, no later phase",
        arguments: [
            (Probe.boomInBeforeValidation, "beforeValidation", ["beforeValidation create"]),
            (
                Probe.boomInBeforeSave, "beforeSave",
                ["beforeValidation create", "validate create", "beforeSave create"]
            ),
            (
                Probe.boomInBeforeCreate, "beforeCreate",
                ["beforeValidation create", "validate create", "beforeSave create", "beforeCreate create"]
            ),
        ])
    func throwingHookAbortsCreate(title: String, phase: String, phases: [String]) async throws {
        try await withHooks { db async throws in
            var post = probe(title)
            let error = await #expect(throws: Boom.self) {
                try await post.create(on: db.withClock { t1 })
            }
            #expect(error == Boom(phase: phase))
            #expect(recorded == phases)
            #expect(try await Probe.count(on: db) == 0)
            #expect(post.updatedAt == given)
        }
    }

    @Test("a throwing beforeSave on save aborts and leaves the stored document as it was")
    func throwingHookAbortsSave() async throws {
        try await withHooks { db async throws in
            var post = probe("Hello", body: words(10))
            try await post.create(on: db.withClock { t1 })
            let before = try #require(try await db.mongo[Probe.collection].findOne(["_id": post.id]))

            post.title = Probe.boomInBeforeSave
            post.bodyPlain = words(1000)
            let error = await #expect(throws: Boom.self) {
                try await post.save(on: db.withClock { t2 })
            }
            #expect(error == Boom(phase: "beforeSave"))
            let after = try #require(try await db.mongo[Probe.collection].findOne(["_id": post.id]))
            #expect(after == before)
        }
    }

    // MARK: Update

    @Test("save runs beforeValidation, validate and beforeSave, never beforeCreate")
    func saveSkipsBeforeCreate() async throws {
        try await withHooks { db async throws in
            var post = probe("Hello", body: words(10))
            try await post.create(on: db.withClock { t1 })
            journal.withLock { $0 = [] }

            post.title = "Hello, edited"
            post.bodyPlain = words(500)
            try await post.save(on: db.withClock { t2 })
            #expect(recorded == ["beforeValidation update", "validate update", "beforeSave update"])
            #expect(post.expiresAt == t1.addingTimeInterval(fourteenDays))
            #expect(post.readingTimeMinutes == 3)
            let stored = try await Probe.find(\.id, post.id, on: db)
            #expect(stored == post)
            #expect(stored.title == "Hello, edited")
            #expect(stored.readingTimeMinutes == 3)
            #expect(stored.updatedAt == t2)
        }
    }

    // MARK: Slug rule end to end

    @Test("three posts titled Hello get hello, hello-1, hello-2")
    func collisionsAreNumbered() async throws {
        try await withHooks { db async throws in
            var slugs: [String] = []
            for _ in 0..<3 {
                var post = probe("Hello")
                try await post.create(on: db.withClock { t1 })
                slugs.append(post.slug)
            }
            #expect(slugs == ["hello", "hello-1", "hello-2"])
            #expect(try await Probe.where(\.slug == "hello-2").exists(on: db))
        }
    }

    @Test("a user-supplied colliding slug is not changed and fails uniqueness")
    func userSuppliedSlugIsKept() async throws {
        try await withHooks { db async throws in
            var first = probe("Hello")
            try await first.create(on: db.withClock { t1 })

            var second = probe("Another title", slug: "hello")
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await second.create(on: db.withClock { t1 })
            }
            #expect(error?.errors.fullMessages == ["Slug has already been taken"])
            #expect(second.slug == "hello")
            #expect(try await Probe.count(on: db) == 1)
        }
    }

    @Test("changing the title of a stored post keeps its slug")
    func titleChangeKeepsSlug() async throws {
        try await withHooks { db async throws in
            var post = probe("Hello")
            try await post.create(on: db.withClock { t1 })
            post.title = "A different title"
            try await post.save(on: db.withClock { t2 })
            #expect(post.slug == "hello")
            #expect(try await Probe.find(\.id, post.id, on: db).slug == "hello")
        }
    }

    @Test("blanking the slug of a stored post regenerates its own base, not base-1")
    func blankedSlugRegeneratesItsOwnBase() async throws {
        try await withHooks { db async throws in
            var post = probe("Hello")
            try await post.create(on: db.withClock { t1 })
            post.slug = ""
            try await post.save(on: db.withClock { t2 })
            #expect(post.slug == "hello")
            #expect(try await Probe.find(\.id, post.id, on: db).slug == "hello")
        }
    }

    @Test("a whitespace-only slug is blank and is generated")
    func whitespaceSlugIsBlank() async throws {
        try await withHooks { db async throws in
            var post = probe("Hello World", slug: "   ")
            try await post.create(on: db.withClock { t1 })
            #expect(post.slug == "hello-world")
        }
    }

    @Test("a blank slug with a blank title generates nothing and fails presence on both")
    func blankTitleGeneratesNothing() async throws {
        try await withHooks { db async throws in
            var post = probe("")
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await post.create(on: db.withClock { t1 })
            }
            #expect(error?.errors.fullMessages == ["Title can't be blank", "Slug can't be blank"])
            #expect(post.slug == "")
            #expect(try await Probe.count(on: db) == 0)
        }
    }

    // MARK: Paths that run no hooks

    @Test("insert and delete run no hooks")
    func insertAndDeleteRunNoHooks() async throws {
        try await withHooks { db async throws in
            let post = probe("Hello")
            try await post.insert(on: db)
            #expect(try await Probe.find(\.id, post.id, on: db).slug == "")
            try await post.delete(on: db)
            #expect(recorded == [])
            #expect(try await Probe.count(on: db) == 0)
        }
    }

    // MARK: Defaults and signature leniency

    @Test("a model without hooks creates and saves")
    func defaultsDoNothing() async throws {
        try await withHooks { db async throws in
            let original = Bare(id: ObjectID(), title: "Plain")
            var bare = original
            try await bare.create(on: db.withClock { t1 })
            #expect(bare == original)
            bare.title = "Edited"
            try await bare.save(on: db.withClock { t2 })
            #expect(try await Bare.find(\.id, bare.id, on: db) == bare)
        }
    }

    @Test("a hook spelt without async or throws still runs")
    func plainHookRuns() async throws {
        try await withHooks { db async throws in
            var plain = Plain(id: ObjectID(), title: "Plain")
            try await plain.create(on: db.withClock { t1 })
            try await plain.save(on: db.withClock { t2 })
            #expect(plain.saves == 2)
            #expect(recorded == ["plain beforeSave create", "plain beforeSave update"])
            #expect(try await Plain.find(\.id, plain.id, on: db).saves == 2)
        }
    }

    // MARK: A hook that writes another collection

    @Test(
        "a beforeValidation that writes another collection: once on create, never on save, orphaned on failure"
    )
    func hookWritesAnotherCollection() async throws {
        try await withHooks { db async throws in
            var owner = Owner(id: ObjectID(), name: "Nick")
            try await owner.create(on: db.withClock { t1 })
            #expect(try await Companion.where(\.ownerID == owner.id).count(on: db) == 1)

            owner.name = "Nicholas"
            try await owner.save(on: db.withClock { t2 })
            #expect(try await Companion.count(on: db) == 1)

            var nameless = Owner(id: ObjectID(), name: "")
            await #expect(throws: ValidationFailed<Owner>.self) {
                try await nameless.create(on: db.withClock { t1 })
            }
            #expect(try await Owner.count(on: db) == 1)
            #expect(try await Companion.where(\.ownerID == nameless.id).count(on: db) == 1)
        }
    }
}

@Suite("Hook examples")
struct HookExampleTests {
    @Test("slug candidates are base, base-1, base-2")
    func slugCandidates() {
        #expect((0..<3).map { Slug.candidate("hello", attempt: $0) } == ["hello", "hello-1", "hello-2"])
    }

    @Test("reading time is words over 238, rounded up, at least one minute")
    func readingTimeFormula() {
        #expect([0, 1, 238, 239].map { readingTime(words: $0) } == [1, 1, 1, 2])
    }
}

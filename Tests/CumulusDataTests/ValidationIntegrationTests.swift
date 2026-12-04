import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// Validations in `create(on:)` and `save(on:)` against a real server (#204,
// ADR 0026 decisions 1, 4 and 6, ADR 0030). The suite is the only writer of
// `validation_probe` and `validation_bare_probe` and drops both at the start
// and the end of every case.
//
// The uniqueness race needs no test seam: `Probe`'s `.custom` rule comes after
// its `.unique` rules, so it runs between the pre-check and the write, and it
// inserts the colliding document itself. Sentinel titles switch it on.

@Model("validation_probe")
private struct Probe: Equatable {
    var id: ObjectID
    var title: String
    var slug: String
    var note: String?
    var handle: String?
    var publishedAt: Date?
    var createdAt: Date
    var updatedAt: Date

    static let raceSlug = "Race the slug"
    static let raceHandle = "Race the handle"
    static let explode = "Explode"
    static let reportOperation = "Report the operation"

    static var slugFormat: Regex<Substring> { /[a-z0-9]+(?:-[a-z0-9]+)*/ }

    static var indexes: [Index<Probe>] {
        [
            Index(\.slug, unique: true), Index(\.handle, unique: true, sparse: true),
            Index(\.title, \.note, unique: true),
        ]
    }

    static var validations: [ValidationRule<Probe>] {
        [
            .presence(\.title),
            .length(\.note, max: 160),
            .presence(\.slug),
            .format(\.slug, slugFormat, message: "must be URL-safe"),
            .unique(\.slug),
            .unique(\.handle, message: "belongs to someone else"),
            .custom { probe, errors, write in
                switch probe.title {
                case raceSlug: try await racer(slug: probe.slug).insert(on: write.db)
                case raceHandle: try await racer(slug: "racer", handle: probe.handle).insert(on: write.db)
                case explode: throw Boom()
                case reportOperation: errors.add(base: "operation is \(write.operation)")
                default: break
                }
                if let publishedAt = probe.publishedAt, publishedAt > write.now {
                    errors.add(base: "Publishing is closed")
                    errors.add(\.publishedAt, "can't be in the future")
                }
            },
        ]
    }

    static func racer(slug: String, handle: String? = nil) -> Probe {
        Probe(
            id: ObjectID(), title: "Racer", slug: slug, handle: handle, createdAt: given, updatedAt: given)
    }
}

/// A unique index and no `.unique` rule.
@Model("validation_bare_probe")
private struct Bare: Equatable {
    var id: ObjectID
    var slug: String

    static var indexes: [Index<Bare>] { [Index(\.slug, unique: true)] }
}

/// A non-sparse unique index on an optional field (ADR 0030 decision 4): the
/// pre-check skips nil, so the index refuses the second nil.
@Model("validation_dense_probe")
private struct Dense: Equatable {
    var id: ObjectID
    var handle: String?

    static var indexes: [Index<Dense>] { [Index(\.handle, unique: true)] }
    static var validations: [ValidationRule<Dense>] { [.unique(\.handle)] }
}

/// Every pure rule with its own `message:`. Nothing of it is ever written.
@Model("validation_message_probe")
private struct Messages {
    var id: ObjectID
    var title: String = ""
    var subtitle: String?
    var publishedAt: Date?
    var tags: [String] = []
    var longTitle: String = "abcd"
    var longSubtitle: String? = "abcd"
    var shortTitle: String = "ab"
    var shortSubtitle: String? = "ab"
    var slug: String = "Not a slug"
    var otherSlug: String? = "Not a slug"

    static var validations: [ValidationRule<Messages>] {
        [
            .presence(\.title, message: "mine"),
            .presence(\.subtitle, message: "mine"),
            .presence(\.publishedAt, message: "mine"),
            .presence(\.tags, message: "mine"),
            .length(\.longTitle, max: 3, message: "mine"),
            .length(\.longSubtitle, max: 3, message: "mine"),
            .length(\.shortTitle, min: 3, message: "mine"),
            .length(\.shortSubtitle, min: 3, message: "mine"),
            .format(\.slug, Probe.slugFormat, message: "mine"),
            .format(\.otherSlug, Probe.slugFormat, message: "mine"),
        ]
    }
}

private struct Boom: Error {}

private let given = Date(timeIntervalSince1970: 1_500_000_000)
private let t1 = Date(timeIntervalSince1970: 1_700_000_000)
private let t2 = Date(timeIntervalSince1970: 1_700_000_100)

private func withProbes(_ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async {
            try? await db.mongo[Probe.collection].drop()
            try? await db.mongo[Bare.collection].drop()
            try? await db.mongo[Dense.collection].drop()
            try? await db.mongo[Messages.collection].drop()
        }
        await drop()
        do {
            _ = try await IndexPreparer.prepare(
                models: [Probe.self, Bare.self, Dense.self], on: db, options: .init())
            try await body(db)
        } catch {
            await drop()
            throw error
        }
        await drop()
    }
}

private func probe(_ slug: String, title: String? = nil, note: String? = nil, handle: String? = nil) -> Probe
{
    Probe(
        id: ObjectID(), title: title ?? "Title \(slug)", slug: slug, note: note, handle: handle,
        createdAt: given, updatedAt: given)
}

@Suite(
    "Validation integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct ValidationIntegrationTests {
    @Test("an invalid create throws, writes nothing and leaves the value alone")
    func invalidCreateWritesNothing() async throws {
        try await withProbes { db async throws in
            let original = probe("a", title: "")
            var post = original
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await post.create(on: db.withClock { t1 })
            }
            #expect(error?.errors.fullMessages == ["Title can't be blank"])
            #expect(try await Probe.count(on: db) == 0)
            #expect(post == original)
        }
    }

    @Test("an invalid save throws and leaves the stored document alone")
    func invalidSaveWritesNothing() async throws {
        try await withProbes { db async throws in
            var post = probe("a")
            try await post.create(on: db.withClock { t1 })
            let stored = post

            post.title = " "
            let edited = post
            await #expect(throws: ValidationFailed<Probe>.self) {
                try await post.save(on: db.withClock { t2 })
            }
            #expect(post == edited)
            #expect(try await Probe.find(\.id, post.id, on: db) == stored)
        }
    }

    @Test("every failure is collected, keyed by field, in declaration order")
    func everyFailureIsCollected() async throws {
        try await withProbes { db async throws in
            var first = probe("first", handle: "nick")
            try await first.create(on: db.withClock { t1 })

            var post = probe(
                "Bad Slug", title: "", note: String(repeating: "x", count: 161), handle: "nick")
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await post.create(on: db.withClock { t1 })
            }
            let errors = try #require(error?.errors)
            #expect(errors[\.title] == ["can't be blank"])
            #expect(errors[\.note] == ["is too long (maximum is 160 characters)"])
            #expect(errors[\.slug] == ["must be URL-safe"])
            #expect(errors[\.handle] == ["belongs to someone else"])
            #expect(errors[\.publishedAt] == [])
            #expect(
                errors.fullMessages == [
                    "Title can't be blank",
                    "Note is too long (maximum is 160 characters)",
                    "Slug must be URL-safe",
                    "Handle belongs to someone else",
                ])
        }
    }

    @Test("a taken slug fails create")
    func takenSlugFailsCreate() async throws {
        try await withProbes { db async throws in
            var first = probe("taken")
            try await first.create(on: db.withClock { t1 })

            var second = probe("taken", title: "Second")
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await second.create(on: db.withClock { t2 })
            }
            #expect(error?.errors[\.slug] == ["has already been taken"])
            #expect(error?.errors.fullMessages == ["Slug has already been taken"])
            #expect(try await Probe.count(on: db) == 1)
        }
    }

    @Test("an unchanged document saves; taking another's slug fails")
    func uniqueExcludesTheDocumentItself() async throws {
        try await withProbes { db async throws in
            var first = probe("first", handle: "one")
            try await first.create(on: db.withClock { t1 })
            var second = probe("second", handle: "two")
            try await second.create(on: db.withClock { t1 })

            try await second.save(on: db.withClock { t2 })
            #expect(second.updatedAt == t2)
            #expect(try await Probe.find(\.id, second.id, on: db) == second)

            second.slug = "first"
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await second.save(on: db.withClock { t2 })
            }
            #expect(error?.errors.fullMessages == ["Slug has already been taken"])
            #expect(try await Probe.find(\.id, second.id, on: db).slug == "second")
        }
    }

    @Test("race on create: the index's refusal is the same field error")
    func raceOnCreate() async throws {
        try await withProbes { db async throws in
            let original = probe("raced", title: Probe.raceSlug)
            var post = original
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await post.create(on: db.withClock { t1 })
            }
            #expect(error?.errors[\.slug] == ["has already been taken"])
            #expect(error?.errors.fullMessages == ["Slug has already been taken"])
            #expect(try await Probe.all(on: db).map(\.title) == ["Racer"])
            #expect(post == original)
        }
    }

    @Test("race on save: the index's refusal is the same field error")
    func raceOnSave() async throws {
        try await withProbes { db async throws in
            var post = probe("before")
            try await post.create(on: db.withClock { t1 })
            let stored = post

            post.slug = "raced"
            post.title = Probe.raceSlug
            let edited = post
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await post.save(on: db.withClock { t2 })
            }
            #expect(error?.errors.fullMessages == ["Slug has already been taken"])
            #expect(try await Probe.find(\.id, post.id, on: db) == stored)
            #expect(try await Probe.find(\.slug, "raced", on: db).title == "Racer")
            #expect(post == edited)
        }
    }

    @Test("the pre-check and the index report the rule's own message")
    func customUniqueMessageFromBoth() async throws {
        try await withProbes { db async throws in
            var first = probe("first", handle: "nick")
            try await first.create(on: db.withClock { t1 })
            var second = probe("second", handle: "nick")
            let preCheck = await #expect(throws: ValidationFailed<Probe>.self) {
                try await second.create(on: db.withClock { t1 })
            }
            #expect(preCheck?.errors.fullMessages == ["Handle belongs to someone else"])
            #expect(try await Probe.count(on: db) == 1)

            var raced = probe("third", title: Probe.raceHandle, handle: "free")
            let backstop = await #expect(throws: ValidationFailed<Probe>.self) {
                try await raced.create(on: db.withClock { t1 })
            }
            #expect(backstop?.errors.fullMessages == ["Handle belongs to someone else"])
            #expect(try await Probe.find(\.handle, "free", on: db).title == "Racer")
            #expect(try await Probe.count(on: db) == 2)
        }
    }

    @Test("a unique index without a .unique rule maps with the default message")
    func indexWithoutARuleMaps() async throws {
        try await withProbes { db async throws in
            var first = Bare(id: ObjectID(), slug: "taken")
            try await first.create(on: db)
            var second = Bare(id: ObjectID(), slug: "taken")
            let onCreate = await #expect(throws: ValidationFailed<Bare>.self) {
                try await second.create(on: db)
            }
            #expect(onCreate?.errors[\.slug] == ["has already been taken"])

            second.slug = "free"
            try await second.create(on: db)
            second.slug = "taken"
            let onSave = await #expect(throws: ValidationFailed<Bare>.self) {
                try await second.save(on: db)
            }
            #expect(onSave?.errors[\.slug] == ["has already been taken"])
            #expect(try await Bare.find(\.id, second.id, on: db).slug == "free")
        }
    }

    @Test("a compound-index duplicate and a duplicate _id stay raw errors")
    func otherDuplicatesAreNotMapped() async throws {
        try await withProbes { db async throws in
            var first = probe("first", title: "Same", note: "same")
            try await first.create(on: db.withClock { t1 })

            let original = probe("second", title: "Same", note: "same")
            var second = original
            let onCreate = await #expect(throws: InsertFailed<Probe>.self) {
                try await second.create(on: db.withClock { t2 })
            }
            #expect(onCreate?.failures.map(\.code) == [11000])
            #expect(onCreate?.failures.first?.message.contains("E11000") == true)
            #expect(onCreate?.failures.first?.message.contains("title_1_note_1") == true)
            #expect(onCreate?.description.contains("Probe") == true)
            #expect(second == original)
            #expect(try await Probe.count(on: db) == 1)

            second.note = "other"
            try await second.create(on: db.withClock { t1 })
            second.note = "same"
            let edited = second
            let onSave = await #expect(throws: UpdateFailed<Probe>.self) {
                try await second.save(on: db.withClock { t2 })
            }
            #expect(onSave?.code == 11000)
            #expect(onSave?.id == second.id)
            #expect(onSave?.message.contains("E11000") == true)
            #expect(onSave?.message.contains("title_1_note_1") == true)
            #expect(onSave?.description.contains("Probe") == true)
            #expect(second == edited)
            #expect(second.updatedAt == t1)
            #expect(try await Probe.find(\.id, second.id, on: db).note == "other")

            var sameID = probe("third")
            sameID.id = first.id
            let onID = await #expect(throws: InsertFailed<Probe>.self) {
                try await sameID.create(on: db.withClock { t2 })
            }
            #expect(onID?.failures.map(\.code) == [11000])
            #expect(try await Probe.count(on: db) == 2)
        }
    }

    @Test("two nil handles both create; an equal handle fails")
    func nilSkipsTheUniquePreCheck() async throws {
        try await withProbes { db async throws in
            var first = probe("first")
            try await first.create(on: db.withClock { t1 })
            var second = probe("second")
            try await second.create(on: db.withClock { t1 })
            #expect(try await Probe.count(on: db) == 2)

            var third = probe("third", handle: "nick")
            try await third.create(on: db.withClock { t1 })
            var fourth = probe("fourth", handle: "nick")
            let error = await #expect(throws: ValidationFailed<Probe>.self) {
                try await fourth.create(on: db.withClock { t1 })
            }
            #expect(error?.errors[\.handle] == ["belongs to someone else"])
        }
    }

    @Test("a non-sparse unique index refuses a second nil as the same field error")
    func nonSparseIndexRefusesTheSecondNil() async throws {
        try await withProbes { db async throws in
            var first = Dense(id: ObjectID(), handle: nil)
            try await first.create(on: db.withClock { t1 })
            var second = Dense(id: ObjectID(), handle: nil)
            let original = second
            let error = await #expect(throws: ValidationFailed<Dense>.self) {
                try await second.create(on: db.withClock { t1 })
            }
            #expect(error?.errors[\.handle] == ["has already been taken"])
            #expect(second == original)
            #expect(try await Dense.count(on: db) == 1)
            try await first.save(on: db.withClock { t2 })
        }
    }

    @Test("every pure rule's message: reaches the thrown errors")
    func messageReachesTheThrownErrors() async throws {
        try await withProbes { db async throws in
            var post = Messages(id: ObjectID())
            let error = await #expect(throws: ValidationFailed<Messages>.self) {
                try await post.create(on: db.withClock { t1 })
            }
            let errors = try #require(error?.errors)
            let fields: [PartialKeyPath<Messages>] = [
                \.title, \.subtitle, \.publishedAt, \.tags, \.longTitle, \.longSubtitle,
                \.shortTitle, \.shortSubtitle, \.slug, \.otherSlug,
            ]
            for field in fields {
                #expect(errors[field] == ["mine"], "\(field)")
            }
            #expect(errors.fullMessages.count == fields.count)
            #expect(try await Messages.count(on: db) == 0)
        }
    }

    @Test("insert never validates")
    func insertNeverValidates() async throws {
        try await withProbes { db async throws in
            let pinned = db.withClock { t1 }
            func broken(_ slug: String) -> Probe {
                var post = probe(
                    slug, title: "", note: "\(slug)-" + String(repeating: "x", count: 161))
                post.publishedAt = t2  // in the future of `t1`
                return post
            }
            // A blank slug breaks presence, the others break format; `title`,
            // `note` and `publishedAt` break the remaining rules in each.
            let one = broken("")
            try await one.insert(on: pinned)
            #expect(try await Probe.find(\.id, one.id, on: db) == one)

            let many = [broken("Bad One"), broken("Bad Two")]
            try await Probe.insert(many, on: pinned)
            #expect(try await Probe.all(on: db) == [one] + many)

            // The same value is refused by `create`.
            var created = broken("Bad Three")
            await #expect(throws: ValidationFailed<Probe>.self) { try await created.create(on: pinned) }

            let duplicate = probe("Bad One")
            await #expect(throws: InsertFailed<Probe>.self) { try await duplicate.insert(on: pinned) }
            await #expect(throws: InsertFailed<Probe>.self) {
                try await Probe.insert([duplicate], on: pinned)
            }
            #expect(try await Probe.count(on: db) == 3)
        }
    }

    @Test("a custom rule reads the write's clock and operation, and adds both kinds of error")
    func customRuleReadsTheWriteContext() async throws {
        try await withProbes { db async throws in
            var post = probe("a")
            post.publishedAt = t2
            let tooSoon = await #expect(throws: ValidationFailed<Probe>.self) {
                try await post.create(on: db.withClock { t1 })
            }
            #expect(tooSoon?.errors[\.publishedAt] == ["can't be in the future"])
            #expect(
                tooSoon?.errors.fullMessages == [
                    "Publishing is closed", "Published at can't be in the future",
                ])
            #expect(try await Probe.count(on: db) == 0)

            try await post.create(on: db.withClock { t2 })
            #expect(try await Probe.find(\.id, post.id, on: db) == post)

            post.title = Probe.reportOperation
            let onSave = await #expect(throws: ValidationFailed<Probe>.self) {
                try await post.save(on: db.withClock { t2 })
            }
            #expect(onSave?.errors.fullMessages == ["operation is update"])

            var other = probe("b", title: Probe.reportOperation)
            let onCreate = await #expect(throws: ValidationFailed<Probe>.self) {
                try await other.create(on: db.withClock { t2 })
            }
            #expect(onCreate?.errors.fullMessages == ["operation is create"])
        }
    }

    @Test("an error a custom rule throws propagates unchanged, and nothing is written")
    func customRuleThrowing() async throws {
        try await withProbes { db async throws in
            let original = probe("a", title: Probe.explode)
            var post = original
            await #expect(throws: Boom.self) { try await post.create(on: db.withClock { t1 }) }
            #expect(post == original)
            #expect(try await Probe.count(on: db) == 0)

            var stored = probe("b")
            try await stored.create(on: db.withClock { t1 })
            let before = stored
            stored.title = Probe.explode
            await #expect(throws: Boom.self) { try await stored.save(on: db.withClock { t2 }) }
            #expect(try await Probe.find(\.id, stored.id, on: db) == before)
        }
    }

    @Test("delete does not validate")
    func deleteDoesNotValidate() async throws {
        try await withProbes { db async throws in
            var post = probe("a")
            try await post.create(on: db.withClock { t1 })
            post.title = ""
            post.slug = "Not Valid"
            try await post.delete(on: db)
            #expect(try await Probe.count(on: db) == 0)
        }
    }
}

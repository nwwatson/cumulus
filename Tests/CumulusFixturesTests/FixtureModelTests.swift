import CumulusData
import CumulusTesting
import MongoKitten
import Testing
import VaporTesting

@testable import CumulusData
@testable import CumulusFixtures

/// The `@Model`/`@Embedded` expansion (#102, ADR 0013) meeting a real
/// server: the declared collection, `id` stored as `_id`, and declared
/// defaults applied to a document written without them. Not a test of query
/// behaviour; that belongs to #104.
@Suite("Fixture model")
struct FixtureModelTests {
    @Test("collection name is declared")
    func collectionNameIsDeclared() {
        #expect(Note.collection == "notes")
    }

    @Test("declares the title index")
    func declaresTheTitleIndex() {
        #expect(Note.indexes.map(\.name) == ["title_1"])
    }

    /// `ApiToken` since #439: its unique `tokenDigest_1`.
    @Test("configure registers the models")
    func configureRegistersTheModel() async throws {
        try await withApp { app in
            try await CumulusFixtures.configure(app)
            #expect(
                app.cumulus.models.map(ObjectIdentifier.init) == [
                    ObjectIdentifier(Note.self), ObjectIdentifier(ApiToken.self),
                ])
        }
    }

    @Test(
        "db prepare creates the declared index on notes",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func prepareCreatesTheDeclaredIndexOnNotes() async throws {
        // Create-only on the shared `notes` collection: other suites seed it
        // concurrently, so it is never dropped or reset here.
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)

            let first = try await IndexPreparer.prepare(models: [Note.self], on: db, options: .init())
            #expect(first.exitStatus(check: false) == 0)
            let names = try await db.mongo[Note.collection].listIndexes().drain().map(\.name)
            #expect(names.contains("title_1"))

            let second = try await IndexPreparer.prepare(models: [Note.self], on: db, options: .init())
            #expect(second.lines(check: false) == ["nothing to do"])
        }
    }

    @Test(
        "round-trips through its collection",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func roundTripsThroughItsCollection() async throws {
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)
            let collection = db.mongo[Note.collection]

            let note = Note(
                id: ObjectID(), title: "Ada", body: "The first programmer.", pinned: true,
                author: Author(name: "Ada Lovelace", handle: "ada"))
            _ = try await collection.insertEncoded(note)

            let found = try await collection.findOne(["_id": note.id], as: Note.self)
            #expect(found == note)
            _ = try await collection.deleteOne(where: ["_id": note.id])
        }
    }

    @Test(
        "decodes a hand-inserted document missing defaulted fields",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func decodesAHandInsertedDocumentMissingDefaultedFields() async throws {
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)
            let collection = db.mongo[Note.collection]

            let id = ObjectID()
            _ = try await collection.insert([
                "_id": id, "title": "Grace", "body": "Found a moth.", "author": ["name": "Grace Hopper"],
            ])

            let found = try #require(try await collection.findOne(["_id": id], as: Note.self))
            #expect(found.pinned == false)
            #expect(found.author.handle == nil)
            #expect(found.author.name == "Grace Hopper")
            _ = try await collection.deleteOne(where: ["_id": id])
        }
    }
}

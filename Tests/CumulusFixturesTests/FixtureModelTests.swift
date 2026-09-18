import MongoKitten
import Testing

@testable import CumulusFixtures

/// Proves the ODM seam a bare `Model` conformance contributes today —
/// collection naming and `Codable` — meeting a real server. Not a test of
/// query behaviour; that belongs to M1's ODM issues.
@Suite("Fixture model")
struct FixtureModelTests {
    @Test("collection name is derived from the type")
    func collectionNameIsDerivedFromTheType() {
        #expect(Note.collection == "notes")
    }

    @Test(
        "round-trips through its collection",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func roundTripsThroughItsCollection() async throws {
        let db = try await MongoDatabase.connect(to: TestDatabase.url)
        let collection = db[Note.collection]

        let note = Note(title: "Ada", body: "The first programmer.")
        try await collection.deleteAll(where: [:])
        _ = try await collection.insertEncoded(note)

        let found = try await collection.findOne(["title": note.title], as: Note.self)
        #expect(found == note)
    }
}

import CumulusData
import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusFixtures

/// Boots the fixture app the way a real Vapor app boots (PRD §3), and
/// asserts on the response `GET /` sends back — the first test in the repo
/// to prove a route reaches a compiled template through the `Controller` /
/// `render(_:)` bridge (ADR 0006), not just render it directly.
@Suite("Fixture app")
struct FixtureAppTests {
    @Test("GET / renders the home page")
    func getRootRendersTheHomePage() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            try await app.testing().test(
                .GET, "/",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.headers.contentType == .html)
                    #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
                    #expect(response.body.string.contains("<!DOCTYPE html>"))
                    #expect(
                        response.body.string == PagesHome(note: PagesController.note).renderedHTML()
                    )
                }
            )
        }
    }

    @Test("unknown route is 404")
    func unknownRouteIs404() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            try await app.testing().test(
                .GET, "/nope",
                afterResponse: { response in
                    #expect(response.status == .notFound)
                }
            )
        }
    }

    @Test(
        "configure connects when the test server is reachable",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func connectsWhenTheTestServerIsReachable() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            #expect(app.cumulus.database.current?.mongo.name == "cumulus_test")
        }
    }

    // Both `/notes/:title` cases carry the Mongo gate: without a connected
    // database `req.db` traps, which would take the whole test process down.
    // Titles are unique per run and nothing here empties `notes`, so the
    // cases cannot disturb `FixtureModelTests`, which shares the collection.

    @Test(
        "GET /notes/:title with no such note is 404",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func missingNoteIs404() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            try await app.testing().test(
                .GET, "/notes/absent-\(UUID().uuidString)",
                afterResponse: { response in
                    // ModelNotFound is an AbortError: Vapor's stock
                    // ErrorMiddleware answers with its status.
                    #expect(response.status == .notFound)
                    // The reason is ModelNotFound's, not the router's.
                    #expect(response.body.string.contains("No Note matches"))
                }
            )
        }
    }

    @Test(
        "GET /notes/:title renders the found note",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func foundNoteRenders() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            let note = Note(
                id: ObjectID(), title: "Ada-\(UUID().uuidString)", body: "The first programmer.",
                author: Author(name: "Ada Lovelace"))
            let notes = try #require(app.cumulus.database.current).mongo[Note.collection]
            _ = try await notes.insertEncoded(note)
            try await app.testing().test(
                .GET, "/notes/\(note.title)",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == PagesHome(note: note).renderedHTML())
                }
            )
            _ = try await notes.deleteOne(where: ["_id": note.id])
        }
    }
}

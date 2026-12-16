import CumulusCore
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
                    let expected = RequestScope.run {
                        Current.site.value = LoadSiteContext.site
                        return PagesHome(note: PagesController.note).renderedHTML()
                    }
                    #expect(response.body.string == expected)
                }
            )
        }
    }

    @Test("GET / renders the filter's site name in the title")
    func getRootRendersTheFiltersSiteNameInTheTitle() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            try await app.testing().test(
                .GET, "/",
                afterResponse: { response in
                    #expect(
                        response.body.string.contains(
                            "<title>\(PagesController.note.title) - \(LoadSiteContext.site.name)</title>"))
                }
            )
        }
    }

    @Test("GET /assets/fixture.css is 404 without a load path")
    func getFixtureCSSIs404WithoutALoadPath() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            try await app.testing().test(
                .GET, "/assets/fixture.css",
                afterResponse: { response in
                    #expect(response.status == .notFound)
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

    // In a file that imports Vapor too, `Routes.self` is ambiguous with
    // `Vapor.Routes`, and `CumulusFixtures.Routes` names a member of the
    // `CumulusFixtures` enum, not the module's type. Member lookups
    // (`Routes.notes`) resolve, because `Vapor.Routes` has no such member.

    /// Five rows since #211 added the reminder form's `edit` and `update`
    /// (`update` answers PATCH and PUT), in their own group behind
    /// `StartFormToken`; eight since #436 added the profile upload form's
    /// `edit` and `update` beside them, its writes upload routes; nine since
    /// #440 added the broadcast stream route to that group; twelve since
    /// #439 added the JSON API's `create` and `update` in a
    /// `Group(errors: .json)` behind `RateLimit` and `RequireAPIToken`.
    @Test("the route table is the fixture's twelve routes")
    func theRouteTableIsTheFixturesTwelveRoutes() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            let table = app.cumulus.routeTable
            #expect(
                table.map(\.method) == [
                    .GET, .GET, .GET, .PATCH, .PUT, .GET, .PATCH, .PUT, .GET, .POST, .PATCH, .PUT,
                ])
            #expect(
                table.map(\.path) == [
                    "/", "/notes/:title", "/reminders/:id/edit", "/reminders/:id", "/reminders/:id",
                    "/profile/edit", "/profile", "/profile", "/live/streams", "/api/api_notes",
                    "/api/api_notes/:id", "/api/api_notes/:id",
                ])
            #expect(
                table.map(\.controller) == [
                    "PagesController", "NotesController", "RemindersController", "RemindersController",
                    "RemindersController", "ProfilesController", "ProfilesController", "ProfilesController",
                    "Broadcasts", "ApiNotesController", "ApiNotesController", "ApiNotesController",
                ])
            #expect(
                table.map(\.action) == [
                    nil, "show", "edit", "update", "update", "edit", "update", "update", nil, "create",
                    "update",
                    "update",
                ])
            #expect(
                table.map(\.parameter) == [
                    nil, "String", "String", "String", "String", nil, nil, nil, nil, nil, "ObjectId",
                    "ObjectId",
                ])
            #expect(table.allSatisfy { $0.constraint == nil })
            let api = ["RateLimit", "RequireAPIToken"]
            #expect(
                table.map(\.filters) == [
                    ["LoadSiteContext"], ["LoadSiteContext"], ["StartFormToken"], ["StartFormToken"],
                    ["StartFormToken"], ["StartFormToken"], ["StartFormToken"], ["StartFormToken"],
                    ["StartFormToken"], api, api, api,
                ])
            #expect(
                table.map(\.checksFormToken) == [
                    false, false, false, true, true, false, true, true, false, false, false, false,
                ])
            #expect(
                table.map(\.uploadLimit) == [
                    nil, nil, nil, nil, nil, nil, 2_097_152, 2_097_152, nil, nil, nil, nil,
                ])
            #expect(table.map(\.errorFormat) == Array(repeating: nil, count: 9) + [.json, .json, .json])
            #expect(table.allSatisfy { $0.bodyLimit == nil })
            #expect(table.allSatisfy { $0.file == "CumulusFixtures/Routes.swift" })
        }
    }

    @Test("path helpers build the fixture's paths")
    func pathHelpersBuildTheFixturesPaths() {
        #expect(Routes.root.path().description == "/")
        #expect(Routes.notes.path("Ada Lovelace").description == "/notes/Ada%20Lovelace")
        #expect(Routes.reminders.path("abc").description == "/reminders/abc")
        #expect(Routes.reminders.editPath("abc").description == "/reminders/abc/edit")
        #expect(Routes.profile.path().description == "/profile")
        #expect(Routes.profile.editPath().description == "/profile/edit")
        let id = ObjectID()
        #expect(Routes.apiNotes.path(id).description == "/api/api_notes/\(id.hexString)")
    }

    @Test(
        "configure connects when the test server is reachable",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func connectsWhenTheTestServerIsReachable() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            let named = try DatabaseURL.settings(from: TestDatabase.url).targetDatabase
            #expect(app.cumulus.database.current?.mongo.name == named)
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
                    // The same JSON error body the routes DSL's own 404 —
                    // a param that does not parse — gets (RoutesTests).
                    #expect(response.body.string.contains("\"error\":true"))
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
                    let expected = RequestScope.run {
                        Current.site.value = LoadSiteContext.site
                        return PagesHome(note: note).renderedHTML()
                    }
                    #expect(response.body.string == expected)
                }
            )
            _ = try await notes.deleteOne(where: ["_id": note.id])
        }
    }
}

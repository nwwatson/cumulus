import CumulusData
import CumulusTesting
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
}

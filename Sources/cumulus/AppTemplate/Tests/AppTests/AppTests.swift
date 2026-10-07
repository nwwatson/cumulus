import Testing
import Vapor
import VaporTesting

@testable import App

/// Boots the app the way it boots for real and proves a route reaches a
/// compiled template through the `Controller` / `render(_:)` bridge
/// (ADR 0006), and that `public/` is served on a case-sensitive filesystem.
/// Booting through `configure` connects to the database, so these need the
/// test database (`CUMULUS_TEST_MONGO_URL`, see `.env.example`).
@Suite("App")
struct AppTests {
    @Test("GET / renders the home page")
    func getRootRendersTheHomePage() async throws {
        try await withApp(configure: configure) { app in
            try await app.testing().test(
                .GET, "/",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
                    #expect(response.body.string.contains(#"<p class="greeting">Hello, world!</p>"#))
                }
            )
        }
    }

    @Test("GET /robots.txt is served from public/")
    func getRobotsTxtIsServedFromPublic() async throws {
        try await withApp(configure: configure) { app in
            try await app.testing().test(
                .GET, "/robots.txt",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.headers.first(name: .cacheControl) == "no-cache")
                    #expect(
                        response.body.string
                            == """
                            # See https://www.robotstxt.org/robotstxt.html for documentation on how to use the robots.txt file
                            User-agent: *

                            """)
                }
            )
        }
    }

    @Test("GET /assets/missing.css is 404")
    func getMissingAssetIs404() async throws {
        try await withApp(configure: configure) { app in
            try await app.testing().test(
                .GET, "/assets/missing.css",
                afterResponse: { response in
                    #expect(response.status == .notFound)
                }
            )
        }
    }

    @Test("unknown route is 404")
    func unknownRouteIs404() async throws {
        try await withApp(configure: configure) { app in
            try await app.testing().test(
                .GET, "/nope",
                afterResponse: { response in
                    #expect(response.status == .notFound)
                }
            )
        }
    }
}

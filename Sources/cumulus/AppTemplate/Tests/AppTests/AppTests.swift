import Testing
import Vapor
import VaporTesting

@testable import App

/// Boots the app the way it boots for real and proves a route reaches a
/// compiled template through the `Controller` / `render(_:)` bridge
/// (ADR 0006).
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

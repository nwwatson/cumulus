import CumulusCore
import Testing
import Vapor

// No `@testable`: this file compiles only while `back(or:)` is public and
// the app spelling of ADR 0089 works with a public route value's path.

/// A page to go back to when the `Referer` is not followed.
private struct BackPublicController: Controller {
    func home(_ req: Request) async throws -> String { "home" }
}

private enum BackPublicRoutes: RouteDefinition {
    static let home = Get("home", BackPublicController.home)

    static var body: some RouteContent {
        home
    }
}

/// `Request.back(or:)` through the public API only (#548, ADR 0089).
@Suite("Request.back(or:) public API")
struct RequestBackPublicTests {
    @Test("an app's code goes back to a same-host Referer, or to a route's path")
    func appSpelling() async throws {
        let app = try await Application.make(.testing)
        var headers = HTTPHeaders()
        headers.add(name: .host, value: "example.test")
        headers.add(name: .referer, value: "https://example.test/posts/a?page=2")
        let req = Request(
            application: app, method: .POST, url: "/handles", headers: headers,
            on: app.eventLoopGroup.any())
        #expect(req.back(or: BackPublicRoutes.home.path()).description == "/posts/a?page=2")

        let bare = Request(application: app, method: .POST, url: "/handles", on: app.eventLoopGroup.any())
        #expect(bare.back(or: BackPublicRoutes.home.path()) == BackPublicRoutes.home.path())
        try await app.asyncShutdown()
    }
}

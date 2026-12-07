import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs

/// Sends every request to the sign-in page.
private struct RequireSignIn: BeforeFilter {
    func before(_ req: Request) async throws {
        req.adminLog("RequireSignIn")
        throw Abort.redirect(to: AdminRoutes.session.newPath())
    }
}

/// The same, with a query on the path.
private struct RequireSignInReturning: BeforeFilter {
    func before(_ req: Request) async throws {
        req.adminLog("RequireSignInReturning")
        throw Abort.redirect(to: AdminRoutes.session.newPath().query(["return_to": "/admin/posts?a=b"]))
    }
}

/// An action that redirects by throwing.
private struct GoneController: Controller {
    func index(_ req: Request) async throws -> String {
        req.adminLog("gone")
        throw Abort.redirect(to: AdminRoutes.root.path())
    }
}

private enum GuardedRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(before: RequireSignIn()) {
            Resources(index: Admin.PostsController.index, create: Admin.PostsController.create)
        }
        CumulusCore.Group(before: RequireSignInReturning()) {
            Resources(param: "slug", show: Admin.PostsController.show)
        }
        Get("gone", GoneController.index)
    }
}

// MARK: Tests

/// `Abort.redirect(to: RoutePath)` from a filter (ADR 0027 decision 5).
@Suite("Filter redirect")
struct FilterRedirectTests {
    @Test(
        "a filter's redirect is a 303 to the typed path, and the action never runs",
        arguments: [
            HTTPMethod.GET, .POST,
        ])
    func aFilterRedirects(method: HTTPMethod) async throws {
        try await withAdminRoutes(GuardedRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                method, "/posts",
                headers: formTokenHeaders(browser, contentType: "application/x-www-form-urlencoded"),
                body: ByteBuffer(string: "title=x"),
                afterResponse: { response in
                    #expect(response.status.code == 303)
                    #expect(response.headers.first(name: .location) == "/admin/session/new")
                })
            #expect(log.all == ["RequireSignIn"])
        }
    }

    @Test("a path's query arrives intact in Location")
    func theQueryArrivesIntact() async throws {
        try await withAdminRoutes(GuardedRoutes.self) { app, log in
            try await app.testing().test(.GET, "/posts/x") { response in
                #expect(response.status.code == 303)
                #expect(
                    response.headers.first(name: .location)
                        == "/admin/session/new?return_to=%2Fadmin%2Fposts%3Fa%3Db")
            }
            #expect(log.all == ["RequireSignInReturning"])
        }
    }

    @Test("the same error thrown from an action is a 303")
    func anActionRedirects() async throws {
        try await withAdminRoutes(GuardedRoutes.self) { app, log in
            try await app.testing().test(.GET, "/gone") { response in
                #expect(response.status.code == 303)
                #expect(response.headers.first(name: .location) == "/admin")
            }
            #expect(log.all == ["gone"])
        }
    }
}

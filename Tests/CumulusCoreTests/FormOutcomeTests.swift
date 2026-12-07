import CumulusView
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// A minimal `Template`, escaping its text like any real one.
private struct FormPage: Template {
    let error: String

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<p>")
        buffer.text(error)
        buffer.raw("</p>")
    }
}

private struct FormsController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        if req.query[String.self, at: "invalid"] != nil {
            return .invalid(render(FormPage(error: "a<b")))
        }
        return .redirect(to: ProseRoutes.posts.path("a b"), notice: "Created.")
    }
}

private enum FormRoutes: RouteDefinition {
    static var body: some RouteContent { Resources(create: FormsController.create) }
}

/// What a write action may return (ADR 0027 decision 4).
@Suite("FormOutcome")
struct FormOutcomeTests {
    private func encode(_ outcome: FormOutcome, _ check: (Response) async throws -> Void) async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try await check(
                outcome.encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next())))
        }
    }

    @Test("redirect is a 303 to the typed path, with no body")
    func redirectIsA303() async throws {
        let path = ProseRoutes.posts.path("a b").query(["page": "2"])
        try await encode(.redirect(to: path)) { response in
            #expect(response.status == .seeOther)
            #expect(response.status.code == 303)
            #expect(response.headers.first(name: .location) == "/posts/a%20b?page=2")
            #expect(response.body.count == 0)
        }
    }

    @Test("a notice and an alert leave the 303 itself without a cookie; the middleware adds it")
    func noticeAndAlertLeaveTheRedirectWithoutACookie() async throws {
        try await encode(.redirect(to: ProseRoutes.root.path(), notice: "Saved.", alert: "Careful.")) {
            response in
            #expect(response.status == .seeOther)
            #expect(response.headers.first(name: .location) == "/")
            #expect(response.headers.first(name: .setCookie) == nil)
            #expect(response.body.count == 0)
        }
    }

    @Test(
        "invalid is a 422 with the page, whatever status render was given", arguments: [nil, 200, 201, 404])
    func invalidIsA422(code: Int?) async throws {
        let page = FormPage(error: "a<b")
        let rendered =
            code.map { FormsController().render(page, status: .init(statusCode: $0)) }
            ?? FormsController().render(page)
        try await encode(.invalid(rendered)) { response in
            #expect(response.status == .unprocessableEntity)
            #expect(response.status.code == 422)
            #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
            #expect(response.body.string == "<p>a&lt;b</p>")
        }
    }

    @Test("both outcomes reach the client through a route")
    func bothOutcomesReachTheClient() async throws {
        try await withApp(configure: { app in
            addFormTokenPage(to: app)
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(FormRoutes.self)
        }) { app in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/forms", headers: browser.headers,
                afterResponse: { response in
                    #expect(response.status == .seeOther)
                    #expect(response.headers.first(name: .location) == "/posts/a%20b")
                })
            try await app.testing().test(
                .POST, "/forms?invalid=1", headers: browser.headers,
                afterResponse: { response in
                    #expect(response.status == .unprocessableEntity)
                    #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
                    #expect(response.body.string == "<p>a&lt;b</p>")
                })
        }
    }
}

import CumulusView
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// The one-click unsubscribe shape (ADR 0044): a page on GET, a 200 page or
/// a redirect on POST. Concrete return types, never `some` over a private
/// type, for #194.
struct PostRouteUnsubscribesController: Controller {
    func show(_ req: Request) async throws -> Rendered<FormTokenPage> {
        render(FormTokenPage())
    }

    func create(_ req: Request) async throws -> any AsyncResponseEncodable {
        if req.query[String.self, at: "token"] == "good" {
            return render(PostRouteDonePage())
        }
        return FormOutcome.redirect(to: PostRoutes.unsubscribe.path(), alert: "That link is invalid.")
    }

    func receive(_ req: Request) async throws -> HTTPStatus {
        .noContent
    }
}

struct PostRouteDonePage: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<p>You are unsubscribed.</p>")
    }
}

/// `Vapor.Routes` makes a bare `Routes` ambiguous in this file.
enum PostRoutes: RouteDefinition {
    static let unsubscribe = PostRoute("unsubscribe", PostRouteUnsubscribesController.create)
    static let stripe = PostRoute("webhooks/stripe", PostRouteUnsubscribesController.receive)

    static var body: some RouteContent {
        CumulusCore.Group(before: StartFormToken()) {
            CumulusCore.Group(formToken: .skip) {
                Get("unsubscribe", PostRouteUnsubscribesController.show)
                unsubscribe
                stripe
            }
        }
    }
}

private enum UnskippedPostRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(before: StartFormToken()) {
            PostRoute("unsubscribe", PostRouteUnsubscribesController.create)
        }
    }
}

private enum TopLevelPostRoutes: RouteDefinition {
    static var body: some RouteContent {
        PostRoute("webhooks/stripe", PostRouteUnsubscribesController.receive)
    }
}

private enum PlaceholderPostRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(formToken: .skip) {
            PostRoute("hooks/:id", PostRouteUnsubscribesController.receive)
        }
    }
}

@Suite("PostRoute (ADR 0044, ADR 0048)")
struct PostRouteTests {
    private static let oneClick = "List-Unsubscribe=One-Click"

    @Test("a one-click POST with no cookie gets a 200 page, not a redirect")
    func answersTwoHundred() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(PostRoutes.self)
            try await app.testing().test(
                .POST, "/unsubscribe?token=good",
                headers: ["Content-Type": "application/x-www-form-urlencoded"],
                body: ByteBuffer(string: Self.oneClick)
            ) { response in
                #expect(response.status == .ok)
                #expect(response.headers.first(name: .location) == nil)
                #expect(response.body.string.contains("You are unsubscribed."))
            }
        }
    }

    @Test("an action declared -> any can still answer with a FormOutcome redirect")
    func anyActionRedirects() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(PostRoutes.self)
            try await app.testing().test(.POST, "/unsubscribe?token=bad") { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/unsubscribe")
            }
        }
    }

    @Test("a some-typed action answers with its own type")
    func someActionAnswers() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(PostRoutes.self)
            try await app.testing().test(.POST, "/webhooks/stripe") { response in
                #expect(response.status == .noContent)
            }
        }
    }

    @Test("the enclosing filters still run under .skip")
    func filtersRun() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(PostRoutes.self)
            try await app.testing().test(.POST, "/unsubscribe?token=good") { response in
                let cookies = response.headers[.setCookie]
                #expect(cookies.contains { $0.hasPrefix("form_token=") })
            }
        }
    }

    @Test("a PostRoute inside a group that checks the token is refused at boot")
    func refusedInsideCheckingGroup() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            #expect {
                try app.cumulus.routes(UnskippedPostRoutes.self)
            } throws: { error in
                guard case .postChecksFormToken(let path, let file, _) = error as? RouteError else {
                    return false
                }
                return path == "/unsubscribe" && file.hasSuffix("PostRouteTests.swift")
            }
            #expect(app.cumulus.routeTable.isEmpty)
            #expect(app.routes.all.isEmpty)
        }
    }

    @Test("a top-level PostRoute is refused at boot")
    func refusedAtTopLevel() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            #expect {
                try app.cumulus.routes(TopLevelPostRoutes.self)
            } throws: { error in
                guard case .postChecksFormToken(let path, _, _) = error as? RouteError else { return false }
                return path == "/webhooks/stripe"
            }
        }
    }

    @Test("a PostRoute pattern with a placeholder is refused at boot")
    func placeholderRefused() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            #expect {
                try app.cumulus.routes(PlaceholderPostRoutes.self)
            } throws: { error in
                guard case .placeholderCount(let pattern, 0, 1, _, _) = error as? RouteError else {
                    return false
                }
                return pattern == "hooks/:id"
            }
        }
    }

    @Test("a PostRoute still needs secrets configured")
    func needsSecrets() async throws {
        try await withApp { app in
            #expect(throws: RouteError.secretsNotConfigured(method: "POST", path: "/unsubscribe")) {
                try app.cumulus.routes(PostRoutes.self)
            }
        }
    }

    @Test("path() is the pattern's path")
    func paths() {
        #expect(PostRoutes.unsubscribe.path().description == "/unsubscribe")
        #expect(PostRoutes.stripe.path().description == "/webhooks/stripe")
    }

    @Test("the route table lists a PostRoute like a Get, marked formToken: .skip")
    func routeTableRow() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(PostRoutes.self)
            let rows = app.cumulus.routeTable.filter { $0.method == .POST }
            #expect(rows.map(\.path) == ["/unsubscribe", "/webhooks/stripe"])
            #expect(rows.allSatisfy { !$0.checksFormToken && $0.action == nil })
            let lines = RouteTableFormat.lines(app.cumulus.routeTable)
            let post = try #require(lines.first { $0.hasPrefix("POST") && $0.contains("/unsubscribe") })
            #expect(post.contains("PostRouteUnsubscribesController (CumulusCoreTests/PostRouteTests.swift:"))
            #expect(post.hasSuffix("StartFormToken, formToken: .skip"))
        }
    }

    @Test("the refusal names the file and line and says where browser forms go")
    func refusalDescription() {
        let error = RouteError.postChecksFormToken(path: "/unsubscribe", file: "App/routes.swift", line: 6)
        #expect(
            error.description
                == "App/routes.swift:6: PostRoute(\"/unsubscribe\") is outside Group(formToken: .skip); a browser form posts to a Resource and answers with FormOutcome"
        )
    }
}

import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// `Get(…, accepts:)`: two GET routes on one path, chosen by the `Accept`
// header (#550, ADR 0103). Concrete return types only (#194).

extension HTTPMediaType {
    fileprivate static let activity = HTTPMediaType(type: "application", subType: "activity+json")
    fileprivate static let ld = HTTPMediaType(type: "application", subType: "ld+json")
}

/// What one request ran, reported in a header, so nothing is shared between
/// tests.
private struct AcceptTrail: StorageKey {
    typealias Value = [String]
}

private struct AcceptMark: BeforeFilter {
    let name: String
    func before(_ req: Request) async throws {
        req.storage[AcceptTrail.self] = (req.storage[AcceptTrail.self] ?? []) + [name]
    }
}

private struct AcceptRefuse: BeforeFilter {
    func before(_ req: Request) async throws { throw Abort(.notFound, reason: "Federation is off") }
}

/// A response saying which route ran, and behind which filters.
private struct AcceptAnswer: AsyncResponseEncodable {
    let body: String
    var vary: String?

    func encodeResponse(for request: Request) async throws -> Response {
        let response = Response(body: .init(string: body))
        response.headers.replaceOrAdd(
            name: "X-Trail", value: (request.storage[AcceptTrail.self] ?? []).joined(separator: ","))
        if let vary { response.headers.replaceOrAdd(name: .vary, value: vary) }
        return response
    }
}

private struct ArticlesController: Controller {
    func index(_ req: Request) async throws -> AcceptAnswer { AcceptAnswer(body: "index") }
    func show(_ req: Request, slug: String) async throws -> AcceptAnswer {
        AcceptAnswer(body: "page \(slug)", vary: "Cookie")
    }
    func missing(_ req: Request, slug: String) async throws -> AcceptAnswer { throw Abort(.notFound) }
}

private struct ObjectsController: Controller {
    func index(_ req: Request) async throws -> AcceptAnswer { AcceptAnswer(body: "collection") }
    func show(_ req: Request, slug: String) async throws -> AcceptAnswer {
        AcceptAnswer(body: "object \(slug)")
    }
    func number(_ req: Request, slug: Int) async throws -> AcceptAnswer { AcceptAnswer(body: "\(slug)") }
    func varied(_ req: Request) async throws -> AcceptAnswer {
        AcceptAnswer(body: "varied", vary: "accept, Origin")
    }
    func text(_ req: Request) async throws -> any AsyncResponseEncodable { AcceptAnswer(body: "any") }
}

private enum AcceptRoutes: RouteDefinition {
    static let object = Get("articles/:slug", ObjectsController.show, accepts: [.activity, .ld])
    static let articles = Resources(
        param: "slug", index: ArticlesController.index, show: ArticlesController.show)

    static var body: some RouteContent {
        // Declared before the plain route here, and after it for the index.
        CumulusCore.Group(before: AcceptMark(name: "object"), errors: .json) { object }
        CumulusCore.Group(before: AcceptMark(name: "page"), StartFormToken()) { articles }
        Get("articles", ObjectsController.index, accepts: [.activity])
        Get("articles", ObjectsController.text, accepts: [.json])
        Get("only", ObjectsController.index, accepts: [.activity])
        Get("varied", ObjectsController.varied, accepts: [.activity])
        CumulusCore.Group(before: AcceptRefuse(), errors: .json) {
            Get("off/:slug", ObjectsController.show, accepts: [.activity])
        }
        Get("off/:slug", ArticlesController.show)
        Get("typed/:slug", ObjectsController.number, accepts: [.activity])
        Get("typed/:slug", ArticlesController.show)
        Get("broken/:slug", ArticlesController.missing)
        Get("broken/:slug", ObjectsController.show, accepts: [.activity])
    }
}

/// GETs `path` from an app serving ``AcceptRoutes``, one `Accept` header line
/// for each of `accept`.
private func get(
    _ path: String, accept: [String], method: HTTPMethod = .GET,
    _ check: @escaping @Sendable (TestingHTTPResponse) async throws -> Void
) async throws {
    try await withApp(configure: { app in
        try app.cumulus.secrets.configure()
        try app.cumulus.routes(AcceptRoutes.self)
    }) { app in
        let headers = HTTPHeaders(accept.map { ("Accept", $0) })
        try await app.testing().test(method, path, headers: headers, afterResponse: check)
    }
}

private enum PlainTwice: RouteDefinition {
    static var body: some RouteContent {
        Get("a", ObjectsController.index, accepts: [.activity])
        Get("a", ArticlesController.index)
        Get("a", ArticlesController.index)
    }
}

private enum TypeTwice: RouteDefinition {
    static var body: some RouteContent {
        Get("a/:slug", ObjectsController.show, accepts: [.activity, .ld])
        Get(
            "a/:slug", ObjectsController.show,
            accepts: [.json, HTTPMediaType(type: "Application", subType: "LD+json")])
    }
}

private enum Wildcard: RouteDefinition {
    static var body: some RouteContent {
        Get("a", ObjectsController.index, accepts: [HTTPMediaType(type: "application", subType: "*")])
    }
}

private enum OtherNames: RouteDefinition {
    static var body: some RouteContent {
        Get("a/:slug", ObjectsController.show, accepts: [.activity])
        Get("a/:name", ObjectsController.show)
    }
}

private enum PlainHalf: RouteDefinition {
    static var body: some RouteContent { Get("a", ArticlesController.index) }
}

private enum AcceptHalf: RouteDefinition {
    static var body: some RouteContent { Get("a", ObjectsController.index, accepts: [.activity]) }
}

@Suite("Routes chosen by Accept")
struct AcceptRoutingTests {
    @Test(
        "a named type chooses the accepts: route, and only its filters run",
        arguments: [
            ["application/activity+json"], ["application/ld+json"], ["Application/LD+JSON"],
            [#"application/ld+json; profile="https://www.w3.org/ns/activitystreams""#],
            ["text/html, application/activity+json;q=0.1"], ["application/activity+json;q=0"],
            ["text/html", "application/activity+json"],
            [#"application/ld+json; profile="a,b", */*"#],
        ])
    func namedTypeChooses(accept: [String]) async throws {
        try await get("/articles/hello", accept: accept) { res in
            #expect(res.status == .ok)
            #expect(res.body.string == "object hello")
            #expect(res.headers.first(name: "X-Trail") == "object")
            #expect(res.headers[.setCookie].isEmpty)
            #expect(res.headers[.vary] == ["Accept"])
        }
    }

    @Test(
        "wildcards, other types, junk and no header get the plain route",
        arguments: [
            [], ["*/*"], ["application/*"], ["text/html,application/xhtml+xml,*/*;q=0.8"],
            ["application/json"], ["activity+json"], [""], ["application/activity+jsonx"],
        ])
    func everythingElseIsPlain(accept: [String]) async throws {
        try await get("/articles/hello", accept: accept) { res in
            #expect(res.body.string == "page hello")
            #expect(res.headers.first(name: "X-Trail") == "page")
            #expect(res.headers[.setCookie].count == 1)
            // Beside the value the action set.
            #expect(res.headers[.vary] == ["Cookie, Accept"])
        }
    }

    @Test("three routes on one path, the plain one declared first")
    func severalTypedRoutes() async throws {
        for (accept, body) in [
            ("application/activity+json", "collection"), ("application/json", "any"), ("text/html", "index"),
        ] {
            try await get("/articles", accept: [accept]) { res in
                #expect(res.body.string == body)
                #expect(res.headers[.vary] == ["Accept"])
            }
        }
    }

    @Test("an Accept already in Vary is not repeated")
    func varyIsNotRepeated() async throws {
        try await get("/varied", accept: ["application/activity+json"]) { res in
            #expect(res.headers[.vary] == ["accept, Origin"])
        }
    }

    @Test("HEAD chooses as GET does")
    func headFollowsGet() async throws {
        try await get("/articles/hello", accept: ["application/ld+json"], method: .HEAD) { res in
            #expect(res.status == .ok)
            #expect(res.headers.first(name: "X-Trail") == "object")
        }
        try await get("/articles/hello", accept: ["*/*"], method: .HEAD) { res in
            #expect(res.headers.first(name: "X-Trail") == "page")
        }
    }

    @Test("with no plain route, a request that names no listed type is a 404")
    func noPlainRouteIsNotFound() async throws {
        try await get("/only", accept: ["application/activity+json"]) { #expect($0.status == .ok) }
        try await get("/only", accept: ["*/*"]) { #expect($0.status == .notFound) }
        try await get("/only", accept: []) { #expect($0.status == .notFound) }
    }

    @Test("the chosen route's 404 is the answer: a filter, a param and an action never fall through")
    func neverFallsThrough() async throws {
        let activity = ["application/activity+json"]
        try await get("/off/hello", accept: activity) { res in
            #expect(res.status == .notFound)
            #expect(res.body.string == #"{"error":"Federation is off"}"#)
            // Rendered inside the route, so it says what it depends on.
            #expect(res.headers[.vary] == ["Accept"])
        }
        try await get("/off/hello", accept: ["text/html"]) { #expect($0.body.string == "page hello") }
        try await get("/typed/hello", accept: activity) { #expect($0.status == .notFound) }
        try await get("/typed/hello", accept: ["text/html"]) { #expect($0.body.string == "page hello") }
        try await get("/broken/hello", accept: ["text/html"]) { #expect($0.status == .notFound) }
        try await get("/broken/hello", accept: activity) { #expect($0.body.string == "object hello") }
    }

    @Test("the path helper ignores accepts:")
    func pathHelper() {
        #expect(AcceptRoutes.object.path("hello") == AcceptRoutes.articles.path("hello"))
    }

    @Test("the route table keeps one row per route, in order, with its types")
    func routeTable() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(AcceptRoutes.self)
            let rows = app.cumulus.routeTable.prefix(5)
            #expect(
                rows.map(\.path) == [
                    "/articles/:slug", "/articles", "/articles/:slug", "/articles", "/articles",
                ])
            #expect(
                rows.map(\.accepts) == [
                    ["application/activity+json", "application/ld+json"], [], [],
                    ["application/activity+json"], ["application/json"],
                ])
            let line = try #require(RouteTableFormat.lines(app.cumulus.routeTable).first)
            #expect(
                line.contains(
                    "AcceptMark, accepts: [application/activity+json, application/ld+json], errors: .json  String"
                ))
            // One Vapor route per shared path.
            #expect(app.routes.all.count == 7)
        }
    }

    // MARK: Refused at boot

    private func refuses(_ table: (some RouteDefinition).Type, with error: RouteError) async throws {
        try await withApp { app in
            #expect(throws: error) { try app.cumulus.routes(table) }
            #expect(app.routes.all.isEmpty)
            #expect(app.cumulus.routeTable.isEmpty)
        }
    }

    @Test("two plain routes, and two routes that share a type, are duplicates")
    func duplicatesAreRefused() async throws {
        try await refuses(PlainTwice.self, with: .duplicate(method: "GET", path: "/a"))
        let shared = RouteError.duplicate(method: "GET", path: "/a/:slug (accepts: application/ld+json)")
        try await refuses(TypeTwice.self, with: shared)
        #expect(
            shared.description == "GET /a/:slug (accepts: application/ld+json) is declared twice")
    }

    @Test("a wildcard in accepts: is refused")
    func wildcardIsRefused() async throws {
        try await withApp { app in
            let error = #expect(throws: RouteError.self) { try app.cumulus.routes(Wildcard.self) }
            guard case .wildcardAccepts(let path, let type, _, _) = error else {
                Issue.record("expected wildcardAccepts, got \(String(describing: error))")
                return
            }
            #expect(path == "/a")
            #expect(type == "application/*")
        }
    }

    @Test("routes that share a path still name its placeholder alike")
    func placeholderNamesMustAgree() async throws {
        try await refuses(
            OtherNames.self, with: .conflictingParameterNames(path: "/a", names: ["slug", "name"]))
    }

    @Test("the two halves in two routes(_:) calls are duplicates, either way round")
    func twoTablesAreDuplicates() async throws {
        let duplicate = RouteError.duplicate(method: "GET", path: "/a")
        try await withApp { app in
            try app.cumulus.routes(PlainHalf.self)
            #expect(throws: duplicate) { try app.cumulus.routes(AcceptHalf.self) }
        }
        try await withApp { app in
            try app.cumulus.routes(AcceptHalf.self)
            #expect(throws: duplicate) { try app.cumulus.routes(PlainHalf.self) }
        }
    }
}

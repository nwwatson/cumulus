import Foundation
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs

/// What a request did, in order: filter names and `"action"`. Each test's
/// application owns one (see `withRoutes`), so suites running in parallel
/// never share a log — a route table is static, so the log cannot be
/// injected into its filter values and travels in `app.storage` instead.
final class RouteLog: Sendable {
    private let entries = Mutex<[String]>([])

    func append(_ entry: String) { entries.withLock { $0.append(entry) } }

    var all: [String] { entries.withLock { $0 } }
}

private struct RouteLogKey: StorageKey {
    typealias Value = RouteLog
}

extension Request {
    /// Appends `entry` to the application's ``RouteLog``.
    fileprivate func log(_ entry: String) {
        application.storage[RouteLogKey.self]?.append(entry)
    }
}

struct PostsController: Controller {
    func index(_ req: Request) async throws -> String {
        req.log("action")
        return "PostsController#index"
    }

    func show(_ req: Request, slug: String) async throws -> String {
        req.log("action")
        return "PostsController#show \(slug)"
    }
}

struct AuthorsController: Controller {
    func index(_ req: Request) async throws -> String {
        req.log("action")
        return "AuthorsController#index"
    }

    func show(_ req: Request, handle: String) async throws -> String {
        req.log("action")
        return "AuthorsController#show \(handle)"
    }
}

struct CategoriesController: Controller {
    func show(_ req: Request, slug: String) async throws -> String {
        req.log("action")
        return "CategoriesController#show \(slug)"
    }
}

struct TagsController: Controller {
    func show(_ req: Request, slug: String) async throws -> String {
        req.log("action")
        return "TagsController#show \(slug)"
    }
}

struct FeedsController: Controller {
    func index(_ req: Request) async throws -> String {
        req.log("action")
        return "FeedsController#index"
    }
}

struct SitemapsController: Controller {
    func index(_ req: Request) async throws -> String {
        req.log("action")
        return "SitemapsController#index"
    }
}

struct RobotsController: Controller {
    func index(_ req: Request) async throws -> String {
        req.log("action")
        return "RobotsController#index"
    }
}

struct PagesController: Controller {
    func show(_ req: Request, slug: String) async throws -> String {
        req.log("action")
        return "PagesController#show \(slug)"
    }
}

struct HealthController: Controller {
    func show(_ req: Request) async throws -> String {
        req.log("action")
        return "HealthController#show"
    }
}

/// A member action whose param is not a `String`.
struct ThingsController: Controller {
    func show(_ req: Request, id: Int) async throws -> String {
        req.log("action")
        return "ThingsController#show \(id)"
    }
}

/// The filter ADR 0010 wraps the public routes in, logging its name.
struct LoadSiteContext: BeforeFilter {
    func before(_ req: Request) async throws { req.log("LoadSiteContext") }
}

/// Logs a name, so one type can stand for several filters.
struct Record: BeforeFilter {
    let name: String

    init(_ name: String) { self.name = name }

    func before(_ req: Request) async throws { req.log(name) }
}

/// Refuses every request.
struct Forbid: BeforeFilter {
    func before(_ req: Request) async throws {
        req.log("Forbid")
        throw Abort(.forbidden)
    }
}

// MARK: Tables

/// ADR 0010's Prose M1 table, verbatim, over the stubs above.
enum ProseRoutes: RouteDefinition {
    static let root = Root(PostsController.index)
    static let posts = Resources(param: "slug", index: PostsController.index, show: PostsController.show)
    static let authors = Resources(
        param: "handle", index: AuthorsController.index, show: AuthorsController.show)
    static let categories = Resources(param: "slug", show: CategoriesController.show)
    static let tags = Resources(param: "slug", show: TagsController.show)
    static let feed = Get("feed.xml", FeedsController.index)
    static let sitemap = Get("sitemap.xml", SitemapsController.index)
    static let page = Get(":slug", PagesController.show, constraint: .slug)

    static var body: some RouteContent {
        Group(before: LoadSiteContext()) {
            root
            posts
            authors
            categories
            tags
            feed
            sitemap
            Get("robots.txt", RobotsController.index)
            page
        }
        Get("up", HealthController.show)
    }
}

/// The catch-all declared before the literals it must not shadow.
private enum CatchAllFirstRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get(":slug", PagesController.show, constraint: .slug)
        Get("feed.xml", FeedsController.index)
        Get("sitemap.xml", SitemapsController.index)
        Get("robots.txt", RobotsController.index)
        Get("up", HealthController.show)
        Resources(index: PostsController.index)
    }
}

/// Nested groups around a typed-param resource; `/up` outside them.
enum FilterRoutes: RouteDefinition {
    static let things = Resources(param: "id", show: ThingsController.show)

    static var body: some RouteContent {
        Group(before: Record("A"), Record("B")) {
            Group(before: Record("C")) {
                things
            }
        }
        Get("up", HealthController.show)
    }
}

private enum ForbiddenRoutes: RouteDefinition {
    static var body: some RouteContent {
        Group(before: Forbid()) {
            Get("up", HealthController.show)
        }
    }
}

/// Actions declared `-> any AsyncResponseEncodable` (#168), each returning
/// one of two types by a query flag.
struct EitherController: Controller {
    func index(_ req: Request) async throws -> any AsyncResponseEncodable {
        req.log("action")
        if req.query[String.self, at: "away"] != nil { return FormOutcome.redirect(to: RoutePath("/away")) }
        return "EitherController#index"
    }

    func show(_ req: Request, slug: String) async throws -> any AsyncResponseEncodable {
        req.log("action")
        if req.query[String.self, at: "away"] != nil { return FormOutcome.redirect(to: RoutePath("/away")) }
        return "EitherController#show \(slug)"
    }
}

private enum EitherRoutes: RouteDefinition {
    static var body: some RouteContent {
        Root(EitherController.index)
        Get("x", EitherController.index)
        Get(":slug", EitherController.show)
    }
}

/// Boots an app with `routes` and a fresh ``RouteLog``.
private func withRoutes<R: RouteDefinition>(
    _ routes: R.Type, configure: @escaping @Sendable (Application) async throws -> Void = { _ in },
    _ test: (Application, RouteLog) async throws -> Void
) async throws {
    let log = RouteLog()
    try await withApp(configure: { app in
        app.storage[RouteLogKey.self] = log
        try await configure(app)
        try app.cumulus.routes(routes)
    }) { app in
        try await test(app, log)
    }
}

// MARK: Tests

@Suite("Routes")
struct RoutesTests {
    @Test(
        "every Prose M1 path reaches the named action",
        arguments: [
            ("/", "PostsController#index"),
            ("/posts", "PostsController#index"),
            ("/posts/hello-world", "PostsController#show hello-world"),
            ("/authors", "AuthorsController#index"),
            ("/authors/ada", "AuthorsController#show ada"),
            ("/categories/swift", "CategoriesController#show swift"),
            ("/tags/vapor", "TagsController#show vapor"),
            ("/feed.xml", "FeedsController#index"),
            ("/sitemap.xml", "SitemapsController#index"),
            ("/robots.txt", "RobotsController#index"),
            ("/about", "PagesController#show about"),
            ("/up", "HealthController#show"),
        ])
    func everyProsePathReachesTheNamedAction(path: String, body: String) async throws {
        try await withRoutes(ProseRoutes.self) { app, log in
            try await app.testing().test(
                .GET, path,
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == body)
                })
            #expect(log.all == (path == "/up" ? ["action"] : ["LoadSiteContext", "action"]))
        }
    }

    @Test(
        "literals beat the catch-all whatever the order",
        arguments: [
            ("/feed.xml", "FeedsController#index"),
            ("/sitemap.xml", "SitemapsController#index"),
            ("/robots.txt", "RobotsController#index"),
            ("/up", "HealthController#show"),
            ("/posts", "PostsController#index"),
            ("/about", "PagesController#show about"),
        ])
    func literalsBeatTheCatchAllWhateverTheOrder(path: String, body: String) async throws {
        try await withRoutes(CatchAllFirstRoutes.self) { app, _ in
            try await app.testing().test(
                .GET, path,
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == body)
                })
        }
    }

    @Test("a FileMiddleware path is served before routing")
    func aFileMiddlewarePathIsServedBeforeRouting() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "cumulus-routes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let css = "body { color: black; }\n"
        try css.write(to: directory.appending(path: "tailwind.css"), atomically: true, encoding: .utf8)

        try await withRoutes(
            ProseRoutes.self,
            configure: { app in
                app.middleware.use(FileMiddleware(publicDirectory: directory.path + "/"))
            }
        ) { app, log in
            try await app.testing().test(
                .GET, "/tailwind.css",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == css)
                })
            #expect(log.all.isEmpty)
        }
    }

    @Test(
        "the slug constraint 404s without reaching the action or a filter",
        arguments: ["/Not-A-Slug", "/a--b", "/-a", "/a-", "/a_b", "/%C3%84B"])
    func theSlugConstraint404s(path: String) async throws {
        try await withRoutes(ProseRoutes.self) { app, log in
            try await app.testing().test(
                .GET, path,
                afterResponse: { response in
                    #expect(response.status == .notFound)
                })
            #expect(log.all.isEmpty)
        }
    }

    @Test("the slug constraint accepts slugs", arguments: ["a", "a-b-c", "2024"])
    func theSlugConstraintAcceptsSlugs(slug: String) async throws {
        try await withRoutes(ProseRoutes.self) { app, _ in
            try await app.testing().test(
                .GET, "/\(slug)",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == "PagesController#show \(slug)")
                })
        }
    }

    @Test("a literal segment with no index does not fall through")
    func aLiteralSegmentWithNoIndexDoesNotFallThrough() async throws {
        try await withRoutes(ProseRoutes.self) { app, log in
            try await app.testing().test(
                .GET, "/categories",
                afterResponse: { response in
                    #expect(response.status == .notFound)
                })
            #expect(log.all.isEmpty)
        }
    }

    @Test("a typed param reaches the action parsed")
    func aTypedParamReachesTheActionParsed() async throws {
        try await withRoutes(FilterRoutes.self) { app, _ in
            try await app.testing().test(
                .GET, "/things/7",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == "ThingsController#show 7")
                })
        }
    }

    @Test("a non-parsing typed param is a 404, not a 500")
    func aNonParsingTypedParamIsA404() async throws {
        try await withRoutes(FilterRoutes.self) { app, _ in
            try await app.testing().test(
                .GET, "/things/abc",
                afterResponse: { response in
                    #expect(response.status == .notFound)
                    // Vapor's stock ErrorMiddleware body — the same shape a
                    // `ModelNotFound` gets (see FixtureAppTests).
                    #expect(response.headers.contentType == .json)
                    let error = try response.content.decode(ErrorBody.self)
                    #expect(error.error)
                })
        }
    }

    @Test("a bad param skips the filters")
    func aBadParamSkipsTheFilters() async throws {
        try await withRoutes(FilterRoutes.self) { app, log in
            try await app.testing().test(
                .GET, "/things/abc",
                afterResponse: { response in
                    #expect(response.status == .notFound)
                })
            #expect(log.all.isEmpty)
        }
    }

    @Test("filters run outer-first, then in argument order, before the action")
    func filtersRunOuterFirstThenInArgumentOrder() async throws {
        try await withRoutes(FilterRoutes.self) { app, log in
            try await app.testing().test(.GET, "/things/7")
            #expect(log.all == ["A", "B", "C", "action"])
        }
        try await withRoutes(FilterRoutes.self) { app, log in
            try await app.testing().test(.GET, "/up")
            #expect(log.all == ["action"])
        }
    }

    @Test("a filter's thrown Abort is the response and the action never runs")
    func aFiltersThrownAbortIsTheResponse() async throws {
        try await withRoutes(ForbiddenRoutes.self) { app, log in
            try await app.testing().test(
                .GET, "/up",
                afterResponse: { response in
                    #expect(response.status == .forbidden)
                })
            #expect(log.all == ["Forbid"])
        }
    }

    @Test(
        "Root and Get take an action declared -> any AsyncResponseEncodable",
        arguments: [
            ("/", "EitherController#index"),
            ("/x", "EitherController#index"),
            ("/about", "EitherController#show about"),
        ])
    func rootAndGetTakeAnyAction(path: String, body: String) async throws {
        try await withRoutes(EitherRoutes.self) { app, log in
            try await app.testing().test(.GET, path) { response in
                #expect(response.status == .ok)
                #expect(response.body.string == body)
            }
            try await app.testing().test(.GET, path + "?away=1") { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/away")
            }
            #expect(log.all == ["action", "action"])
        }
    }

    @Test("registration is deterministic and the table matches")
    func registrationIsDeterministicAndTheTableMatches() async throws {
        let filter = ["LoadSiteContext"]
        let expected: [Row] = [
            Row("/", "PostsController", nil, filter, nil, nil),
            Row("/posts", "PostsController", "index", filter, nil, nil),
            Row("/posts/:slug", "PostsController", "show", filter, "String", nil),
            Row("/authors", "AuthorsController", "index", filter, nil, nil),
            Row("/authors/:handle", "AuthorsController", "show", filter, "String", nil),
            Row("/categories/:slug", "CategoriesController", "show", filter, "String", nil),
            Row("/tags/:slug", "TagsController", "show", filter, "String", nil),
            Row("/feed.xml", "FeedsController", nil, filter, nil, nil),
            Row("/sitemap.xml", "SitemapsController", nil, filter, nil, nil),
            Row("/robots.txt", "RobotsController", nil, filter, nil, nil),
            Row("/:slug", "PagesController", nil, filter, "String", "slug"),
            Row("/up", "HealthController", nil, [], nil, nil),
        ]

        var tables: [[RouteEntry]] = []
        for _ in 0..<2 {
            try await withRoutes(ProseRoutes.self) { app, _ in
                let table = app.cumulus.routeTable
                #expect(table.map(Row.init) == expected)
                #expect(table.allSatisfy { $0.file == "CumulusCoreTests/RoutesTests.swift" && $0.line > 0 })
                #expect(app.routes.all.map(\.description) == table.map { "\($0.method.rawValue) \($0.path)" })
                tables.append(table)
            }
        }
        #expect(tables[0] == tables[1])
    }
}

/// Vapor's `ErrorMiddleware` body.
private struct ErrorBody: Decodable {
    let error: Bool
    let reason: String
}

/// A `RouteEntry` without its source location, which moves with every edit
/// to this file.
private struct Row: Equatable {
    let method: String
    let path: String
    let controller: String
    let action: String?
    let filters: [String]
    let parameter: String?
    let constraint: String?

    init(
        _ path: String, _ controller: String, _ action: String?, _ filters: [String], _ parameter: String?,
        _ constraint: String?
    ) {
        self.method = "GET"
        self.path = path
        self.controller = controller
        self.action = action
        self.filters = filters
        self.parameter = parameter
        self.constraint = constraint
    }

    init(_ entry: RouteEntry) {
        self.method = entry.method.rawValue
        self.path = entry.path
        self.controller = entry.controller
        self.action = entry.action
        self.filters = entry.filters
        self.parameter = entry.parameter
        self.constraint = entry.constraint
    }
}

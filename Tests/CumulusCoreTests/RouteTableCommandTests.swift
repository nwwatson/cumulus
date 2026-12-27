import ConsoleKit
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// A console that records what a command prints.
final class CapturingConsole: Console {
    private let recorded = Mutex<[String]>([])
    private let info = Mutex<[AnySendableHashable: any Sendable]>([:])

    var lines: [String] { recorded.withLock { $0 } }

    var userInfo: [AnySendableHashable: any Sendable] {
        get { info.withLock { $0 } }
        set { info.withLock { $0 = newValue } }
    }

    var size: (width: Int, height: Int) { (80, 24) }

    func input(isSecure: Bool) -> String { "" }

    func output(_ output: ConsoleText, newLine: Bool) {
        recorded.withLock { $0.append(output.description) }
    }

    func report(error: String, newLine: Bool) {
        recorded.withLock { $0.append(error) }
    }

    func clear(_ type: ConsoleClear) {}
}

/// A one-click unsubscribe resource: its POST arrives with no cookie, so it
/// skips the form-token check (ADR 0041 decision 4). Concrete return types:
/// `some` over a test type hangs Swift 6.2.4 on Linux (#194).
struct OneClickUnsubscribesController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        .redirect(to: SkippedResourceRoutes.unsubscribe.path())
    }

    func show(_ req: Request) async throws -> Rendered<FormTokenPage> {
        render(FormTokenPage())
    }
}

/// A profile form with a file input (ADR 0069 decision 4): its writes are
/// upload routes. Concrete return types, as above (#194).
struct UploadProfilesController: Controller {
    func edit(_ req: Request, id: String) async throws -> Rendered<FormTokenPage> {
        render(FormTokenPage())
    }

    func update(_ req: Request, id: String) async throws -> FormOutcome {
        .redirect(to: UploadTableRoutes.profiles.path(id))
    }

    func destroy(_ req: Request, id: String) async throws -> FormOutcome {
        .redirect(to: UploadTableRoutes.profiles.path(id))
    }

    func create(_ req: Request) async throws -> FormOutcome {
        .redirect(to: UploadTableRoutes.profiles.path("1"))
    }
}

/// Upload routes beside a skipped one, for the `uploads:` mark.
enum UploadTableRoutes: RouteDefinition {
    static let profiles = Resources(
        create: UploadProfilesController.create, edit: UploadProfilesController.edit,
        update: UploadProfilesController.update, destroy: UploadProfilesController.destroy
    ).acceptingUploads(upTo: "10mb")

    static var body: some RouteContent {
        profiles
        CumulusCore.Group(formToken: .skip) {
            PostRoute("api/assets", UploadProfilesController.create).acceptingUploads(upTo: "512kb")
        }
    }
}

private struct TableDocumentsController: Controller {
    func create(_ req: Request) async throws -> JSONResponse<[String: Int]> { .created(["id": 1]) }
    func show(_ req: Request, id: Int) async throws -> JSONResponse<[String: Int]> { .ok(["id": id]) }
    func update(_ req: Request, id: Int) async throws -> JSONResponse<[String: Int]> { .ok(["id": id]) }
    func destroy(_ req: Request, id: Int) async throws -> JSONResponse<Never> { .noContent }
    func outside(_ req: Request) async throws -> String { "outside" }
}

/// A token API's shape: a JSON group with a deferred-body resource, and a
/// route outside it.
private enum JSONTableRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(formToken: .skip, errors: .json) {
            Resources(
                create: TableDocumentsController.create, show: TableDocumentsController.show,
                update: TableDocumentsController.update, destroy: TableDocumentsController.destroy
            ).acceptingBody(upTo: "16mb")
        }
        Get("outside", TableDocumentsController.outside)
    }
}

/// `Vapor.Routes` makes a bare `Routes` ambiguous in this file.
enum SkippedResourceRoutes: RouteDefinition {
    static let unsubscribe = Resource(
        "unsubscribe", create: OneClickUnsubscribesController.create,
        show: OneClickUnsubscribesController.show)

    static var body: some RouteContent {
        CumulusCore.Group(before: StartFormToken()) {
            CumulusCore.Group(formToken: .skip) {
                unsubscribe
            }
        }
    }
}

@Suite("Route table command")
struct RouteTableCommandTests {
    private static func entry(
        _ path: String, _ controller: String, method: HTTPMethod = .GET, action: String? = nil, line: Int = 0,
        filters: [String] = ["LoadSiteContext"], parameter: String? = nil, constraint: String? = nil,
        checksFormToken: Bool? = nil, uploadLimit: Int? = nil, errorFormat: ErrorFormat? = nil,
        bodyLimit: Int? = nil, accepts: [String] = []
    ) -> RouteEntry {
        RouteEntry(
            method: method, path: path, controller: controller, action: action,
            file: "App/routes.swift", line: line, filters: filters, parameter: parameter,
            constraint: constraint, checksFormToken: checksFormToken ?? (method != .GET),
            uploadLimit: uploadLimit, errorFormat: errorFormat, bodyLimit: bodyLimit,
            accepts: accepts)
    }

    private static let prose: [RouteEntry] = [
        entry("/", "PostsController", line: 3),
        entry("/posts", "PostsController", action: "index"),
        entry("/posts/:slug", "PostsController", action: "show", parameter: "String"),
        entry("/authors", "AuthorsController", action: "index"),
        entry("/authors/:handle", "AuthorsController", action: "show", parameter: "String"),
        entry("/categories/:slug", "CategoriesController", action: "show", parameter: "String"),
        entry("/tags/:slug", "TagsController", action: "show", parameter: "String"),
        entry("/feed.xml", "FeedsController", line: 7),
        entry("/sitemap.xml", "SitemapsController", line: 8),
        entry("/robots.txt", "RobotsController", line: 9),
        entry("/:slug", "PagesController", line: 11, parameter: "String", constraint: "slug"),
        entry("/up", "HealthController", line: 12, filters: []),
    ]

    @Test("formats the Prose table in registration order, columns aligned")
    func formatsTheProseTable() {
        let lines = RouteTableFormat.lines(Self.prose)
        #expect(
            lines == [
                "GET  /                  PostsController (App/routes.swift:3)     LoadSiteContext",
                "GET  /posts             PostsController#index                    LoadSiteContext",
                "GET  /posts/:slug       PostsController#show                     LoadSiteContext  String",
                "GET  /authors           AuthorsController#index                  LoadSiteContext",
                "GET  /authors/:handle   AuthorsController#show                   LoadSiteContext  String",
                "GET  /categories/:slug  CategoriesController#show                LoadSiteContext  String",
                "GET  /tags/:slug        TagsController#show                      LoadSiteContext  String",
                "GET  /feed.xml          FeedsController (App/routes.swift:7)     LoadSiteContext",
                "GET  /sitemap.xml       SitemapsController (App/routes.swift:8)  LoadSiteContext",
                "GET  /robots.txt        RobotsController (App/routes.swift:9)    LoadSiteContext",
                "GET  /:slug             PagesController (App/routes.swift:11)    LoadSiteContext  String, .slug",
                "GET  /up                HealthController (App/routes.swift:12)",
            ])
        // Every line's action cell starts in the same column: after the
        // method (3), the widest path (`/categories/:slug`, 17) and two gutters.
        #expect(
            lines.allSatisfy {
                let characters = Array($0)
                return characters[23] == " " && characters[24] != " "
            })
        #expect(lines.allSatisfy { !$0.hasSuffix(" ") })
    }

    private static let admin: [RouteEntry] = [
        entry("/admin", "DashboardController", line: 5, filters: ["RequireAdmin"]),
        entry("/admin/posts", "PostsController", action: "index", filters: ["RequireAdmin"]),
        entry("/admin/posts/new", "PostsController", action: "new", filters: ["RequireAdmin"]),
        entry("/admin/posts", "PostsController", method: .POST, action: "create", filters: ["RequireAdmin"]),
        entry(
            "/admin/posts/:slug/edit", "PostsController", action: "edit", filters: ["RequireAdmin"],
            parameter: "String"),
        entry(
            "/admin/posts/:slug", "PostsController", method: .PATCH, action: "update",
            filters: ["RequireAdmin"], parameter: "String"),
        entry(
            "/admin/posts/:slug", "PostsController", method: .PUT, action: "update",
            filters: ["RequireAdmin"], parameter: "String"),
        entry(
            "/admin/posts/:slug", "PostsController", method: .DELETE, action: "destroy",
            filters: ["RequireAdmin"], parameter: "String"),
        entry("/admin/session/new", "SessionsController", action: "new", filters: []),
        entry("/admin/session", "SessionsController", method: .POST, action: "create", filters: []),
        entry("/admin/session", "SessionsController", method: .DELETE, action: "destroy", filters: []),
    ]

    @Test("formats the admin table: every verb, namespaced paths, a wider method column")
    func formatsTheAdminTable() {
        let lines = RouteTableFormat.lines(Self.admin)
        #expect(
            lines == [
                "GET     /admin                   DashboardController (App/routes.swift:5)  RequireAdmin",
                "GET     /admin/posts             PostsController#index                     RequireAdmin",
                "GET     /admin/posts/new         PostsController#new                       RequireAdmin",
                "POST    /admin/posts             PostsController#create                    RequireAdmin",
                "GET     /admin/posts/:slug/edit  PostsController#edit                      RequireAdmin  String",
                "PATCH   /admin/posts/:slug       PostsController#update                    RequireAdmin  String",
                "PUT     /admin/posts/:slug       PostsController#update                    RequireAdmin  String",
                "DELETE  /admin/posts/:slug       PostsController#destroy                   RequireAdmin  String",
                "GET     /admin/session/new       SessionsController#new",
                "POST    /admin/session           SessionsController#create",
                "DELETE  /admin/session           SessionsController#destroy",
            ])
        #expect(lines.allSatisfy { !$0.hasSuffix(" ") })
    }

    @Test("marks a non-GET route that skips the form-token check")
    func marksFormTokenOptOuts() {
        let lines = RouteTableFormat.lines([
            Self.entry(
                "/webhooks/stripe", "StripeWebhooksController", method: .POST, action: "create", filters: [],
                checksFormToken: false),
            Self.entry(
                "/sites/hooks", "HooksController", method: .POST, action: "create", filters: ["LoadSite"],
                checksFormToken: false),
            Self.entry(
                "/admin/posts/:id", "PostsController", method: .PATCH, action: "update",
                filters: ["StartFormToken"], parameter: "ObjectId", checksFormToken: true),
            Self.entry(
                "/admin/posts", "PostsController", action: "index", filters: [], checksFormToken: false),
        ])
        #expect(
            lines == [
                "POST   /webhooks/stripe  StripeWebhooksController#create  formToken: .skip",
                "POST   /sites/hooks      HooksController#create           LoadSite, formToken: .skip",
                "PATCH  /admin/posts/:id  PostsController#update           StartFormToken              ObjectId",
                "GET    /admin/posts      PostsController#index",
            ])
        #expect(lines.allSatisfy { !$0.hasSuffix(" ") })
    }

    /// `marksFormTokenOptOuts` builds its rows by hand; this registers a
    /// real `Resource` and prints it through the command.
    @Test("marks a Resource inside Group(formToken: .skip)")
    func marksASkippedResource() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(SkippedResourceRoutes.self)
            let expected = [
                "POST  /unsubscribe  OneClickUnsubscribesController#create  StartFormToken, formToken: .skip",
                "GET   /unsubscribe  OneClickUnsubscribesController#show    StartFormToken",
            ]
            #expect(RouteTableFormat.lines(app.cumulus.routeTable) == expected)

            let console = CapturingConsole()
            var context = CommandContext(console: console, input: CommandInput(arguments: ["App"]))
            context.application = app
            try await app.asyncCommands.commands["routes"]!.run(using: &context)
            #expect(console.lines == expected)
        }
    }

    @Test("marks an upload route with its limit, after formToken: .skip")
    func marksUploadRoutes() {
        let lines = RouteTableFormat.lines([
            Self.entry(
                "/admin/posts/:slug", "PostsController", method: .PATCH, action: "update",
                filters: ["RequireAdmin"], parameter: "String", uploadLimit: 10_485_760),
            Self.entry(
                "/api/assets", "AssetsController", method: .POST, line: 4, filters: ["Bearer"],
                checksFormToken: false, uploadLimit: 524_288),
            Self.entry(
                "/odd", "OddController", method: .POST, action: "create", filters: [], uploadLimit: 1_000),
        ])
        #expect(
            lines == [
                "PATCH  /admin/posts/:slug  PostsController#update                 RequireAdmin, uploads: 10mb               String",
                "POST   /api/assets         AssetsController (App/routes.swift:4)  Bearer, formToken: .skip, uploads: 512kb",
                "POST   /odd                OddController#create                   uploads: 1000",
            ])
        #expect(RouteTableFormat.byteCount(1_048_576) == "1mb")
        #expect(RouteTableFormat.byteCount(1_536_000) == "1500kb")
        #expect(RouteTableFormat.byteCount(2_048) == "2kb")
        #expect(RouteTableFormat.byteCount(1_025) == "1025")
    }

    @Test("marks a JSON error group and a deferred body, after formToken: .skip (ADR 0081)")
    func marksJSONGroupsAndDeferredBodies() {
        let lines = RouteTableFormat.lines([
            Self.entry(
                "/api/posts", "PostsController", action: "index", filters: ["RateLimit", "RequireAPIToken"],
                errorFormat: .json),
            Self.entry(
                "/mcp", "SessionsController", method: .POST, line: 7,
                filters: ["RateLimit", "RequireAPIToken"],
                checksFormToken: false, errorFormat: .json, bodyLimit: 16_777_216),
            Self.entry(
                "/reading-list/items", "ReadingListItemsController", method: .POST, action: "create",
                filters: ["RequireIdentityJSON"], errorFormat: .json),
            Self.entry(
                "/api/assets", "AssetsController", method: .POST, line: 4, filters: [],
                checksFormToken: false,
                uploadLimit: 10_485_760, errorFormat: .json),
        ])
        #expect(
            lines == [
                "GET   /api/posts           PostsController#index                    RateLimit, RequireAPIToken, errors: .json",
                "POST  /mcp                 SessionsController (App/routes.swift:7)  RateLimit, RequireAPIToken, formToken: .skip, errors: .json, body: 16mb",
                "POST  /reading-list/items  ReadingListItemsController#create        RequireIdentityJSON, errors: .json",
                "POST  /api/assets          AssetsController (App/routes.swift:4)    formToken: .skip, errors: .json, uploads: 10mb",
            ])
    }

    /// A JSON group's rows all carry the error format; a deferred-body
    /// resource's POST, PATCH and PUT rows carry its limit.
    @Test("a JSON group's rows carry errors: .json; a deferred-body resource's write rows its limit")
    func jsonGroupRows() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(JSONTableRoutes.self)
            let rows = app.cumulus.routeTable.map {
                "\($0.method.rawValue) \($0.path) \($0.errorFormat.map { "\($0)" } ?? "-") \($0.bodyLimit ?? 0)"
            }
            #expect(
                rows == [
                    "POST /table_documents json 16777216", "GET /table_documents/:id json 0",
                    "PATCH /table_documents/:id json 16777216", "PUT /table_documents/:id json 16777216",
                    "DELETE /table_documents/:id json 0", "GET /outside - 0",
                ])
            let lines = RouteTableFormat.lines(app.cumulus.routeTable)
            #expect(lines[0].hasSuffix("formToken: .skip, errors: .json, body: 16mb"))
            #expect(lines[1].contains("errors: .json"))
            #expect(!lines[5].contains("errors:"))
        }
    }

    /// Registers real upload routes: their POST, PATCH and PUT rows carry
    /// the limit, GET and DELETE rows of the same resource do not.
    @Test("an upload resource's write rows carry the limit, its GET and DELETE rows none")
    func uploadResourceRows() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(UploadTableRoutes.self)
            let limits = app.cumulus.routeTable.map {
                "\($0.method.rawValue) \($0.path) \($0.uploadLimit ?? 0)"
            }
            #expect(
                limits == [
                    "POST /upload_profiles 10485760", "GET /upload_profiles/:id/edit 0",
                    "PATCH /upload_profiles/:id 10485760", "PUT /upload_profiles/:id 10485760",
                    "DELETE /upload_profiles/:id 0", "POST /api/assets 524288",
                ])
            let lines = RouteTableFormat.lines(app.cumulus.routeTable)
            #expect(lines.map { $0.contains("uploads:") } == [true, false, true, true, false, true])
            #expect(lines[0].hasSuffix("  uploads: 10mb"))
            #expect(lines[2].contains("uploads: 10mb"))
            #expect(lines[5].hasSuffix("formToken: .skip, uploads: 512kb"))
        }
    }

    @Test("the command prints no row for a hidden _method handler")
    func printsNoHiddenRow() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(AdminRoutes.self)
            let lines = RouteTableFormat.lines(app.cumulus.routeTable)
            #expect(lines.filter { $0.hasPrefix("POST ") }.count == 2)
            #expect(!lines.contains { $0.hasPrefix("POST ") && $0.contains(":slug") })
        }
    }

    /// ADR 0064: every nested route is printed with its verb and path; the
    /// hidden `_method` handler is not.
    @Test("lists every nested route with its verb, path and action")
    func listsNestedRoutes() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(NestedRoutes.self)
            let console = CapturingConsole()
            var context = CommandContext(console: console, input: CommandInput(arguments: ["App"]))
            context.application = app
            try await app.asyncCommands.commands["routes"]!.run(using: &context)
            #expect(console.lines == RouteTableFormat.lines(app.cumulus.routeTable))

            let gap = try Regex("  +")
            let cells = console.lines.map { line in line.split(separator: gap).map(String.init) }
            let expected: [[String]] = [
                ["POST", "/posts/:slug/love", "LovesController#create"],
                ["DELETE", "/posts/:slug/love", "LovesController#destroy"],
                ["POST", "/posts/:slug/comments", "CommentsController#create"],
                ["PATCH", "/posts/:slug/comments/:id", "CommentsController#update"],
                ["PUT", "/posts/:slug/comments/:id", "CommentsController#update"],
                ["DELETE", "/posts/:slug/comments/:id", "CommentsController#destroy"],
                ["GET", "/admin/drafts/:id/post_versions", "PostVersionsController#index"],
                ["POST", "/admin/drafts/:id/post_versions", "PostVersionsController#create"],
                ["GET", "/admin/drafts/:id/post_versions/:version_id", "PostVersionsController#show"],
            ]
            for row in expected {
                #expect(cells.contains { Array($0.prefix(3)) == row }, "missing \(row)")
            }
            let restore = cells.first {
                $0.count >= 3 && $0[0] == "POST"
                    && $0[1] == "/admin/drafts/:id/post_versions/:version_id/restore"
            }
            #expect(
                restore?[2].hasPrefix("PostVersionsController (CumulusCoreTests/NestedRoutesTests.swift:")
                    == true)
            #expect(
                !cells.contains { $0.count >= 2 && $0[0] == "POST" && $0[1] == "/posts/:slug/comments/:id" })
        }
    }

    @Test("an empty table prints the no-routes line")
    func emptyTable() {
        #expect(RouteTableFormat.lines([]) == ["no routes registered"])
    }

    @Test("routes(_:) replaces Vapor's routes command")
    func registersTheCommand() async throws {
        try await withApp { app in
            #expect(app.asyncCommands.commands["routes"] is Vapor.RoutesCommand)
            try app.cumulus.routes(ProseRoutes.self)
            #expect(app.asyncCommands.commands["routes"] is RouteTableCommand)
        }
    }

    @Test("the command prints the table through the console")
    func printsThroughTheConsole() async throws {
        try await withApp { app in
            try app.cumulus.routes(ProseRoutes.self)
            let console = CapturingConsole()
            var context = CommandContext(
                console: console, input: CommandInput(arguments: ["App"]))
            context.application = app
            try await app.asyncCommands.commands["routes"]!.run(using: &context)
            #expect(console.lines == RouteTableFormat.lines(app.cumulus.routeTable))
            #expect(console.lines.first?.hasPrefix("GET  /  ") == true)
            #expect(console.lines.first?.contains("CumulusCoreTests/RoutesTests.swift:") == true)
        }
    }
}

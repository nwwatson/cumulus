import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs

/// Where `req.adminLog` writes; set by `withAdminRoutes`, and by any suite
/// that boots its own app and reuses ``Note``.
struct AdminLogKey: StorageKey {
    typealias Value = RouteLog
}

extension Request {
    /// Appends `entry` to the application's ``RouteLog`` (see `withAdminRoutes`).
    func adminLog(_ entry: String) {
        application.storage[AdminLogKey.self]?.append(entry)
    }
}

/// Logs a name, so one type can stand for several filters.
struct Note: BeforeFilter {
    let name: String

    init(_ name: String) { self.name = name }

    func before(_ req: Request) async throws { req.adminLog(name) }
}

/// Logs what `req.parameters` holds for `name` when the filters run.
struct NoteParameter: BeforeFilter {
    let name: String

    init(_ name: String) { self.name = name }

    func before(_ req: Request) async throws {
        req.adminLog("param \(req.parameters.get(name) ?? "nil")")
    }
}

/// Refuses every request.
struct Refuse: BeforeFilter {
    func before(_ req: Request) async throws {
        req.adminLog("Refuse")
        throw Abort(.forbidden)
    }
}

/// Nested, as an app writes them, so `Admin.PostsController` must give the
/// segment `posts` and must not collide with `RoutesTests`' `PostsController`.
enum Admin {
    struct DashboardController: Controller {
        func show(_ req: Request) async throws -> some AsyncResponseEncodable {
            req.adminLog("dashboard")
            return "dashboard"
        }
    }

    struct PostsController: Controller {
        func index(_ req: Request) async throws -> some AsyncResponseEncodable {
            req.adminLog("index")
            return "index"
        }

        func new(_ req: Request) async throws -> some AsyncResponseEncodable {
            req.adminLog("new")
            return "new"
        }

        func create(_ req: Request) async throws -> FormOutcome {
            req.adminLog("create")
            return .redirect(to: AdminRoutes.posts.path())
        }

        func show(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable {
            req.adminLog("show \(slug)")
            return "show \(slug)"
        }

        func edit(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable {
            req.adminLog("edit \(slug)")
            return "edit \(slug)"
        }

        func update(_ req: Request, slug: String) async throws -> FormOutcome {
            req.adminLog("update \(slug)")
            return .redirect(to: AdminRoutes.posts.editPath(slug))
        }

        func destroy(_ req: Request, slug: String) async throws -> FormOutcome {
            req.adminLog("destroy \(slug)")
            return .redirect(to: AdminRoutes.posts.path())
        }
    }

    struct SessionsController: Controller {
        func new(_ req: Request) async throws -> some AsyncResponseEncodable {
            req.adminLog("new")
            return "new"
        }

        func create(_ req: Request) async throws -> FormOutcome {
            req.adminLog("create")
            return .redirect(to: AdminRoutes.root.path())
        }

        func show(_ req: Request) async throws -> some AsyncResponseEncodable {
            req.adminLog("show")
            return "show"
        }

        func edit(_ req: Request) async throws -> some AsyncResponseEncodable {
            req.adminLog("edit")
            return "edit"
        }

        func update(_ req: Request) async throws -> FormOutcome {
            req.adminLog("update")
            return .redirect(to: AdminRoutes.root.path())
        }

        func destroy(_ req: Request) async throws -> FormOutcome {
            req.adminLog("destroy")
            return .redirect(to: AdminRoutes.session.newPath())
        }
    }

    /// Member actions whose param is not a `String`.
    struct ThingsController: Controller {
        func new(_ req: Request) async throws -> some AsyncResponseEncodable {
            req.adminLog("new")
            return "new"
        }

        func edit(_ req: Request, id: Int) async throws -> some AsyncResponseEncodable {
            req.adminLog("edit \(id)")
            return "edit \(id)"
        }

        func update(_ req: Request, id: Int) async throws -> FormOutcome {
            req.adminLog("update \(id)")
            return .redirect(to: AdminRoutes.root.path())
        }

        func destroy(_ req: Request, id: Int) async throws -> FormOutcome {
            req.adminLog("destroy \(id)")
            return .redirect(to: AdminRoutes.root.path())
        }
    }
}

// MARK: Tables

/// The shape of Prose's admin table (ADR 0027), with stub filters.
enum AdminRoutes: RouteDefinition {
    static let admin = Namespace("admin")
    static let root = Root(in: admin, Admin.DashboardController.show)
    static let posts = Resources(
        in: admin, param: "slug",
        index: Admin.PostsController.index, new: Admin.PostsController.new,
        create: Admin.PostsController.create, show: Admin.PostsController.show,
        edit: Admin.PostsController.edit, update: Admin.PostsController.update,
        destroy: Admin.PostsController.destroy)
    static let session = Resource(
        "session", in: admin, new: Admin.SessionsController.new,
        create: Admin.SessionsController.create, destroy: Admin.SessionsController.destroy)

    static var body: some RouteContent {
        CumulusCore.Group(before: Note("A")) {
            CumulusCore.Group(before: Note("B")) {
                root
                posts
            }
            session
        }
    }
}

/// The same resource with no namespace.
enum PlainAdminRoutes: RouteDefinition {
    static let posts = Resources(
        param: "slug",
        index: Admin.PostsController.index, new: Admin.PostsController.new,
        create: Admin.PostsController.create, show: Admin.PostsController.show,
        edit: Admin.PostsController.edit, update: Admin.PostsController.update,
        destroy: Admin.PostsController.destroy)

    static var body: some RouteContent { posts }
}

/// A two-segment namespace.
enum DeepRoutes: RouteDefinition {
    static let deep = Namespace("admin/blog")
    static let root = Root(in: deep, Admin.DashboardController.show)
    static let posts = Resources(in: deep, param: "slug", edit: Admin.PostsController.edit)
    static let session = Resource("session", in: deep, show: Admin.SessionsController.show)

    static var body: some RouteContent {
        root
        posts
        session
    }
}

/// Every action a singular resource takes.
enum FullSessionRoutes: RouteDefinition {
    static let session = Resource(
        "session", new: Admin.SessionsController.new, create: Admin.SessionsController.create,
        show: Admin.SessionsController.show, edit: Admin.SessionsController.edit,
        update: Admin.SessionsController.update, destroy: Admin.SessionsController.destroy)

    static var body: some RouteContent { session }
}

/// `show` registered before `new`.
private enum ShowBeforeNewRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(param: "slug", show: Admin.PostsController.show)
        Resources(new: Admin.PostsController.new)
    }
}

/// No `new` and no member action.
private enum IndexCreateRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(index: Admin.PostsController.index, create: Admin.PostsController.create)
    }
}

private enum ThingRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(before: Note("A")) {
            Resources(update: Admin.ThingsController.update, destroy: Admin.ThingsController.destroy)
        }
    }
}

/// `new` and an `Int` param: `"new"` cannot parse, so the alias is a 404.
private enum TypedEditRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(before: Note("A")) {
            Resources(new: Admin.ThingsController.new, edit: Admin.ThingsController.edit)
        }
    }
}

/// A filter that reads the member parameter, with `new` and `edit`.
private enum ParameterProbeRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(before: NoteParameter("slug")) {
            Resources(
                param: "slug", new: Admin.PostsController.new, edit: Admin.PostsController.edit)
        }
    }
}

/// `new` but no `edit`: no alias.
private enum NewWithoutEditRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(param: "slug", new: Admin.PostsController.new, show: Admin.PostsController.show)
    }
}

private enum RefusedRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(before: Refuse()) {
            Resources(create: Admin.PostsController.create)
        }
    }
}

/// Boots an app with `routes`, a fresh ``RouteLog`` and the form-token page
/// (``addFormTokenPage(to:)``).
func withAdminRoutes<R: RouteDefinition>(
    _ routes: R.Type, _ test: (Application, RouteLog) async throws -> Void
) async throws {
    let log = RouteLog()
    try await withApp(configure: { app in
        app.storage[AdminLogKey.self] = log
        addFormTokenPage(to: app)
        try app.cumulus.secrets.configure()
        try app.cumulus.routes(routes)
    }) { app in
        try await test(app, log)
    }
}

// MARK: Tests

@Suite("CRUD routes")
struct CRUDRoutesTests {
    @Test("the admin table registers exactly the expected rows")
    func theAdminTableRegistersTheExpectedRows() async throws {
        try await withAdminRoutes(AdminRoutes.self) { app, _ in
            let rows = app.cumulus.routeTable.map { entry in
                "\(entry.method.rawValue) \(entry.path) \(entry.controller) \(entry.action ?? "-")"
                    + " \(entry.filters.joined(separator: ",")) \(entry.parameter ?? "-")"
            }
            #expect(
                rows == [
                    "GET /admin DashboardController - Note,Note -",
                    "GET /admin/posts PostsController index Note,Note -",
                    "GET /admin/posts/new PostsController new Note,Note -",
                    "POST /admin/posts PostsController create Note,Note -",
                    "GET /admin/posts/:slug PostsController show Note,Note String",
                    "GET /admin/posts/:slug/edit PostsController edit Note,Note String",
                    "PATCH /admin/posts/:slug PostsController update Note,Note String",
                    "PUT /admin/posts/:slug PostsController update Note,Note String",
                    "DELETE /admin/posts/:slug PostsController destroy Note,Note String",
                    "GET /admin/session/new SessionsController new Note -",
                    "POST /admin/session SessionsController create Note -",
                    "DELETE /admin/session SessionsController destroy Note -",
                ])
            // The `_method` handler and the `new/edit` alias (ADR 0037) are
            // served but are not rows.
            let served = app.routes.all.map(\.description)
            #expect(served.contains("POST /admin/posts/:slug"))
            #expect(served.contains("GET /admin/posts/new/edit"))
            #expect(served.count == rows.count + 2)
        }
    }

    @Test(
        "each verb reaches its action behind its filters",
        arguments: [
            (HTTPMethod.GET, "/admin", "dashboard", HTTPStatus.ok, ["A", "B"]),
            (.GET, "/admin/posts", "index", .ok, ["A", "B"]),
            (.GET, "/admin/posts/new", "new", .ok, ["A", "B"]),
            (.POST, "/admin/posts", "create", .seeOther, ["A", "B"]),
            (.GET, "/admin/posts/x", "show x", .ok, ["A", "B"]),
            (.GET, "/admin/posts/x/edit", "edit x", .ok, ["A", "B"]),
            (.PATCH, "/admin/posts/x", "update x", .seeOther, ["A", "B"]),
            (.PUT, "/admin/posts/x", "update x", .seeOther, ["A", "B"]),
            (.DELETE, "/admin/posts/x", "destroy x", .seeOther, ["A", "B"]),
            (.GET, "/admin/session/new", "new", .ok, ["A"]),
            (.POST, "/admin/session", "create", .seeOther, ["A"]),
            (.DELETE, "/admin/session", "destroy", .seeOther, ["A"]),
        ])
    func eachVerbReachesItsAction(
        method: HTTPMethod, path: String, action: String, status: HTTPStatus, filters: [String]
    ) async throws {
        try await withAdminRoutes(AdminRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                method, path, headers: browser.headers,
                afterResponse: { response in #expect(response.status == status) })
            #expect(log.all == filters + [action])
        }
    }

    @Test(
        "a singular resource serves all six actions",
        arguments: [
            (HTTPMethod.GET, "/session/new", "new"),
            (.POST, "/session", "create"),
            (.GET, "/session", "show"),
            (.GET, "/session/edit", "edit"),
            (.PATCH, "/session", "update"),
            (.PUT, "/session", "update"),
            (.DELETE, "/session", "destroy"),
        ])
    func aSingularResourceServesAllSixActions(method: HTTPMethod, path: String, action: String) async throws {
        try await withAdminRoutes(FullSessionRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(method, path, headers: browser.headers)
            #expect(log.all == [action])
            #expect(
                app.cumulus.routeTable.map { "\($0.method.rawValue) \($0.path) \($0.action ?? "-")" } == [
                    "GET /session/new new", "POST /session create", "GET /session show",
                    "GET /session/edit edit", "PATCH /session update", "PUT /session update",
                    "DELETE /session destroy",
                ])
            // `create` and the override share one handler.
            #expect(app.routes.all.count == 7)
        }
    }

    @Test("new outranks the param")
    func newOutranksTheParam() async throws {
        try await withAdminRoutes(AdminRoutes.self) { app, log in
            try await app.testing().test(
                .GET, "/admin/posts/new",
                afterResponse: { response in #expect(response.body.string == "new") })
            #expect(log.all == ["A", "B", "new"])
        }
    }

    @Test("new outranks the param even when show is registered first")
    func newOutranksTheParamWhateverTheOrder() async throws {
        try await withAdminRoutes(ShowBeforeNewRoutes.self) { app, log in
            #expect(app.cumulus.routeTable.map(\.path) == ["/posts/:slug", "/posts/new"])
            try await app.testing().test(
                .GET, "/posts/new", afterResponse: { response in #expect(response.body.string == "new") })
            try await app.testing().test(
                .GET, "/posts/newer",
                afterResponse: { response in #expect(response.body.string == "show newer") })
            #expect(log.all == ["new", "show newer"])
        }
    }

    @Test("a slug of new loses only its show page")
    func aSlugOfNewLosesOnlyItsShowPage() async throws {
        try await withAdminRoutes(AdminRoutes.self) { app, log in
            // ADR 0037: `new` and `edit` together serve `/new/edit` as `edit("new")`.
            try await app.testing().test(
                .GET, "/admin/posts/new/edit",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == "edit new")
                })
            #expect(log.all == ["A", "B", "edit new"])
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.DELETE, "/admin/posts/new", headers: browser.headers)
            #expect(log.all == ["A", "B", "edit new", "A", "B", "destroy new"])
        }
    }

    @Test("the new/edit alias also serves a table with no namespace")
    func theAliasServesAPlainTable() async throws {
        try await withAdminRoutes(PlainAdminRoutes.self) { app, log in
            try await app.testing().test(
                .GET, "/posts/new/edit",
                afterResponse: { response in #expect(response.body.string == "edit new") })
            #expect(log.all == ["edit new"])
        }
    }

    @Test("the new/edit alias sets the member parameter, as :param/edit does")
    func theAliasSetsTheMemberParameter() async throws {
        try await withAdminRoutes(ParameterProbeRoutes.self) { app, log in
            try await app.testing().test(
                .GET, "/posts/hello/edit",
                afterResponse: { response in #expect(response.body.string == "edit hello") })
            try await app.testing().test(
                .GET, "/posts/new/edit",
                afterResponse: { response in #expect(response.body.string == "edit new") })
            #expect(log.all == ["param hello", "edit hello", "param new", "edit new"])
        }
    }

    @Test("there is no alias without new")
    func noAliasWithoutNew() async throws {
        try await withAdminRoutes(DeepRoutes.self) { app, log in
            // Through `:slug`, as before.
            try await app.testing().test(
                .GET, "/admin/blog/posts/new/edit",
                afterResponse: { response in #expect(response.body.string == "edit new") })
            #expect(log.all == ["edit new"])
            #expect(!app.routes.all.map(\.description).contains("GET /admin/blog/posts/new/edit"))
        }
    }

    @Test("there is no alias without edit")
    func noAliasWithoutEdit() async throws {
        try await withAdminRoutes(NewWithoutEditRoutes.self) { app, log in
            try await app.testing().test(
                .GET, "/posts/new/edit",
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all.isEmpty)
            #expect(app.routes.all.count == 2)
        }
    }

    @Test("a param type that cannot parse new makes the alias a 404 before any filter")
    func aTypedParamMakesTheAliasA404() async throws {
        try await withAdminRoutes(TypedEditRoutes.self) { app, log in
            try await app.testing().test(
                .GET, "/things/new/edit",
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all.isEmpty)
            try await app.testing().test(
                .GET, "/things/7/edit",
                afterResponse: { response in #expect(response.body.string == "edit 7") })
            #expect(log.all == ["A", "edit 7"])
            try await app.testing().test(
                .GET, "/things/new",
                afterResponse: { response in #expect(response.body.string == "new") })
            #expect(log.all == ["A", "edit 7", "A", "new"])
        }
    }

    @Test("editPath(\"new\") builds the aliased path")
    func editPathOfNew() {
        #expect(AdminRoutes.posts.editPath("new").description == "/admin/posts/new/edit")
        #expect(PlainAdminRoutes.posts.editPath("new").description == "/posts/new/edit")
    }

    @Test(
        "an action that is not declared is a 404",
        arguments: [
            (HTTPMethod.GET, "/posts/new"), (.GET, "/posts/x"), (.PATCH, "/posts/x"), (.PUT, "/posts/x"),
            (.DELETE, "/posts/x"), (.POST, "/posts/x"),
        ])
    func anAbsentActionIsA404(method: HTTPMethod, path: String) async throws {
        try await withAdminRoutes(IndexCreateRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                method, path, headers: browser.headers,
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all.isEmpty)
        }
    }

    @Test("a namespace moves the resource and leaves nothing behind")
    func aNamespaceMovesTheResource() async throws {
        try await withAdminRoutes(PlainAdminRoutes.self) { app, _ in
            try await app.testing().test(
                .GET, "/posts", afterResponse: { response in #expect(response.status == .ok) })
            try await app.testing().test(
                .GET, "/admin/posts", afterResponse: { response in #expect(response.status == .notFound) })
        }
        try await withAdminRoutes(AdminRoutes.self) { app, _ in
            try await app.testing().test(
                .GET, "/posts", afterResponse: { response in #expect(response.status == .notFound) })
        }
    }

    @Test(
        "a namespace can have two segments",
        arguments: [
            ("/admin/blog", "dashboard"), ("/admin/blog/posts/x/edit", "edit x"),
            ("/admin/blog/session", "show"),
        ])
    func aNamespaceCanHaveTwoSegments(path: String, body: String) async throws {
        try await withAdminRoutes(DeepRoutes.self) { app, _ in
            try await app.testing().test(
                .GET, path, afterResponse: { response in #expect(response.body.string == body) })
        }
    }

    @Test("a throwing filter stops create")
    func aThrowingFilterStopsCreate() async throws {
        try await withAdminRoutes(RefusedRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/posts", headers: browser.headers,
                afterResponse: { response in #expect(response.status == .forbidden) })
            #expect(log.all == ["Refuse"])
        }
    }

    @Test("a write action's param is parsed, and a bad one is a 404 with no filter")
    func aWriteActionsParamIsTyped() async throws {
        try await withAdminRoutes(ThingRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .PATCH, "/things/abc", headers: browser.headers,
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all.isEmpty)
            try await app.testing().test(.PATCH, "/things/7", headers: browser.headers)
            #expect(log.all == ["A", "update 7"])
        }
    }

    @Test("HEAD reaches a new GET route")
    func headReachesANewGETRoute() async throws {
        try await withAdminRoutes(AdminRoutes.self) { app, _ in
            try await app.testing().test(
                .HEAD, "/admin/posts/new", afterResponse: { response in #expect(response.status == .ok) })
            try await app.testing().test(
                .HEAD, "/admin/posts/new/edit",
                afterResponse: { response in #expect(response.status == .ok) })
        }
    }
}

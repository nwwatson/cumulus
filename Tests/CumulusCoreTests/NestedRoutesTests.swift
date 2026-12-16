import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs
//
// Concrete return types only: `some` over a test type hangs Swift 6.2.4 on
// Linux (#194).

/// The `Int`-keyed parent of the post versions.
struct DraftsController: Controller {
    func show(_ req: Request, id: Int) async throws -> String {
        req.adminLog("show \(id)")
        return "show \(id)"
    }
}

/// Prose's `Admin::PostVersionsController` (#397).
struct PostVersionsController: Controller {
    func index(_ req: Request, draftID: Int) async throws -> String {
        req.adminLog("index \(draftID)")
        return "index \(draftID)"
    }

    func create(_ req: Request, draftID: Int) async throws -> FormOutcome {
        req.adminLog("create \(draftID)")
        return .redirect(to: NestedRoutes.versions.path(draftID))
    }

    func show(_ req: Request, draftID: Int, id: Int) async throws -> String {
        req.adminLog("show \(draftID) \(id)")
        return "show \(draftID) \(id)"
    }

    func restore(_ req: Request, draftID: Int, id: Int) async throws -> FormOutcome {
        req.adminLog("restore \(draftID) \(id)")
        return .redirect(to: NestedRoutes.drafts.path(draftID))
    }
}

/// Prose's `LovesController` (#400): no love id in the URL.
struct LovesController: Controller {
    func create(_ req: Request, slug: String) async throws -> FormOutcome {
        req.adminLog("create \(slug)")
        return .redirect(to: NestedRoutes.posts.path(slug))
    }

    func destroy(_ req: Request, slug: String) async throws -> FormOutcome {
        req.adminLog("destroy \(slug)")
        return .redirect(to: NestedRoutes.posts.path(slug))
    }
}

/// Prose's `CommentsController` (#399).
struct CommentsController: Controller {
    func create(_ req: Request, slug: String) async throws -> FormOutcome {
        req.adminLog("create \(slug)")
        return .redirect(to: NestedRoutes.posts.path(slug))
    }

    func update(_ req: Request, slug: String, id: Int) async throws -> FormOutcome {
        req.adminLog("update \(slug) \(id)")
        return .redirect(to: NestedRoutes.posts.path(slug))
    }

    func destroy(_ req: Request, slug: String, id: Int) async throws -> FormOutcome {
        req.adminLog("destroy \(slug) \(id)")
        return .redirect(to: NestedRoutes.posts.path(slug))
    }
}

/// A singular resource under an `Int`-keyed parent, so its parent value can
/// fail to parse.
struct StarsController: Controller {
    func create(_ req: Request, draftID: Int) async throws -> FormOutcome {
        req.adminLog("star \(draftID)")
        return .redirect(to: NestedRoutes.drafts.path(draftID))
    }

    func destroy(_ req: Request, draftID: Int) async throws -> FormOutcome {
        req.adminLog("unstar \(draftID)")
        return .redirect(to: NestedRoutes.drafts.path(draftID))
    }
}

/// A show-only singular resource under an `Int`-keyed parent.
struct PostDashboardController: Controller {
    func show(_ req: Request, draftID: Int) async throws -> String {
        req.adminLog("dashboard \(draftID)")
        return "dashboard \(draftID)"
    }
}

/// A singular resource with all three actions.
struct BookmarksController: Controller {
    func create(_ req: Request, slug: String) async throws -> FormOutcome {
        req.adminLog("bookmark \(slug)")
        return .redirect(to: NestedRoutes.posts.path(slug))
    }

    func show(_ req: Request, slug: String) async throws -> String {
        req.adminLog("bookmarked \(slug)")
        return "bookmarked \(slug)"
    }

    func destroy(_ req: Request, slug: String) async throws -> FormOutcome {
        req.adminLog("unbookmark \(slug)")
        return .redirect(to: NestedRoutes.posts.path(slug))
    }
}

// MARK: Tables

/// The shape of Prose's loves, comments and post versions (ADR 0064).
enum NestedRoutes: RouteDefinition {
    static let admin = Namespace("admin")
    static let posts = Resources(param: "slug", show: PostsController.show)
    static let love = NestedResource(
        "love", under: posts, create: LovesController.create, destroy: LovesController.destroy)
    static let comments = NestedResources(
        under: posts, param: "id", create: CommentsController.create,
        update: CommentsController.update, destroy: CommentsController.destroy)
    static let drafts = Resources(in: admin, show: DraftsController.show)
    static let versions = NestedResources(
        under: drafts, param: "version_id", index: PostVersionsController.index,
        create: PostVersionsController.create, show: PostVersionsController.show)
    static let restoreVersion = NestedMember(
        of: versions, post: "restore", PostVersionsController.restore)

    static var body: some RouteContent {
        CumulusCore.Group(before: Note("A")) {
            posts
            love
            comments
            drafts
            versions
            restoreVersion
        }
    }
}

private enum SkippedNestedRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(formToken: .skip) {
            NestedRoutes.love
            NestedRoutes.restoreVersion
        }
    }
}

/// The review's edge cases: one-action singular resources, an `Int` parent,
/// and a `/` in a singular name and in a member segment.
private enum EdgeNestedRoutes: RouteDefinition {
    static let unlove = NestedResource("love", under: NestedRoutes.posts, destroy: LovesController.destroy)
    static let like = NestedResource("like", under: NestedRoutes.posts, create: LovesController.create)
    static let star = NestedResource(
        "my/star", under: NestedRoutes.drafts, create: StarsController.create,
        destroy: StarsController.destroy)
    static let restoreNow = NestedMember(
        of: NestedRoutes.versions, post: "restore/now", PostVersionsController.restore)

    static var body: some RouteContent {
        unlove
        like
        star
        restoreNow
    }
}

private enum SingularShowRoutes: RouteDefinition {
    static let dashboard = NestedResource(
        "dashboard", under: NestedRoutes.drafts, show: PostDashboardController.show)
    static let bookmark = NestedResource(
        "bookmark", under: NestedRoutes.posts, create: BookmarksController.create,
        show: BookmarksController.show, destroy: BookmarksController.destroy)

    static var body: some RouteContent {
        CumulusCore.Group(before: Note("A")) {
            dashboard
            bookmark
        }
    }
}

private enum RepeatedShowRoutes: RouteDefinition {
    static let versions = NestedResources(
        under: NestedRoutes.drafts, param: "id", show: PostVersionsController.show)

    static var body: some RouteContent { versions }
}

private enum RepeatedUpdateRoutes: RouteDefinition {
    static let versions = NestedResources(
        under: NestedRoutes.drafts, param: "id", update: PostVersionsController.restore)

    static var body: some RouteContent { versions }
}

/// The member listed without its parent, so its own route is the one refused.
private enum RepeatedMemberRoutes: RouteDefinition {
    static let restore = NestedMember(
        of: RepeatedShowRoutes.versions, post: "restore", PostVersionsController.restore)

    static var body: some RouteContent { restore }
}

// MARK: Tests

@Suite("NestedResource, NestedMember and nested index/show/update (ADR 0064)")
struct NestedRoutesTests {
    @Test("the table lists every new route by role, the nested member by its declaration")
    func routeTableRows() async throws {
        try await withAdminRoutes(NestedRoutes.self) { app, _ in
            let rows = app.cumulus.routeTable.map { entry in
                "\(entry.method.rawValue) \(entry.path) \(entry.controller) \(entry.action ?? "-")"
                    + " \(entry.parameter ?? "-") \(entry.checksFormToken)"
            }
            #expect(
                rows == [
                    "GET /posts/:slug PostsController show String false",
                    "POST /posts/:slug/love LovesController create String true",
                    "DELETE /posts/:slug/love LovesController destroy String true",
                    "POST /posts/:slug/comments CommentsController create String true",
                    "PATCH /posts/:slug/comments/:id CommentsController update String, Int true",
                    "PUT /posts/:slug/comments/:id CommentsController update String, Int true",
                    "DELETE /posts/:slug/comments/:id CommentsController destroy String, Int true",
                    "GET /admin/drafts/:id DraftsController show Int false",
                    "GET /admin/drafts/:id/post_versions PostVersionsController index Int false",
                    "POST /admin/drafts/:id/post_versions PostVersionsController create Int true",
                    "GET /admin/drafts/:id/post_versions/:version_id PostVersionsController show Int, Int false",
                    "POST /admin/drafts/:id/post_versions/:version_id/restore PostVersionsController - Int, Int true",
                ])
            // The `_method` handler for update and destroy is served once, not listed.
            #expect(
                app.routes.all.map(\.description).filter { $0 == "POST /posts/:slug/comments/:id" }.count == 1
            )
            #expect(!rows.contains { $0.hasPrefix("POST /posts/:slug/comments/:id ") })
        }
    }

    @Test(
        "the nested update checks the form token, then reaches the action",
        arguments: [
            (HTTPMethod.PATCH, nil as String?),
            (.PUT, nil),
            (.POST, "_method=patch"),
            (.POST, "_method=put"),
        ])
    func nestedUpdateChecksFormToken(method: HTTPMethod, body: String?) async throws {
        try await withAdminRoutes(NestedRoutes.self) { app, log in
            let contentType = body == nil ? nil : "application/x-www-form-urlencoded"
            var bare = HTTPHeaders()
            if let contentType { bare.replaceOrAdd(name: .contentType, value: contentType) }
            try await app.testing().test(
                method, "/posts/first/comments/9", headers: bare,
                body: body.map { ByteBuffer(string: $0) },
                afterResponse: { response in #expect(response.status == .unprocessableEntity) })
            #expect(log.all.isEmpty)

            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                method, "/posts/first/comments/9",
                headers: formTokenHeaders(browser, contentType: contentType),
                body: body.map { ByteBuffer(string: $0) },
                afterResponse: { response in
                    #expect(response.status == .seeOther)
                    #expect(response.headers.first(name: .location) == "/posts/first")
                })
            #expect(log.all == ["A", "update first 9"])
        }
    }

    @Test("a browser form reaches the nested destroy through _method=delete; a plain POST is a 404")
    func methodOverrideReachesNestedDestroy() async throws {
        try await withAdminRoutes(NestedRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/posts/first/comments/9", headers: browser.headers,
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all.isEmpty)
            try await app.testing().test(
                .POST, "/posts/first/comments/9",
                headers: formTokenHeaders(browser, contentType: "application/x-www-form-urlencoded"),
                body: ByteBuffer(string: "_method=delete"),
                afterResponse: { response in #expect(response.status == .seeOther) })
            #expect(log.all == ["A", "destroy first 9"])
        }
    }

    @Test("a singular nested resource serves POST and DELETE behind the token, and has a path")
    func nestedSingularRoutesAndPath() async throws {
        #expect(NestedRoutes.love.path("first").description == "/posts/first/love")
        #expect(NestedRoutes.love.path("a b/c").description == "/posts/a%20b%2Fc/love")
        try await withAdminRoutes(NestedRoutes.self) { app, log in
            for method in [HTTPMethod.POST, .DELETE] {
                try await app.testing().test(
                    method, "/posts/first/love",
                    afterResponse: { response in #expect(response.status == .unprocessableEntity) })
            }
            #expect(log.all.isEmpty)

            let browser = try await formTokenBrowser(app.testing())
            let form = formTokenHeaders(browser, contentType: "application/x-www-form-urlencoded")
            try await app.testing().test(
                .POST, "/posts/first/love", headers: browser.headers,
                afterResponse: { response in
                    #expect(response.status == .seeOther)
                    #expect(response.headers.first(name: .location) == "/posts/first")
                })
            #expect(log.all == ["A", "create first"])
            try await app.testing().test(
                .DELETE, "/posts/first/love", headers: browser.headers,
                afterResponse: { response in #expect(response.status == .seeOther) })
            #expect(log.all == ["A", "create first", "A", "destroy first"])
            try await app.testing().test(
                .POST, "/posts/first/love", headers: form, body: ByteBuffer(string: "_method=delete"),
                afterResponse: { response in #expect(response.status == .seeOther) })
            #expect(log.all == ["A", "create first", "A", "destroy first", "A", "destroy first"])
            try await app.testing().test(
                .POST, "/posts/first/love", headers: form, body: ByteBuffer(string: "_method=patch"),
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all == ["A", "create first", "A", "destroy first", "A", "destroy first"])
        }
    }

    @Test("the nested index and show are reachable without a token")
    func nestedIndexAndShowAreReachable() async throws {
        try await withAdminRoutes(NestedRoutes.self) { app, log in
            try await app.testing().test(
                .GET, "/admin/drafts/4/post_versions",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == "index 4")
                })
            #expect(log.all == ["A", "index 4"])
            try await app.testing().test(
                .GET, "/admin/drafts/4/post_versions/7",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == "show 4 7")
                })
            #expect(log.all == ["A", "index 4", "A", "show 4 7"])
        }
    }

    @Test("a member under a nested resource parses both values")
    func memberUnderNestedParsesBothParams() async throws {
        #expect(
            NestedRoutes.restoreVersion.path(4, 7).description == "/admin/drafts/4/post_versions/7/restore")
        try await withAdminRoutes(NestedRoutes.self) { app, log in
            try await app.testing().test(
                .POST, "/admin/drafts/4/post_versions/7/restore",
                afterResponse: { response in #expect(response.status == .unprocessableEntity) })
            #expect(log.all.isEmpty)

            let browser = try await formTokenBrowser(app.testing())
            for path in [
                "/admin/drafts/x/post_versions/7/restore", "/admin/drafts/4/post_versions/x/restore",
            ] {
                try await app.testing().test(
                    .POST, path, headers: browser.headers,
                    afterResponse: { response in #expect(response.status == .notFound) })
            }
            #expect(log.all.isEmpty)
            try await app.testing().test(
                .POST, "/admin/drafts/4/post_versions/7/restore", headers: browser.headers,
                afterResponse: { response in
                    #expect(response.status == .seeOther)
                    #expect(response.headers.first(name: .location) == "/admin/drafts/4")
                })
            #expect(log.all == ["A", "restore 4 7"])
        }
    }

    @Test(
        "a value that does not parse is a 404 before any filter",
        arguments: [
            (HTTPMethod.GET, "/admin/drafts/x/post_versions"),
            (.GET, "/admin/drafts/x/post_versions/7"),
            (.GET, "/admin/drafts/4/post_versions/x"),
            (.PATCH, "/posts/first/comments/x"),
        ])
    func unparseableValueIs404(method: HTTPMethod, path: String) async throws {
        try await withAdminRoutes(NestedRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                method, path, headers: browser.headers,
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all.isEmpty)
        }
    }

    @Test("a destroy-only singular resource still takes _method=delete; a create-only one has no destroy")
    func oneActionNestedResource() async throws {
        try await withAdminRoutes(EdgeNestedRoutes.self) { app, log in
            let rows = app.cumulus.routeTable.map { "\($0.method.rawValue) \($0.path) \($0.action ?? "-")" }
            #expect(
                rows.filter { $0.contains("/love") || $0.contains("/like") } == [
                    "DELETE /posts/:slug/love destroy",
                    "POST /posts/:slug/like create",
                ])

            try await app.testing().test(
                .POST, "/posts/first/love",
                headers: ["Content-Type": "application/x-www-form-urlencoded"],
                body: ByteBuffer(string: "_method=delete"),
                afterResponse: { response in #expect(response.status == .unprocessableEntity) })
            #expect(log.all.isEmpty)

            let browser = try await formTokenBrowser(app.testing())
            let form = formTokenHeaders(browser, contentType: "application/x-www-form-urlencoded")
            // Destroy-only: a plain POST has no create to reach.
            try await app.testing().test(
                .POST, "/posts/first/love", headers: browser.headers,
                afterResponse: { response in #expect(response.status == .notFound) })
            try await app.testing().test(
                .POST, "/posts/first/love", headers: form, body: ByteBuffer(string: "_method=delete"),
                afterResponse: { response in #expect(response.status == .seeOther) })
            #expect(log.all == ["destroy first"])

            // Create-only: neither DELETE nor _method=delete reaches anything.
            try await app.testing().test(
                .DELETE, "/posts/first/like", headers: browser.headers,
                afterResponse: { response in #expect(response.status == .notFound) })
            try await app.testing().test(
                .POST, "/posts/first/like", headers: form, body: ByteBuffer(string: "_method=delete"),
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all == ["destroy first"])
            try await app.testing().test(
                .POST, "/posts/first/like", headers: browser.headers,
                afterResponse: { response in #expect(response.status == .seeOther) })
            #expect(log.all == ["destroy first", "create first"])
        }
    }

    @Test(
        "a singular resource's parent value that does not parse is a 404 before any filter",
        arguments: [HTTPMethod.POST, .DELETE])
    func nestedSingularParentValueIs404(method: HTTPMethod) async throws {
        try await withAdminRoutes(EdgeNestedRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                method, "/admin/drafts/x/my/star", headers: browser.headers,
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all.isEmpty)
            try await app.testing().test(
                method, "/admin/drafts/4/my/star", headers: browser.headers,
                afterResponse: { response in #expect(response.status == .seeOther) })
            #expect(log.all == [method == .POST ? "star 4" : "unstar 4"])
        }
    }

    @Test("a show-only singular resource serves GET with the parent's value, and has a path")
    func nestedSingularShowAlone() async throws {
        #expect(SingularShowRoutes.dashboard.path(4).description == "/admin/drafts/4/dashboard")
        try await withAdminRoutes(SingularShowRoutes.self) { app, log in
            try await app.testing().test(
                .GET, "/admin/drafts/4/dashboard",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == "dashboard 4")
                })
            #expect(log.all == ["A", "dashboard 4"])
            try await app.testing().test(
                .GET, "/admin/drafts/x/dashboard",
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all == ["A", "dashboard 4"])

            let browser = try await formTokenBrowser(app.testing())
            for method in [HTTPMethod.POST, .DELETE] {
                try await app.testing().test(
                    method, "/admin/drafts/4/dashboard", headers: browser.headers,
                    afterResponse: { response in #expect(response.status == .notFound) })
            }
            try await app.testing().test(
                .POST, "/admin/drafts/4/dashboard",
                headers: formTokenHeaders(browser, contentType: "application/x-www-form-urlencoded"),
                body: ByteBuffer(string: "_method=delete"),
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all == ["A", "dashboard 4"])
            #expect(
                app.routes.all.map(\.description).filter { $0.hasSuffix("/dashboard") }
                    == ["GET /admin/drafts/:id/dashboard"])
        }
    }

    @Test("the table lists show between create and destroy, and it checks no form token")
    func nestedSingularShowRows() async throws {
        try await withAdminRoutes(SingularShowRoutes.self) { app, _ in
            let rows = app.cumulus.routeTable.map { entry in
                "\(entry.method.rawValue) \(entry.path) \(entry.controller) \(entry.action ?? "-")"
                    + " \(entry.parameter ?? "-") \(entry.checksFormToken)"
            }
            #expect(
                rows == [
                    "GET /admin/drafts/:id/dashboard PostDashboardController show Int false",
                    "POST /posts/:slug/bookmark BookmarksController create String true",
                    "GET /posts/:slug/bookmark BookmarksController show String false",
                    "DELETE /posts/:slug/bookmark BookmarksController destroy String true",
                ])
        }
    }

    @Test("show combines with create and destroy")
    func nestedSingularShowWithWrites() async throws {
        #expect(SingularShowRoutes.bookmark.path("a b").description == "/posts/a%20b/bookmark")
        try await withAdminRoutes(SingularShowRoutes.self) { app, log in
            try await app.testing().test(
                .GET, "/posts/first/bookmark",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == "bookmarked first")
                })

            let browser = try await formTokenBrowser(app.testing())
            for method in [HTTPMethod.POST, .DELETE] {
                try await app.testing().test(
                    method, "/posts/first/bookmark", headers: browser.headers,
                    afterResponse: { response in #expect(response.status == .seeOther) })
            }
            try await app.testing().test(
                .POST, "/posts/first/bookmark",
                headers: formTokenHeaders(browser, contentType: "application/x-www-form-urlencoded"),
                body: ByteBuffer(string: "_method=delete"),
                afterResponse: { response in #expect(response.status == .seeOther) })
            #expect(
                log.all == [
                    "A", "bookmarked first", "A", "bookmark first", "A", "unbookmark first", "A",
                    "unbookmark first",
                ])
        }
    }

    @Test("a / in a singular name or a member segment makes more than one literal segment")
    func slashInNameAndSegment() async throws {
        #expect(EdgeNestedRoutes.star.path(4).description == "/admin/drafts/4/my/star")
        #expect(
            EdgeNestedRoutes.restoreNow.path(4, 7).description
                == "/admin/drafts/4/post_versions/7/restore/now")
        try await withAdminRoutes(EdgeNestedRoutes.self) { app, log in
            let paths = app.cumulus.routeTable.map { "\($0.method.rawValue) \($0.path)" }
            #expect(paths.contains("POST /admin/drafts/:id/my/star"))
            #expect(paths.contains("POST /admin/drafts/:id/post_versions/:version_id/restore/now"))
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/admin/drafts/4/post_versions/7/restore/now", headers: browser.headers,
                afterResponse: { response in #expect(response.status == .seeOther) })
            #expect(log.all == ["restore 4 7"])
        }
    }

    @Test("a repeated placeholder is refused at boot for nested show, update and a nested member")
    func duplicatePlaceholderRefusedForNestedMember() async throws {
        try await expectRefused(RepeatedShowRoutes.self, path: "/admin/drafts/:id/post_versions/:id")
        try await expectRefused(RepeatedUpdateRoutes.self, path: "/admin/drafts/:id/post_versions/:id")
        try await expectRefused(
            RepeatedMemberRoutes.self, path: "/admin/drafts/:id/post_versions/:id/restore")
    }

    /// Boot refuses `routes` with ``RouteError/duplicatePlaceholder(path:name:file:line:)``
    /// for `:id` at `path`, and registers nothing.
    private func expectRefused<R: RouteDefinition>(
        _ routes: R.Type, path expectedPath: String, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            #expect(sourceLocation: sourceLocation) {
                try app.cumulus.routes(routes)
            } throws: { error in
                guard case .duplicatePlaceholder(let path, "id", let file, _) = error as? RouteError else {
                    return false
                }
                return path == expectedPath && file.hasSuffix("NestedRoutesTests.swift")
            }
            #expect(app.cumulus.routeTable.isEmpty, sourceLocation: sourceLocation)
            #expect(app.routes.all.isEmpty, sourceLocation: sourceLocation)
        }
    }

    @Test("under Group(formToken: .skip) the nested writes take no token")
    func skipTurnsTheCheckOff() async throws {
        try await withAdminRoutes(SkippedNestedRoutes.self) { app, log in
            try await app.testing().test(
                .POST, "/posts/first/love",
                afterResponse: { response in #expect(response.status == .seeOther) })
            try await app.testing().test(
                .POST, "/admin/drafts/4/post_versions/7/restore",
                afterResponse: { response in #expect(response.status == .seeOther) })
            #expect(log.all == ["create first", "restore 4 7"])
            #expect(app.cumulus.routeTable.allSatisfy { !$0.checksFormToken })
        }
    }

    @Test("an index-only nested resource annotates its type and has a collection path")
    func indexOnlyNeedsAnAnnotationAndHasACollectionPath() {
        let only: NestedResources<PostVersionsController, Int, Int> = NestedResources(
            under: NestedRoutes.drafts, param: "version_id", index: PostVersionsController.index)
        #expect(only.path(4).description == "/admin/drafts/4/post_versions")
    }

    @Test("path helpers build each path")
    func paths() {
        #expect(NestedRoutes.comments.path("first").description == "/posts/first/comments")
        #expect(NestedRoutes.comments.path("first", 9).description == "/posts/first/comments/9")
        #expect(NestedRoutes.versions.path(4).description == "/admin/drafts/4/post_versions")
        #expect(NestedRoutes.versions.path(4, 7).description == "/admin/drafts/4/post_versions/7")
    }
}

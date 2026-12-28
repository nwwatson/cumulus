import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// Reading is public, writing is not, and removing asks for more: ADR 0108.
private enum BlogRoutes: RouteDefinition {
    static let posts = Resources(
        param: "slug",
        index: Admin.PostsController.index, new: Admin.PostsController.new,
        create: Admin.PostsController.create, show: Admin.PostsController.show,
        edit: Admin.PostsController.edit, update: Admin.PostsController.update,
        destroy: Admin.PostsController.destroy
    )
    .before(Note("signed in"), Note("active"), except: .index, .show)
    .before(Note("admin"), only: .destroy)

    static var body: some RouteContent {
        CumulusCore.Group(before: Note("group")) { posts }
    }
}

/// One thing there is only one of: ADR 0116.
private enum SessionRoutes: RouteDefinition {
    static let session = Resource(
        "session", new: Admin.SessionsController.new, create: Admin.SessionsController.create,
        destroy: Admin.SessionsController.destroy
    )
    .before(Note("limit"), only: .create)
    .before(Note("known"), except: .new, .create)

    static var body: some RouteContent {
        CumulusCore.Group(before: Note("group")) { session }
    }
}

/// The filter refuses, so an action that runs anyway shows in the log.
private enum RefusingRoutes: RouteDefinition {
    static let posts = Resources(
        param: "slug",
        index: Admin.PostsController.index, new: Admin.PostsController.new,
        create: Admin.PostsController.create, show: Admin.PostsController.show,
        edit: Admin.PostsController.edit, update: Admin.PostsController.update,
        destroy: Admin.PostsController.destroy
    ).before(Refuse(), except: .index, .show)

    static var body: some RouteContent { posts }
}

@Suite("Filters on some actions (ADR 0108)")
struct ActionFilterTests {
    @Test("each action runs the group's filters, then its own, in the order written")
    func filtersPerAction() async throws {
        try await withAdminRoutes(BlogRoutes.self) { app, log in
            #expect(BlogRoutes.posts.newPath().description == "/posts/new")
            let tester = try app.testing()
            let headers = formTokenHeaders(try await formTokenBrowser(tester), contentType: nil)
            let form = formTokenHeaders(
                try await formTokenBrowser(tester), contentType: "application/x-www-form-urlencoded")
            let signedIn = ["group", "signed in", "active"]
            for (method, path, body, expected) in [
                (.GET, "/posts", nil, ["group", "index"]),
                (.GET, "/posts/a", nil, ["group", "show a"]),
                (.GET, "/posts/new", nil, signedIn + ["new"]),
                (.GET, "/posts/a/edit", nil, signedIn + ["edit a"]),
                (.GET, "/posts/new/edit", nil, signedIn + ["edit new"]),
                (.POST, "/posts", "x=1", signedIn + ["create"]),
                (.PATCH, "/posts/a", nil, signedIn + ["update a"]),
                (.PUT, "/posts/a", nil, signedIn + ["update a"]),
                (.DELETE, "/posts/a", nil, signedIn + ["admin", "destroy a"]),
                (.POST, "/posts/a", "_method=patch", signedIn + ["update a"]),
                (.POST, "/posts/a", "_method=delete", signedIn + ["admin", "destroy a"]),
            ] as [(HTTPMethod, String, String?, [String])] {
                let before = log.all.count
                try await tester.test(
                    method, path, headers: body == nil ? headers : form,
                    body: body.map { ByteBuffer(string: $0) }
                ) { _ in }
                #expect(Array(log.all.dropFirst(before)) == expected, "\(method) \(path) \(body ?? "")")
            }
        }
    }

    @Test("a refusing filter stops every write, by any method, and no read")
    func refusesEveryWrite() async throws {
        try await withAdminRoutes(RefusingRoutes.self) { app, log in
            let tester = try app.testing()
            let form = formTokenHeaders(
                try await formTokenBrowser(tester), contentType: "application/x-www-form-urlencoded")
            for (method, path, body) in [
                (.GET, "/posts/new", ""), (.GET, "/posts/a/edit", ""), (.GET, "/posts/new/edit", ""),
                (.POST, "/posts", "x=1"), (.PATCH, "/posts/a", ""), (.PUT, "/posts/a", ""),
                (.DELETE, "/posts/a", ""), (.POST, "/posts/a", "_method=patch"),
                (.POST, "/posts/a", "_method=put"), (.POST, "/posts/a", "_method=delete"),
            ] as [(HTTPMethod, String, String)] {
                try await tester.test(method, path, headers: form, body: ByteBuffer(string: body)) {
                    response in
                    #expect(response.status == .forbidden, "\(method) \(path) \(body)")
                }
            }
            #expect(Set(log.all) == ["Refuse"])
            try await tester.test(.GET, "/posts/a") { #expect($0.status == .ok) }
        }
    }

    @Test("a Resource runs the group's filters, then each action's own")
    func filtersPerActionOfAResource() async throws {
        try await withAdminRoutes(SessionRoutes.self) { app, log in
            let tester = try app.testing()
            let form = formTokenHeaders(
                try await formTokenBrowser(tester), contentType: "application/x-www-form-urlencoded")
            for (method, path, body, expected) in [
                (.GET, "/session/new", "", ["group"]),
                (.POST, "/session", "x=1", ["group", "limit"]),
                (.DELETE, "/session", "", ["group", "known"]),
                (.POST, "/session", "_method=delete", ["group", "known"]),
            ] as [(HTTPMethod, String, String, [String])] {
                let before = log.all.count
                try await tester.test(method, path, headers: form, body: ByteBuffer(string: body)) { _ in }
                // The action's own note comes last.
                #expect(Array(log.all.dropFirst(before).dropLast()) == expected, "\(method) \(path) \(body)")
            }
            let counts = app.cumulus.routeTable.map { "\($0.action ?? "-") \($0.filters.count)" }
            #expect(counts == ["new 1", "create 2", "destroy 2"])
        }
    }

    @Test("the route table lists each row's own filters")
    func routeTableFilters() async throws {
        try await withAdminRoutes(BlogRoutes.self) { app, _ in
            let counts = app.cumulus.routeTable.map { "\($0.action ?? "-") \($0.filters.count)" }
            #expect(
                counts == [
                    "index 1", "new 3", "create 3", "show 1", "edit 3", "update 3", "update 3", "destroy 4",
                ])
        }
    }

    @Test("a path helper for a route nobody serves logs the declaration and still returns the path")
    func unservedPaths() {
        let messages = Mutex<[String]>([])
        let reads = Resources(
            index: Admin.PostsController.index, show: Admin.PostsController.show, file: "App/routes.swift",
            line: 12)
        let session = Resource("session", create: Admin.SessionsController.create)
        UnservedPath.$log.withValue({ message in messages.withLock { $0.append(message) } }) {
            #expect(reads.newPath().description == "/posts/new")
            #expect(reads.editPath("a").description == "/posts/a/edit")
            #expect(session.newPath().description == "/session/new")
            _ = reads.path()
            _ = reads.path("a")
            _ = session.path()
        }
        #expect(
            messages.withLock { Array($0.prefix(1)) } == [
                "PostsController has no new action in this Resources (declared at App/routes.swift:12); "
                    + "the link is a 404"
            ])
        #expect(messages.withLock { $0.count } == 3)
    }
}

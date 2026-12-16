import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Tables

private enum UpdateOnlyRoutes: RouteDefinition {
    static var body: some RouteContent { Resources(param: "slug", update: Admin.PostsController.update) }
}

private enum DestroyOnlyRoutes: RouteDefinition {
    static var body: some RouteContent { Resources(param: "slug", destroy: Admin.PostsController.destroy) }
}

private enum ShowOnlyRoutes: RouteDefinition {
    static var body: some RouteContent { Resources(param: "slug", show: Admin.PostsController.show) }
}

private enum SingularDestroyOnlyRoutes: RouteDefinition {
    static var body: some RouteContent { Resource("session", destroy: Admin.SessionsController.destroy) }
}

private enum RefusedRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(before: Refuse()) {
            Resources(param: "slug", destroy: Admin.PostsController.destroy)
        }
    }
}

private enum TypedRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(before: Note("A")) { Resources(destroy: Admin.ThingsController.destroy) }
    }
}

// MARK: Cases

/// One request and what must come of it. `runs` is the action's log entry,
/// nil when no filter and no action may run.
struct OverrideCase: Sendable, CustomTestStringConvertible {
    let name: String
    var method = HTTPMethod.POST
    var path = "/admin/posts/x"
    var contentType: String? = form
    var body: String? = nil
    let status: HTTPStatus
    var runs: String? = nil

    var testDescription: String { name }

    static let form = "application/x-www-form-urlencoded"
    static let multipart = "multipart/form-data; boundary=x"
}

private func send(_ request: OverrideCase, to app: Application) async throws {
    let browser = try await formTokenBrowser(app.testing())
    let headers = formTokenHeaders(browser, contentType: request.contentType)
    try await app.testing().test(
        request.method, request.path, headers: headers, body: request.body.map { ByteBuffer(string: $0) },
        afterResponse: { response in #expect(response.status == request.status) })
}

/// Posts a URL-encoded `body`, with a form token, and expects `status`.
private func post(_ path: String, _ body: String, to app: Application, expect status: HTTPStatus) async throws
{
    let browser = try await formTokenBrowser(app.testing())
    try await app.testing().test(
        .POST, path, headers: formTokenHeaders(browser, contentType: OverrideCase.form),
        body: ByteBuffer(string: body),
        afterResponse: { response in #expect(response.status == status) })
}

/// `_method` in a form body, read by the router (ADR 0027 decision 2).
@Suite("Method override")
struct MethodOverrideTests {
    static let cases: [OverrideCase] = [
        .init(name: "delete", body: "_method=delete", status: .seeOther, runs: "destroy x"),
        .init(name: "patch", body: "_method=patch", status: .seeOther, runs: "update x"),
        .init(name: "put", body: "_method=put", status: .seeOther, runs: "update x"),
        .init(name: "upper case", body: "_method=DELETE", status: .seeOther, runs: "destroy x"),
        .init(name: "among fields", body: "title=x&_method=patch", status: .seeOther, runs: "update x"),
        .init(
            name: "last wins", body: "_method=patch&_method=delete", status: .seeOther, runs: "destroy x"),
        .init(
            name: "charset parameter", contentType: "\(OverrideCase.form); charset=UTF-8",
            body: "_method=delete", status: .seeOther, runs: "destroy x"),
        .init(name: "no _method", body: "title=x", status: .notFound),
        .init(name: "no body", status: .notFound),
        .init(name: "no body and no content type", contentType: nil, status: .notFound),
        .init(name: "unknown: bogus", body: "_method=bogus", status: .badRequest),
        .init(name: "unknown: post", body: "_method=post", status: .badRequest),
        .init(name: "unknown: get", body: "_method=get", status: .badRequest),
        .init(name: "unknown: empty", body: "_method=", status: .badRequest),
        .init(name: "unknown: padded", body: "_method=+delete+", status: .badRequest),
        .init(name: "unreadable: bare", body: "_method", status: .badRequest),
        .init(name: "unreadable: array", body: "_method[]=delete", status: .badRequest),
        .init(name: "unreadable: bad escape", body: "%zz=", status: .badRequest),
        .init(
            name: "query string is ignored", path: "/admin/posts/x?_method=delete", body: "title=x",
            status: .notFound),
        .init(
            name: "JSON", contentType: "application/json", body: #"{"_method":"delete"}"#, status: .notFound),
        // `AdminRoutes` does not accept uploads, so a multipart `_method` is
        // never read there (#230 is fixed on upload routes only; see
        // `MultipartRequestTests.multipartMethodOverride`).
        .init(
            name: "multipart on a plain route", contentType: OverrideCase.multipart,
            body: "--x\r\nContent-Disposition: form-data; name=\"_method\"\r\n\r\ndelete\r\n--x--\r\n",
            status: .notFound),
        .init(name: "no content type", contentType: nil, body: "_method=delete", status: .notFound),
        .init(name: "wildcard: */*", contentType: "*/*", body: "_method=delete", status: .notFound),
        .init(
            name: "wildcard: application/*", contentType: "application/*", body: "_method=delete",
            status: .notFound),
        .init(
            name: "collection: no _method", path: "/admin/posts", body: "title=x", status: .seeOther,
            runs: "create"),
        .init(
            name: "collection: delete", path: "/admin/posts", body: "_method=delete", status: .notFound),
        .init(
            name: "collection: bogus", path: "/admin/posts", body: "_method=bogus", status: .badRequest),
        .init(
            name: "GET ignores it", method: .GET, path: "/admin/posts/x?_method=delete",
            body: "_method=delete", status: .ok, runs: "show x"),
        .init(
            name: "PATCH ignores it", method: .PATCH, body: "_method=delete", status: .seeOther,
            runs: "update x"),
        .init(
            name: "DELETE ignores it", method: .DELETE, body: "_method=bogus", status: .seeOther,
            runs: "destroy x"),
        .init(name: "POST /posts/new", path: "/admin/posts/new", body: "title=x", status: .notFound),
    ]

    @Test("a request reaches the action its _method names", arguments: cases)
    func reachesTheActionItsMethodNames(request: OverrideCase) async throws {
        try await withAdminRoutes(AdminRoutes.self) { app, log in
            try await send(request, to: app)
            #expect(log.all == (request.runs.map { ["A", "B", $0] } ?? []))
        }
    }

    @Test("the X-HTTP-Method-Override header is ignored")
    func theHeaderIsIgnored() async throws {
        try await withAdminRoutes(AdminRoutes.self) { app, log in
            var headers = formTokenHeaders(
                try await formTokenBrowser(app.testing()), contentType: OverrideCase.form)
            headers.add(name: "X-HTTP-Method-Override", value: "DELETE")
            try await app.testing().test(
                .POST, "/admin/posts/x",
                headers: headers,
                body: ByteBuffer(string: "title=x"),
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all.isEmpty)
        }
    }

    @Test("a known value whose action is not declared is a 404")
    func aKnownValueWithNoActionIsA404() async throws {
        try await withAdminRoutes(UpdateOnlyRoutes.self) { app, log in
            try await post("/posts/x", "_method=delete", to: app, expect: .notFound)
            try await post("/posts/x", "_method=patch", to: app, expect: .seeOther)
            #expect(log.all == ["update x"])
        }
        try await withAdminRoutes(DestroyOnlyRoutes.self) { app, log in
            try await post("/posts/x", "_method=patch", to: app, expect: .notFound)
            try await post("/posts/x", "_method=delete", to: app, expect: .seeOther)
            #expect(log.all == ["destroy x"])
        }
    }

    @Test("a resource with neither update nor destroy registers no POST member route")
    func noHandlerWithoutUpdateOrDestroy() async throws {
        try await withAdminRoutes(ShowOnlyRoutes.self) { app, _ in
            try await post("/posts/x", "_method=delete", to: app, expect: .notFound)
            #expect(app.routes.all.map(\.description) == ["GET /posts/:slug"])
        }
    }

    @Test(
        "a singular resource serves create and the override at one path",
        arguments: [
            ("email=a", HTTPStatus.seeOther, ["A", "create"]),
            ("_method=delete", .seeOther, ["A", "destroy"]),
            ("_method=patch", .notFound, []),
            ("_method=bogus", .badRequest, []),
        ])
    func singularSharesOnePath(body: String, status: HTTPStatus, log expected: [String]) async throws {
        try await withAdminRoutes(AdminRoutes.self) { app, log in
            try await post("/admin/session", body, to: app, expect: status)
            #expect(log.all == expected)
        }
    }

    @Test("a singular resource's _method=patch reaches update")
    func singularUpdate() async throws {
        try await withAdminRoutes(FullSessionRoutes.self) { app, log in
            try await post("/session", "_method=patch", to: app, expect: .seeOther)
            #expect(log.all == ["update"])
        }
    }

    @Test("a singular resource with only destroy takes POST for _method but lists no POST row")
    func singularDestroyOnly() async throws {
        try await withAdminRoutes(SingularDestroyOnlyRoutes.self) { app, log in
            try await post("/session", "email=a", to: app, expect: .notFound)
            try await post("/session", "_method=delete", to: app, expect: .seeOther)
            #expect(log.all == ["destroy"])
            #expect(app.cumulus.routeTable.map(\.method) == [.DELETE])
            #expect(app.routes.all.map(\.description) == ["DELETE /session", "POST /session"])
        }
    }

    @Test("an override runs exactly what the direct request runs")
    func anOverrideRunsWhatTheDirectRequestRuns() async throws {
        var direct: [String] = []
        try await withAdminRoutes(AdminRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.DELETE, "/admin/posts/x", headers: browser.headers)
            direct = log.all
        }
        try await withAdminRoutes(AdminRoutes.self) { app, log in
            try await post("/admin/posts/x", "_method=delete", to: app, expect: .seeOther)
            #expect(log.all == direct)
            #expect(direct == ["A", "B", "destroy x"])
        }
    }

    @Test("_method is read before the filters, and a filter still guards the chosen action")
    func methodIsReadBeforeTheFilters() async throws {
        try await withAdminRoutes(RefusedRoutes.self) { app, log in
            try await post("/posts/x", "_method=bogus", to: app, expect: .badRequest)
            try await post("/posts/x", "title=x", to: app, expect: .notFound)
            #expect(log.all.isEmpty)
            try await post("/posts/x", "_method=delete", to: app, expect: .forbidden)
            #expect(log.all == ["Refuse"])
        }
    }

    @Test("an unreadable body is req.form's typed 400, before any filter")
    func anUnreadableBodyIsTheTypedError() async throws {
        try await withAdminRoutes(AdminRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/admin/posts/x", headers: formTokenHeaders(browser, contentType: OverrideCase.form),
                body: ByteBuffer(string: "%zz="),
                afterResponse: { response in
                    #expect(response.status == .badRequest)
                    struct ErrorBody: Decodable { let reason: String }
                    let reason = try response.content.decode(ErrorBody.self).reason
                    #expect(reason == FormError.unreadable.reason)
                })
            #expect(log.all.isEmpty)
        }
    }

    @Test("an overridden member action checks its param before any filter")
    func anOverrideChecksTheParam() async throws {
        try await withAdminRoutes(TypedRoutes.self) { app, log in
            try await post("/things/abc", "_method=delete", to: app, expect: .notFound)
            #expect(log.all.isEmpty)
            try await post("/things/7", "_method=delete", to: app, expect: .seeOther)
            #expect(log.all == ["A", "destroy 7"])
        }
    }
}

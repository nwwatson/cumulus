import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs

/// A model with a field its Draft leaves out.
private struct User: CustomStringConvertible {
    /// What a form may set: no `role`.
    struct Draft: Decodable {
        var name: String
        var age: Int?
        var bio: String?
    }

    var name = ""
    var age: Int?
    var bio: String?
    var role = "reader"

    mutating func apply(_ draft: Draft) {
        name = draft.name
        age = draft.age
        bio = draft.bio
    }

    var description: String {
        "name=\(name) age=\(age.map(String.init) ?? "nil") bio=\(bio ?? "nil") role=\(role)"
    }
}

private struct UsersController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        req.adminLog("index")
        return "index"
    }

    func create(_ req: Request) async throws -> FormOutcome {
        req.adminLog("create")
        let draft = try req.form(User.Draft.self)
        var user = User()
        user.apply(draft)
        req.adminLog("saved \(user)")
        // A query, so the live tester's HTTP client, which follows
        // redirects, does not see a cycle back to `POST /users`.
        return .redirect(to: FormUserRoutes.users.path().query(["saved": "1"]))
    }
}

private enum FormUserRoutes: RouteDefinition {
    static let users = Resources(index: UsersController.index, create: UsersController.create)

    static var body: some RouteContent { users }
}

/// `update` reached straight through `PATCH` or `PUT`, not the `_method`
/// override.
private struct ProfilesController: Controller {
    func index(_ req: Request) async throws -> some AsyncResponseEncodable {
        req.adminLog("index")
        return "index"
    }

    func update(_ req: Request, id: Int) async throws -> FormOutcome {
        let draft = try req.form(User.Draft.self)
        req.adminLog("update \(id) name=\(draft.name.count) bytes")
        return .redirect(to: FormProfileRoutes.profiles.path().query(["saved": "1"]))
    }
}

private enum FormProfileRoutes: RouteDefinition {
    static let profiles = Resources(index: ProfilesController.index, update: ProfilesController.update)

    static var body: some RouteContent { profiles }
}

private let form = "application/x-www-form-urlencoded"

/// The `reason` in Vapor's JSON error body.
private func reason(of response: TestingHTTPResponse) throws -> String {
    struct ErrorBody: Decodable { let reason: String }
    return try response.content.decode(ErrorBody.self).reason
}

/// Posts `body` to `/users` with `contentType` and a form token.
private func postUsers(
    _ body: String, contentType: String? = form, to tester: any TestingApplicationTester,
    _ check: (TestingHTTPResponse) async throws -> Void
) async throws {
    let headers = formTokenHeaders(try await formTokenBrowser(tester), contentType: contentType)
    try await tester.test(
        .POST, "/users", headers: headers, body: ByteBuffer(string: body), afterResponse: check)
}

// MARK: Tests

/// `req.form` on a real request (ADR 0027 decision 3).
@Suite("req.form")
struct FormRequestTests {
    @Test("a URL-encoded body decodes into the Draft")
    func decodesTheDraft() async throws {
        try await withAdminRoutes(FormUserRoutes.self) { app, log in
            try await postUsers("name=Ada&age=36&bio=", to: app.testing()) { response in
                #expect(response.status == .seeOther)
            }
            #expect(log.all == ["create", "saved name=Ada age=36 bio=nil role=reader"])
        }
    }

    @Test("a field that is not on the Draft cannot reach the model")
    func anExtraFieldIsIgnored() async throws {
        try await withAdminRoutes(FormUserRoutes.self) { app, log in
            try await postUsers("name=Ada&role=admin", to: app.testing()) { response in
                #expect(response.status == .seeOther)
            }
            #expect(log.all == ["create", "saved name=Ada age=nil bio=nil role=reader"])
        }
    }

    /// `/users` does not accept uploads, so multipart is a 415 there like
    /// any other type (ADR 0069 decision 5); `MultipartRequestTests` covers
    /// upload routes.
    @Test(
        "any other content type, multipart on a plain route included, is a 415",
        arguments: [
            "multipart/form-data; boundary=x", "application/json", "*/*", "application/*", nil,
        ] as [String?])
    func otherContentTypesAre415(contentType: String?) async throws {
        try await withAdminRoutes(FormUserRoutes.self) { app, log in
            let body =
                switch contentType {
                case "application/json": #"{"name":"Ada"}"#
                case "*/*", "application/*": "name=Ada"
                case .some: "--x\r\nContent-Disposition: form-data; name=\"name\"\r\n\r\nAda\r\n--x--\r\n"
                case nil: "name=Ada"
                }
            try await postUsers(body, contentType: contentType, to: app.testing()) { response in
                #expect(response.status == .unsupportedMediaType)
                let found = try reason(of: response)
                #expect(found == FormError.unsupportedContentType.reason)
            }
            #expect(log.all == ["create"])
        }
    }

    @Test(
        "malformed input is a 400 with a typed error, and the model is never touched",
        arguments: [
            ("age=36&bio=x", FormError.missing(field: "name"), ["create"]),
            ("name=Ada&age=old", .invalid(field: "age"), ["create"]),
            // The `_method` override reads the body first and refuses it
            // with the same error, before any filter or action.
            ("name=Ada&%zz=1", .unreadable, []),
        ])
    func malformedInputIsA400(body: String, error: FormError, expected: [String]) async throws {
        try await withAdminRoutes(FormUserRoutes.self) { app, log in
            try await postUsers(body, to: app.testing()) { response in
                #expect(response.status == .badRequest)
                let found = try reason(of: response)
                #expect(found == error.reason)
            }
            #expect(log.all == expected)
        }
    }

    /// The in-memory tester hands the handler a body that is already
    /// collected, so it never checks the limit: only a running server can
    /// show it. One tester serves the whole test. Its HTTP client follows
    /// the 303, so success is the GET to `index` that follows it.
    @Test("a long post fits under the limit, and more than 1 MB is a 413")
    func aLongPost() async throws {
        try await withAdminRoutes(FormUserRoutes.self) { app, log in
            let tester = try app.testing(method: .running(port: 0))
            let long = String(repeating: "a", count: 200_000)
            try await postUsers("name=" + long, to: tester) { response in
                #expect(response.status == .ok)
                #expect(response.body.string == "index")
            }
            #expect(log.all == ["create", "saved name=\(long) age=nil bio=nil role=reader", "index"])
            try await postUsers("name=" + String(repeating: "a", count: 1_100_000), to: tester) { response in
                #expect(response.status == .payloadTooLarge)
            }
            #expect(log.all.count == 3)
        }
    }

    /// As ``aLongPost()``, for the methods a non-browser client sends to
    /// `update`.
    @Test(
        "a long PATCH or PUT fits under the limit, and more than 1 MB is a 413",
        arguments: [HTTPMethod.PATCH, .PUT])
    func aLongUpdate(method: HTTPMethod) async throws {
        try await withAdminRoutes(FormProfileRoutes.self) { app, log in
            let tester = try app.testing(method: .running(port: 0))
            let headers = formTokenHeaders(try await formTokenBrowser(tester), contentType: form)
            try await tester.test(
                method, "/profiles/7", headers: headers,
                body: ByteBuffer(string: "name=" + String(repeating: "a", count: 200_000))
            ) { response in
                #expect(response.status == .ok)
                #expect(response.body.string == "index")
            }
            #expect(log.all == ["update 7 name=200000 bytes", "index"])
            try await tester.test(
                method, "/profiles/7", headers: headers,
                body: ByteBuffer(string: "name=" + String(repeating: "a", count: 1_100_000))
            ) { response in
                #expect(response.status == .payloadTooLarge)
            }
            #expect(log.all.count == 2)
        }
    }

    @Test("a GET route keeps Vapor's default limit")
    func getKeepsTheDefaultLimit() async throws {
        try await withAdminRoutes(FormUserRoutes.self) { app, log in
            let tester = try app.testing(method: .running(port: 0))
            try await tester.test(
                .GET, "/users", body: ByteBuffer(string: String(repeating: "a", count: 100_000))
            ) { response in
                #expect(response.status == .payloadTooLarge)
            }
            #expect(log.all.isEmpty)
        }
    }
}

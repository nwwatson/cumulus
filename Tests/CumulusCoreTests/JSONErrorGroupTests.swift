import CumulusTesting
import CumulusView
import Foundation
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs
//
// Concrete return types only (#194). Names no other file in the target uses.

/// Not an `AbortError`, so it answers 500. Its description holds text that
/// must never reach an answer.
private struct JSONErrorGroupBoom: Error, CustomStringConvertible {
    var description: String { "database password is hunter2" }
}

private struct JSONErrorGroupDraft: Decodable {
    var name: String
}

private struct JSONErrorGroupOK: Codable, Equatable, Sendable {
    var ok: Bool
}

private struct JSONErrorGroupController: Controller {
    func abort(_ req: Request) async throws -> JSONResponse<JSONErrorGroupOK> {
        throw Abort(.forbidden, reason: "Not yours")
    }

    func busy(_ req: Request) async throws -> JSONResponse<JSONErrorGroupOK> {
        throw Abort(.tooManyRequests, headers: ["Retry-After": "30"])
    }

    func boom(_ req: Request) async throws -> JSONResponse<JSONErrorGroupOK> {
        throw JSONErrorGroupBoom()
    }

    func form(_ req: Request) async throws -> JSONResponse<JSONErrorGroupOK> {
        _ = try req.form(JSONErrorGroupDraft.self)
        return .ok(JSONErrorGroupOK(ok: true))
    }

    func body(_ req: Request) async throws -> JSONResponse<JSONErrorGroupOK> {
        _ = try req.json(JSONErrorGroupDraft.self)
        return .ok(JSONErrorGroupOK(ok: true))
    }

    func decoding(_ req: Request) async throws -> JSONResponse<JSONErrorGroupOK> {
        _ = try req.query.decode(JSONErrorGroupDraft.self)
        return .ok(JSONErrorGroupOK(ok: true))
    }

    func moved(_ req: Request) async throws -> JSONResponse<JSONErrorGroupOK> {
        throw Abort.redirect(to: "/elsewhere")
    }

    func ok(_ req: Request) async throws -> JSONResponse<JSONErrorGroupOK> {
        .ok(JSONErrorGroupOK(ok: true))
    }
}

/// Whether a token-checked action ran.
private final class JSONErrorGroupLog: Sendable {
    static let shared = JSONErrorGroupLog()
    private let count = Mutex(0)

    func ran() { count.withLock { $0 += 1 } }
    var runs: Int { count.withLock { $0 } }
}

/// Refuses every request, as an auth filter does.
private struct JSONErrorGroupRefuse: BeforeFilter {
    func before(_ req: Request) async throws {
        throw Abort(.unauthorized, reason: "Please sign in to continue.")
    }
}

/// Accepts only `Authorization: Bearer <the secret>`, as an API token
/// filter does.
private struct JSONErrorGroupToken: BeforeFilter {
    static let secret = "prose_0123456789abcdef-secret"

    func before(_ req: Request) async throws {
        guard req.headers.bearerAuthorization?.token == Self.secret else {
            throw Abort(.unauthorized, reason: "Invalid API token")
        }
    }
}

private struct ErrorGroupItemsController: Controller {
    func show(_ req: Request, id: Int) async throws -> JSONResponse<JSONErrorGroupOK> {
        .ok(JSONErrorGroupOK(ok: id > 0))
    }
}

private struct ErrorGroupNotesController: Controller {
    func create(_ req: Request) async throws -> JSONResponse<JSONErrorGroupOK> {
        JSONErrorGroupLog.shared.ran()
        return .created(JSONErrorGroupOK(ok: true))
    }
}

/// `Vapor.Routes` makes a bare `Routes` ambiguous in this file.
private enum JSONErrorGroupRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(formToken: .skip, errors: .json) {
            Get("api/abort", JSONErrorGroupController.abort)
            Get("api/busy", JSONErrorGroupController.busy)
            Get("api/boom", JSONErrorGroupController.boom)
            Get("api/decoding", JSONErrorGroupController.decoding)
            Get("api/moved", JSONErrorGroupController.moved)
            PostRoute("api/form", JSONErrorGroupController.form)
            PostRoute("api/body", JSONErrorGroupController.body)
            Resources(in: Namespace("api"), show: ErrorGroupItemsController.show)
            CumulusCore.Group(before: JSONErrorGroupRefuse()) {
                Get("api/filtered", JSONErrorGroupController.ok)
            }
        }
        CumulusCore.Group(before: JSONErrorGroupToken(), formToken: .skip, errors: .json) {
            Get("token/ok", JSONErrorGroupController.ok)
            Get("token/boom", JSONErrorGroupController.boom)
        }
        Get("page/abort", JSONErrorGroupController.abort)
        CumulusCore.Group(before: StartFormToken(), errors: .json) {
            Resources(create: ErrorGroupNotesController.create)
        }
    }
}

/// Records every log line's message and metadata, so a test can check
/// what reached the log.
private final class JSONErrorGroupLogLines: Sendable {
    private let lines = Mutex<[String]>([])

    func append(_ line: String) { lines.withLock { $0.append(line) } }
    var all: [String] { lines.withLock { $0 } }
}

private struct JSONErrorGroupLogHandler: LogHandler {
    let lines: JSONErrorGroupLogLines
    var metadata: Logger.Metadata = [:]
    var metadataProvider: Logger.MetadataProvider?
    var logLevel: Logger.Level = .trace

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        let all = metadata.merging(event.metadata ?? [:]) { $1 }
        lines.append("\(event.message) \(all)")
    }
}

/// An app in `environment` with error pages and the routes above.
private func withJSONErrorGroupApp(
    _ environment: Environment = .testing, lines: JSONErrorGroupLogLines = JSONErrorGroupLogLines(),
    _ test: (Application) async throws -> Void
) async throws {
    let app = try await Application.make(
        environment,
        logger: Logger(label: "cumulus.json-errors.test") { _ in JSONErrorGroupLogHandler(lines: lines) })
    do {
        let pages = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-json-errors-\(UUID().uuidString)", isDirectory: true).path
        app.cumulus.errorPages(in: pages)
        addFormTokenPage(to: app)
        try app.cumulus.secrets.configure()
        try app.cumulus.routes(JSONErrorGroupRoutes.self)
        try await test(app)
    } catch {
        try? await app.asyncShutdown()
        throw error
    }
    try await app.asyncShutdown()
}

/// `Accept` absent, `*/*` and `text/html`: none changes a JSON group's answer.
private let accepts: [String?] = [nil, "*/*", "text/html"]

@Suite("Group(errors: .json) (ADR 0070 decision 4)", .serialized)
struct JSONErrorGroupTests {
    /// One row of the decision 4 table: the route, the request, and the
    /// answer every `Accept` must get.
    struct Row: Sendable, CustomTestStringConvertible {
        var method: HTTPMethod
        var path: String
        var contentType: String?
        var body: String?
        var status: HTTPStatus
        var error: String
        var testDescription: String { "\(method) \(path)" }
    }

    static let rows: [Row] = [
        Row(
            method: .POST, path: "api/body", contentType: "application/x-www-form-urlencoded", body: "name=a",
            status: .unsupportedMediaType, error: "JSON requests must be application/json."),
        Row(
            method: .POST, path: "api/body", contentType: "application/json", body: "{}", status: .badRequest,
            error: "The JSON key 'name' is missing."),
        Row(
            method: .POST, path: "api/form", contentType: "application/json", body: "{}",
            status: .unsupportedMediaType,
            error:
                "Form requests must be application/x-www-form-urlencoded, or multipart/form-data on a route that accepts uploads."
        ),
        Row(
            method: .GET, path: "api/decoding", status: .badRequest,
            error: "The request body could not be read."),
        Row(method: .GET, path: "api/abort", status: .forbidden, error: "Not yours"),
        Row(method: .GET, path: "api/busy", status: .tooManyRequests, error: "Too Many Requests"),
        Row(method: .GET, path: "api/boom", status: .internalServerError, error: "Internal server error"),
        Row(method: .GET, path: "api/error_group_items/not-a-number", status: .notFound, error: "Not Found"),
        Row(method: .GET, path: "api/filtered", status: .unauthorized, error: "Please sign in to continue."),
    ]

    @Test(
        "apiErrorsAreJSON: every thrown error is {\"error\": …} with its status, whatever Accept says",
        arguments: rows)
    func apiErrorsAreJSON(row: Row) async throws {
        try await withJSONErrorGroupApp(.development) { app in
            for accept in accepts {
                var headers = HTTPHeaders()
                if let accept { headers.add(name: .accept, value: accept) }
                if let contentType = row.contentType { headers.add(name: .contentType, value: contentType) }
                try await app.testing().test(
                    row.method, row.path, headers: headers, body: row.body.map { ByteBuffer(string: $0) }
                ) { res in
                    #expect(res.status == row.status, "Accept: \(accept ?? "none")")
                    #expect(res.headers.first(name: .contentType) == "application/json; charset=utf-8")
                    let body = try res.content.decode(JSONErrorBody.self)
                    #expect(body == JSONErrorBody(error: row.error), "Accept: \(accept ?? "none")")
                    #expect(!res.body.string.contains("hunter2"))
                    #expect(!res.body.string.contains("reason"))
                }
            }
        }
    }

    @Test("a thrown error's headers are kept: Retry-After")
    func retryAfterIsKept() async throws {
        try await withJSONErrorGroupApp { app in
            try await app.testing().test(.GET, "api/busy") { res in
                #expect(res.status == .tooManyRequests)
                #expect(res.headers.first(name: "Retry-After") == "30")
            }
        }
    }

    @Test("a thrown redirect inside the group is answered untouched")
    func redirectIsUntouched() async throws {
        try await withJSONErrorGroupApp { app in
            try await app.testing().test(.GET, "api/moved") { res in
                #expect(res.status == .seeOther)
                #expect(res.headers.first(name: .location) == "/elsewhere")
            }
        }
    }

    @Test(
        "jsonErrorsOnlyInsideTheGroup: the same throw outside is the HTML page; an unmatched URL stays HTML")
    func jsonErrorsOnlyInsideTheGroup() async throws {
        try await withJSONErrorGroupApp { app in
            for path in ["page/abort", "api/nothing-here"] {
                try await app.testing().test(.GET, path, headers: ["Accept": "*/*"]) { res in
                    #expect(res.status == (path == "page/abort" ? .forbidden : .notFound))
                    #expect(res.headers.contentType == .html)
                    #expect(res.body.string.contains("<!DOCTYPE html>"))
                }
            }
        }
    }

    @Test("browserJSONNeedsFormToken: a token-checked JSON route without the token is the fixed 422 page")
    func browserJSONNeedsFormToken() async throws {
        try await withJSONErrorGroupApp { app in
            let before = JSONErrorGroupLog.shared.runs
            try await app.testing().test(
                .POST, "error_group_notes", headers: ["Content-Type": "application/x-www-form-urlencoded"],
                body: ByteBuffer(string: "name=a")
            ) { res in
                #expect(res.status == .unprocessableEntity)
                #expect(res.headers.contentType == .html)
            }
            #expect(JSONErrorGroupLog.shared.runs == before)
            // With the header Turbo and `lib/request.js` send, it runs.
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "error_group_notes", headers: browser.jsonHeaders) { res in
                #expect(res.status == .created)
                let body = try res.content.decode(JSONErrorGroupOK.self)
                #expect(body == JSONErrorGroupOK(ok: true))
            }
            #expect(JSONErrorGroupLog.shared.runs == before + 1)
        }
    }

    @Test("bearerTokenNeverLogged: no log line holds the token or the header, on a success, a 401 and a 500")
    func bearerTokenNeverLogged() async throws {
        let lines = JSONErrorGroupLogLines()
        try await withJSONErrorGroupApp(.development, lines: lines) { app in
            let wrong = "prose_fedcba9876543210-wrong"
            for (path, token, status) in [
                ("token/ok", JSONErrorGroupToken.secret, HTTPStatus.ok),
                ("token/ok", wrong, .unauthorized),
                ("token/boom", JSONErrorGroupToken.secret, .internalServerError),
            ] {
                var headers = TestBrowser().jsonHeaders
                headers.bearerAuthorization = BearerAuthorization(token: token)
                try await app.testing().test(.GET, path, headers: headers) { res in
                    #expect(res.status == status)
                }
            }
            #expect(!lines.all.isEmpty)
            for line in lines.all {
                #expect(!line.contains(JSONErrorGroupToken.secret), "\(line)")
                #expect(!line.contains(wrong), "\(line)")
                #expect(!line.contains("Bearer"), "\(line)")
                #expect(!line.lowercased().contains("authorization"), "\(line)")
            }
            // The 500 was logged, with its method and path.
            #expect(lines.all.contains { $0.contains("hunter2") && $0.contains("/token/boom") })
        }
    }
}

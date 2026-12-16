import Foundation
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs
//
// Concrete return types only (#194). Names no other file in the target uses.

private struct AcceptingBodyText: Codable, Sendable {
    var text: String
}

private struct AcceptingBodySize: Codable, Equatable, Sendable {
    var size: Int
}

/// What the filter saw of the body, per request.
private final class AcceptingBodySeen: Sendable {
    static let shared = AcceptingBodySeen()
    private let seen = Mutex<[Bool]>([])

    func record(bodyWasRead: Bool) { seen.withLock { $0.append(bodyWasRead) } }
    func reset() { seen.withLock { $0 = [] } }
    var all: [Bool] { seen.withLock { $0 } }
}

/// Lets in only `Authorization: Bearer good`, and records whether the body
/// had been read when it ran.
private struct AcceptingBodyToken: BeforeFilter {
    func before(_ req: Request) async throws {
        AcceptingBodySeen.shared.record(bodyWasRead: req.body.data != nil)
        guard req.headers.bearerAuthorization?.token == "good" else {
            throw Abort(.unauthorized, reason: "Invalid API token")
        }
    }
}

private struct AcceptingBodyController: Controller {
    func create(_ req: Request) async throws -> JSONResponse<AcceptingBodySize> {
        .created(AcceptingBodySize(size: try req.json(AcceptingBodyText.self).text.utf8.count))
    }

    func update(_ req: Request, id: String) async throws -> JSONResponse<AcceptingBodySize> {
        .ok(AcceptingBodySize(size: try req.json(AcceptingBodyText.self).text.utf8.count))
    }

    func destroy(_ req: Request, id: String) async throws -> JSONResponse<Never> {
        .noContent
    }

    func handle(_ req: Request) async throws -> JSONResponse<AcceptingBodySize> {
        .ok(AcceptingBodySize(size: try req.json(AcceptingBodyText.self).text.utf8.count))
    }
}

/// `Vapor.Routes` makes a bare `Routes` ambiguous in this file.
private enum AcceptingBodyRoutes: RouteDefinition {
    static let documents = Resources(
        create: AcceptingBodyController.create, update: AcceptingBodyController.update,
        destroy: AcceptingBodyController.destroy
    ).acceptingBody(upTo: "2mb")

    static var body: some RouteContent {
        CumulusCore.Group(before: AcceptingBodyToken(), formToken: .skip, errors: .json) {
            PostRoute("mcp", AcceptingBodyController.handle).acceptingBody(upTo: "2mb")
            documents
        }
    }
}

private struct AcceptingBodyDocumentsController: Controller {
    func create(_ req: Request) async throws -> FormOutcome { .redirect(to: RoutePath.joining([])) }
}

private enum UnskippedBodyRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(create: AcceptingBodyDocumentsController.create).acceptingBody(upTo: "2mb")
    }
}

private enum BothModifiersRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(formToken: .skip) {
            Resources(create: AcceptingBodyDocumentsController.create)
                .acceptingUploads(upTo: "2mb").acceptingBody(upTo: "2mb")
        }
    }
}

/// The limit the routes above declare.
private let limit = 2_097_152

/// A JSON body of exactly `bytes` bytes: `{"text":"aaa…"}`.
private func body(ofSize bytes: Int) -> ByteBuffer {
    let overhead = #"{"text":""}"#.utf8.count
    return ByteBuffer(string: #"{"text":""# + String(repeating: "a", count: bytes - overhead) + #""}"#)
}

private func headers(token: String?) -> HTTPHeaders {
    var headers: HTTPHeaders = ["Content-Type": "application/json"]
    if let token { headers.bearerAuthorization = BearerAuthorization(token: token) }
    return headers
}

private func withAcceptingBodyApp(_ test: (Application) async throws -> Void) async throws {
    try await withApp { app in
        try app.cumulus.secrets.configure()
        try app.cumulus.routes(AcceptingBodyRoutes.self)
        try await test(app)
    }
}

@Suite("acceptingBody(upTo:) (ADR 0070 decision 10)", .serialized)
struct AcceptingBodyTests {
    @Test("acceptingBodyNeedsSkip: a route that checks the form token cannot defer its body")
    func acceptingBodyNeedsSkip() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            #expect {
                try app.cumulus.routes(UnskippedBodyRoutes.self)
            } throws: { error in
                guard case RouteError.bodyChecksFormToken(let path, let file, _) = error else { return false }
                return path == "/accepting_body_documents"
                    && file == "CumulusCoreTests/AcceptingBodyTests.swift"
            }
            #expect(app.routes.all.isEmpty)
        }
    }

    @Test("a route declaring both acceptingUploads and acceptingBody is refused")
    func bothModifiersAreRefused() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            #expect {
                try app.cumulus.routes(BothModifiersRoutes.self)
            } throws: { error in
                guard case RouteError.bodyAndUploads(let path, _, _) = error else { return false }
                return path == "/accepting_body_documents"
            }
            #expect(app.routes.all.isEmpty)
        }
    }

    @Test("the refusals name the route and the fix")
    func refusalDescriptions() {
        let unskipped = RouteError.bodyChecksFormToken(path: "/mcp", file: "App/routes.swift", line: 9)
        #expect(unskipped.description.hasPrefix("App/routes.swift:9: /mcp"))
        #expect(unskipped.description.contains("Group(formToken: .skip)"))
        let both = RouteError.bodyAndUploads(path: "/mcp", file: "App/routes.swift", line: 9)
        #expect(both.description.contains("acceptingBody(upTo:)"))
        #expect(both.description.contains("acceptingUploads(upTo:)"))
    }

    @Test(
        "acceptingBodyCollectsAfterFilters: a 401 leaves the body unread; an authorised body up to the limit decodes"
    )
    func acceptingBodyCollectsAfterFilters() async throws {
        try await withAcceptingBodyApp { app in
            AcceptingBodySeen.shared.reset()
            let tester = try app.testing(method: .running(port: 0))
            // Refused by the filter before a byte of the body is read.
            try await tester.test(.POST, "mcp", headers: headers(token: "bad"), body: body(ofSize: 1_500_000))
            {
                res in
                #expect(res.status == .unauthorized)
                let error = try res.content.decode(JSONErrorBody.self)
                #expect(error == JSONErrorBody(error: "Invalid API token"))
            }
            // The next request, on a new connection, is served.
            try await tester.test(
                .POST, "mcp", headers: headers(token: "good"), body: body(ofSize: 1_500_000)
            ) {
                res in
                #expect(res.status == .ok)
                let size = try res.content.decode(AcceptingBodySize.self)
                #expect(size == AcceptingBodySize(size: 1_500_000 - 11))
            }
            #expect(AcceptingBodySeen.shared.all == [false, false])
        }
    }

    @Test("exactly the limit passes; one byte more is a 413, in JSON inside the group")
    func limitBoundary() async throws {
        try await withAcceptingBodyApp { app in
            let tester = try app.testing(method: .running(port: 0))
            try await tester.test(.POST, "mcp", headers: headers(token: "good"), body: body(ofSize: limit)) {
                res in
                #expect(res.status == .ok)
            }
            try await tester.test(
                .POST, "mcp", headers: headers(token: "good"), body: body(ofSize: limit + 1)
            ) {
                res in
                #expect(res.status == .payloadTooLarge)
                let error = try res.content.decode(JSONErrorBody.self)
                #expect(error == JSONErrorBody(error: "Payload Too Large"))
            }
        }
    }

    @Test("a body that arrives already collected is held to the limit too")
    func collectedBodyIsHeldToTheLimit() async throws {
        try await withAcceptingBodyApp { app in
            try await app.testing().test(
                .POST, "mcp", headers: headers(token: "good"), body: body(ofSize: limit + 1)
            ) { res in
                #expect(res.status == .payloadTooLarge)
            }
            try await app.testing().test(
                .POST, "mcp", headers: headers(token: "good"), body: body(ofSize: limit)
            ) {
                res in
                #expect(res.status == .ok)
            }
        }
    }

    @Test("a Resources with acceptingBody takes POST, PATCH and PUT directly, and has no _method POST")
    func resourcesTakeRealMethods() async throws {
        try await withAcceptingBodyApp { app in
            let tester = try app.testing(method: .running(port: 0))
            for (method, status) in [(HTTPMethod.PATCH, HTTPStatus.ok), (.PUT, .ok)] {
                try await tester.test(
                    method, "accepting_body/7", headers: headers(token: "good"), body: body(ofSize: 1_200_000)
                ) { res in
                    #expect(res.status == status)
                }
            }
            try await tester.test(
                .POST, "accepting_body", headers: headers(token: "good"), body: body(ofSize: 64)
            ) {
                res in
                #expect(res.status == .created)
            }
            // No hidden POST at the member path for `_method`.
            try await tester.test(
                .POST, "accepting_body/7", headers: headers(token: "good"), body: body(ofSize: 64)
            ) {
                res in
                #expect(res.status == .notFound)
            }
            try await tester.test(.DELETE, "accepting_body/7", headers: headers(token: "good")) { res in
                #expect(res.status == .noContent)
            }
        }
    }
}

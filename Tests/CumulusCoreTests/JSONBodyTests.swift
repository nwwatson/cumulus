import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Bodies
//
// Names no other file in the target uses.

private struct JSONBodySchedule: Decodable, Equatable {
    var publishedAt: String

    enum CodingKeys: String, CodingKey {
        case publishedAt = "published_at"
    }
}

private struct JSONBodyPost: Decodable, Equatable {
    enum Status: String, Decodable {
        case draft
        case published
    }

    var title: String
    var featured: Bool
    var status: Status
    var content: String
}

private struct JSONBodyPasskey: Decodable, Equatable {
    struct Credential: Decodable, Equatable {
        struct Response: Decodable, Equatable {
            var signature: String
        }

        var id: String
        var response: Response
    }

    var credential: Credential
}

private struct JSONBodyReorder: Decodable, Equatable {
    var ids: [Int]
}

/// Decodes `body` as `T` through `req.json`, on a bare request with
/// `contentType` (no header when `nil`).
private func decodeJSON<T: Decodable>(
    _ type: T.Type, body: String?, contentType: String? = "application/json"
) async throws -> Result<T, JSONBodyError> {
    try await withApp { app in
        var headers = HTTPHeaders()
        if let contentType { headers.add(name: .contentType, value: contentType) }
        let request = Request(
            application: app, method: .POST, url: "/", headers: headers,
            collectedBody: body.map { ByteBuffer(string: $0) }, on: app.eventLoopGroup.next())
        do throws(JSONBodyError) {
            return .success(try request.json(type))
        } catch {
            return .failure(error)
        }
    }
}

@Suite("req.json and JSONBodyError (ADR 0070 decision 3)")
struct JSONBodyTests {
    private static let post = ##"{"title":"Hi","featured":true,"status":"draft","content":"# Hi"}"##

    @Test(
        "anything but application/json is a 415",
        arguments: [
            "application/x-www-form-urlencoded", "*/*", "application/*", "text/plain", "multipart/form-data",
            "application/jsonp", "text/json",
        ] as [String])
    func wrongContentTypeIs415(contentType: String) async throws {
        let result = try await decodeJSON(JSONBodyPost.self, body: Self.post, contentType: contentType)
        #expect(result == .failure(.unsupportedContentType))
    }

    @Test("no content type is a 415")
    func noContentTypeIs415() async throws {
        let result = try await decodeJSON(JSONBodyPost.self, body: Self.post, contentType: nil)
        #expect(result == .failure(.unsupportedContentType))
    }

    @Test(
        "application/json is read whatever its case and parameters",
        arguments: ["application/json", "application/json; charset=utf-8", "Application/JSON"] as [String])
    func jsonIsRead(contentType: String) async throws {
        let result = try await decodeJSON(JSONBodyPost.self, body: Self.post, contentType: contentType)
        #expect(
            result
                == .success(JSONBodyPost(title: "Hi", featured: true, status: .draft, content: "# Hi")))
    }

    @Test(
        "a body that is not JSON of the expected shape is unreadable",
        arguments: [#"{"title":"#, "", "not json", #"["title"]"#, "null"] as [String])
    func malformedIsUnreadable(body: String) async throws {
        let result = try await decodeJSON(JSONBodyPost.self, body: body)
        #expect(result == .failure(.unreadable))
    }

    @Test("no body at all is unreadable")
    func noBodyIsUnreadable() async throws {
        let result = try await decodeJSON(JSONBodyPost.self, body: nil)
        #expect(result == .failure(.unreadable))
    }

    @Test("a missing key is named by its JSON name")
    func missingKeyIsNamed() async throws {
        let result = try await decodeJSON(JSONBodySchedule.self, body: #"{"publishedAt":"2026-12-16"}"#)
        #expect(result == .failure(.missing(key: "published_at")))
    }

    @Test("a missing nested key is named by its path")
    func missingNestedKeyIsNamedByPath() async throws {
        let result = try await decodeJSON(
            JSONBodyPasskey.self, body: #"{"credential":{"id":"abc","response":{}}}"#)
        #expect(result == .failure(.missing(key: "credential.response.signature")))
    }

    @Test("null for a non-optional value is invalid")
    func nullIsInvalid() async throws {
        let result = try await decodeJSON(
            JSONBodyPost.self, body: #"{"title":"Hi","featured":null,"status":"draft","content":""}"#)
        #expect(result == .failure(.invalid(key: "featured")))
    }

    @Test("a value of the wrong type is invalid; an array element is named by its index")
    func wrongTypeIsInvalid() async throws {
        let post = try await decodeJSON(
            JSONBodyPost.self, body: #"{"title":7,"featured":true,"status":"draft","content":""}"#)
        #expect(post == .failure(.invalid(key: "title")))
        let reorder = try await decodeJSON(JSONBodyReorder.self, body: #"{"ids":[1,"two",3]}"#)
        #expect(reorder == .failure(.invalid(key: "ids.1")))
    }

    @Test("a bad enum value is invalid and its text is not in the answer")
    func badEnumValueIsNotEchoed() async throws {
        let result = try await decodeJSON(
            JSONBodyPost.self,
            body: #"{"title":"Hi","featured":true,"status":"<script>secret</script>","content":""}"#)
        #expect(result == .failure(.invalid(key: "status")))
        guard case .failure(let error) = result else { return }
        #expect(!error.reason.contains("secret"))
        #expect(error.reason == "The JSON key 'status' has a value that could not be read.")
    }

    @Test("unknown keys are ignored")
    func unknownKeysAreIgnored() async throws {
        let result = try await decodeJSON(
            JSONBodyPost.self,
            body: #"{"title":"Hi","featured":false,"status":"published","content":"x","role":"admin"}"#)
        #expect(
            result == .success(JSONBodyPost(title: "Hi", featured: false, status: .published, content: "x")))
    }

    @Test("a string's \\r\\n is kept as sent")
    func carriageReturnsAreKept() async throws {
        let result = try await decodeJSON(
            JSONBodyPost.self,
            body: #"{"title":"Hi","featured":false,"status":"draft","content":"a\r\nb"}"#)
        #expect(
            result == .success(JSONBodyPost(title: "Hi", featured: false, status: .draft, content: "a\r\nb")))
    }

    @Test("each case has its status and fixed reason")
    func statusesAndReasons() {
        #expect(JSONBodyError.unsupportedContentType.status == .unsupportedMediaType)
        #expect(JSONBodyError.unsupportedContentType.reason == "JSON requests must be application/json.")
        #expect(JSONBodyError.unreadable.status == .badRequest)
        #expect(JSONBodyError.unreadable.reason == "The JSON body could not be read.")
        #expect(JSONBodyError.missing(key: "published_at").status == .badRequest)
        #expect(
            JSONBodyError.missing(key: "published_at").reason == "The JSON key 'published_at' is missing.")
        #expect(JSONBodyError.invalid(key: "featured").status == .badRequest)
        #expect(
            JSONBodyError.invalid(key: "featured").reason
                == "The JSON key 'featured' has a value that could not be read.")
    }

    /// The whole issue criterion through a route: 415, 400 malformed, 400
    /// naming the key, each answered by Vapor's error middleware with the
    /// fixed reason.
    @Test("jsonBodyErrors: a route answers 415, 400 malformed and 400 naming the missing key")
    func jsonBodyErrors() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(JSONBodyRoutes.self)
            let cases: [(String?, String, HTTPStatus, String)] = [
                (
                    "application/x-www-form-urlencoded", "published_at=x", .unsupportedMediaType,
                    "JSON requests must be application/json."
                ),
                (
                    nil, #"{"published_at":"x"}"#, .unsupportedMediaType,
                    "JSON requests must be application/json."
                ),
                ("application/json", #"{"published_at":"#, .badRequest, "The JSON body could not be read."),
                ("application/json", "{}", .badRequest, "The JSON key 'published_at' is missing."),
            ]
            for (contentType, body, status, reason) in cases {
                var headers = HTTPHeaders()
                if let contentType { headers.add(name: .contentType, value: contentType) }
                try await app.testing().test(
                    .POST, "schedule", headers: headers, body: ByteBuffer(string: body)
                ) {
                    res in
                    #expect(res.status == status)
                    let error = try res.content.decode(JSONBodyVaporError.self)
                    #expect(error.reason == reason)
                }
            }
            try await app.testing().test(
                .POST, "schedule", headers: ["Content-Type": "application/json"],
                body: ByteBuffer(string: #"{"published_at":"2026-12-16T10:30:00Z"}"#)
            ) { res in
                #expect(res.status == .ok)
                #expect(res.body.string == "2026-12-16T10:30:00Z")
            }
        }
    }
}

/// Vapor's own error body, `{"error": true, "reason": …}`, outside a JSON
/// error group.
private struct JSONBodyVaporError: Decodable {
    var reason: String
}

private struct JSONBodyScheduleController: Controller {
    func create(_ req: Request) async throws -> String {
        try req.json(JSONBodySchedule.self).publishedAt
    }
}

/// `Vapor.Routes` makes a bare `Routes` ambiguous in this file.
private enum JSONBodyRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(formToken: .skip) {
            PostRoute("schedule", JSONBodyScheduleController.create)
        }
    }
}

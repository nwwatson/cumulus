import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs
//
// Concrete return types only: `some` over a test type hangs Swift 6.2.4 on
// Linux (#194). Names no other file in the target uses.

/// An answer in Prose's key and date format (`api/v1/assets_controller.rb:15`,
/// `Time#iso8601`).
private struct JSONResponseAsset: Codable, Equatable, Sendable {
    var byteSize: Int
    var contentType: String
    var publishedAt: Date

    enum CodingKeys: String, CodingKey {
        case byteSize = "byte_size"
        case contentType = "content_type"
        case publishedAt = "published_at"
    }

    /// 2026-12-16T10:30:00Z.
    static let sample = JSONResponseAsset(
        byteSize: 2048, contentType: "image/png", publishedAt: Date(timeIntervalSince1970: 1_797_417_000))
}

private struct JSONResponseAssetsController: Controller {
    func ok(_ req: Request) async throws -> JSONResponse<JSONResponseAsset> {
        .ok(.sample)
    }

    func created(_ req: Request) async throws -> JSONResponse<JSONResponseAsset> {
        .created(.sample)
    }

    func missing(_ req: Request) async throws -> JSONResponse<JSONErrorBody> {
        .status(.notFound, JSONErrorBody(error: "Asset not found"))
    }

    func invalid(_ req: Request) async throws -> JSONResponse<[String: [String]]> {
        .status(.unprocessableEntity, ["errors": ["Name can't be blank"]])
    }

    func counted(_ req: Request) async throws -> JSONResponse<[JSONResponseAsset]> {
        var answer = JSONResponse.ok([JSONResponseAsset.sample])
        answer.headers.replaceOrAdd(name: "X-Total-Count", value: "41")
        return answer
    }

    func gone(_ req: Request) async throws -> JSONResponse<Never> {
        .noContent
    }
}

/// `Vapor.Routes` makes a bare `Routes` ambiguous in this file.
private enum JSONResponseRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get("ok", JSONResponseAssetsController.ok)
        Get("created", JSONResponseAssetsController.created)
        Get("missing", JSONResponseAssetsController.missing)
        Get("invalid", JSONResponseAssetsController.invalid)
        Get("counted", JSONResponseAssetsController.counted)
        Get("gone", JSONResponseAssetsController.gone)
    }
}

@Suite("JSONResponse (ADR 0070 decision 1)")
struct JSONResponseTests {
    private static func withRoutes(_ test: (Application) async throws -> Void) async throws {
        try await withApp { app in
            try app.cumulus.routes(JSONResponseRoutes.self)
            try await test(app)
        }
    }

    @Test(
        "a JSON answer has its status, application/json; charset=utf-8, Prose's keys and ISO 8601 dates",
        arguments: [
            ("ok", HTTPStatus.ok), ("created", .created), ("missing", .notFound),
            ("invalid", .unprocessableEntity),
        ])
    func jsonAnswerMatchesProseFormat(path: String, status: HTTPStatus) async throws {
        try await Self.withRoutes { app in
            try await app.testing().test(.GET, path) { res in
                #expect(res.status == status)
                #expect(res.headers.first(name: .contentType) == "application/json; charset=utf-8")
                switch path {
                case "ok", "created":
                    let raw = res.body.string
                    #expect(raw.contains(#""byte_size":2048"#))
                    #expect(
                        raw.contains(#""content_type":"image\/png""#)
                            || raw.contains(#""content_type":"image/png""#))
                    #expect(raw.contains(#""published_at":"2026-12-16T10:30:00Z""#))
                    let decoded = try res.content.decode(JSONResponseAsset.self)
                    #expect(decoded == .sample)
                case "missing":
                    let decoded = try res.content.decode(JSONErrorBody.self)
                    #expect(decoded == JSONErrorBody(error: "Asset not found"))
                default:
                    let decoded = try res.content.decode([String: [String]].self)
                    #expect(decoded == ["errors": ["Name can't be blank"]])
                }
            }
        }
    }

    @Test("a header the action sets on the answer is sent")
    func mutatedHeaderSurvives() async throws {
        try await Self.withRoutes { app in
            try await app.testing().test(.GET, "counted") { res in
                #expect(res.status == .ok)
                #expect(res.headers.first(name: "X-Total-Count") == "41")
                #expect(res.headers.first(name: .contentType) == "application/json; charset=utf-8")
                let decoded = try res.content.decode([JSONResponseAsset].self)
                #expect(decoded == [.sample])
            }
        }
    }

    @Test("noContent is a 204 with no body and no Content-Type")
    func noContentHasNoBody() async throws {
        try await Self.withRoutes { app in
            try await app.testing().test(.GET, "gone") { res in
                #expect(res.status == .noContent)
                #expect(res.body.readableBytes == 0)
                #expect(res.headers.first(name: .contentType) == nil)
            }
        }
    }
}

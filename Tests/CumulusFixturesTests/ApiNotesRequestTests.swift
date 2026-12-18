import CumulusCore
import CumulusData
import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusFixtures

/// The fixture's token-authenticated JSON API through a real Mongo (#439,
/// ADR 0070): bearer auth as app code, `RateLimit` before it, `req.json`
/// and `Patch` across modules, and every error as `{"error": …}`.
///
/// The limit is 3 a minute, and the in-memory tester has no client address,
/// so every request counts in one `fixture_api:unknown:…` window: the suite
/// is serialized and each test clears the `fixture_api` windows first with
/// `app.cumulus.rateLimits.reset(named:)` (ADR 0090) and sends at most three
/// API requests, or fixes the limiter's clock with `rateLimits.at(_:)`. Each test seeds its own token and
/// notes and deletes them by `_id`; `notes` is shared, so nothing empties
/// it.
@Suite(
    "API notes requests",
    .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() })
struct ApiNotesRequestTests {
    /// The raw token and its stored record.
    struct Seeded {
        var raw: String
        var token: ApiToken
    }

    /// Seeds an active token (and a revoked one), clears the rate limit's
    /// windows, runs `test`, and deletes what it seeded.
    private func withAPI(
        _ test: (Application, Database, Seeded, _ revoked: Seeded) async throws -> Void
    ) async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            let db = try #require(app.cumulus.database.current)
            try await app.cumulus.rateLimits.reset(named: "fixture_api")
            let raw = "fixture_\(UUID().uuidString)"
            let token = ApiToken(
                id: ObjectID(), name: "cli-\(UUID().uuidString)", tokenDigest: ApiToken.digest(raw))
            try await token.insert(on: db)
            let revokedRaw = "fixture_\(UUID().uuidString)"
            let revoked = ApiToken(
                id: ObjectID(), name: "old", tokenDigest: ApiToken.digest(revokedRaw), revokedAt: Date())
            try await revoked.insert(on: db)
            do {
                try await test(
                    app, db, Seeded(raw: raw, token: token), Seeded(raw: revokedRaw, token: revoked))
            } catch {
                _ = try? await token.delete(on: db)
                _ = try? await revoked.delete(on: db)
                throw error
            }
            try await token.delete(on: db)
            try await revoked.delete(on: db)
            try await app.cumulus.rateLimits.reset(named: "fixture_api")
        }
    }

    /// A stored note for `update`, deleted after `test`.
    private func withNote(
        on db: Database, _ test: (Note) async throws -> Void
    ) async throws {
        var note = Note(
            id: ObjectID(), title: "api-\(UUID().uuidString)", body: "Keep me.", pinned: true,
            author: Author(name: "Ada Lovelace"))
        try await note.create(on: db)
        do {
            try await test(note)
        } catch {
            _ = try? await note.delete(on: db)
            throw error
        }
        try await note.delete(on: db)
    }

    /// JSON headers with `Authorization: Bearer <token>`.
    private func bearer(_ token: String) -> HTTPHeaders {
        var headers = TestBrowser().jsonHeaders
        headers.bearerAuthorization = BearerAuthorization(token: token)
        return headers
    }

    /// An `Authorization` header the filter must refuse, and Prose's
    /// message for it.
    enum AuthCase: String, CaseIterable, Sendable {
        case missing, basic, malformed, unknown, revoked, queryParameter
    }

    @Test(
        "bearerAuthCases: each refused credential is a 401 with Prose's message", arguments: AuthCase.allCases
    )
    func bearerAuthCases(_ authCase: AuthCase) async throws {
        try await withAPI { app, db, token, revoked in
            var headers = TestBrowser().jsonHeaders
            var path = "api/api_notes"
            let message: String
            switch authCase {
            case .missing:
                message = "Missing or invalid Authorization header"
            case .basic:
                headers.basicAuthorization = BasicAuthorization(username: "cli", password: token.raw)
                message = "Missing or invalid Authorization header"
            case .malformed:
                headers.replaceOrAdd(name: .authorization, value: "Bearer")
                message = "Missing or invalid Authorization header"
            case .unknown:
                headers.bearerAuthorization = BearerAuthorization(token: "fixture_nope")
                message = "Invalid API token"
            case .revoked:
                headers.bearerAuthorization = BearerAuthorization(token: revoked.raw)
                message = "Invalid API token"
            case .queryParameter:
                path += "?access_token=\(token.raw)"
                message = "Missing or invalid Authorization header"
            }
            try await app.testing().test(
                .POST, path, headers: headers,
                beforeRequest: { req in
                    try req.content.encode(["title": "t", "body": "b", "author": "a"], as: .json)
                }
            ) { res in
                #expect(res.status == .unauthorized)
                #expect(res.headers.contentType == .json)
                let error = try res.content.decode(JSONErrorBody.self)
                #expect(error == JSONErrorBody(error: message))
            }
        }
    }

    @Test("sessionCookieAloneIs401: a browser's cookies and form token are not an API credential")
    func sessionCookieAloneIs401() async throws {
        try await withAPI { app, _, _, _ in
            var browser = TestBrowser()
            try await app.testing().test(
                .GET, Routes.profile.editPath().description, headers: browser.headers
            ) {
                res in
                #expect(res.status == .ok)
                browser.absorb(res.headers, body: res.body)
            }
            #expect(browser.formToken != nil)
            #expect(browser.jsonHeaders[.cookie].isEmpty == false)
            try await app.testing().test(
                .POST, "api/api_notes", headers: browser.jsonHeaders,
                beforeRequest: { req in
                    try req.content.encode(["title": "t", "body": "b", "author": "a"], as: .json)
                }
            ) { res in
                #expect(res.status == .unauthorized)
                let error = try res.content.decode(JSONErrorBody.self)
                #expect(error == JSONErrorBody(error: "Missing or invalid Authorization header"))
            }
        }
    }

    @Test("revokedTokenWritesNothing: a revoked token's PATCH is a 401 and the note is unchanged")
    func revokedTokenWritesNothing() async throws {
        try await withAPI { app, db, _, revoked in
            try await withNote(on: db) { note in
                try await app.testing().test(
                    .PATCH, Routes.apiNotes.path(note.id).description, headers: bearer(revoked.raw),
                    beforeRequest: { req in try req.content.encode(["title": "Changed"], as: .json) }
                ) { res in
                    #expect(res.status == .unauthorized)
                }
                let stored = try await Note.find(\.id, note.id, on: db)
                #expect(stored == note)
            }
        }
    }

    @Test("rateLimitCountsBeforeAuth: four tokenless requests are 401, 401, 401, then 429 with Retry-After")
    func rateLimitCountsBeforeAuth() async throws {
        try await withAPI { app, _, _, _ in
            // 2100-01-01 00:00 UTC, a minute boundary far in the future, so
            // the TTL index never removes the window mid-test.
            let noon = Date(timeIntervalSince1970: 4_102_444_800)
            var statuses: [HTTPStatus] = []
            var answers: [JSONErrorBody] = []
            var retryAfter: String?
            try await app.cumulus.rateLimits.at(noon.addingTimeInterval(5)) {
                for _ in 1...4 {
                    try await app.testing().test(.POST, "api/api_notes", headers: TestBrowser().jsonHeaders) {
                        res in
                        statuses.append(res.status)
                        answers.append(try res.content.decode(JSONErrorBody.self))
                        if res.status == .tooManyRequests {
                            retryAfter = res.headers.first(name: "Retry-After")
                        }
                    }
                }
            }
            #expect(statuses == [.unauthorized, .unauthorized, .unauthorized, .tooManyRequests])
            #expect(answers.last == JSONErrorBody(error: "Too Many Requests"))
            #expect(retryAfter == "55")

            // The next window starts from zero: the limiter lets it through
            // to the token check.
            var next: HTTPStatus?
            _ = try await app.cumulus.rateLimits.at(noon.addingTimeInterval(60)) {
                try await app.testing().test(.POST, "api/api_notes", headers: TestBrowser().jsonHeaders) {
                    res in next = res.status
                }
            }
            #expect(next == .unauthorized)
        }
    }

    @Test("absentKeyLeavesFieldUntouched: a PATCH naming only title leaves body and pinned as stored")
    func absentKeyLeavesFieldUntouched() async throws {
        try await withAPI { app, db, token, _ in
            try await withNote(on: db) { note in
                try await app.testing().test(
                    .PATCH, Routes.apiNotes.path(note.id).description, headers: bearer(token.raw),
                    beforeRequest: { req in try req.content.encode(["title": "Renamed"], as: .json) }
                ) { res in
                    #expect(res.status == .ok)
                    let answered = try res.content.decode(NoteJSON.self)
                    #expect(answered.title == "Renamed")
                    #expect(answered.body == "Keep me.")
                    #expect(answered.pinned)
                    #expect(answered.token == token.token.name)
                }
                let stored = try await Note.find(\.id, note.id, on: db)
                #expect(stored.title == "Renamed")
                #expect(stored.body == note.body)
                #expect(stored.pinned == note.pinned)
                #expect(stored.author == note.author)

                // A key sent as null is not absent: it is a value that
                // could not be read.
                var headers = bearer(token.raw)
                headers.contentType = .json
                try await app.testing().test(
                    .PATCH, Routes.apiNotes.path(note.id).description, headers: headers,
                    body: ByteBuffer(string: #"{"pinned": null}"#)
                ) { res in
                    #expect(res.status == .badRequest)
                    let error = try res.content.decode(JSONErrorBody.self)
                    #expect(
                        error
                            == JSONErrorBody(
                                error: "The JSON key 'pinned' has a value that could not be read."))
                }
            }
        }
    }

    @Test("a created note answers 201 with the note, and is stored")
    func createdNoteIs201() async throws {
        try await withAPI { app, db, token, _ in
            let title = "api-\(UUID().uuidString)"
            var created: NoteJSON?
            try await app.testing().test(
                .POST, "api/api_notes", headers: bearer(token.raw),
                beforeRequest: { req in
                    try req.content.encode(
                        ["title": title, "body": "From the API.", "author": "Grace"], as: .json)
                }
            ) { res in
                #expect(res.status == .created)
                #expect(res.headers.contentType == .json)
                created = try res.content.decode(NoteJSON.self)
            }
            let answer = try #require(created)
            #expect(answer.title == title)
            #expect(answer.pinned == false)
            #expect(answer.token == token.token.name)
            let stored = try await Note.find(\.title, title, on: db)
            #expect(stored.id.hexString == answer.id)
            #expect(stored.author.name == "Grace")
            try await stored.delete(on: db)
        }
    }

    @Test("an unknown note is 404 {\"error\": \"Note not found\"}; a blank title is 422")
    func modelErrorsAreJSON() async throws {
        try await withAPI { app, _, token, _ in
            try await app.testing().test(
                .PATCH, Routes.apiNotes.path(ObjectID()).description, headers: bearer(token.raw),
                beforeRequest: { req in try req.content.encode(["title": "x"], as: .json) }
            ) { res in
                #expect(res.status == .notFound)
                let error = try res.content.decode(JSONErrorBody.self)
                #expect(error == JSONErrorBody(error: "Note not found"))
            }
            try await app.testing().test(
                .POST, "api/api_notes", headers: bearer(token.raw),
                beforeRequest: { req in
                    try req.content.encode(["title": "", "body": "b", "author": "a"], as: .json)
                }
            ) { res in
                #expect(res.status == .unprocessableEntity)
                let error = try res.content.decode(JSONErrorBody.self)
                #expect(error == JSONErrorBody(error: "Title can't be blank"))
            }
        }
    }
}

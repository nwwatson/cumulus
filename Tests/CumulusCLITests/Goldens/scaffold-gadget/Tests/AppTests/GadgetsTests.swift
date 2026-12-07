import CumulusCore
import CumulusData
import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import App

extension App.Gadget {
    /// A gadget with every field set: every optional filled, every `Bool` true,
    /// dates in whole seconds.
    static var filled: App.Gadget {
        let date = Date(timeIntervalSince1970: 1_767_323_045)
        return App.Gadget(id: ObjectID(), name: "Name", createdAt: date, updatedAt: date)
    }
}

/// Index, show, new, create, edit, update and destroy for gadgets, through the
/// app's routes and a real database (`CUMULUS_TEST_MONGO_URL`). Form-token
/// checks stay on: each test drives a `TestBrowser`, which keeps the cookies
/// and sends the token the last page gave it (ADR 0032).
///
/// This suite is the only one that writes `gadgets`, so each test starts by
/// deleting every document in it.
@Suite("Gadgets", .serialized)
struct GadgetsTests {
    @Test("index lists the gadgets")
    func indexListsThem() async throws {
        try await withCleanApp { app, db in
            var record = App.Gadget.filled
            try await record.create(on: db)
            var browser = TestBrowser()
            let answer = try await get(app, indexPath(), &browser)
            #expect(answer.status == .ok)
            #expect(answer.body.contains(showPath(record.id)))
        }
    }

    @Test("show shows a gadget")
    func showShowsOne() async throws {
        try await withCleanApp { app, db in
            var record = App.Gadget.filled
            try await record.create(on: db)
            var browser = TestBrowser()
            let answer = try await get(app, showPath(record.id), &browser)
            #expect(answer.status == .ok)
            #expect(answer.body.contains(#"id="delete_gadget_form""#))
        }
    }

    @Test("new renders the form")
    func newRendersTheForm() async throws {
        try await withCleanApp { app, db in
            var browser = TestBrowser()
            let answer = try await get(app, newPath(), &browser)
            #expect(answer.status == .ok)
            #expect(answer.body.contains(#"id="gadget_form""#))
        }
    }

    @Test("create stores a valid gadget and redirects to it")
    func createStoresAValidOne() async throws {
        try await withCleanApp { app, db in
            var browser = TestBrowser()
            _ = try await get(app, newPath(), &browser)
            let filled = App.Gadget.filled
            let answer = try await submit(app, indexPath(), fields(filled), &browser)
            #expect(answer.status == .seeOther)
            let stored = try #require(try await App.Gadget.first(on: db))
            #expect(answer.location == showPath(stored.id))
            var expected = filled
            expected.id = stored.id
            expected.createdAt = stored.createdAt
            expected.updatedAt = stored.updatedAt
            #expect(stored == expected)
            let shown = try await get(app, try #require(answer.location), &browser)
            #expect(shown.body.contains("Gadget was successfully created."))
        }
    }

    @Test("create refuses an invalid gadget with a 422 and stores nothing")
    func createRefusesAnInvalidOne() async throws {
        try await withCleanApp { app, db in
            var browser = TestBrowser()
            _ = try await get(app, newPath(), &browser)
            let blank = fields(.filled).map { $0.0 == "name" ? ($0.0, "") : $0 }
            let answer = try await submit(app, indexPath(), blank, &browser)
            #expect(answer.status == .unprocessableEntity)
            #expect(answer.body.contains("Name can&#39;t be blank</li>"))
            #expect(try await App.Gadget.count(on: db) == 0)
        }
    }

    @Test("edit renders the form")
    func editRendersTheForm() async throws {
        try await withCleanApp { app, db in
            var record = App.Gadget.filled
            try await record.create(on: db)
            var browser = TestBrowser()
            let answer = try await get(app, editPath(record.id), &browser)
            #expect(answer.status == .ok)
            #expect(answer.body.contains(#"<input type="hidden" name="_method" value="patch">"#))
        }
    }

    @Test("update saves the changes and redirects to the gadget")
    func updateSavesTheChanges() async throws {
        try await withCleanApp { app, db in
            var record = App.Gadget.filled
            try await record.create(on: db)
            var browser = TestBrowser()
            _ = try await get(app, editPath(record.id), &browser)
            var changed = record
            changed.name = "Changed"
            let answer = try await submit(
                app, showPath(record.id), [("_method", "patch")] + fields(changed), &browser)
            #expect(answer.status == .seeOther)
            #expect(answer.location == showPath(record.id))
            let stored = try await App.Gadget.find(\.id, record.id, on: db)
            var expected = changed
            expected.createdAt = stored.createdAt
            expected.updatedAt = stored.updatedAt
            #expect(stored == expected)
            let shown = try await get(app, try #require(answer.location), &browser)
            #expect(shown.body.contains("Gadget was successfully updated."))
        }
    }

    @Test("destroy deletes the gadget and redirects to the index")
    func destroyDeletesIt() async throws {
        try await withCleanApp { app, db in
            var record = App.Gadget.filled
            try await record.create(on: db)
            var browser = TestBrowser()
            _ = try await get(app, showPath(record.id), &browser)
            let answer = try await submit(app, showPath(record.id), [("_method", "delete")], &browser)
            #expect(answer.status == .seeOther)
            #expect(answer.location == indexPath())
            #expect(try await App.Gadget.count(on: db) == 0)
            let shown = try await get(app, try #require(answer.location), &browser)
            #expect(shown.body.contains("Gadget was successfully destroyed."))
        }
    }

    // MARK: Helpers

    /// What a test reads from a response.
    private struct Answer {
        var status: HTTPStatus
        var location: String?
        var body: String
    }

    /// `Routes.gadgets.path()`.
    private func indexPath() -> String {
        Routes.gadgets.path().description
    }

    /// `Routes.gadgets.newPath()`.
    private func newPath() -> String {
        Routes.gadgets.newPath().description
    }

    /// `Routes.gadgets.path(id)`.
    private func showPath(_ id: ObjectID) -> String {
        Routes.gadgets.path(id).description
    }

    /// `Routes.gadgets.editPath(id)`.
    private func editPath(_ id: ObjectID) -> String {
        Routes.gadgets.editPath(id).description
    }

    /// Boots the app, empties `gadgets`, and runs `test`.
    private func withCleanApp(_ test: (Application, Database) async throws -> Void) async throws {
        try await withApp(configure: configure) { app in
            let db = try #require(app.cumulus.database.current)
            for record in try await App.Gadget.all(on: db) {
                try await record.delete(on: db)
            }
            try await test(app, db)
        }
    }

    /// The fields the gadget form sends for `record`, as a browser sends them:
    /// a checked box as `1`, an unchecked one not at all.
    private func fields(_ record: App.Gadget) -> [(String, String)] {
        return [("name", record.name)]
    }

    /// A GET with the browser's cookies; the browser takes in the answer.
    private func get(_ app: Application, _ path: String, _ browser: inout TestBrowser) async throws -> Answer
    {
        try await send(app, .GET, path, headers: browser.headers, body: nil, &browser)
    }

    /// A URL-encoded POST with the browser's cookies and form token.
    private func submit(
        _ app: Application, _ path: String, _ fields: [(String, String)], _ browser: inout TestBrowser
    ) async throws -> Answer {
        let unreserved = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encoded(_ text: String) -> String {
            text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
        }
        var headers = browser.headers
        headers.replaceOrAdd(name: .contentType, value: "application/x-www-form-urlencoded")
        let body = fields.map { encoded($0.0) + "=" + encoded($0.1) }.joined(separator: "&")
        return try await send(app, .POST, path, headers: headers, body: ByteBuffer(string: body), &browser)
    }

    private func send(
        _ app: Application, _ method: HTTPMethod, _ path: String, headers: HTTPHeaders, body: ByteBuffer?,
        _ browser: inout TestBrowser
    ) async throws -> Answer {
        var answer: Answer?
        try await app.testing().test(method, path, headers: headers, body: body) { response in
            browser.absorb(response.headers, body: response.body)
            answer = Answer(
                status: response.status, location: response.headers.first(name: .location),
                body: response.body.string)
        }
        return try #require(answer)
    }
}

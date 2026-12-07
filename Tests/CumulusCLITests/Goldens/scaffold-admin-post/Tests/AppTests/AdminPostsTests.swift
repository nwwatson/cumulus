import CumulusCore
import CumulusData
import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import App

extension App.Post {
    /// A post with every field set: every optional filled, every `Bool` true,
    /// dates in whole seconds.
    static var filled: App.Post {
        let date = Date(timeIntervalSince1970: 1_767_323_045)
        return App.Post(
            id: ObjectID(), title: "Title", body: "Body", publishedAt: date, createdAt: date, updatedAt: date)
    }
}

/// Index, show, new, create, edit, update and destroy for posts, through the
/// app's routes and a real database (`CUMULUS_TEST_MONGO_URL`). Form-token
/// checks stay on: each test drives a `TestBrowser`, which keeps the cookies
/// and sends the token the last page gave it (ADR 0032).
///
/// This suite is the only one that writes `posts`, so each test starts by
/// deleting every document in it.
@Suite("Admin posts", .serialized)
struct AdminPostsTests {
    @Test("index lists the posts")
    func indexListsThem() async throws {
        try await withCleanApp { app, db in
            var record = App.Post.filled
            try await record.create(on: db)
            var browser = TestBrowser()
            let answer = try await get(app, indexPath(), &browser)
            #expect(answer.status == .ok)
            #expect(answer.body.contains(showPath(record.id)))
        }
    }

    @Test("show shows a post")
    func showShowsOne() async throws {
        try await withCleanApp { app, db in
            var record = App.Post.filled
            try await record.create(on: db)
            var browser = TestBrowser()
            let answer = try await get(app, showPath(record.id), &browser)
            #expect(answer.status == .ok)
            #expect(answer.body.contains(#"id="delete_post_form""#))
        }
    }

    @Test("new renders the form")
    func newRendersTheForm() async throws {
        try await withCleanApp { app, db in
            var browser = TestBrowser()
            let answer = try await get(app, newPath(), &browser)
            #expect(answer.status == .ok)
            #expect(answer.body.contains(#"id="post_form""#))
        }
    }

    @Test("create stores a valid post and redirects to it")
    func createStoresAValidOne() async throws {
        try await withCleanApp { app, db in
            var browser = TestBrowser()
            _ = try await get(app, newPath(), &browser)
            let filled = App.Post.filled
            let answer = try await submit(app, indexPath(), fields(filled), &browser)
            #expect(answer.status == .seeOther)
            let stored = try #require(try await App.Post.first(on: db))
            #expect(answer.location == showPath(stored.id))
            var expected = filled
            expected.id = stored.id
            expected.createdAt = stored.createdAt
            expected.updatedAt = stored.updatedAt
            #expect(stored == expected)
            let shown = try await get(app, try #require(answer.location), &browser)
            #expect(shown.body.contains("Post was successfully created."))
        }
    }

    @Test("create refuses an invalid post with a 422 and stores nothing")
    func createRefusesAnInvalidOne() async throws {
        try await withCleanApp { app, db in
            var browser = TestBrowser()
            _ = try await get(app, newPath(), &browser)
            let blank = fields(.filled).map { $0.0 == "title" ? ($0.0, "") : $0 }
            let answer = try await submit(app, indexPath(), blank, &browser)
            #expect(answer.status == .unprocessableEntity)
            #expect(answer.body.contains("Title can&#39;t be blank</li>"))
            #expect(try await App.Post.count(on: db) == 0)
        }
    }

    @Test("edit renders the form")
    func editRendersTheForm() async throws {
        try await withCleanApp { app, db in
            var record = App.Post.filled
            try await record.create(on: db)
            var browser = TestBrowser()
            let answer = try await get(app, editPath(record.id), &browser)
            #expect(answer.status == .ok)
            #expect(answer.body.contains(#"<input type="hidden" name="_method" value="patch">"#))
        }
    }

    @Test("update saves the changes and redirects to the post")
    func updateSavesTheChanges() async throws {
        try await withCleanApp { app, db in
            var record = App.Post.filled
            try await record.create(on: db)
            var browser = TestBrowser()
            _ = try await get(app, editPath(record.id), &browser)
            var changed = record
            changed.title = "Changed"
            let answer = try await submit(
                app, showPath(record.id), [("_method", "patch")] + fields(changed), &browser)
            #expect(answer.status == .seeOther)
            #expect(answer.location == showPath(record.id))
            let stored = try await App.Post.find(\.id, record.id, on: db)
            var expected = changed
            expected.createdAt = stored.createdAt
            expected.updatedAt = stored.updatedAt
            #expect(stored == expected)
            let shown = try await get(app, try #require(answer.location), &browser)
            #expect(shown.body.contains("Post was successfully updated."))
        }
    }

    @Test("destroy deletes the post and redirects to the index")
    func destroyDeletesIt() async throws {
        try await withCleanApp { app, db in
            var record = App.Post.filled
            try await record.create(on: db)
            var browser = TestBrowser()
            _ = try await get(app, showPath(record.id), &browser)
            let answer = try await submit(app, showPath(record.id), [("_method", "delete")], &browser)
            #expect(answer.status == .seeOther)
            #expect(answer.location == indexPath())
            #expect(try await App.Post.count(on: db) == 0)
            let shown = try await get(app, try #require(answer.location), &browser)
            #expect(shown.body.contains("Post was successfully destroyed."))
        }
    }

    // MARK: Helpers

    /// What a test reads from a response.
    private struct Answer {
        var status: HTTPStatus
        var location: String?
        var body: String
    }

    /// `Routes.adminPosts.path()`.
    private func indexPath() -> String {
        Routes.adminPosts.path().description
    }

    /// `Routes.adminPosts.newPath()`.
    private func newPath() -> String {
        Routes.adminPosts.newPath().description
    }

    /// `Routes.adminPosts.path(id)`.
    private func showPath(_ id: ObjectID) -> String {
        Routes.adminPosts.path(id).description
    }

    /// `Routes.adminPosts.editPath(id)`.
    private func editPath(_ id: ObjectID) -> String {
        Routes.adminPosts.editPath(id).description
    }

    /// Boots the app, empties `posts`, and runs `test`.
    private func withCleanApp(_ test: (Application, Database) async throws -> Void) async throws {
        try await withApp(configure: configure) { app in
            let db = try #require(app.cumulus.database.current)
            for record in try await App.Post.all(on: db) {
                try await record.delete(on: db)
            }
            try await test(app, db)
        }
    }

    /// The fields the post form sends for `record`, as a browser sends them: a
    /// checked box as `1`, an unchecked one not at all.
    private func fields(_ record: App.Post) -> [(String, String)] {
        return [
            ("title", record.title),
            ("body", record.body),
            ("publishedAt", record.publishedAt?.datetimeLocal ?? ""),
        ]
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

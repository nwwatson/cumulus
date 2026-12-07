import CumulusCore
import CumulusData
import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import App

/// Setup, sign-in, sign-out and the signed-in check, through the app's
/// routes and a real database (`CUMULUS_TEST_MONGO_URL`). Form-token checks
/// stay on: each test drives a `TestBrowser`, which keeps the cookies and
/// sends the token the last page gave it (ADR 0032).
///
/// This suite is the only one that writes `users` and `sessions`, so each
/// test starts by deleting every document in both. Tests write
/// `App.Session`, because Vapor has a `Session` too.
@Suite("Auth", .serialized)
struct AuthTests {
    private static let password = "Correct-Horse-9"

    @Test("setup creates an admin and signs in")
    func setupCreatesAnAdmin() async throws {
        try await withAuthApp { app, db in
            var browser = TestBrowser()
            #expect(try await get(app, "/admin/setup/new", &browser).status == .ok)

            let answer = try await post(
                app, "/admin/setup",
                [
                    ("displayName", "Ada Lovelace"), ("email", " Ada@Example.COM "),
                    ("password", Self.password), ("passwordConfirmation", Self.password),
                ], &browser)
            #expect(answer.status == .seeOther)
            #expect(answer.location == "/admin")
            #expect(
                answer.setCookies.contains { $0.hasPrefix("session_token=") && !$0.contains("Max-Age=0") })

            let user = try #require(try await User.where().first(on: db))
            #expect(user.role == .admin)
            #expect(user.email == "ada@example.com")
            #expect(user.password == nil)
            #expect(user.passwordConfirmation == nil)
            #expect(user.passwordDigest.hasPrefix("$2b$"))
            #expect(!user.passwordDigest.contains(Self.password))
            #expect(!String(reflecting: user).contains(Self.password))
            #expect(try app.password.verify(Self.password, created: user.passwordDigest))
            #expect(try await App.Session.count(on: db) == 1)

            let admin = try await get(app, "/admin", &browser)
            #expect(admin.status == .ok)
            #expect(admin.body.contains("Welcome! Your admin account has been created."))
            #expect(admin.body.contains("Ada Lovelace"))
        }
    }

    @Test("setup refuses a bad password and stores nothing")
    func setupRefusesABadPassword() async throws {
        try await withAuthApp { app, db in
            var browser = TestBrowser()
            _ = try await get(app, "/admin/setup/new", &browser)
            let answer = try await post(
                app, "/admin/setup",
                [
                    ("displayName", "Ada Lovelace"), ("email", "ada@example.com"), ("password", "Short-1"),
                    ("passwordConfirmation", "Short-2"),
                ], &browser)
            #expect(answer.status == .unprocessableEntity)
            #expect(answer.body.contains("<li>Password is too short (minimum is 12 characters)</li>"))
            #expect(answer.body.contains("<li>Password confirmation doesn&#39;t match Password</li>"))
            #expect(try await User.count(on: db) == 0)
            #expect(try await App.Session.count(on: db) == 0)
        }
    }

    @Test("setup redirects once a user exists")
    func setupRedirectsOnceAUserExists() async throws {
        try await withAuthApp { app, db in
            try await makeUser(app, db)
            var browser = TestBrowser()
            let answer = try await get(app, "/admin/setup/new", &browser)
            #expect(answer.status == .seeOther)
            #expect(answer.location == "/admin")
        }
    }

    @Test("setup POST redirects once a user exists")
    func setupPostRedirectsOnceAUserExists() async throws {
        try await withAuthApp { app, db in
            try await makeUser(app, db)
            var browser = TestBrowser()
            // The setup page is now a redirect with no body, so take the token from sign-in.
            _ = try await get(app, "/admin/session/new", &browser)

            let answer = try await post(
                app, "/admin/setup",
                [
                    ("displayName", "Eve"), ("email", "eve@example.com"), ("password", Self.password),
                    ("passwordConfirmation", Self.password),
                ], &browser)
            #expect(answer.status == .seeOther)
            #expect(answer.location == "/admin")
            #expect(!answer.setCookies.contains { $0.hasPrefix("session_token=") })
            #expect(try await User.count(on: db) == 1)
            #expect(try await App.Session.count(on: db) == 0)
        }
    }

    @Test("login succeeds")
    func loginSucceeds() async throws {
        try await withAuthApp { app, db in
            try await makeUser(app, db, email: "ada@example.com")
            var browser = TestBrowser()
            #expect(try await get(app, "/admin/session/new", &browser).status == .ok)
            let before = try #require(browser.cookies["form_token"])

            let answer = try await post(
                app, "/admin/session", [("email", " ADA@Example.com "), ("password", Self.password)], &browser
            )
            #expect(answer.status == .seeOther)
            #expect(answer.location == "/admin")
            #expect(
                answer.setCookies.contains { $0.hasPrefix("session_token=") && !$0.contains("Max-Age=0") })
            #expect(try await App.Session.count(on: db) == 1)

            // Sign-in resets the form token: the cookie is new, and the token
            // the sign-in page gave no longer works.
            #expect(answer.setCookies.contains { $0.hasPrefix("form_token=") && !$0.contains("Max-Age=0") })
            #expect(browser.cookies["form_token"] != before)
            let stale = try await post(app, "/admin/session", [("_method", "delete")], &browser)
            #expect(stale.status == .unprocessableEntity)
            #expect(try await App.Session.count(on: db) == 1)

            let admin = try await get(app, "/admin", &browser)
            #expect(admin.status == .ok)
            #expect(admin.body.contains("Signed in successfully."))
        }
    }

    @Test("login fails with 422 and the alert")
    func loginFails() async throws {
        try await withAuthApp { app, db in
            try await makeUser(app, db, email: "ada@example.com")
            var browser = TestBrowser()
            _ = try await get(app, "/admin/session/new", &browser)

            for (email, password) in [
                ("ada@example.com", "Wrong-Horse-99"), ("bob@example.com", Self.password),
            ] {
                let answer = try await post(
                    app, "/admin/session", [("email", email), ("password", password)], &browser)
                #expect(answer.status == .unprocessableEntity, "\(email)")
                #expect(answer.body.contains("Invalid email or password."), "\(email)")
                #expect(answer.body.contains(#"value="\#(email)""#), "\(email)")
                #expect(!answer.setCookies.contains { $0.hasPrefix("session_token=") }, "\(email)")
            }
            #expect(try await App.Session.count(on: db) == 0)
        }
    }

    @Test("the sign-in page redirects when not needed")
    func signInPageRedirectsWhenNotNeeded() async throws {
        try await withAuthApp { app, db in
            var browser = TestBrowser()
            let empty = try await get(app, "/admin/session/new", &browser)
            #expect(empty.status == .seeOther)
            #expect(empty.location == "/admin/setup/new")

            try await signIn(app, db, &browser)
            let signedIn = try await get(app, "/admin/session/new", &browser)
            #expect(signedIn.status == .seeOther)
            #expect(signedIn.location == "/admin")
        }
    }

    @Test("sign-out deletes the cookie and the session")
    func signOutDeletesTheCookieAndTheSession() async throws {
        try await withAuthApp { app, db in
            var browser = TestBrowser()
            try await signIn(app, db, &browser)
            // The page a browser lands on after sign-in carries the new token.
            #expect(try await get(app, "/admin", &browser).status == .ok)

            let answer = try await post(app, "/admin/session", [("_method", "delete")], &browser)
            #expect(answer.status == .seeOther)
            #expect(answer.location == "/admin/session/new")
            #expect(
                answer.setCookies.contains(
                    "session_token=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0; Path=/; HttpOnly; SameSite=Lax"
                ))
            #expect(answer.setCookies.contains { $0.hasPrefix("form_token=") && !$0.contains("Max-Age=0") })
            #expect(try await App.Session.count(on: db) == 0)

            let admin = try await get(app, "/admin", &browser)
            #expect(admin.status == .seeOther)
            #expect(admin.location == "/admin/session/new")
        }
    }

    @Test("sign-out without a session redirects without crashing")
    func signOutWithoutASession() async throws {
        try await withAuthApp { app, db in
            try await makeUser(app, db)
            var browser = TestBrowser()
            _ = try await get(app, "/admin/session/new", &browser)

            let answer = try await post(app, "/admin/session", [("_method", "delete")], &browser)
            #expect(answer.status == .seeOther)
            #expect(answer.location == "/admin/session/new")
        }
    }

    @Test("an expired session is signed out and its document deleted")
    func expiredSessionIsSignedOut() async throws {
        try await withAuthApp { app, db in
            var browser = TestBrowser()
            try await signIn(app, db, &browser)
            var session = try #require(try await App.Session.where().first(on: db))
            session.expiresAt = Date().addingTimeInterval(-60)
            try await session.save(on: db)

            let answer = try await get(app, "/admin", &browser)
            #expect(answer.status == .seeOther)
            #expect(answer.location == "/admin/session/new")
            #expect(
                answer.setCookies.contains { $0.hasPrefix("session_token=;") && $0.contains("Max-Age=0") })
            #expect(try await App.Session.count(on: db) == 0)
        }
    }

    @Test("a protected route redirects to setup with no users, else to sign-in with the alert")
    func protectedRouteRedirects() async throws {
        try await withAuthApp { app, db in
            var browser = TestBrowser()
            let empty = try await get(app, "/admin", &browser)
            #expect(empty.status == .seeOther)
            #expect(empty.location == "/admin/setup/new")

            try await makeUser(app, db)
            let signedOut = try await get(app, "/admin", &browser)
            #expect(signedOut.status == .seeOther)
            #expect(signedOut.location == "/admin/session/new")

            let page = try await get(app, "/admin/session/new", &browser)
            #expect(page.status == .ok)
            #expect(page.body.contains("Please sign in to continue."))
        }
    }

    @Test("email is normalized and unique in any letter case")
    func emailIsNormalizedAndUnique() async throws {
        try await withAuthApp { app, db in
            try await makeUser(app, db, email: "ada@example.com")
            var duplicate = User(displayName: "Ada Again", email: "ADA@example.com", role: .writer)
            try await duplicate.setPassword(Self.password, confirmation: nil, using: app.password.async)
            do {
                try await duplicate.create(on: db)
                Issue.record("created a second user with the same email")
            } catch let failed as ValidationFailed<User> {
                #expect(failed.errors[\.email] == ["has already been taken"])
            }

            let bo = try await makeUser(app, db, email: " Bo@X.io ")
            #expect(try await User.find(\.id, bo.id, on: db).email == "bo@x.io")
        }
    }

    @Test("an empty password keeps the old one")
    func emptyPasswordKeepsTheOldOne() async throws {
        try await withAuthApp { app, db in
            let made = try await makeUser(app, db)
            var user = try await User.find(\.id, made.id, on: db)
            let old = user.passwordDigest

            try await user.setPassword("", confirmation: "", using: app.password.async)
            #expect(user.password == nil)
            #expect(user.passwordConfirmation == nil)
            #expect(user.passwordDigest == old)

            try await user.save(on: db)
            let saved = try await User.find(\.id, made.id, on: db)
            #expect(saved.passwordDigest == old)
            #expect(try app.password.verify(Self.password, created: saved.passwordDigest))
        }
    }

    @Test("an empty password on create is blank")
    func emptyPasswordOnCreateIsBlank() async throws {
        try await withAuthApp { app, db in
            var user = User(displayName: "Ada Lovelace", email: "ada@example.com", role: .admin)
            try await user.setPassword("", confirmation: "", using: app.password.async)
            do {
                try await user.create(on: db)
                Issue.record("created a user with an empty password")
            } catch let failed as ValidationFailed<User> {
                #expect(failed.errors[\.password] == ["can't be blank"])
            }
            #expect(try await User.count(on: db) == 0)
        }
    }

    @Test("sign-in with an empty password fails 422")
    func signInWithAnEmptyPasswordFails() async throws {
        try await withAuthApp { app, db in
            var user = try await makeUser(app, db, email: "ada@example.com")
            // An update with no typed password skips the password checks.
            user.passwordDigest = try await app.password.async.hash("").get()
            try await user.save(on: db)

            var browser = TestBrowser()
            _ = try await get(app, "/admin/session/new", &browser)
            let answer = try await post(
                app, "/admin/session", [("email", "ada@example.com"), ("password", "")], &browser)
            #expect(answer.status == .unprocessableEntity)
            #expect(answer.body.contains("Invalid email or password."))
            #expect(!answer.setCookies.contains { $0.hasPrefix("session_token=") })
            #expect(try await App.Session.count(on: db) == 0)
        }
    }

    // MARK: Helpers

    /// What a test reads from a response.
    private struct Answer {
        var status: HTTPStatus
        var location: String?
        var setCookies: [String]
        var body: String
    }

    /// Boots the app, empties `users` and `sessions`, and runs `test`.
    private func withAuthApp(_ test: (Application, Database) async throws -> Void) async throws {
        try await withApp(configure: configure) { app in
            let db = try #require(app.cumulus.database.current)
            for session in try await App.Session.all(on: db) { try await session.delete(on: db) }
            for user in try await User.all(on: db) { try await user.delete(on: db) }
            try await test(app, db)
        }
    }

    /// Creates a user with the test password, as seeds would.
    @discardableResult
    private func makeUser(_ app: Application, _ db: Database, email: String = "ada@example.com") async throws
        -> User
    {
        var user = User(displayName: "Ada Lovelace", email: email, role: .admin)
        try await user.setPassword(Self.password, confirmation: Self.password, using: app.password.async)
        try await user.create(on: db)
        return user
    }

    /// Makes a user and signs `browser` in as them.
    private func signIn(_ app: Application, _ db: Database, _ browser: inout TestBrowser) async throws {
        try await makeUser(app, db)
        _ = try await get(app, "/admin/session/new", &browser)
        let answer = try await post(
            app, "/admin/session", [("email", "ada@example.com"), ("password", Self.password)], &browser)
        #expect(answer.status == .seeOther)
    }

    /// A GET with the browser's cookies; the browser takes in the answer.
    private func get(_ app: Application, _ path: String, _ browser: inout TestBrowser) async throws -> Answer
    {
        try await send(app, .GET, path, headers: browser.headers, body: nil, &browser)
    }

    /// A URL-encoded POST with the browser's cookies and form token.
    private func post(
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
                setCookies: response.headers[.setCookie], body: response.body.string)
        }
        return try #require(answer)
    }
}

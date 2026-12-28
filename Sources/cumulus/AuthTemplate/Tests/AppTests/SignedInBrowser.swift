import CumulusData
import CumulusTesting
import Testing
import Vapor
import VaporTesting

@testable import App

/// Runs `test` with a browser that has signed in as a new admin, for routes
/// behind `RequireAuthentication`:
///
/// ```swift
/// try await withSignedInBrowser(app, db) { browser in
///     let headers = browser.headers  // the session's cookie
/// }
/// ```
///
/// It empties `users` and `sessions` first and keeps them to itself until
/// `test` returns (see `withUsers`), so do not nest two of these.
///
/// Rails analogue: `sign_in_as(user)` in the generated
/// `test/test_helpers/session_test_helper.rb`.
func withSignedInBrowser(
    _ app: Application, _ db: Database, _ test: (inout TestBrowser) async throws -> Void
) async throws {
    try await withUsers(db) {
        // Every test counts as one visitor to the sign-in limit.
        try await app.cumulus.rateLimits.reset(named: "sign-in")
        let password = "Correct-Horse-9"
        var user = User(displayName: "Ada Lovelace", email: "ada@example.com", role: .admin)
        try await user.setPassword(password, confirmation: password, using: app.cumulus.passwordHasher)
        try await user.create(on: db)

        var browser = TestBrowser()
        let page = Routes.adminSession.newPath().description
        try await app.testing().test(.GET, page, headers: browser.headers) { response in
            browser.absorb(response.headers, body: response.body)
        }
        var headers = browser.headers
        headers.replaceOrAdd(name: .contentType, value: "application/x-www-form-urlencoded")
        let body = ByteBuffer(string: "email=ada%40example.com&password=\(password)")
        let session = Routes.adminSession.path().description
        try await app.testing().test(.POST, session, headers: headers, body: body) { response in
            browser.absorb(response.headers, body: response.body)
            try #require(response.status == .seeOther, "sign-in answered \(response.status)")
        }
        try await test(&browser)
    }
}

/// Empties `users` and `sessions`, then runs `test` while no other test uses
/// them. Swift Testing runs suites side by side against one database, and
/// setup is offered only while there are no users, so every test that
/// writes either collection goes through here.
func withUsers(_ db: Database, _ test: () async throws -> Void) async throws {
    await UsersTurn.shared.take()
    do {
        for session in try await App.Session.all(on: db) { try await session.delete(on: db) }
        for user in try await User.all(on: db) { try await user.delete(on: db) }
        try await test()
    } catch {
        await UsersTurn.shared.pass()
        throw error
    }
    await UsersTurn.shared.pass()
}

/// Whose turn it is to use `users` and `sessions`, first come, first served.
private actor UsersTurn {
    static let shared = UsersTurn()
    private var isTaken = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func take() async {
        guard isTaken else {
            isTaken = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func pass() {
        if waiting.isEmpty { isTaken = false } else { waiting.removeFirst().resume() }
    }
}

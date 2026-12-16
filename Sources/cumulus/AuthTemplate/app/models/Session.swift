import CumulusCore
import CumulusData
import Foundation
import Vapor

/// A signed-in browser: one per sign-in, found by the token in the signed
/// `session_token` cookie (ADR 0029 §1). Rails analogue: the `Session`
/// model `bin/rails generate authentication` writes.
///
/// It lasts 14 days. The cookie expires with it, and `resume(_:)` deletes
/// it once it has expired. Tests write `App.Session`: Vapor has a
/// `Session` too, so the plain name is ambiguous in a test file.
@Model("sessions")
struct Session {
    var id: ObjectID
    var userID: ObjectID
    /// 43 random URL-safe characters, the cookie's value.
    var token: String
    var expiresAt: Date
    var ipAddress: String?
    /// The browser's `User-Agent`, cut to 500 characters.
    var userAgent: String?
    var createdAt: Date
    var updatedAt: Date

    static var indexes: [Index<Session>] { [Index(\.token, unique: true)] }
}

extension Session {
    /// How long a session lasts.
    static let lifetime: TimeInterval = 14 * 24 * 60 * 60

    /// A new, unsaved session for `userID`, with a fresh token and the
    /// request's address and user agent. The address is `req.clientIP`,
    /// which believes `X-Forwarded-For` only from the proxies
    /// `app.cumulus.trustedProxies` names (ADR 0070 decision 7). Rails
    /// analogue: `user.sessions.create!(user_agent:, ip_address:)`, with
    /// `request.remote_ip`.
    init(userID: ObjectID, request req: Request) {
        let now = Date()
        self.init(
            id: ObjectID(), userID: userID, token: SecureToken.urlSafe(bytes: 32),
            expiresAt: now.addingTimeInterval(Self.lifetime), ipAddress: req.clientIP,
            userAgent: req.headers.first(name: .userAgent).map(Self.truncated), createdAt: now, updatedAt: now
        )
    }

    /// `userAgent` cut as Rails' `truncate(500)` cuts it: a longer value
    /// becomes its first 497 characters and `...`.
    static func truncated(_ userAgent: String) -> String {
        userAgent.count > 500 ? String(userAgent.prefix(497)) + "..." : userAgent
    }

    /// The session the request's cookie names, with its user; `nil` when
    /// there is no cookie or no such session. An expired session, or one
    /// whose user is gone, is deleted with its cookie and gives `nil`.
    /// Rails analogue: `resume_session` in `concerns/authentication.rb`.
    static func resume(_ req: Request) async throws -> (Session, User)? {
        guard let token = req.signedCookies["session_token"],
            let session = try await Session.where(\.token == token).first(on: req.db)
        else {
            return nil
        }
        guard session.expiresAt > Date(),
            let user = try await User.where(\.id == session.userID).first(on: req.db)
        else {
            try await session.delete(on: req.db)
            req.signedCookies.delete("session_token")
            return nil
        }
        return (session, user)
    }
}

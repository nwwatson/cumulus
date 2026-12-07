import CumulusCore
import CumulusData
import Vapor

/// Signs `user` in: a new session, its signed cookie, and a new form
/// token, so neither token from before sign-in still works (ADR 0029,
/// session fixation). Rails analogue: `start_new_session_for` in
/// `concerns/authentication.rb`.
func startSession(_ user: User, _ req: Request) async throws {
    var session = Session(userID: user.id, request: req)
    try await session.create(on: req.db)
    req.signedCookies.set("session_token", session.token, expires: session.expiresAt)
    req.resetFormToken()
}

/// Signs the request's browser out: deletes its session, if it has one,
/// the cookie, and the form token. It reads the cookie, never `Current`:
/// sign-out is not behind `RequireAuthentication`. Rails analogue:
/// `terminate_session`.
func endSession(_ req: Request) async throws {
    if let (session, _) = try await Session.resume(req) {
        try await session.delete(on: req.db)
    }
    req.signedCookies.delete("session_token")
    req.resetFormToken()
}

/// Lets a request through only with a live session, and sets
/// `Current.session` and `Current.user`. Without one it redirects to the
/// sign-in page with an alert, or to setup while there are no users.
/// Rails analogue: `before_action :require_authentication` (Prose's
/// `require_staff`); it checks only that someone is signed in.
struct RequireAuthentication: BeforeFilter {
    func before(_ req: Request) async throws {
        guard let (session, user) = try await Session.resume(req) else {
            guard try await User.where().exists(on: req.db) else {
                throw Abort.redirect(to: Routes.adminSetup.newPath())
            }
            req.flash.alert = "Please sign in to continue."
            throw Abort.redirect(to: Routes.adminSession.newPath())
        }
        Current.session.value = session
        Current.user.value = user
    }
}

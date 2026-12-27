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

/// Sets `Current.session` and `Current.user` when the visitor is signed in,
/// and lets every request through. Put the pages that anyone can read behind
/// it, so their layout knows who is signed in (ADR 0104). A visitor with no
/// session cookie costs no query. Rails analogue: `resume_session`.
struct ResumeSession: BeforeFilter {
    func before(_ req: Request) async throws {
        guard let (session, user) = try await Session.resume(req) else { return }
        Current.session.value = session
        Current.user.value = user
    }
}

/// Lets a request through only with a live session, and sets
/// `Current.signedInUser`, `Current.session` and `Current.user`. Without one
/// it redirects to the sign-in page with an alert, or to setup while there
/// are no users. Inside a `ResumeSession` group it uses the session that
/// filter found. Rails analogue: `before_action :require_authentication`
/// (Prose's `require_staff`); it checks only that someone is signed in.
struct RequireAuthentication: BeforeFilter {
    func before(_ req: Request) async throws {
        if let user = Current.user.value {
            Current.signedInUser.value = user
            return
        }
        guard let (session, user) = try await Session.resume(req) else {
            guard try await User.where().exists(on: req.db) else {
                throw Abort.redirect(to: Routes.adminSetup.newPath())
            }
            req.flash.alert = "Please sign in to continue."
            throw Abort.redirect(to: Routes.adminSession.newPath())
        }
        Current.session.value = session
        Current.user.value = user
        Current.signedInUser.value = user
    }
}

import CumulusCore
import CumulusData
import Vapor

extension Admin {
    /// Sign in and sign out. Rails analogue: `Admin::SessionsController`.
    struct SessionsController: Controller {
        /// The sign-in page. Rails analogue: `new`.
        func new(_ req: Request) async throws -> some AsyncResponseEncodable {
            try await redirectUnlessNeeded(req)
            return render(AdminSessionsNew(email: ""))
        }

        /// Signs in, or shows the page again with a 422 and the alert.
        /// Rails analogue: `create`.
        func create(_ req: Request) async throws -> FormOutcome {
            try await redirectUnlessNeeded(req)
            let login = try req.form(User.Login.self)
            guard let user = try await User.authenticate(login, on: req) else {
                return .invalid(
                    render(AdminSessionsNew(email: login.email), alert: "Invalid email or password."))
            }
            try await startSession(user, req)
            return .redirect(to: Routes.adminRoot.path(), notice: "Signed in successfully.")
        }

        /// Signs out, with or without a session. Rails analogue: `destroy`.
        func destroy(_ req: Request) async throws -> FormOutcome {
            try await endSession(req)
            return .redirect(to: Routes.adminSession.newPath(), notice: "Signed out successfully.")
        }

        /// Sends the browser to setup while there are no users, and to the
        /// admin when it is already signed in.
        private func redirectUnlessNeeded(_ req: Request) async throws {
            guard try await User.where().exists(on: req.db) else {
                throw Abort.redirect(to: Routes.adminSetup.newPath())
            }
            if try await Session.resume(req) != nil {
                throw Abort.redirect(to: Routes.adminRoot.path())
            }
        }
    }
}

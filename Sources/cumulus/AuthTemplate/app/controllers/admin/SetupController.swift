import CumulusCore
import CumulusData
import Vapor

extension Admin {
    /// Creates the first user, as an admin, and signs them in. Offered only
    /// while there are no users. Rails analogue: Prose's
    /// `Admin::SetupController`.
    ///
    /// Two setup requests at the same moment can both create an admin
    /// (ADR 0029, known gaps).
    struct SetupController: Controller {
        /// The setup page. Rails analogue: `new`.
        func new(_ req: Request) async throws -> some AsyncResponseEncodable {
            try await redirectIfSetUp(req)
            return render(AdminSetupNew(user: User(displayName: "", email: "", role: .admin), errors: []))
        }

        /// Creates the admin and signs in, or shows the page again with a
        /// 422 and the errors. Rails analogue: `create`.
        func create(_ req: Request) async throws -> FormOutcome {
            try await redirectIfSetUp(req)
            let setup = try req.form(User.Setup.self)
            var user = User(displayName: setup.displayName, email: setup.email, role: .admin)
            try await user.setPassword(
                setup.password, confirmation: setup.passwordConfirmation, using: req.passwordHasher)
            do {
                try await user.create(on: req.db)
            } catch let failed as ValidationFailed<User> {
                return .invalid(render(AdminSetupNew(user: user, errors: failed.errors.fullMessages)))
            }
            try await startSession(user, req)
            return .redirect(
                to: Routes.adminRoot.path(), notice: "Welcome! Your admin account has been created.")
        }

        /// Sends the browser to the admin once any user exists.
        private func redirectIfSetUp(_ req: Request) async throws {
            if try await User.where().exists(on: req.db) {
                throw Abort.redirect(to: Routes.adminRoot.path())
            }
        }
    }
}

import CumulusCore
import Vapor

extension Admin {
    /// The page a signed-in user lands on: a starting point, with the
    /// sign-out form. Rails analogue: Prose's `Admin::DashboardController`.
    struct DashboardController: Controller {
        /// Behind `RequireAuthentication`, so `Current.signedInUser` is set.
        func show(_ req: Request) async throws -> some AsyncResponseEncodable {
            render(AdminDashboardShow(user: Current.signedInUser.value))
        }
    }
}

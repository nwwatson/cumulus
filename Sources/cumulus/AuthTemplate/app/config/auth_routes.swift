import CumulusCore

/// The sign-in, sign-out and first-user setup routes `cumulus g auth`
/// generated (ADR 0029 §5). Rails analogue: the `resource :session` and
/// `namespace :admin` lines `bin/rails generate authentication` adds to
/// `config/routes.rb`.
///
/// Declaring them does not serve them: list them in `Routes.body`, inside
/// the groups that start the form token, find out who is signed in and
/// require a signed-in user:
///
/// ```swift
/// Group(before: StartFormToken(), ResumeSession()) {
///     adminSetup
///     adminSession
///     // Pages anyone can read go here, such as Root(PagesController.home).
///     Group(before: RequireAuthentication()) { adminRoot }
/// }
/// ```
///
/// They live in their own file, apart from the controllers, so no route is
/// compiled beside the action it takes (#194).
extension Routes {
    /// `/admin`. Rails analogue: `namespace :admin`.
    static let admin = Namespace("admin")

    /// `GET /admin`, the page a signed-in user lands on. Rails analogue:
    /// `admin_root_path`.
    static let adminRoot = Root(in: admin, Admin.DashboardController.show)

    /// `GET /admin/setup/new` and `POST /admin/setup`: the first user's
    /// account, offered only while there are no users.
    static let adminSetup = Resource(
        "setup", in: admin,
        new: Admin.SetupController.new, create: Admin.SetupController.create)

    /// `GET /admin/session/new`, `POST /admin/session` and
    /// `DELETE /admin/session`: sign in and sign out. Rails analogue:
    /// `resource :session`.
    static let adminSession = Resource(
        "session", in: admin,
        new: Admin.SessionsController.new, create: Admin.SessionsController.create,
        destroy: Admin.SessionsController.destroy)
}

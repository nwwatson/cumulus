import Vapor

extension Abort {
    /// An error that answers with a 303 See Other to `path`, so a
    /// ``BeforeFilter`` can send the browser to a typed route:
    ///
    /// ```swift
    /// throw Abort.redirect(to: Routes.session.newPath())
    /// ```
    ///
    /// Rails analogue: `redirect_to new_admin_session_path` inside a
    /// `before_action`. Where it differs (ADR 0010 §4): a filter cannot
    /// render or return a response, so it throws this instead, and the
    /// action never runs. Thrown from an action it answers the same way.
    public static func redirect(to path: RoutePath) -> Abort {
        redirect(to: path.description)
    }
}

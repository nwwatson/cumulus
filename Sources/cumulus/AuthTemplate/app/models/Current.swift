import CumulusCore

/// Who is signed in, for the rest of one request. Rails analogue:
/// `Current.session` and `Current.user` on `ActiveSupport::CurrentAttributes`.
///
/// `RequireAuthentication` sets both, so they can be read only in an action
/// behind it and in the page it renders. Reading either anywhere else traps
/// (ADR 0029 §3); the sign-in, sign-out and setup actions never read them.
enum Current {
    /// The signed-in session.
    static let session = RequestLocal<Session>()
    /// The signed-in user.
    static let user = RequestLocal<User>()
}

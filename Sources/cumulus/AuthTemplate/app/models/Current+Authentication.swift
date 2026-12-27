import CumulusCore

/// Who is signed in, for the rest of one request. Rails analogue:
/// `Current.session` and `Current.user`.
///
/// `session` and `user` are `nil` when nobody is signed in, so any page can
/// read them, the shared layout included (ADR 0104):
///
/// ```html
/// @if let user = Current.user.value { { user.displayName } } @else { Sign in }
/// ```
///
/// `ResumeSession` and `RequireAuthentication` set them. On a route outside
/// both they are `nil` even for someone who is signed in.
extension Current {
    /// The session, if the visitor is signed in.
    static let session = RequestLocal<Session?>(default: nil)
    /// The user, if the visitor is signed in.
    static let user = RequestLocal<User?>(default: nil)
    /// The user on a page that requires one. Only `RequireAuthentication`
    /// sets it: read it in an action behind that filter and in the page the
    /// action renders. Reading it anywhere else stops the server.
    static let signedInUser = RequestLocal<User>()
}

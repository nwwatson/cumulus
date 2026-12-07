import Vapor

/// Gives the browser a form token on the routes it guards: a before filter
/// that sets the signed `form_token` cookie to a random token when the
/// browser did not send a valid one.
///
/// Rails analogue: the session's `_csrf_token`, which Rails creates on any
/// page that calls `form_authenticity_token`. Cumulus creates it only where
/// forms are, so public pages give visitors no cookie (ADR 0029
/// decision 7). Wrap the routes that render forms:
///
/// ```swift
/// static var body: some RouteContent {
///     Group(before: StartFormToken()) {
///         adminSession
///         Group(before: RequireAuthentication()) { adminRoot }
///     }
/// }
/// ```
///
/// A page rendered behind it fills `context.csrfTokenField` and
/// `context.csrfMetaTags` with the token. The cookie has no expiry date, so
/// it ends with the browser session; `req.resetFormToken()`
/// replaces it at sign-in and sign-out. A HEAD request sets the cookie too:
/// Vapor serves HEAD from the GET route, filters and all.
///
/// Every non-GET route in the Cumulus table checks the token, whether or not
/// it is inside this filter; `Group(formToken: .skip)` opts routes out.
///
/// It throws ``SecretsError/notConfigured(feature:)``, a 500, when
/// `app.cumulus.secrets.configure()` was not called (ADR 0029 decision 1).
public struct StartFormToken: BeforeFilter {
    /// The filter. It has no options.
    public init() {}

    public func before(_ req: Request) async throws {
        guard case .ready = req.application.cumulus.secrets.state else {
            throw SecretsError.notConfigured(feature: "StartFormToken")
        }
        if req.signedCookies.incoming(FormToken.cookieName) == nil {
            req.signedCookies.set(FormToken.cookieName, SecureToken.urlSafe(bytes: 32))
        }
    }
}

extension Request {
    /// Replaces the browser's form token with a fresh one on this response.
    /// Forms already open in other tabs then fail their check until
    /// reloaded; a page rendered later in this request shows the new token.
    ///
    /// Rails analogue: `reset_csrf_token` (called by `reset_session`). Call
    /// it at sign-in and sign-out, so a token seen before cannot be used
    /// after (ADR 0029 decision 7):
    ///
    /// ```swift
    /// req.signedCookies.set("session_token", session.token, expires: session.expiresAt)
    /// req.resetFormToken()
    /// ```
    ///
    /// When `app.cumulus.secrets.configure()` was not called it logs an
    /// error and sends nothing, as any signed-cookie write does.
    public func resetFormToken() {
        signedCookies.set(FormToken.cookieName, SecureToken.urlSafe(bytes: 32))
    }
}

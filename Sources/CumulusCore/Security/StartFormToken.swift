import Vapor

/// Gives the browser a form token on the routes it guards: a before filter
/// that sets the signed `form_token` cookie to a random token when the
/// browser did not send a valid one.
///
/// Rails analogue: the session's `_csrf_token`, which Rails creates on any
/// page that calls `form_authenticity_token`. Cumulus creates it only on the
/// routes this filter guards; routes outside it give visitors no cookie
/// (ADR 0029 decision 7). Wrap the routes that render forms:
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
/// A site with public forms, such as a subscribe form, puts its whole
/// public HTML group behind the filter, so a visitor's first page sets the
/// cookie, and keeps feeds, sitemaps and other non-HTML routes in a group
/// without it, so they set none (ADR 0041 decision 3):
///
/// ```swift
/// static var body: some RouteContent {
///     Group(before: LoadSiteContext(), StartFormToken()) {
///         root
///         Resources(create: SubscriptionsController.create)
///     }
///     Group(before: LoadSiteContext()) {
///         Get("feed.xml", FeedsController.index)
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

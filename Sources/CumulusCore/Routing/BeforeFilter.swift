import Vapor

/// Code that runs before every action in a ``Group``.
///
/// Rails analogue: `before_action`. A filter can read the request, set
/// ``RequestLocal``s the action and its template read, and throw; a thrown error (`Abort(.notFound)`, `Abort(.forbidden)`) becomes the
/// response through Vapor's error middleware and the action never runs. It
/// cannot render or return a response — the signature has no result
/// (ADR 0010 §4).
///
/// On a route declared with `acceptingBody(upTo:)` a filter runs before the
/// body is collected, so it sees no body (`req.body.data` is `nil`); it
/// decides from headers, such as a bearer token or the client's IP (ADR
/// 0070 decision 10).
///
/// ```swift
/// struct RequireSignIn: BeforeFilter {
///     func before(_ req: Request) async throws {
///         guard req.headers.bearerAuthorization != nil else { throw Abort(.unauthorized) }
///     }
/// }
/// ```
///
/// To send the browser elsewhere — Rails' `redirect_to … unless signed_in?` —
/// throw ``Abort/redirect(to:)`` with a typed path; the answer is a 303:
///
/// ```swift
/// struct RequireAdmin: BeforeFilter {
///     func before(_ req: Request) async throws {
///         guard Current.user.value != nil else { throw Abort.redirect(to: Routes.session.newPath()) }
///     }
/// }
/// ```
public protocol BeforeFilter: Sendable {
    /// Runs before the action; throw to answer the request instead.
    func before(_ req: Request) async throws
}

/// A filter that needs the application set up before it serves a request:
/// ``Application/Cumulus-swift.struct/routes(_:)`` calls ``registered(on:)``
/// once per filter type it finds in the table, after the table is
/// validated and before any route is registered.
///
/// Not app-visible API: its one conformer is CumulusData's `RateLimit`,
/// which registers its `cumulus_rate_limits` collection for `db prepare`,
/// there being no `configure` call for a rate limit (ADR 0070 decision 6,
/// ADR 0081).
package protocol RouteBootHook {
    /// Sets up what the filter needs on `application`. Called while
    /// configuring; may be called again for a second table.
    func registered(on application: Application)
}

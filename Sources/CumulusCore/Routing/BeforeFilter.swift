import Vapor

/// Code that runs before every action in a ``Group``.
///
/// Rails analogue: `before_action`. A filter can read the request, set
/// ``RequestLocal``s the action and its template read, and throw; a thrown error (`Abort(.notFound)`, `Abort(.forbidden)`) becomes the
/// response through Vapor's error middleware and the action never runs. It
/// cannot render or return a response — the signature has no result
/// (ADR 0010 §4).
///
/// ```swift
/// struct RequireSignIn: BeforeFilter {
///     func before(_ req: Request) async throws {
///         guard req.headers.bearerAuthorization != nil else { throw Abort(.unauthorized) }
///     }
/// }
/// ```
public protocol BeforeFilter: Sendable {
    /// Runs before the action; throw to answer the request instead.
    func before(_ req: Request) async throws
}

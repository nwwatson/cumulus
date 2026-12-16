import Vapor

/// The signed name list a subscription carries in its `s` query value
/// (ADR 0071 decision 6, ADR 0041). Valid for a day: long enough for a tab
/// left open overnight to reconnect after a restart.
///
/// Each token is bound to the `Broadcasts` route that signed it: its purpose
/// is ``purpose`` plus the route's path (`"cumulus turbo stream /admin/streams"`),
/// so a token signed for one route answers 403 at another, even one behind
/// weaker filters. Nothing signs or verifies one under ``purpose`` alone.
struct StreamSubscriptionToken: SignedMessage {
    // Never rename: renaming voids every subscription in open tabs, as does
    // moving a `Broadcasts` route to another path.
    static let purpose = "cumulus turbo stream"
    static let lifetime: Duration = .seconds(86_400)

    /// The stream names, in the order the controller gave them.
    let names: [String]

    /// The purpose of `route`'s tokens: ``purpose``, a space, then the
    /// route's path. The path comes from the route table, never from a
    /// request.
    static func purpose(for route: Broadcasts) -> String {
        purpose + " " + route.path
    }

    /// This name list signed for `route`.
    func sign(
        with secrets: Application.Cumulus.Secrets, for route: Broadcasts, now: Date = .now
    ) throws -> String {
        try sign(with: secrets, purpose: Self.purpose(for: route), now: now)
    }
}

extension Application.Cumulus.Secrets {
    /// The name list in `token`, or `nil` when it is not a valid token
    /// signed for `route` (see ``verify(_:as:now:)`` for the other checks).
    func verify(_ token: String, for route: Broadcasts, now: Date = .now) -> StreamSubscriptionToken? {
        verify(
            token, as: StreamSubscriptionToken.self, purpose: StreamSubscriptionToken.purpose(for: route),
            now: now)
    }
}

import Foundation

/// One fixed window of one ``RateLimit``'s count: a document of
/// `cumulus_rate_limits`, `{_id: "<name>:<ip>:<window index>", count,
/// expiresAt}` (ADR 0070 decision 6).
///
/// It exists so `db prepare` creates the collection's TTL index, which
/// removes a window once `expiresAt` has passed; `RateLimit` registers it
/// as a framework model. The stored `_id` is that string, not an
/// `ObjectID`: `id` is declared only because `Model` requires it. Nothing
/// decodes a window through this type, and nothing may query through it.
@Model("cumulus_rate_limits")
package struct RateLimitWindow {
    package var id: ObjectID
    /// Requests counted in the window.
    package var count: Int
    /// The window's end; the TTL monitor removes the document after it.
    package var expiresAt: Date

    /// `expiresAt_1`, removing a window at its end.
    package static var indexes: [Index<RateLimitWindow>] { [.expiring(\.expiresAt, afterSeconds: 0)] }
}

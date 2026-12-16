import Vapor

/// The body step of a route declared with `acceptingBody(upTo:)`,
/// registered with `body: .stream` (ADR 0070 decision 10). It runs after
/// the filters, inside the same ``RequestScope``, and before the action, so
/// a request a filter refuses (a missing token, a rate limit) is answered
/// with its body unread:
///
/// 1. A `Content-Length` over the limit is a 413, the body unread.
/// 2. The body is collected with `collect(max: limit + 1)`: Vapor refuses
///    once the bytes read reach `max`, so the limit itself passes.
/// 3. A collected body over the limit is a 413 too: `collect` returns a
///    body that arrived already collected unchecked, and a small body does
///    even on a `.stream` route (as does every body in the in-memory
///    tester).
///
/// The action then reads the body through `req.json`, `req.content` or
/// `req.body.data` as on any route.
enum DeferredBody {
    static func collect(_ req: Request, limit: Int) async throws {
        if let declared = req.headers.first(name: .contentLength).flatMap({ Int($0) }), declared > limit {
            throw Abort(.payloadTooLarge)
        }
        let collected = try await req.body.collect(max: limit + 1).get()
        if let collected, collected.readableBytes > limit {
            throw Abort(.payloadTooLarge)
        }
    }
}

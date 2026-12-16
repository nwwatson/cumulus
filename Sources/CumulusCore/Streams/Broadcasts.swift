import CumulusView
import Vapor

/// The route a page's `<turbo-stream-source>` opens: `GET <namespace>/<path>?s=…`,
/// a server-sent event stream that carries every broadcast to the names
/// its subscription was signed for (ADR 0071).
///
/// Rails analogue: the Action Cable mount and `Turbo::StreamsChannel`. The
/// divergence: it is an ordinary `GET` in the route table, so the group's
/// before filters run first, as for any page; then the signed name list in
/// `s` is verified, and a missing, altered or expired token, or one signed
/// for another purpose or another `Broadcasts` route, answers 403 before any
/// stream opens.
///
/// ```swift
/// static let admin = Namespace("admin")
/// static let adminStreams = Broadcasts("streams", in: admin)
///
/// // in body:
/// Group(before: RequireAuthentication()) {
///     adminStreams
/// }
/// ```
///
/// A controller signs the subscription and passes it to the page:
///
/// ```swift
/// let updates = try Routes.adminStreams.subscription(to: .exports, on: req)
/// ```
///
/// The response is `text/event-stream`: a `retry: 2000` preamble, one event
/// per broadcast, and a keepalive comment every 15 s. It stays open until
/// the first write after the browser leaves (at most one keepalive interval
/// later), until the subscriber falls 1,000 messages behind, or until the
/// app shuts down; `EventSource` then reconnects by itself.
public struct Broadcasts: RouteContent {
    let segments: [String]
    let file: String
    let line: Int

    /// Serves the stream at `GET /<namespace>/<path>`. Every segment is
    /// literal.
    public init(_ path: String, in namespace: Namespace, file: String = #fileID, line: Int = #line) {
        self.segments = namespace.segments + path.split(separator: "/").map(String.init)
        self.file = file
        self.line = line
    }

    /// A subscription to `names`, signed for a day, that a page renders
    /// with `<TurboStreamSource subscription={ … } />`. One subscription
    /// hears every name in it, so a page needs one connection. It opens only
    /// at this route: its signature is bound to this route's path, so
    /// another `Broadcasts` route answers it 403.
    ///
    /// Rails analogue: the signed stream name `turbo_stream_from` writes.
    /// Sign only names the viewer may hear: the page's own filters and
    /// scopes decide that, not this route's group.
    ///
    /// - Throws: ``SecretsError/notConfigured(feature:)`` when
    ///   `app.cumulus.secrets.configure()` was not called.
    ///
    /// An empty list is a programming error and traps.
    public func subscription(to names: StreamName..., on request: Request) throws -> StreamSubscription {
        try subscription(to: names, on: request)
    }

    /// A subscription to `names`, as the variadic `subscription(to:on:)`,
    /// for a list built at run time.
    public func subscription(to names: [StreamName], on request: Request) throws -> StreamSubscription {
        precondition(!names.isEmpty, "a stream subscription needs at least one StreamName")
        let token = try StreamSubscriptionToken(names: names.map(\.name))
            .sign(with: request.application.cumulus.secrets, for: self)
        // The token's alphabet is `A–Z a–z 0–9 - _ .`: no escaping (ADR 0041).
        return StreamSubscription(path: path + "?s=" + token)
    }

    /// The route's path, `/admin/streams`: where the stream is served, and
    /// what its tokens' purpose is derived from.
    var path: String {
        RoutePath.joining(segments).description
    }

    public func collect(into registrar: inout RouteRegistrar) {
        registrar.routes.append(
            PendingRoute(
                method: .GET, segments: segments.map { .constant($0) }, expectedPlaceholders: 0,
                pattern: segments.joined(separator: "/"),
                controller: "Broadcasts", action: nil, file: file, line: line,
                filters: registrar.filters, parameter: nil, constraint: nil,
                handler: RouteHandler.collection(
                    filters: registrar.filters, action: { [self] in try await subscribe($0) })))
    }

    /// Verifies that `s` was signed for this route, then answers the stream.
    /// The subscriber is registered inside the body, so a response whose
    /// body never starts leaves none behind.
    func subscribe(_ req: Request) async throws -> Response {
        guard let token = req.query[String.self, at: "s"],
            let signed = req.application.cumulus.secrets.verify(token, for: self)
        else { throw Abort(.forbidden) }
        let names = Set(signed.names.filter { !$0.isEmpty }.map(StreamName.init))
        guard !names.isEmpty else { throw Abort(.forbidden) }
        let streams = req.application.cumulus.streams
        let broker = streams.broker
        let keepalive = streams.keepaliveInterval
        let response = Response(status: .ok)
        response.headers.replaceOrAdd(name: "Content-Type", value: "text/event-stream")
        response.headers.replaceOrAdd(name: "Cache-Control", value: "no-cache")
        response.headers.replaceOrAdd(name: "X-Accel-Buffering", value: "no")
        response.body = Response.Body(managedAsyncStream: { writer in
            await ServerSentEvents.stream(names, from: broker, keepalive: keepalive, to: writer)
        })
        return response
    }
}

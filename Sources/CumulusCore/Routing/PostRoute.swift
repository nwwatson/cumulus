import Vapor

/// One `POST` route for a caller that sends no form token — a webhook, or a
/// mail provider's one-click unsubscribe POST (RFC 8058) — whose action may
/// answer with any type, a 200 page included.
///
/// Rails analogue: `post "unsubscribe" => "unsubscribes#create"` with
/// `skip_forgery_protection only: :create`.
///
/// ```swift
/// Group(formToken: .skip) {
///     Get("unsubscribe", UnsubscribesController.show)
///     PostRoute("unsubscribe", UnsubscribesController.create)   // answers 200: RFC 8058 forbids a redirect
///     PostRoute("webhooks/stripe", StripeWebhooks.receive)
/// }
/// ```
///
/// A `PostRoute` boots only inside `Group(formToken: .skip)`; anywhere else the
/// table is refused with ``RouteError/postChecksFormToken(path:file:line:)``
/// (ADR 0044). A route that checks the form token serves a browser form, and
/// Turbo requires a form to be answered with a redirect, so those routes stay
/// on ``Resource``/``Resources`` and ``FormOutcome``. A browser form posting
/// here and expecting the 200 page sets `data-turbo="false"`.
///
/// Collection actions only: the pattern has no `:placeholder`. The enclosing
/// groups' filters still run, as under every `.skip` group.
///
/// Named `PostRoute`, not `Post`, so an app whose model is `Post` keeps that
/// name unqualified in its routes and tests (ADR 0048).
public struct PostRoute<C: Controller>: RouteContent {
    let pattern: String
    let segments: [PendingRoute.Segment]
    let file: String
    let line: Int
    let action: @Sendable (Request) async throws -> Response

    // Keep this `some` initializer and the `any` one beside it separate, for
    // the reason `Get` gives (#194, #208).
    /// Serves a collection action — `(Request)`, such as
    /// `UnsubscribesController.create` — at `pattern`, which has no
    /// placeholder.
    public init(
        _ pattern: String,
        _ action: @escaping @Sendable (C) -> @Sendable (Request) async throws -> some AsyncResponseEncodable,
        file: String = #fileID, line: Int = #line
    ) {
        let bound = action(C())
        self.init(
            pattern: pattern, file: file, line: line,
            erased: { req in try await bound(req).encodeResponse(for: req) })
    }

    /// Serves a collection action declared `-> any AsyncResponseEncodable`,
    /// so it can answer with different types (a page, or a
    /// ``FormOutcome`` redirect), at `pattern`, which has no placeholder.
    public init(
        _ pattern: String,
        _ action: @escaping @Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable,
        file: String = #fileID, line: Int = #line
    ) {
        self.init(pattern: pattern, file: file, line: line, erased: RouteHandler.bind(action, to: C()))
    }

    private init(
        pattern: String, file: String, line: Int,
        erased: @escaping @Sendable (Request) async throws -> Response
    ) {
        self.pattern = pattern
        self.segments = PendingRoute.parse(pattern)
        self.file = file
        self.line = line
        self.action = erased
    }

    /// The pattern's path: `/unsubscribe`. Rails analogue: `unsubscribe_path`.
    public func path() -> RoutePath {
        RoutePath.joining(
            segments.map {
                switch $0 {
                case .constant(let value): value
                case .parameter(let name): ":\(name)"
                }
            })
    }

    public func collect(into registrar: inout RouteRegistrar) {
        var route = PendingRoute(
            method: .POST, segments: segments, expectedPlaceholders: 0, pattern: pattern,
            controller: String(describing: C.self), action: nil, file: file, line: line,
            filters: registrar.filters, parameter: nil, constraint: nil,
            handler: RouteHandler.collection(filters: registrar.filters, action: action))
        route.requiresSkippedFormToken = true
        registrar.routes.append(route)
    }
}

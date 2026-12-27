import Vapor

/// One `GET` route on a pattern of literal segments and at most one
/// `:placeholder`.
///
/// Rails analogue: `get "feed" => "feeds#index"`, plus its `*_path` helper.
/// There is no implicit `(.:format)`: write the extension into the pattern
/// (ADR 0010 §3).
///
/// ```swift
/// static let feed = Get("feed.xml", FeedsController.index)               // collection action
/// static let page = Get(":slug", PagesController.show, constraint: .slug) // member action
/// Routes.feed.path()         // "/feed.xml"
/// Routes.page.path("about")  // "/about"
/// ```
///
/// A collection action takes no placeholder and a member action exactly one;
/// a mismatch is a ``RouteError/placeholderCount(pattern:expected:found:file:line:)``
/// at boot.
///
/// ## Choosing a route by the `Accept` header
///
/// `accepts:` lets a second route share a path. It is chosen when the
/// request's `Accept` header names one of the types; the plain route on the
/// path (a `Get`, `Root` or a resource's action) answers everything else,
/// wherever either is declared (ADR 0103):
///
/// ```swift
/// static let postObject = Get(
///     "posts/:slug", ActivityPub.ObjectsController.show, accepts: [.activityJSON, .ldJSON])
///
/// Group(before: RequireFederation(), errors: .json) { postObject }
/// Group(before: LoadSiteContext(), StartFormToken()) { posts }
/// ```
///
/// - A wildcard (`*/*`, `application/*`) and a missing header go to the plain
///   route. Parameters and `q` are ignored.
/// - The choice comes first: only the chosen route's param check, filters and
///   action run, and if it answers 404, that is the answer.
/// - With no plain route on the path, a request that names none of the types
///   is a 404.
/// - `Vary: Accept` is added to every response the routes on the path return.
///   An error page Vapor's `ErrorMiddleware` renders does not carry it.
/// - Routes that share a path go in one `routes(_:)` table, and no type may
///   appear in two of them: ``RouteError/duplicate(method:path:)`` at boot.
///
/// Rails analogue: a route's `constraints: ->(request) { … }`. The
/// divergence: it takes types, not a closure, so an overlap is refused at
/// boot, `cumulus routes` prints the types and `Vary` is set.
public struct Get<C: Controller, P: Sendable>: RouteContent {
    let pattern: String
    let segments: [PendingRoute.Segment]
    let expectedPlaceholders: Int
    let parameter: String?
    let constraint: ParamConstraint?
    let accepts: [HTTPMediaType]
    let file: String
    let line: Int
    /// Builds the handler from the enclosing filters and the placeholder's
    /// name, in the generic context that knows how to parse `P`.
    let makeHandler:
        @Sendable (_ filters: [any BeforeFilter], _ placeholder: String) ->
            @Sendable (Request) async throws ->
            Response

    public func collect(into registrar: inout RouteRegistrar) {
        let placeholder =
            segments.lazy.compactMap { segment -> String? in
                if case .parameter(let name) = segment { name } else { nil }
            }.first ?? ""
        registrar.routes.append(
            PendingRoute(
                method: .GET, segments: segments, expectedPlaceholders: expectedPlaceholders,
                pattern: pattern,
                controller: String(describing: C.self), action: nil, file: file, line: line,
                filters: registrar.filters, parameter: parameter, constraint: constraint,
                accepts: accepts, handler: makeHandler(registrar.filters, placeholder)))
    }
}

extension Get where P == Void {
    // Keep this `some` initializer and the `any` one beside it separate; do
    // not merge them. With only the `any` one, Swift 6.2.4 on Linux never
    // finishes compiling a route declared in the same file as an action that
    // returns `some AsyncResponseEncodable` over a private type (over any of
    // the module's types in a release build; #194, #208). The tripwire is
    // RequestLocalTests.swift: do not edit it to make such a merge build.
    /// Serves a collection action — `(Request)`, such as
    /// `FeedsController.index` — at `pattern`, which has no placeholder.
    public init(
        _ pattern: String,
        _ action: @escaping @Sendable (C) -> @Sendable (Request) async throws -> some AsyncResponseEncodable,
        accepts: [HTTPMediaType] = [], file: String = #fileID, line: Int = #line
    ) {
        let bound = action(C())
        let erased: @Sendable (Request) async throws -> Response = { req in
            try await bound(req).encodeResponse(for: req)
        }
        self.init(
            pattern: pattern, segments: PendingRoute.parse(pattern), expectedPlaceholders: 0, parameter: nil,
            constraint: nil, accepts: accepts, file: file, line: line,
            makeHandler: { filters, _ in RouteHandler.collection(filters: filters, action: erased) })
    }

    /// Serves a collection action declared `-> any AsyncResponseEncodable`,
    /// so it can answer with different types, at `pattern`, which has no
    /// placeholder (#168).
    public init(
        _ pattern: String,
        _ action: @escaping @Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable,
        accepts: [HTTPMediaType] = [], file: String = #fileID, line: Int = #line
    ) {
        let erased = RouteHandler.bind(action, to: C())
        self.init(
            pattern: pattern, segments: PendingRoute.parse(pattern), expectedPlaceholders: 0, parameter: nil,
            constraint: nil, accepts: accepts, file: file, line: line,
            makeHandler: { filters, _ in RouteHandler.collection(filters: filters, action: erased) })
    }

    /// The pattern's path: `/feed.xml`. Rails analogue: `feed_path`.
    public func path() -> RoutePath {
        RoutePath.joining(
            segments.map {
                switch $0 {
                case .constant(let value): value
                case .parameter(let name): ":\(name)"
                }
            })
    }
}

extension Get where P: LosslessStringConvertible {
    // Keep this `some` initializer and the `any` one beside it separate; do
    // not merge them. With only the `any` one, Swift 6.2.4 on Linux never
    // finishes compiling a route declared in the same file as an action that
    // returns `some AsyncResponseEncodable` over a private type (over any of
    // the module's types in a release build; #194, #208). The tripwire is
    // RequestLocalTests.swift: do not edit it to make such a merge build.
    /// Serves a member action — `(Request, P)`, such as
    /// `PagesController.show` — at `pattern`, whose one `:placeholder` is
    /// parsed as `P`. A value that fails `constraint` or does not parse is a
    /// 404, and no filter runs.
    public init(
        _ pattern: String,
        _ action:
            @escaping @Sendable (C) -> @Sendable (Request, P) async throws -> some AsyncResponseEncodable,
        constraint: ParamConstraint? = nil, accepts: [HTTPMediaType] = [], file: String = #fileID,
        line: Int = #line
    ) {
        let bound = action(C())
        let erased: @Sendable (Request, P) async throws -> Response = { req, value in
            try await bound(req, value).encodeResponse(for: req)
        }
        self.init(
            pattern: pattern, segments: PendingRoute.parse(pattern), expectedPlaceholders: 1,
            parameter: String(describing: P.self), constraint: constraint, accepts: accepts, file: file,
            line: line,
            makeHandler: { filters, placeholder in
                RouteHandler.member(
                    placeholder: placeholder, constraint: constraint, filters: filters, action: erased)
            })
    }

    /// Serves a member action declared `-> any AsyncResponseEncodable`, so
    /// it can answer with different types, at `pattern`, whose one
    /// `:placeholder` is parsed as `P` (#168). A value that fails
    /// `constraint` or does not parse is a 404, and no filter runs.
    public init(
        _ pattern: String,
        _ action:
            @escaping @Sendable (C) -> @Sendable (Request, P) async throws -> any AsyncResponseEncodable,
        constraint: ParamConstraint? = nil, accepts: [HTTPMediaType] = [], file: String = #fileID,
        line: Int = #line
    ) {
        let erased = RouteHandler.bind(action, to: C())
        self.init(
            pattern: pattern, segments: PendingRoute.parse(pattern), expectedPlaceholders: 1,
            parameter: String(describing: P.self), constraint: constraint, accepts: accepts, file: file,
            line: line,
            makeHandler: { filters, placeholder in
                RouteHandler.member(
                    placeholder: placeholder, constraint: constraint, filters: filters, action: erased)
            })
    }

    /// The pattern's path with its placeholder replaced by `value`,
    /// percent-encoded: `Routes.page.path("about")` → `/about`. Rails
    /// analogue: `page_path(slug)`.
    public func path(_ value: P) -> RoutePath {
        RoutePath.joining(
            segments.map {
                switch $0 {
                case .constant(let constant): constant
                case .parameter: RoutePath.encodeSegment(value.description)
                }
            })
    }
}

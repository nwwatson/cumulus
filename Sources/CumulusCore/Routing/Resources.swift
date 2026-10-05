import Vapor

/// A RESTful resource: the routes for the actions you pass, and their path
/// helpers.
///
/// Rails analogue: `resources :posts, only: [:index, :show], param: :slug`.
/// There is no `only:` — each action is a labelled method reference, so a
/// route you leave out does not exist and an action the controller lacks is
/// a compile error (ADR 0010 §1). The path segment is the controller's name
/// minus `Controller`, snake-cased: `PostsController` → `posts`.
///
/// ```swift
/// static let posts = Resources(param: "slug", index: PostsController.index, show: PostsController.show)
/// static let tags = Resources(param: "slug", show: TagsController.show)
/// Routes.posts.path()           // "/posts"         — posts_path
/// Routes.posts.path(post.slug)  // "/posts/a-slug"  — post_path(post)
/// ```
///
/// A member action takes the param as its typed second argument —
/// `func show(_ req: Request, slug: String)` — and a value that does not
/// parse as `P` is a 404 before any filter runs (ADR 0010 §2).
public struct Resources<C: Controller, P: LosslessStringConvertible & Sendable>: RouteContent {
    let segment: String
    let param: String
    let index: (@Sendable (Request) async throws -> Response)?
    let show: (@Sendable (Request, P) async throws -> Response)?
    let file: String
    let line: Int

    /// Serves `index` at `GET /<segment>` and `show` at
    /// `GET /<segment>/:<param>`; leave one out and that route does not exist.
    /// `param` names the URL placeholder (display and Vapor's parameter key),
    /// not the action's argument. `file` and `line` locate the declaration
    /// in `app.cumulus.routeTable`.
    public init(
        param: String = "id",
        index: (@Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable)? = nil,
        show: (@Sendable (C) -> @Sendable (Request, P) async throws -> any AsyncResponseEncodable)? = nil,
        file: String = #fileID, line: Int = #line
    ) {
        let controller = C()
        self.segment = Self.segment
        self.param = param
        self.file = file
        self.line = line
        self.index = index.map { action in
            let bound = action(controller)
            return { req in try await bound(req).encodeResponse(for: req) }
        }
        self.show = show.map { action in
            let bound = action(controller)
            return { req, value in try await bound(req, value).encodeResponse(for: req) }
        }
    }

    /// The path segment: the controller's name minus `Controller`,
    /// snake-cased.
    static var segment: String {
        var name = String(describing: C.self)
        let suffix = "Controller"
        if name.hasSuffix(suffix), name.count > suffix.count { name.removeLast(suffix.count) }
        return name.underscored
    }

    /// The collection path: `/posts`. Rails analogue: `posts_path`. In debug
    /// builds, asserts that the resource has a collection action — a link to
    /// a resource with no `index` would 404 (ADR 0010 §7).
    public func path() -> RoutePath {
        assert(index != nil, "\(C.self) has no index action in this Resources; /\(segment) is not served")
        return RoutePath.joining([segment])
    }

    /// A member path, `value` percent-encoded: `/posts/hello-world`. Rails
    /// analogue: `post_path(post)`.
    public func path(_ value: P) -> RoutePath {
        RoutePath.joining([segment, RoutePath.encodeSegment(value.description)])
    }

    public func collect(into registrar: inout RouteRegistrar) {
        let controller = String(describing: C.self)
        if let index {
            registrar.routes.append(
                PendingRoute(
                    method: .GET, segments: [.constant(segment)], expectedPlaceholders: 0, pattern: segment,
                    controller: controller, action: "index", file: file, line: line,
                    filters: registrar.filters, parameter: nil, constraint: nil,
                    handler: RouteHandler.collection(filters: registrar.filters, action: index)))
        }
        if let show {
            registrar.routes.append(
                PendingRoute(
                    method: .GET, segments: [.constant(segment), .parameter(param)], expectedPlaceholders: 1,
                    pattern: "\(segment)/:\(param)", controller: controller, action: "show", file: file,
                    line: line, filters: registrar.filters, parameter: String(describing: P.self),
                    constraint: nil,
                    handler: RouteHandler.member(
                        placeholder: param, constraint: nil, filters: registrar.filters, action: show)))
        }
    }
}

extension Resources where P == String {
    /// Serves a collection action only: `Resources(index:
    /// AuthorsController.index)`. With no member action there is nothing to
    /// infer `P` from, so this overload fixes it to `String`.
    public init(
        index: @escaping @Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable,
        file: String = #fileID, line: Int = #line
    ) {
        self.init(param: "id", index: index, show: nil, file: file, line: line)
    }
}

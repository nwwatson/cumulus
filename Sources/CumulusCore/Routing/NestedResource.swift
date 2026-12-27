import Vapor

/// A thing there is one of per member of a ``Resources``, such as a reader's
/// love on a post: `create`, `show` and `destroy` routes under the parent's
/// member path, and their path helper.
///
/// Rails analogue:
/// `resources :posts do resource :love, only: [:create, :destroy] end`,
/// with `post_love_path(post)`; a read page is
/// `resource :dashboard, only: [:show]`, with `post_dashboard_path(post)`.
///
/// ```swift
/// static let posts = Resources(param: "slug", index: PostsController.index, show: PostsController.show)
/// static let love = NestedResource(
///     "love", under: posts,
///     create: LovesController.create,
///     destroy: LovesController.destroy)
/// Routes.love.path(post.slug)  // "/posts/<slug>/love"
/// static let dashboard = NestedResource("dashboard", under: posts, show: DashboardController.show)
/// ```
///
/// It serves `POST` (create), `GET` (show) and `DELETE` (destroy) at
/// `<parent base>/:<parent param>/<name>` (ADR 0064 decision 2). Every action
/// takes the parent's value: `show` is `(Request, Q) -> any
/// AsyncResponseEncodable` (an action declared `-> some
/// AsyncResponseEncodable` is accepted) and needs no form token; `create` and
/// `destroy` are `(Request, Q) -> any WriteResponse` (a ``FormOutcome``, or a
/// ``JSONResponse``, ADR 0070). A value that does not parse is a 404 before
/// any filter runs. The URL has no placeholder of its own, so there is no
/// `param:`. The name is written out because Cumulus has no singularizer
/// (ADR 0027 decision 1); it is literal and a `/` in it makes more than one
/// segment.
///
/// A browser form reaches `destroy` with a POST whose URL-encoded body has
/// `_method=delete` (ADR 0027 decision 2). Both writes check the form token
/// unless the route is listed under `Group(formToken: .skip)`. Filters are
/// those of the group the route is listed in, not the parent's: list it
/// beside the parent.
///
/// `new`, `edit` and `update` do not exist; they are added when a port needs
/// them (ADR 0064 decision 2).
public struct NestedResource<C: Controller, Q: LosslessStringConvertible & Sendable>: RouteContent {
    /// The parent's base: its namespace's segments, then its own.
    let base: [String]
    /// The parent's placeholder name.
    let parentParam: String
    /// The literal segments after the parent's value.
    let name: [String]
    let create: (@Sendable (Request, Q) async throws -> Response)?
    let show: (@Sendable (Request, Q) async throws -> Response)?
    let destroy: (@Sendable (Request, Q) async throws -> Response)?
    let file: String
    let line: Int

    /// Serves, under `<parent>/:<parent param>/<name>`: `create` at `POST`,
    /// `show` at `GET`, `destroy` at `DELETE`. Leave an action out and its
    /// route does not exist. `name` is literal. `file` and `line` locate the
    /// declaration in `app.cumulus.routeTable`.
    public init<Parent: Controller>(
        _ name: String,
        under parent: Resources<Parent, Q>,
        create: (@Sendable (C) -> @Sendable (Request, Q) async throws -> any WriteResponse)? = nil,
        show: (@Sendable (C) -> @Sendable (Request, Q) async throws -> any AsyncResponseEncodable)? = nil,
        destroy: (@Sendable (C) -> @Sendable (Request, Q) async throws -> any WriteResponse)? = nil,
        file: String = #fileID, line: Int = #line
    ) {
        let controller = C()
        self.base = parent.base
        self.parentParam = parent.param
        self.name = name.split(separator: "/").map(String.init)
        self.create = create.map { RouteHandler.bind($0, to: controller) }
        self.show = show.map { RouteHandler.bind($0, to: controller) }
        self.destroy = destroy.map { RouteHandler.bind($0, to: controller) }
        self.file = file
        self.line = line
    }

    /// The resource's path under one parent, `parent` percent-encoded:
    /// `/posts/hello-world/love`. Rails analogue: `post_love_path(post)`. Logs
    /// an error unless an action is served there.
    public func path(_ parent: Q) -> RoutePath {
        if create == nil && show == nil && destroy == nil {
            UnservedPath.report("\(C.self) has no action in this NestedResource", file: file, line: line)
        }
        return RoutePath.joining(base + [RoutePath.encodeSegment(parent.description)] + name)
    }

    public func collect(into registrar: inout RouteRegistrar) {
        let filters = registrar.filters
        let segments: [PendingRoute.Segment] =
            base.map { .constant($0) } + [.parameter(parentParam)] + name.map { .constant($0) }
        func add(_ method: HTTPMethod, _ role: String?, _ handler: @escaping RouteHandler.Handler) {
            registrar.routes.append(
                PendingRoute(
                    method: method, segments: segments, expectedPlaceholders: 1,
                    pattern: String(PendingRoute.display(segments).dropFirst()),
                    controller: String(describing: C.self), action: role, file: file, line: line,
                    filters: filters, parameter: String(describing: Q.self), constraint: nil,
                    listed: role != nil, handler: handler))
        }
        func member(
            _ action: (@Sendable (Request, Q) async throws -> Response)?
        ) -> RouteHandler.Handler? {
            action.map {
                RouteHandler.member(placeholder: parentParam, constraint: nil, filters: filters, action: $0)
            }
        }

        let createHandler = member(create)
        let destroyHandler = member(destroy)
        let post = MethodOverride.handler(create: createHandler, destroy: destroyHandler)
        if createHandler != nil { add(.POST, "create", post) }
        if let showHandler = member(show) { add(.GET, "show", showHandler) }
        if let destroyHandler { add(.DELETE, "destroy", destroyHandler) }
        if createHandler == nil && destroyHandler != nil { add(.POST, nil, post) }
    }
}

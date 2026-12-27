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
///
/// A member whose value is `new` has no `show` URL (`/posts/new` is the
/// form), but with `new` and `edit` both declared, `GET /posts/new/edit`
/// reaches `edit` with `"new"` (ADR 0037); Rails gets there by fall-through.
///
/// `create`, `update` and `destroy` return ``FormOutcome``, or
/// ``JSONResponse`` for a JSON client: any ``WriteResponse``, so a plain
/// page does not compile (ADR 0027 decision 4, ADR 0070 decision 2). A browser
/// form can only POST, so a POST to the member path whose form body has
/// `_method` reaches `update` (`patch`, `put`) or `destroy` (`delete`),
/// behind the same filters (ADR 0027 decision 2). The body is URL-encoded,
/// or multipart after ``acceptingUploads(upTo:)``. After
/// ``acceptingBody(upTo:)`` there is no `_method`: an API client sends
/// PATCH, PUT and DELETE.
public struct Resources<C: Controller, P: LosslessStringConvertible & Sendable>: RouteContent {
    /// The namespace's segments, then the controller's.
    let base: [String]
    let param: String
    let index: RouteHandler.Handler?
    let new: RouteHandler.Handler?
    let create: RouteHandler.Handler?
    let show: (@Sendable (Request, P) async throws -> Response)?
    let edit: (@Sendable (Request, P) async throws -> Response)?
    let update: (@Sendable (Request, P) async throws -> Response)?
    let destroy: (@Sendable (Request, P) async throws -> Response)?
    let file: String
    let line: Int
    /// Set by ``acceptingUploads(upTo:)``.
    var uploadLimit: Int?
    /// Set by ``acceptingBody(upTo:)``.
    var bodyLimit: Int?
    /// Set by ``before(_:except:)`` and ``before(_:only:)``, in order.
    var actionFilters: [ActionFilter] = []

    /// Serves, under `/<segment>`: `index` at `GET`, `new` at `GET /new`,
    /// `create` at `POST`, `show` at `GET /:<param>`, `edit` at
    /// `GET /:<param>/edit`, `update` at `PATCH` and `PUT /:<param>`,
    /// `destroy` at `DELETE /:<param>`. Leave an action out and its route
    /// does not exist. `/new` always means `new`, never a param; the one
    /// exception is `GET /new/edit`, which, when both `new` and `edit` are
    /// declared, is `edit` with the value `"new"` and is not a `routeTable`
    /// row (ADR 0037).
    ///
    /// `namespace` goes in front of every path. `param` names the URL
    /// placeholder (display and Vapor's parameter key), not the action's
    /// argument. `file` and `line` locate the declaration in
    /// `app.cumulus.routeTable`.
    public init(
        in namespace: Namespace? = nil,
        param: String = "id",
        index: (@Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable)? = nil,
        new: (@Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable)? = nil,
        create: (@Sendable (C) -> @Sendable (Request) async throws -> any WriteResponse)? = nil,
        show: (@Sendable (C) -> @Sendable (Request, P) async throws -> any AsyncResponseEncodable)? = nil,
        edit: (@Sendable (C) -> @Sendable (Request, P) async throws -> any AsyncResponseEncodable)? = nil,
        update: (@Sendable (C) -> @Sendable (Request, P) async throws -> any WriteResponse)? = nil,
        destroy: (@Sendable (C) -> @Sendable (Request, P) async throws -> any WriteResponse)? = nil,
        file: String = #fileID, line: Int = #line
    ) {
        let controller = C()
        self.base = (namespace?.segments ?? []) + [Self.segment]
        self.param = param
        self.file = file
        self.line = line
        self.index = index.map { RouteHandler.bind($0, to: controller) }
        self.new = new.map { RouteHandler.bind($0, to: controller) }
        self.create = create.map { RouteHandler.bind($0, to: controller) }
        self.show = show.map { RouteHandler.bind($0, to: controller) }
        self.edit = edit.map { RouteHandler.bind($0, to: controller) }
        self.update = update.map { RouteHandler.bind($0, to: controller) }
        self.destroy = destroy.map { RouteHandler.bind($0, to: controller) }
    }

    /// The path segment: the controller's name minus `Controller`,
    /// snake-cased.
    static var segment: String {
        var name = String(describing: C.self)
        let suffix = "Controller"
        if name.hasSuffix(suffix), name.count > suffix.count { name.removeLast(suffix.count) }
        return name.underscored
    }

    /// The collection path: `/posts`. Rails analogue: `posts_path`. Logs
    /// an error unless the resource has an `index` or a `create` — a
    /// link to a resource with neither is a 404 (ADR 0108).
    public func path() -> RoutePath {
        if index == nil && create == nil {
            UnservedPath.report(
                "\(C.self) has no index or create action in this Resources; /\(base.joined(separator: "/")) is not served",
                file: file, line: line)
        }
        return RoutePath.joining(base)
    }

    /// A member path, `value` percent-encoded: `/posts/hello-world`. Rails
    /// analogue: `post_path(post)`.
    public func path(_ value: P) -> RoutePath {
        RoutePath.joining(base + [RoutePath.encodeSegment(value.description)])
    }

    /// The new form's path: `/posts/new`. Rails analogue: `new_post_path`.
    /// Logs an error unless `new` is declared.
    public func newPath() -> RoutePath {
        if new == nil {
            UnservedPath.report("\(C.self) has no new action in this Resources", file: file, line: line)
        }
        return RoutePath.joining(base + ["new"])
    }

    /// A member's edit form, `value` percent-encoded:
    /// `/posts/hello-world/edit`. Rails analogue: `edit_post_path(post)`. Logs
    /// an error unless `edit` is declared. `editPath("new")` is
    /// `/posts/new/edit` and is served (ADR 0037).
    public func editPath(_ value: P) -> RoutePath {
        if edit == nil {
            UnservedPath.report("\(C.self) has no edit action in this Resources", file: file, line: line)
        }
        return RoutePath.joining(base + [RoutePath.encodeSegment(value.description), "edit"])
    }

    /// Accepts `multipart/form-data` bodies of up to `limit` on this
    /// resource's POST, PATCH and PUT routes, the `_method` POST included,
    /// never on GET or DELETE (ADR 0069 decision 4, ADR 0079): a file input
    /// reaches the action as an ``UploadedFile`` field of its Draft. Every
    /// other route keeps the 1 MiB form limit and answers a multipart body
    /// with a 415.
    ///
    /// ```swift
    /// static let adminPosts = Resources(
    ///     in: admin, param: "slug", edit: Admin.PostsController.edit,
    ///     update: Admin.PostsController.update
    /// ).acceptingUploads(upTo: "10mb")
    /// ```
    ///
    /// The body is read whole before the form token, `_method`, the filters
    /// and the action. File parts are spooled to `storage/tmp/uploads/` and
    /// removed when the request ends; text parts are kept in memory, 1 MiB
    /// together at most. So an unauthenticated request costs at most
    /// `limit` in disk writes. In memory it costs at most 1 MiB of text parts
    /// and file-part names and types, plus 16 KiB of header bytes for the part
    /// being read, plus Vapor's buffered chunks (high-water mark 20), plus the
    /// reader's own copies of the chunk it is handling: a few times that one
    /// chunk's size, whatever the route's limit, freed before the next chunk is
    /// read. A body over `limit` is a 413 before any filter runs. A URL-encoded
    /// or JSON body is still collected up to 1 MiB.
    ///
    /// Rails analogue: none in Rails itself, which parses multipart on every
    /// route; the limit is nginx's `client_max_body_size` for one location.
    public func acceptingUploads(upTo limit: ByteCount) -> Self {
        var copy = self
        copy.uploadLimit = limit.value
        return copy
    }

    /// Collects a body of up to `limit` on this resource's POST, PATCH and PUT
    /// routes, never on GET or DELETE, *after* the filters,
    /// for a large JSON body from an authenticated client, such as MCP's
    /// 16 MiB (ADR 0070 decision 10). Every other route collects at most
    /// 1 MiB before anything runs.
    ///
    /// ```swift
    /// static let documents = Resources(in: api, create: Api.DocumentsController.create)
    ///     .acceptingBody(upTo: "16mb")
    /// ```
    ///
    /// The route streams its body; the filters run with the body unread
    /// (`req.body.data` is `nil` in a filter), so a request a `RateLimit`
    /// or a token filter refuses never makes the server hold it. Then a
    /// `Content-Length` or a body over `limit` is a 413, and the action
    /// reads the body with `req.json` as on any route. It boots only inside
    /// `Group(formToken: .skip)`, and not beside ``acceptingUploads(upTo:)``
    /// (``RouteError/bodyChecksFormToken(path:file:line:)``,
    /// ``RouteError/bodyAndUploads(path:file:line:)``).
    ///
    /// Rails analogue: none in Rails itself, which reads the body before
    /// any `before_action`; Prose's MCP controller checks
    /// `MAX_REQUEST_BYTES` in the action.
    ///
    /// Such a resource serves API clients, which send real PATCH, PUT and
    /// DELETE: `create` takes POST directly, `_method` is never read, and
    /// there is no `_method` POST at the member path (ADR 0081).
    public func acceptingBody(upTo limit: ByteCount) -> Self {
        var copy = self
        copy.bodyLimit = limit.value
        return copy
    }

    /// Runs `filters` before every action except the ones named, after the
    /// filters of the groups this resource is listed in (ADR 0108).
    ///
    /// ```swift
    /// static let posts = Resources(index: PostsController.index, new: PostsController.new, …)
    ///     .before(RequireAuthentication(), except: .index, .show)
    /// ```
    ///
    /// An action added to the resource later is behind the filters until it
    /// is named here. A form's `_method` POST runs the filters of `update` or
    /// `destroy`. For a filter on every action, use a ``Group``.
    ///
    /// Rails analogue: `before_action :require_authentication,
    /// except: %i[index show]`, written with the routes rather than in the
    /// controller; a misspelt action does not compile.
    public func before(_ filters: any BeforeFilter..., except actions: ResourceAction...) -> Self {
        adding(filters, to: Set(ResourceAction.allCases).subtracting(actions))
    }

    /// Runs `filters` before the actions named and no other, after the
    /// filters of the groups this resource is listed in (ADR 0108).
    ///
    /// ```swift
    /// static let posts = Resources(…).before(RequireAdmin(), only: .destroy)
    /// ```
    ///
    /// Rails analogue: `before_action :require_admin, only: :destroy`.
    public func before(_ filters: any BeforeFilter..., only actions: ResourceAction...) -> Self {
        adding(filters, to: Set(actions))
    }

    private func adding(_ filters: [any BeforeFilter], to actions: Set<ResourceAction>) -> Self {
        var copy = self
        copy.actionFilters += filters.map { ActionFilter(filter: $0, actions: actions) }
        return copy
    }

    public func collect(into registrar: inout RouteRegistrar) {
        let shared = registrar.filters
        func filters(_ role: ResourceAction) -> [any BeforeFilter] {
            shared + actionFilters.filter { $0.actions.contains(role) }.map(\.filter)
        }
        func collection(
            _ role: ResourceAction, _ action: RouteHandler.Handler?, deferred: Int? = nil
        ) -> RouteHandler.Handler? {
            action.map { RouteHandler.collection(filters: filters(role), deferredBody: deferred, action: $0) }
        }
        func member(
            _ role: ResourceAction, _ action: (@Sendable (Request, P) async throws -> Response)?,
            deferred: Int? = nil
        ) -> RouteHandler.Handler? {
            action.map {
                RouteHandler.member(
                    placeholder: param, constraint: nil, filters: filters(role), deferredBody: deferred,
                    action: $0)
            }
        }
        func add(
            _ method: HTTPMethod, _ suffix: [PendingRoute.Segment], _ role: ResourceAction,
            listed: Bool = true,
            _ handler: RouteHandler.Handler?
        ) {
            guard let handler else { return }
            let segments = base.map { .constant($0) } + suffix
            let isMember = suffix.contains(.parameter(param))
            var route = PendingRoute(
                method: method, segments: segments, expectedPlaceholders: isMember ? 1 : 0,
                pattern: String(PendingRoute.display(segments).dropFirst()),
                controller: String(describing: C.self), action: listed ? role.rawValue : nil, file: file,
                line: line,
                filters: filters(role), parameter: isMember ? String(describing: P.self) : nil,
                constraint: nil, listed: listed, handler: handler)
            let writes = [.POST, .PATCH, .PUT].contains(method)
            route.uploadLimit = writes ? uploadLimit : nil
            route.bodyLimit = writes ? bodyLimit : nil
            registrar.routes.append(route)
        }

        add(.GET, [], .index, collection(.index, index))
        add(.GET, [.constant("new")], .new, collection(.new, new))
        if bodyLimit != nil {
            // The body is not collected before the filters, so `_method`
            // cannot be read; API clients send the real method (ADR 0081).
            add(.POST, [], .create, collection(.create, create, deferred: bodyLimit))
        } else {
            add(.POST, [], .create, collection(.create, create).map { MethodOverride.handler(create: $0) })
        }
        add(.GET, [.parameter(param)], .show, member(.show, show))
        add(.GET, [.parameter(param), .constant("edit")], .edit, member(.edit, edit))
        // ADR 0037 decision 1: `/new` is a literal and the router never
        // backtracks to `:param`, so `GET <base>/new/edit` would 404. Serve it
        // as `edit("new")` behind the same filters. GET only, this path only;
        // unlisted, so it is not a `routeTable` row.
        if new != nil, let edit {
            add(
                .GET, [.constant("new"), .constant("edit")], .edit, listed: false,
                RouteHandler.member(
                    fixed: "new", placeholder: param, filters: filters(.edit), action: edit))
        }
        add(.PATCH, [.parameter(param)], .update, member(.update, update, deferred: bodyLimit))
        add(.PUT, [.parameter(param)], .update, member(.update, update, deferred: bodyLimit))
        add(.DELETE, [.parameter(param)], .destroy, member(.destroy, destroy))
        if bodyLimit == nil, update != nil || destroy != nil {
            add(
                .POST, [.parameter(param)], update == nil ? .destroy : .update, listed: false,
                MethodOverride.handler(
                    update: member(.update, update), destroy: member(.destroy, destroy)))
        }
    }
}

extension Resources where P == String {
    /// Serves collection actions only: `Resources(index:
    /// AuthorsController.index)`. With no member action there is nothing to
    /// infer `P` from, so this overload fixes it to `String`.
    public init(
        in namespace: Namespace? = nil,
        index: (@Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable)? = nil,
        new: (@Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable)? = nil,
        create: (@Sendable (C) -> @Sendable (Request) async throws -> any WriteResponse)? = nil,
        file: String = #fileID, line: Int = #line
    ) {
        self.init(
            in: namespace, param: "id", index: index, new: new, create: create, show: nil, edit: nil,
            update: nil, destroy: nil, file: file, line: line)
    }
}

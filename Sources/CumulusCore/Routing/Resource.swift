import Vapor

/// A thing there is only one of, such as the signed-in session: the routes
/// for the actions you pass, and their path helpers.
///
/// Rails analogue: `resource :session, only: [:new, :create, :destroy]`. The
/// URL has no `:param`, so every action takes only the request. The name is
/// written out because Cumulus has no singularizer (ADR 0027 decision 1).
///
/// ```swift
/// static let session = Resource(
///     "session", new: SessionsController.new, create: SessionsController.create,
///     destroy: SessionsController.destroy)
/// Routes.session.path()     // "/session"     — session_path
/// Routes.session.newPath()  // "/session/new" — new_session_path
/// ```
///
/// A POST whose form body has `_method` reaches `update` (`patch`, `put`)
/// or `destroy` (`delete`); without one it reaches `create`. The body is
/// URL-encoded, or multipart after ``acceptingUploads(upTo:)``.
public struct Resource<C: Controller>: RouteContent {
    /// The namespace's segments, then the name's.
    let base: [String]
    let new: RouteHandler.Handler?
    let create: RouteHandler.Handler?
    let show: RouteHandler.Handler?
    let edit: RouteHandler.Handler?
    let update: RouteHandler.Handler?
    let destroy: RouteHandler.Handler?
    let file: String
    let line: Int
    /// Set by ``acceptingUploads(upTo:)``.
    var uploadLimit: Int?

    /// Serves, under `/<name>`: `new` at `GET /new`, `create` at `POST`,
    /// `show` at `GET`, `edit` at `GET /edit`, `update` at `PATCH` and `PUT`,
    /// `destroy` at `DELETE`. Leave an action out and its route does not
    /// exist. `name` is literal, and `namespace` goes in front of it. `file`
    /// and `line` locate the declaration in `app.cumulus.routeTable`.
    public init(
        _ name: String,
        in namespace: Namespace? = nil,
        new: (@Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable)? = nil,
        create: (@Sendable (C) -> @Sendable (Request) async throws -> any WriteResponse)? = nil,
        show: (@Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable)? = nil,
        edit: (@Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable)? = nil,
        update: (@Sendable (C) -> @Sendable (Request) async throws -> any WriteResponse)? = nil,
        destroy: (@Sendable (C) -> @Sendable (Request) async throws -> any WriteResponse)? = nil,
        file: String = #fileID, line: Int = #line
    ) {
        let controller = C()
        self.base = (namespace?.segments ?? []) + name.split(separator: "/").map(String.init)
        self.new = new.map { RouteHandler.bind($0, to: controller) }
        self.create = create.map { RouteHandler.bind($0, to: controller) }
        self.show = show.map { RouteHandler.bind($0, to: controller) }
        self.edit = edit.map { RouteHandler.bind($0, to: controller) }
        self.update = update.map { RouteHandler.bind($0, to: controller) }
        self.destroy = destroy.map { RouteHandler.bind($0, to: controller) }
        self.file = file
        self.line = line
    }

    /// The resource's path: `/session`. Rails analogue: `session_path`. In
    /// debug builds, asserts that an action is served there.
    public func path() -> RoutePath {
        assert(
            create != nil || show != nil || update != nil || destroy != nil,
            "\(C.self) has no action at /\(base.joined(separator: "/")) in this Resource")
        return RoutePath.joining(base)
    }

    /// The new form's path: `/session/new`. Rails analogue:
    /// `new_session_path`. In debug builds, asserts that `new` is declared.
    public func newPath() -> RoutePath {
        assert(new != nil, "\(C.self) has no new action in this Resource")
        return RoutePath.joining(base + ["new"])
    }

    /// The edit form's path: `/session/edit`. Rails analogue:
    /// `edit_session_path`. In debug builds, asserts that `edit` is declared.
    public func editPath() -> RoutePath {
        assert(edit != nil, "\(C.self) has no edit action in this Resource")
        return RoutePath.joining(base + ["edit"])
    }

    /// Accepts `multipart/form-data` bodies of up to `limit` on this
    /// resource's POST, PATCH and PUT routes, the `_method` POST included,
    /// never on GET or DELETE (ADR 0069 decision 4, ADR 0079): a file input
    /// reaches the action as an ``UploadedFile`` field of its Draft. Every
    /// other route keeps the 1 MiB form limit and answers a multipart body
    /// with a 415.
    ///
    /// ```swift
    /// static let profile = Resource(
    ///     "profile", in: admin, edit: Admin.ProfilesController.edit,
    ///     update: Admin.ProfilesController.update
    /// ).acceptingUploads(upTo: "10mb")
    /// ```
    ///
    /// The body is read whole before the form token, `_method`, the filters
    /// and the action. File parts are spooled to `storage/tmp/uploads/` and
    /// removed when the request ends; text parts are kept in memory, 1 MiB
    /// together at most. So an unauthenticated request costs at most
    /// `limit` in disk writes. In memory it costs at most 1 MiB of text
    /// parts and file-part names and types, plus 16 KiB of header bytes for
    /// the part being read, plus Vapor's buffered chunks (high-water mark
    /// 20). A body over `limit` is a 413 before any filter runs. A
    /// URL-encoded or JSON body is still collected up to 1 MiB.
    ///
    /// Rails analogue: none in Rails itself, which parses multipart on every
    /// route; the limit is nginx's `client_max_body_size` for one location.
    public func acceptingUploads(upTo limit: ByteCount) -> Self {
        var copy = self
        copy.uploadLimit = limit.value
        return copy
    }

    public func collect(into registrar: inout RouteRegistrar) {
        let filters = registrar.filters
        func filtered(_ action: RouteHandler.Handler?) -> RouteHandler.Handler? {
            action.map { RouteHandler.collection(filters: filters, action: $0) }
        }
        func add(
            _ method: HTTPMethod, _ suffix: [String], _ role: String?, _ handler: RouteHandler.Handler?
        ) {
            guard let handler else { return }
            let segments = base + suffix
            var route = PendingRoute(
                method: method, segments: segments.map { .constant($0) }, expectedPlaceholders: 0,
                pattern: segments.joined(separator: "/"), controller: String(describing: C.self),
                action: role, file: file, line: line, filters: filters, parameter: nil, constraint: nil,
                listed: role != nil, handler: handler)
            route.uploadLimit = [.POST, .PATCH, .PUT].contains(method) ? uploadLimit : nil
            registrar.routes.append(route)
        }

        let post: RouteHandler.Handler? =
            create == nil && update == nil && destroy == nil
            ? nil
            : MethodOverride.handler(
                create: filtered(create), update: filtered(update), destroy: filtered(destroy))
        add(.GET, ["new"], "new", filtered(new))
        if create != nil { add(.POST, [], "create", post) }
        add(.GET, [], "show", filtered(show))
        add(.GET, ["edit"], "edit", filtered(edit))
        add(.PATCH, [], "update", filtered(update))
        add(.PUT, [], "update", filtered(update))
        add(.DELETE, [], "destroy", filtered(destroy))
        if create == nil { add(.POST, [], nil, post) }
    }
}

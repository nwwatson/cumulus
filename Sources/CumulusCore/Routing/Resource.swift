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
/// URL-encoded, or multipart after ``acceptingUploads(upTo:)``. After
/// ``acceptingBody(upTo:)`` there is no `_method`: an API client sends
/// PATCH, PUT and DELETE.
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
    /// Set by ``acceptingBody(upTo:)``.
    var bodyLimit: Int?
    /// Set by ``before(_:except:)`` and ``before(_:only:)``, in the order
    /// written.
    var actionFilters: [ActionFilter] = []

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

    /// The resource's path: `/session`. Rails analogue: `session_path`. Logs
    /// an error unless an action is served there.
    public func path() -> RoutePath {
        if create == nil && show == nil && update == nil && destroy == nil {
            UnservedPath.report(
                "\(C.self) has no action at /\(base.joined(separator: "/")) in this Resource", file: file,
                line: line)
        }
        return RoutePath.joining(base)
    }

    /// The new form's path: `/session/new`. Rails analogue:
    /// `new_session_path`. Logs an error unless `new` is declared.
    public func newPath() -> RoutePath {
        if new == nil {
            UnservedPath.report("\(C.self) has no new action in this Resource", file: file, line: line)
        }
        return RoutePath.joining(base + ["new"])
    }

    /// The edit form's path: `/session/edit`. Rails analogue:
    /// `edit_session_path`. Logs an error unless `edit` is declared.
    public func editPath() -> RoutePath {
        if edit == nil {
            UnservedPath.report("\(C.self) has no edit action in this Resource", file: file, line: line)
        }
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
    /// static let session = Resource("session", in: api, create: Api.SessionsController.create)
    ///     .acceptingBody(upTo: "2mb")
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
    /// DELETE: a POST reaches `create` only, and `_method` is never read
    /// (ADR 0081).
    public func acceptingBody(upTo limit: ByteCount) -> Self {
        var copy = self
        copy.bodyLimit = limit.value
        return copy
    }

    /// Runs `filters` before every action except the ones named, after the
    /// filters of the groups this resource is listed in (ADR 0116). It works
    /// as ``Resources/before(_:except:)`` does; a `Resource` has no `index`.
    ///
    /// Rails analogue: `before_action :require_authentication,
    /// except: :show` in the controller of a `resource`.
    public func before(_ filters: any BeforeFilter..., except actions: ResourceAction...) -> Self {
        adding(filters, to: Set(ResourceAction.allCases).subtracting(actions))
    }

    /// Runs `filters` before the actions named and no other, after the
    /// filters of the groups this resource is listed in (ADR 0116).
    ///
    /// ```swift
    /// static let session = Resource("session", new: SessionsController.new, create: SessionsController.create)
    ///     .before(RateLimit(10, per: .seconds(180), name: "sign-in"), only: .create)
    /// ```
    ///
    /// Rails analogue: `rate_limit to: 10, within: 3.minutes, only: :create`.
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
        func filtered(
            _ role: ResourceAction, _ action: RouteHandler.Handler?, deferred: Int? = nil
        ) -> RouteHandler.Handler? {
            action.map { RouteHandler.collection(filters: filters(role), deferredBody: deferred, action: $0) }
        }
        func add(
            _ method: HTTPMethod, _ suffix: [String], _ role: ResourceAction, listed: Bool = true,
            _ handler: RouteHandler.Handler?
        ) {
            guard let handler else { return }
            let segments = base + suffix
            var route = PendingRoute(
                method: method, segments: segments.map { .constant($0) }, expectedPlaceholders: 0,
                pattern: segments.joined(separator: "/"), controller: String(describing: C.self),
                action: listed ? role.rawValue : nil, file: file, line: line, filters: filters(role),
                parameter: nil, constraint: nil, listed: listed, handler: handler)
            let writes = [.POST, .PATCH, .PUT].contains(method)
            route.uploadLimit = writes ? uploadLimit : nil
            route.bodyLimit = writes ? bodyLimit : nil
            registrar.routes.append(route)
        }

        // With a deferred body, `_method` cannot be read before the filters,
        // so a POST is `create` alone (ADR 0081).
        let post: RouteHandler.Handler? =
            if bodyLimit != nil {
                filtered(.create, create, deferred: bodyLimit)
            } else if create == nil && update == nil && destroy == nil {
                nil
            } else {
                MethodOverride.handler(
                    create: filtered(.create, create), update: filtered(.update, update),
                    destroy: filtered(.destroy, destroy))
            }
        add(.GET, ["new"], .new, filtered(.new, new))
        if create != nil { add(.POST, [], .create, post) }
        add(.GET, [], .show, filtered(.show, show))
        add(.GET, ["edit"], .edit, filtered(.edit, edit))
        add(.PATCH, [], .update, filtered(.update, update, deferred: bodyLimit))
        add(.PUT, [], .update, filtered(.update, update, deferred: bodyLimit))
        add(.DELETE, [], .destroy, filtered(.destroy, destroy))
        if create == nil, bodyLimit == nil {
            add(.POST, [], update == nil ? .destroy : .update, listed: false, post)
        }
    }
}

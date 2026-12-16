import Vapor

/// One custom write action on a member of a ``NestedResources``: a `POST`
/// that checks the form token and answers with ``FormOutcome``, or with
/// ``JSONResponse`` for a JSON client (any ``WriteResponse``, ADR 0070).
///
/// Rails analogue:
/// `resources :post_versions do member { post :restore } end` nested under
/// `resources :posts`, and its helper
/// `restore_admin_post_post_version_path(post, version)`.
///
/// ```swift
/// static let adminPostVersions = NestedResources(
///     under: adminPosts, param: "id",
///     index: Admin.PostVersionsController.index,
///     create: Admin.PostVersionsController.create,
///     show: Admin.PostVersionsController.show)
/// static let restoreAdminPostVersion = NestedMember(
///     of: adminPostVersions, post: "restore", Admin.PostVersionsController.restore)
/// Routes.restoreAdminPostVersion.path(post.slug, version.id)
/// // "/admin/posts/<slug>/post_versions/<id>/restore"
/// ```
///
/// It serves `POST <parent base>/:<parent's parent param>/<segment>/:<param>/<action segment>`
/// (ADR 0064 decision 3). The action takes both parsed values,
/// `(Request, Q, P)`; either failing to parse is a 404 before any filter
/// runs. It is a type of its own, not a ``Member`` initializer, because
/// `Member<C, P>` carries one value type and an initializer cannot add a
/// second; app code never spells the type.
///
/// Everything else is as for ``Member`` (ADR 0057 decision 1): `POST` only,
/// the segment is literal and a `/` in it makes more than one segment, and
/// the `routeTable` row names the declaration site. The route is its own
/// `static let`, listed in `body`, and its filters are the ones of the group
/// it is listed in, not its parent's: list it beside the parent. Under
/// `Group(formToken: .skip)` the check is off, as for every route there.
///
/// When the outermost `Resources` declares `new`, its value `"new"` is
/// unreachable here: the literal `new` wins (ADR 0037, ADR 0057 decision 7).
/// A boot refusal for a repeated placeholder names this declaration, but the
/// fix is the parent `NestedResources`' `param:`.
public struct NestedMember<
    C: Controller, Q: LosslessStringConvertible & Sendable, P: LosslessStringConvertible & Sendable
>: RouteContent {
    /// The grandparent's base: its namespace's segments, then its own.
    let base: [String]
    /// The grandparent's placeholder name.
    let parentParam: String
    /// The nested resource's segment.
    let segment: String
    /// The nested resource's placeholder name.
    let param: String
    /// The literal segments after the member value.
    let suffix: [String]
    let action: @Sendable (Request, Q, P) async throws -> Response
    let file: String
    let line: Int

    /// Serves `action` at `POST <parent member>/<segment>`. `segment` is
    /// literal; a `/` in it makes more than one segment. `file` and `line`
    /// locate the declaration in `app.cumulus.routeTable`.
    public init<Parent: Controller>(
        of parent: NestedResources<Parent, Q, P>,
        post segment: String,
        _ action: @escaping @Sendable (C) -> @Sendable (Request, Q, P) async throws -> any WriteResponse,
        file: String = #fileID, line: Int = #line
    ) {
        self.base = parent.base
        self.parentParam = parent.parentParam
        self.segment = parent.segment
        self.param = parent.param
        self.suffix = segment.split(separator: "/").map(String.init)
        self.action = RouteHandler.bind(action, to: C())
        self.file = file
        self.line = line
    }

    /// The member's path, both values percent-encoded:
    /// `/admin/posts/hello/post_versions/7/restore`. Rails analogue:
    /// `restore_admin_post_post_version_path(post, version)`.
    public func path(_ parent: Q, _ value: P) -> RoutePath {
        RoutePath.joining(
            base + [
                RoutePath.encodeSegment(parent.description), segment,
                RoutePath.encodeSegment(value.description),
            ] + suffix)
    }

    public func collect(into registrar: inout RouteRegistrar) {
        let segments: [PendingRoute.Segment] =
            base.map { .constant($0) } + [.parameter(parentParam), .constant(segment), .parameter(param)]
            + suffix.map { .constant($0) }
        registrar.routes.append(
            PendingRoute(
                method: .POST, segments: segments, expectedPlaceholders: 2,
                pattern: String(PendingRoute.display(segments).dropFirst()),
                controller: String(describing: C.self), action: nil, file: file, line: line,
                filters: registrar.filters,
                parameter: "\(String(describing: Q.self)), \(String(describing: P.self))", constraint: nil,
                handler: RouteHandler.member(
                    placeholders: parentParam, param, filters: registrar.filters, action: action)))
    }
}

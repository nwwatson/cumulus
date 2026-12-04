import Vapor

/// The route for `/`, or for a namespace's own path.
///
/// Rails analogue: `root "posts#index"`, plus its `root_path` helper.
///
/// ```swift
/// static let root = Root(PostsController.index)
/// static let adminRoot = Root(in: admin, Admin.DashboardController.show)
/// Routes.root.path()       // "/"
/// Routes.adminRoot.path()  // "/admin"
/// ```
public struct Root<C: Controller>: RouteContent {
    let segments: [String]
    let action: @Sendable (Request) async throws -> Response
    let file: String
    let line: Int

    /// Serves `action` — an unapplied collection-action reference such as
    /// `PostsController.index` — at `GET /`, or at `GET /<namespace>`. The
    /// controller is created once, here.
    public init(
        in namespace: Namespace? = nil,
        _ action: @escaping @Sendable (C) -> @Sendable (Request) async throws -> some AsyncResponseEncodable,
        file: String = #fileID, line: Int = #line
    ) {
        let bound = action(C())
        self.segments = namespace?.segments ?? []
        self.action = { req in try await bound(req).encodeResponse(for: req) }
        self.file = file
        self.line = line
    }

    /// `/`, or `/admin` in a namespace. Rails analogue: `root_path`,
    /// `admin_root_path`.
    public func path() -> RoutePath {
        RoutePath.joining(segments)
    }

    public func collect(into registrar: inout RouteRegistrar) {
        registrar.routes.append(
            PendingRoute(
                method: .GET, segments: segments.map { .constant($0) }, expectedPlaceholders: 0,
                pattern: segments.joined(separator: "/"),
                controller: String(describing: C.self), action: nil, file: file, line: line,
                filters: registrar.filters, parameter: nil, constraint: nil,
                handler: RouteHandler.collection(filters: registrar.filters, action: action)))
    }
}

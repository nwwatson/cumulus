import Vapor

/// The route for `/`.
///
/// Rails analogue: `root "posts#index"`, plus its `root_path` helper.
///
/// ```swift
/// static let root = Root(PostsController.index)
/// Routes.root.path()  // "/"
/// ```
public struct Root<C: Controller>: RouteContent {
    let action: @Sendable (Request) async throws -> Response
    let file: String
    let line: Int

    /// Serves `action` — an unapplied collection-action reference such as
    /// `PostsController.index` — at `GET /`. The controller is created once,
    /// here.
    public init(
        _ action: @escaping @Sendable (C) -> @Sendable (Request) async throws -> some AsyncResponseEncodable,
        file: String = #fileID, line: Int = #line
    ) {
        let bound = action(C())
        self.action = { req in try await bound(req).encodeResponse(for: req) }
        self.file = file
        self.line = line
    }

    /// `/`. Rails analogue: `root_path`.
    public func path() -> RoutePath {
        RoutePath.joining([])
    }

    public func collect(into registrar: inout RouteRegistrar) {
        registrar.routes.append(
            PendingRoute(
                method: .GET, segments: [], expectedPlaceholders: 0, pattern: "",
                controller: String(describing: C.self), action: nil, file: file, line: line,
                filters: registrar.filters, parameter: nil, constraint: nil,
                handler: RouteHandler.collection(filters: registrar.filters, action: action)))
    }
}

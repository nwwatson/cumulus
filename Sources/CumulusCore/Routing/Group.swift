import Vapor

/// Routes that share before filters.
///
/// Rails analogue: `before_action` in a controller every one of those routes
/// inherits from. Filters run in argument order, an outer group's before an
/// inner group's, and all of them before the action; a thrown error becomes
/// the response (ADR 0010 §4).
///
/// ```swift
/// static var body: some RouteContent {
///     Group(before: LoadSiteContext()) {
///         root
///         posts
///     }
///     Get("up", HealthController.show)  // no filters
/// }
/// ```
///
/// MongoKitten also declares a `Group`: a file that imports both must write
/// `CumulusCore.Group` (ADR 0024).
public struct Group: RouteContent {
    let filters: [any BeforeFilter]
    let body: RouteList

    /// Runs `filters`, in order, before every route in `body`. Write `body`
    /// as a trailing closure; the label exists only because a parameter
    /// after a variadic one must have one.
    public init(before filters: any BeforeFilter..., @RouteBuilder body: () -> RouteList) {
        self.filters = filters
        self.body = body()
    }

    public func collect(into registrar: inout RouteRegistrar) {
        registrar.filters.append(contentsOf: filters)
        body.collect(into: &registrar)
        registrar.filters.removeLast(filters.count)
    }
}

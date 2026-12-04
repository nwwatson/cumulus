/// A path prefix that routes share.
///
/// Rails analogue: `namespace :admin`. It is a value passed as `in:`, not a
/// block: the path helpers are methods on the route value, so the value has
/// to know its own prefix (ADR 0010 §5). Filters stay on ``Group``.
///
/// ```swift
/// static let admin = Namespace("admin")
/// static let adminPosts = Resources(in: admin, param: "slug", index: Admin.PostsController.index)
/// Routes.adminPosts.path()  // "/admin/posts"
/// ```
public struct Namespace: Sendable {
    /// The prefix, one literal per path segment.
    let segments: [String]

    /// Prefixes routes with `name`. `"admin/blog"` is two segments. Every
    /// segment is literal: a `:name` here is not a placeholder.
    public init(_ name: String) {
        segments = name.split(separator: "/").map(String.init)
    }
}

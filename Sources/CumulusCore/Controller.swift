/// A controller: a `Sendable` value whose methods are actions.
///
/// Rails analogue: `ActionController::Base`. `Controller` is the home of
/// `render(_:status:)` (see `Rendered.swift`) and the type the routes DSL
/// constrains on (ADR 0006, ADR 0010).
///
/// An action is a method with a Vapor-compatible signature. A collection
/// action takes the request; a member action also takes its URL param,
/// typed, as its second argument (ADR 0010 §2). The route table names the
/// actions by unapplied method reference:
///
/// ```swift
/// struct PostsController: Controller {
///     func index(_ req: Request) async throws -> some AsyncResponseEncodable {
///         render(PostsIndex(posts: try await Post.all(on: req.db)))
///     }
///
///     func show(_ req: Request, slug: String) async throws -> some AsyncResponseEncodable {
///         render(PostsShow(post: try await Post.find(\.slug, slug, on: req.db)))
///     }
/// }
///
/// enum Routes: RouteDefinition {
///     static let posts = Resources(param: "slug", index: PostsController.index, show: PostsController.show)
///     static var body: some RouteContent { posts }
/// }
/// ```
///
/// `create`, `update` and `destroy` return ``FormOutcome``, a redirect or the
/// form again, instead of a page (ADR 0027 decision 4).
///
/// The one requirement, `init()`, exists because the DSL is handed unapplied
/// references and must build the instance itself: it creates one instance
/// per route value (a `Resources` shares one between its actions) when the
/// value is first used — normally inside `routes(_:)` — and reuses it for
/// every request (ADR 0010 §6). Controllers are
/// stateless structs, so a struct with no stored properties has it for free.
/// Adding another requirement is an ADR, not a quiet change (ADR 0006).
///
/// No `@Sendable` annotation is needed on the method reference: a method of a
/// `Sendable` struct is inferred `@Sendable` under SE-0418.
public protocol Controller: Sendable {
    /// Creates the controller the routes DSL calls actions on.
    init()
}

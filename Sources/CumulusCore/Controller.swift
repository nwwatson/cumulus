/// A controller: a `Sendable` value whose methods are actions.
///
/// Rails analogue: `ActionController::Base`. `Controller` has no requirements
/// in M0 — it exists as the home of `render(_:status:)` (see `Rendered.swift`)
/// and as the type the M1 routes DSL will constrain on
/// (`Resources(PostsController.self)`), where filters and `@Inject` will also
/// attach. Adding a requirement is an ADR, not a quiet change (ADR 0006).
///
/// An action is a method with a Vapor-compatible signature, registered by
/// plain Vapor routing until the M1 routes ADR lands:
///
/// ```swift
/// struct PagesController: Controller {
///     func home(_ req: Request) async throws -> some AsyncResponseEncodable {
///         render(PagesHome(greeting: "Hello from Cumulus"))
///     }
/// }
///
/// app.get(use: PagesController().home)
/// ```
///
/// No `@Sendable` annotation is needed on the method reference: a method of a
/// `Sendable` struct is inferred `@Sendable` under SE-0418.
public protocol Controller: Sendable {}

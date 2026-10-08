import CumulusCore
import Vapor

/// The application's routes, in registration order (ADR 0010). Rails
/// analogue: `config/routes.rb` plus the `*_path` helpers it generates.
///
/// A route you link to is a `static let` — its helpers are its methods
/// (`Routes.root.path()`) — and is listed again in `body`; a route nobody
/// links to is written in `body` only.
enum Routes: RouteDefinition {
    static var body: some RouteContent {
        Root(PagesController.home)
        // Outside every `Group`, so no filter added later can wrap the
        // host's health probe (ADR 0010, ADR 0019).
        Get("up", HealthController.show)
    }
}

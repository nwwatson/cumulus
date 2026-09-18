import Vapor

/// Renders the fixture's one page. Rails analogue: `PagesController#home`.
///
/// `Template` has no `Template → Response` bridge yet (PRD §4.3's `render(_:)`
/// and `Controller` are M1, unbuilt — see the #11 plan's Non-Goals), so this
/// hand-builds the `Response` the bridge will eventually produce. That is
/// deliberate: it is the M0 stand-in that makes the gap concrete for M1's
/// controller ADR, not a pattern to repeat elsewhere.
struct PagesController: RouteCollection {
    /// The note the home page renders. A `static let` so tests can assert
    /// against the same value the route serves.
    static let note = Note(title: "Ada", body: "The first programmer.")

    func boot(routes: RoutesBuilder) throws {
        routes.get(use: home)
    }

    @Sendable
    func home(_ request: Request) throws -> Response {
        let html = PagesHome(note: Self.note).renderedHTML()
        let response = Response(status: .ok, body: .init(string: html))
        response.headers.contentType = .html
        return response
    }
}

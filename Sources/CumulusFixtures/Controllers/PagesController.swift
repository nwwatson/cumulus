import CumulusCore
import CumulusData
import Vapor

/// Renders the fixture's one page. Rails analogue: `PagesController#home`.
///
/// The `Controller` + `render(_:)` idiom (ADR 0006, #50) — the shape #12's
/// generator cribs from.
struct PagesController: Controller {
    /// The note the home page renders. A `static let` so tests can assert
    /// against the same value the route serves.
    static let note = Note(
        id: ObjectID(), title: "Ada", body: "The first programmer.", author: Author(name: "Ada Lovelace"))

    func home(_ request: Request) async throws -> some AsyncResponseEncodable {
        render(PagesHome(note: Self.note))
    }
}

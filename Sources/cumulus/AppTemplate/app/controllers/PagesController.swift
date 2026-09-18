import CumulusCore
import Vapor

/// Renders the home page. Rails analogue: `PagesController#home` with
/// implicit render (ADR 0006).
struct PagesController: Controller {
    func home(_ request: Request) async throws -> some AsyncResponseEncodable {
        render(PagesHome(greeting: "Hello from Cumulus"))
    }
}

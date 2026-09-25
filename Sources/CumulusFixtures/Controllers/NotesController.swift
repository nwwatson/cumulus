import CumulusCore
import CumulusData
import Vapor

/// Shows one stored note by title. Rails analogue: `NotesController#show`
/// with `Note.find_by!(title:)`.
///
/// The fixture's one route through the query builder (#104, ADR 0013 §4):
/// a miss throws `ModelNotFound<Note>`, which Vapor's stock error
/// middleware answers with a 404 — the end-to-end proof that CumulusCore
/// needs no knowledge of CumulusData to do so. Reads its parameter with
/// plain Vapor routing until the routes DSL (#112) passes it typed.
struct NotesController: Controller {
    func show(_ request: Request) async throws -> some AsyncResponseEncodable {
        let title = try request.parameters.require("title")
        let note = try await Note.find(\.title, title, on: request.db)
        return render(PagesHome(note: note))
    }
}

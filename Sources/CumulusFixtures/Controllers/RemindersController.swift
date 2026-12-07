import CumulusCore
import CumulusData
import Vapor

/// Edits a stored reminder through a plain HTML form (#211, ADR 0027 and
/// ADR 0028). Rails analogue: `RemindersController#edit` and `#update`.
///
/// The fixture's one write path: `update` decodes `Reminder.Draft` with
/// `req.form`, saves, and answers 303, or 422 with the form re-rendered
/// from the submitted values. `edit` returns the concrete
/// `Rendered<RemindersEdit>`, not `some AsyncResponseEncodable`, which
/// Swift 6.2.4 can hang on (#194).
struct RemindersController: Controller {
    func edit(_ req: Request, id: String) async throws -> Rendered<RemindersEdit> {
        let reminder = try await Self.find(id, on: req.db)
        return render(RemindersEdit(reminder: reminder, notes: try await Note.all(on: req.db), errors: []))
    }

    func update(_ req: Request, id: String) async throws -> FormOutcome {
        var reminder = try await Self.find(id, on: req.db)
        reminder.apply(try req.form(Reminder.Draft.self))
        do {
            try await reminder.save(on: req.db)
        } catch let failed as ValidationFailed<Reminder> {
            let notes = try await Note.all(on: req.db)
            return .invalid(
                render(RemindersEdit(reminder: reminder, notes: notes, errors: failed.errors.fullMessages)))
        }
        return .redirect(to: Routes.reminders.editPath(id))
    }

    /// The stored reminder whose id is `id`; a 404 for an id that is not
    /// hex or not stored.
    private static func find(_ id: String, on db: Database) async throws -> Reminder {
        guard let objectID = ObjectID(id) else { throw Abort(.notFound) }
        return try await Reminder.find(\.id, objectID, on: db)
    }
}

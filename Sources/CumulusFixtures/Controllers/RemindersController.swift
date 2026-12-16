import CumulusCore
import CumulusData
import Vapor

/// Edits a stored reminder through a plain HTML form (#211, ADR 0027 and
/// ADR 0028). Rails analogue: `RemindersController#edit` and `#update`.
///
/// The fixture's one write path: `update` decodes `Reminder.Draft` with
/// `req.form`, saves, and answers Turbo with a stream replacing the form
/// (#394, ADR 0063) and every other request with a 303, or answers 422 with
/// the form re-rendered from the submitted values. The page subscribes to
/// the `reminders` broadcast stream (#440, ADR 0071), so `edit` and the 422
/// sign a subscription for it. `edit` returns the concrete
/// `Rendered<RemindersEdit>`, not `some AsyncResponseEncodable`, which
/// Swift 6.2.4 can hang on (#194).
struct RemindersController: Controller {
    func edit(_ req: Request, id: String) async throws -> Rendered<RemindersEdit> {
        let reminder = try await Self.find(id, on: req.db)
        let notes = try await Note.all(on: req.db)
        let updates = try Routes.streams.subscription(to: .reminders, on: req)
        return render(RemindersEdit(reminder: reminder, notes: notes, errors: [], updates: updates))
    }

    func update(_ req: Request, id: String) async throws -> FormOutcome {
        var reminder = try await Self.find(id, on: req.db)
        reminder.apply(try req.form(Reminder.Draft.self))
        do {
            try await reminder.save(on: req.db)
        } catch let failed as ValidationFailed<Reminder> {
            let notes = try await Note.all(on: req.db)
            let updates = try Routes.streams.subscription(to: .reminders, on: req)
            let page = RemindersEdit(
                reminder: reminder, notes: notes, errors: failed.errors.fullMessages, updates: updates)
            return .invalid(render(page))
        }
        let notes = try await Note.all(on: req.db)
        return .stream(
            .replace("reminder_form", ReminderForm(reminder: reminder, notes: notes, errors: [])),
            orRedirect: Routes.reminders.editPath(id))
    }

    /// The stored reminder whose id is `id`; a 404 for an id that is not
    /// hex or not stored.
    private static func find(_ id: String, on db: Database) async throws -> Reminder {
        guard let objectID = ObjectID(id) else { throw Abort(.notFound) }
        return try await Reminder.find(\.id, objectID, on: db)
    }
}

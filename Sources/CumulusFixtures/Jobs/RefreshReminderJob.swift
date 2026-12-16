import CumulusCore
import CumulusData
import CumulusQueue

/// Loads a stored reminder and broadcasts its form to every open edit page
/// (#440, ADR 0071): the fixture's one broadcast, sent from a job with no
/// request. Rails analogue: a job calling
/// `Turbo::StreamsChannel.broadcast_replace_to("reminders", target: "reminder_form", …)`.
///
/// The broadcast `ReminderForm` renders with the application's context, so
/// it has no `authenticity_token` field: it posts through Turbo's
/// `X-CSRF-Token` header (ADR 0071 decision 5).
struct RefreshReminderJob: Job {
    var reminderID: ObjectID

    func perform(_ job: JobContext) async throws {
        let reminder = try await Reminder.find(\.id, reminderID, on: job.db)
        let notes = try await Note.all(on: job.db)
        let form = ReminderForm(reminder: reminder, notes: notes, errors: [])
        job.application.cumulus.streams.broadcast(to: .reminders, .replace("reminder_form", form))
    }
}

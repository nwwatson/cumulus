import CumulusData
import Foundation

/// A to-do item edited through a plain HTML form — the fixture's form
/// round trip (#211, ADR 0028 decision 2).
///
/// Its fields are one of each kind a form must carry back unchanged: a
/// text input, two textareas, an enum select, an optional date, an
/// optional id select and two checkboxes. It declares no indexes, so it is
/// not in `app.cumulus.models`.
@Model("reminders")
struct Reminder: Equatable {
    /// How urgent a reminder is: a raw-value enum behind a `<select>`.
    enum Priority: String, Codable, CaseIterable, Sendable {
        case low, normal, high
    }

    var id: ObjectID
    var title: String
    var details: String
    var summary: String?
    var priority: Priority
    var dueAt: Date?
    var noteID: ObjectID?
    var done: Bool
    var starred: Bool

    static var validations: [ValidationRule<Reminder>] {
        [.presence(\.title), .length(\.summary, max: 20)]
    }

    /// Everything the edit form may set (ADR 0027). Rails analogue:
    /// `params.require(:reminder).permit(…)`.
    struct Draft: Decodable, Sendable {
        var title: String
        var details: String
        var summary: String?
        var priority: Priority
        var dueAt: Date?
        var noteID: ObjectID?
        var done: Bool
        var starred: Bool
    }

    /// Writes every field of `draft`: a field the form did not send is
    /// reset, as ADR 0027 decides.
    mutating func apply(_ draft: Draft) {
        title = draft.title
        details = draft.details
        summary = draft.summary
        priority = draft.priority
        dueAt = draft.dueAt
        noteID = draft.noteID
        done = draft.done
        starred = draft.starred
    }
}

import CumulusCore
import CumulusData
import CumulusTesting
import CumulusView
import Foundation
import Testing

@testable import CumulusFixtures

/// The values the round-trip tests render: every optional set, a priority
/// and a note that are not their select's first option, a whole-second
/// date, and both boxes checked (ADR 0028 decision 2).
enum ReminderFixture {
    static let notes = [
        Note(id: ObjectID(), title: "Groceries", body: "Milk.", author: Author(name: "Ada Lovelace")),
        Note(id: ObjectID(), title: "Garden", body: "Ferns.", author: Author(name: "Ada Lovelace")),
    ]

    static let filled = Reminder(
        id: ObjectID(), title: "Water the plants", details: "Ferns first.\nThen the cactus.",
        summary: "Plants", priority: .high, dueAt: Date(timeIntervalSince1970: 1_796_380_215),
        noteID: notes[1].id, done: true, starred: true)

    /// `filled` with its two boxes set as given.
    static func boxes(done: Bool, starred: Bool) -> Reminder {
        var reminder = filled
        reminder.done = done
        reminder.starred = starred
        return reminder
    }

    /// The edit page for `reminder`, rendered with the token `test`.
    static func page(_ reminder: Reminder, errors: [String] = []) -> String {
        let updates = StreamSubscription(path: "/live/streams?s=test")
        return RemindersEdit(reminder: reminder, notes: notes, errors: errors, updates: updates)
            .renderedHTML(context: RenderContext(csrfToken: "test"))
    }

    /// `reminder` with what `html`'s form submits applied.
    static func submitted(_ html: String, onto reminder: Reminder) throws -> Reminder {
        let form = try RenderedForm(html, id: "reminder_form")
        var saved = reminder
        saved.apply(try form.decode(Reminder.Draft.self))
        return saved
    }
}

/// The fixture's reminder form, compiled by the real template plugin,
/// rendered and read back with `RenderedForm` (#211, ADR 0028 decision 2).
/// No app, no Mongo.
@Suite("Reminder form round trip")
struct ReminderFormRoundTripTests {
    @Test("the edit form gives back every value it renders")
    func editFormRoundTrips() throws {
        let reminder = ReminderFixture.filled
        let form = try RenderedForm(ReminderFixture.page(reminder), id: "reminder_form")
        let draft = try form.decode(Reminder.Draft.self)
        #expect(form.unsetFields(of: draft).isEmpty)
        #expect(form["authenticity_token"] == "test")
        #expect(form["_method"] == "patch")

        var saved = reminder
        saved.apply(draft)
        #expect(saved == reminder)
    }

    @Test(
        "one box checked and one not each come back as rendered",
        arguments: [(true, false), (false, true)])
    func oneBoxCheckedOneNot(done: Bool, starred: Bool) throws {
        let reminder = ReminderFixture.boxes(done: done, starred: starred)
        let form = try RenderedForm(ReminderFixture.page(reminder), id: "reminder_form")
        let draft = try form.decode(Reminder.Draft.self)
        #expect(draft.done == done)
        #expect(draft.starred == starred)
        #expect(form.unsetFields(of: draft) == [done ? "starred" : "done"])
    }

    @Test("nil optionals come back nil")
    func nilOptionalsRoundTrip() throws {
        var reminder = ReminderFixture.filled
        reminder.summary = nil
        reminder.dueAt = nil
        reminder.noteID = nil
        let form = try RenderedForm(ReminderFixture.page(reminder), id: "reminder_form")
        let draft = try form.decode(Reminder.Draft.self)
        #expect(draft.summary == nil)
        #expect(draft.dueAt == nil)
        #expect(draft.noteID == nil)
        #expect(form.unsetFields(of: draft) == ["summary", "dueAt", "noteID"])
        #expect(try ReminderFixture.submitted(ReminderFixture.page(reminder), onto: reminder) == reminder)
    }

    @Test("values are HTML-escaped and come back unchanged")
    func valuesAreEscaped() throws {
        var reminder = ReminderFixture.filled
        reminder.title = #""><script>alert(1)</script>"#
        reminder.details = "</textarea><script>"
        let html = ReminderFixture.page(reminder)
        #expect(!html.contains(reminder.title))
        #expect(!html.contains(reminder.details))
        #expect(html.contains("&quot;&gt;&lt;script&gt;"))
        #expect(try ReminderFixture.submitted(html, onto: reminder) == reminder)
    }

    @Test("a textarea value that starts with a newline keeps it")
    func leadingNewlineIsKept() throws {
        var reminder = ReminderFixture.filled
        reminder.details = "\nfirst line\nsecond"
        let draft = try RenderedForm(ReminderFixture.page(reminder), id: "reminder_form")
            .decode(Reminder.Draft.self)
        #expect(Array(draft.details.utf8) == Array("\nfirst line\nsecond".utf8))
    }

    @Test("the errors are rendered, escaped, in the error box")
    func errorsAreRendered() {
        let html = ReminderFixture.page(ReminderFixture.filled, errors: ["Title can't be blank", "<b>"])
        #expect(html.contains("<li>Title can&#39;t be blank</li>"))
        #expect(html.contains("<li>&lt;b&gt;</li>"))
        #expect(!ReminderFixture.page(ReminderFixture.filled).contains("<ul>"))
    }

    // MARK: The detector detects

    // A compiled template cannot be broken at test time, so these break the
    // rendered page and check that the round trip now fails. Each first
    // checks that the edit changed the page, so none can pass vacuously.

    /// `html` with `target` replaced; records an issue when it is absent.
    static func edited(_ html: String, _ target: String, _ replacement: String) -> String {
        let result = html.replacingOccurrences(of: target, with: replacement)
        #expect(result != html, "the page does not contain \(target)")
        return result
    }

    @Test("a misspelt optional field is listed as unset")
    func misspeltOptionalIsCaught() throws {
        let html = Self.edited(
            ReminderFixture.page(ReminderFixture.filled), #"name="summary""#, #"name="sumary""#)
        let form = try RenderedForm(html, id: "reminder_form")
        #expect(form.unsetFields(of: try form.decode(Reminder.Draft.self)) == ["summary"])
    }

    @Test("a misspelt required field fails to decode")
    func misspeltRequiredIsCaught() throws {
        let html = Self.edited(
            ReminderFixture.page(ReminderFixture.filled), #"name="title""#, #"name="titel""#)
        let form = try RenderedForm(html, id: "reminder_form")
        #expect(throws: FormError.missing(field: "title")) { try form.decode(Reminder.Draft.self) }
    }

    @Test("a missing selected changes the saved values")
    func missingSelectedIsCaught() throws {
        let reminder = ReminderFixture.filled
        let html = Self.edited(ReminderFixture.page(reminder), " selected ", " ")
        let saved = try ReminderFixture.submitted(html, onto: reminder)
        #expect(saved.priority == .low)
        #expect(saved.noteID == nil)
        #expect(saved != reminder)
    }

    @Test("swapped checkbox names are caught when one box is unchecked")
    func swappedCheckboxesAreCaught() throws {
        func swapped(_ html: String) -> String {
            let once = Self.edited(html, #"name="done""#, #"name="swap""#)
            let twice = Self.edited(once, #"name="starred""#, #"name="done""#)
            return Self.edited(twice, #"name="swap""#, #"name="starred""#)
        }
        let mixed = ReminderFixture.boxes(done: true, starred: false)
        let draft = try RenderedForm(swapped(ReminderFixture.page(mixed)), id: "reminder_form")
            .decode(Reminder.Draft.self)
        #expect(draft.done == false)
        #expect(draft.starred == true)

        // Why the mixed fixture exists: with every box checked the swap
        // still round-trips.
        let filled = ReminderFixture.filled
        #expect(try ReminderFixture.submitted(swapped(ReminderFixture.page(filled)), onto: filled) == filled)
    }
}

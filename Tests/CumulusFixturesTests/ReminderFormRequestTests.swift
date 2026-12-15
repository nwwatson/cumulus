import CumulusCore
import CumulusData
import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusFixtures

/// The reminder form through the fixture app and a real Mongo: load the
/// edit page, submit what it renders, and read the stored document (#211,
/// ADR 0027 and ADR 0028). The token and cookie come from a `TestBrowser`
/// and from nowhere else (ADR 0032).
///
/// Each test seeds its own note and reminder and deletes them by `_id`;
/// `notes` is shared with other suites, so nothing here empties it.
@Suite(
    "Reminder form requests",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() })
struct ReminderFormRequestTests {
    /// Seeds a note and a reminder pointing at it, runs `test`, and deletes
    /// both.
    private func withSeeded(_ test: (Application, Database, Reminder) async throws -> Void) async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            let db = try #require(app.cumulus.database.current)
            let marker = UUID().uuidString
            var note = Note(
                id: ObjectID(), title: "note-\(marker)", body: "Seeded.", author: Author(name: "Ada Lovelace")
            )
            try await note.create(on: db)
            var reminder = ReminderFixture.filled
            reminder.id = ObjectID()
            reminder.title = "reminder-\(marker)"
            reminder.noteID = note.id
            try await reminder.create(on: db)
            do {
                try await test(app, db, reminder)
            } catch {
                _ = try? await reminder.delete(on: db)
                _ = try? await note.delete(on: db)
                throw error
            }
            try await reminder.delete(on: db)
            try await note.delete(on: db)
        }
    }

    /// Loads the edit page into `browser` and reads its form.
    private func loadForm(
        _ app: Application, _ reminder: Reminder, into browser: inout TestBrowser
    ) async throws -> RenderedForm {
        var body = ""
        try await app.testing().test(
            .GET, Routes.reminders.editPath(reminder.id.hexString).description, headers: browser.headers
        ) { response in
            #expect(response.status == .ok)
            browser.absorb(response.headers, body: response.body)
            body = response.body.string
        }
        return try RenderedForm(body, id: "reminder_form")
    }

    /// What a browser with JavaScript off sends: its cookies and the form,
    /// and no `X-CSRF-Token`, so only the form's field can pass the check
    /// (ADR 0028 decision 4).
    private func submitHeaders(_ browser: TestBrowser) -> HTTPHeaders {
        var headers = browser.headers
        headers.remove(name: "X-CSRF-Token")
        headers.replaceOrAdd(name: .contentType, value: "application/x-www-form-urlencoded")
        return headers
    }

    @Test("submitting the edit page unchanged saves the same reminder")
    func editPageSubmitsUnchanged() async throws {
        try await withSeeded { app, db, reminder in
            var browser = TestBrowser()
            let form = try await loadForm(app, reminder, into: &browser)
            #expect(browser.formToken != nil)
            #expect(form["authenticity_token"] == browser.formToken)
            #expect(form["_method"] == "patch")
            #expect(form["noteID"] == reminder.noteID?.hexString)

            try await app.testing().test(
                .POST, Routes.reminders.path(reminder.id.hexString).description,
                headers: submitHeaders(browser), body: ByteBuffer(string: form.urlEncodedBody)
            ) { response in
                #expect(response.status == .seeOther)
                #expect(
                    response.headers.first(name: .location)
                        == Routes.reminders.editPath(reminder.id.hexString).description)
                browser.absorb(response.headers, body: response.body)
            }
            #expect(try await Reminder.find(\.id, reminder.id, on: db) == reminder)
        }
    }

    /// Catches an `update` that redirects without saving, which the
    /// unchanged submit above cannot.
    @Test("submitting changed values saves them, and the edit page renders them back")
    func editPageSubmitsChanged() async throws {
        try await withSeeded { app, db, reminder in
            var browser = TestBrowser()
            var form = try await loadForm(app, reminder, into: &browser)
            func set(_ name: String, _ value: String) {
                let index = form.entries.lastIndex { $0.name == name }
                #expect(index != nil, "the form has no \(name)")
                if let index { form.entries[index].value = value }
            }
            let title = "Repot the cactus"
            let dueAt = Date(timeIntervalSince1970: 1_800_000_000)
            #expect(reminder.priority != .low)
            #expect(reminder.done)
            #expect(reminder.dueAt != dueAt)
            set("title", title)
            set("priority", Reminder.Priority.low.rawValue)
            set("dueAt", dueAt.datetimeLocal)
            #expect(form.entries.contains { $0.name == "done" })
            form.entries.removeAll { $0.name == "done" }

            try await app.testing().test(
                .POST, Routes.reminders.path(reminder.id.hexString).description,
                headers: submitHeaders(browser), body: ByteBuffer(string: form.urlEncodedBody)
            ) { response in
                #expect(response.status == .seeOther)
                #expect(
                    response.headers.first(name: .location)
                        == Routes.reminders.editPath(reminder.id.hexString).description)
                browser.absorb(response.headers, body: response.body)
            }

            var expected = reminder
            expected.title = title
            expected.priority = .low
            expected.done = false
            expected.dueAt = dueAt
            let stored = try await Reminder.find(\.id, reminder.id, on: db)
            #expect(stored.title == title)
            #expect(stored.priority == .low)
            #expect(stored.done == false)
            #expect(stored.dueAt == dueAt)
            #expect(stored == expected)

            let page = try await loadForm(app, reminder, into: &browser)
            #expect(page["title"] == title)
            #expect(page["priority"] == "low")
            #expect(page["done"] == nil)
            #expect(page["dueAt"] == dueAt.datetimeLocal)
            var reread = stored
            reread.apply(try page.decode(Reminder.Draft.self))
            #expect(reread == expected)
        }
    }

    /// The real plugin, the token cookie and the stream together (#394,
    /// ADR 0063): Turbo's `Accept` gets the form back as a stream, and the
    /// streamed form posts again.
    @Test("a save with Turbo's Accept replaces the form with a stream, and that form submits again")
    func streamedSaveReplacesTheForm() async throws {
        try await withSeeded { app, db, reminder in
            var browser = TestBrowser()
            var form = try await loadForm(app, reminder, into: &browser)
            let title = "Water the fern"
            let index = try #require(form.entries.lastIndex { $0.name == "title" })
            form.entries[index].value = title

            // No `X-CSRF-Token`, so only the form's field can pass the check:
            // the second submit proves the streamed form's own field.
            var headers = browser.turboStreamHeaders
            headers.remove(name: "X-CSRF-Token")
            headers.replaceOrAdd(name: .contentType, value: "application/x-www-form-urlencoded")
            var streamed: RenderedForm?
            try await app.testing().test(
                .POST, Routes.reminders.path(reminder.id.hexString).description,
                headers: headers, body: ByteBuffer(string: form.urlEncodedBody)
            ) { response in
                #expect(response.status == .ok)
                #expect(
                    response.headers.first(name: .contentType) == "text/vnd.turbo-stream.html; charset=utf-8")
                let streams = try RenderedTurboStreams(response.body.string)
                #expect(streams.map(\.action) == ["replace"])
                #expect(streams.map(\.target) == ["reminder_form"])
                streamed = try RenderedForm(try #require(streams.first).html, id: "reminder_form")
                browser.absorb(response.headers, body: response.body)
            }
            let again = try #require(streamed)
            #expect(again["title"] == title)
            #expect(again["authenticity_token"] == browser.formToken)
            #expect(again["_method"] == "patch")

            var expected = reminder
            expected.title = title
            #expect(try await Reminder.find(\.id, reminder.id, on: db) == expected)

            try await app.testing().test(
                .POST, Routes.reminders.path(reminder.id.hexString).description,
                headers: headers, body: ByteBuffer(string: again.urlEncodedBody)
            ) { response in
                #expect(response.status == .ok)
                let streams = try RenderedTurboStreams(response.body.string)
                #expect(streams.map(\.target) == ["reminder_form"])
            }
            #expect(try await Reminder.find(\.id, reminder.id, on: db) == expected)
        }
    }

    @Test("an invalid submit re-renders the submitted values and the errors with a 422")
    func invalidSubmitRerenders() async throws {
        try await withSeeded { app, db, reminder in
            var browser = TestBrowser()
            var form = try await loadForm(app, reminder, into: &browser)
            func set(_ name: String, _ value: String) {
                let index = form.entries.lastIndex { $0.name == name }
                #expect(index != nil, "the form has no \(name)")
                if let index { form.entries[index].value = value }
            }
            let longSummary = String(repeating: "s", count: 30)
            set("title", "")
            set("summary", longSummary)
            set("priority", "low")
            form.entries.removeAll { $0.name == "done" }

            var rerendered: RenderedForm?
            try await app.testing().test(
                .POST, Routes.reminders.path(reminder.id.hexString).description,
                headers: submitHeaders(browser), body: ByteBuffer(string: form.urlEncodedBody)
            ) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
                let body = response.body.string
                #expect(body.contains("<li>Title can&#39;t be blank</li>"))
                #expect(body.contains("<li>Summary is too long (maximum is 20 characters)</li>"))
                rerendered = try RenderedForm(body, id: "reminder_form")
                browser.absorb(response.headers, body: response.body)
            }
            let page = try #require(rerendered)
            #expect(page["title"] == "")
            #expect(page["summary"] == longSummary)
            #expect(page["priority"] == "low")
            #expect(page["done"] == nil)
            #expect(page["starred"] == "1")
            #expect(page["noteID"] == reminder.noteID?.hexString)
            #expect(page["dueAt"] == reminder.dueAt?.datetimeLocal)
            #expect(page["details"] == form["details"])
            #expect(page["authenticity_token"] == browser.formToken)
            #expect(page["_method"] == "patch")

            #expect(try await Reminder.find(\.id, reminder.id, on: db) == reminder)
        }
    }

    @Test(
        "an id that is not stored, or not an id, is a 404",
        arguments: [ObjectID().hexString, "not-an-id"])
    func unknownIdIs404(id: String) async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            try await app.testing().test(.GET, Routes.reminders.editPath(id).description) { response in
                #expect(response.status == .notFound)
            }
        }
    }
}

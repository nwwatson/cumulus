import CumulusCore
import CumulusData
import CumulusQueue
import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusFixtures

/// The fixture's one broadcast stream end to end (#440, ADR 0071): the edit
/// page's `<turbo-stream-source>`, an in-memory subscribe to its `src`,
/// `RefreshReminderJob` broadcasting with no request, and the broadcast
/// form posting with Turbo's header token.
///
/// Each test seeds its own note and reminder and deletes them by `_id`;
/// `notes` is shared with other suites, so nothing here empties it.
@Suite(
    "Fixture broadcasts",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() },
    .timeLimit(.minutes(1)))
struct FixtureBroadcastTests {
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

    /// Loads the edit page into `browser` and returns its body.
    private func loadEditPage(
        _ app: Application, _ reminder: Reminder, into browser: inout TestBrowser
    ) async throws -> String {
        var body = ""
        try await app.testing().test(
            .GET, Routes.reminders.editPath(reminder.id.hexString).description, headers: browser.headers
        ) { response in
            #expect(response.status == .ok)
            browser.absorb(response.headers, body: response.body)
            body = response.body.string
        }
        return body
    }

    /// The `src` of the page's one `<turbo-stream-source>`, with `&amp;`
    /// decoded.
    private func streamSource(in page: String) throws -> String {
        let opening = #"<turbo-stream-source src=""#
        let start = try #require(page.range(of: opening)).upperBound
        let end = try #require(page[start...].firstIndex(of: "\""))
        #expect(page[end...].hasPrefix(#""></turbo-stream-source>"#))
        return page[start..<end].replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Runs `RefreshReminderJob` for `reminder` as a worker would.
    private func runJob(_ app: Application, _ db: Database, _ reminder: Reminder) async throws {
        let context = JobContext(
            application: app, db: db, queue: app.cumulus.queue, logger: app.logger, attempt: 1, now: Date())
        try await RefreshReminderJob(reminderID: reminder.id).perform(context)
    }

    /// The `data:` lines of `body`'s events joined, each event's lines with
    /// LF, as `EventSource` hands them to Turbo.
    private func eventData(_ body: String) -> [String] {
        body.components(separatedBy: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n").filter { $0.hasPrefix("data: ") }
            guard !lines.isEmpty else { return nil }
            return lines.map { String($0.dropFirst("data: ".count)) }.joined(separator: "\n")
        }
    }

    @Test("the edit page subscribes, and the job's broadcast reaches it as the form's replacement")
    func editPageReceivesTheJobsBroadcast() async throws {
        try await withSeeded { app, db, reminder in
            var browser = TestBrowser()
            let src = try streamSource(in: try await loadEditPage(app, reminder, into: &browser))
            #expect(src.hasPrefix("/live/streams?s="))

            let headers = browser.headers
            let subscriber = Task {
                var captured = (status: HTTPResponseStatus.internalServerError, contentType: "", body: "")
                try await app.testing().test(.GET, src, headers: headers) { response in
                    let contentType = response.headers.first(name: "Content-Type") ?? ""
                    captured = (response.status, contentType, response.body.string)
                }
                return captured
            }
            while app.cumulus.streams.subscriberCount < 1 { await Task.yield() }
            try await runJob(app, db, reminder)
            app.cumulus.streams.close()
            let response = try await subscriber.value

            #expect(response.status == .ok)
            #expect(response.contentType == "text/event-stream")
            #expect(response.body.hasPrefix("retry: 2000\n\n"))
            let streams = try RenderedTurboStreams(eventData(response.body).joined())
            #expect(streams.map(\.action) == ["replace"])
            #expect(streams.map(\.target) == ["reminder_form"])
            let form = try RenderedForm(streams[0].html, id: "reminder_form")
            #expect(form["title"] == reminder.title)
        }
    }

    @Test("the broadcast form has no token field: it posts with X-CSRF-Token, and gets 422 without it")
    func broadcastFormPostsWithHeaderToken() async throws {
        try await withSeeded { app, db, reminder in
            var browser = TestBrowser()
            _ = try await loadEditPage(app, reminder, into: &browser)
            let recording = app.cumulus.streams.record(.reminders)
            try await runJob(app, db, reminder)
            let streams = try recording.received()
            let form = try RenderedForm(try #require(streams.first).html, id: "reminder_form")
            #expect(form["authenticity_token"] == nil)
            #expect(form["_method"] == "patch")
            let action = Routes.reminders.path(reminder.id.hexString).description

            // What Turbo sends: the page's cookies and its meta token as
            // `X-CSRF-Token` (`browser.headers`), and the form's fields.
            var withHeader = browser.headers
            withHeader.replaceOrAdd(name: .contentType, value: "application/x-www-form-urlencoded")
            #expect(withHeader.first(name: "X-CSRF-Token") == browser.formToken)
            try await app.testing().test(
                .POST, action, headers: withHeader, body: ByteBuffer(string: form.urlEncodedBody)
            ) { response in
                #expect(response.status == .seeOther)
            }

            // `data-turbo="false"`: the same post without the header.
            var withoutHeader = withHeader
            withoutHeader.remove(name: "X-CSRF-Token")
            try await app.testing().test(
                .POST, action, headers: withoutHeader, body: ByteBuffer(string: form.urlEncodedBody)
            ) { response in
                #expect(response.status == .unprocessableEntity)
            }
        }
    }
}

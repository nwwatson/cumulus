import CumulusCore
import CumulusMail
import CumulusTesting
import Testing
import Vapor
import VaporTesting

/// `app.cumulus.mail.recording()`, `Outbox` and `SentMail` (ADR 0042
/// decision 8).
@Suite("Outbox")
struct OutboxTests {
    @Test("recording replaces the delivery and keeps the mail and its sender")
    func recordingReplacesTheDelivery() async throws {
        let logs = LogRecorder()
        let logger = Logger(label: "cumulus.mail.test") { _ in CapturingLogHandler(recorder: logs) }
        try await withBareMailApp(logger: logger) { app in
            let outbox = app.cumulus.mail.recording()
            try await greeting().deliverNow(on: app.cumulus.mail)
            #expect(outbox.all.count == 1)
            #expect(outbox.all.first?.mail == greeting())
            #expect(outbox.all.first?.from == app.cumulus.mail.defaultFrom)
        }
        #expect(logs.records.filter { $0.message.contains("reader@example.com") }.isEmpty)
    }

    @Test("sent.mail exposes metadata and tracking")
    func outboxExposesMetadataAndTracking() async throws {
        try await withBareMailApp { app in
            let outbox = app.cumulus.mail.recording()
            var mail = greeting()
            mail.metadata = ["newsletter_id": "65f0a1b2c3d4e5f6a7b8c9d0"]
            mail.tracking = [.opens, .clicks]
            try await mail.deliverNow(on: app.cumulus.mail)
            let sent = try #require(outbox.last(to: "reader@example.com"))
            #expect(sent.mail.metadata["newsletter_id"] == "65f0a1b2c3d4e5f6a7b8c9d0")
            #expect(sent.mail.tracking == [.opens, .clicks])
        }
    }

    @Test("mails come back in delivery order")
    func mailsAreReturnedInDeliveryOrder() async throws {
        try await withBareMailApp { app in
            let outbox = app.cumulus.mail.recording()
            for subject in ["one", "two", "three"] {
                try await greeting(subject: subject).deliverNow(on: app.cumulus.mail)
            }
            #expect(outbox.all.map(\.mail.subject) == ["one", "two", "three"])
        }
    }

    @Test("last(to:) is the newest mail to exactly that address")
    func lastToReturnsTheNewestForThatAddress() async throws {
        try await withBareMailApp { app in
            let outbox = app.cumulus.mail.recording()
            try await greeting(to: "a@example.com", subject: "first").deliverNow(on: app.cumulus.mail)
            try await greeting(to: "b@example.com", subject: "other").deliverNow(on: app.cumulus.mail)
            try await greeting(to: "a@example.com", subject: "second").deliverNow(on: app.cumulus.mail)
            #expect(outbox.last(to: "a@example.com")?.mail.subject == "second")
            #expect(outbox.last(to: "b@example.com")?.mail.subject == "other")
            #expect(outbox.last(to: "nobody@example.com") == nil)
            #expect(outbox.last(to: "A@example.com") == nil)
        }
    }

    @Test("concurrent deliveries are all recorded")
    func concurrentDeliveriesAreAllRecorded() async throws {
        try await withBareMailApp { app in
            let outbox = app.cumulus.mail.recording()
            let service = app.cumulus.mail
            try await withThrowingTaskGroup(of: Void.self) { group in
                for number in 0..<100 {
                    group.addTask { try await greeting(subject: "Mail \(number)").deliverNow(on: service) }
                }
                try await group.waitForAll()
            }
            #expect(outbox.all.count == 100)
            #expect(Set(outbox.all.map(\.mail.subject)) == Set((0..<100).map { "Mail \($0)" }))
        }
    }

    @Test("a mail refused before delivery is not recorded")
    func refusedMailIsNotRecorded() async throws {
        try await withBareMailApp(defaultFrom: nil) { app in
            let outbox = app.cumulus.mail.recording()
            await #expect(throws: MailDeliveryError.noSender) {
                try await greeting().deliverNow(on: app.cumulus.mail)
            }
            app.cumulus.mail.defaultFrom = EmailAddress("news@example.com")
            await #expect(throws: MailDeliveryError.unsafeHeaderValue(field: .subject)) {
                try await greeting(subject: "a\r\nBcc: x@example.com").deliverNow(on: app.cumulus.mail)
            }
            #expect(outbox.all.isEmpty)
        }
    }

    @Test("linkPaths are the base URL's hrefs, as path and query, in order")
    func linkPathsAreTheBaseURLHrefsInOrder() async throws {
        try await withBareMailApp { app in
            let outbox = app.cumulus.mail.recording()
            let html = """
                <a href="http://localhost:8080/a?x=1&amp;y=2">a</a>
                <a href="https://other.example/skip">skip</a>
                <a class="x" href='http://localhost:8080/b'>b</a>
                <a href="http://localhost:8080/c#section">c</a>
                <a href="http://localhost:8080">root</a>
                <a href="http://localhost:8080?x=1">query</a>
                """
            try await linkMail(html: html).deliverNow(on: app.cumulus.mail)
            let sent = try #require(outbox.last(to: "reader@example.com"))
            #expect(sent.linkPaths == ["/a?x=1&y=2", "/b", "/c", "/", "/?x=1"])
        }
    }

    @Test("lookalike origins, data-href and relative links are not links")
    func lookalikeOriginsAreNotLinks() async throws {
        try await withBareMailApp { app in
            let outbox = app.cumulus.mail.recording()
            let html = """
                <a href="http://localhost:8080.evil.example/x">1</a>
                <a href="http://localhost:80801/x">2</a>
                <a data-href="http://localhost:8080/x">3</a>
                <a href="/x">4</a>
                """
            try await linkMail(html: html).deliverNow(on: app.cumulus.mail)
            #expect(try #require(outbox.all.first).linkPaths.isEmpty)
        }
    }

    @Test("a mail with no link has no link paths, and a text-only link is not found")
    func mailWithNoLinkHasNoLinkPaths() async throws {
        try await withBareMailApp { app in
            let outbox = app.cumulus.mail.recording()
            try await linkMail(html: "<p>No links</p>").deliverNow(on: app.cumulus.mail)
            try await linkMail(
                html: "<p>No links</p>", text: "http://localhost:8080/subscriber_session?token=t",
                to: "text@example.com"
            ).deliverNow(on: app.cumulus.mail)
            for sent in outbox.all {
                #expect(sent.linkPaths.isEmpty)
                #expect(sent.linkPaths.first { $0.hasPrefix("/subscriber_session") } == nil)
            }
        }
    }

    @Test("link paths follow the base URL configured, even after recording()")
    func linkPathsFollowTheConfiguredBaseURL() async throws {
        try await withBareMailApp { app in
            let outbox = app.cumulus.mail.recording()
            app.cumulus.baseURL = try BaseURL("https://fixture.example")
            try await linkMail(html: #"<a href="https://fixture.example/in?t=1">x</a>"#)
                .deliverNow(on: app.cumulus.mail)
            try await linkMail(html: #"<a href="http://localhost:8080/out">x</a>"#)
                .deliverNow(on: app.cumulus.mail)
            #expect(outbox.all.map(\.linkPaths) == [["/in?t=1"], []])
        }
    }

    @Test("a second recording() replaces the first outbox")
    func secondRecordingReplacesTheFirst() async throws {
        try await withBareMailApp { app in
            let first = app.cumulus.mail.recording()
            try await greeting(subject: "one").deliverNow(on: app.cumulus.mail)
            let second = app.cumulus.mail.recording()
            try await greeting(subject: "two").deliverNow(on: app.cumulus.mail)
            #expect(first.all.map(\.mail.subject) == ["one"])
            #expect(second.all.map(\.mail.subject) == ["two"])
        }
    }
}

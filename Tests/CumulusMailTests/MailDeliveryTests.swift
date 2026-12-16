import CumulusCore
import CumulusMail
import Testing
import Vapor
import VaporTesting

/// `deliverNow(on:)` and `app.cumulus.mail` (ADR 0042 decisions 1, 5 and 7;
/// ADR 0043): every test runs on a bare application with no routes and no
/// request.
@Suite("Mail delivery")
struct MailDeliveryTests {
    @Test("a mail is sent from the configured default sender")
    func defaultFromIsUsed() async throws {
        try await withMailApp { app, log in
            try await greeting().deliverNow(on: app.cumulus.mail)
            let sent = await log.sent
            #expect(sent.count == 1)
            #expect(sent.first?.mail == greeting())
            #expect(sent.first?.from == EmailAddress("news@example.com", name: "Example News"))
        }
    }

    @Test("the default delivery is the log, and sending through it succeeds")
    func defaultDeliveryIsLog() async throws {
        let app = try await Application.make(.testing)
        do {
            #expect(app.cumulus.mail.delivery is LogDelivery)
            #expect(app.cumulus.mail.defaultFrom == nil)
            app.cumulus.mail.defaultFrom = EmailAddress("news@example.com")
            try await greeting().deliverNow(on: app.cumulus.mail)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    /// ADR 0042 decision 1: a mailer declines by returning `nil`, and
    /// optional chaining sends nothing.
    @Test("a declined mail is not delivered")
    func declinedMailIsNotDelivered() async throws {
        try await withMailApp { app, log in
            let declined: Mail? = nil
            try await declined?.deliverNow(on: app.cumulus.mail)
            #expect(await log.sent.isEmpty)
            let accepted: Mail? = greeting()
            try await accepted?.deliverNow(on: app.cumulus.mail)
            #expect(await log.sent.count == 1)
        }
    }

    @Test("an error from the delivery reaches the caller as the same case")
    func deliveryErrorPropagates() async throws {
        try await withMailApp(failure: .unavailable(status: 503)) { app, _ in
            await #expect(throws: MailDeliveryError.unavailable(status: 503)) {
                try await greeting().deliverNow(on: app.cumulus.mail)
            }
        }
    }

    @Test("req.mail is the application's mail service")
    func requestMailIsTheApplicationService() async throws {
        try await withMailApp { app, log in
            let req = Request(application: app, on: app.eventLoopGroup.next())
            #expect(req.mail.delivery is RecordingDelivery)
            #expect(req.mail.defaultFrom == app.cumulus.mail.defaultFrom)
            try await greeting().deliverNow(on: req.mail)
            #expect(await log.sent.count == 1)
        }
    }

    // MARK: ADR 0043

    @Test("a mail with no sender configured is refused, naming the setting")
    func missingFromIsRefused() async throws {
        try await withMailApp(defaultFrom: nil) { app, log in
            await #expect(throws: MailDeliveryError.noSender) {
                try await greeting().deliverNow(on: app.cumulus.mail)
            }
            #expect(await log.sent.isEmpty)
        }
        #expect(MailDeliveryError.noSender.description.contains("app.cumulus.mail.defaultFrom"))
    }

    /// The breaks a header injection needs, and NEL (U+0085), which some
    /// parsers treat as one. `"\r\n"` is a single `Character`, so a
    /// `contains("\n")` scan misses it.
    static let lineBreaks = ["\r", "\n", "\r\n", "\u{85}", "\0"]

    @Test("a listUnsubscribe value with a line break is refused", arguments: lineBreaks)
    func headerInjectionIsRefused(lineBreak: String) async throws {
        let mail = greeting(listUnsubscribe: "https://example.com/u\(lineBreak)Bcc: all@example.com")
        try await expectRefused(mail, field: .listUnsubscribe)
    }

    @Test("a recipient address or name with a line break is refused", arguments: lineBreaks)
    func recipientWithLineBreakIsRefused(lineBreak: String) async throws {
        try await expectRefused(
            greeting(to: "a@example.com\(lineBreak)Bcc: all@example.com"), field: .toAddress)
        try await expectRefused(greeting(name: "Ada\(lineBreak)Bcc: all@example.com"), field: .toName)
    }

    @Test("a subject with a line break is refused", arguments: lineBreaks)
    func subjectWithLineBreakIsRefused(lineBreak: String) async throws {
        try await expectRefused(greeting(subject: "Hi\(lineBreak)Bcc: all@example.com"), field: .subject)
    }

    @Test("a sender address or name with a line break is refused", arguments: lineBreaks)
    func senderWithLineBreakIsRefused(lineBreak: String) async throws {
        try await withMailApp(defaultFrom: EmailAddress("news@example.com\(lineBreak)Bcc: x")) { app, log in
            await #expect(throws: MailDeliveryError.unsafeHeaderValue(field: .fromAddress)) {
                try await greeting().deliverNow(on: app.cumulus.mail)
            }
            #expect(await log.sent.isEmpty)
        }
        try await withMailApp(defaultFrom: EmailAddress("news@example.com", name: "News\(lineBreak)")) {
            app, log in
            await #expect(throws: MailDeliveryError.unsafeHeaderValue(field: .fromName)) {
                try await greeting().deliverNow(on: app.cumulus.mail)
            }
            #expect(await log.sent.isEmpty)
        }
    }

    /// ADR 0043 decision 2: the check runs at delivery, so a mail changed
    /// after it was built is checked too.
    @Test("a mail mutated after it was built is checked")
    func mutatedMailIsChecked() async throws {
        var mail = greeting()
        mail.subject = "Hi\r\nBcc: all@example.com"
        try await expectRefused(mail, field: .subject)
    }

    @Test("a tab is allowed, and accepted values reach the delivery verbatim")
    func tabIsAllowed() async throws {
        try await withMailApp { app, log in
            let mail = greeting(
                to: "reader@example.com", name: "Ada\tLovelace", subject: "Weekly\tdigest — café",
                listUnsubscribe: "https://example.com/u?x=1")
            try await mail.deliverNow(on: app.cumulus.mail)
            #expect(await log.sent.first?.mail == mail)
        }
    }

    @Test("the refusal names the field and never the value")
    func errorNeverContainsTheValue() {
        for field in [
            MailHeaderField.toAddress, .toName, .fromAddress, .fromName, .subject, .listUnsubscribe,
        ] {
            let text = MailDeliveryError.unsafeHeaderValue(field: field).description
            #expect(text.contains(field.rawValue))
            #expect(!text.contains("Bcc"))
        }
    }

    private func expectRefused(_ mail: Mail, field: MailHeaderField) async throws {
        try await withMailApp { app, log in
            await #expect(throws: MailDeliveryError.unsafeHeaderValue(field: field)) {
                try await mail.deliverNow(on: app.cumulus.mail)
            }
            #expect(await log.sent.isEmpty)
        }
    }

    /// ADR 0078 decision 4: the ADR 0043 scan does not extend to metadata.
    @Test("metadata holding a line break is delivered, not refused")
    func metadataIsNotScanned() async throws {
        try await withMailApp { app, log in
            var mail = greeting()
            mail.metadata = ["k\r\nBcc": "a\r\nb"]
            try await mail.deliverNow(on: app.cumulus.mail)
            #expect(await log.sent.first?.mail == mail)
        }
    }
}

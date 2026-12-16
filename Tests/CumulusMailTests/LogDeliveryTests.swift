import CumulusMail
import Testing
import Vapor
import VaporTesting

/// `.log` (ADR 0042 decision 7): recipient, subject and text part at `.info`;
/// never the HTML part.
@Suite("Log delivery")
struct LogDeliveryTests {
    static func logger(_ recorder: LogRecorder) -> Logger {
        Logger(label: "cumulus.mail.test") { _ in CapturingLogHandler(recorder: recorder) }
    }

    @Test("the recipient, the subject and the text part are logged at info")
    func logDeliveryLogsRecipientSubjectAndText() async throws {
        let logs = LogRecorder()
        try await withBareMailApp(logger: Self.logger(logs)) { app in
            #expect(app.cumulus.mail.delivery is LogDelivery)
            try await greeting(subject: "Welcome aboard").deliverNow(on: app.cumulus.mail)
        }
        let mailLogs = logs.records.filter { $0.message.contains("reader@example.com") }
        #expect(mailLogs.count == 1)
        let record = try #require(mailLogs.first)
        #expect(record.level == .info)
        #expect(record.message.contains("Welcome aboard"))
        #expect(record.message.contains("Hello, Ada!"))
    }

    @Test("the HTML part is never logged")
    func logDeliveryNeverLogsTheHTMLPart() async throws {
        let logs = LogRecorder()
        try await withBareMailApp(logger: Self.logger(logs)) { app in
            try await greeting().deliverNow(on: app.cumulus.mail)
        }
        #expect(!logs.records.isEmpty)
        for record in logs.records {
            #expect(!record.message.contains("<p>"))
            #expect(!record.message.contains("<html>"))
        }
    }

    @Test("neither metadata nor tracking is logged")
    func logDeliveryLogsNeitherMetadataNorTracking() async throws {
        let logs = LogRecorder()
        try await withBareMailApp(logger: Self.logger(logs)) { app in
            var mail = greeting()
            mail.metadata = ["newsletter_id": "marker-370"]
            mail.tracking = [.opens, .clicks]
            try await mail.deliverNow(on: app.cumulus.mail)
        }
        #expect(!logs.records.isEmpty)
        for record in logs.records {
            #expect(!record.message.contains("marker-370"))
            #expect(!record.message.contains("newsletter_id"))
        }
    }
}

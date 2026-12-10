import CumulusCore
import CumulusMail
import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

/// The boot refusal of `.log` (ADR 0042 decision 7, narrowed by ADR 0052):
/// outside development and testing, an app with a sender does not boot while
/// its delivery is `LogDelivery`. The `assets` command is exempt.
@Suite("Log delivery boot refusal")
struct LogDeliveryBootTests {
    static let sender = EmailAddress("news@example.com", name: "Example News")

    @Test("a production boot with a sender and the default delivery fails, naming the setting")
    func productionBootWithSenderAndDefaultDeliveryFails() async throws {
        try await expectBootRefused(in: "production") { _ in }
    }

    @Test("an explicit .log is refused too")
    func explicitLogIsRefusedToo() async throws {
        try await expectBootRefused(in: "production") { app in
            app.cumulus.mail.delivery = .log
        }
    }

    @Test("staging is refused too: every environment but development and testing")
    func stagingIsRefusedToo() async throws {
        try await expectBootRefused(in: "staging") { _ in }
    }

    @Test(
        "development and testing boot with a sender and .log",
        arguments: ["development", "testing"])
    func developmentAndTestingBoot(name: String) async throws {
        try await withApp(name) { app in
            app.cumulus.mail.defaultFrom = Self.sender
            app.cumulus.mail.delivery = .log
            _ = try app.testing()
        }
    }

    @Test("a production boot with SendGrid boots")
    func productionBootsWithSendGrid() async throws {
        try await withApp("production") { app in
            app.cumulus.mail.defaultFrom = Self.sender
            app.cumulus.mail.delivery = .sendGrid(apiKey: "SG.x")
            _ = try app.testing()
        }
    }

    @Test("a production boot with the file delivery boots and writes nothing")
    func productionBootsWithFileDelivery() async throws {
        try await withTemporaryPath { directory in
            try await withApp("production") { app in
                app.cumulus.mail.defaultFrom = Self.sender
                app.cumulus.mail.delivery = .file(directory: directory.path)
                _ = try app.testing()
            }
            #expect(!FileManager.default.fileExists(atPath: directory.path))
        }
    }

    @Test("a production boot with an app's own delivery boots")
    func productionBootsWithAnAppDelivery() async throws {
        try await withApp("production") { app in
            app.cumulus.mail.defaultFrom = Self.sender
            app.cumulus.mail.delivery = RecordingDelivery()
            _ = try app.testing()
        }
    }

    @Test("a production boot with the recording outbox boots")
    func productionBootsWithTheRecordingOutbox() async throws {
        try await withApp("production") { app in
            app.cumulus.mail.defaultFrom = Self.sender
            _ = app.cumulus.mail.recording()
            _ = try app.testing()
        }
    }

    @Test("App assets build in production boots with a sender and .log")
    func assetsCommandIsExempt() async throws {
        try await withApp("production", arguments: ["App", "assets", "build"]) { app in
            app.cumulus.mail.defaultFrom = Self.sender
            app.cumulus.mail.delivery = .log
            _ = try app.testing()
        }
    }

    @Test("a production boot with no sender boots with .log, and sending fails without logging the mail")
    func noSenderBootsWithLog() async throws {
        let logs = LogRecorder()
        try await withApp("production") { app in
            app.logger = Logger(label: "cumulus.mail.test") { _ in CapturingLogHandler(recorder: logs) }
            _ = try app.testing()
            #expect(app.cumulus.mail.delivery is LogDelivery)
            await #expect(throws: MailDeliveryError.noSender) {
                try await greeting().deliverNow(on: app.cumulus.mail)
            }
        }
        #expect(!logs.records.contains { $0.message.contains("reader@example.com") })
    }

    @Test("a sender set and then cleared boots")
    func clearedSenderBoots() async throws {
        try await withApp("production") { app in
            app.cumulus.mail.defaultFrom = Self.sender
            app.cumulus.mail.defaultFrom = nil
            _ = try app.testing()
        }
    }

    @Test("the error names both settings, the environment and a delivery that sends")
    func errorText() {
        let text = MailConfigurationError.logDelivery(environment: "production").description
        #expect(text.contains("app.cumulus.mail.delivery"))
        #expect(text.contains("app.cumulus.mail.defaultFrom"))
        #expect(text.contains("production"))
        #expect(text.contains(".sendGrid("))
    }

    /// An application in `name`, handed to `body` and shut down afterwards.
    /// `arguments` is explicit: an environment's default is the test runner's
    /// command line.
    private func withApp(
        _ name: String, arguments: [String] = ["App"], _ body: (Application) async throws -> Void
    ) async throws {
        let app = try await Application.make(Environment(name: name, arguments: arguments))
        do {
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    /// Boots an application in `name` with a sender, after `configure`, and
    /// expects ``MailConfigurationError/logDelivery(environment:)``.
    private func expectBootRefused(
        in name: String, configure: (Application) throws -> Void
    ) async throws {
        try await withApp(name) { app in
            app.cumulus.mail.defaultFrom = Self.sender
            try configure(app)
            let error = #expect(throws: MailConfigurationError.self) { _ = try app.testing() }
            #expect(error == .logDelivery(environment: name))
            #expect(error?.description.contains("app.cumulus.mail.delivery") == true)
        }
    }
}

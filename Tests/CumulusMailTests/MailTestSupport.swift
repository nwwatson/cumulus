import CumulusData
import CumulusMail
import CumulusTesting
import CumulusView
import Foundation
import MongoKitten
import Synchronization
import Testing
import Vapor

/// A hand-written mail layout: what `layouts/mailer.html` compiles to,
/// reduced to a frame around `@children`.
struct TestMailLayout: Layout {
    var children: Slot = .empty

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<html><body>")
        children.render(into: &buffer, context: context)
        buffer.raw("</body></html>")
    }
}

/// The HTML part: a greeting inside ``TestMailLayout``, the way a compiled
/// `@layout(…)` page renders.
struct GreetingMail: Template {
    var name: String

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        var layout = TestMailLayout()
        let name = name
        layout.children = Slot { buffer, _ in
            buffer.raw("<p>Hello, ")
            buffer.text(name)
            buffer.raw("!</p>")
        }
        layout.render(into: &buffer, context: context)
    }
}

/// The text part of ``GreetingMail``.
struct GreetingMailText: TextTemplate {
    var name: String

    func render(into buffer: inout TextBuffer, context: RenderContext) {
        buffer.raw("Hello, ")
        buffer.text(name)
        buffer.raw("!\n")
    }
}

/// Writes every request-only member of the context a mail renders with, and
/// an asset path (ADR 0042 decision 3).
struct ContextProbeMail: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("notice=")
        buffer.text(context.flash.notice ?? "")
        buffer.raw(" alert=")
        buffer.text(context.flash.alert ?? "")
        buffer.raw(" field=")
        buffer.text(context.csrfTokenField)
        buffer.raw(" meta=")
        buffer.text(context.csrfMetaTags)
        buffer.raw(" importmap=")
        buffer.text(context.importmapTags)
        buffer.raw(" asset=")
        buffer.text(context.assetPath("logo.png"))
    }
}

/// The text part of ``ContextProbeMail``.
struct ContextProbeMailText: TextTemplate {
    func render(into buffer: inout TextBuffer, context: RenderContext) {
        buffer.raw("notice=")
        buffer.text(context.flash.notice ?? "")
        buffer.raw(" asset=")
        buffer.text(context.assetPath("logo.png"))
    }
}

/// A greeting mail to `to`.
func greeting(
    to address: String = "reader@example.com", name: String? = nil, subject: String = "Hello",
    listUnsubscribe: String? = nil
) -> Mail {
    Mail(
        to: EmailAddress(address, name: name), subject: subject, html: GreetingMail(name: "Ada"),
        text: GreetingMailText(name: "Ada"), listUnsubscribe: listUnsubscribe)
}

/// What a ``RecordingDelivery`` was handed.
actor DeliveryLog {
    private(set) var sent: [(mail: Mail, from: EmailAddress)] = []

    func append(_ mail: Mail, from: EmailAddress) {
        sent.append((mail, from))
    }
}

/// A delivery that records each mail and its sender, or throws `failure`.
/// The framework's recording outbox is `Outbox`; this is the test's own, with
/// `failure:` to inject.
struct RecordingDelivery: MailDelivery {
    let log = DeliveryLog()
    var failure: MailDeliveryError?

    func deliver(_ mail: Mail, from: EmailAddress, client: any Client, logger: Logger)
        async throws(MailDeliveryError)
    {
        if let failure { throw failure }
        await log.append(mail, from: from)
    }
}

/// A bare testing application (no routes, no request) with a recording
/// delivery and a sender, handed to `test` and shut down afterwards.
func withMailApp(
    defaultFrom: EmailAddress? = EmailAddress("news@example.com", name: "Example News"),
    failure: MailDeliveryError? = nil,
    _ test: (Application, DeliveryLog) async throws -> Void
) async throws {
    let app = try await Application.make(.testing)
    let delivery = RecordingDelivery(failure: failure)
    do {
        app.cumulus.mail.delivery = delivery
        app.cumulus.mail.defaultFrom = defaultFrom
        try await test(app, delivery.log)
    } catch {
        try? await app.asyncShutdown()
        throw error
    }
    try await app.asyncShutdown()
}

/// A mail whose HTML part is `html`, as the test wrote it.
struct LinkMail: Template {
    var html: String

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw(SafeHTML(trusted: html))
    }
}

/// A mail to `address` whose HTML part is `html` and whose text part is `text`.
func linkMail(
    html: String, text: String = "text part", to address: String = "reader@example.com",
    subject: String = "Links", listUnsubscribe: String? = nil
) -> Mail {
    Mail(
        to: EmailAddress(address), subject: subject, html: LinkMail(html: html),
        text: TextOnly(text: text),
        listUnsubscribe: listUnsubscribe)
}

/// A text part that is `text`.
struct TextOnly: TextTemplate {
    var text: String

    func render(into buffer: inout TextBuffer, context: RenderContext) {
        buffer.text(text)
    }
}

/// Every message logged through a ``CapturingLogHandler``.
final class LogRecorder: Sendable {
    private let recorded = Mutex<[(level: Logger.Level, message: String)]>([])

    func append(_ level: Logger.Level, _ message: String) {
        recorded.withLock { $0.append((level, message)) }
    }

    /// Every record, in order.
    var records: [(level: Logger.Level, message: String)] {
        recorded.withLock { $0 }
    }
}

/// A `LogHandler` that records into a ``LogRecorder``.
struct CapturingLogHandler: LogHandler {
    let recorder: LogRecorder
    var metadata: Logger.Metadata = [:]
    var metadataProvider: Logger.MetadataProvider?
    var logLevel: Logger.Level = .trace

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        recorder.append(event.level, event.message.description)
    }
}

/// A fresh temporary directory path (not created), removed afterwards along
/// with whatever the test put there.
func withTemporaryPath(_ body: (URL) async throws -> Void) async throws {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("cumulus-mail-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: url) }
    try await body(url)
}

/// A bare application with a sender and the default (log) delivery, handed
/// to `test` and shut down afterwards.
func withBareMailApp(
    defaultFrom: EmailAddress? = EmailAddress("news@example.com", name: "Example News"),
    logger: Logger? = nil,
    _ test: (Application) async throws -> Void
) async throws {
    let app = try await Application.make(.testing)
    if let logger { app.logger = logger }
    do {
        app.cumulus.mail.defaultFrom = defaultFrom
        try await test(app)
    } catch {
        try? await app.asyncShutdown()
        throw error
    }
    try await app.asyncShutdown()
}

/// `TestDatabase.url` with its database replaced by a fresh scratch name,
/// `cumulus_test_mail_<12 hex>`.
func scratchMailDatabaseURL() throws -> String {
    var components = try #require(
        URLComponents(string: TestDatabase.url),
        "CUMULUS_TEST_MONGO_URL is not a single-host URL; cannot derive a scratch database")
    let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)
    components.path = "/cumulus_test_mail_\(suffix)"
    return try #require(components.string)
}

/// A bare testing application with a sender, connected to its own scratch
/// database (the queue claims the oldest job in the whole collection, so
/// cases must not share one), handed to `test` with that database. The
/// database is dropped and the application shut down on both paths.
func withQueuedMailApp(
    defaultFrom: EmailAddress? = EmailAddress("news@example.com", name: "Example News"),
    _ test: (Application, Database) async throws -> Void
) async throws {
    let url = try scratchMailDatabaseURL()
    let app = try await Application.make(.testing)
    let db: Database
    do {
        db = try await app.cumulus.database.connect(to: url)
        app.cumulus.mail.defaultFrom = defaultFrom
    } catch {
        try? await app.asyncShutdown()
        throw error
    }
    do {
        try await test(app, db)
    } catch {
        try? await db.mongo.drop()
        try? await app.asyncShutdown()
        throw error
    }
    try? await db.mongo.drop()
    try await app.asyncShutdown()
}

import CumulusMail
import CumulusView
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
/// The framework's recording outbox is #298's; this is the test's own.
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

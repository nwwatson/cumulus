import CumulusCore
import CumulusData
import CumulusMail
import CumulusTesting
import CumulusView
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusFixtures

// Every action below returns a concrete type, never `some
// AsyncResponseEncodable`: with file-private types that shape hangs Swift
// 6.2.4 forever (#194).

/// A form page: its `<head>` writes the meta tags, as a layout does.
private struct ShareFormPage: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<head>\n")
        buffer.text(context.csrfMetaTags)
        buffer.raw("\n</head>\n<form method=\"post\" action=\"/shares\">")
        buffer.text(context.csrfTokenField)
        buffer.raw("<input name=\"email\"><input name=\"title\"></form>")
    }
}

/// The page the mailed link opens: the title and the `ref` the link carries.
private struct SharedNotePage: Template {
    var title: String
    var ref: String

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<h1>")
        buffer.text(title)
        buffer.raw("</h1><p>ref=")
        buffer.text(ref)
        buffer.raw("</p>")
    }
}

/// Shares a note by mail, as an app's `create` does.
private struct SharesController: Controller {
    struct Draft: Decodable {
        var email: String
        var title: String
    }

    func new(_ req: Request) async throws -> Rendered<ShareFormPage> {
        render(ShareFormPage())
    }

    func create(_ req: Request) async throws -> FormOutcome {
        let draft = try req.form(Draft.self)
        let note = Note(
            id: ObjectID(), title: draft.title, body: "Shared by mail.", author: Author(name: "Ada"))
        try await NoteMailer(baseURL: req.application.cumulus.baseURL)
            .shared(note, to: EmailAddress(draft.email)).deliverNow(on: req.mail)
        return .redirect(to: ShareRoutes.shares.newPath())
    }
}

/// The page behind the link in the mail. Named `NotesController` because the
/// route path comes from the controller's name, and `NoteMailer` links to
/// `/notes/:title`; it shadows the fixture's own in this file.
private struct NotesController: Controller {
    func show(_ req: Request, title: String) async throws -> Rendered<SharedNotePage> {
        render(SharedNotePage(title: title, ref: req.query[String.self, at: "ref"] ?? ""))
    }
}

/// The same path shape as the fixture's `Routes.notes`, which `NoteMailer`
/// uses to build the link; this suite keeps its own routes.
private enum ShareRoutes: RouteDefinition {
    static let shares = Resources(new: SharesController.new, create: SharesController.create)
    static let notes = Resources(param: "title", show: NotesController.show)

    static var body: some RouteContent {
        CumulusCore.Group(before: StartFormToken()) {
            shares
            notes
        }
    }
}

/// A bare application with only ``ShareRoutes`` and a sender; no database.
private func withShareApp(_ test: (Application) async throws -> Void) async throws {
    try await withApp(configure: { app in
        try app.cumulus.secrets.configure()
        try app.cumulus.routes(ShareRoutes.self)
        app.cumulus.mail.defaultFrom = EmailAddress("fixture@example.com")
    }) { app in
        try await test(app)
    }
}

/// The issue's round trip: a form posts, the app mails a link, the test
/// follows the link from the recorded mail (ADR 0042 decision 8).
@Suite("Mail round trip")
struct MailRoundTripTests {
    @Test("the browser follows the link in the mail the app sent")
    func browserFollowsTheMailedLink() async throws {
        try await withShareApp { app in
            let outbox = app.cumulus.mail.recording()
            var browser = TestBrowser()
            try await app.testing().test(.GET, "/shares/new", headers: browser.headers) { response in
                #expect(response.status == .ok)
                browser.absorb(response.headers, body: response.body)
            }
            var headers = browser.headers
            headers.replaceOrAdd(name: .contentType, value: "application/x-www-form-urlencoded")
            try await app.testing().test(
                .POST, "/shares", headers: headers,
                body: ByteBuffer(string: "email=reader%40example.com&title=Lace")
            ) { response in
                #expect(response.status == .seeOther)
                browser.absorb(response.headers, body: response.body)
            }

            let sent = try #require(outbox.last(to: "reader@example.com"))
            #expect(sent.mail.subject == "Shared with you: Lace")
            #expect(sent.from == EmailAddress("fixture@example.com"))
            #expect(sent.linkPaths == ["/notes/Lace?ref=mail&to=reader%40example.com"])

            let link = try #require(sent.linkPaths.first)
            try await app.testing().test(.GET, link, headers: browser.headers) { response in
                #expect(response.status == .ok)
                #expect(response.body.string.contains("Lace"))
                #expect(response.body.string.contains("ref=mail"))
            }
        }
    }

    /// The negative control: without it the test above could pass with an
    /// action that never checks anything.
    @Test("a POST without the page's token sends nothing")
    func postWithoutTheTokenSendsNothing() async throws {
        try await withShareApp { app in
            let outbox = app.cumulus.mail.recording()
            try await app.testing().test(
                .POST, "/shares", headers: ["Content-Type": "application/x-www-form-urlencoded"],
                body: ByteBuffer(string: "email=reader%40example.com&title=Lace")
            ) { response in
                #expect(response.status == .unprocessableEntity)
            }
            #expect(outbox.all.isEmpty)
        }
    }
}

import CumulusCore
import CumulusData
import CumulusTesting
import CumulusView
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusFixtures

/// A form page: its `<head>` writes the meta tags, as a layout does.
private struct NoteFormPage: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<head>\n")
        buffer.text(context.csrfMetaTags)
        buffer.raw("\n</head>\n<form method=\"post\" action=\"/note_forms\">")
        buffer.text(context.csrfTokenField)
        buffer.raw("<input name=\"title\"></form>")
    }
}

/// Writes a `Note` from a form, as an admin's `create` does.
private struct NoteFormsController: Controller {
    struct Draft: Decodable {
        var title: String
    }

    func new(_ req: Request) async throws -> Rendered<NoteFormPage> {
        render(NoteFormPage())
    }

    func create(_ req: Request) async throws -> FormOutcome {
        let draft = try req.form(Draft.self)
        var note = Note(
            id: ObjectID(), title: draft.title, body: "Written through a form.",
            author: Author(name: "Ada Lovelace"))
        try await note.create(on: req.db)
        return .redirect(to: NoteFormRoutes.noteForms.newPath())
    }
}

private enum NoteFormRoutes: RouteDefinition {
    static let noteForms = Resources(new: NoteFormsController.new, create: NoteFormsController.create)

    static var body: some RouteContent {
        CumulusCore.Group(before: StartFormToken()) { noteForms }
    }
}

/// Boots an app on the test database with only ``NoteFormRoutes``: the
/// fixture app itself does not grow a form.
private func withNoteFormApp(_ test: (Application) async throws -> Void) async throws {
    try await withApp(configure: { app in
        try await app.cumulus.database.connect(to: TestDatabase.url)
        try app.cumulus.secrets.configure()
        try app.cumulus.routes(NoteFormRoutes.self)
    }) { app in
        try await test(app)
    }
}

/// The form-token check against a real model write (ADR 0029 decision 7).
@Suite(
    "Form token integration",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() })
struct FormTokenIntegrationTests {
    private let form: HTTPHeaders = ["Content-Type": "application/x-www-form-urlencoded"]

    @Test("a POST with no token is a 422 and writes no Note")
    func noTokenWritesNothing() async throws {
        try await withNoteFormApp { app in
            let db = try #require(app.cumulus.database.current)
            let title = "forged-\(UUID().uuidString)"
            try await app.testing().test(
                .POST, "/note_forms", headers: form, body: ByteBuffer(string: "title=\(title)")
            ) { response in
                #expect(response.status == .unprocessableEntity)
            }
            #expect(try await Note.where(\.title == title).exists(on: db) == false)
        }
    }

    /// The positive control: without it, the case above could pass because
    /// the action never writes at all.
    @Test("a POST carrying the page's token writes the Note")
    func tokenWritesTheNote() async throws {
        try await withNoteFormApp { app in
            let db = try #require(app.cumulus.database.current)
            let title = "genuine-\(UUID().uuidString)"
            var browser = TestBrowser()
            try await app.testing().test(.GET, "/note_forms/new", headers: browser.headers) { response in
                #expect(response.status == .ok)
                browser.absorb(response.headers, body: response.body)
            }
            var headers = browser.headers
            headers.replaceOrAdd(name: .contentType, value: "application/x-www-form-urlencoded")
            try await app.testing().test(
                .POST, "/note_forms", headers: headers, body: ByteBuffer(string: "title=\(title)")
            ) { response in
                #expect(response.status == .seeOther)
                browser.absorb(response.headers, body: response.body)
            }
            #expect(try await Note.where(\.title == title).exists(on: db))
            if let note = try await Note.where(\.title == title).first(on: db) {
                try await note.delete(on: db)
            }
        }
    }
}

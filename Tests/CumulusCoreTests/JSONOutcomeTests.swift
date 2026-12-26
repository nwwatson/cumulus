import CumulusTesting
import CumulusView
import Foundation
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs
//
// Concrete return types only: `some` over a test type hangs Swift 6.2.4 on
// Linux (#194). Names no other file in the target uses.

/// What a JSON save answers, with a renamed key as Prose's `edit_url`.
private struct SavedNote: Content {
    let slug: String
    let editURL: String

    enum CodingKeys: String, CodingKey {
        case slug
        case editURL = "edit_url"
    }
}

/// The form again, with its errors.
private struct NoteForm: Template {
    let errors: [String]

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<form>")
        for error in errors {
            buffer.raw("<b>")
            buffer.text(error)
            buffer.raw("</b>")
        }
        buffer.raw("</form>")
    }
}

/// How many times ``CountedForm`` rendered; only `?kind=counted` uses it.
private let countedFormRenders = Mutex(0)

/// A form that counts its renders, to show a JSON answer renders no page.
private struct CountedForm: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        countedFormRenders.withLock { $0 += 1 }
        buffer.raw("<form></form>")
    }
}

/// The page a redirect lands on: `notice=<notice or -> alert=<alert or ->`.
private struct NotePage: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("notice=")
        buffer.text(context.flash.notice ?? "-")
        buffer.raw(" alert=")
        buffer.text(context.flash.alert ?? "-")
    }
}

/// Answers each outcome, picked by `?kind=`.
private struct NotesController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        req.adminLog("create")
        switch req.query[String.self, at: "kind"] {
        case "invalid":
            return .invalid(
                render(NoteForm(errors: ["Title can't be blank"])), json: ["errors": ["Title can't be blank"]]
            )
        case "counted":
            return .invalid(render(CountedForm()), json: ["errors": ["Counted."]])
        case "plain-invalid":
            return .invalid(render(NoteForm(errors: ["Invalid."])))
        case "plain-redirect":
            return .redirect(to: RoutePath("/page"), notice: "Plain.")
        default:
            return .redirect(
                to: RoutePath("/notes/a/edit"), notice: "Saved.", alert: "Look.",
                json: SavedNote(slug: "a", editURL: "/notes/a/edit"))
        }
    }

    func page(_ req: Request) async throws -> Rendered<NotePage> {
        render(NotePage())
    }
}

private enum NoteRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(create: NotesController.create)
        Get("page", NotesController.page)
    }
}

/// Runs `test` against ``NoteRoutes`` with signed cookies on, the asset
/// middleware mounted, the form-token page and a fresh ``RouteLog``.
private func withNoteApp(_ test: (Application, RouteLog) async throws -> Void) async throws {
    let log = RouteLog()
    try await withCookieApp(
        routes: NoteRoutes.self,
        setup: { app in
            app.storage[AdminLogKey.self] = log
            app.cumulus.assets.configure()
            addFormTokenPage(to: app)
        }, { app in try await test(app, log) })
}

/// `headers` with `Accept` set to `accept`, or left without one.
private func accepting(_ headers: HTTPHeaders, _ accept: String?) -> HTTPHeaders {
    var headers = headers
    headers.remove(name: .accept)
    if let accept { headers.add(name: .accept, value: accept) }
    return headers
}

/// The `Set-Cookie` headers for `flash` on `response`.
private func flashCookies(_ response: TestingHTTPResponse) -> [String] {
    response.headers[.setCookie].filter { $0.hasPrefix("flash=") }
}

/// What the autosave client sends (`Accept: application/json`).
private let jsonAccept = "application/json"

// MARK: Tests

/// `json:` on `FormOutcome.redirect` and `.invalid` (#403, ADR 0063
/// decision 6), negotiated by ADR 0039 decision 1's `Accept` rule.
@Suite("FormOutcome json:")
struct JSONOutcomeTests {
    @Test(
        "Accept ranking application/json above text/html gets the JSON; anything else gets the 303",
        arguments: [
            (jsonAccept, true),
            ("application/json, text/html;q=0.9", true),
            ("application/*", true),
            ("text/html;q=0.5, application/json", true),
            ("text/html;q=0.5, */*;q=0.9", false),
            (nil, false),
            ("*/*", false),
            ("text/html, application/json", false),
            ("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", false),
            ("text/vnd.turbo-stream.html, text/html, application/xhtml+xml", false),
        ] as [(String?, Bool)])
    func negotiatesJSONByAccept(accept: String?, json: Bool) async throws {
        try await withNoteApp { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/notes", headers: accepting(browser.headers, accept)) {
                response in
                if json {
                    #expect(response.status == .ok)
                    #expect(response.headers.contentType == .json)
                    #expect(response.headers[.cacheControl].isEmpty)
                    let body = try JSONSerialization.jsonObject(with: Data(response.body.string.utf8))
                    #expect(body as? [String: String] == ["slug": "a", "edit_url": "/notes/a/edit"])
                } else {
                    #expect(response.status == .seeOther)
                    #expect(response.headers.first(name: .location) == "/notes/a/edit")
                    #expect(response.body.readableBytes == 0)
                }
            }
        }
    }

    @Test("the JSON answer leaves the flash alone; the 303 writes it")
    func jsonLeavesFlashAlone() async throws {
        try await withNoteApp { app, _ in
            var browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/notes", headers: accepting(browser.headers, jsonAccept)) {
                response in
                #expect(response.status == .ok)
                #expect(flashCookies(response).isEmpty)
                browser.absorb(response.headers, body: response.body)
            }
            try await app.testing().test(.GET, "/page", headers: browser.headers) { response in
                #expect(response.body.string == "notice=- alert=-")
            }
            try await app.testing().test(.POST, "/notes", headers: browser.headers) { response in
                #expect(response.status == .seeOther)
                #expect(!flashCookies(response).isEmpty)
                browser.absorb(response.headers, body: response.body)
            }
            try await app.testing().test(.GET, "/page", headers: browser.headers) { response in
                #expect(response.body.string == "notice=Saved. alert=Look.")
            }
        }
    }

    @Test("the JSON answer leaves an incoming flash for the next rendered page")
    func jsonKeepsIncomingFlash() async throws {
        try await withNoteApp { app, _ in
            var browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/notes?kind=plain-redirect", headers: browser.headers) {
                response in
                #expect(response.status == .seeOther)
                browser.absorb(response.headers, body: response.body)
            }
            try await app.testing().test(.POST, "/notes", headers: accepting(browser.headers, jsonAccept)) {
                response in
                #expect(response.status == .ok)
                #expect(flashCookies(response).isEmpty)
                browser.absorb(response.headers, body: response.body)
            }
            try await app.testing().test(.GET, "/page", headers: browser.headers) { response in
                #expect(response.body.string == "notice=Plain. alert=-")
            }
        }
    }

    @Test("invalid with json: renders no page for a JSON request")
    func jsonRendersNoPage() async throws {
        try await withNoteApp { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            let before = countedFormRenders.withLock { $0 }
            try await app.testing().test(
                .POST, "/notes?kind=counted", headers: accepting(browser.headers, jsonAccept)
            ) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(response.headers.contentType == .json)
            }
            #expect(countedFormRenders.withLock { $0 } == before)
            try await app.testing().test(.POST, "/notes?kind=counted", headers: browser.headers) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(response.body.string == "<form></form>")
            }
            #expect(countedFormRenders.withLock { $0 } == before + 1)
        }
    }

    @Test("invalid with json: answers JSON with a 422, and the page with a 422 otherwise")
    func invalidAnswers422EitherWay() async throws {
        try await withNoteApp { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/notes?kind=invalid", headers: accepting(browser.headers, jsonAccept)
            ) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(response.headers.contentType == .json)
                let body = try JSONSerialization.jsonObject(with: Data(response.body.string.utf8))
                #expect(body as? [String: [String]] == ["errors": ["Title can't be blank"]])
            }
            try await app.testing().test(.POST, "/notes?kind=invalid", headers: browser.headers) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(response.headers.contentType == .html)
                #expect(response.body.string.contains("<b>Title can&#39;t be blank</b>"))
            }
        }
    }

    @Test("without json:, a JSON request gets the 303 and the 422 page as before")
    func noJSONTwinAnswersAsBefore() async throws {
        try await withNoteApp { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            let headers = accepting(browser.headers, jsonAccept)
            try await app.testing().test(.POST, "/notes?kind=plain-redirect", headers: headers) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/page")
            }
            try await app.testing().test(.POST, "/notes?kind=plain-invalid", headers: headers) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(response.headers.contentType == .html)
            }
        }
    }

    @Test("a JSON request without the form token is refused before the action runs")
    func formTokenStillChecked() async throws {
        try await withNoteApp { app, log in
            try await app.testing().test(
                .POST, "/notes", headers: accepting(TestBrowser().headers, jsonAccept)
            ) { response in
                #expect(response.status == .unprocessableEntity)
            }
            #expect(log.all.isEmpty)
        }
    }

    @Test("the token in a URL-encoded body passes, as autosave's URLSearchParams sends it")
    func formTokenInBodyPasses() async throws {
        try await withNoteApp { app, log in
            let browser = try await formTokenBrowser(app.testing())
            var headers = accepting(browser.headers, jsonAccept)
            headers.replaceOrAdd(name: "X-CSRF-Token", value: "undefined")
            let token = try #require(browser.formToken)
            try await app.testing().test(
                .POST, "/notes", headers: headers,
                beforeRequest: { req in
                    try req.content.encode(["authenticity_token": token], as: .urlEncodedForm)
                }
            ) { response in
                #expect(response.status == .ok)
                #expect(response.headers.contentType == .json)
            }
            #expect(log.all == ["create"])
        }
    }
}

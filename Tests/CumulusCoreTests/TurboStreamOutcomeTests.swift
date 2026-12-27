import CumulusTesting
import CumulusView
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs
//
// Concrete return types only: `some` over a test type hangs Swift 6.2.4 on
// Linux (#194). Names no other file in the target uses.

/// One streamed list item, escaping its text like any compiled template.
private struct ShoutRow: Template {
    let text: String

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<li>")
        buffer.text(text)
        buffer.raw("</li>")
    }
}

/// A form a stream replaces: the token field, an asset path, the flash it
/// was rendered with and its errors.
private struct ShoutForm: Template {
    let errors: [String]

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw(#"<form id="shout_form">"#)
        buffer.text(context.csrfTokenField)
        buffer.raw(#"<link href=""#)
        buffer.escaped(context.assetPath("a.css"))
        buffer.raw(#""><p>notice="#)
        buffer.text(context.flash.notice ?? "-")
        buffer.raw(" alert=")
        buffer.text(context.flash.alert ?? "-")
        buffer.raw("</p>")
        for error in errors {
            buffer.raw("<b>")
            buffer.text(error)
            buffer.raw("</b>")
        }
        buffer.raw("</form>")
    }
}

/// The page a redirect lands on: `notice=<notice or -> alert=<alert or ->`.
private struct ShoutPage: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("notice=")
        buffer.text(context.flash.notice ?? "-")
        buffer.raw(" alert=")
        buffer.text(context.flash.alert ?? "-")
    }
}

/// Answers each outcome, picked by `?kind=`.
private struct ShoutsController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        req.adminLog("create")
        switch req.query[String.self, at: "kind"] {
        case "failure":
            return .stream(
                .replace("shout_form", ShoutForm(errors: ["Body can't be blank"])),
                orRedirect: RoutePath("/page"), alert: "Not shouted.")
        case "form":
            return .stream(.replace("shout_form", ShoutForm(errors: [])), orRedirect: RoutePath("/page"))
        case "invalid":
            return .invalid(render(ShoutForm(errors: ["Invalid."])))
        case "redirect":
            return .redirect(to: RoutePath("/page"), notice: "Redirected.")
        case "remove":
            return .stream(
                .remove("shout_empty"), .append("shouts", ShoutRow(text: "hi")),
                orRedirect: RoutePath("/page"))
        case "empty":
            return .stream(orRedirect: RoutePath("/page"))
        default:
            return .stream(
                .append("shouts", ShoutRow(text: "a<b")), orRedirect: RoutePath("/page"),
                notice: "Shouted.", alert: "Loud.")
        }
    }

    /// A `Get` returning a stream outcome.
    func streamed(_ req: Request) async throws -> FormOutcome {
        .stream(.append("shouts", ShoutRow(text: "a<b")), orRedirect: RoutePath("/page"))
    }

    func page(_ req: Request) async throws -> Rendered<ShoutPage> {
        render(ShoutPage())
    }
}

/// The parent of the nested replies.
private struct ShoutBoardsController: Controller {
    func show(_ req: Request, slug: String) async throws -> String { "board \(slug)" }
}

/// A nested `create` answering a stream, as Prose's comments do (ADR 0063).
private struct ShoutRepliesController: Controller {
    func create(_ req: Request, slug: String) async throws -> FormOutcome {
        req.adminLog("reply \(slug)")
        return .stream(
            .append("replies", ShoutRow(text: "reply to \(slug)")),
            orRedirect: ShoutRoutes.boards.path(slug).anchor("replies"))
    }
}

private enum ShoutRoutes: RouteDefinition {
    static let boards = Resources(param: "slug", show: ShoutBoardsController.show)
    static let replies: NestedResources<ShoutRepliesController, String, String> = NestedResources(
        under: boards, param: "id", create: ShoutRepliesController.create)

    static var body: some RouteContent {
        Resources(create: ShoutsController.create)
        Get("page", ShoutsController.page)
        Get("shout_stream", ShoutsController.streamed)
        boards
        replies
    }
}

/// Runs `test` against ``ShoutRoutes`` with signed cookies on, the asset
/// middleware mounted, the form-token page and a fresh ``RouteLog``.
private func withShoutApp(_ test: (Application, RouteLog) async throws -> Void) async throws {
    let log = RouteLog()
    try await withCookieApp(
        routes: ShoutRoutes.self,
        setup: { app in
            app.storage[AdminLogKey.self] = log
            app.cumulus.assets.configure()
            addFormTokenPage(to: app)
        }, { app in try await test(app, log) })
}

/// `headers` with `Accept` set to `accept`, or left without one.
private func withAccept(_ headers: HTTPHeaders, _ accept: String?) -> HTTPHeaders {
    var headers = headers
    headers.remove(name: .accept)
    if let accept { headers.add(name: .accept, value: accept) }
    return headers
}

/// The `Set-Cookie` headers for `flash` on `response`.
private func flashCookies(_ response: TestingHTTPResponse) -> [String] {
    response.headers[.setCookie].filter { $0.hasPrefix("flash=") }
}

/// Turbo 8.0.23's `Accept` on a form submission.
private let turboAccept = "text/vnd.turbo-stream.html, text/html, application/xhtml+xml"

/// The stream `ShoutsController.create` answers by default.
private let shoutedStream =
    #"<turbo-stream action="append" target="shouts"><template><li>a&lt;b</li></template></turbo-stream>"#

// MARK: Tests

/// `FormOutcome.stream` and its `Accept` negotiation (#394, ADR 0063).
@Suite("FormOutcome.stream")
struct TurboStreamOutcomeTests {
    @Test(
        "Accept naming the stream type with a non-zero q gets the stream; anything else gets the 303",
        arguments: [
            (turboAccept, true),
            ("text/vnd.turbo-stream.html", true),
            ("TEXT/VND.TURBO-STREAM.HTML", true),
            ("text/vnd.turbo-stream.html;q=0.5", true),
            (nil, false),
            ("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", false),
            ("*/*", false),
            ("text/*", false),
            ("text/html, text/vnd.turbo-stream.html;q=0", false),
        ] as [(String?, Bool)])
    func negotiatesStreamByAccept(accept: String?, streams: Bool) async throws {
        try await withShoutApp { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/shouts", headers: withAccept(browser.headers, accept)) {
                response in
                if streams {
                    #expect(response.status == .ok)
                    #expect(
                        response.headers.first(name: .contentType)
                            == "text/vnd.turbo-stream.html; charset=utf-8")
                    #expect(response.headers.contentType == .turboStream)
                    #expect(response.headers[.cacheControl] == ["no-store"])
                    #expect(response.body.string == shoutedStream)
                } else {
                    #expect(response.status == .seeOther)
                    #expect(response.headers.first(name: .location) == "/page")
                    #expect(response.headers[.cacheControl].isEmpty)
                    #expect(response.body.readableBytes == 0)
                }
            }
        }
    }

    @Test("a stream answers 200 for success and failure; invalid stays a 422 page, redirect a 303")
    func streamStatusCodes() async throws {
        try await withShoutApp { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/shouts", headers: browser.turboStreamHeaders) { response in
                #expect(response.status == .ok)
                #expect(response.headers[.cacheControl] == ["no-store"])
                let streams = try RenderedTurboStreams(response.body.string)
                #expect(streams.map(\.action) == ["append"])
            }
            try await app.testing().test(.POST, "/shouts?kind=failure", headers: browser.turboStreamHeaders) {
                response in
                #expect(response.status == .ok)
                #expect(
                    response.headers.first(name: .contentType) == "text/vnd.turbo-stream.html; charset=utf-8")
                #expect(response.headers[.cacheControl] == ["no-store"])
                let streams = try RenderedTurboStreams(response.body.string)
                #expect(streams.map(\.action) == ["replace"])
                #expect(streams.map(\.target) == ["shout_form"])
                #expect(streams[0].html.contains("<b>Body can&#39;t be blank</b>"))
            }
            try await app.testing().test(.POST, "/shouts?kind=invalid", headers: browser.turboStreamHeaders) {
                response in
                #expect(response.status == .unprocessableEntity)
                #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
                #expect(response.headers[.cacheControl].isEmpty)
                #expect(response.body.string.hasPrefix(#"<form id="shout_form">"#))
                #expect(!response.body.string.contains("turbo-stream"))
            }
            try await app.testing().test(
                .POST, "/shouts?kind=redirect", headers: browser.turboStreamHeaders
            ) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/page")
                #expect(response.headers[.cacheControl].isEmpty)
                #expect(response.body.readableBytes == 0)
            }
        }
    }

    @Test("a remove in a stream answer reaches the body before the stream that follows it")
    func streamAnswersARemove() async throws {
        try await withShoutApp { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/shouts?kind=remove", headers: browser.turboStreamHeaders) {
                response in
                #expect(response.status == .ok)
                #expect(
                    response.headers.first(name: .contentType) == "text/vnd.turbo-stream.html; charset=utf-8")
                let body = response.body.string
                #expect(
                    body.hasPrefix(#"<turbo-stream action="remove" target="shout_empty"></turbo-stream>"#))
                let streams = try RenderedTurboStreams(body)
                #expect(streams.map(\.action) == ["remove", "append"])
                #expect(streams.map(\.target) == ["shout_empty", "shouts"])
                #expect(streams[0].html == "")
            }
            try await app.testing().test(.POST, "/shouts?kind=remove", headers: browser.headers) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/page")
            }
        }
    }

    @Test("a streamed template renders with the request's form token and asset paths")
    func streamedFormCarriesToken() async throws {
        try await withShoutApp { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            let token = try #require(browser.formToken)
            try await app.testing().test(.POST, "/shouts?kind=form", headers: browser.turboStreamHeaders) {
                response in
                #expect(response.status == .ok)
                let streams = try RenderedTurboStreams(response.body.string)
                #expect(streams.count == 1)
                let html = try #require(streams.first?.html)
                #expect(
                    html.contains(
                        #"<input type="hidden" name="authenticity_token" value=""# + HTMLBuffer.escape(token)
                            + #"" autocomplete="off">"#))
                let form = try RenderedForm(html, id: "shout_form")
                #expect(form["authenticity_token"] == token)
                #expect(html.contains(#"<link href="/assets/a.css">"#))
            }
        }
    }

    @Test("a stream answer shows no flash and leaves the incoming one for the next page")
    func streamLeavesTheIncomingFlash() async throws {
        try await withShoutApp { app, _ in
            var browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/shouts?kind=redirect", headers: browser.headers) {
                response in
                #expect(response.status == .seeOther)
                #expect(flashCookies(response).count == 1)
                browser.absorb(response.headers, body: response.body)
            }
            #expect(browser.cookies["flash"] != nil)

            try await app.testing().test(.POST, "/shouts?kind=form", headers: browser.turboStreamHeaders) {
                response in
                #expect(response.status == .ok)
                let streams = try RenderedTurboStreams(response.body.string)
                #expect(streams.first?.html.contains("<p>notice=- alert=-</p>") == true)
                #expect(flashCookies(response).isEmpty)
                browser.absorb(response.headers, body: response.body)
            }
            #expect(browser.cookies["flash"] != nil)

            try await app.testing().test(.GET, "/page", headers: browser.headers) { response in
                #expect(response.body.string == "notice=Redirected. alert=-")
                #expect(flashCookies(response).count == 1)
                #expect(flashCookies(response).first?.contains("Max-Age=0") == true)
                browser.absorb(response.headers, body: response.body)
            }
            #expect(browser.cookies["flash"] == nil)
        }
    }

    @Test("notice and alert on a stream answer set no flash")
    func streamIgnoresNoticeAndAlert() async throws {
        try await withShoutApp { app, _ in
            var browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/shouts", headers: browser.turboStreamHeaders) { response in
                #expect(response.status == .ok)
                #expect(flashCookies(response).isEmpty)
                browser.absorb(response.headers, body: response.body)
            }
            try await app.testing().test(.GET, "/page", headers: browser.headers) { response in
                #expect(response.body.string == "notice=- alert=-")
            }
        }
    }

    @Test("the same outcome without the stream Accept redirects and writes the flash")
    func fallbackRedirectWritesTheFlash() async throws {
        try await withShoutApp { app, _ in
            var browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/shouts", headers: browser.headers) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/page")
                #expect(flashCookies(response).count == 1)
                browser.absorb(response.headers, body: response.body)
            }
            try await app.testing().test(.GET, "/page", headers: browser.headers) { response in
                #expect(response.body.string == "notice=Shouted. alert=Loud.")
            }
        }
    }

    @Test("a nested create answers a stream with the token, and 422 without it")
    func nestedCreateAnswersAStream() async throws {
        try await withShoutApp { app, log in
            let browser = try await formTokenBrowser(app.testing())
            let path = ShoutRoutes.replies.path("hello").description
            try await app.testing().test(.POST, path, headers: browser.turboStreamHeaders) { response in
                #expect(response.status == .ok)
                #expect(
                    response.headers.first(name: .contentType) == "text/vnd.turbo-stream.html; charset=utf-8")
                #expect(response.headers[.cacheControl] == ["no-store"])
                let streams = try RenderedTurboStreams(response.body.string)
                #expect(streams.map(\.action) == ["append"])
                #expect(streams[0].target == "replies")
                #expect(streams[0].html == "<li>reply to hello</li>")
            }
            try await app.testing().test(.POST, path, headers: browser.headers) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/shout_boards/hello#replies")
            }
            #expect(log.all == ["reply hello", "reply hello"])

            try await app.testing().test(.POST, path, headers: TestBrowser().turboStreamHeaders) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(!response.body.string.contains("turbo-stream"))
            }
            #expect(log.all == ["reply hello", "reply hello"])
        }
    }

    @Test("a Get returning a stream answers 200 with no-store for the stream Accept")
    func getReturningAStreamIsNoStore() async throws {
        try await withShoutApp { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.GET, "/shout_stream", headers: browser.turboStreamHeaders) {
                response in
                #expect(response.status == .ok)
                #expect(response.headers.contentType == .turboStream)
                #expect(response.headers[.cacheControl] == ["no-store"])
                #expect(response.body.string == shoutedStream)
            }
        }
    }

    @Test("a stream with no streams answers 200 with an empty body")
    func emptyStreamListAnswersAnEmptyBody() async throws {
        try await withShoutApp { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/shouts?kind=empty", headers: browser.turboStreamHeaders) {
                response in
                #expect(response.status == .ok)
                #expect(
                    response.headers.first(name: .contentType) == "text/vnd.turbo-stream.html; charset=utf-8")
                #expect(response.headers[.cacheControl] == ["no-store"])
                #expect(response.body.readableBytes == 0)
                let streams = try RenderedTurboStreams(response.body.string)
                #expect(streams.isEmpty)
            }
        }
    }
}

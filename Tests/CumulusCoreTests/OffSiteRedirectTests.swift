import CumulusTesting
import CumulusView
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs
//
// Concrete return types only: `some` over a test type hangs Swift 6.2.4 on
// Linux (#194). Names no other file in the target uses.

/// The Stripe-like Checkout URL the default action redirects to: a query
/// and a fragment, both of which must survive into `Location`.
private let checkoutURLString = "https://checkout.stripe.test/c/pay/cs_test_1?a=1&b=2#frag"

/// The warning a Turbo submission of `POST /checkouts` logs (ADR 0077
/// decision 2).
private let turboWarning =
    #"off-site redirect answered a Turbo form submission (POST /checkouts); Turbo cannot follow it, add data-turbo="false" to the form"#

/// The page a redirect lands on: `notice=<notice or -> alert=<alert or ->`.
private struct CheckoutLandingPage: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("notice=")
        buffer.text(context.flash.notice ?? "-")
        buffer.raw(" alert=")
        buffer.text(context.flash.alert ?? "-")
    }
}

/// Answers an off-site redirect, picked by `?kind=`.
private struct CheckoutsController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        req.adminLog("create")
        switch req.query[String.self, at: "kind"] {
        case "flash":
            return .redirect(to: RoutePath("/page"), notice: "Saved.")
        case "refused":
            return try .redirect(toExternal: URL(string: "javascript:alert(1)")!)
        case "crlf":
            return try .redirect(toExternal: URL(string: "https://h/a\r\nSet-Cookie:x")!)
        default:
            return try .redirect(toExternal: URL(string: checkoutURLString)!)
        }
    }

    func page(_ req: Request) async throws -> Rendered<CheckoutLandingPage> {
        render(CheckoutLandingPage())
    }
}

/// An action declared `-> any WriteResponse`: implicit member lookup does
/// not see through the existential, so it names `FormOutcome`.
private struct PortalSessionsController: Controller {
    func create(_ req: Request) async throws -> any WriteResponse {
        req.adminLog("portal")
        return try FormOutcome.redirect(toExternal: URL(string: checkoutURLString)!)
    }
}

private enum CheckoutRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(create: CheckoutsController.create)
        Resources(create: PortalSessionsController.create)
        Get("page", CheckoutsController.page)
    }
}

/// Runs `test` against ``CheckoutRoutes`` with signed cookies on, the asset
/// middleware mounted, the form-token page, a fresh ``RouteLog`` and the
/// app's log captured in `logs`.
private func withCheckoutApp(
    logs: LogRecorder = LogRecorder(), _ test: (Application, RouteLog) async throws -> Void
) async throws {
    let log = RouteLog()
    try await withCookieApp(
        routes: CheckoutRoutes.self, logs: logs,
        setup: { app in
            app.storage[AdminLogKey.self] = log
            app.cumulus.assets.configure()
            addFormTokenPage(to: app)
        }, { app in try await test(app, log) })
}

/// `outcome`'s answer to a bare `POST /checkouts` on `app`.
private func answer(_ outcome: FormOutcome, on app: Application) async throws -> Response {
    let request = Request(application: app, method: .POST, url: "/checkouts", on: app.eventLoopGroup.any())
    return try await outcome.encodeResponse(for: request)
}

/// `headers` with `Accept` set to `accept`, or left without one.
private func checkoutAccept(_ headers: HTTPHeaders, _ accept: String?) -> HTTPHeaders {
    var headers = headers
    headers.remove(name: .accept)
    if let accept { headers.add(name: .accept, value: accept) }
    return headers
}

/// The `Set-Cookie` headers for `flash` on `response`.
private func checkoutFlashCookies(_ response: TestingHTTPResponse) -> [String] {
    response.headers[.setCookie].filter { $0.hasPrefix("flash=") }
}

/// Whether `value` holds no C0 control character and no DEL.
private func hasNoControlCharacters(_ value: String) -> Bool {
    value.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F }
}

/// The warnings mentioning the off-site redirect.
private func offSiteWarnings(_ logs: LogRecorder) -> [String] {
    logs.warnings.filter { $0.contains("off-site redirect") }
}

// MARK: Tests

/// `FormOutcome.redirect(toExternal:)` (#482, ADR 0077).
@Suite("FormOutcome.redirect(toExternal:)")
struct OffSiteRedirectTests {
    @Test("a form action answers 303 with Location exactly the URL, query and fragment kept")
    func answersSeeOtherWithTheURL() async throws {
        try await withCheckoutApp { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/checkouts", headers: browser.headers) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == checkoutURLString)
                #expect(response.body.readableBytes == 0)
                #expect(checkoutFlashCookies(response).isEmpty)
            }
            #expect(log.all == ["create"])
        }
    }

    @Test(
        "http and https URLs with a host are accepted, and Location is written as given",
        arguments: [
            ("http://127.0.0.1:8472/landing", nil, "http://127.0.0.1:8472/landing"),
            ("HTTPS://Example.COM/x", nil, "HTTPS://Example.COM/x"),
            ("https://[::1]/x", nil, "https://[::1]/x"),
            ("x?y#z", "https://h/dir/", "https://h/dir/x?y#z"),
        ] as [(String, String?, String)])
    func acceptsHTTPAndHTTPS(string: String, base: String?, location: String) async throws {
        let baseURL = try base.map { try #require(URL(string: $0)) }
        let url = try #require(URL(string: string, relativeTo: baseURL))
        let outcome = try FormOutcome.redirect(toExternal: url)
        try await withCheckoutApp { app, _ in
            let response = try await answer(outcome, on: app)
            #expect(response.status == .seeOther)
            #expect(response.headers.first(name: .location) == location)
        }
    }

    @Test(
        "a URL that is not http or https, or has no host, is refused with its reason",
        arguments: [
            ("javascript:alert(1)", .scheme),
            ("JavaScript:alert(1)", .scheme),
            ("data:text/html,x", .scheme),
            ("ftp://h/x", .scheme),
            ("mailto:a@b", .scheme),
            ("file:///etc/passwd", .scheme),
            ("ws://h/x", .scheme),
            ("blob:https://h/x", .scheme),
            ("/x", .scheme),
            ("x", .scheme),
            ("//evil.test/x", .scheme),
            ("https:///path", .noHost),
            ("https:/path", .noHost),
            ("https:evil.test", .noHost),
            ("https:", .noHost),
            ("http://@/x", .noHost),
            ("https://:443/x", .noHost),
        ] as [(String, OffSiteRedirectRefused.Reason)])
    func refusesBadURLs(string: String, reason: OffSiteRedirectRefused.Reason) throws {
        let url = try #require(URL(string: string))
        #expect(throws: OffSiteRedirectRefused(url: url, reason: reason)) {
            try FormOutcome.redirect(toExternal: url)
        }
    }

    @Test("a relative reference against a javascript: base is refused for its scheme")
    func refusesRelativeToJavaScriptBase() throws {
        let base = try #require(URL(string: "javascript:alert(1)"))
        let url = try #require(URL(string: "x", relativeTo: base))
        #expect(throws: OffSiteRedirectRefused(url: url, reason: .scheme)) {
            try FormOutcome.redirect(toExternal: url)
        }
    }

    @Test("the refusal is a typed throw: the catch reads its reason with no cast")
    func refusalIsStaticallyTyped() throws {
        let bad = try #require(URL(string: "javascript:alert(1)"))
        do {
            _ = try FormOutcome.redirect(toExternal: bad)
            Issue.record("javascript: was accepted")
        } catch {
            #expect(error.reason == .scheme)
            #expect(error.url == bad)
        }
    }

    @Test("an uncaught refusal is a 500 with no Location, after the action ran")
    func uncaughtRefusalIsAServerError() async throws {
        try await withCheckoutApp { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/checkouts?kind=refused", headers: browser.headers) {
                response in
                #expect(response.status == .internalServerError)
                #expect(response.headers.first(name: .location) == nil)
            }
            #expect(log.all == ["create"])
        }
    }

    @Test(
        "a CR or LF in a URL reaches Location percent-encoded",
        arguments: [
            ("https://h/a%0D%0ASet-Cookie:x", "https://h/a%0D%0ASet-Cookie:x"),
            ("https://h/a\r\nSet-Cookie:x", "https://h/a%0D%0ASet-Cookie:x"),
        ])
    func crlfIsPercentEncoded(string: String, location: String) async throws {
        let url = try #require(URL(string: string))
        #expect(url.absoluteString == location)
        let outcome = try FormOutcome.redirect(toExternal: url)
        try await withCheckoutApp { app, _ in
            let response = try await answer(outcome, on: app)
            let written = try #require(response.headers.first(name: .location))
            #expect(written == location)
            #expect(hasNoControlCharacters(written))
        }
    }

    @Test("URLComponents percent-encodes CR and LF in path, query and fragment")
    func componentsPercentEncodeCRLF() async throws {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "h"
        components.path = "/a\r\nSet-Cookie:x"
        components.query = "q=\r\n1"
        components.fragment = "f\r\n"
        let url = try #require(components.url)
        let location = "https://h/a%0D%0ASet-Cookie:x?q=%0D%0A1#f%0D%0A"
        #expect(url.absoluteString == location)
        let outcome = try FormOutcome.redirect(toExternal: url)
        try await withCheckoutApp { app, _ in
            let response = try await answer(outcome, on: app)
            let written = try #require(response.headers.first(name: .location))
            #expect(written == location)
            #expect(hasNoControlCharacters(written))
        }
    }

    @Test("a CR or LF in the host cannot be built into a URL")
    func crlfInTheHostIsNotConstructible() {
        #expect(URL(string: "https://h\r\n.x/a") == nil)
        var components = URLComponents()
        components.scheme = "https"
        components.host = "h\r\nx"
        components.path = "/a"
        #expect(components.url == nil)
    }

    @Test("a CR/LF URL through a real request sets no cookie and writes no control character")
    func crlfThroughARequest() async throws {
        try await withCheckoutApp { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/checkouts?kind=crlf", headers: browser.headers) {
                response in
                #expect(response.status == .seeOther)
                let written = try #require(response.headers.first(name: .location))
                #expect(written == "https://h/a%0D%0ASet-Cookie:x")
                #expect(hasNoControlCharacters(written))
                #expect(!response.headers[.setCookie].contains { $0.hasPrefix("x") })
            }
        }
    }

    @Test("a POST without a form token gets 422 and no redirect; the action does not run")
    func formTokenStillChecked() async throws {
        let logs = LogRecorder()
        try await withCheckoutApp(logs: logs) { app, log in
            try await app.testing().test(.POST, "/checkouts", headers: TestBrowser().headers) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(response.headers.first(name: .location) == nil)
            }
            try await app.testing().test(.POST, "/checkouts", headers: TestBrowser().turboStreamHeaders) {
                response in
                #expect(response.status == .unprocessableEntity)
                #expect(response.headers.first(name: .location) == nil)
            }
            #expect(log.all.isEmpty)
        }
        #expect(offSiteWarnings(logs).isEmpty)
    }

    @Test("a Turbo submission still gets the 303, and logs one warning without the URL or query")
    func turboSubmissionWarns() async throws {
        let logs = LogRecorder()
        try await withCheckoutApp(logs: logs) { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/checkouts?ref=s3cr3t", headers: browser.turboStreamHeaders)
            {
                response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == checkoutURLString)
                #expect(response.headers.contentType != .turboStream)
                #expect(response.body.readableBytes == 0)
            }
        }
        #expect(offSiteWarnings(logs) == [turboWarning])
        #expect(logs.warnings.filter { $0 == turboWarning }.count == 1)
        for message in offSiteWarnings(logs) {
            #expect(!message.contains("?"))
            #expect(!message.contains("s3cr3t"))
        }
        for message in logs.warnings + logs.errors {
            #expect(!message.contains("checkout.stripe.test"))
            #expect(!message.contains("cs_test_1"))
            #expect(!message.contains("https://"))
        }
    }

    @Test(
        "a request without Turbo's stream Accept gets the 303 and no warning",
        arguments: [
            nil,
            "*/*",
            "text/html, text/vnd.turbo-stream.html;q=0",
            "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
        ] as [String?])
    func nonTurboRequestDoesNotWarn(accept: String?) async throws {
        let logs = LogRecorder()
        try await withCheckoutApp(logs: logs) { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/checkouts", headers: checkoutAccept(browser.headers, accept)
            ) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == checkoutURLString)
            }
        }
        #expect(offSiteWarnings(logs).isEmpty)
    }

    @Test("a JSON request gets the same 303, with no JSON body and no warning")
    func jsonRequestGetsTheRedirect() async throws {
        let logs = LogRecorder()
        try await withCheckoutApp(logs: logs) { app, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/checkouts", headers: browser.jsonHeaders) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == checkoutURLString)
                #expect(response.headers.contentType != .json)
                #expect(response.body.readableBytes == 0)
            }
        }
        #expect(offSiteWarnings(logs).isEmpty)
    }

    @Test("the off-site redirect leaves an incoming flash for the next page")
    func flashIsUntouched() async throws {
        try await withCheckoutApp { app, _ in
            var browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/checkouts?kind=flash", headers: browser.headers) {
                response in
                #expect(response.status == .seeOther)
                #expect(checkoutFlashCookies(response).count == 1)
                browser.absorb(response.headers, body: response.body)
            }
            #expect(browser.cookies["flash"] != nil)

            try await app.testing().test(.POST, "/checkouts", headers: browser.headers) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == checkoutURLString)
                #expect(checkoutFlashCookies(response).isEmpty)
                browser.absorb(response.headers, body: response.body)
            }
            #expect(browser.cookies["flash"] != nil)

            try await app.testing().test(.GET, "/page", headers: browser.headers) { response in
                #expect(response.body.string == "notice=Saved. alert=-")
                #expect(checkoutFlashCookies(response).count == 1)
                #expect(checkoutFlashCookies(response).first?.contains("Max-Age=0") == true)
            }
        }
    }

    @Test("an action declared to return any WriteResponse answers the off-site 303")
    func anyWriteResponseAction() async throws {
        try await withCheckoutApp { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/portal_sessions", headers: browser.headers) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == checkoutURLString)
            }
            #expect(log.all == ["portal"])
        }
    }
}

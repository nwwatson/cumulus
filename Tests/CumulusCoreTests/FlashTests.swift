import CumulusView
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: - Support

/// Shows `context.flash`, escaped like any compiled template:
/// `notice=<notice or -> alert=<alert or ->`.
private struct FlashPage: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("notice=")
        buffer.text(context.flash.notice ?? "-")
        buffer.raw(" alert=")
        buffer.text(context.flash.alert ?? "-")
    }
}

private struct FlashFeed: XMLTemplate {
    static let mediaType: XMLMediaType = .xml

    func render(into buffer: inout XMLBuffer, context: RenderContext) {
        buffer.raw("<urlset/>")
    }
}

private struct FlashRobots: TextTemplate {
    func render(into buffer: inout TextBuffer, context: RenderContext) {
        buffer.raw("User-agent: *\n")
    }
}

private struct FlashController: Controller {
    func page(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(FlashPage())
    }

    /// Redirects to `/page` with `?notice=`, `?alert=` or neither.
    func redirect(_ req: Request) async throws -> FormOutcome {
        .redirect(
            to: RoutePath("/page"), notice: req.query[String.self, at: "notice"],
            alert: req.query[String.self, at: "alert"])
    }

    func feed(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(FlashFeed())
    }

    func robots(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(FlashRobots())
    }

    func setThenRender(_ req: Request) async throws -> some AsyncResponseEncodable {
        req.flash.notice = "Next."
        return render(FlashPage())
    }

    func renderAlert(_ req: Request) async throws -> some AsyncResponseEncodable {
        render(FlashPage(), alert: "Now.")
    }

    func alertThenRedirect(_ req: Request) async throws -> FormOutcome {
        req.flash.alert = "Careful."
        return .redirect(to: RoutePath("/page"), notice: "Saved.")
    }
}

/// A form whose create always fails.
private struct EntriesController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        .invalid(render(FlashPage(), alert: "Invalid."))
    }
}

/// Sets the flash, then redirects by throwing.
private struct RequireSignInFlash: BeforeFilter {
    func before(_ req: Request) async throws {
        req.flash.alert = "Please sign in."
        throw Abort.redirect(to: RoutePath("/page"))
    }
}

private enum FlashRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get("page", FlashController.page)
        Get("redirect", FlashController.redirect)
        Get("feed.xml", FlashController.feed)
        Get("robots.txt", FlashController.robots)
        Get("set-then-render", FlashController.setThenRender)
        Get("render-alert", FlashController.renderAlert)
        Get("alert-then-redirect", FlashController.alertThenRedirect)
        Resources(create: EntriesController.create)
        CumulusCore.Group(before: RequireSignInFlash()) {
            Get("guarded", FlashController.page)
        }
    }
}

/// Runs `test` against an app serving ``FlashRoutes`` with signed cookies
/// on, the asset middleware mounted and the form-token page
/// (``addFormTokenPage(to:)``).
private func withFlashApp(_ test: (Application) async throws -> Void) async throws {
    try await withCookieApp(
        routes: FlashRoutes.self,
        setup: { app in
            app.cumulus.assets.configure()
            addFormTokenPage(to: app)
        }, test)
}

/// The `flash` cookie a redirect with `notice` leaves.
private func flashJar(notice: String = "Saved.", on app: Application) async throws -> CookieJar {
    var jar = CookieJar()
    try await app.testing().test(.GET, "/redirect?notice=\(queryValue(notice))") { response in
        jar.absorb(response)
    }
    #expect(jar.cookies["flash"] != nil)
    return jar
}

/// The `Set-Cookie` headers for `flash` on `response`.
private func flashHeaders(_ response: TestingHTTPResponse) -> [String] {
    response.headers[.setCookie].filter { $0.hasPrefix("flash=") }
}

// MARK: - Tests

/// Flash through `context.flash` (ADR 0029 decision 2). One test per row of
/// the plan's table, then the cases around it.
@Suite("Flash")
struct FlashTests {
    @Test("a redirect with notice sets the flash cookie with no expiry")
    func redirectSetsTheCookie() async throws {
        try await withFlashApp { app in
            try await app.testing().test(.GET, "/redirect?notice=Saved.") { response in
                #expect(response.status == .seeOther)
                let header = try #require(flashHeaders(response).first)
                #expect(flashHeaders(response).count == 1)
                #expect(header.hasSuffix("; Path=/; HttpOnly; SameSite=Lax"))
                #expect(!header.contains("Expires"))
                #expect(!header.contains("Max-Age"))
            }
        }
    }

    @Test("a rendered page shows the incoming flash and deletes it")
    func pageShowsAndDeletes() async throws {
        try await withFlashApp { app in
            let jar = try await flashJar(on: app)
            try await app.testing().test(.GET, "/page", headers: jar.headers) { response in
                #expect(response.body.string == "notice=Saved. alert=-")
                #expect(flashHeaders(response).count == 1)
                #expect(flashHeaders(response).first?.contains("Max-Age=0") == true)
            }
        }
    }

    @Test("a rendered page with no flash cookie shows nothing and sends no cookie")
    func pageWithoutCookie() async throws {
        try await withFlashApp { app in
            try await app.testing().test(.GET, "/page") { response in
                #expect(response.body.string == "notice=- alert=-")
                #expect(response.headers[.setCookie].isEmpty)
            }
        }
    }

    @Test(
        "a redirect, an asset, XML or text in between leaves the flash alone",
        arguments: ["/redirect", "/assets/missing.css", "/feed.xml", "/robots.txt"])
    func inBetweenLeavesItAlone(path: String) async throws {
        try await withFlashApp { app in
            var jar = try await flashJar(on: app)
            try await app.testing().test(.GET, path, headers: jar.headers) { response in
                #expect(response.headers[.setCookie].isEmpty)
                jar.absorb(response)
            }
            try await app.testing().test(.GET, "/page", headers: jar.headers) { response in
                #expect(response.body.string == "notice=Saved. alert=-")
            }
        }
    }

    @Test("req.flash set before a render, with no cookie: the page shows nothing and the cookie is set")
    func setThenRenderWithoutCookie() async throws {
        try await withFlashApp { app in
            var jar = CookieJar()
            try await app.testing().test(.GET, "/set-then-render") { response in
                #expect(response.body.string == "notice=- alert=-")
                #expect(flashHeaders(response).count == 1)
                #expect(flashHeaders(response).first?.contains("Max-Age") == false)
                jar.absorb(response)
            }
            try await app.testing().test(.GET, "/page", headers: jar.headers) { response in
                #expect(response.body.string == "notice=Next. alert=-")
            }
        }
    }

    @Test(
        "req.flash set before a render, with a cookie: the page shows the old one and the cookie is replaced")
    func setThenRenderWithCookie() async throws {
        try await withFlashApp { app in
            var jar = try await flashJar(on: app)
            try await app.testing().test(.GET, "/set-then-render", headers: jar.headers) { response in
                #expect(response.body.string == "notice=Saved. alert=-")
                #expect(flashHeaders(response).count == 1)
                #expect(flashHeaders(response).first?.contains("Max-Age") == false)
                jar.absorb(response)
            }
            try await app.testing().test(.GET, "/page", headers: jar.headers) { response in
                #expect(response.body.string == "notice=Next. alert=-")
            }
        }
    }

    @Test("render(page, alert:) shows on that page only, with no cookie")
    func renderAlertShowsOnThatPage() async throws {
        try await withFlashApp { app in
            try await app.testing().test(.GET, "/render-alert") { response in
                #expect(response.body.string == "notice=- alert=Now.")
                #expect(response.headers[.setCookie].isEmpty)
            }
        }
    }

    @Test("a filter that sets req.flash and throws a redirect sets the cookie on the 303")
    func filterRedirectSetsTheCookie() async throws {
        try await withFlashApp { app in
            var jar = CookieJar()
            try await app.testing().test(.GET, "/guarded") { response in
                #expect(response.status == .seeOther)
                #expect(flashHeaders(response).count == 1)
                jar.absorb(response)
            }
            try await app.testing().test(.GET, "/page", headers: jar.headers) { response in
                #expect(response.body.string == "notice=- alert=Please sign in.")
            }
        }
    }

    @Test("redirect, then a page that shows and deletes, then a page with nothing")
    func threeRequests() async throws {
        try await withFlashApp { app in
            var jar = try await flashJar(on: app)
            try await app.testing().test(.GET, "/page", headers: jar.headers) { response in
                #expect(response.body.string == "notice=Saved. alert=-")
                jar.absorb(response)
            }
            #expect(jar.cookies.isEmpty)
            try await app.testing().test(.GET, "/page", headers: jar.headers) { response in
                #expect(response.body.string == "notice=- alert=-")
                #expect(response.headers[.setCookie].isEmpty)
            }
        }
    }

    @Test(".invalid(render(page, alert:)) is a 422 showing the alert, with no flash cookie")
    func invalidShowsTheAlert() async throws {
        try await withFlashApp { app in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(.POST, "/entries", headers: browser.headers) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(response.body.string == "notice=- alert=Invalid.")
                #expect(response.headers[.setCookie].isEmpty)
            }
        }
    }

    @Test("render(page, alert:) with an incoming notice shows both")
    func renderAlertMergesWithIncomingNotice() async throws {
        try await withFlashApp { app in
            let jar = try await flashJar(on: app)
            try await app.testing().test(.GET, "/render-alert", headers: jar.headers) { response in
                #expect(response.body.string == "notice=Saved. alert=Now.")
            }
        }
    }

    @Test(".redirect(notice:) after req.flash.alert delivers both")
    func redirectMergesWithReqFlash() async throws {
        try await withFlashApp { app in
            var jar = CookieJar()
            try await app.testing().test(.GET, "/alert-then-redirect") { response in
                #expect(flashHeaders(response).count == 1)
                jar.absorb(response)
            }
            try await app.testing().test(.GET, "/page", headers: jar.headers) { response in
                #expect(response.body.string == "notice=Saved. alert=Careful.")
            }
        }
    }

    @Test("a tampered flash cookie shows nothing and the next page deletes it")
    func tamperedFlash() async throws {
        try await withFlashApp { app in
            let jar = try await flashJar(on: app)
            let signed = try #require(jar.cookies["flash"])
            let tampered = Base64URL.encode(Array(#"{"notice":"Forged."}"#.utf8)) + signed.drop { $0 != "." }
            try await app.testing().test(.GET, "/page", headers: ["Cookie": "flash=\(tampered)"]) {
                response in
                #expect(response.body.string == "notice=- alert=-")
                #expect(flashHeaders(response).first?.contains("Max-Age=0") == true)
            }
        }
    }

    @Test("the message is escaped like any template text")
    func messageIsEscaped() async throws {
        try await withFlashApp { app in
            let jar = try await flashJar(notice: "a<b", on: app)
            try await app.testing().test(.GET, "/page", headers: jar.headers) { response in
                #expect(response.body.string == "notice=a&lt;b alert=-")
            }
        }
    }
}

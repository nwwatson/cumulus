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

/// Where `back(or:)` goes when the `Referer` is not followed.
private let backFallback = RoutePath("/fallback")

/// The page a redirect lands on: `notice=<notice or -> alert=<alert or ->`.
private struct BackLandingPage: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("notice=")
        buffer.text(context.flash.notice ?? "-")
        buffer.raw(" alert=")
        buffer.text(context.flash.alert ?? "-")
    }
}

/// The streamed form, as #471's handle display replaces it.
private struct BackHandleRow: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw(#"<p id="handle_form">"#)
        buffer.text("@ada")
        buffer.raw("</p>")
    }
}

/// Answers a redirect back, picked by `?kind=`.
private struct BackHandlesController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        switch req.query[String.self, at: "kind"] {
        case "alert":
            return .redirect(to: req.back(or: backFallback), alert: "Handle not updated.")
        case "stream":
            return .stream(
                .replace("handle_form", BackHandleRow()), orRedirect: req.back(or: backFallback),
                notice: "Handle updated.")
        default:
            return .redirect(to: req.back(or: backFallback), notice: "Handle updated.")
        }
    }

    func page(_ req: Request) async throws -> Rendered<BackLandingPage> {
        render(BackLandingPage())
    }
}

private enum BackRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(create: BackHandlesController.create)
        Get("page", BackHandlesController.page)
    }
}

/// Runs `test` against ``BackRoutes`` with signed cookies on, the base URL
/// `https://example.test`, the asset middleware mounted and the form-token
/// page.
private func withBackApp(_ test: (Application) async throws -> Void) async throws {
    try await withCookieApp(
        routes: BackRoutes.self,
        setup: { app in
            app.cumulus.assets.configure()
            addFormTokenPage(to: app)
        }, test)
}

/// `req.back(or: backFallback)` for a request carrying one `Referer` line
/// per element of `referers` and one `Host` line per element of `hosts`.
private func back(referers: [String], hosts: [String], on app: Application) -> String {
    var headers = HTTPHeaders()
    for host in hosts { headers.add(name: .host, value: host) }
    for referer in referers { headers.add(name: .referer, value: referer) }
    let request = Request(
        application: app, method: .POST, url: "/back_handles", headers: headers, on: app.eventLoopGroup.any())
    return request.back(or: backFallback).description
}

/// `headers` plus one `Host` and one `Referer` line, which the in-memory
/// tester never sends.
private func backHeaders(_ headers: HTTPHeaders, referer: String, host: String = "example.test")
    -> HTTPHeaders
{
    var headers = headers
    headers.replaceOrAdd(name: .host, value: host)
    headers.replaceOrAdd(name: .referer, value: referer)
    return headers
}

/// The `Set-Cookie` headers for `flash` on `response`.
private func backFlashCookies(_ response: TestingHTTPResponse) -> [String] {
    response.headers[.setCookie].filter { $0.hasPrefix("flash=") }
}

/// The stream `BackHandlesController.create` answers for `?kind=stream`.
private let backStream =
    #"<turbo-stream action="replace" target="handle_form"><template><p id="handle_form">@ada</p></template></turbo-stream>"#

// MARK: Tests

/// `Request.back(or:)` (#548, ADR 0089).
@Suite("Request.back(or:)")
struct RequestBackTests {
    @Test(
        "a same-origin Referer gives its percent-encoded path and query, never its fragment",
        arguments: [
            ("https://example.test/posts/a?page=2", "example.test", "/posts/a?page=2"),
            ("https://example.test/posts/a?page=2#c1", "example.test", "/posts/a?page=2"),
            ("https://example.test", "example.test", "/"),
            ("https://example.test?x=1", "example.test", "/?x=1"),
            ("HTTPS://EXAMPLE.Test/x", "example.test", "/x"),
            ("http://example.test/x", "example.test", "/x"),
            ("https://example.test:8443/x", "example.test", "/x"),
            ("https://example.test/x", "Example.TEST:8080", "/x"),
            ("http://127.0.0.1:8080/x", "127.0.0.1:9090", "/x"),
            ("http://[::1]:8080/x", "[::1]:8080", "/x"),
            ("http://[::1]/x", "[::1]", "/x"),
            ("https://xn--bcher-kva.example/x", "xn--bcher-kva.example", "/x"),
            ("https://user:pw@example.test/x", "example.test", "/x"),
            ("https://example.test/a%20b?q=%2F%3D&r=a+b", "example.test", "/a%20b?q=%2F%3D&r=a+b"),
            ("https://example.test/%2Fevil.example", "example.test", "/%2Fevil.example"),
            ("https://example.test/%5Cevil.example", "example.test", "/%5Cevil.example"),
            ("https://example.test/./a/../b", "example.test", "/./a/../b"),
            ("https://example.test/a?", "example.test", "/a"),
            ("https://example.test/a#", "example.test", "/a"),
        ])
    func followsSameOriginReferer(referer: String, host: String, expected: String) async throws {
        try await withBackApp { app in
            #expect(back(referers: [referer], hosts: [host], on: app) == expected)
        }
    }

    @Test(
        "an absent, relative, other-host, malformed or repeated Referer, or a bad Host, gives the fallback",
        arguments: [
            // No usable Referer.
            ([], ["example.test"]),
            ([""], ["example.test"]),
            (["/x"], ["example.test"]),
            (["x"], ["example.test"]),
            // Scheme-relative.
            (["//evil.example/x"], ["example.test"]),
            (["//example.test/x"], ["example.test"]),
            // Another host, and look-alikes.
            (["https://evil.example/x"], ["example.test"]),
            (["https://example.test.evil.example/x"], ["example.test"]),
            (["https://evilexample.test/x"], ["example.test"]),
            (["https://example.test./x"], ["example.test"]),
            // Userinfo tricks.
            (["https://victim@evil.example/"], ["example.test"]),
            (["https://example.test@evil.example/x"], ["example.test"]),
            (["https://example.test\\@evil.example/x"], ["example.test"]),
            // The path rule.
            (["https://example.test//evil.example/x"], ["example.test"]),
            (["https://example.test/\\evil.example"], ["example.test"]),
            // Schemes.
            (["javascript:alert(1)"], ["example.test"]),
            (["JavaScript://example.test/%0aalert(1)"], ["example.test"]),
            (["data:text/html,x"], ["example.test"]),
            (["ftp://example.test/x"], ["example.test"]),
            // No authority.
            (["https:/x"], ["example.test"]),
            (["https:x"], ["example.test"]),
            (["https:///x"], ["example.test"]),
            (["https:///x"], [""]),
            // Malformed under strict parsing.
            (["https://example.test/a b"], ["example.test"]),
            (["https://example.test/\t/evil.example"], ["example.test"]),
            (["https://example.test/a\r\nSet-Cookie:x"], ["example.test"]),
            (["https://example.test/café"], ["example.test"]),
            (["https://example.test/%zz"], ["example.test"]),
            (["https://example.test/a?x[]=1"], ["example.test"]),
            ([" https://example.test/x"], ["example.test"]),
            (["https://example.test:notaport/x"], ["example.test"]),
            // Two Referer lines, different and identical.
            (["https://example.test/a", "https://example.test/b"], ["example.test"]),
            (["https://example.test/a", "https://example.test/a"], ["example.test"]),
            // Host: absent, repeated, rewritten by a proxy, empty host, unclosed IPv6.
            (["https://example.test/x"], []),
            (["https://example.test/x"], ["example.test", "example.test"]),
            (["https://example.test/x"], ["internal:8080"]),
            (["https://example.test/x"], [":8080"]),
            (["http://[::1]/x"], ["[::1"]),
        ] as [([String], [String])])
    func fallsBack(referers: [String], hosts: [String]) async throws {
        try await withBackApp { app in
            #expect(back(referers: referers, hosts: hosts, on: app) == "/fallback")
        }
    }

    @Test("the notice or alert survives the redirect back, as with redirect(to:)")
    func flashSurvivesTheRedirectBack() async throws {
        try await withBackApp { app in
            var browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/back_handles",
                headers: backHeaders(browser.headers, referer: "https://example.test/page?tab=2")
            ) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/page?tab=2")
                #expect(backFlashCookies(response).count == 1)
                browser.absorb(response.headers, body: response.body)
            }
            try await app.testing().test(.GET, "/page", headers: browser.headers) { response in
                #expect(response.body.string == "notice=Handle updated. alert=-")
            }

            try await app.testing().test(
                .POST, "/back_handles?kind=alert",
                headers: backHeaders(browser.headers, referer: "https://evil.example/page")
            ) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/fallback")
                #expect(backFlashCookies(response).count == 1)
                browser.absorb(response.headers, body: response.body)
            }
            try await app.testing().test(.GET, "/page", headers: browser.headers) { response in
                #expect(response.body.string == "notice=- alert=Handle not updated.")
            }
        }
    }

    @Test("a Turbo Stream request gets the stream; every other request the 303 back")
    func turboRequestGetsTheStream() async throws {
        try await withBackApp { app in
            let browser = try await formTokenBrowser(app.testing())
            let referer = "https://example.test/page?tab=2"
            try await app.testing().test(
                .POST, "/back_handles?kind=stream",
                headers: backHeaders(browser.turboStreamHeaders, referer: referer)
            ) { response in
                #expect(response.status == .ok)
                #expect(response.headers.contentType == .turboStream)
                #expect(response.body.string == backStream)
                #expect(response.headers.first(name: .location) == nil)
                #expect(backFlashCookies(response).isEmpty)
            }
            try await app.testing().test(
                .POST, "/back_handles?kind=stream", headers: backHeaders(browser.headers, referer: referer)
            ) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/page?tab=2")
                #expect(backFlashCookies(response).count == 1)
            }
            try await app.testing().test(
                .POST, "/back_handles?kind=stream",
                headers: backHeaders(browser.headers, referer: "https://evil.example/page")
            ) { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/fallback")
            }
        }
    }

    @Test("a forged Host matching the Referer still yields only a path on this site")
    func forgedHostCannotLeaveTheSite() async throws {
        try await withBackApp { app in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/back_handles",
                headers: backHeaders(browser.headers, referer: "https://evil.example/x", host: "evil.example")
            ) { response in
                #expect(response.status == .seeOther)
                let location = try #require(response.headers.first(name: .location))
                #expect(location == "/x")
                #expect(location.hasPrefix("/"))
                #expect(!location.dropFirst().hasPrefix("/"))
                #expect(!location.dropFirst().hasPrefix("\\"))
                #expect(!location.contains("evil.example"))
            }
        }
    }
}

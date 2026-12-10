import CumulusCore
import CumulusTesting
import CumulusView
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusFixtures

/// The write actions that ran in one app, in order. Kept in the app's
/// storage, so suites running in parallel do not see each other's writes.
private final class ActionLog: Sendable {
    private let entries = Mutex<[String]>([])

    var actions: [String] { entries.withLock { $0 } }

    func record(_ action: String) {
        entries.withLock { $0.append(action) }
    }
}

private struct ActionLogKey: StorageKey {
    typealias Value = ActionLog
}

extension Request {
    fileprivate func record(_ action: String) {
        application.storage[ActionLogKey.self]!.record(action)
    }
}

/// A public page with the subscribe form: its `<head>` writes the meta
/// tags, as a layout does, and the form writes the hidden field.
private struct PublicPage: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<head>\n")
        buffer.text(context.csrfMetaTags)
        buffer.raw("\n</head>\n<form method=\"post\" action=\"/subscriptions\">")
        buffer.text(context.csrfTokenField)
        buffer.raw("<input name=\"email\"></form>")
    }
}

/// Every action returns a concrete type, never `some AsyncResponseEncodable`
/// over this file's private types: Swift 6.2.4 on Linux hangs compiling
/// that shape (#194).
private struct PublicPagesController: Controller {
    func home(_ req: Request) async throws -> Rendered<PublicPage> {
        render(PublicPage())
    }
}

private struct SubscriptionsController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        req.record("subscriptions#create")
        return .redirect(to: PublicSiteRoutes.root.path(), notice: "Check your inbox.")
    }
}

private struct EmailPreferencesController: Controller {
    func show(_ req: Request) async throws -> Rendered<PublicPage> {
        render(PublicPage())
    }

    func update(_ req: Request) async throws -> FormOutcome {
        req.record("email_preferences#update")
        return .redirect(to: PublicSiteRoutes.root.path())
    }
}

/// The one-click unsubscribe stand-in. Its POST answers 200 with a page:
/// RFC 8058 forbids a redirect, so it is a `PostRoute`, not a `Resource`
/// `create:` (ADR 0044).
private struct UnsubscribesController: Controller {
    func create(_ req: Request) async throws -> Rendered<PublicPage> {
        req.record("unsubscribe#create")
        return render(PublicPage())
    }

    func show(_ req: Request) async throws -> Rendered<PublicPage> {
        render(PublicPage())
    }
}

private struct FeedsController: Controller {
    func feed(_ req: Request) async throws -> RenderedXML<FeedsNotes> {
        render(FeedsNotes(siteName: "Fixture", baseURL: "https://example.com", notes: []))
    }

    func sitemap(_ req: Request) async throws -> RenderedXML<SitemapsNotes> {
        render(SitemapsNotes(baseURL: "https://example.com", notes: []))
    }

    func robots(_ req: Request) async throws -> RenderedText<RobotsIndex> {
        render(RobotsIndex(blockCrawlers: false, sitemapURL: "https://example.com/sitemap.xml"))
    }
}

/// ADR 0041's route shape: the public HTML group starts the form token,
/// the one-click unsubscribe routes alone skip the check (ADR 0044's `PostRoute`
/// for the POST), and feeds,
/// sitemap and robots sit in a group without the filter.
private enum PublicSiteRoutes: RouteDefinition {
    static let root = Root(PublicPagesController.home)

    static var body: some RouteContent {
        CumulusCore.Group(before: LoadSiteContext(), StartFormToken()) {
            root
            Resources(create: SubscriptionsController.create)
            Resource(
                "email_preferences", show: EmailPreferencesController.show,
                update: EmailPreferencesController.update)
            CumulusCore.Group(formToken: .skip) {
                Get("unsubscribe", UnsubscribesController.show)
                PostRoute("unsubscribe", UnsubscribesController.create)
            }
        }
        CumulusCore.Group(before: LoadSiteContext()) {
            Get("feed.xml", FeedsController.feed)
            Get("sitemap.xml", FeedsController.sitemap)
            Get("robots.txt", FeedsController.robots)
        }
    }
}

/// Boots an app with only ``PublicSiteRoutes`` and no database: nothing in
/// this suite reads `req.db`.
private func withPublicSite(_ test: (Application, ActionLog) async throws -> Void) async throws {
    let log = ActionLog()
    try await withApp(configure: { app in
        app.storage[ActionLogKey.self] = log
        try app.cumulus.secrets.configure()
        try app.cumulus.routes(PublicSiteRoutes.self)
    }) { app in
        try await test(app, log)
    }
}

/// A ``TestBrowser`` that has loaded `path`.
private func browser(loading path: String, in app: Application) async throws -> TestBrowser {
    var browser = TestBrowser()
    try await app.testing().test(.GET, path, headers: browser.headers) { response in
        #expect(response.status == .ok)
        browser.absorb(response.headers, body: response.body)
    }
    return browser
}

/// A public site's forms under ADR 0041 decisions 3 and 4 and its threat
/// table, in the testing environment, where `Secure` and `__Host-` are off
/// (ADR 0029 decision 6).
@Suite("Public form tokens")
struct PublicFormTokenTests {
    private static let formType = "application/x-www-form-urlencoded"
    private static let rejected = "The change you wanted was rejected."

    @Test("a visitor's first public page sets exactly one session cookie, form_token")
    func publicPageCookies() async throws {
        try await withPublicSite { app, _ in
            var browser = TestBrowser()
            try await app.testing().test(.GET, "/") { response in
                #expect(response.status == .ok)
                let cookies = response.headers[.setCookie]
                #expect(cookies.count == 1)
                let cookie = try #require(cookies.first)
                #expect(cookie.hasPrefix("form_token="))
                #expect(cookie.hasSuffix("; Path=/; HttpOnly; SameSite=Lax"))
                #expect(!cookie.contains("Expires="))
                #expect(!cookie.contains("Max-Age="))
                browser.absorb(response.headers, body: response.body)
                let token = try #require(browser.formToken)
                #expect(
                    String(buffer: response.body).contains(
                        #"<input type="hidden" name="authenticity_token" value=""# + token + "\""))
            }
            let token = try #require(browser.formToken)
            try await app.testing().test(.GET, "/", headers: browser.headers) { response in
                #expect(response.status == .ok)
                #expect(response.headers[.setCookie].isEmpty)
                #expect(
                    String(buffer: response.body).contains(
                        #"<input type="hidden" name="authenticity_token" value=""# + token + "\""))
            }
        }
    }

    @Test(
        "feeds, sitemap and robots set no cookie",
        arguments: [
            ("/feed.xml", "application/rss+xml; charset=utf-8"),
            ("/sitemap.xml", "application/xml; charset=utf-8"),
            ("/robots.txt", "text/plain; charset=utf-8"),
        ])
    func feedCookies(path: String, contentType: String) async throws {
        try await withPublicSite { app, _ in
            let loaded = try await browser(loading: "/", in: app)
            #expect(loaded.cookies["form_token"] != nil)
            for headers in [HTTPHeaders(), loaded.headers] {
                try await app.testing().test(.GET, path, headers: headers) { response in
                    #expect(response.status == .ok)
                    #expect(response.headers[.setCookie].isEmpty)
                    #expect(response.headers.first(name: .contentType) == contentType)
                }
            }
        }
    }

    @Test("a subscribe POST from a loaded page runs, by header and by hidden field")
    func subscribeFromALoadedPage() async throws {
        try await withPublicSite { app, log in
            let browser = try await browser(loading: "/", in: app)
            let token = try #require(browser.formToken)

            var headers = browser.headers
            headers.replaceOrAdd(name: .contentType, value: Self.formType)
            try await app.testing().test(
                .POST, "/subscriptions", headers: headers, body: ByteBuffer(string: "email=a%40b.c")
            ) { response in
                #expect(response.status == .seeOther)
            }
            #expect(log.actions == ["subscriptions#create"])

            // The no-JavaScript submit: the cookie, and the token in the body.
            var plain = HTTPHeaders()
            plain.add(name: .cookie, value: try #require(browser.headers.first(name: .cookie)))
            plain.add(name: .contentType, value: Self.formType)
            try await app.testing().test(
                .POST, "/subscriptions", headers: plain,
                body: ByteBuffer(string: "authenticity_token=\(token)&email=a%40b.c")
            ) { response in
                #expect(response.status == .seeOther)
            }
            #expect(log.actions == ["subscriptions#create", "subscriptions#create"])
        }
    }

    @Test("a subscribe POST with no prior page is a 422 and does not run")
    func subscribeWithNoPriorGet() async throws {
        try await withPublicSite { app, log in
            try await app.testing().test(
                .POST, "/subscriptions", headers: ["Content-Type": Self.formType],
                body: ByteBuffer(string: "email=a%40b.c")
            ) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
                #expect(String(buffer: response.body).contains(Self.rejected))
                #expect(response.headers[.setCookie].isEmpty)
            }
            #expect(log.actions.isEmpty)
        }
    }

    @Test(
        "a cross-site subscribe POST with no token is a 422 and does not run",
        arguments: [false, true])
    func crossSitePost(withVictimsCookie: Bool) async throws {
        try await withPublicSite { app, log in
            var headers: HTTPHeaders = [
                "Content-Type": Self.formType, "Origin": "https://evil.example",
            ]
            if withVictimsCookie {
                let victim = try await browser(loading: "/", in: app)
                headers.add(name: .cookie, value: try #require(victim.headers.first(name: .cookie)))
            }
            try await app.testing().test(
                .POST, "/subscriptions", headers: headers, body: ByteBuffer(string: "email=a%40b.c")
            ) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(String(buffer: response.body).contains(Self.rejected))
                #expect(response.headers[.setCookie].isEmpty)
            }
            #expect(log.actions.isEmpty)
        }
    }

    /// RFC 8058: the mail provider POSTs `List-Unsubscribe=One-Click` with
    /// no cookie. The signed link is the credential (ADR 0041 decision 4),
    /// and the answer is a 200 page, never a redirect (RFC 8058 §3.1,
    /// ADR 0044).
    @Test("a one-click unsubscribe POST with no cookie runs and answers 200")
    func oneClickUnsubscribe() async throws {
        try await withPublicSite { app, log in
            try await app.testing().test(
                .POST, "/unsubscribe?token=abc", headers: ["Content-Type": Self.formType],
                body: ByteBuffer(string: "List-Unsubscribe=One-Click")
            ) { response in
                #expect(response.status == .ok)
                #expect(response.headers.first(name: .location) == nil)
            }
            #expect(log.actions == ["unsubscribe#create"])

            try await app.testing().test(.POST, "/unsubscribe?token=abc") { response in
                #expect(response.status == .ok)
            }
            #expect(log.actions == ["unsubscribe#create", "unsubscribe#create"])
        }
    }

    @Test("the unsubscribe page still starts the form token")
    func unsubscribePageStillStartsTheToken() async throws {
        try await withPublicSite { app, _ in
            try await app.testing().test(.GET, "/unsubscribe?token=abc") { response in
                #expect(response.status == .ok)
                let cookies = response.headers[.setCookie]
                #expect(cookies.count == 1)
                #expect(cookies.first?.hasPrefix("form_token=") == true)
            }
        }
    }

    @Test("the preferences PATCH keeps the check")
    func preferencesKeepTheCheck() async throws {
        try await withPublicSite { app, log in
            try await app.testing().test(
                .PATCH, "/email_preferences", headers: ["Content-Type": Self.formType],
                body: ByteBuffer(string: "weekly=1")
            ) { response in
                #expect(response.status == .unprocessableEntity)
            }
            #expect(log.actions.isEmpty)

            let browser = try await browser(loading: "/email_preferences", in: app)
            var headers = browser.headers
            headers.replaceOrAdd(name: .contentType, value: Self.formType)
            try await app.testing().test(
                .PATCH, "/email_preferences", headers: headers, body: ByteBuffer(string: "weekly=1")
            ) { response in
                #expect(response.status == .seeOther)
            }
            #expect(log.actions == ["email_preferences#update"])
        }
    }

    @Test("the route table skips the check on the unsubscribe POST only")
    func routeTableMarksOnlyUnsubscribe() async throws {
        try await withPublicSite { app, _ in
            let table = app.cumulus.routeTable
            func row(_ method: HTTPMethod, _ path: String) throws -> RouteEntry {
                try #require(table.first { $0.method == method && $0.path == path })
            }
            let subscribe = try row(.POST, "/subscriptions")
            let patch = try row(.PATCH, "/email_preferences")
            let put = try row(.PUT, "/email_preferences")
            let unsubscribe = try row(.POST, "/unsubscribe")
            #expect(subscribe.checksFormToken)
            #expect(patch.checksFormToken)
            #expect(put.checksFormToken)
            #expect(unsubscribe.checksFormToken == false)

            let publicFilters = ["LoadSiteContext", "StartFormToken"]
            for (method, path) in [
                (HTTPMethod.GET, "/"), (.POST, "/subscriptions"), (.GET, "/email_preferences"),
                (.PATCH, "/email_preferences"), (.PUT, "/email_preferences"), (.POST, "/unsubscribe"),
                (.GET, "/unsubscribe"),
            ] {
                let entry = try row(method, path)
                #expect(entry.filters == publicFilters, "\(method) \(path)")
            }
            for path in ["/feed.xml", "/sitemap.xml", "/robots.txt"] {
                let entry = try row(.GET, path)
                #expect(entry.filters == ["LoadSiteContext"], "\(path)")
            }
        }
    }
}

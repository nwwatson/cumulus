import CumulusTesting
import CumulusView
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: - Unit

/// The comparison and the reading of a submitted token, with no route.
@Suite("Form token internals")
struct FormTokenInternalsTests {
    @Test("equal values match")
    func equalValuesMatch() {
        let token = SecureToken.urlSafe(bytes: 32)
        #expect(FormToken.matches(token, token))
        #expect(FormToken.matches("a", "a"))
    }

    @Test(
        "values that differ do not match",
        arguments: [
            ("xbcdef", "abcdef"),  // first byte
            ("abcdex", "abcdef"),  // last byte
            ("abcdefg", "abcdef"),  // longer
            ("abcde", "abcdef"),  // a prefix
            ("abcdef", "abcde"),  // the other way round
        ])
    func differentValuesDoNotMatch(submitted: String, expected: String) {
        #expect(!FormToken.matches(submitted, expected))
    }

    @Test("a missing or empty value never matches, not even another one")
    func missingOrEmptyNeverMatches() {
        #expect(!FormToken.matches(nil, nil))
        #expect(!FormToken.matches("", ""))
        #expect(!FormToken.matches(nil, ""))
        #expect(!FormToken.matches("", nil))
        #expect(!FormToken.matches("a", nil))
        #expect(!FormToken.matches(nil, "a"))
        #expect(!FormToken.matches("", "a"))
        #expect(!FormToken.matches("a", ""))
    }

    /// A request on `app` with `headers` and `body`.
    private func request(
        on app: Application, headers: HTTPHeaders = [:], body: String? = nil
    ) -> Request {
        Request(
            application: app, method: .POST, url: URI(path: "/x"), headers: headers,
            collectedBody: body.map { ByteBuffer(string: $0) }, on: app.eventLoopGroup.next())
    }

    /// The multipart row is a request no upload route has parsed, as on a
    /// plain route: its field is not read (ADR 0069 decision 5). An upload
    /// route's parsed field is `MultipartRequestTests.multipartFormTokenField`.
    @Test(
        "the field is read from a URL-encoded body only, and an unreadable body is no field",
        arguments: [
            ("application/x-www-form-urlencoded", "authenticity_token=t&title=x", "t"),
            ("application/x-www-form-urlencoded; charset=UTF-8", "authenticity_token=a%2Bb", "a+b"),
            ("application/x-www-form-urlencoded", "title=x", nil),
            ("application/x-www-form-urlencoded", "authenticity_token=t&%zz=1", nil),
            ("application/x-www-form-urlencoded", "authenticity_token[]=t", nil),
            ("application/json", #"{"authenticity_token":"t"}"#, nil),
            (
                "multipart/form-data; boundary=x",
                "--x\r\nContent-Disposition: form-data; name=\"authenticity_token\"\r\n\r\nt\r\n--x--\r\n",
                nil
            ),
        ] as [(String, String, String?)])
    func fieldIsRead(contentType: String, body: String, expected: String?) async throws {
        try await withApp { app in
            let req = request(on: app, headers: ["Content-Type": contentType], body: body)
            #expect(FormToken.submitted(by: req).field == expected)
            #expect(FormToken.submitted(by: req).header == nil)
        }
    }

    @Test("the header is read whatever the body")
    func headerIsRead() async throws {
        try await withApp { app in
            let req = request(on: app, headers: ["X-CSRF-Token": "h"])
            #expect(FormToken.submitted(by: req).header == "h")
            #expect(FormToken.submitted(by: req).field == nil)
            let lower = request(on: app, headers: ["x-csrf-token": "h"])
            #expect(FormToken.submitted(by: lower).header == "h")
        }
    }

    @Test("the query string never counts")
    func queryNeverCounts() async throws {
        try await withApp { app in
            let req = Request(
                application: app, method: .POST, url: URI(string: "/x?authenticity_token=t"),
                on: app.eventLoopGroup.next())
            #expect(FormToken.submitted(by: req).field == nil)
            #expect(FormToken.submitted(by: req).header == nil)
        }
    }
}

// MARK: - Request support

/// A form page: the meta tags in `<head>`, the field in the form.
private struct TokenPage: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<head>\n")
        buffer.text(context.csrfMetaTags)
        buffer.raw("\n</head>\n<form>")
        buffer.text(context.csrfTokenField)
        buffer.raw("</form>")
    }
}

/// What ``TokenPage`` renders with no token.
private let emptyTokenPage = "<head>\n\n</head>\n<form></form>"

/// Pages, and a write action that logs its path.
private struct TokenController: Controller {
    func form(_ req: Request) async throws -> Rendered<TokenPage> {
        render(TokenPage())
    }

    /// Replaces the token, then renders the page.
    func resetPage(_ req: Request) async throws -> Rendered<TokenPage> {
        req.resetFormToken()
        return render(TokenPage())
    }

    func create(_ req: Request) async throws -> FormOutcome {
        req.adminLog("create \(req.url.path)")
        return .redirect(to: RoutePath("/form"))
    }

    /// Signs in: replaces the token, as `startSession` does.
    func signIn(_ req: Request) async throws -> FormOutcome {
        req.adminLog("sign in")
        req.resetFormToken()
        return .redirect(to: RoutePath("/form"))
    }
}

/// `/tokens`: a write route for every method, behind `StartFormToken`.
private struct TokensController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        req.adminLog("create")
        return .redirect(to: RoutePath("/form"))
    }

    func update(_ req: Request, slug: String) async throws -> FormOutcome {
        _ = try req.form(Empty.self)
        req.adminLog("update \(slug)")
        return .redirect(to: RoutePath("/form"))
    }

    func destroy(_ req: Request, slug: String) async throws -> FormOutcome {
        req.adminLog("destroy \(slug)")
        return .redirect(to: RoutePath("/form"))
    }

    struct Empty: Decodable {}
}

/// `/skipped_items`: member writes inside `Group(formToken: .skip)`, so the
/// hidden `_method` POST is skipped too.
private struct SkippedItemsController: Controller {
    func update(_ req: Request, id: String) async throws -> FormOutcome {
        req.adminLog("update \(id)")
        return .redirect(to: RoutePath("/form"))
    }

    func destroy(_ req: Request, id: String) async throws -> FormOutcome {
        req.adminLog("destroy \(id)")
        return .redirect(to: RoutePath("/form"))
    }
}

private enum TokenRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(before: StartFormToken()) {
            Get("form", TokenController.form)
            Get("reset-page", TokenController.resetPage)
            Resources(
                param: "slug", create: TokensController.create, update: TokensController.update,
                destroy: TokensController.destroy)
            Resource("session", create: TokenController.signIn)
        }
        Get("open", TokenController.form)
        CumulusCore.Group(before: Note("A")) {
            Resource("filtered", create: TokenController.create)
        }
        CumulusCore.Group(formToken: .skip) {
            Resource("skipped", create: TokenController.create)
            CumulusCore.Group(before: Note("inner")) {
                Resource("skipped-inner", create: TokenController.create)
            }
            Resources(update: SkippedItemsController.update, destroy: SkippedItemsController.destroy)
        }
        CumulusCore.Group(before: Note("B"), formToken: .skip) {
            Resource("skipped-filtered", create: TokenController.create)
        }
        CumulusCore.Group(before: Note("C")) {
            Resource("after", create: TokenController.create)
        }
    }
}

/// A GET-only table, for an app that never called `secrets.configure()`.
private enum UnconfiguredTokenRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(before: StartFormToken()) {
            Get("form", TokenController.form)
        }
    }
}

/// Boots ``TokenRoutes`` with signed cookies on, a fresh ``RouteLog`` and a
/// plain Vapor `POST /raw`.
private func withTokenApp(
    _ environment: Environment = .testingApp, logs: LogRecorder = LogRecorder(),
    _ test: (Application, RouteLog) async throws -> Void
) async throws {
    let log = RouteLog()
    try await withCookieApp(
        environment, routes: TokenRoutes.self, logs: logs,
        setup: { app in
            app.storage[AdminLogKey.self] = log
            app.post("raw") { _ in "raw" }
        }
    ) { app in
        try await test(app, log)
    }
}

/// A browser that has loaded `/form`.
private func loadForm(_ app: Application) async throws -> TestBrowser {
    var browser = TestBrowser()
    try await app.testing().test(.GET, "/form") { response in
        #expect(response.status == .ok)
        browser.absorb(response.headers, body: response.body)
    }
    #expect(browser.formToken != nil)
    return browser
}

/// The signed cookie value `browser` holds.
private func formCookie(_ browser: TestBrowser) throws -> String {
    try #require(browser.cookies["form_token"])
}

/// The `form_token` `Set-Cookie` headers on `response`.
private func formTokenSetCookies(_ response: TestingHTTPResponse) -> [String] {
    response.headers[.setCookie].filter { $0.hasPrefix("form_token=") || $0.hasPrefix("__Host-form_token=") }
}

/// The token a signed `form_token` value carries, in testing.
private func verifiedToken(_ signed: String, on app: Application) throws -> String? {
    guard case .ready(let key, let secure, _) = try #require(app.cumulus.secrets.state) else { return nil }
    return SignedCookies.verify(
        signed, wireName: SignedCookies.wireName("form_token", secure: secure), key: key)
}

/// Where a test puts the submitted token.
enum Carrier: String, CaseIterable, Sendable, CustomStringConvertible {
    case field, header
    var description: String { rawValue }
}

/// A write request: its method, path, and what it logs when it runs.
struct TokenWrite: Sendable, CustomTestStringConvertible {
    let method: HTTPMethod
    let path: String
    let runs: String

    var testDescription: String { "\(method.rawValue) \(path)" }

    static let all: [TokenWrite] = [
        .init(method: .POST, path: "/tokens", runs: "create"),
        .init(method: .PATCH, path: "/tokens/x", runs: "update x"),
        .init(method: .PUT, path: "/tokens/x", runs: "update x"),
        .init(method: .DELETE, path: "/tokens/x", runs: "destroy x"),
    ]
}

/// Sends `method path` with a URL-encoded body of `title=x`, plus
/// `authenticity_token=<field>` and the `X-CSRF-Token: <header>` and
/// `Cookie: form_token=<cookie>` headers where given.
private func sendWrite(
    _ method: HTTPMethod, _ path: String, to app: Application, cookie: String? = nil,
    field: String? = nil, header: String? = nil, body: String = "title=x",
    _ check: (TestingHTTPResponse) async throws -> Void
) async throws {
    var headers: HTTPHeaders = ["Content-Type": "application/x-www-form-urlencoded"]
    if let cookie { headers.add(name: .cookie, value: "form_token=\(cookie)") }
    if let header { headers.add(name: "X-CSRF-Token", value: header) }
    let fullBody = field.map { body + "&authenticity_token=" + queryValue($0) } ?? body
    try await app.testing().test(
        method, path, headers: headers, body: ByteBuffer(string: fullBody), afterResponse: check)
}

/// A way a write request lacks a valid token. `cookie` is what the
/// browser sends, `submitted` what goes in the carrier.
enum Forgery: String, CaseIterable, Sendable, CustomStringConvertible {
    case noCookieNoToken, cookieNoToken, tokenNoCookie, wrongToken, emptyToken, otherCookiesToken
    case unsignedCookie, signatureFinalCharacter, valueFinalCharacter

    var description: String { rawValue }

    /// Given a genuine signed cookie, its token, and another browser's
    /// token.
    func apply(cookie: String, token: String, otherToken: String) -> (cookie: String?, submitted: String?) {
        let dot = cookie.lastIndex(of: ".")!
        let value = cookie[..<dot]
        let mac = cookie[cookie.index(after: dot)...]
        switch self {
        case .noCookieNoToken: return (nil, nil)
        case .cookieNoToken: return (cookie, nil)
        case .tokenNoCookie: return (nil, token)
        case .wrongToken: return (cookie, SecureToken.urlSafe(bytes: 32))
        case .emptyToken: return (cookie, "")
        case .otherCookiesToken: return (cookie, otherToken)
        case .unsignedCookie: return (token, token)
        case .signatureFinalCharacter: return (value + "." + finalCharacterVariants(of: mac)[0], token)
        case .valueFinalCharacter: return (finalCharacterVariants(of: value)[0] + "." + mac, token)
        }
    }
}

/// A carrier sent twice in one request, with the copy Vapor reads.
enum Duplicate: String, CaseIterable, Sendable, CustomStringConvertible {
    /// Two `authenticity_token` fields: the last counts.
    case field
    /// Two `X-CSRF-Token` headers: the first counts.
    case header
    /// Two `form_token` cookies in one `Cookie` header: the last counts.
    case cookie

    var description: String { rawValue }
}

/// The 422 page, pinned (ADR 0032 decision 2).
private let rejectionDocument = """
    <!DOCTYPE html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <title>The change you wanted was rejected (422)</title>
    </head>
    <body>
    <h1>The change you wanted was rejected.</h1>
    <p>This form has expired, or was opened before you signed in or out. Go back, reload the page and try again.</p>
    </body>
    </html>

    """

// MARK: - Request tests

/// The form-token check on a real route table (ADR 0029 decision 7, ADR 0032).
@Suite("Form token")
struct FormTokenTests {
    // MARK: Issuing

    @Test("StartFormToken sets a session cookie whose token the page's field and meta tag carry")
    func issuesTheCookie() async throws {
        try await withTokenApp { app, _ in
            try await app.testing().test(.GET, "/form") { response in
                #expect(response.status == .ok)
                #expect(response.headers[.setCookie].count == 1)
                let header = try #require(response.headers[.setCookie].first)
                let signed = String(header.prefix { $0 != ";" }.dropFirst("form_token=".count))
                #expect(header == "form_token=\(signed); Path=/; HttpOnly; SameSite=Lax")
                let token = try #require(try verifiedToken(signed, on: app))
                #expect(token.count == 43)
                let body = response.body.string
                #expect(
                    body.contains(
                        #"<input type="hidden" name="authenticity_token" value="\#(token)" autocomplete="off">"#
                    ))
                #expect(body.contains(#"<meta name="csrf-token" content="\#(token)">"#))
                #expect(body.contains(#"<meta name="csrf-param" content="authenticity_token">"#))
            }
        }
    }

    @Test("a second visit with the cookie sets no cookie and renders the same token")
    func secondVisitKeepsTheToken() async throws {
        try await withTokenApp { app, _ in
            let browser = try await loadForm(app)
            try await app.testing().test(.GET, "/form", headers: browser.headers) { response in
                #expect(response.headers[.setCookie].isEmpty)
                #expect(response.body.string.contains(#"content="\#(browser.formToken!)""#))
            }
        }
    }

    @Test("a tampered cookie is replaced")
    func tamperedCookieIsReplaced() async throws {
        try await withTokenApp { app, _ in
            let browser = try await loadForm(app)
            let cookie = try formCookie(browser)
            let tampered = Forgery.signatureFinalCharacter.apply(cookie: cookie, token: "", otherToken: "")
                .cookie!
            try await app.testing().test(.GET, "/form", headers: ["Cookie": "form_token=\(tampered)"]) {
                response in
                let header = try #require(formTokenSetCookies(response).first)
                let signed = String(header.prefix { $0 != ";" }.dropFirst("form_token=".count))
                let token = try #require(try verifiedToken(signed, on: app))
                #expect(token != browser.formToken)
                #expect(response.body.string.contains(#"content="\#(token)""#))
            }
        }
    }

    // MARK: Outside StartFormToken

    @Test("a page outside StartFormToken sets no cookie and renders no token")
    func outsideSetsNoCookie() async throws {
        try await withTokenApp { app, _ in
            try await app.testing().test(.GET, "/open") { response in
                #expect(response.status == .ok)
                #expect(response.headers[.setCookie].isEmpty)
                #expect(response.body.string == emptyTokenPage)
            }
        }
    }

    /// ADR 0029's known gap, pinned so a change is deliberate.
    @Test("a page outside StartFormToken renders the token of a cookie the browser already has")
    func outsideRendersAnExistingToken() async throws {
        try await withTokenApp { app, _ in
            let browser = try await loadForm(app)
            try await app.testing().test(.GET, "/open", headers: browser.headers) { response in
                #expect(response.headers[.setCookie].isEmpty)
                #expect(response.body.string.contains(#"content="\#(browser.formToken!)""#))
            }
        }
    }

    // MARK: The check

    @Test(
        "a write without a valid token is a 422 and runs nothing",
        arguments: TokenWrite.all, Carrier.allCases)
    func forgeriesAreRejected(write: TokenWrite, carrier: Carrier) async throws {
        try await withTokenApp { app, log in
            let browser = try await loadForm(app)
            let other = try await loadForm(app)
            let cookie = try formCookie(browser)
            for forgery in Forgery.allCases {
                let (sent, submitted) = forgery.apply(
                    cookie: cookie, token: browser.formToken!, otherToken: other.formToken!)
                try await sendWrite(
                    write.method, write.path, to: app, cookie: sent,
                    field: carrier == .field ? submitted : nil, header: carrier == .header ? submitted : nil
                ) { response in
                    #expect(response.status == .unprocessableEntity, "\(forgery)")
                }
                #expect(log.all.isEmpty, "\(forgery)")
            }
        }
    }

    @Test(
        "a write passes when the field or the header carries the cookie's token",
        arguments: TokenWrite.all)
    func validTokensPass(write: TokenWrite) async throws {
        try await withTokenApp { app, log in
            let browser = try await loadForm(app)
            let cookie = try formCookie(browser)
            let token = browser.formToken!
            let wrong = SecureToken.urlSafe(bytes: 32)
            let carriers: [(field: String?, header: String?)] = [
                (token, nil), (nil, token), (wrong, token), (token, wrong),
            ]
            for (index, (field, header)) in carriers.enumerated() {
                try await sendWrite(
                    write.method, write.path, to: app, cookie: cookie, field: field, header: header
                ) { response in
                    #expect(response.status == .seeOther, "case \(index)")
                }
                #expect(log.all.count == index + 1, "case \(index)")
            }
            #expect(log.all == Array(repeating: write.runs, count: 4))
        }
    }

    @Test("the browser's own headers pass: its Cookie and its X-CSRF-Token")
    func browserHeadersPass() async throws {
        try await withTokenApp { app, log in
            let browser = try await loadForm(app)
            try await app.testing().test(.POST, "/tokens", headers: browser.headers) { response in
                #expect(response.status == .seeOther)
            }
            #expect(log.all == ["create"])
        }
    }

    // MARK: Duplicates

    /// Which of two copies of a carrier counts is Vapor's choice, not a
    /// security property: either way the request passes only with the
    /// cookie's token. Pinned so a Vapor upgrade that changes it fails here.
    @Test(
        "Vapor's duplicate handling, pinned: the last field, the first header and the last cookie count",
        arguments: Duplicate.allCases)
    func duplicatesArePinned(duplicate: Duplicate) async throws {
        try await withTokenApp { app, log in
            let browser = try await loadForm(app)
            let other = try await loadForm(app)
            let (mine, theirs) = (try formCookie(browser), try formCookie(other))
            let token = browser.formToken!
            let wrong = SecureToken.urlSafe(bytes: 32)
            /// Sends the two copies in `order`.
            func send(_ order: [String], expecting status: HTTPStatus) async throws {
                var headers: HTTPHeaders = ["Content-Type": "application/x-www-form-urlencoded"]
                var body = "title=x"
                switch duplicate {
                case .field:
                    headers.add(name: .cookie, value: "form_token=\(mine)")
                    body += order.map { "&authenticity_token=" + queryValue($0) }.joined()
                case .header:
                    headers.add(name: .cookie, value: "form_token=\(mine)")
                    for value in order { headers.add(name: "X-CSRF-Token", value: value) }
                case .cookie:
                    headers.add(
                        name: .cookie, value: order.map { "form_token=\($0)" }.joined(separator: "; "))
                    headers.add(name: "X-CSRF-Token", value: token)
                }
                try await app.testing().test(
                    .POST, "/tokens", headers: headers, body: ByteBuffer(string: body)
                ) {
                    #expect(
                        $0.status == status,
                        "the copies in \(status == .seeOther ? "passing" : "reversed") order")
                }
            }
            // The cookie's token is `token`; `theirs` is another browser's cookie.
            let passing: [String] =
                switch duplicate {
                case .field: [wrong, token]
                case .header: [token, wrong]
                case .cookie: [theirs, mine]
                }
            try await send(passing, expecting: .seeOther)
            try await send(passing.reversed(), expecting: .unprocessableEntity)
            #expect(log.all == ["create"])
        }
    }

    // MARK: Before _method

    @Test("the check runs before _method is read")
    func checkRunsBeforeMethodOverride() async throws {
        try await withTokenApp { app, log in
            let browser = try await loadForm(app)
            let cookie = try formCookie(browser)
            let token = browser.formToken!
            try await sendWrite(.POST, "/tokens/x", to: app, cookie: cookie, body: "_method=delete") {
                #expect($0.status == .unprocessableEntity)
            }
            try await sendWrite(.POST, "/tokens/x", to: app, cookie: cookie, body: "_method=bogus") {
                #expect($0.status == .unprocessableEntity)
            }
            try await sendWrite(
                .POST, "/tokens/x", to: app, cookie: cookie, header: token, body: "_method=bogus"
            ) {
                #expect($0.status == .badRequest)
            }
            // The hidden route: `/tokens/:slug` has no `create`.
            try await sendWrite(.POST, "/tokens/x", to: app, cookie: cookie) {
                #expect($0.status == .unprocessableEntity)
            }
            try await sendWrite(.POST, "/tokens/x", to: app, cookie: cookie, header: token) {
                #expect($0.status == .notFound)
            }
            try await sendWrite(.POST, "/tokens/x", to: app, cookie: cookie, body: "%zz=") {
                #expect($0.status == .unprocessableEntity)
            }
            try await sendWrite(.POST, "/tokens/x", to: app, cookie: cookie, header: token, body: "%zz=") {
                response in
                #expect(response.status == .badRequest)
                struct ErrorBody: Decodable { let reason: String }
                let reason = try response.content.decode(ErrorBody.self).reason
                #expect(reason == FormError.unreadable.reason)
            }
            #expect(log.all.isEmpty)
            try await sendWrite(
                .POST, "/tokens/x", to: app, cookie: cookie, header: token, body: "_method=delete"
            ) {
                #expect($0.status == .seeOther)
            }
            #expect(log.all == ["destroy x"])
        }
    }

    // MARK: Before filters

    @Test("the check runs before the filters")
    func checkRunsBeforeFilters() async throws {
        try await withTokenApp { app, log in
            let browser = try await loadForm(app)
            try await sendWrite(.POST, "/filtered", to: app, cookie: try formCookie(browser)) {
                #expect($0.status == .unprocessableEntity)
            }
            #expect(log.all.isEmpty)
            try await app.testing().test(.POST, "/filtered", headers: browser.headers) {
                #expect($0.status == .seeOther)
            }
            #expect(log.all == ["A", "create /filtered"])
        }
    }

    // MARK: Safe methods

    @Test("GET and HEAD are never checked", arguments: [HTTPMethod.GET, .HEAD])
    func safeMethodsAreNotChecked(method: HTTPMethod) async throws {
        try await withTokenApp { app, _ in
            try await app.testing().test(method, "/form", headers: ["X-CSRF-Token": "wrong"]) {
                #expect($0.status == .ok)
            }
        }
    }

    @Test("OPTIONS is never a 422: the table has no OPTIONS route, so it is Vapor's 404")
    func optionsIsNotChecked() async throws {
        try await withTokenApp { app, log in
            for path in ["/tokens", "/tokens/x", "/form"] {
                try await app.testing().test(.OPTIONS, path) { response in
                    #expect(response.status == .notFound, "\(path)")
                }
            }
            #expect(log.all.isEmpty)
        }
    }

    // MARK: Reset

    @Test("resetFormToken replaces the token: the old one is then a 422 and the new one passes")
    func resetReplacesTheToken() async throws {
        try await withTokenApp { app, log in
            var browser = try await loadForm(app)
            let oldToken = browser.formToken!
            try await app.testing().test(.POST, "/session", headers: browser.headers) { response in
                #expect(response.status == .seeOther)
                #expect(formTokenSetCookies(response).count == 1)
                browser.absorb(response.headers, body: response.body)
            }
            #expect(browser.formToken == oldToken)
            try await app.testing().test(.POST, "/tokens", headers: browser.headers) {
                #expect($0.status == .unprocessableEntity)
            }
            try await app.testing().test(.GET, "/form", headers: browser.headers) { response in
                #expect(response.headers[.setCookie].isEmpty)
                browser.absorb(response.headers, body: response.body)
            }
            #expect(browser.formToken != oldToken)
            try await app.testing().test(.POST, "/tokens", headers: browser.headers) {
                #expect($0.status == .seeOther)
            }
            #expect(log.all == ["sign in", "create"])
        }
    }

    @Test(
        "a page rendered in the resetting request shows the new token, with one cookie",
        arguments: [false, true])
    func resetPageShowsTheNewToken(withCookie: Bool) async throws {
        try await withTokenApp { app, _ in
            let browser = withCookie ? try await loadForm(app) : TestBrowser()
            try await app.testing().test(.GET, "/reset-page", headers: browser.headers) { response in
                let headers = formTokenSetCookies(response)
                #expect(headers.count == 1)
                let signed = String(
                    try #require(headers.first).prefix { $0 != ";" }.dropFirst("form_token=".count))
                let token = try #require(try verifiedToken(signed, on: app))
                #expect(token != browser.formToken)
                #expect(response.body.string.contains(#"content="\#(token)""#))
            }
        }
    }

    // MARK: Secrets not configured

    @Test("without secrets.configure(), StartFormToken is a 500 that sets no cookie")
    func unconfiguredSecretsThrow() async throws {
        try await withCookieApp(configureSecrets: false, routes: UnconfiguredTokenRoutes.self) { app in
            try await app.testing().test(.GET, "/form") { response in
                #expect(response.status == .internalServerError)
                #expect(response.headers[.setCookie].isEmpty)
            }
            let req = Request(application: app, on: app.eventLoopGroup.next())
            await #expect(throws: SecretsError.notConfigured(feature: "StartFormToken")) {
                try await StartFormToken().before(req)
            }
        }
    }

    // MARK: Skip

    @Test("Group(formToken: .skip) opts its routes out, inner groups too, and its filters still run")
    func skipOptsOut() async throws {
        try await withTokenApp { app, log in
            for path in ["/skipped", "/skipped-inner", "/skipped-filtered"] {
                try await app.testing().test(.POST, path) { #expect($0.status == .seeOther, "\(path)") }
            }
            #expect(
                log.all == [
                    "create /skipped", "inner", "create /skipped-inner", "B", "create /skipped-filtered",
                ])
        }
    }

    @Test(
        "a skipped group's hidden _method POST reaches the action without a token",
        arguments: [("patch", "update x"), ("delete", "destroy x")])
    func skipCoversMethodOverride(override: String, runs: String) async throws {
        try await withTokenApp { app, log in
            try await sendWrite(.POST, "/skipped_items/x", to: app, body: "_method=\(override)") {
                #expect($0.status == .seeOther)
            }
            #expect(log.all == [runs])
        }
    }

    @Test("the route table records which routes are checked")
    func routeTableRecordsTheCheck() async throws {
        try await withTokenApp { app, _ in
            let table = app.cumulus.routeTable
            func checks(_ method: HTTPMethod, _ path: String) -> Bool? {
                table.first { $0.method == method && $0.path == path }?.checksFormToken
            }
            #expect(table.filter { $0.method == .GET }.allSatisfy { !$0.checksFormToken })
            #expect(checks(.GET, "/form") == false)
            #expect(checks(.POST, "/skipped") == false)
            #expect(checks(.POST, "/skipped-inner") == false)
            #expect(checks(.POST, "/skipped-filtered") == false)
            #expect(checks(.PATCH, "/skipped_items/:id") == false)
            #expect(checks(.DELETE, "/skipped_items/:id") == false)
            #expect(checks(.POST, "/filtered") == true)
            #expect(checks(.POST, "/after") == true)
            #expect(checks(.PATCH, "/tokens/:slug") == true)
        }
    }

    @Test("a checked group declared after a skipped one is still checked")
    func skipDoesNotLeak() async throws {
        try await withTokenApp { app, log in
            try await app.testing().test(.POST, "/after") { #expect($0.status == .unprocessableEntity) }
            #expect(log.all.isEmpty)
        }
    }

    // MARK: Plain Vapor routes

    @Test("a route added with plain app.post is not checked")
    func plainVaporRoutesAreNotChecked() async throws {
        try await withTokenApp { app, _ in
            try await app.testing().test(.POST, "/raw") { response in
                #expect(response.status == .ok)
                #expect(response.body.string == "raw")
            }
        }
    }

    // MARK: The failure response

    @Test("a failed check answers the fixed 422 page, sets no cookie and logs one warning without the token")
    func failureResponse() async throws {
        let logs = LogRecorder()
        try await withTokenApp(logs: logs) { app, _ in
            let browser = try await loadForm(app)
            let cookie = try formCookie(browser)
            let wrong = "wrong-\(SecureToken.urlSafe(bytes: 8))"
            try await sendWrite(.POST, "/tokens", to: app, cookie: cookie, header: wrong) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
                #expect(response.body.string == rejectionDocument)
                #expect(response.headers[.setCookie].isEmpty)
            }
            #expect(logs.warnings.count == 1)
            let warning = try #require(logs.warnings.first)
            #expect(warning.contains("POST /tokens"))
            for secret in [wrong, cookie, browser.formToken!] {
                #expect(!warning.contains(secret))
            }
        }
    }

    // MARK: Cookie names

    @Test("no framework cookie's name begins with authenticity_token")
    func cookieNamesAvoidTurbosPrefix() async throws {
        for secure in [false, true] {
            for name in [FormToken.cookieName, FlashCookie.name] {
                #expect(!SignedCookies.wireName(name, secure: secure).hasPrefix("authenticity_token"))
            }
        }
        try await withTokenApp { app, _ in
            var names: [String] = []
            var browser = TestBrowser()
            for (method, path) in [(HTTPMethod.GET, "/form"), (.POST, "/session"), (.GET, "/reset-page")] {
                try await app.testing().test(method, path, headers: browser.headers) { response in
                    names += response.headers[.setCookie].map { String($0.prefix { $0 != "=" }) }
                    browser.absorb(response.headers, body: response.body)
                }
            }
            #expect(names == ["form_token", "form_token", "form_token"])
            #expect(!names.contains { $0.hasPrefix("authenticity_token") })
        }
    }

    @Test("in production the cookie is __Host-form_token with Secure, and its token passes")
    func productionCookie() async throws {
        try await withTokenApp(.production()) { app, log in
            var browser = TestBrowser()
            try await app.testing().test(.GET, "/form") { response in
                let header = try #require(response.headers[.setCookie].first)
                let signed = String(header.prefix { $0 != ";" }.dropFirst("__Host-form_token=".count))
                #expect(header == "__Host-form_token=\(signed); Path=/; Secure; HttpOnly; SameSite=Lax")
                browser.absorb(response.headers, body: response.body)
            }
            #expect(browser.cookies.keys.sorted() == ["__Host-form_token"])
            try await app.testing().test(.POST, "/tokens", headers: browser.headers) {
                #expect($0.status == .seeOther)
            }
            #expect(log.all == ["create"])
        }
    }
}

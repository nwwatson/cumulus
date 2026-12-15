import CumulusTesting
import CumulusView
import Testing
import Vapor

/// `TestBrowser` (ADR 0032 decision 1), on plain `HTTPHeaders` and
/// `ByteBuffer` values: no app, no request.
@Suite("TestBrowser")
struct TestBrowserTests {
    /// `Set-Cookie` headers, one per element.
    private func setCookies(_ values: String...) -> HTTPHeaders {
        HTTPHeaders(values.map { ("Set-Cookie", $0) })
    }

    private let noBody = ByteBuffer()

    @Test("a new browser has no cookies, no token and no headers")
    func newBrowserIsEmpty() {
        let browser = TestBrowser()
        #expect(browser.cookies.isEmpty)
        #expect(browser.formToken == nil)
        #expect(browser.headers.isEmpty)
    }

    @Test("absorb stores each Set-Cookie, and a later value for a name replaces the earlier")
    func absorbStoresCookies() {
        var browser = TestBrowser()
        browser.absorb(
            setCookies("form_token=a.b; Path=/; HttpOnly; SameSite=Lax", "flash=f; Path=/"), body: noBody)
        #expect(browser.cookies == ["form_token": "a.b", "flash": "f"])
        browser.absorb(setCookies("form_token=c.d; Path=/"), body: noBody)
        #expect(browser.cookies == ["form_token": "c.d", "flash": "f"])
    }

    @Test("a Max-Age=0 cookie is dropped")
    func maxAgeZeroDrops() {
        var browser = TestBrowser()
        browser.absorb(setCookies("flash=f; Path=/", "form_token=t; Path=/"), body: noBody)
        browser.absorb(
            setCookies("flash=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0; Path=/"), body: noBody)
        #expect(browser.cookies == ["form_token": "t"])
    }

    @Test("a value containing = is kept whole")
    func valueWithEqualsIsKept() {
        var browser = TestBrowser()
        browser.absorb(setCookies("session_token=a=b==; Path=/"), body: noBody)
        #expect(browser.cookies == ["session_token": "a=b=="])
    }

    @Test("headers carry exactly one Cookie header, names sorted")
    func oneCookieHeaderSorted() {
        var browser = TestBrowser()
        browser.absorb(setCookies("zeta=z; Path=/", "alpha=a; Path=/", "mid=m; Path=/"), body: noBody)
        #expect(browser.headers[.cookie] == ["alpha=a; mid=m; zeta=z"])
        #expect(browser.headers[.init("X-CSRF-Token")].isEmpty)
        #expect(browser.headers.count == 1)
    }

    @Test("the token is read from the meta tag, and X-CSRF-Token appears only then")
    func tokenFromMetaTag() {
        var browser = TestBrowser()
        browser.absorb(
            [:], body: ByteBuffer(string: #"<head><meta name="csrf-token" content="tok-1"></head>"#))
        #expect(browser.formToken == "tok-1")
        #expect(browser.headers[.init("X-CSRF-Token")] == ["tok-1"])
        #expect(browser.headers[.cookie].isEmpty)
    }

    @Test("the five character references are decoded")
    func referencesDecoded() {
        var browser = TestBrowser()
        browser.absorb(
            [:], body: ByteBuffer(string: #"<meta name="csrf-token" content="a&quot;&lt;&amp;&#39;&gt;b">"#))
        #expect(browser.formToken == #"a"<&'>b"#)
    }

    @Test("a body without the tag keeps the previous token; a new tag replaces it")
    func tokenKeptOrReplaced() {
        var browser = TestBrowser()
        browser.absorb([:], body: ByteBuffer(string: #"<meta name="csrf-token" content="first">"#))
        browser.absorb([:], body: ByteBuffer(string: "<p>no tag</p>"))
        #expect(browser.formToken == "first")
        browser.absorb([:], body: ByteBuffer(string: #"<meta name="csrf-token" content="second">"#))
        #expect(browser.formToken == "second")
    }

    @Test("turboStreamHeaders are headers plus Turbo's exact Accept")
    func turboStreamHeaders() {
        let accept = "text/vnd.turbo-stream.html, text/html, application/xhtml+xml"
        var browser = TestBrowser()
        #expect(browser.turboStreamHeaders[.accept] == [accept])
        #expect(browser.turboStreamHeaders.count == 1)

        browser.absorb(
            setCookies("form_token=a.b; Path=/", "flash=f; Path=/"),
            body: ByteBuffer(string: #"<meta name="csrf-token" content="tok">"#))
        let headers = browser.turboStreamHeaders
        #expect(headers[.cookie] == browser.headers[.cookie])
        #expect(headers[.init("X-CSRF-Token")] == ["tok"])
        #expect(headers[.accept] == [accept])
        #expect(headers.count == browser.headers.count + 1)
        #expect(browser.headers[.accept].isEmpty)
    }

    @Test(
        "the token RenderContext writes reads back exactly",
        arguments: ["plain", #"a"b"#, "a<b", "a>b", "a&b", "a'b", #"&amp;"<>'"#])
    func roundTripWithRenderContext(token: String) {
        var browser = TestBrowser()
        let tags = RenderContext(csrfToken: token).csrfMetaTags.value
        browser.absorb([:], body: ByteBuffer(string: "<head>\n" + tags + "\n</head>"))
        #expect(browser.formToken == token)
    }

    @Test(
        "a reference followed by a combining mark is decoded",
        arguments: ["&", "<", ">", "\"", "'"], ["\u{301}", "\u{200D}"])
    func referenceBeforeCombiningMark(character: String, mark: String) {
        let token = "a" + character + mark + "b"
        var browser = TestBrowser()
        let tags = RenderContext(csrfToken: token).csrfMetaTags.value
        browser.absorb([:], body: ByteBuffer(string: "<head>\n" + tags + "\n</head>"))
        #expect(Array(browser.formToken?.utf8 ?? "".utf8) == Array(token.utf8))
    }
}

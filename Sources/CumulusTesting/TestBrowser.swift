import Vapor

/// What a browser keeps between requests in a request test: its cookies and
/// the form token the last page gave it.
///
/// Rails analogue: the cookie jar and session an
/// `ActionDispatch::IntegrationTest` keeps across requests. Rails keeps them
/// implicitly; here the test holds the browser, passes ``headers`` with each
/// request and feeds each response to ``absorb(_:body:)`` (ADR 0032
/// decision 1). Form-token checks stay on in tests (ADR 0029 decision 7), so
/// a write request needs what a real browser would send:
///
/// ```swift
/// var browser = TestBrowser()
/// try await app.testing().test(.GET, "admin/posts/new", headers: browser.headers) { res in
///     browser.absorb(res.headers, body: res.body)  // Set-Cookie + <meta name="csrf-token">
/// }
/// try await app.testing().test(
///     .POST, "admin/posts", headers: browser.headers,
///     beforeRequest: { try $0.content.encode(["post[title]": "New"], as: .urlEncodedForm) }
/// ) { res in
///     #expect(res.status == .seeOther)
///     browser.absorb(res.headers, body: res.body)
/// }
/// ```
///
/// It sends no requests, so it needs neither `VaporTesting` nor `Testing`.
/// The token comes from the page's `<meta name="csrf-token">`, never from
/// the cookie: a layout that forgets `{ context.csrfMetaTags }` fails the
/// test as it would fail in a browser.
public struct TestBrowser: Sendable {
    /// The cookies the browser holds, by name as sent on the wire
    /// (`form_token`, or `__Host-form_token` where `Secure` is on).
    public private(set) var cookies: [String: String] = [:]

    /// The token from the last page that carried a
    /// `<meta name="csrf-token">`, or `nil` before any did.
    public private(set) var formToken: String?

    /// A browser with no cookies and no token.
    public init() {}

    /// Takes in a response: applies every `Set-Cookie` header in `headers`
    /// (a cookie with `Max-Age=0` is dropped) and, when `body` holds
    /// `<meta name="csrf-token" content="…">`, stores its token. A body
    /// without the tag leaves the previous token.
    public mutating func absorb(_ headers: HTTPHeaders, body: ByteBuffer) {
        for header in headers[.setCookie] {
            let pair = header.prefix { $0 != ";" }
            guard let equals = pair.firstIndex(of: "=") else { continue }
            let name = String(pair[..<equals])
            let deleted = header.split(separator: ";").contains {
                $0.trimmingCharacters(in: .whitespaces).lowercased() == "max-age=0"
            }
            cookies[name] = deleted ? nil : String(pair[pair.index(after: equals)...])
        }
        if let token = Self.metaToken(in: String(buffer: body)) {
            formToken = token
        }
    }

    /// The headers for the next request: one `Cookie` header holding every
    /// cookie, names sorted, and `X-CSRF-Token` once a token is known.
    /// Empty when there is neither.
    public var headers: HTTPHeaders {
        var headers = HTTPHeaders()
        if !cookies.isEmpty {
            headers.add(
                name: .cookie,
                value: cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(
                    separator: "; "))
        }
        if let formToken {
            headers.add(name: "X-CSRF-Token", value: formToken)
        }
        return headers
    }

    /// The exact opening CumulusView writes for the token's meta tag (ADR
    /// 0028 decision 4). This reads that one string; it is not an HTML
    /// scanner.
    private static let metaOpening = #"<meta name="csrf-token" content=""#

    /// The decoded `content` of the first csrf-token meta tag in `html`.
    static func metaToken(in html: String) -> String? {
        guard let start = html.range(of: metaOpening)?.upperBound,
            let end = html[start...].firstIndex(of: "\"")
        else { return nil }
        return decodeReferences(html[start..<end])
    }

    /// `text` with the five character references `HTMLBuffer.escape` writes
    /// decoded, in one left-to-right pass so `&amp;lt;` stays `&lt;`.
    static func decodeReferences(_ text: Substring) -> String {
        let references: [(String, String)] = [
            ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"),
        ]
        var result = ""
        var rest = text
        while let ampersand = rest.firstIndex(of: "&") {
            result += rest[..<ampersand]
            rest = rest[ampersand...]
            if let (reference, character) = references.first(where: { rest.hasPrefix($0.0) }) {
                result += character
                rest = rest.dropFirst(reference.count)
            } else {
                result += "&"
                rest = rest.dropFirst()
            }
        }
        return result + rest
    }
}

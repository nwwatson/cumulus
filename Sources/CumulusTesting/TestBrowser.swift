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
/// A JSON request sends ``jsonHeaders``, which add `Accept:
/// application/json`; an API test sets the bearer token on them with
/// Vapor's `headers.bearerAuthorization` (ADR 0070 decision 12).
///
/// A write answering `FormOutcome.stream` answers its streams to
/// ``turboStreamHeaders``, which ``RenderedTurboStreams`` reads back
/// (ADR 0063 decision 7); the same request with ``headers`` gets the 303:
///
/// ```swift
/// try await app.testing().test(
///     .POST, "posts/hello/comments", headers: browser.turboStreamHeaders,
///     beforeRequest: { try $0.content.encode(["body": "Nice post"], as: .urlEncodedForm) }
/// ) { res in
///     #expect(res.status == .ok)
///     #expect(res.headers.contentType == .turboStream)
///     let streams = try RenderedTurboStreams(res.body.string)
///     #expect(streams.map(\.action) == ["append"])
///     #expect(streams[0].target == "comments")
/// }
/// ```
///
/// A form with a file input (`enctype="multipart/form-data"`, on a route
/// declared with `acceptingUploads(upTo:)`) is sent with ``multipart(fields:files:)``,
/// which builds the body and its headers, the token in the body's
/// `authenticity_token` field as a browser with JavaScript off sends it
/// (ADR 0069 decision 11, ADR 0079):
///
/// ```swift
/// let form = browser.multipart(
///     fields: ["_method": "patch", "name": "Ada"],
///     files: ["avatar": .init(filename: "ada.png", contentType: "image/png", bytes: png)])
/// try await app.testing().test(.POST, "profile", headers: form.headers, body: form.body) { res in
///     #expect(res.status == .seeOther)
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
        var headers = cookieHeaders
        if let formToken {
            headers.add(name: "X-CSRF-Token", value: formToken)
        }
        return headers
    }

    /// ``headers`` plus the `Accept` Turbo 8.0.23 sends with a form
    /// submission, `text/vnd.turbo-stream.html, text/html,
    /// application/xhtml+xml`, so a write action answering
    /// `FormOutcome.stream` answers with its streams (ADR 0063 decision 7).
    /// Send ``headers`` instead for the JavaScript-off answer, the 303.
    ///
    /// Rails analogue: `post comments_path, as: :turbo_stream` in an
    /// integration test.
    public var turboStreamHeaders: HTTPHeaders {
        var headers = headers
        headers.add(name: .accept, value: "text/vnd.turbo-stream.html, text/html, application/xhtml+xml")
        return headers
    }

    /// ``headers`` plus `Accept: application/json`, for a JSON request: an
    /// endpoint outside `Group(errors: .json)` then answers its errors in
    /// JSON (ADR 0039), and a browser-session JSON endpoint gets the form
    /// token and cookies it checks (ADR 0070 decision 8). An API client's
    /// bearer token is Vapor's own setter:
    ///
    /// ```swift
    /// var headers = TestBrowser().jsonHeaders
    /// headers.bearerAuthorization = BearerAuthorization(token: token)
    /// try await app.testing().test(
    ///     .POST, "api/posts", headers: headers,
    ///     beforeRequest: { try $0.content.encode(NewPost(title: "Hi"), as: .json) }
    /// ) { res in
    ///     #expect(res.status == .created)
    ///     let post = try res.content.decode(PostJSON.self)
    /// }
    /// ```
    ///
    /// Rails analogue: `post posts_path, as: :json` in an integration test.
    public var jsonHeaders: HTTPHeaders {
        var headers = headers
        headers.add(name: .accept, value: "application/json")
        return headers
    }

    /// One `Cookie` header holding every cookie, names sorted, or none.
    private var cookieHeaders: HTTPHeaders {
        var headers = HTTPHeaders()
        if !cookies.isEmpty {
            headers.add(
                name: .cookie,
                value: cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(
                    separator: "; "))
        }
        return headers
    }

    /// A file for ``TestBrowser/multipart(fields:files:)``: its bytes, the
    /// filename the browser reports and the content type it declares.
    public struct Upload: Sendable {
        /// The filename as the browser sends it; the server keeps it for
        /// display only.
        public var filename: String
        /// The declared `Content-Type`, or `nil` to send the part without
        /// one.
        public var contentType: String?
        /// The file's bytes.
        public var bytes: [UInt8]

        /// A file named `filename`, declared as `contentType`, holding `bytes`.
        public init(filename: String, contentType: String?, bytes: [UInt8]) {
            self.filename = filename
            self.contentType = contentType
            self.bytes = bytes
        }
    }

    /// The headers and body a browser with JavaScript off sends when it
    /// submits an `enctype="multipart/form-data"` form (ADR 0069 decision
    /// 11, ADR 0079): ``cookies`` in one `Cookie` header,
    /// `Content-Type: multipart/form-data; boundary=…`, and a body holding
    /// `fields`, then `files`, then `authenticity_token` once a token is
    /// known. There is no `X-CSRF-Token` header, so the form token passes on
    /// its field; add ``formToken`` as that header yourself to send what
    /// Turbo sends.
    ///
    /// `KeyValuePairs` keeps the order and allows a repeated name, as a
    /// form does (the hidden `0`, then the checkbox's `1`). A `"`, CR or LF
    /// in a name or filename is percent-encoded, as browsers do. The body is
    /// built with MultipartKit's `MultipartSerializer`.
    ///
    /// Rails analogue: `fixture_file_upload` in an integration test's
    /// `params:`. Here the test sends the request itself, as with
    /// ``headers``.
    public func multipart(
        fields: KeyValuePairs<String, String> = [:], files: KeyValuePairs<String, Upload> = [:]
    ) -> (headers: HTTPHeaders, body: ByteBuffer) {
        var parts = fields.map { name, value in
            MultipartPart(headers: Self.partHeaders(name: name), body: ByteBuffer(string: value))
        }
        parts += files.map { name, upload in
            MultipartPart(
                headers: Self.partHeaders(
                    name: name, filename: upload.filename, contentType: upload.contentType),
                body: ByteBuffer(bytes: upload.bytes))
        }
        if let formToken {
            parts.append(
                MultipartPart(headers: Self.partHeaders(name: "authenticity_token"), body: formToken))
        }
        var generator = SystemRandomNumberGenerator()
        let boundary =
            "CumulusTestBrowser" + String(generator.next(), radix: 16) + String(generator.next(), radix: 16)
        var body = ByteBuffer()
        // `serialize(parts:boundary:into:)` is declared `throws` but only
        // writes into the buffer (multipart-kit 4.7.1).
        try? MultipartSerializer().serialize(parts: parts, boundary: boundary, into: &body)
        var headers = cookieHeaders
        headers.add(name: .contentType, value: "multipart/form-data; boundary=\(boundary)")
        return (headers, body)
    }

    /// One part's `Content-Disposition`, and its `Content-Type` for a file.
    private static func partHeaders(name: String, filename: String? = nil, contentType: String? = nil)
        -> HTTPHeaders
    {
        func quoted(_ value: String) -> String {
            "\""
                + value.replacingOccurrences(of: "\"", with: "%22").replacingOccurrences(
                    of: "\r", with: "%0D"
                )
                .replacingOccurrences(of: "\n", with: "%0A") + "\""
        }
        var disposition = "form-data; name=" + quoted(name)
        if let filename { disposition += "; filename=" + quoted(filename) }
        var headers: HTTPHeaders = ["Content-Disposition": disposition]
        if let contentType { headers.add(name: .contentType, value: contentType) }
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
    ///
    /// The scan is over UTF-8 bytes, not `Character`s: a combining mark
    /// after a reference joins its `;` into one `Character`, which would
    /// hide the reference. Comparing bytes is safe because every byte looked
    /// for is below 0x80 and every byte of a multi-byte scalar is 0x80 or
    /// above, the same reasoning as `HTMLBuffer`'s escaper.
    static func decodeReferences(_ text: Substring) -> String {
        let references: [(bytes: [UInt8], decoded: UInt8)] = [
            (Array("&amp;".utf8), 0x26), (Array("&lt;".utf8), 0x3C), (Array("&gt;".utf8), 0x3E),
            (Array("&quot;".utf8), 0x22), (Array("&#39;".utf8), 0x27),
        ]
        let input = Array(text.utf8)
        var result: [UInt8] = []
        result.reserveCapacity(input.count)
        var index = 0
        while index < input.count {
            let byte = input[index]
            if byte == 0x26,
                let reference = references.first(where: { input[index...].starts(with: $0.bytes) })
            {
                result.append(reference.decoded)
                index += reference.bytes.count
            } else {
                result.append(byte)
                index += 1
            }
        }
        return String(decoding: result, as: UTF8.self)
    }
}

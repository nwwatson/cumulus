import Foundation
import Vapor

/// The form-token check every non-GET route in the Cumulus table runs
/// before anything else (ADR 0029 decision 7, ADR 0032 decision 2).
///
/// Rails analogue: `protect_from_forgery with: :exception`, with
/// `public/422.html` as the answer. A request passes when the
/// `authenticity_token` field of its URL-encoded body (or of the multipart
/// body an upload route read first, ADR 0069 decision 5), or its
/// `X-CSRF-Token` header, equals the verified value of the signed
/// `form_token` cookie it carries (Rails' `any_authenticity_token_valid?`).
/// Anything else is a 422 and the route's handler never runs.
enum FormToken {
    /// The signed cookie holding the token. Short name; `__Host-` is added
    /// on the wire where `Secure` is on. It must never begin with
    /// `authenticity_token`: Turbo matches a cookie by the start of its name
    /// (ADR 0028 decision 4).
    static let cookieName = "form_token"

    /// The form field `context.csrfTokenField` writes.
    static let fieldName = "authenticity_token"

    /// The header Turbo and `fetch` send.
    static let headerName = "X-CSRF-Token"

    private struct Field: Decodable {
        let token: String?

        enum CodingKeys: String, CodingKey {
            case token = "authenticity_token"
        }
    }

    /// The tokens `req` submits: the `authenticity_token` field of a
    /// URL-encoded body, or the last such text part of a multipart body an
    /// upload route has read, and the `X-CSRF-Token` header. The query
    /// string, other kinds of body, a file part, and multipart on a route
    /// that does not accept uploads never count. A body that does not decode
    /// means "no field", not a 400: the check answers 422, and a request
    /// that passes on its header meets `req.form`'s own error later.
    static func submitted(by req: Request) -> (field: String?, header: String?) {
        var field: String?
        if let multipart = req.multipartBody {
            field = multipart.lastText(named: fieldName)
        } else if req.hasURLEncodedForm, req.body.data != nil {
            field = (try? req.content.decode(Field.self, as: .urlEncodedForm))?.token
        }
        return (field, req.headers.first(name: headerName))
    }

    /// Whether `submitted` equals `expected`, in constant time.
    ///
    /// A missing or empty value on either side is a mismatch before any
    /// comparison: two missing tokens, or two empty ones, must never count
    /// as equal. Otherwise both sides are hashed and the digests compared
    /// with `==`, which swift-crypto implements with its constant-time
    /// `safeCompare` (`Digest.swift`; CryptoKit's digests on Apple platforms
    /// compare in constant time too). Hashing first also hides the length.
    /// Never compare the strings, or their bytes, with `==`.
    static func matches(_ submitted: String?, _ expected: String?) -> Bool {
        guard let submitted, let expected, !submitted.isEmpty, !expected.isEmpty else { return false }
        return SHA256.hash(data: Data(submitted.utf8)) == SHA256.hash(data: Data(expected.utf8))
    }

    /// Whether either carrier in `req` holds the token of the `form_token`
    /// cookie the browser sent: its verified value, never a write pending
    /// in this request.
    static func isValid(_ req: Request) -> Bool {
        let expected = req.signedCookies.incoming(cookieName)
        let (field, header) = submitted(by: req)
        let fieldMatches = matches(field, expected)
        let headerMatches = matches(header, expected)
        return fieldMatches || headerMatches
    }

    /// `handler`, run only when ``isValid(_:)``. `routes(_:)` wraps a route's
    /// whole handler, so the check runs before `_method` is read, before the
    /// param is parsed and before any filter.
    static func guarding(_ handler: @escaping RouteHandler.Handler) -> RouteHandler.Handler {
        { req in
            guard isValid(req) else { return rejection(for: req) }
            return try await handler(req)
        }
    }

    /// The answer to a failed check (ADR 0032 decision 2): a fixed 422 HTML
    /// page, returned rather than thrown so Vapor's JSON error never takes
    /// part. It sets no cookie and writes no flash, and the log line names
    /// the method and path, never the token or the cookie.
    static func rejection(for req: Request) -> Response {
        req.logger.warning("form token check failed: \(req.method.rawValue) \(req.url.path)")
        let response = Response(status: .unprocessableEntity, body: .init(string: rejectionPage))
        response.headers.contentType = .html
        return response
    }

    /// The fixed page: nothing from the request, no stylesheet, no script.
    /// Under Turbo, a layout that tracks its assets makes Turbo reload the
    /// form page instead of showing this (ADR 0032 decision 2).
    static let rejectionPage = """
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
}

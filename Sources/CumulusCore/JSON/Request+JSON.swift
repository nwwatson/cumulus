import Vapor

extension Request {
    /// Decodes the request's JSON body into `type`, a `Decodable` that lists
    /// exactly the keys an endpoint reads (ADR 0070 decision 3).
    ///
    /// Rails analogue: `params` parsed from a JSON body, with
    /// `params.require(:x)` (`ParameterMissing`, a 400) and `params.permit`.
    /// Where it differs: the permitted list is a type, so a key that is not
    /// on it is never read; and a partial update declares ``Patch`` fields
    /// instead of asking `params.key?`.
    ///
    /// ```swift
    /// func create(_ req: Request) async throws -> JSONResponse<PostJSON> {
    ///     let input = try req.json(PostInput.self)   // 415 / 400 with a fixed message
    ///     …
    /// }
    /// ```
    ///
    /// The rules:
    ///
    /// - Only `application/json`: type and subtype compared without case,
    ///   parameters such as `charset` ignored, wildcards refused. Anything
    ///   else, or no content type, is ``JSONBodyError/unsupportedContentType``,
    ///   a 415. A browser `<form>` cannot send JSON, so a form posted here is
    ///   refused before the action does anything.
    /// - Decoded with Vapor's global JSON decoder, so a `Date` is ISO 8601
    ///   without a fraction. A field that needs a wider format, or its own
    ///   422, is a `String` the action parses.
    /// - A missing required key is ``JSONBodyError/missing(key:)``, `null` or
    ///   a value of the wrong type ``JSONBodyError/invalid(key:)``, and a
    ///   body that is not JSON, is empty, or whose top level is not the
    ///   expected shape ``JSONBodyError/unreadable``: each a 400 with a fixed
    ///   message. `key` is the body's own JSON key path
    ///   (`credential.response.signature`, `ids.2`); the decoder's own
    ///   message, which can quote the rejected value, is never passed on.
    /// - Unknown keys are ignored. Strings are kept as sent: no `\r\n`
    ///   rewriting, which is a form rule (ADR 0028 decision 7).
    ///
    /// A route declared with `acceptingBody(upTo:)` collects its body after
    /// the filters; the action reads it here as on any other route.
    public func json<T: Decodable>(_ type: T.Type) throws(JSONBodyError) -> T {
        guard hasJSONBody else { throw .unsupportedContentType }
        guard let buffer = body.data, buffer.readableBytes > 0 else { throw .unreadable }
        do {
            let decoder = try ContentConfiguration.global.requireDecoder(for: .json)
            return try decoder.decode(T.self, from: buffer, headers: headers)
        } catch let error as DecodingError {
            throw JSONBodyError(error)
        } catch {
            throw .unreadable
        }
    }

    /// Whether the content type is exactly `application/json`, ignoring case
    /// and parameters such as `charset`.
    ///
    /// It compares the type and subtype itself, as ``hasURLEncodedForm``
    /// does: `HTTPMediaType`'s `==` treats `*` as a wildcard, so `*/*` and
    /// `application/*` would pass.
    var hasJSONBody: Bool {
        guard let found = headers.contentType else { return false }
        let json = HTTPMediaType.json
        return found.type.caseInsensitiveCompare(json.type) == .orderedSame
            && found.subType.caseInsensitiveCompare(json.subType) == .orderedSame
    }
}

/// Why `req.json` refused a request (ADR 0070 decision 3).
///
/// Rails analogue: `ActionController::ParameterMissing` and
/// `ActionController::BadRequest`, both a 400. Rails parses a form body
/// into `params` as readily as JSON; `req.json` reads JSON only, hence the
/// 415.
///
/// It is an `AbortError`, so Vapor's error middleware answers with
/// ``status`` and ``reason``, and inside `Group(errors: .json)` the answer
/// is `{"error": "<reason>"}`. The reason never contains submitted data:
/// `key` is the body's own key path.
public enum JSONBodyError: AbortError, Equatable, Sendable {
    /// The request is not `application/json`. A 415.
    case unsupportedContentType
    /// The body is empty, not JSON, or its top level is not the expected
    /// shape. A 400.
    case unreadable
    /// A required key is absent; `key` is its path joined with `.`. A 400.
    case missing(key: String)
    /// A key's value is `null` where a value is required, or cannot be read
    /// as its type (an unknown enum value, a string for a number). A 400.
    case invalid(key: String)

    /// 415 for ``unsupportedContentType``, 400 for the rest.
    public var status: HTTPResponseStatus {
        switch self {
        case .unsupportedContentType: .unsupportedMediaType
        case .unreadable, .missing, .invalid: .badRequest
        }
    }

    /// A fixed sentence per case, naming at most the key.
    public var reason: String {
        switch self {
        case .unsupportedContentType: "JSON requests must be application/json."
        case .unreadable: "The JSON body could not be read."
        case .missing(let key): "The JSON key '\(key)' is missing."
        case .invalid(let key): "The JSON key '\(key)' has a value that could not be read."
        }
    }

    /// The case for a decoding failure: a missing key names its path plus
    /// itself; a `null`, a type mismatch or corrupt data with a non-empty
    /// path names that path; anything at the top level is unreadable.
    init(_ error: DecodingError) {
        switch error {
        case .keyNotFound(let key, let context):
            self = .missing(key: Self.path(context.codingPath + [key]))
        case .valueNotFound(_, let context), .typeMismatch(_, let context), .dataCorrupted(let context):
            self = context.codingPath.isEmpty ? .unreadable : .invalid(key: Self.path(context.codingPath))
        @unknown default:
            self = .unreadable
        }
    }

    /// `credential.response.signature`; an array element prints its index.
    private static func path(_ keys: [any CodingKey]) -> String {
        keys.map { key in key.intValue.map(String.init) ?? key.stringValue }.joined(separator: ".")
    }
}

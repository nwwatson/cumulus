import Vapor

/// Why `req.form` refused a request (ADR 0027 decision 3).
///
/// Rails analogue: `ActionController::ParameterMissing` and
/// `ActionController::BadRequest`, both a 400. Rails has no 415 here because
/// it parses multipart bodies on every route; Cumulus reads multipart only
/// on a route declared with `acceptingUploads(upTo:)` (ADR 0069 decision 4).
///
/// It is an `AbortError`, so Vapor's error middleware answers with
/// ``status`` and ``reason`` and nothing else. The reason never contains
/// submitted data: `field` is the Draft's own property name, and the
/// underlying decoding error, which echoes the input, is never passed on.
public enum FormError: AbortError, Equatable, Sendable {
    /// The request is not `application/x-www-form-urlencoded`, nor
    /// `multipart/form-data` on a route that accepts uploads. A 415.
    case unsupportedContentType
    /// The body is not a form that can be read at all: a bad escape in a
    /// key or nesting too deep; or, on an upload route, a multipart body
    /// with no `boundary`, cut short, or with a part that has no name. A
    /// 400.
    case unreadable
    /// A required field is absent. A 400.
    case missing(field: String)
    /// A field's value cannot be read as its type: `maybe` for a `Bool`, an
    /// unknown enum case, a malformed date. A 400.
    case invalid(field: String)

    /// 415 for ``unsupportedContentType``, 400 for the rest.
    public var status: HTTPResponseStatus {
        switch self {
        case .unsupportedContentType: .unsupportedMediaType
        case .unreadable, .missing, .invalid: .badRequest
        }
    }

    /// A fixed sentence per case, naming at most the field.
    public var reason: String {
        switch self {
        case .unsupportedContentType:
            "Form requests must be application/x-www-form-urlencoded, or multipart/form-data on a route that accepts uploads."
        case .unreadable: "The form body could not be read."
        case .missing(let field): "The form field '\(field)' is missing."
        case .invalid(let field): "The form field '\(field)' has a value that could not be read."
        }
    }
}

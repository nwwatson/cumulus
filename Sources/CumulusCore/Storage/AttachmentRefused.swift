import Vapor

/// Why `store(_:accepting:)` refused a file (ADR 0069 decision 8, ADR 0082
/// decision 5). Nothing was written.
///
/// Rails analogue: a failed `content_type` validation on an attached blob.
/// Where it differs: the check is on the sniffed bytes, it is always on, and
/// `attach` turns it into a field error (`ValidationFailed<M>`, a 422)
/// itself. Inside `Group(errors: .json)` a bare `store`'s refusal answers
/// 422 too; anywhere else, uncaught, it is a 500, as `ValidationFailed` is.
public enum AttachmentRefused: Error, Sendable, Hashable, CustomStringConvertible {
    /// Not a JPEG, PNG, GIF or WebP, or a header too short or damaged to
    /// read its dimensions: SVG, HTML renamed `.png`, PDF, HEIC.
    case notAnImage
    /// The header declares more than 40,000,000 pixels.
    case tooManyPixels
    /// The file has no bytes.
    case empty

    /// The message on the field: "must be a JPEG, PNG, GIF or WebP image",
    /// or "has too many pixels (the limit is 40 megapixels)".
    package var fieldMessage: String {
        switch self {
        case .notAnImage, .empty: "must be a JPEG, PNG, GIF or WebP image"
        case .tooManyPixels: "has too many pixels (the limit is 40 megapixels)"
        }
    }

    /// "The file must be a JPEG, PNG, GIF or WebP image".
    public var description: String { "The file " + fieldMessage }
}

/// Inside `Group(errors: .json)`: a 422 with ``AttachmentRefused/description``
/// (ADR 0070 decision 4, ADR 0082 decision 5).
extension AttachmentRefused: JSONErrorDescribing {
    package var status: HTTPResponseStatus { .unprocessableEntity }
    package var message: String { description }
}

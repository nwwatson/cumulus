import Foundation

/// A file a browser sent in a `multipart/form-data` form, as a Draft field
/// (ADR 0069 decision 5).
///
/// Rails analogue: `ActionDispatch::Http::UploadedFile` in `params`. Where
/// it differs: it is the only type a file part can decode into, so a file
/// reaches a Draft only through a field declared `UploadedFile`, and a text
/// field can never receive one. Its bytes are not readable from app code;
/// they wait in a spool file that the request removes when it ends, unless
/// `req.attachments.store(_:accepting:)`, `storePrivate(_:)` or
/// `attach(_:to:of:on:save:)` has moved it into storage.
///
/// ```swift
/// struct ProfileDraft: Decodable, Sendable {
///     var name: String
///     var avatar: UploadedFile?   // nil when the file input was left empty
/// }
/// ```
///
/// Only a route declared with `.acceptingUploads(upTo:)` reads multipart
/// bodies; anywhere else `req.form` answers 415 to one. An empty file input
/// (`filename=""`, zero bytes) is `nil` for `UploadedFile?` and
/// ``FormError/missing(field:)`` for a required field; a text part sent for
/// this field is ``FormError/invalid(field:)``, except that a blank one is
/// `nil` for `UploadedFile?`, as a blank value is.
public struct UploadedFile: Decodable, Sendable {
    /// The client's filename, for display only: everything up to the last
    /// `/` or `\` dropped, NUL and control characters removed, cut to 255
    /// bytes of UTF-8, and `upload` when nothing is left or what is left is
    /// exactly `.` or `..`. It never names a file on disk. A `filename*=`
    /// parameter (RFC 5987) is not decoded: its raw value is the name when
    /// the part sends no `filename=` after it; with both, Vapor keeps
    /// whichever comes last. Browsers do not send one in a form.
    public let filename: String

    /// The part's `Content-Type` as the client sent it, or `nil`. Never
    /// trusted: storage sniffs the bytes (ADR 0069 decision 8).
    public let declaredContentType: String?

    /// The file's size in bytes.
    public let byteCount: Int

    /// The spool file holding the bytes: a random name inside the upload
    /// spool directory, sharing nothing with ``filename``. Removed when the
    /// request ends; `req.attachments.store` moves it out first.
    package let spoolPath: String

    package init(filename: String, declaredContentType: String?, byteCount: Int, spoolPath: String) {
        self.filename = filename
        self.declaredContentType = declaredContentType
        self.byteCount = byteCount
        self.spoolPath = spoolPath
    }

    /// Always throws: an `UploadedFile` comes only from `req.form` reading a
    /// file part, never from text, JSON or any other decoder.
    public init(from decoder: any Decoder) throws {
        throw DecodingError.dataCorrupted(
            .init(
                codingPath: decoder.codingPath,
                debugDescription: "Only a multipart file part is an UploadedFile."))
    }

    /// The display name for a client's `filename` (ADR 0069 decision 5):
    /// `upload` when the finished name is empty, `.` or `..`, so `a/..` and
    /// a `.` NUL `.` are `upload` too.
    ///
    /// Scans Unicode scalars, not `Character`s: `"\r\n"` is one `Character`,
    /// and a combining mark would hide the scalar before it.
    static func displayName(_ raw: String) -> String {
        var scalars = raw.unicodeScalars[...]
        if let separator = scalars.lastIndex(where: { $0 == "/" || $0 == "\\" }) {
            scalars = scalars[scalars.index(after: separator)...]
        }
        var name = String.UnicodeScalarView()
        var bytes = 0
        for scalar in scalars where !isControl(scalar) {
            let length = UTF8.width(scalar)
            guard bytes + length <= 255 else { break }
            name.append(scalar)
            bytes += length
        }
        let finished = String(name)
        return ["", ".", ".."].contains(finished) ? "upload" : finished
    }

    /// C0 controls (NUL included), DEL and C1 controls.
    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
    }
}

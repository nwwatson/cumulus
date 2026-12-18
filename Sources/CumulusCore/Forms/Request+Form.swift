import Vapor

extension Request {
    /// Decodes the request's form into `type`, a flat `Decodable` "Draft"
    /// that lists exactly the fields a form may set.
    ///
    /// Rails analogue: `params.require(:post).permit(:title, :body, …)`.
    /// Where it differs (ADR 0027 decision 3): the permitted list is a type,
    /// so a field that is not on the Draft — `role=admin` — is never read and
    /// cannot reach the model; and the Draft is applied whole, so an absent
    /// field is written, not skipped.
    ///
    /// ```swift
    /// func create(_ req: Request) async throws -> FormOutcome {
    ///     var post = Post()
    ///     post.apply(try req.form(Post.Draft.self))
    ///     …
    /// }
    /// ```
    ///
    /// The rules:
    ///
    /// - `application/x-www-form-urlencoded` is read on every route (any
    ///   `charset` parameter is ignored). `multipart/form-data` is read only
    ///   on a route declared with `acceptingUploads(upTo:)`, which has
    ///   already read it (ADR 0069 decisions 4 and 5); its text parts follow
    ///   every rule below, and a file part decodes only into an
    ///   ``UploadedFile`` field. Multipart on any other route, any other
    ///   type, a wildcard such as `*/*` or `multipart/*`, or no content type
    ///   is ``FormError/unsupportedContentType``, a 415.
    /// - A blank value is `nil` for an optional field only. A blank required
    ///   `String` stays `""`.
    /// - An absent `Bool` is `false`; for a repeated field the last value
    ///   wins, so the hidden `0` then the checkbox's `1` is `true`.
    /// - A `Date` is a `datetime-local` value, `2026-12-04T10:30` or
    ///   `2026-12-04T10:30:15`, read as UTC (ADR 0028 decision 5), or a
    ///   `date` value, `2026-12-04`, read as midnight UTC on that day (ADR
    ///   0058). A `Z`, an offset or a fraction of a second is refused.
    /// - Every string has `\r\n` turned into `\n` (ADR 0028 decision 7);
    ///   nothing else is trimmed or changed.
    /// - A `Decimal` must be a plain number, the whole value: `-12.50`, `.5`
    ///   and `1.5e2` read; `12abc`, `1,5` and a leading space are
    ///   ``FormError/invalid(field:)``.
    /// - An `ObjectID` field reads its 24-character hex form.
    /// - A missing required field is ``FormError/missing(field:)``, a value
    ///   that cannot be read as its type ``FormError/invalid(field:)``, and a
    ///   body that is not a readable form ``FormError/unreadable``: each a
    ///   400 thrown before the Draft exists, so no model is ever partly
    ///   applied.
    ///
    /// - A file part for a field that is not `UploadedFile`, or a text part
    ///   for one that is, is ``FormError/invalid(field:)``. An empty file
    ///   input is `nil` for `UploadedFile?` and
    ///   ``FormError/missing(field:)`` for a required `UploadedFile`. A
    ///   URL-encoded body has no files: the same `nil` or missing. A blank
    ///   text part sent for an `UploadedFile?` field, and an empty file
    ///   input sent for an optional field of any other type, are each `nil`,
    ///   as a blank value is; for a required field each is
    ///   ``FormError/invalid(field:)``.
    ///
    /// A field declared as an array reads the repeated `key[]` fields, one
    /// element each, in the order sent: `tags[]=a&tags[]=c` is `["a", "c"]`
    /// for `var tags: [String]`. When no `tags[]` is sent, a `[String]` is
    /// empty and a `[String]?` is `nil`. Apart from that the Draft is flat
    /// (ADR 0027 decision 3): a field is named `title`, not `post[title]`,
    /// and nested keys are not supported.
    ///
    /// Routes registered through `app.cumulus.routes(_:)` accept a POST,
    /// PATCH or PUT body of up to 1 MiB; an upload route accepts a multipart
    /// body up to its declared limit, file parts spooled to disk and text
    /// parts capped at 1 MiB together.
    public func form<T: Decodable>(_ type: T.Type) throws(FormError) -> T {
        if let multipartBody { return try FormDecoder.decode(type, from: multipartBody) }
        guard hasURLEncodedForm else { throw .unsupportedContentType }
        return try FormDecoder.decode(type, fromURLEncoded: body.string ?? "")
    }

    /// Whether the content type is exactly `application/x-www-form-urlencoded`,
    /// ignoring case and parameters such as `charset`. `req.form` and the
    /// `_method` override share it, so the two cannot drift.
    ///
    /// It compares the type and subtype itself: `HTTPMediaType`'s `==`
    /// treats `*` as a wildcard, so `*/*` and `application/*` would pass.
    var hasURLEncodedForm: Bool {
        guard let found = headers.contentType else { return false }
        let form = HTTPMediaType.urlEncodedForm
        return found.type.caseInsensitiveCompare(form.type) == .orderedSame
            && found.subType.caseInsensitiveCompare(form.subType) == .orderedSame
    }

    /// Whether the content type is exactly `multipart/form-data`, ignoring
    /// case and parameters; `multipart/*` and `*/*` are not. An upload
    /// route reads such a body; no other route does.
    var hasMultipartForm: Bool {
        guard let found = headers.contentType else { return false }
        let form = HTTPMediaType.formData
        return found.type.caseInsensitiveCompare(form.type) == .orderedSame
            && found.subType.caseInsensitiveCompare(form.subType) == .orderedSame
    }

    /// The content type's `boundary` parameter, its name matched without
    /// case (`HTTPMediaType.parameters` is case-sensitive), or `nil`. May be
    /// empty: the caller refuses that.
    var multipartBoundary: String? {
        guard let parameters = headers.contentType?.parameters else { return nil }
        return parameters.sorted { $0.key < $1.key }.first { $0.key.lowercased() == "boundary" }?.value
    }
}

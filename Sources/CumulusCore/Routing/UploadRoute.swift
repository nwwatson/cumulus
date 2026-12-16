import Vapor

extension Application.Cumulus {
    /// Where upload routes spool file parts while a request runs (ADR 0069
    /// decision 4): `storage/tmp/uploads/` under the working directory
    /// unless set. Read at each request. Not public:
    /// `app.cumulus.attachments.configure(root:)` repoints it to
    /// `<root>tmp/uploads/` (#437), so a stored upload is a rename on one
    /// filesystem; a test that sets it after `configure` gets `EXDEV` from
    /// that rename, as `AttachmentError.writeFailed`.
    package var uploadSpoolDirectory: String {
        get {
            application.storage[UploadSpoolDirectoryKey.self]
                ?? application.directory.workingDirectory + "storage/tmp/uploads/"
        }
        nonmutating set { application.storage[UploadSpoolDirectoryKey.self] = newValue }
    }
}

private struct UploadSpoolDirectoryKey: StorageKey {
    typealias Value = String
}

/// The handler wrap of a route declared with `acceptingUploads(upTo:)`,
/// registered with `body: .stream` (ADR 0069 decision 4). It reads the whole
/// body before anything else runs, so the form token, `_method`, the param,
/// the filters and the action all see the same parsed body:
///
/// 1. A `Content-Length` over the limit is a 413, the body unread.
/// 2. Exactly `multipart/form-data` (type and subtype without case, no
///    wildcard): a missing or empty `boundary` is ``FormError/unreadable``;
///    otherwise ``MultipartBody/read(_:boundary:limit:spoolDirectory:)``
///    reads it, file parts to the spool directory, and the result is
///    ``Request/multipartBody``.
/// 3. Any other body (URL-encoded, JSON, none) is collected as on a plain
///    route, `collectLimit` lowered to the route's limit if that is smaller
///    (ADR 0070: JSON on an upload route is collected like URL-encoded).
/// 4. The handler runs; the spool files are removed when it returns or
///    throws.
///
/// The body is read through `req.body`'s async sequence whatever state it
/// is in: a small body arrives already collected even on a `.stream` route.
enum UploadBody {
    static func reading(
        limit: Int, collectLimit: Int, then handler: @escaping RouteHandler.Handler
    ) -> RouteHandler.Handler {
        { req in
            if let declared = req.headers.first(name: .contentLength).flatMap({ Int($0) }), declared > limit {
                throw Abort(.payloadTooLarge)
            }
            guard req.hasMultipartForm else {
                _ = try await req.body.collect(max: min(collectLimit, limit)).get()
                return try await handler(req)
            }
            guard let boundary = req.multipartBoundary, !boundary.isEmpty else { throw FormError.unreadable }
            let body = try await MultipartBody.read(
                req.body, boundary: boundary, limit: limit,
                spoolDirectory: req.application.cumulus.uploadSpoolDirectory)
            req.multipartBody = body
            defer { body.removeSpoolFiles() }
            return try await handler(req)
        }
    }
}

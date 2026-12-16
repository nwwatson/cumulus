import Synchronization
import Vapor

/// Owns the `/uploads/` prefix (ADR 0069 decision 7) and never falls
/// through: every path under it is answered here, as `AssetMiddleware` owns
/// `/assets/`. It serves only `storage/public/`; nothing it parses can name
/// `storage/private/`.
///
/// Rails analogue: `ActiveStorage::Blobs::ProxyController` and
/// `Representations::ProxyController` behind `rails_blob_path`.
///
/// The raw request path, never percent-decoded, must be exactly
/// `/uploads/<32 hex>/<name>.<ext>`, `name` being `original` or a variant
/// spec and `ext` one of `jpg`, `png`, `gif`, `webp`; anything else is a 404
/// before any filesystem call. Only GET and HEAD are served. Then:
///
/// - `original.<ext>`: the stored original, or 404;
/// - a spec whose file is on disk: that file;
/// - a spec outside the registered variant set: 404;
/// - a registered spec not on disk: until #438 builds variants, the
///   original with `no-cache` in development and testing (logged once per
///   process), and a 503 anywhere else (ADR 0082 decision 12).
///
/// Every served file carries its type's `Content-Type`,
/// `X-Content-Type-Options: nosniff` and `Content-Disposition: inline`, and
/// `Cache-Control: public, max-age=31536000, immutable` outside development
/// and testing (`no-cache` there, revalidated with the ETag).
struct AttachmentMiddleware: AsyncMiddleware {
    /// Written as a literal: `HTTPHeaders.CacheControl.serialize()` orders
    /// its directives through dictionary iteration, which is not stable.
    static let immutable = "public, max-age=31536000, immutable"

    /// Whether the development fallback has been logged in this process.
    private static let loggedFallback = Atomic<Bool>(false)

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let path = request.url.path
        guard path.hasPrefix(DiskLayout.urlPrefix) else { return try await next.respond(to: request) }
        guard request.method == .GET || request.method == .HEAD,
            let configuration = request.application.cumulus.attachments.configuration,
            let served = DiskLayout.parse(path: path)
        else { return Response(status: .notFound) }
        let layout = configuration.layout
        let environment = request.application.environment
        let developing = environment == .development || environment == .testing
        let cacheControl = developing ? "no-cache" : Self.immutable

        switch served.name {
        case .original:
            let file = layout.publicOriginal(served.key, served.type)
            guard AttachmentStore.isRegularFile(file) else { return Response(status: .notFound) }
            return try await serve(file, as: served.type, cacheControl: cacheControl, on: request)

        case .variant(let transform):
            let file = layout.publicVariant(served.key, transform, served.type)
            if AttachmentStore.isRegularFile(file) {
                return try await serve(file, as: served.type, cacheControl: cacheControl, on: request)
            }
            guard configuration.transforms.contains(transform),
                let original = ImageType.allCases.first(where: {
                    AttachmentStore.isRegularFile(layout.publicOriginal(served.key, $0))
                }),
                transform.outputType(for: original) == served.type
            else { return Response(status: .notFound) }
            // #438 replaces this branch with the variant builder.
            guard developing else {
                request.logger.error(
                    "Variant \(transform.spec) of attachment \(served.key) is not built, and nothing builds variants yet (#438)"
                )
                return Response(status: .serviceUnavailable)
            }
            if !Self.loggedFallback.exchange(true, ordering: .relaxed) {
                request.logger.notice(
                    "Attachment variants are not built yet (#438); serving originals in their place, with no-cache"
                )
            }
            return try await serve(
                layout.publicOriginal(served.key, original), as: original, cacheControl: "no-cache",
                on: request)
        }
    }

    private func serve(_ file: String, as type: ImageType, cacheControl: String, on request: Request)
        async throws -> Response
    {
        let response = try await request.fileio.asyncStreamFile(at: file, mediaType: type.mediaType)
        response.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")
        response.headers.replaceOrAdd(name: .contentDisposition, value: "inline")
        response.headers.replaceOrAdd(name: .cacheControl, value: cacheControl)
        return response
    }
}

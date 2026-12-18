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
/// - a spec of a key with no original on disk: 404, whatever is on disk
///   for it. A variant never outlives its original: `purge` removes the
///   original first, so from then on no variant of it is served (ADR 0084,
///   amended 2026-12-17). This costs a variant hit up to four more `stat`
///   calls, one per image type;
/// - a spec whose file is on disk: that file;
/// - a spec outside the registered variant set: 404;
/// - a registered spec not on disk: built by ``VariantBuilder`` with `vips`
///   and then served (ADR 0069 decision 6, ADR 0084). A build past the
///   timeout is 503, and that variant is 503 without a new build for ten
///   minutes; so is a build that waited ten seconds for a build slot. Any
///   other failed build is logged with the key, the spec and vips' stderr
///   and answers the 500 page. Nothing is left on disk in any case, and the
///   next request tries again (except as above). A build whose original
///   was removed before or during it (a `purge`) is a 404;
/// - in development and testing with no working `vips` (checked once): the
///   original with `no-cache`, logged once per process. Elsewhere boot has
///   already refused a registered variant set without `vips`.
///
/// Every served file carries its type's `Content-Type`,
/// `X-Content-Type-Options: nosniff` and `Content-Disposition: inline`, and
/// `Cache-Control: public, max-age=31536000, immutable` outside development
/// and testing (`no-cache` there, revalidated with the ETag).
///
/// A served file is opened once and streamed from that descriptor
/// (``OpenedFile``; ADR 0084, amended 2026-12-17, #558): one removed before
/// it is opened, by a `purge` racing the request, is a 404 with nothing
/// logged, and one removed after is sent whole. `Range` is not honoured: a
/// ranged request gets the whole file with a 200.
struct AttachmentMiddleware: AsyncMiddleware {
    /// Written as a literal: `HTTPHeaders.CacheControl.serialize()` orders
    /// its directives through dictionary iteration, which is not stable.
    static let immutable = "public, max-age=31536000, immutable"

    /// Whether the no-vips fallback has been logged in this process.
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
            return try serve(file, as: served.type, cacheControl: cacheControl, on: request)

        case .variant(let transform):
            // The serving guarantee: no variant without its original, so a
            // purged image stops being served the moment its original is
            // unlinked, whatever a racing build or a crash left on disk.
            guard
                let original = ImageType.allCases.first(where: {
                    AttachmentStore.isRegularFile(layout.publicOriginal(served.key, $0))
                })
            else { return Response(status: .notFound) }
            let file = layout.publicVariant(served.key, transform, served.type)
            if let opened = try OpenedFile.open(file) {
                return respond(with: opened, as: served.type, cacheControl: cacheControl, on: request)
            }
            guard configuration.transforms.contains(transform),
                transform.outputType(for: original) == served.type
            else { return Response(status: .notFound) }
            let builder = configuration.builder
            if developing, await !builder.isAvailable() {
                if !Self.loggedFallback.exchange(true, ordering: .relaxed) {
                    request.logger.notice(
                        "vips was not found on PATH or did not run, so attachment variants are not built; serving originals in their place, with no-cache. Install it with brew install vips (macOS) or apt-get install libvips-tools"
                    )
                }
                return try serve(
                    layout.publicOriginal(served.key, original), as: original, cacheControl: "no-cache",
                    on: request)
            }
            do {
                try await builder.build(transform, key: served.key, original: original)
            } catch .timedOut {
                request.logger.error(
                    "Variant \(transform.spec) of attachment \(served.key) was not built: vips ran past \(builder.settings.timeout) and was killed; it is not tried again for \(builder.settings.retryAfterTimeout)"
                )
                return Response(status: .serviceUnavailable)
            } catch .slotWaitTimedOut {
                request.logger.warning(
                    "Variant \(transform.spec) of attachment \(served.key) was not built: no build slot came free within \(builder.settings.slotWait) (\(builder.settings.concurrency) run at once)"
                )
                return Response(status: .serviceUnavailable)
            } catch .timedOutRecently {
                request.logger.debug(
                    "Variant \(transform.spec) of attachment \(served.key) was not built: vips timed out on it within the last \(builder.settings.retryAfterTimeout)"
                )
                return Response(status: .serviceUnavailable)
            } catch .originalRemoved {
                request.logger.debug(
                    "Variant \(transform.spec) of attachment \(served.key) was not built: its original was removed"
                )
                return Response(status: .notFound)
            } catch {
                request.logger.error(
                    "Variant \(transform.spec) of attachment \(served.key) was not built: \(error)")
                throw error
            }
            return try serve(file, as: served.type, cacheControl: cacheControl, on: request)
        }
    }

    /// `file` opened once and streamed, or a 404 when it is not there when
    /// opened (a `purge` that won the race), with nothing logged. Every path
    /// that requires its file answers through here.
    private func serve(_ file: String, as type: ImageType, cacheControl: String, on request: Request)
        throws(OpenedFileError) -> Response
    {
        guard let opened = try OpenedFile.open(file) else { return Response(status: .notFound) }
        return respond(with: opened, as: type, cacheControl: cacheControl, on: request)
    }

    /// `opened`'s response with the headers every served file carries.
    private func respond(
        with opened: OpenedFile, as type: ImageType, cacheControl: String, on request: Request
    )
        -> Response
    {
        let response = opened.response(mediaType: type.mediaType, on: request)
        response.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")
        response.headers.replaceOrAdd(name: .contentDisposition, value: "inline")
        response.headers.replaceOrAdd(name: .cacheControl, value: cacheControl)
        return response
    }
}

import Foundation
import Vapor

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// Disk storage for attachments (ADR 0069 decisions 2, 7, 8 and 9; ADR 0082
/// decisions 1, 2 and 7): `req.attachments` in an action,
/// `app.cumulus.attachments` in `configure` and in a job.
///
/// Rails analogue: `ActiveStorage::Blob` with the Disk service, and
/// `ActiveStorage::Blob.create_and_upload!`. Where it differs: there is one
/// service, Disk, and no `blobs` collection; a public file is sniffed and
/// must be a raster image; a private file has a type of its own
/// (``PrivateAttachment``) and no URL; and attaching to a model is the
/// explicit `attach(_:to:of:on:save:)` call (CumulusData), not a callback.
///
/// ```swift
/// // configure.swift
/// try app.cumulus.attachments.configure(
///     root: app.directory.workingDirectory + "storage/", variants: ImageVariant.self)
///
/// // an API action
/// let image = try await req.attachments.store(upload, accepting: .images)
///
/// // a job
/// export.file = try await job.application.cumulus.attachments.storePrivate(
///     data, filename: "export.zip", contentType: .zip)
/// ```
///
/// Every failed directory create, write or rename removes what the call
/// made and throws ``AttachmentError/writeFailed(path:reason:)``: no
/// partial file is ever under `public/` or `private/`. Directories are made
/// mode `0700` and files `0600`. The file calls are direct POSIX calls on
/// the calling task, as the multipart reader's are: storing a large `Data`
/// blocks one thread for the write, and ``read(_:)`` blocks one for the
/// read.
public struct AttachmentStore: Sendable {
    /// The application whose storage this is.
    public let application: Application

    /// The request `download` and `serve` stream through; `nil` for
    /// `app.cumulus.attachments`.
    package let request: Request?

    package init(application: Application, request: Request?) {
        self.application = application
        self.request = request
    }

    // MARK: Configuration

    /// Points storage at `root`, an absolute directory (Rails' Disk service
    /// `root:`), with no variants registered.
    ///
    /// See ``configure(root:variants:)``.
    public func configure(root: String) throws {
        try configure(root: root, transforms: [])
    }

    /// Points storage at `root`, an absolute directory, and registers
    /// `variants`, the only image sizes `/uploads/` will serve.
    ///
    /// Rails analogue: `config.active_storage.service = :local` with
    /// `root: Rails.root.join("storage")` in `storage.yml`. Call it in
    /// `configure`, before `FileMiddleware` and before `routes(_:)`:
    ///
    /// ```swift
    /// try app.cumulus.attachments.configure(
    ///     root: app.directory.workingDirectory + "storage/", variants: ImageVariant.self)
    /// app.middleware.use(FileMiddleware(publicDirectory: …))
    /// ```
    ///
    /// It mounts the `/uploads/` middleware and the boot check once, and
    /// moves the upload spool to `<root>tmp/uploads/`, so a stored upload is
    /// a rename on one filesystem. It creates nothing: `store` makes what it
    /// needs, and outside development and testing the boot check makes the
    /// root's directories and refuses to boot when it cannot write there
    /// (``AttachmentError/rootNotWritable(root:reason:)``). A second call
    /// replaces the root and the variant set. Throws
    /// ``AttachmentError/rootNotAbsolute(root:)`` for a relative root.
    ///
    /// A registered variant is built on its first request by running the
    /// `vips` command-line tool (libvips) as a child process, at most two at
    /// once, each killed after 30 seconds (ADR 0069 decisions 1 and 6, ADR
    /// 0084); Rails' `variant(...).processed` on first view, without
    /// ruby-vips in the server. Install it in the runtime image
    /// (`apt-get install --no-install-recommends libvips-tools`) and with
    /// `brew install vips` on macOS. Outside development and testing, boot
    /// is refused without it when `variants` has a case
    /// (``AttachmentError/vipsUnavailable(reason:environment:)``); in
    /// development and testing a variant URL serves the original with
    /// `no-cache` instead.
    public func configure<V: AttachmentVariant>(root: String, variants: V.Type) throws {
        try configure(root: root, transforms: Set(V.allCases.map(\.transform)))
    }

    private func configure(root: String, transforms: Set<ImageTransform>) throws {
        guard root.hasPrefix("/") else { throw AttachmentError.rootNotAbsolute(root: root) }
        let layout = DiskLayout(root: root.hasSuffix("/") ? root : root + "/")
        application.storage[AttachmentConfigurationKey.self] = AttachmentConfiguration(
            layout: layout, transforms: transforms,
            builder: VariantBuilder(layout: layout, settings: .standard))
        application.cumulus.uploadSpoolDirectory = layout.spoolDirectory
        if application.storage[AttachmentMiddlewareInstalledKey.self] != true {
            application.storage[AttachmentMiddlewareInstalledKey.self] = true
            application.middleware.use(AttachmentMiddleware())
        }
        AttachmentBootHandler.installOnce(on: application)
    }

    /// The configured layout and variant set, or `nil` before `configure`.
    var configuration: AttachmentConfiguration? {
        application.storage[AttachmentConfigurationKey.self]
    }

    /// Replaces the variant builder with one that runs `vips` as `settings`
    /// say: the framework's own tests point it at a fake or at nothing.
    /// Call it after `configure` and before the first request. Throws
    /// ``AttachmentError/notConfigured`` before `configure`.
    package func useVariantBuilder(_ settings: VariantBuilderSettings) throws {
        guard var configuration else { throw AttachmentError.notConfigured }
        configuration.builder = VariantBuilder(layout: configuration.layout, settings: settings)
        application.storage[AttachmentConfigurationKey.self] = configuration
    }

    private func layout() throws -> DiskLayout {
        guard let configuration else { throw AttachmentError.notConfigured }
        return configuration.layout
    }

    // MARK: Storing

    /// Stores an uploaded file as a public image, moving its spool file into
    /// place, or throws ``AttachmentRefused`` and stores nothing.
    ///
    /// Rails analogue: `ActiveStorage::Blob.create_and_upload!(io:
    /// upload)`. The type is sniffed from the bytes (``AcceptedTypes/images``):
    /// the client's filename and declared type play no part, and more than
    /// 40 megapixels is refused before anything is written. A model field is
    /// usually set through `attach(_:to:of:on:save:)` instead, which turns a
    /// refusal into a field error.
    public func store(_ file: UploadedFile, accepting: AcceptedTypes) async throws -> Attachment {
        let layout = try layout()
        let sniffed = try ImageSniffer.sniff(atPath: file.spoolPath)
        return try place(spool: file.spoolPath, filename: file.filename, sniffed: sniffed, in: layout)
    }

    /// Stores `bytes` as a public image, or throws ``AttachmentRefused`` and
    /// stores nothing; for bytes that did not come from a form (the API's
    /// base64 body, a job, a seed). No `Request` is needed.
    ///
    /// Rails analogue: `ActiveStorage::Blob.create_and_upload!(io:
    /// StringIO.new(bytes), filename:)`. `filename` is for display only.
    public func store(_ bytes: Data, filename: String, accepting: AcceptedTypes) async throws -> Attachment {
        let layout = try layout()
        let spool = try write(bytes, into: layout)
        do {
            let sniffed = try ImageSniffer.sniff(atPath: spool)
            return try place(
                spool: spool, filename: UploadedFile.displayName(filename), sniffed: sniffed, in: layout)
        } catch {
            unlink(spool)
            throw error
        }
    }

    /// Stores `bytes` as a private file with the type the app names, never
    /// sniffed. It has no URL: it is sent only through ``download(_:)`` or
    /// ``serve(_:)``, which trusts the type named here. No `Request` is
    /// needed.
    ///
    /// Rails analogue: `export.file.attach(io:, filename:, content_type:)`
    /// on a blob only `send_blob_stream` ever serves.
    public func storePrivate(_ bytes: Data, filename: String, contentType: HTTPMediaType) async throws
        -> PrivateAttachment
    {
        let layout = try layout()
        let spool = try write(bytes, into: layout)
        do {
            return try placePrivate(
                spool: spool, filename: UploadedFile.displayName(filename), contentType: contentType,
                in: layout)
        } catch {
            unlink(spool)
            throw error
        }
    }

    /// Stores an uploaded file of any type as a private file, moving its
    /// spool file into place, so a long video is never read into memory
    /// (ADR 0092 decision 1).
    ///
    /// Rails analogue: `ActiveStorage::Blob.create_and_upload!(io:
    /// upload)`. The content type is the ``InlineType`` whose signature the
    /// bytes carry, else `application/octet-stream`: the client's declared
    /// type and the filename's extension play no part. Nothing is refused
    /// for its type, because ``serve(_:)`` shows only an ``InlineType`` and
    /// downloads everything else.
    ///
    /// ```swift
    /// let file = try await req.attachments.storePrivate(upload)
    /// ```
    public func storePrivate(_ file: UploadedFile) async throws -> PrivateAttachment {
        let layout = try layout()
        let type = try InlineType.sniff(atPath: file.spoolPath)
        return try placePrivate(
            spool: file.spoolPath, filename: file.filename, contentType: type?.contentType ?? .binary,
            in: layout)
    }

    /// Stores the file at `path`, which must be under the root's
    /// `tmp/uploads/`, as a private file by renaming it into place: what
    /// ``storePrivate(_:filename:contentType:)`` does after writing its
    /// bytes, without holding them. For the framework's own large-file
    /// tests.
    package func storePrivate(movingFileAt path: String, filename: String, contentType: HTTPMediaType) throws
        -> PrivateAttachment
    {
        try placePrivate(spool: path, filename: filename, contentType: contentType, in: try layout())
    }

    // MARK: Reading

    /// Whether `attachment`'s original is in public storage: false for a
    /// key nothing was stored under, for a private file's key, and before
    /// `configure`. Rails analogue: `blob.service.exist?(blob.key)`. A
    /// rich-text body checks a rebuilt attachment with this before it
    /// renders the image (ADR 0075).
    public func exists(_ attachment: Attachment) async -> Bool {
        guard let configuration else { return false }
        return Self.isRegularFile(configuration.layout.publicOriginal(attachment.key, attachment.contentType))
    }

    /// The bytes of `attachment`'s public original, or `nil` when it is not
    /// on disk (ADR 0091): a key nothing was stored under, a purged key, a
    /// private file's key, or a `contentType` that is not the stored one.
    /// In each of those cases ``exists(_:)`` is `false` too, but the reverse
    /// does not hold: anything at the path that is not a regular file (a
    /// directory, a FIFO) throws rather than reading as `nil`, because only
    /// something writing under the root by hand can put it there. A variant
    /// is never read. No `Request` is
    /// needed, so a job reads through `app.cumulus.attachments`.
    ///
    /// Rails analogue: `blob.download` with no block. Where it differs: a
    /// missing file is `nil`, not `ActiveStorage::FileNotFoundError`, and
    /// the whole file is read into memory. Throws
    /// ``AttachmentError/notConfigured`` before `configure`, and
    /// ``AttachmentError/readFailed(path:reason:)`` for any other failure.
    ///
    /// ```swift
    /// guard let bytes = try await job.application.cumulus.attachments.read(image) else {
    ///     job.logger.warning("Skipping missing file for attachment \(image.key)")
    ///     continue
    /// }
    /// ```
    public func read(_ attachment: Attachment) async throws -> Data? {
        let path = try layout().publicOriginal(attachment.key, attachment.contentType)
        let descriptor = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else {
            let code = errno
            if code == ENOENT || code == ENOTDIR { return nil }
            throw AttachmentError.readFailed(path: path, reason: String(cString: strerror(code)))
        }
        // `O_NONBLOCK` keeps the open from waiting on a FIFO's writer; the
        // `fstat` below then refuses it. A regular file ignores the flag.
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            throw AttachmentError.readFailed(path: path, reason: String(cString: strerror(errno)))
        }
        guard (status.st_mode & S_IFMT) == S_IFREG else {
            throw AttachmentError.readFailed(path: path, reason: "not a regular file")
        }
        do {
            return try handle.readToEnd() ?? Data()
        } catch {
            throw AttachmentError.readFailed(path: path, reason: "\(error)")
        }
    }

    /// Streams a private file to the browser as a download, without reading
    /// it into memory: its stored type, `X-Content-Type-Options: nosniff`,
    /// `Content-Disposition: attachment; filename="…"` and
    /// `Cache-Control: private, no-store`.
    ///
    /// Rails analogue: `send_blob_stream(file, disposition: :attachment)`.
    /// The route's filters are the only gate, as `require_admin` is in
    /// Rails. The filename is cut to 64 characters of ASCII letters, digits
    /// and `. _ - + @`, every other character `_`, `download` when empty; a
    /// short extension survives the cut. One byte `Range` is answered with a
    /// 206, so an interrupted download can resume (ADR 0092 decision 4).
    /// A file not on disk is a 404, and one purged once this has returned is
    /// still sent whole. Throws
    /// ``AttachmentError/downloadOutsideRequest`` on
    /// `app.cumulus.attachments`.
    public func download(_ file: PrivateAttachment) async throws -> Response {
        try sendPrivate(
            file, as: file.contentType, disposition: "attachment", cacheControl: "private, no-store")
    }

    /// Sends a private file for the browser to show, when its type is an
    /// ``InlineType``: video and audio play and seek, and a PDF opens in the
    /// browser's viewer. Any other file is sent exactly as ``download(_:)``
    /// sends it, so an uploaded page, SVG or script never runs on the site
    /// (ADR 0092 decision 3).
    ///
    /// Rails analogue: `send_blob_stream(file, disposition: :inline)`, which
    /// also falls back to a download by type. A shown file carries its
    /// ``InlineType``'s own content type, `X-Content-Type-Options: nosniff`,
    /// `Content-Disposition: inline; filename="…"` and `Cache-Control:
    /// private, no-cache` with an ETag, and answers one byte `Range` with a
    /// 206, which Safari needs to play at all. The type is the stored one:
    /// read from the bytes for an upload, but trusted as the app named it
    /// for ``storePrivate(_:filename:contentType:)``. The route's filters are the
    /// only gate. A file not on disk is a 404. Throws
    /// ``AttachmentError/downloadOutsideRequest`` on
    /// `app.cumulus.attachments`.
    ///
    /// ```swift
    /// func show(_ req: Request, id: ObjectID) async throws -> Response {
    ///     try await req.attachments.serve(find(id, on: req).file)
    /// }
    /// ```
    public func serve(_ file: PrivateAttachment) async throws -> Response {
        guard let type = file.inlineType else { return try await download(file) }
        return try sendPrivate(
            file, as: type.contentType, disposition: "inline", cacheControl: "private, no-cache")
    }

    /// `file` opened once and streamed from that descriptor, with byte
    /// ranges, or a 404 when it is not there when opened. The open is the
    /// check, so a `purge` cannot come between the two (#580).
    private func sendPrivate(
        _ file: PrivateAttachment, as mediaType: HTTPMediaType, disposition: String, cacheControl: String
    ) throws -> Response {
        guard let request else { throw AttachmentError.downloadOutsideRequest }
        guard let opened = try OpenedFile.open(try layout().privateOriginal(file.key)) else {
            throw Abort(.notFound)
        }
        let response = opened.response(mediaType: mediaType, acceptingRanges: true, on: request)
        response.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")
        response.headers.replaceOrAdd(
            name: .contentDisposition,
            value: "\(disposition); filename=\"\(Self.headerFilename(file.filename))\"")
        response.headers.replaceOrAdd(name: .cacheControl, value: cacheControl)
        return response
    }

    /// ADR 0045 decision 1's character rule: ASCII letters, digits and
    /// `. _ - + @` kept, every other scalar `_`, cut to 64 characters,
    /// `download` when empty. A name over 64 that ends in a `.` and 1 to 10
    /// ASCII letters or digits is cut before that extension instead of
    /// after it (ADR 0092 decision 5).
    static func headerFilename(_ filename: String) -> String {
        let scalars = filename.unicodeScalars
        var kept = String.UnicodeScalarView(scalars.prefix(64))
        if scalars.count > 64, let dot = scalars.lastIndex(of: ".") {
            let suffix = scalars[scalars.index(after: dot)...]
            let isExtension =
                (1...10).contains(suffix.count)
                && suffix.allSatisfy { $0.isASCII && $0.properties.isAlphabetic || ("0"..."9").contains($0) }
            if isExtension {
                kept = String.UnicodeScalarView(scalars.prefix(64 - suffix.count - 1))
                kept.append(contentsOf: scalars[dot...])
            }
        }
        var name = String.UnicodeScalarView()
        for scalar in kept {
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9", ".", "_", "-", "+", "@": name.append(scalar)
            default: name.append("_")
            }
        }
        return name.isEmpty ? "download" : String(name)
    }

    // MARK: Purging

    /// Removes a public image and every variant of it; `nil` does nothing.
    ///
    /// Rails analogue: `purge_later`, done inline: removing one directory is
    /// a few `unlink`s. A failure is logged at `warning`, never thrown: the
    /// document is already saved, and a leftover directory is an orphan,
    /// not corruption. Call it after `delete(on:)` reports a removal.
    ///
    /// The original goes first, so no variant of it is served from then on,
    /// even one a build in progress renames in afterwards.
    public func purge(_ attachment: Attachment?) async {
        guard let attachment, let configuration else { return }
        removePublic(attachment.key, in: configuration.layout)
    }

    /// Removes a private file; `nil` does nothing. See ``purge(_:)-(Attachment?)``.
    public func purge(_ attachment: PrivateAttachment?) async {
        guard let attachment, let configuration else { return }
        remove(configuration.layout.privateDirectory(for: attachment.key))
    }

    /// Unlinks the key's original, then empties its directory and removes
    /// it (ADR 0084, amended 2026-12-17).
    ///
    /// Original first: the middleware's rule (no variant without its
    /// original) turns on it, and the builder's look after its rename relies
    /// on this listing being later than the unlink. Every type's original,
    /// not only `contentType`'s: a rebuilt `Attachment` may carry a wrong
    /// type. Not `FileManager.removeItem`: a builder taking its variant
    /// back out can unlink a name this pass has listed, and `ENOENT` must be
    /// nothing here. `rmdir` failing with `ENOTEMPTY` (a variant renamed in
    /// during the pass) gets one more pass.
    private func removePublic(_ key: AttachmentKey, in layout: DiskLayout) {
        let directory = layout.publicDirectory(for: key)
        for type in ImageType.allCases {
            let original = layout.publicOriginal(key, type)
            guard unlink(original) != 0 else { continue }
            let code = errno
            if code != ENOENT {
                logger.warning(
                    "An attachment original could not be removed: \(original) (\(String(cString: strerror(code))))"
                )
            }
        }
        for pass in 1...2 {
            let names: [String]
            do {
                names = try FileManager.default.contentsOfDirectory(atPath: directory)
            } catch {
                // Gone already (a second purge, or a builder's `rmdir`) is nothing to do.
                if FileManager.default.fileExists(atPath: directory) {
                    logger.warning("An attachment directory could not be removed: \(directory) (\(error))")
                }
                return
            }
            for name in names {
                unlink(directory + name)
            }
            if rmdir(directory) == 0 { return }
            let code = errno
            if code == ENOENT { return }
            if code != ENOTEMPTY || pass == 2 {
                logger.warning(
                    "An attachment directory could not be removed: \(directory) (\(String(cString: strerror(code))))"
                )
                return
            }
        }
    }

    private func remove(_ directory: String) {
        guard FileManager.default.fileExists(atPath: directory) else { return }
        do {
            try FileManager.default.removeItem(atPath: directory)
        } catch {
            logger.warning("An attachment directory could not be removed: \(directory) (\(error))")
        }
    }

    private var logger: Logger { request?.logger ?? application.logger }

    // MARK: Disk

    /// Moves a sniffed spool file to `public/…/<key>/original.<ext>`.
    private func place(spool: String, filename: String, sniffed: ImageSniffer.Sniffed, in layout: DiskLayout)
        throws -> Attachment
    {
        let key = AttachmentKey.random()
        let directory = layout.publicDirectory(for: key)
        let destination = layout.publicOriginal(key, sniffed.type)
        let byteSize = try Self.move(spool, to: destination, making: directory)
        return Attachment(key: key, filename: filename, contentType: sniffed.type, byteSize: byteSize)
    }

    /// Moves a spool file to `private/…/<key>/original`.
    private func placePrivate(
        spool: String, filename: String, contentType: HTTPMediaType, in layout: DiskLayout
    )
        throws -> PrivateAttachment
    {
        let key = AttachmentKey.random()
        let byteSize = try Self.move(
            spool, to: layout.privateOriginal(key), making: layout.privateDirectory(for: key))
        return PrivateAttachment(key: key, filename: filename, contentType: contentType, byteSize: byteSize)
    }

    /// Makes `directory` (a new key's, so it does not exist yet) with its
    /// missing parents, renames `spool` into it as `destination`, and
    /// returns the file's size. On a failure the key's directory is removed
    /// and ``AttachmentError/writeFailed(path:reason:)`` thrown; the shard
    /// directories stay, as `purge` leaves them.
    private static func move(_ spool: String, to destination: String, making directory: String) throws -> Int
    {
        try makeDirectories(directory)
        guard rename(spool, destination) == 0 else {
            let reason = String(cString: strerror(errno))
            rmdir(directory)
            throw AttachmentError.writeFailed(path: destination, reason: reason)
        }
        var status = stat()
        guard stat(destination, &status) == 0 else {
            let reason = String(cString: strerror(errno))
            try? FileManager.default.removeItem(atPath: directory)
            throw AttachmentError.writeFailed(path: destination, reason: reason)
        }
        return Int(status.st_size)
    }

    /// Writes `bytes` to a new random file in the spool, created exclusively
    /// with mode `0600`, and returns its path.
    private func write(_ bytes: Data, into layout: DiskLayout) throws -> String {
        try Self.makeDirectories(layout.spoolDirectory)
        let path = layout.spoolDirectory + AttachmentKey.random().description
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw AttachmentError.writeFailed(path: path, reason: String(cString: strerror(errno)))
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        do {
            try handle.write(contentsOf: bytes)
            try handle.close()
        } catch {
            try? handle.close()
            unlink(path)
            throw AttachmentError.writeFailed(path: path, reason: "\(error)")
        }
        return path
    }

    /// `mkdir -p` with mode `0700`: every missing directory of the absolute
    /// `directory`, the root's own missing parents included. An existing
    /// directory is fine; anything else (a regular file in the way, a
    /// read-only mount) is ``AttachmentError/writeFailed(path:reason:)``.
    static func makeDirectories(_ directory: String) throws {
        var path = ""
        for component in directory.split(separator: "/", omittingEmptySubsequences: true) {
            path += "/" + component
            if mkdir(path, 0o700) == 0 { continue }
            let code = errno
            var status = stat()
            if code == EEXIST, stat(path, &status) == 0, (status.st_mode & S_IFMT) == S_IFDIR { continue }
            throw AttachmentError.writeFailed(path: path, reason: String(cString: strerror(code)))
        }
    }

    /// Whether `path` is a regular file (not a directory, not missing).
    static func isRegularFile(_ path: String) -> Bool {
        var status = stat()
        return stat(path, &status) == 0 && (status.st_mode & S_IFMT) == S_IFREG
    }
}

/// What `configure` recorded.
struct AttachmentConfiguration: Sendable {
    var layout: DiskLayout
    /// The registered variant transforms.
    var transforms: Set<ImageTransform>
    /// Builds the registered variants not yet on disk.
    var builder: VariantBuilder
}

private struct AttachmentConfigurationKey: StorageKey {
    typealias Value = AttachmentConfiguration
}

private struct AttachmentMiddlewareInstalledKey: StorageKey {
    typealias Value = Bool
}

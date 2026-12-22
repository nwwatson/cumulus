/// A storage failure or a refused storage configuration (ADR 0082
/// decision 6). Not an `AbortError`: a request that hits one answers the
/// 500 page, and no document refers to a file that was never written.
///
/// Rails analogue: the `Errno` errors the Disk service raises, and
/// `ActiveStorage::Error` for a missing service. Where it differs: the
/// failures are typed, and an unwritable root outside development and
/// testing refuses to boot instead of failing the first upload (ADR 0042
/// decision 4's pattern), and so does a registered variant set with no
/// `vips` to build it. Each description names the setting and the fix.
public enum AttachmentError: Error, Sendable, Equatable, CustomStringConvertible {
    /// `store`, `storePrivate`, `read` or `download` was used before
    /// `app.cumulus.attachments.configure(root:)`.
    case notConfigured
    /// The root given to `configure` is not an absolute path.
    case rootNotAbsolute(root: String)
    /// At boot, outside development and testing: the root's directories
    /// could not be created, or a probe file could not be written in it.
    case rootNotWritable(root: String, reason: String)
    /// At boot, outside development and testing: a route accepts uploads,
    /// and storage was never configured.
    case uploadRouteWithoutStorage(method: String, path: String, environment: String)
    /// A directory create, a write or a rename failed while storing: a
    /// read-only or missing root, or a full disk. What the call made is
    /// removed.
    case writeFailed(path: String, reason: String)
    /// `read` could not read a public original that is there: an open or
    /// read error other than "no such file", or an original that is not a
    /// regular file (ADR 0091).
    case readFailed(path: String, reason: String)
    /// `download` or `serve` was called on `app.cumulus.attachments`, which has no
    /// request to stream through; call it on `req.attachments`.
    case downloadOutsideRequest
    /// At boot, outside development and testing: a variant set is
    /// registered, and `vips --version` does not run (ADR 0069 decision 6,
    /// ADR 0084 decision G1). `reason` says what happened: not found on
    /// `PATH`, a non-zero exit, or no answer in time.
    case vipsUnavailable(reason: String, environment: String)

    public var description: String {
        switch self {
        case .notConfigured:
            "Attachment storage is not configured. In configure, before app.cumulus.routes(_:), add: "
                + "try app.cumulus.attachments.configure(root: app.directory.workingDirectory + \"storage/\")."
        case .rootNotAbsolute(let root):
            "The attachment root \"\(root)\" is not an absolute path. Pass an absolute path to "
                + "app.cumulus.attachments.configure(root:), such as app.directory.workingDirectory + \"storage/\"."
        case .rootNotWritable(let root, let reason):
            "The attachment root \(root) is not writable (\(reason)). Mount a volume the app's user can "
                + "write at that path, or pass a writable root to app.cumulus.attachments.configure(root:)."
        case .uploadRouteWithoutStorage(let method, let path, let environment):
            "\(method) \(path) accepts uploads, but attachment storage is not configured; the \(environment) "
                + "environment needs it. In configure, before app.cumulus.routes(_:), add: "
                + "try app.cumulus.attachments.configure(root: app.directory.workingDirectory + \"storage/\")."
        case .writeFailed(let path, let reason):
            "An attachment could not be written at \(path) (\(reason)). Check that the attachment root "
                + "exists, is writable by the app's user, and has free space."
        case .readFailed(let path, let reason):
            "An attachment could not be read at \(path) (\(reason)). Check that the attachment root is "
                + "readable by the app's user and that nothing but the store writes under it."
        case .downloadOutsideRequest:
            "download(_:) and serve(_:) stream through a request: call them on req.attachments, not app.cumulus.attachments."
        case .vipsUnavailable(let reason, let environment):
            "Image variants are registered, but vips cannot run (\(reason)); the \(environment) environment "
                + "builds variants with it. Install libvips-tools in the runtime image (apt-get install "
                + "--no-install-recommends libvips-tools; brew install vips on macOS), or register no variant "
                + "set in app.cumulus.attachments.configure(root:variants:)."
        }
    }
}

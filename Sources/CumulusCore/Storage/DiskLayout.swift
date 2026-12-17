/// Where everything lives under the attachment root (ADR 0069 decision 2):
///
/// | What | Path under the root |
/// |---|---|
/// | a public original | `public/<k0k1>/<k2k3>/<key>/original.<ext>` |
/// | its variants | `public/<k0k1>/<k2k3>/<key>/<spec>.<ext>` |
/// | a private original | `private/<k0k1>/<k2k3>/<key>/original` |
/// | the upload spool | `tmp/uploads/<random>` |
/// | a variant being built | `tmp/variants/<key>.<spec>.<16 hex>.<ext>` and `….log` |
///
/// Every path is built from an ``AttachmentKey``, a spec ``ImageTransform``
/// rendered, and an ``ImageType``'s extension: never from a string a client
/// sent. A private original has no extension, since nothing the client sent
/// names its type.
struct DiskLayout: Sendable, Equatable {
    /// The URL prefix the middleware owns.
    static let urlPrefix = "/uploads/"

    /// The absolute root, ending in `/`.
    let root: String

    var publicDirectory: String { root + "public/" }
    var privateDirectory: String { root + "private/" }
    var spoolDirectory: String { root + "tmp/uploads/" }
    /// `tmp/variants/`: where variants are built (ADR 0084 decision G7,
    /// amended 2026-12-17). On the root's filesystem, as the spool is, so a
    /// built variant is moved into place by one `rename`.
    var variantScratchDirectory: String { root + "tmp/variants/" }

    /// `public/<k0k1>/<k2k3>/<key>/`.
    func publicDirectory(for key: AttachmentKey) -> String {
        Self.sharded(publicDirectory, key)
    }

    /// `private/<k0k1>/<k2k3>/<key>/`.
    func privateDirectory(for key: AttachmentKey) -> String {
        Self.sharded(privateDirectory, key)
    }

    /// `public/…/<key>/original.<ext>`.
    func publicOriginal(_ key: AttachmentKey, _ type: ImageType) -> String {
        publicDirectory(for: key) + "original." + type.fileExtension
    }

    /// `public/…/<key>/<spec>.<ext>`.
    func publicVariant(_ key: AttachmentKey, _ transform: ImageTransform, _ type: ImageType) -> String {
        publicDirectory(for: key) + transform.spec + "." + type.fileExtension
    }

    /// `tmp/variants/<key>.<spec>.<token>.<ext>`: where vips writes a
    /// variant before it is renamed into place (ADR 0084 decision G7,
    /// amended 2026-12-17). Never in the key's directory, so nothing appears
    /// there during a build but the finished variant. The extension, last,
    /// picks vips' saver.
    func variantScratch(_ key: AttachmentKey, _ transform: ImageTransform, _ type: ImageType, token: String)
        -> String
    {
        variantScratchDirectory + key.description + "." + transform.spec + "." + token + "."
            + type.fileExtension
    }

    /// `tmp/variants/<key>.<spec>.<token>.log`: the child's stderr.
    func variantScratchLog(_ key: AttachmentKey, _ transform: ImageTransform, token: String) -> String {
        variantScratchDirectory + key.description + "." + transform.spec + "." + token + ".log"
    }

    /// `tmp/`: the child's `TMPDIR`.
    var temporaryDirectory: String { root + "tmp/" }

    /// `private/…/<key>/original`.
    func privateOriginal(_ key: AttachmentKey) -> String {
        privateDirectory(for: key) + "original"
    }

    private static func sharded(_ base: String, _ key: AttachmentKey) -> String {
        let (first, second) = key.shards
        return "\(base)\(first)/\(second)/\(key)/"
    }

    /// What a `/uploads/` URL names.
    struct ServedPath: Equatable {
        enum Name: Equatable {
            case original
            case variant(ImageTransform)
        }

        var key: AttachmentKey
        var name: Name
        var type: ImageType
    }

    /// The raw, undecoded request path parsed strictly as
    /// `/uploads/<32 hex>/<name>.<ext>`, `name` being `original` or a spec
    /// and `ext` one of the four; `nil` for anything else, a `%`, a `.`
    /// segment, a doubled or trailing `/` and upper-case hex included.
    static func parse(path: String) -> ServedPath? {
        guard path.hasPrefix(urlPrefix) else { return nil }
        let rest = path.utf8.dropFirst(urlPrefix.utf8.count)
        let segments = rest.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
        guard segments.count == 2, let keyText = String(segments[0]), let key = AttachmentKey(keyText),
            let file = String(segments[1])
        else { return nil }
        let pieces = file.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 2, let type = ImageType(fileExtension: pieces[1]) else { return nil }
        if pieces[0] == "original" {
            return ServedPath(key: key, name: .original, type: type)
        }
        guard let transform = ImageTransform(spec: pieces[0]) else { return nil }
        return ServedPath(key: key, name: .variant(transform), type: type)
    }
}

/// Content fingerprinting for the asset pipeline.
///
/// Rails analogue: Propshaft's digest (SHA-1 there). Cumulus uses FNV-1a 64
/// on purpose — ADR 0011 decision 2: the digest is a cache-buster, not a
/// security bound; no security property depends on it, and it keeps
/// `CumulusAssets` free of any crypto dependency. The output is pinned by
/// test vectors so a served URL is the same on every platform.
public enum AssetDigest {
    /// The FNV-1a 64 hash of `bytes` as exactly 16 lowercase hex characters.
    public static func fingerprint(_ bytes: [UInt8]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    /// `"app.css"` → `"app-<digest>.css"`. Only the last path component is
    /// renamed, so `"controllers/toc_controller.js"` →
    /// `"controllers/toc_controller-<digest>.js"` and a dotted directory
    /// name is never mistaken for an extension. A name with no extension (or
    /// only a leading dot) gets the digest appended.
    public static func fingerprintedName(for filename: String, contents: [UInt8]) -> String {
        let digest = fingerprint(contents)
        let slash = filename.lastIndex(of: "/")
        let directory = slash.map { String(filename[...$0]) } ?? ""
        let name = slash.map { filename[filename.index(after: $0)...] } ?? filename[...]
        guard let dotIndex = name.lastIndex(of: "."), dotIndex != name.startIndex else {
            return "\(directory)\(name)-\(digest)"
        }
        let stem = name[name.startIndex..<dotIndex]
        let ext = name[name.index(after: dotIndex)...]
        return "\(directory)\(stem)-\(digest).\(ext)"
    }
}

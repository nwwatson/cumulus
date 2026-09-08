/// Content fingerprinting for the asset pipeline (Propshaft analogue).
/// Seed uses FNV-1a for zero dependencies; swaps to SHA-256 when the full
/// pipeline lands (M1) — the digest is a cache-buster, not a security bound.
public enum AssetDigest {
    public static func fingerprint(_ bytes: [UInt8]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    /// "app.css" -> "app-<digest>.css"
    public static func fingerprintedName(for filename: String, contents: [UInt8]) -> String {
        let digest = fingerprint(contents)
        guard let dotIndex = filename.lastIndex(of: "."), dotIndex != filename.startIndex else {
            return "\(filename)-\(digest)"
        }
        let stem = filename[filename.startIndex..<dotIndex]
        let ext = filename[filename.index(after: dotIndex)...]
        return "\(stem)-\(digest).\(ext)"
    }
}

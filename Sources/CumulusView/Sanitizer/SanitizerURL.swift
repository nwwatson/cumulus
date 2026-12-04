/// The URL rules of ADR 0031 decision 2 (`href`, `src`, `cite`) and the
/// exact-match embed rule of decision 2b (`iframe src`).
///
/// Every check runs on the decoded attribute value, so `javascript&colon;`
/// and `jav&#x09;ascript:` are seen for what they are. Every comparison is on
/// bytes.
enum SanitizerURL {
    /// `href` and `cite`.
    static let linkSchemes: [[UInt8]] = ["http", "https", "mailto", "tel"].map { Array($0.utf8) }
    /// `img src`. Never `data:`.
    static let imageSchemes: [[UInt8]] = ["http", "https"].map { Array($0.utf8) }

    /// The value to emit for a URL attribute, or `nil` when it fails.
    ///
    /// 1. Strip leading and trailing bytes 0x00–0x20 (ASCII whitespace and C0
    ///    controls), as the URL parser does.
    /// 2. Remove every tab, LF and CR, as the URL parser does.
    /// 3. If a `:` occurs before any `/`, `?` or `#`, the bytes before it are
    ///    the scheme: ASCII-lowercased, it must be in `schemes`. Anything
    ///    else fails, so a path like `foo:bar` fails closed.
    /// 4. No `:` before those bytes means no scheme: relative, allowed.
    ///
    /// The value returned is the cleaned one, so the browser's URL parser
    /// sees exactly the bytes that were checked.
    static func cleaned(_ value: [UInt8], allowing schemes: [[UInt8]]) -> [UInt8]? {
        var start = value.startIndex
        var end = value.endIndex
        while start < end, value[start] <= 0x20 { start += 1 }
        while end > start, value[end - 1] <= 0x20 { end -= 1 }
        var cleaned: [UInt8] = []
        cleaned.reserveCapacity(end - start)
        for byte in value[start..<end] where byte != 0x09 && byte != 0x0A && byte != 0x0D {
            cleaned.append(byte)
        }
        for (index, byte) in cleaned.enumerated() {
            switch byte {
            case UInt8(ascii: "/"), UInt8(ascii: "?"), UInt8(ascii: "#"):
                return cleaned
            case UInt8(ascii: ":"):
                let scheme = cleaned[..<index].map(HTMLTokenizer.lowercased)
                return schemes.contains(scheme) ? cleaned : nil
            default:
                continue
            }
        }
        return cleaned
    }

    /// Whether `value`, exactly as decoded with nothing stripped, is
    /// `https://` + `host` + `pathPrefix` + an id of 1–64 bytes from
    /// `[A-Za-z0-9_-]`, with nothing after it.
    static func matchesEmbed(_ value: [UInt8], host: [UInt8], pathPrefix: [UInt8]) -> Bool {
        let prefix = Array("https://".utf8) + host + pathPrefix
        guard value.count > prefix.count, value.starts(with: prefix) else { return false }
        let id = value[prefix.count...]
        guard id.count <= 64 else { return false }
        return id.allSatisfy(isEmbedIDByte)
    }

    /// An `Embed` whose host is empty or has a byte outside `[a-z0-9.-]`, or
    /// whose path prefix does not start with `/`, matches nothing. Without
    /// this, an empty prefix would admit `https://www.youtube.comevil…`.
    static func isUsableEmbed(host: [UInt8], pathPrefix: [UInt8]) -> Bool {
        guard !host.isEmpty, pathPrefix.first == UInt8(ascii: "/") else { return false }
        return host.allSatisfy { byte in
            (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
                || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
                || byte == UInt8(ascii: ".") || byte == UInt8(ascii: "-")
        }
    }

    private static func isEmbedIDByte(_ byte: UInt8) -> Bool {
        HTMLCharacterReferences.isASCIIAlphanumeric(byte)
            || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "-")
    }
}

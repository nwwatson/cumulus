/// Decoding of HTML character references (`&amp;`, `&#58;`, `&#x3a`, `&notin;`),
/// following the WHATWG HTML Standard, sections 13.2.5.72–80.
///
/// Works on UTF-8 bytes, never on `Character`: a combining mark after `&` or
/// `;` would join it into one grapheme and hide it from a `Character` scan,
/// while a browser still sees the ASCII byte (#16).
///
/// Safety does not depend on this matching a browser: whatever this decodes
/// is re-escaped by the serializer before it is written. What depends on it
/// is fidelity (an `&copy=2` query string survives) and the URL check, which
/// runs on the decoded value so that `javascript&colon;` is seen as a scheme.
enum HTMLCharacterReferences {
    /// Where the reference occurs. Attribute values have one extra rule.
    enum Context {
        case text
        case attribute
    }

    /// Returns `bytes` with every character reference decoded.
    static func decode(_ bytes: ArraySlice<UInt8>, in context: Context) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = bytes.startIndex
        let end = bytes.endIndex
        while index < end {
            guard let ampersand = bytes[index..<end].firstIndex(of: ampersandByte) else {
                output.append(contentsOf: bytes[index..<end])
                break
            }
            output.append(contentsOf: bytes[index..<ampersand])
            if let (next, value) = reference(at: ampersand, in: bytes, context: context) {
                output.append(contentsOf: value)
                index = next
            } else {
                output.append(ampersandByte)
                index = ampersand + 1
            }
        }
        return output
    }

    /// The reference starting at the `&` at `ampersand`: the index just past
    /// it and its decoded UTF-8 bytes, or `nil` when the `&` is plain text.
    static func reference(
        at ampersand: Int, in bytes: ArraySlice<UInt8>, context: Context
    ) -> (next: Int, value: [UInt8])? {
        let end = bytes.endIndex
        let start = ampersand + 1
        guard start < end else { return nil }
        if bytes[start] == UInt8(ascii: "#") {
            return numericReference(from: start + 1, in: bytes)
        }
        // Named (13.2.5.73). Names are ASCII alphanumerics, optionally
        // followed by `;`. A name with `;` can only match the whole run.
        var runEnd = start
        let runLimit = min(end, start + HTMLNamedEntities.longestName)
        while runEnd < runLimit, isASCIIAlphanumeric(bytes[runEnd]) {
            runEnd += 1
        }
        guard runEnd > start else { return nil }
        if runEnd < end, bytes[runEnd] == UInt8(ascii: ";"),
            let value = HTMLNamedEntities.table[Array(bytes[start...runEnd])]
        {
            return (runEnd + 1, value)
        }
        // A legacy name without `;`: the longest one that prefixes the run.
        var length = min(runEnd - start, HTMLNamedEntities.longestLegacyName)
        while length > 0 {
            let nameEnd = start + length
            if let value = HTMLNamedEntities.legacy[Array(bytes[start..<nameEnd])] {
                // 13.2.5.73: in an attribute, a match with no `;` followed by
                // `=` or an alphanumeric is left as text (`?a=1&copy=2`).
                if context == .attribute, nameEnd < end,
                    bytes[nameEnd] == UInt8(ascii: "=") || isASCIIAlphanumeric(bytes[nameEnd])
                {
                    return nil
                }
                return (nameEnd, value)
            }
            length -= 1
        }
        return nil
    }

    /// 13.2.5.75–80. `from` is the index just past `&#`.
    private static func numericReference(
        from index: Int, in bytes: ArraySlice<UInt8>
    ) -> (next: Int, value: [UInt8])? {
        let end = bytes.endIndex
        var cursor = index
        var radix: UInt32 = 10
        if cursor < end, bytes[cursor] == UInt8(ascii: "x") || bytes[cursor] == UInt8(ascii: "X") {
            radix = 16
            cursor += 1
        }
        let digitsStart = cursor
        var value: UInt32 = 0
        while cursor < end, let digit = digitValue(bytes[cursor], radix: radix) {
            // Saturate: anything past 0x10FFFF becomes U+FFFD below, and
            // this bound keeps the multiplication inside UInt32.
            if value <= 0x10FFFF {
                value = value * radix + digit
            }
            cursor += 1
        }
        // `&#` or `&#x` with no digits is not a reference (13.2.5.76–77).
        guard cursor > digitsStart else { return nil }
        if cursor < end, bytes[cursor] == UInt8(ascii: ";") {
            cursor += 1
        }
        var output: [UInt8] = []
        appendUTF8(numericScalar(value), to: &output)
        return (cursor, output)
    }

    /// 13.2.5.80 (numeric character reference end state).
    static func numericScalar(_ value: UInt32) -> UInt32 {
        if value == 0 || value > 0x10FFFF || (0xD800...0xDFFF).contains(value) {
            return 0xFFFD
        }
        if (0x80...0x9F).contains(value), let mapped = windows1252[value] {
            return mapped
        }
        return value
    }

    /// The spec's table for references in 0x80–0x9F (13.2.5.80). Values
    /// absent from it (0x81, 0x8D, 0x8F, 0x90, 0x9D) stay as they are.
    private static let windows1252: [UInt32: UInt32] = [
        0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E, 0x85: 0x2026, 0x86: 0x2020,
        0x87: 0x2021, 0x88: 0x02C6, 0x89: 0x2030, 0x8A: 0x0160, 0x8B: 0x2039, 0x8C: 0x0152,
        0x8E: 0x017D, 0x91: 0x2018, 0x92: 0x2019, 0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022,
        0x96: 0x2013, 0x97: 0x2014, 0x98: 0x02DC, 0x99: 0x2122, 0x9A: 0x0161, 0x9B: 0x203A,
        0x9C: 0x0153, 0x9E: 0x017E, 0x9F: 0x0178,
    ]

    /// Appends the UTF-8 encoding of `scalar`, which must be a Unicode scalar
    /// value (not a surrogate, at most 0x10FFFF).
    static func appendUTF8(_ scalar: UInt32, to output: inout [UInt8]) {
        switch scalar {
        case 0..<0x80:
            output.append(UInt8(scalar))
        case 0x80..<0x800:
            output.append(UInt8(0xC0 | (scalar >> 6)))
            output.append(UInt8(0x80 | (scalar & 0x3F)))
        case 0x800..<0x10000:
            output.append(UInt8(0xE0 | (scalar >> 12)))
            output.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
            output.append(UInt8(0x80 | (scalar & 0x3F)))
        default:
            output.append(UInt8(0xF0 | (scalar >> 18)))
            output.append(UInt8(0x80 | ((scalar >> 12) & 0x3F)))
            output.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
            output.append(UInt8(0x80 | (scalar & 0x3F)))
        }
    }

    private static let ampersandByte = UInt8(ascii: "&")

    private static func digitValue(_ byte: UInt8, radix: UInt32) -> UInt32? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            return UInt32(byte - UInt8(ascii: "0"))
        case UInt8(ascii: "a")...UInt8(ascii: "f") where radix == 16:
            return UInt32(byte - UInt8(ascii: "a")) + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F") where radix == 16:
            return UInt32(byte - UInt8(ascii: "A")) + 10
        default:
            return nil
        }
    }

    static func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "z"),
            UInt8(ascii: "A")...UInt8(ascii: "Z"):
            return true
        default:
            return false
        }
    }
}

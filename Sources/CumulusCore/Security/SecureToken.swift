import Foundation

/// Random tokens for sessions, form tokens and anything else that must not
/// be guessed.
///
/// Rails analogue: `SecureRandom.urlsafe_base64`. ADR 0029 decision 4.
public enum SecureToken {
    /// `bytes` random bytes as base64url text with no padding: 32 bytes give
    /// 43 characters, drawn only from `A–Z a–z 0–9 - _`, so the token is safe
    /// in a URL, a cookie or a form field without escaping.
    ///
    /// The bytes come from `SystemRandomNumberGenerator`, the operating
    /// system's CSPRNG on macOS and Linux.
    ///
    /// ```swift
    /// let token = SecureToken.urlSafe(bytes: 32)
    /// ```
    public static func urlSafe(bytes: Int) -> String {
        precondition(bytes > 0, "SecureToken.urlSafe(bytes:) needs at least one byte")
        var generator = SystemRandomNumberGenerator()
        let random = (0..<bytes).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Base64URL.encode(random)
    }
}

/// Base64url (RFC 4648 §5) with no padding, which `Data` does not offer
/// through `import Vapor`.
enum Base64URL {
    /// `bytes` as base64url text with no `=` padding.
    static func encode(_ bytes: some Sequence<UInt8>) -> String {
        String(
            Data(bytes).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .prefix { $0 != "=" })
    }

    /// The bytes `text` encodes, or `nil` when it is not unpadded base64url.
    ///
    /// Also `nil` for any text that is not the canonical encoding of its
    /// bytes, that is, not exactly what ``encode(_:)`` produces for them.
    /// When the byte count is not a multiple of three, the final character
    /// carries bits that belong to no byte, and a lenient decoder ignores
    /// them, so several spellings would decode to the same bytes. A signed
    /// cookie must have exactly one accepted spelling: any other is an
    /// altered cookie and must not verify.
    static func decode(_ text: some StringProtocol) -> [UInt8]? {
        guard
            text.utf8.allSatisfy({ byte in
                switch byte {
                case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                    UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"):
                    true
                default: false
                }
            })
        else { return nil }
        var standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        standard += String(repeating: "=", count: (4 - standard.utf8.count % 4) % 4)
        guard let bytes = Data(base64Encoded: standard).map({ [UInt8]($0) }),
            encode(bytes).utf8.elementsEqual(text.utf8)
        else { return nil }
        return bytes
    }
}

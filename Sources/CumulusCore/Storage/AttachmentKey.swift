/// The name a stored file goes by: exactly 32 lowercase hexadecimal
/// characters, 16 random bytes (ADR 0069 decision 2, ADR 0082 decision 4).
///
/// Rails analogue: `ActiveStorage::Blob#key`. Where it differs: Rails' key is
/// base36 and stored in a `blobs` row; this one is hex, stored on the
/// attachment value itself, and it is the only thing a path on disk is ever
/// built from. A filename never is.
///
/// A string that is not exactly 32 characters of `[0-9a-f]` is not a key, so
/// `/`, `..`, NUL, upper case and any filename are refused before any path
/// exists. Decoding such a string throws `DecodingError`.
///
/// ```swift
/// let key = AttachmentKey(id)   // nil unless id is 32 lowercase hex characters
/// ```
public struct AttachmentKey: Sendable, Hashable, Codable, CustomStringConvertible {
    /// The 32 hex characters.
    public let description: String

    /// The key `string` spells, or `nil` when it is not exactly 32
    /// characters of `[0-9a-f]`.
    public init?(_ string: String) {
        guard Self.isValid(string) else { return nil }
        self.description = string
    }

    private init(trusted: String) {
        self.description = trusted
    }

    /// A new key: 16 bytes from `SystemRandomNumberGenerator`, the operating
    /// system's CSPRNG, as `SecureToken` draws them. Not
    /// `SecureToken.urlSafe`: base64url is case-sensitive (two keys could
    /// collide on a case-insensitive filesystem) and may begin with `-`.
    static func random() -> AttachmentKey {
        var generator = SystemRandomNumberGenerator()
        let digits = Array("0123456789abcdef".utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(32)
        for _ in 0..<16 {
            let byte = UInt8.random(in: .min ... .max, using: &generator)
            bytes.append(digits[Int(byte >> 4)])
            bytes.append(digits[Int(byte & 0x0F)])
        }
        return AttachmentKey(trusted: String(decoding: bytes, as: UTF8.self))
    }

    /// Whether `string` is exactly 32 characters of `[0-9a-f]`. Checked on
    /// UTF-8 bytes, so no Unicode normalisation can make a look-alike pass.
    static func isValid(_ string: some StringProtocol) -> Bool {
        let utf8 = string.utf8
        guard utf8.count == 32 else { return false }
        return utf8.allSatisfy { byte in
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
                || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
        }
    }

    /// The two shard directories: the key's first two characters, then the
    /// next two (`ab/cd` for `abcd…`), as Rails' Disk service shards.
    var shards: (String, String) {
        let utf8 = Array(description.utf8)
        return (String(decoding: utf8[0..<2], as: UTF8.self), String(decoding: utf8[2..<4], as: UTF8.self))
    }

    /// Decodes a single string; anything but a valid key throws.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let string = try container.decode(String.self)
        guard Self.isValid(string) else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "An attachment key is 32 lowercase hexadecimal characters.")
        }
        self.description = string
    }

    /// Encodes the 32 characters as a single string.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

import Vapor

/// A stored private file, held by a model field (`var file:
/// PrivateAttachment?`) and stored as a sub-document of four keys: `key`,
/// `filename`, `contentType`, `byteSize` (ADR 0069 decisions 3 and 7).
///
/// Rails analogue: a `has_one_attached` blob that is only ever sent with
/// `send_blob_stream` behind an admin filter. Where it differs: it has no
/// URL and no variants at all; it is sent only by a route of the app's,
/// through ``AttachmentStore/download(_:)``, always as a download, or
/// ``AttachmentStore/serve(_:)``, which shows the few types in
/// ``InlineType`` and downloads the rest (ADR 0092). A private file can be
/// any type.
///
/// ```swift
/// export.file = try await job.application.cumulus.attachments.storePrivate(
///     data, filename: "export.zip", contentType: .zip)
/// return try await req.attachments.download(file)
/// ```
public struct PrivateAttachment: Sendable, Hashable, Codable {
    /// The random key the path on disk is built from.
    public let key: AttachmentKey
    /// The name the download offers, made safe for the header when sent.
    public let filename: String
    /// The type the app gave ``AttachmentStore/storePrivate(_:filename:contentType:)``,
    /// or the one ``AttachmentStore/storePrivate(_:)`` read from an upload's bytes.
    public let contentType: HTTPMediaType
    /// The stored file's size, in bytes.
    public let byteSize: Int

    /// `contentType` as stored: what equality and hashing compare.
    /// `HTTPMediaType`'s own `==` treats `*` as equal to anything and
    /// ignores case, so it cannot be used here.
    private let storedContentType: String

    init(key: AttachmentKey, filename: String, contentType: HTTPMediaType, byteSize: Int) {
        self.key = key
        self.filename = filename
        self.storedContentType = contentType.serialize()
        self.contentType = Self.parse(storedContentType) ?? contentType
        self.byteSize = byteSize
    }

    /// The media type `string` spells, read the way Vapor reads a
    /// `Content-Type` header; `nil` when it is not `type/subtype`.
    private static func parse(_ string: String) -> HTTPMediaType? {
        var headers = HTTPHeaders()
        headers.replaceOrAdd(name: .contentType, value: string)
        return headers.contentType
    }

    public static func == (lhs: PrivateAttachment, rhs: PrivateAttachment) -> Bool {
        lhs.key == rhs.key && lhs.filename == rhs.filename && lhs.storedContentType == rhs.storedContentType
            && lhs.byteSize == rhs.byteSize
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(filename)
        hasher.combine(storedContentType)
        hasher.combine(byteSize)
    }

    private enum CodingKeys: String, CodingKey {
        case key, filename, contentType, byteSize
    }

    /// Decodes the four keys; an invalid key or a content type that is not
    /// `type/subtype` throws.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(AttachmentKey.self, forKey: .key)
        filename = try container.decode(String.self, forKey: .filename)
        let stored = try container.decode(String.self, forKey: .contentType)
        guard let parsed = Self.parse(stored) else {
            throw DecodingError.dataCorruptedError(
                forKey: .contentType, in: container, debugDescription: "Not a media type.")
        }
        storedContentType = stored
        contentType = parsed
        byteSize = try container.decode(Int.self, forKey: .byteSize)
    }

    /// Encodes exactly the four keys, the content type as its string.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key, forKey: .key)
        try container.encode(filename, forKey: .filename)
        try container.encode(storedContentType, forKey: .contentType)
        try container.encode(byteSize, forKey: .byteSize)
    }
}

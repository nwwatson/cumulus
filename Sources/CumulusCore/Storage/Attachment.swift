import CumulusView

/// A stored public image, held by a model field (`var featuredImage:
/// Attachment?`) and stored as a sub-document of four keys: `key`,
/// `filename`, `contentType`, `byteSize` (ADR 0069 decision 3).
///
/// Rails analogue: `has_one_attached` plus the `ActiveStorage::Blob` it
/// points to, and `rails_blob_path` for ``url``. Where it differs: it is a
/// value on the model, not an `active_storage_attachments` row and a
/// `blobs` row; it is always one of four sniffed raster types, so every
/// attachment has variants; and it has no checksum, width or height.
///
/// Values come only from `store`, from ``init(rebuiltFrom:)`` and from
/// decoding; there is no public memberwise initializer.
///
/// ```swift
/// @if let image = post.featuredImage {
///   <img src={ image.url(ImageVariant.column) } srcset={ image.srcset([ImageVariant.card, .column]) }>
/// }
/// ```
///
/// A test file that imports `Testing` writes the type as
/// `CumulusCore.Attachment`: Swift Testing has an `Attachment` of its own
/// (ADR 0082).
public struct Attachment: Sendable, Hashable, Codable {
    /// The random key every path and URL is built from.
    public let key: AttachmentKey
    /// The client's filename, for display only; it never names a file.
    public let filename: String
    /// The sniffed type.
    public let contentType: ImageType
    /// The size of the stored original, in bytes.
    public let byteSize: Int

    init(key: AttachmentKey, filename: String, contentType: ImageType, byteSize: Int) {
        self.key = key
        self.filename = filename
        self.contentType = contentType
        self.byteSize = byteSize
    }

    /// The original's path: `/uploads/<key>/original.<ext>`. Rails analogue:
    /// `rails_blob_path(image, only_path: true)`. For an absolute URL, hand
    /// it to `baseURL.absolute(_:)`.
    public var url: RoutePath {
        RoutePath(DiskLayout.urlPrefix + key.description + "/original." + contentType.fileExtension)
    }

    /// A registered variant's path: `/uploads/<key>/limit-w768-webp80.webp`.
    /// The URL names the transform, not the case, so changing a case's
    /// transform changes its URL (ADR 0069 decision 6). Rails analogue:
    /// `rails_representation_path(image.variant(…))`.
    public func url<V: AttachmentVariant>(_ variant: V) -> RoutePath {
        let transform = variant.transform
        return RoutePath(
            DiskLayout.urlPrefix + key.description + "/" + transform.spec + "."
                + transform.outputType(for: contentType).fileExtension)
    }

    /// An `<img srcset>` value: `"<url> <width>w"` for each variant, joined
    /// with `", "`, the width being the transform's. Rails analogue: what
    /// Prose's `image_optimization_helper.rb` builds by hand.
    public func srcset<V: AttachmentVariant>(_ variants: [V]) -> String {
        variants.map { "\(url($0).description) \($0.transform.width)w" }.joined(separator: ", ")
    }

    /// Rebuilds the attachment a rich-text element refers to (ADR 0075), or
    /// `nil` unless its `id` is a valid ``AttachmentKey`` and its
    /// `contentType` is exactly one of the four ``ImageType`` values
    /// (`image/*` is `nil`). A missing `filename` becomes `upload`; a
    /// missing `byteSize` becomes `0`. It does not read `kind`: the app's
    /// `switch` over kinds already did. Whether the file exists is
    /// ``AttachmentStore/exists(_:)``'s question.
    ///
    /// Rails analogue: `ActionText::Attachment#attachable`, resolved from a
    /// stored key instead of a signed global id.
    public init?(rebuiltFrom reference: RichText.Attachment) {
        guard let id = reference.id, let key = AttachmentKey(id),
            let type = ImageType(rawValue: reference.contentType)
        else { return nil }
        self.init(
            key: key, filename: reference.filename ?? "upload", contentType: type,
            byteSize: reference.byteSize ?? 0)
    }

    private enum CodingKeys: String, CodingKey {
        case key, filename, contentType, byteSize
    }

    /// Decodes the four keys; a key that is not 32 lowercase hex characters,
    /// or a content type outside the four, throws.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(AttachmentKey.self, forKey: .key)
        filename = try container.decode(String.self, forKey: .filename)
        contentType = try container.decode(ImageType.self, forKey: .contentType)
        byteSize = try container.decode(Int.self, forKey: .byteSize)
    }

    /// Encodes exactly the four keys.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key, forKey: .key)
        try container.encode(filename, forKey: .filename)
        try container.encode(contentType, forKey: .contentType)
        try container.encode(byteSize, forKey: .byteSize)
    }
}

import Vapor

/// The four raster formats a public attachment can be: always sniffed from
/// the file's leading bytes, never taken from the client (ADR 0069
/// decision 8, ADR 0082 decision 4).
///
/// Rails analogue: `ActiveStorage::Blob#content_type` restricted to
/// `ActiveStorage.content_types_allowed_inline`'s raster images. Where it
/// differs: Rails trusts the client's type unless the app validates it;
/// here a file is one of these four or it is refused, so SVG, HTML and PDF
/// never reach public storage.
///
/// Stored as its raw value, the media type string.
public enum ImageType: String, Sendable, Hashable, Codable, CaseIterable, CustomStringConvertible {
    /// JPEG, `image/jpeg`.
    case jpeg = "image/jpeg"
    /// PNG, `image/png`.
    case png = "image/png"
    /// GIF, `image/gif`.
    case gif = "image/gif"
    /// WebP, `image/webp`.
    case webp = "image/webp"

    /// The media type string: `image/png`.
    public var description: String { rawValue }

    /// The extension stored files and URLs use: `jpg`, `png`, `gif` or `webp`.
    public var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .png: "png"
        case .gif: "gif"
        case .webp: "webp"
        }
    }

    /// The type whose ``fileExtension`` is `fileExtension`, or `nil`.
    init?(fileExtension: some StringProtocol) {
        guard let type = Self.allCases.first(where: { $0.fileExtension == fileExtension }) else { return nil }
        self = type
    }

    /// The `Content-Type` a served file of this type gets.
    var mediaType: HTTPMediaType {
        switch self {
        case .jpeg: HTTPMediaType(type: "image", subType: "jpeg")
        case .png: .png
        case .gif: .gif
        case .webp: HTTPMediaType(type: "image", subType: "webp")
        }
    }
}

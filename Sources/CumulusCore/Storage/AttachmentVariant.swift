/// An app's finite set of image sizes, registered with
/// `app.cumulus.attachments.configure(root:variants:)` (ADR 0069
/// decision 6). Only a registered transform is ever served: a URL naming any
/// other is a 404.
///
/// Rails analogue: the `variant(resize_to_limit: …)` hashes an app passes
/// at each call site. Where it differs: the set is one enum, so a template
/// can only name a case (a typo does not compile), and the server can refuse
/// every size the app never declared without signing URLs.
///
/// ```swift
/// enum ImageVariant: AttachmentVariant {
///     case card, column
///     var transform: ImageTransform {
///         switch self {
///         case .card: .limit(width: 400, format: .webp(quality: 80))
///         case .column: .limit(width: 768, format: .webp(quality: 80))
///         }
///     }
/// }
/// ```
public protocol AttachmentVariant: CaseIterable, Sendable {
    /// How this size is made from the original.
    var transform: ImageTransform { get }
}

/// How a variant is made from an original (ADR 0069 decision 6, ADR 0082
/// decision 9). The URL names the transform, so changing a case's transform
/// changes its URL and a cached copy is never stale.
///
/// Rails analogue: `resize_to_limit` and `resize_to_fill` from
/// image_processing, with `format:` and `saver: { quality: }`.
///
/// | Transform | In the URL |
/// |---|---|
/// | `.limit(width: 768, format: .webp(quality: 80))` | `limit-w768-webp80.webp` |
/// | `.limit(width: 1072, format: .mailSafe)` | `limit-w1072-mail.<jpg, png or gif>` |
/// | `.fill(width: 400, height: 225, format: .original)` | `fill-400x225.<the original's>` |
///
/// Every variant is built by `vips` on its first request (ADR 0084): the
/// EXIF orientation is applied first, an animated GIF gives its first frame,
/// colours are converted to sRGB, and the result carries no metadata (no
/// EXIF, GPS, XMP or ICC profile). Where it differs from Rails: an Active
/// Storage variant keeps the original's EXIF and GPS.
public enum ImageTransform: Sendable, Hashable {
    /// At most `width` pixels wide, keeping the aspect ratio and never
    /// upscaling. The height is unbounded, so a portrait is as wide as a
    /// landscape: a 3000×4000 original at width 768 is 768×1024. Rails
    /// analogue: `resize_to_limit: [width, nil]`.
    case limit(width: Int, format: Format)
    /// Exactly `width` by `height`, scaled and cropped from the centre (a
    /// smaller original is scaled up, as Rails does). Rails analogue:
    /// `resize_to_fill: [width, height]`.
    case fill(width: Int, height: Int, format: Format)

    /// The output format of a variant.
    public enum Format: Sendable, Hashable {
        /// WebP at `quality` (1–100). Rails analogue:
        /// `format: :webp, saver: { quality: 80 }`.
        case webp(quality: Int)
        /// The original's format.
        case original
        /// The original's format, except PNG for a WebP original: what mail
        /// clients can show.
        case mailSafe
    }

    /// The transform's width, what `srcset` writes as `<width>w`.
    public var width: Int {
        switch self {
        case .limit(let width, _), .fill(let width, _, _): width
        }
    }

    var format: Format {
        switch self {
        case .limit(_, let format), .fill(_, _, let format): format
        }
    }

    /// The name in a URL: `limit-w768-webp80`, `fill-400x225`,
    /// `limit-w1072-mail`.
    var spec: String {
        let size =
            switch self {
            case .limit(let width, _): "limit-w\(width)"
            case .fill(let width, let height, _): "fill-\(width)x\(height)"
            }
        switch format {
        case .webp(let quality): return size + "-webp\(quality)"
        case .original: return size
        case .mailSafe: return size + "-mail"
        }
    }

    /// The transform `spec` names, or `nil`: the strict inverse of
    /// ``spec``. Numbers are positive decimals with no leading zero and at
    /// most five digits; a quality is 1–100.
    init?(spec: some StringProtocol) {
        var parts = spec.split(separator: "-", omittingEmptySubsequences: false)[...]
        guard let kind = parts.popFirst(), let size = parts.popFirst() else { return nil }
        let format: Format
        switch parts.popFirst() {
        case nil:
            format = .original
        case "mail":
            format = .mailSafe
        case let part? where part.hasPrefix("webp"):
            guard let quality = Self.number(part.dropFirst(4)), quality <= 100 else { return nil }
            format = .webp(quality: quality)
        default:
            return nil
        }
        guard parts.isEmpty else { return nil }
        switch kind {
        case "limit":
            guard size.hasPrefix("w"), let width = Self.number(size.dropFirst()) else { return nil }
            self = .limit(width: width, format: format)
        case "fill":
            let sides = size.split(separator: "x", omittingEmptySubsequences: false)
            guard sides.count == 2, let width = Self.number(sides[0]), let height = Self.number(sides[1])
            else { return nil }
            self = .fill(width: width, height: height, format: format)
        default:
            return nil
        }
    }

    /// The type a variant of an original of type `original` is saved as.
    func outputType(for original: ImageType) -> ImageType {
        switch format {
        case .webp: .webp
        case .original: original
        case .mailSafe: original == .webp ? .png : original
        }
    }

    /// A positive decimal of at most five digits with no leading zero.
    private static func number(_ text: some StringProtocol) -> Int? {
        guard (1...5).contains(text.utf8.count), text.utf8.first != UInt8(ascii: "0"),
            text.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
            let value = Int(text)
        else { return nil }
        return value
    }
}

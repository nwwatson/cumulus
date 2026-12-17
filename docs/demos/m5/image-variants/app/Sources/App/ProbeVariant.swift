import CumulusCore

/// Prose's image sizes: ADR 0069's `ImageVariant`, as prose-swift will
/// declare it (#450).
enum ProbeVariant: String, AttachmentVariant {
    case card, column, retina  // srcset 400w / 768w / 1536w
    case gallery  // rich-text gallery 800w
    case og  // Open Graph and JSON-LD
    case avatar96, avatar128  // author index, author page, admin profile
    case related  // related posts card
    case digest  // digest mail: never WebP

    var transform: ImageTransform {
        switch self {
        case .card: .limit(width: 400, format: .webp(quality: 80))
        case .column: .limit(width: 768, format: .webp(quality: 80))
        case .retina: .limit(width: 1536, format: .webp(quality: 80))
        case .gallery: .limit(width: 800, format: .webp(quality: 80))
        case .og: .limit(width: 1200, format: .webp(quality: 80))
        case .avatar96: .fill(width: 96, height: 96, format: .webp(quality: 80))
        case .avatar128: .fill(width: 128, height: 128, format: .webp(quality: 80))
        case .related: .fill(width: 400, height: 225, format: .original)
        case .digest: .limit(width: 1072, format: .mailSafe)
        }
    }
}

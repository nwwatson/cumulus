import CumulusCore

/// The fixture's image sizes (#437, ADR 0069 decision 6), registered by
/// `configure`. Two cases, one of each transform, so the serving tests have
/// a registered spec and can name one outside the set.
enum FixtureVariant: AttachmentVariant {
    /// `fill-96x96-webp80`.
    case thumb
    /// `limit-w768-webp80`.
    case wide

    var transform: ImageTransform {
        switch self {
        case .thumb: .fill(width: 96, height: 96, format: .webp(quality: 80))
        case .wide: .limit(width: 768, format: .webp(quality: 80))
        }
    }
}

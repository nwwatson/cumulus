/// What `store` accepts (ADR 0069 decision 8, ADR 0082 decision 3). One
/// value today: ``images``, the four raster types of ``ImageType``.
///
/// Rails analogue: an app's `content_type: %w[image/png image/jpeg]`
/// validation (active_storage_validations). Where it differs: it is
/// checked against the sniffed bytes, never the client's type, and a public
/// attachment cannot be stored without it.
///
/// ```swift
/// let image = try await req.attachments.store(upload, accepting: .images)
/// ```
public struct AcceptedTypes: Sendable, Hashable {
    private init() {}

    /// JPEG, PNG, GIF and WebP, sniffed from the leading bytes, at most 40
    /// megapixels. SVG, HTML, PDF, HEIC and an empty file are refused.
    public static let images = AcceptedTypes()
}

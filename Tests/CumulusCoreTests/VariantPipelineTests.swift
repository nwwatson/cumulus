import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// Prose's variant set, ADR 0069's `ImageVariant` as written there.
private enum ProseImageVariant: AttachmentVariant {
    case card, column, retina
    case gallery
    case og
    case avatar96, avatar128
    case related
    case digest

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

/// Variants built by the real `vips` (#438, ADR 0069 decisions 1, 6 and 8,
/// ADR 0084): every Prose size and format, metadata stripped, orientation
/// applied, alpha kept, a truncated original refused. Fixtures are made by
/// vips at test time; none is committed. Skipped without vips (`brew install
/// vips` on macOS); their run of record is the `swift:6.2-noble` container,
/// `docs/demos/m5/image-variants/linux-tests.txt`.
@Suite(
    "Variant pipeline (real vips)",
    .enabled("vips not found on PATH (brew install vips)") { await TestVips.isAvailable() })
struct VariantPipelineTests {
    /// An application in testing with `ProseImageVariant` registered at a
    /// temporary root, the builder finding vips on `PATH`, and a fixture
    /// directory, removed afterwards.
    private func withVips(_ body: (Application, String, String) async throws -> Void) async throws {
        let fixtures = FileManager.default.temporaryDirectory.appendingPathComponent(
            "cumulus-vips-fixtures-\(UUID().uuidString)"
        ).path
        try FileManager.default.createDirectory(atPath: fixtures, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: fixtures) }
        let app = try await Application.make(.testing)
        do {
            let root = try app.cumulus.attachments.configureTemporaryRoot(variants: ProseImageVariant.self)
            try await body(app, root, fixtures)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func store(_ app: Application, _ bytes: Data, _ name: String) async throws
        -> CumulusCore.Attachment
    {
        try await app.cumulus.attachments.store(bytes, filename: name, accepting: .images)
    }

    /// GETs `url`; returns the status, the `Content-Type` and the body.
    private func fetch(_ app: Application, _ url: RoutePath) async throws
        -> (status: HTTPStatus, type: String?, body: [UInt8])
    {
        let response = try await app.testing().sendRequest(.GET, url.description)
        return (
            response.status, response.headers.first(name: .contentType),
            Array(response.body.readableBytesView)
        )
    }

    /// The type and size `bytes` declare, read by the upload sniffer.
    private func sniff(_ bytes: [UInt8], in directory: String) throws -> ImageSniffer.Sniffed {
        let path = directory + "/sniff-\(UUID().uuidString)"
        try Data(bytes).write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }
        return try ImageSniffer.sniff(atPath: path)
    }

    private func expectVariant(
        _ app: Application, _ image: CumulusCore.Attachment, _ variant: ProseImageVariant, _ type: ImageType,
        _ width: Int, _ height: Int, in directory: String, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let (status, contentType, body) = try await fetch(app, image.url(variant))
        #expect(status == .ok, "\(variant)", sourceLocation: sourceLocation)
        #expect(contentType == type.rawValue, "\(variant)", sourceLocation: sourceLocation)
        let sniffed = try sniff(body, in: directory)
        #expect(
            sniffed == ImageSniffer.Sniffed(type: type, width: width, height: height), "\(variant)",
            sourceLocation: sourceLocation)
    }

    @Test("every Prose variant, from one 4000×3000 JPEG and the edge cases")
    func proseVariantSizes() async throws {
        try await withVips { app, root, fixtures in
            let photo = try await store(
                app, try await TestVips.image("photo.jpg", width: 4000, height: 3000, in: fixtures),
                "photo.jpg")
            let rows: [(ProseImageVariant, ImageType, Int, Int)] = [
                (.card, .webp, 400, 300), (.column, .webp, 768, 576), (.retina, .webp, 1536, 1152),
                (.gallery, .webp, 800, 600), (.og, .webp, 1200, 900), (.avatar96, .webp, 96, 96),
                (.avatar128, .webp, 128, 128), (.related, .jpeg, 400, 225), (.digest, .jpeg, 1072, 804),
            ]
            for (variant, type, width, height) in rows {
                try await expectVariant(app, photo, variant, type, width, height, in: fixtures)
            }
            let contents = try keyDirectoryContents(root, photo.key)
            #expect(contents.count == 10)
            #expect(!contents.contains { $0.contains(".tmp.") }, "\(contents)")

            // `limit` never upscales.
            let small = try await store(
                app, try await TestVips.image("small.jpg", width: 300, height: 200, in: fixtures), "small.jpg"
            )
            try await expectVariant(app, small, .column, .webp, 300, 200, in: fixtures)
            // A portrait is bounded by its width, not fitted into a square.
            let portrait = try await store(
                app, try await TestVips.image("portrait.jpg", width: 3000, height: 4000, in: fixtures),
                "portrait.jpg")
            try await expectVariant(app, portrait, .column, .webp, 768, 1024, in: fixtures)
            // `.mailSafe` of a WebP original is a PNG.
            let webp = try await store(
                app, try await TestVips.image("photo.webp", width: 2000, height: 1500, in: fixtures),
                "photo.webp")
            #expect(webp.url(ProseImageVariant.digest).description.hasSuffix("/limit-w1072-mail.png"))
            try await expectVariant(app, webp, .digest, .png, 1072, 804, in: fixtures)
            // `.original` of a GIF is a GIF.
            let gif = try await store(
                app, try await TestVips.image("photo.gif", width: 800, height: 600, in: fixtures), "photo.gif"
            )
            try await expectVariant(app, gif, .related, .gif, 400, 225, in: fixtures)
        }
    }

    @Test("a variant carries no EXIF and no GPS; the original keeps them")
    func variantStripsExif() async throws {
        let marker = "CUMULUS-EXIF-MARKER-438"
        try await withVips { app, root, fixtures in
            let plain = try await TestVips.image("plain.jpg", width: 800, height: 600, in: fixtures)
            let tagged = TestImages.jpegWithExif([UInt8](plain), orientation: 1, marker: marker)
            let image = try await store(app, Data(tagged), "tagged.jpg")
            let original = try [UInt8](
                Data(
                    contentsOf: URL(fileURLWithPath: DiskLayout(root: root).publicOriginal(image.key, .jpeg)))
            )
            #expect(original.firstRange(of: Array("Exif".utf8)) != nil)
            #expect(original.firstRange(of: Array(marker.utf8)) != nil)
            for variant in [ProseImageVariant.column, .related] {
                let (status, _, body) = try await fetch(app, image.url(variant))
                #expect(status == .ok)
                #expect(body.firstRange(of: Array("Exif".utf8)) == nil, "\(variant)")
                #expect(body.firstRange(of: Array(marker.utf8)) == nil, "\(variant)")
            }
        }
    }

    @Test("EXIF orientation 6 is applied: a 40×20 JPEG gives a 20×40 variant")
    func orientationIsApplied() async throws {
        try await withVips { app, _, fixtures in
            let plain = try await TestVips.image("wide.jpg", width: 40, height: 20, in: fixtures)
            let rotated = TestImages.jpegWithExif([UInt8](plain), orientation: 6, marker: "x")
            let image = try await store(app, Data(rotated), "rotated.jpg")
            try await expectVariant(app, image, .card, .webp, 20, 40, in: fixtures)
        }
    }

    @Test("a PNG's alpha survives into its WebP variant")
    func alphaSurvivesWebP() async throws {
        try await withVips { app, _, fixtures in
            let png = try await TestVips.image("alpha.png", width: 64, height: 32, alpha: true, in: fixtures)
            let image = try await store(app, png, "alpha.png")
            let (status, _, body) = try await fetch(app, image.url(ProseImageVariant.card))
            #expect(status == .ok)
            try #require(body.count > 30)
            let chunk = String(decoding: body[12..<16], as: UTF8.self)
            switch chunk {
            case "VP8X":
                #expect(body[20] & 0x10 != 0, "VP8X without the alpha flag")
            case "VP8L":
                let bits =
                    UInt32(body[21]) | UInt32(body[22]) << 8 | UInt32(body[23]) << 16 | UInt32(body[24]) << 24
                #expect(bits & (1 << 28) != 0, "VP8L without alpha_is_used")
            default:
                Issue.record("a \(chunk) WebP cannot carry alpha")
            }
        }
    }

    @Test("a truncated original is the 500 page and leaves only itself on disk")
    func truncatedOriginalLeavesNoVariant() async throws {
        try await withVips { app, root, fixtures in
            let noisy = try await TestVips.noisyJPEG("noisy.jpg", width: 800, height: 600, in: fixtures)
            let image = try await store(app, noisy, "noisy.jpg")
            let path = DiskLayout(root: root).publicOriginal(image.key, .jpeg)
            try noisy.prefix(noisy.count / 2).write(to: URL(fileURLWithPath: path))
            for _ in 1...2 {
                #expect(
                    try await fetch(app, image.url(ProseImageVariant.column)).status == .internalServerError)
                #expect(try keyDirectoryContents(root, image.key) == ["original.jpg"])
            }
        }
    }
}

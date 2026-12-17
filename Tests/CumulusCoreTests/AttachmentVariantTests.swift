import Testing

@testable import CumulusCore

/// Prose's variant set, as ADR 0069's sample declares it.
private enum ProseVariant: AttachmentVariant {
    case card, column, retina, avatar96, related, digest

    var transform: ImageTransform {
        switch self {
        case .card: .limit(width: 400, format: .webp(quality: 80))
        case .column: .limit(width: 768, format: .webp(quality: 80))
        case .retina: .limit(width: 1536, format: .webp(quality: 80))
        case .avatar96: .fill(width: 96, height: 96, format: .webp(quality: 80))
        case .related: .fill(width: 400, height: 225, format: .original)
        case .digest: .limit(width: 1072, format: .mailSafe)
        }
    }
}

/// The variant surface that runs no vips (#437, ADR 0069 decision 6, ADR
/// 0082 decision 9): spec names, their strict parse, `url(_:)` and
/// `srcset(_:)`.
@Suite("Attachment variants")
struct AttachmentVariantTests {
    private let key = AttachmentKey("0123456789abcdef0123456789abcdef")!

    @Test(
        "the spec names of ADR 0082's table, and their parse back",
        arguments: [
            (ImageTransform.limit(width: 768, format: .webp(quality: 80)), "limit-w768-webp80"),
            (.limit(width: 400, format: .original), "limit-w400"),
            (.limit(width: 1072, format: .mailSafe), "limit-w1072-mail"),
            (.fill(width: 400, height: 225, format: .original), "fill-400x225"),
            (.fill(width: 96, height: 96, format: .webp(quality: 80)), "fill-96x96-webp80"),
        ])
    func specNames(transform: ImageTransform, spec: String) {
        #expect(transform.spec == spec)
        #expect(ImageTransform(spec: spec) == transform)
    }

    @Test("the parse is strict")
    func strictParse() {
        for spec in [
            "", "limit", "limit-", "limit-w", "limit-w0", "limit-w0768", "limit-w123456", "limit-768",
            "limit-w768-webp", "limit-w768-webp0", "limit-w768-webp101", "limit-w768-webp080",
            "limit-w768-jpeg",
            "limit-w768-webp80-mail", "fill-400", "fill-400x", "fill-x225", "fill-400x225x3", "Fill-400x225",
            "limit-W768", "limit-w+768", "limit-w-768", "resize-w768", "limit-w768-", "fill-400X225",
        ] {
            #expect(ImageTransform(spec: spec) == nil, "\(spec.debugDescription) parsed")
        }
    }

    @Test("the output extension follows the format, and mailSafe turns WebP into PNG")
    func outputTypes() {
        let webp = ImageTransform.limit(width: 1, format: .webp(quality: 80))
        let original = ImageTransform.limit(width: 1, format: .original)
        let mail = ImageTransform.limit(width: 1, format: .mailSafe)
        for type in ImageType.allCases {
            #expect(webp.outputType(for: type) == .webp)
            #expect(original.outputType(for: type) == type)
        }
        #expect(mail.outputType(for: .jpeg) == .jpeg)
        #expect(mail.outputType(for: .gif) == .gif)
        #expect(mail.outputType(for: .png) == .png)
        #expect(mail.outputType(for: .webp) == .png)
    }

    @Test("url(_:) names the transform with the output extension")
    func variantURLs() {
        let jpeg = CumulusCore.Attachment(key: key, filename: "a.jpg", contentType: .jpeg, byteSize: 1)
        let webp = CumulusCore.Attachment(key: key, filename: "a.webp", contentType: .webp, byteSize: 1)
        #expect(jpeg.url.description == "/uploads/\(key)/original.jpg")
        #expect(jpeg.url(ProseVariant.column).description == "/uploads/\(key)/limit-w768-webp80.webp")
        #expect(jpeg.url(ProseVariant.related).description == "/uploads/\(key)/fill-400x225.jpg")
        #expect(jpeg.url(ProseVariant.digest).description == "/uploads/\(key)/limit-w1072-mail.jpg")
        #expect(webp.url(ProseVariant.digest).description == "/uploads/\(key)/limit-w1072-mail.png")
        #expect(webp.url(ProseVariant.avatar96).description == "/uploads/\(key)/fill-96x96-webp80.webp")
    }

    @Test("srcset joins each URL with the transform's width")
    func srcset() {
        let image = CumulusCore.Attachment(key: key, filename: "a.png", contentType: .png, byteSize: 1)
        #expect(
            image.srcset([ProseVariant.card, .column, .retina])
                == "/uploads/\(key)/limit-w400-webp80.webp 400w, /uploads/\(key)/limit-w768-webp80.webp 768w, "
                + "/uploads/\(key)/limit-w1536-webp80.webp 1536w")
        #expect(image.srcset([ProseVariant]()) == "")
    }

    @Test("a /uploads/ path parses only in its one shape")
    func servedPathParse() {
        #expect(
            DiskLayout.parse(path: "/uploads/\(key)/original.png")
                == .init(key: key, name: .original, type: .png))
        #expect(
            DiskLayout.parse(path: "/uploads/\(key)/fill-96x96-webp80.webp")
                == .init(
                    key: key, name: .variant(.fill(width: 96, height: 96, format: .webp(quality: 80))),
                    type: .webp))
        for path in [
            "/uploads/\(key)/original", "/uploads/\(key)/original.zip", "/uploads/\(key)/original.PNG",
            "/uploads/\(key)/original.png/", "/uploads/\(key)//original.png", "/uploads//\(key)/original.png",
            "/uploads/\(key)/../original.png", "/uploads/../\(key)/original.png",
            "/uploads/\(key)/x/original.png",
            "/uploads/\(key)/original.tar.png", "/uploads/\(key)/%2e%2e.png", "/uploads/\(key)/thumbnail.png",
            "/uploads/\(key.description.uppercased())/original.png",
            "/uploads/\(key.description.dropLast())/original.png",
            "/uploads/\(key)/original.png%00", "/uploads/", "/uploads/\(key)",
            // The builder's scratch files (#438, ADR 0084 decision G7).
            "/uploads/\(key)/limit-w768-webp80.0123456789abcdef.tmp.webp",
            "/uploads/\(key)/limit-w768-webp80.0123456789abcdef.tmp.log",
        ] {
            #expect(DiskLayout.parse(path: path) == nil, "\(path) parsed")
        }
    }
}

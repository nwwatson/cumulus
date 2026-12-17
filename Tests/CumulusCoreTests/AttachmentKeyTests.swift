import CumulusView
import Foundation
import Testing
import Vapor

@testable import CumulusCore

/// The values a model holds (#437, ADR 0069 decisions 2 and 3, ADR 0082
/// decisions 4 and 8): the key, its Codable shape, the four-key
/// sub-document, and `Attachment(rebuiltFrom:)`. No disk, no MongoDB.
///
/// `CumulusCore.Attachment` is spelled out: Swift Testing has an
/// `Attachment` of its own.
@Suite("Attachment keys")
struct AttachmentKeyTests {
    @Test("keys are 32 lowercase hex characters, and nothing else is a key")
    func storageKeysCannotTraverse() throws {
        var seen: Set<String> = []
        for _ in 0..<1_000 {
            let key = AttachmentKey.random().description
            #expect(key.utf8.count == 32)
            #expect(key.utf8.allSatisfy { Array("0123456789abcdef".utf8).contains($0) })
            seen.insert(key)
        }
        #expect(seen.count == 1_000)

        let valid = String(repeating: "ab", count: 16)
        #expect(AttachmentKey(valid)?.description == valid)
        let refusals: [String] = [
            "../" + String(valid.dropFirst(3)),
            String(valid.dropFirst(2)) + "..",
            String(valid.dropLast()) + "/",
            String(valid.dropLast()) + "\0",
            valid.uppercased(),
            String(valid.dropLast()),
            valid + "a",
            "photo.png",
            "",
            "/etc/passwd",
            String(valid.dropLast(2)) + "%2",
            String(valid.dropLast()) + "a\u{0301}",
        ]
        for refused in refusals {
            #expect(AttachmentKey(refused) == nil, "\(refused.debugDescription) was accepted")
        }

        let document =
            #"{"key":"../../../etc/passwd","filename":"a.png","contentType":"image/png","byteSize":1}"#
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(CumulusCore.Attachment.self, from: Data(document.utf8))
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(
                AttachmentKey.self, from: Data(#""ABABABABABABABABABABABABABABABAB""#.utf8))
        }
    }

    @Test("the shards are the key's first two pairs of characters")
    func shards() throws {
        let key = try #require(AttachmentKey("0123456789abcdef0123456789abcdef"))
        #expect(key.shards == ("01", "23"))
        let layout = DiskLayout(root: "/srv/storage/")
        #expect(layout.publicOriginal(key, .png) == "/srv/storage/public/01/23/\(key)/original.png")
        #expect(layout.privateOriginal(key) == "/srv/storage/private/01/23/\(key)/original")
        #expect(layout.spoolDirectory == "/srv/storage/tmp/uploads/")
        // A variant being built is outside the key's directory (#536).
        let transform = ImageTransform.limit(width: 768, format: .webp(quality: 80))
        #expect(layout.variantScratchDirectory == "/srv/storage/tmp/variants/")
        #expect(
            layout.variantScratch(key, transform, .webp, token: "fedcba9876543210")
                == "/srv/storage/tmp/variants/\(key).limit-w768-webp80.fedcba9876543210.webp")
        #expect(
            layout.variantScratchLog(key, transform, token: "fedcba9876543210")
                == "/srv/storage/tmp/variants/\(key).limit-w768-webp80.fedcba9876543210.log")
    }

    @Test("an attachment is stored as exactly four keys and decodes back")
    func attachmentCodableShape() throws {
        let key = try #require(AttachmentKey("0123456789abcdef0123456789abcdef"))
        let attachment = CumulusCore.Attachment(
            key: key, filename: "ada.png", contentType: .png, byteSize: 73)
        let data = try JSONEncoder().encode(attachment)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["key", "filename", "contentType", "byteSize"])
        #expect(object["key"] as? String == key.description)
        #expect(object["contentType"] as? String == "image/png")
        #expect(object["byteSize"] as? Int == 73)
        #expect(try JSONDecoder().decode(CumulusCore.Attachment.self, from: data) == attachment)

        let svg = #"{"key":"\#(key)","filename":"a.svg","contentType":"image/svg+xml","byteSize":1}"#
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(CumulusCore.Attachment.self, from: Data(svg.utf8))
        }
    }

    @Test("a private attachment stores its type as a string and compares by it")
    func privateAttachmentCodableShape() throws {
        let key = try #require(AttachmentKey("0123456789abcdef0123456789abcdef"))
        let file = PrivateAttachment(key: key, filename: "export.zip", contentType: .zip, byteSize: 9)
        let data = try JSONEncoder().encode(file)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["key", "filename", "contentType", "byteSize"])
        #expect(object["contentType"] as? String == "application/zip")
        let decoded = try JSONDecoder().decode(PrivateAttachment.self, from: data)
        #expect(decoded == file)
        #expect(decoded.contentType.type == "application" && decoded.contentType.subType == "zip")

        // HTTPMediaType's own == calls `*/*` equal to anything; this does not.
        let wildcard = PrivateAttachment(
            key: key, filename: "export.zip", contentType: HTTPMediaType(type: "*", subType: "*"), byteSize: 9
        )
        #expect(wildcard != file)
        let upper = PrivateAttachment(
            key: key, filename: "export.zip", contentType: HTTPMediaType(type: "application", subType: "ZIP"),
            byteSize: 9)
        #expect(upper != file)
        #expect(Set([file, decoded]).count == 1)
    }

    @Test("an image type is its media type string, with a three- or four-letter extension")
    func imageTypes() {
        #expect(
            ImageType.allCases.map(\.description) == ["image/jpeg", "image/png", "image/gif", "image/webp"])
        #expect(ImageType.allCases.map(\.fileExtension) == ["jpg", "png", "gif", "webp"])
        #expect(ImageType(fileExtension: "jpg") == .jpeg)
        #expect(ImageType(fileExtension: "jpeg") == nil)
        #expect(ImageType(fileExtension: "PNG") == nil)
    }

    @Test("Attachment(rebuiltFrom:) needs a key and one of the four types")
    func rebuiltFrom() throws {
        let key = "0123456789abcdef0123456789abcdef"
        func reference(_ attributes: String) throws -> RichText.Attachment {
            try #require(
                RichText.attachments(
                    in: SafeHTML(trusted: "<action-text-attachment \(attributes)></action-text-attachment>")
                ).first)
        }
        let full = try reference(
            #"sgid="blob:\#(key)" content-type="image/webp" filename="cat.webp" filesize="1234""#)
        // Bound first: `#require(CumulusCore.Attachment(…))` reads the module
        // name as a value and does not compile.
        let maybe = CumulusCore.Attachment(rebuiltFrom: full)
        let rebuilt = try #require(maybe)
        #expect(rebuilt.key.description == key)
        #expect(rebuilt.contentType == .webp)
        #expect(rebuilt.filename == "cat.webp")
        #expect(rebuilt.byteSize == 1234)
        #expect(rebuilt.url.description == "/uploads/\(key)/original.webp")

        let bareReference = try reference(#"sgid="blob:\#(key)" content-type="image/png""#)
        let bareMaybe = CumulusCore.Attachment(rebuiltFrom: bareReference)
        let bare = try #require(bareMaybe)
        #expect(bare.filename == "upload")
        #expect(bare.byteSize == 0)

        for attributes in [
            #"sgid="blob:\#(key)" content-type="image/*""#,
            #"sgid="blob:\#(key)" content-type="image/svg+xml""#,
            #"sgid="blob:not-a-key" content-type="image/png""#,
            #"sgid="blob:\#(key.uppercased())" content-type="image/png""#,
        ] {
            let refused = CumulusCore.Attachment(rebuiltFrom: try reference(attributes))
            #expect(refused == nil, "\(attributes)")
        }
    }
}

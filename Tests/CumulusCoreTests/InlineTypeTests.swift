import Foundation
import Testing
import Vapor

@testable import CumulusCore

/// The closed list of types a browser may show (#255, ADR 0092 decision 2):
/// which first bytes carry which case, and that nothing else is one.
@Suite("Inline types")
struct InlineTypeTests {
    /// First bytes of a file of each case, as its format lays them out.
    static let heads: [(type: InlineType, bytes: [UInt8])] = [
        (.mp4, ftyp("isom")), (.mp4, ftyp("mp42")), (.mp4, ftyp("M4V ")),
        (.m4a, ftyp("M4A ")),
        (.webm, ebml(docType: "webm")),
        (.mp3, Array("ID3".utf8) + [4, 0, 0, 0, 0, 0x0F, 0x76]),
        (.mp3, [0xFF, 0xFB, 0x90, 0x64]),
        (.wav, Array("RIFF".utf8) + [0x24, 0, 0, 0] + Array("WAVEfmt ".utf8)),
        (.ogg, Array("OggS".utf8) + [0, 2]),
        (.pdf, Array("%PDF-1.7\n".utf8)),
    ]

    static func ftyp(_ brand: String) -> [UInt8] {
        [0, 0, 0, 0x18] + Array("ftyp".utf8) + Array(brand.utf8) + [0, 0, 2, 0]
    }

    /// An EBML header as muxers write it: version fields, then the DocType.
    static func ebml(docType: String) -> [UInt8] {
        let fields: [UInt8] =
            [0x42, 0x86, 0x81, 1, 0x42, 0xF7, 0x81, 1, 0x42, 0xF2, 0x81, 4, 0x42, 0xF3, 0x81, 8]
            + [0x42, 0x82, 0x80 | UInt8(docType.utf8.count)] + Array(docType.utf8)
        return [0x1A, 0x45, 0xDF, 0xA3, 0x01, 0, 0, 0, 0, 0, 0, UInt8(fields.count)] + fields
    }

    /// First bytes of files that are no case.
    static let others: [[UInt8]] = {
        let texts = [
            "<!DOCTYPE html><script>alert(1)</script>", "<svg xmlns=\"http://www.w3.org/2000/svg\"/>",
            "<?xml version=\"1.0\"?>", "alert(document.cookie)", " %PDF-1.7", "ID3 is a tag format",
            "RIFF0000WEBPVP8 ", "PK\u{3}\u{4}",
        ]
        var heads = texts.map { Array($0.utf8) }
        heads.append(ftyp("qt  "))
        heads.append(ftyp("heic"))
        heads.append(ftyp("avif"))
        heads.append(ebml(docType: "matroska"))
        heads.append([0xFF, 0xD8, 0xFF, 0xE0])  // JPEG
        heads.append([0xFF, 0xFE, 0x3C, 0x00])  // a UTF-16 "<"
        heads.append([0xFF, 0xF1, 0x50, 0x80])  // AAC
        heads.append([])
        return heads
    }()

    /// `Range` headers for a file of 10 bytes.
    static let rangeHeaders: [(header: String, expected: ByteRange)] = [
        ("bytes=0-1", ByteRange.part(0..<2)),
        ("bytes=0-", .part(0..<10)),
        ("bytes=4-6", .part(4..<7)),
        ("bytes=9-9", .part(9..<10)),
        ("bytes=5-999", .part(5..<10)),
        ("bytes=5-99999999999999999999999", .part(5..<10)),
        ("bytes=-3", .part(7..<10)),
        ("bytes=-30", .part(0..<10)),
        ("Bytes=0-1", .part(0..<2)),
        ("bytes=10-", .unsatisfiable),
        ("bytes=10-12", .unsatisfiable),
        ("bytes=99999999999999999999999-", .unsatisfiable),
        ("bytes=-0", .unsatisfiable),
        ("bytes=0-1,4-5", .whole),
        ("bytes=6-4", .whole),
        ("bytes=-", .whole),
        ("bytes=a-b", .whole),
        ("bytes=+1-2", .whole),
        ("bytes=1", .whole),
        ("bytes", .whole),
        ("items=0-1", .whole),
        ("", .whole),
    ]

    @Test("each signature is its case", arguments: heads)
    func signatures(type: InlineType, bytes: [UInt8]) {
        #expect(InlineType.sniff(bytes) == type)
    }

    @Test("every case has a signature above")
    func everyCaseCovered() {
        #expect(Set(Self.heads.map(\.type)) == Set(InlineType.allCases))
    }

    @Test(
        "a page, a script, an image, an unlisted container and noise are no case",
        arguments: others)
    func nothingElse(bytes: [UInt8]) {
        #expect(InlineType.sniff(bytes) == nil)
    }

    @Test("a file cut anywhere in its header never traps", arguments: heads)
    func truncated(type: InlineType, bytes: [UInt8]) {
        for count in 0..<bytes.count {
            let found = InlineType.sniff(Array(bytes.prefix(count)))
            #expect(found == nil || found == type)
        }
        #expect(InlineType.sniff([0x1A, 0x45, 0xDF, 0xA3] + [UInt8](repeating: 0xFF, count: 60)) == nil)
    }

    @Test("no case is a type a browser runs or renders as a page")
    func contentTypes() {
        #expect(
            InlineType.allCases.map { $0.contentType.serialize() } == [
                "video/mp4", "video/webm", "audio/mp4", "audio/mpeg", "audio/wav", "audio/ogg",
                "application/pdf",
            ])
        #expect(InlineType.allCases.map(\.kind) == [.video, .video, .audio, .audio, .audio, .audio, .pdf])
    }

    @Test("a private file's inline type is its stored content type, matched exactly")
    func inlineTypeOfAFile() {
        func file(_ type: HTTPMediaType) -> PrivateAttachment {
            PrivateAttachment(key: .random(), filename: "a", contentType: type, byteSize: 1)
        }
        for type in InlineType.allCases {
            #expect(file(type.contentType).inlineType == type)
        }
        for type in [
            HTTPMediaType.html, .svg, .binary, .zip, .init(type: "text", subType: "javascript"), .any,
            .init(type: "video", subType: "*"),
            .init(type: "video", subType: "mp4", parameters: ["codecs": "avc1"]),
        ] {
            #expect(file(type).inlineType == nil)
        }
    }

    @Test(
        "a stored type spelled in another case or with a parameter is not a listed one",
        arguments: [
            ("video/mp4", InlineType.mp4), ("Video/MP4", nil), ("video/mp4; codecs=avc1", nil),
        ] as [(String, InlineType?)])
    func decodedType(stored: String, expected: InlineType?) throws {
        let json = """
            {"key": "\(AttachmentKey.random().description)", "filename": "a", "contentType": "\(stored)", \
            "byteSize": 1}
            """
        let file = try JSONDecoder().decode(PrivateAttachment.self, from: Data(json.utf8))
        #expect(file.inlineType == expected)
    }

    @Test(
        "a Range header reads as one part, the whole file, or unsatisfiable",
        arguments: rangeHeaders)
    func ranges(header: String, expected: ByteRange) {
        #expect(ByteRange(header: header, size: 10) == expected)
    }

    @Test("no range of an empty file is satisfiable")
    func emptyFile() {
        #expect(ByteRange(header: "bytes=0-", size: 0) == .unsatisfiable)
        #expect(ByteRange(header: "bytes=-1", size: 0) == .unsatisfiable)
    }
}

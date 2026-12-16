import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// The hand-written header reader behind ADR 0069 decision 8 (#437): what a
/// file is comes from its leading bytes, never the client, and a header
/// declaring more than 40 megapixels is refused before anything is stored.
/// No MongoDB, no vips.
@Suite("Image sniffer")
struct ImageSnifferTests {
    /// Sniffs `bytes` written to a temporary file.
    private func sniff(_ bytes: [UInt8]) throws -> ImageSniffer.Sniffed {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(
            "cumulus-sniff-\(UUID().uuidString)")
        try Data(bytes).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try ImageSniffer.sniff(atPath: file.path)
    }

    private func refusal(_ bytes: [UInt8]) -> AttachmentRefused? {
        do {
            _ = try sniff(bytes)
            return nil
        } catch let refused as AttachmentRefused {
            return refused
        } catch {
            Issue.record("unexpected \(error)")
            return nil
        }
    }

    @Test("the four test images sniff as their type and size")
    func fourTypes() throws {
        #expect(try sniff(TestImages.jpeg) == .init(type: .jpeg, width: 2, height: 3))
        #expect(try sniff(TestImages.png) == .init(type: .png, width: 2, height: 3))
        #expect(try sniff(TestImages.gif) == .init(type: .gif, width: 2, height: 3))
        #expect(try sniff(TestImages.webp) == .init(type: .webp, width: 2, height: 3))
        #expect(
            try sniff(TestImages.webpLosslessHeader(width: 640, height: 480))
                == .init(type: .webp, width: 640, height: 480))
        #expect(
            try sniff(TestImages.webpExtendedHeader(width: 4000, height: 3000))
                == .init(type: .webp, width: 4000, height: 3000))
        #expect(
            try sniff(TestImages.webpLossyHeader(width: 1200, height: 800))
                == .init(type: .webp, width: 1200, height: 800))
        #expect(
            try sniff(TestImages.gifHeader(width: 300, height: 200))
                == .init(type: .gif, width: 300, height: 200))
        #expect(
            try sniff(TestImages.jpegHeader(width: 6000, height: 4000))
                == .init(type: .jpeg, width: 6000, height: 4000))
    }

    @Test("the type comes from the bytes: HTML named .png is not an image, a PNG named .txt is a PNG")
    func contentTypeIsSniffedNotDeclared() async throws {
        let html = Array("<!DOCTYPE html><html><body><script>alert(1)</script></body></html>".utf8)
        #expect(refusal(html) == .notAnImage)
        try await withApp { app in
            let root = try app.cumulus.attachments.configureTemporaryRoot()
            await #expect(throws: AttachmentRefused.notAnImage) {
                try await app.cumulus.attachments.store(Data(html), filename: "x.png", accepting: .images)
            }
            // An upload whose declared type and name both lie.
            let spool = root + "tmp/uploads/"
            try FileManager.default.createDirectory(atPath: spool, withIntermediateDirectories: true)
            let path = spool + "0123456789abcdef0123456789abcdef"
            try Data(TestImages.png).write(to: URL(fileURLWithPath: path))
            let upload = UploadedFile(
                filename: "x.txt", declaredContentType: "text/html", byteCount: TestImages.png.count,
                spoolPath: path)
            let stored = try await app.cumulus.attachments.store(upload, accepting: .images)
            #expect(stored.contentType == .png)
            #expect(stored.filename == "x.txt")
            #expect(stored.url.description.hasSuffix("/original.png"))
        }
    }

    @Test("SVG, PDF, HEIC and an empty file are refused")
    func svgRefusedAsImage() {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>"#
        #expect(refusal(Array(svg.utf8)) == .notAnImage)
        #expect(refusal(Array((#"<?xml version="1.0" encoding="UTF-8"?>"# + "\n" + svg).utf8)) == .notAnImage)
        #expect(refusal(Array("%PDF-1.7\n%âãÏÓ\n1 0 obj".utf8)) == .notAnImage)
        var heic: [UInt8] = [0x00, 0x00, 0x00, 0x18]
        heic += Array("ftypheic".utf8)
        heic += [0, 0, 0, 0]
        heic += Array("mif1heic".utf8)
        #expect(refusal(heic) == .notAnImage)
        #expect(refusal([]) == .empty)
    }

    @Test("a header declaring more than 40 megapixels is refused, at store, with nothing written")
    func pixelBombRefusedBeforeVips() async throws {
        let bomb = TestImages.pngHeader(width: 50_000, height: 50_000)
        #expect(bomb.count < 100)
        #expect(refusal(bomb) == .tooManyPixels)
        #expect(refusal(TestImages.gifHeader(width: 65_535, height: 65_535)) == .tooManyPixels)
        #expect(refusal(TestImages.webpExtendedHeader(width: 50_000, height: 50_000)) == .tooManyPixels)
        #expect(refusal(TestImages.webpLosslessHeader(width: 16_384, height: 16_384)) == .tooManyPixels)
        #expect(refusal(TestImages.jpegHeader(width: 65_535, height: 65_535)) == .tooManyPixels)
        // u32 × u32 overflows Int: reported as too many, not a trap.
        #expect(refusal(TestImages.pngHeader(width: .max, height: .max)) == .tooManyPixels)
        // Exactly 40,000,000 passes; one more does not.
        #expect(try sniff(TestImages.pngHeader(width: 8_000, height: 5_000)).width == 8_000)
        #expect(refusal(TestImages.pngHeader(width: 40_000_001, height: 1)) == .tooManyPixels)

        try await withApp { app in
            let root = try app.cumulus.attachments.configureTemporaryRoot()
            await #expect(throws: AttachmentRefused.tooManyPixels) {
                try await app.cumulus.attachments.store(Data(bomb), filename: "bomb.png", accepting: .images)
            }
            #expect(contents(root + "public/").isEmpty)
            #expect(contents(root + "tmp/uploads/").isEmpty)
        }
    }

    @Test("truncated headers and zero dimensions are not images")
    func truncatedAndZero() {
        #expect(refusal(Array(TestImages.png.prefix(20))) == .notAnImage)
        #expect(refusal(Array(TestImages.png.prefix(8))) == .notAnImage)
        #expect(refusal(Array(TestImages.gif.prefix(8))) == .notAnImage)
        #expect(refusal(Array(TestImages.webp.prefix(20))) == .notAnImage)
        #expect(refusal(Array(TestImages.webpLosslessHeader(width: 2, height: 2).prefix(22))) == .notAnImage)
        #expect(refusal(Array(TestImages.jpeg.prefix(3))) == .notAnImage)
        #expect(refusal(Array(TestImages.jpeg.prefix(160))) == .notAnImage)
        #expect(refusal(TestImages.pngHeader(width: 0, height: 5)) == .notAnImage)
        #expect(refusal(TestImages.gifHeader(width: 5, height: 0)) == .notAnImage)
        #expect(refusal(TestImages.jpegHeader(width: 0, height: 5)) == .notAnImage)
        #expect(refusal(TestImages.webpLossyHeader(width: 0, height: 5)) == .notAnImage)
        // A PNG signature whose first chunk is not IHDR.
        var noIHDR = TestImages.png
        noIHDR.replaceSubrange(12..<16, with: Array("IDAT".utf8))
        #expect(refusal(noIHDR) == .notAnImage)
        // A RIFF that is not WebP, and a WebP chunk that is none of the three.
        var wave = TestImages.webp
        wave.replaceSubrange(8..<12, with: Array("WAVE".utf8))
        #expect(refusal(wave) == .notAnImage)
        var unknown = TestImages.webp
        unknown.replaceSubrange(12..<16, with: Array("ALPH".utf8))
        #expect(refusal(unknown) == .notAnImage)
        // A VP8 frame without its start code.
        var noStart = TestImages.webp
        noStart[23] = 0
        #expect(refusal(noStart) == .notAnImage)
    }

    @Test("the JPEG walk stops at a scan, an end of image or a bad length before any frame header")
    func jpegWalkStops() {
        #expect(
            refusal([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x08] + [UInt8](repeating: 0, count: 40)) == .notAnImage)
        #expect(refusal([0xFF, 0xD8, 0xFF, 0xD9]) == .notAnImage)
        #expect(
            refusal([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x01] + [UInt8](repeating: 0, count: 40)) == .notAnImage)
        // A Huffman table (C4) is not a frame header; the frame after it is read.
        let huffmanFirst: [UInt8] =
            [0xFF, 0xD8, 0xFF, 0xC4, 0x00, 0x04, 0x00, 0x00]
            + Array(TestImages.jpegHeader(width: 5, height: 7).dropFirst(2))
        #expect(refusal(huffmanFirst) == nil)
        // Fill bytes and restart markers before a frame header are skipped.
        let filled: [UInt8] =
            [0xFF, 0xD8, 0xFF, 0xFF, 0xFF, 0xD0]
            + Array(TestImages.jpegHeader(width: 5, height: 7).dropFirst(2))
        #expect(refusal(filled) == nil)
        // Not a marker where one must be.
        #expect(refusal([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00, 0x12, 0x34]) == .notAnImage)
    }

    @Test("the JPEG walk reads past 300 KB of metadata, and gives up after 256 markers")
    func jpegMarkerBound() throws {
        let deep = TestImages.jpegHeader(
            width: 4_000, height: 3_000, metadataSegments: 5, segmentPayload: 65_533)
        #expect(deep.count > 300_000)
        #expect(try sniff(deep) == .init(type: .jpeg, width: 4_000, height: 3_000))
        #expect(ImageSniffer.jpegMarkerLimit == 256)
        let atLimit = TestImages.jpegHeader(width: 2, height: 2, metadataSegments: 255)
        #expect(try sniff(atLimit).width == 2)
        let past = TestImages.jpegHeader(width: 2, height: 2, metadataSegments: 256)
        #expect(refusal(past) == .notAnImage)
    }
}

/// The names in `directory`; empty when it does not exist.
private func contents(_ directory: String) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
}

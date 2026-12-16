#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// Reads a file's leading bytes and header dimensions, hand-written with no
/// decoder (ADR 0069 decision 8): what type it is, and whether it declares
/// more than 40 megapixels. A security boundary: vips never sees a file this
/// refuses.
///
/// It reads from an open descriptor with positioned reads, never the whole
/// file. Only the JPEG walk reads past the first 30 bytes, seeking from
/// segment header to segment header.
///
/// | Type | Magic | Dimensions |
/// |---|---|---|
/// | PNG | `89 50 4E 47 0D 0A 1A 0A` | `IHDR` at 12; width BE u32 at 16, height at 20 |
/// | GIF | `GIF87a` / `GIF89a` | logical screen: width LE u16 at 6, height at 8 |
/// | WebP | `RIFF` at 0, `WEBP` at 8 | `VP8 `, `VP8L` or `VP8X` at 12 |
/// | JPEG | `FF D8 FF` | the first `SOFn` frame header |
enum ImageSniffer {
    /// What a readable header says.
    struct Sniffed: Equatable {
        var type: ImageType
        var width: Int
        var height: Int
    }

    /// The most pixels an image may declare: 40 megapixels, exactly
    /// 40,000,000 allowed (ADR 0082 decision 13). A 24 MP phone photo fits;
    /// a 50000×50000 PNG bomb does not.
    static let pixelLimit = 40_000_000

    /// The most JPEG markers the walk reads before it gives up as
    /// `notAnImage`. EXIF, XMP, ICC and Photoshop segments come before the
    /// frame header, each at most 64 KiB; a photo with a large ICC profile
    /// split over many `APP2` segments has a few dozen. 256 markers reach
    /// past 16 MiB of metadata, while each costs one 4-byte read, so a
    /// hostile file cannot make the walk long.
    static let jpegMarkerLimit = 256

    /// The most `FF` fill bytes the JPEG walk skips in total. Encoders
    /// rarely write any; this bounds a file made of nothing else.
    static let jpegFillLimit = 65_536

    /// Sniffs the file at `path`. Throws ``AttachmentRefused`` for anything
    /// that is not one of the four types or declares too many pixels, and
    /// ``AttachmentError/writeFailed(path:reason:)`` when the file cannot be
    /// opened (a spool file the store itself wrote).
    static func sniff(atPath path: String) throws -> Sniffed {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw AttachmentError.writeFailed(path: path, reason: String(cString: strerror(errno)))
        }
        defer { close(descriptor) }
        return try sniff(descriptor: descriptor)
    }

    /// Sniffs the open file `descriptor`, reading from offset 0.
    static func sniff(descriptor: Int32) throws(AttachmentRefused) -> Sniffed {
        let file = File(descriptor: descriptor)
        let head = file.read(at: 0, count: 32)
        guard !head.isEmpty else { throw .empty }
        let sniffed: Sniffed
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            sniffed = try png(head)
        } else if head.starts(with: Array("GIF87a".utf8)) || head.starts(with: Array("GIF89a".utf8)) {
            sniffed = try gif(head)
        } else if head.count >= 12, head[0..<4].elementsEqual("RIFF".utf8),
            head[8..<12].elementsEqual("WEBP".utf8)
        {
            sniffed = try webp(head)
        } else if head.starts(with: [0xFF, 0xD8, 0xFF]) {
            sniffed = try jpeg(file)
        } else {
            throw .notAnImage
        }
        guard sniffed.width > 0, sniffed.height > 0 else { throw .notAnImage }
        let (pixels, overflow) = sniffed.width.multipliedReportingOverflow(by: sniffed.height)
        guard !overflow, pixels <= pixelLimit else { throw .tooManyPixels }
        return sniffed
    }

    // MARK: Formats

    private static func png(_ head: [UInt8]) throws(AttachmentRefused) -> Sniffed {
        guard head.count >= 24, head[12..<16].elementsEqual("IHDR".utf8) else { throw .notAnImage }
        return Sniffed(
            type: .png, width: Int(bigEndian32(head, at: 16)), height: Int(bigEndian32(head, at: 20)))
    }

    private static func gif(_ head: [UInt8]) throws(AttachmentRefused) -> Sniffed {
        guard head.count >= 10 else { throw .notAnImage }
        return Sniffed(type: .gif, width: littleEndian16(head, at: 6), height: littleEndian16(head, at: 8))
    }

    private static func webp(_ head: [UInt8]) throws(AttachmentRefused) -> Sniffed {
        guard head.count >= 16 else { throw .notAnImage }
        switch String(decoding: head[12..<16], as: UTF8.self) {
        case "VP8 ":
            guard head.count >= 30, head[23] == 0x9D, head[24] == 0x01, head[25] == 0x2A else {
                throw .notAnImage
            }
            return Sniffed(
                type: .webp, width: littleEndian16(head, at: 26) & 0x3FFF,
                height: littleEndian16(head, at: 28) & 0x3FFF)
        case "VP8L":
            guard head.count >= 25, head[20] == 0x2F else { throw .notAnImage }
            let bits =
                UInt32(head[21]) | UInt32(head[22]) << 8 | UInt32(head[23]) << 16 | UInt32(head[24]) << 24
            return Sniffed(
                type: .webp, width: Int(bits & 0x3FFF) + 1, height: Int((bits >> 14) & 0x3FFF) + 1)
        case "VP8X":
            guard head.count >= 30 else { throw .notAnImage }
            return Sniffed(
                type: .webp, width: littleEndian24(head, at: 24) + 1, height: littleEndian24(head, at: 27) + 1
            )
        default:
            throw .notAnImage
        }
    }

    /// Walks the segments from just after `FF D8` to the first frame header
    /// (`C0`–`CF` except `C4`, `C8`, `CC`). Reaching a scan (`DA`) or the
    /// end of image (`D9`) first, a length under 2, the end of the file, or
    /// ``jpegMarkerLimit`` markers is `notAnImage`.
    private static func jpeg(_ file: File) throws(AttachmentRefused) -> Sniffed {
        var offset = 2
        var fill = 0
        for _ in 0..<jpegMarkerLimit {
            let prefix = file.read(at: offset, count: 2)
            guard prefix.count == 2, prefix[0] == 0xFF else { throw .notAnImage }
            var marker = prefix[1]
            offset += 1
            // `FF` fill bytes before a marker: skipped, in bounded total.
            while marker == 0xFF {
                fill += 1
                guard fill <= jpegFillLimit else { throw .notAnImage }
                offset += 1
                guard let next = file.read(at: offset, count: 1).first else { throw .notAnImage }
                marker = next
            }
            offset += 1
            switch marker {
            case 0xD0...0xD7, 0x01:
                continue
            case 0xDA, 0xD9:
                throw .notAnImage
            default:
                break
            }
            let lengthBytes = file.read(at: offset, count: 2)
            guard lengthBytes.count == 2 else { throw .notAnImage }
            let length = Int(lengthBytes[0]) << 8 | Int(lengthBytes[1])
            guard length >= 2 else { throw .notAnImage }
            if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) {
                guard length >= 7 else { throw .notAnImage }
                let frame = file.read(at: offset + 2, count: 5)
                guard frame.count == 5 else { throw .notAnImage }
                let height = Int(frame[1]) << 8 | Int(frame[2])
                let width = Int(frame[3]) << 8 | Int(frame[4])
                return Sniffed(type: .jpeg, width: width, height: height)
            }
            offset += length
        }
        throw .notAnImage
    }

    // MARK: Bytes

    private static func bigEndian32(_ bytes: [UInt8], at index: Int) -> UInt32 {
        UInt32(bytes[index]) << 24 | UInt32(bytes[index + 1]) << 16 | UInt32(bytes[index + 2]) << 8
            | UInt32(bytes[index + 3])
    }

    private static func littleEndian16(_ bytes: [UInt8], at index: Int) -> Int {
        Int(bytes[index]) | Int(bytes[index + 1]) << 8
    }

    private static func littleEndian24(_ bytes: [UInt8], at index: Int) -> Int {
        Int(bytes[index]) | Int(bytes[index + 1]) << 8 | Int(bytes[index + 2]) << 16
    }

    /// Positioned reads from one descriptor.
    private struct File {
        let descriptor: Int32

        /// Up to `count` bytes at `offset`; fewer at the end of the file, and
        /// none on a read error.
        func read(at offset: Int, count: Int) -> [UInt8] {
            guard offset >= 0, count > 0 else { return [] }
            var bytes = [UInt8](repeating: 0, count: count)
            var filled = 0
            while filled < count {
                let result = bytes.withUnsafeMutableBytes { buffer in
                    pread(descriptor, buffer.baseAddress! + filled, count - filled, off_t(offset + filled))
                }
                if result < 0, errno == EINTR { continue }
                guard result > 0 else { break }
                filled += result
            }
            return Array(bytes[0..<filled])
        }
    }
}

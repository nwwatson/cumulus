/// Tiny valid images and header-only builders for the framework's own
/// attachment tests (ADR 0069 decision 11: fixtures are generated, not
/// downloaded). `package`, not public: an app's tests bring their own
/// images (ADR 0082 decision 10).
///
/// The four images were made from one 2×3 PNG with `sips` and ImageMagick
/// (`-strip`) for JPEG and GIF and `cwebp` for WebP; each is 2 pixels wide
/// and 3 high and decodes in any viewer.
package enum TestImages {
    /// A 2×3 baseline JPEG (JFIF, no metadata), 286 bytes.
    package static let jpeg: [UInt8] = [
        0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00,
        0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0xFF, 0xDB, 0x00, 0x43, 0x00, 0x03, 0x02, 0x02,
        0x03, 0x02, 0x02, 0x03, 0x03, 0x03, 0x03, 0x04, 0x03, 0x03, 0x04, 0x05, 0x08, 0x05,
        0x05, 0x04, 0x04, 0x05, 0x0A, 0x07, 0x07, 0x06, 0x08, 0x0C, 0x0A, 0x0C, 0x0C, 0x0B,
        0x0A, 0x0B, 0x0B, 0x0D, 0x0E, 0x12, 0x10, 0x0D, 0x0E, 0x11, 0x0E, 0x0B, 0x0B, 0x10,
        0x16, 0x10, 0x11, 0x13, 0x14, 0x15, 0x15, 0x15, 0x0C, 0x0F, 0x17, 0x18, 0x16, 0x14,
        0x18, 0x12, 0x14, 0x15, 0x14, 0xFF, 0xDB, 0x00, 0x43, 0x01, 0x03, 0x04, 0x04, 0x05,
        0x04, 0x05, 0x09, 0x05, 0x05, 0x09, 0x14, 0x0D, 0x0B, 0x0D, 0x14, 0x14, 0x14, 0x14,
        0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14,
        0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14,
        0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14, 0x14,
        0x14, 0x14, 0x14, 0x14, 0xFF, 0xC0, 0x00, 0x11, 0x08, 0x00, 0x03, 0x00, 0x02, 0x03,
        0x01, 0x11, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01, 0xFF, 0xC4, 0x00, 0x14, 0x00,
        0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x08, 0xFF, 0xC4, 0x00, 0x14, 0x10, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xC4, 0x00,
        0x15, 0x01, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x07, 0x09, 0xFF, 0xC4, 0x00, 0x14, 0x11, 0x01, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0xFF, 0xDA, 0x00, 0x0C, 0x03, 0x01, 0x00, 0x02, 0x11, 0x03, 0x11, 0x00, 0x3F, 0x00,
        0x3A, 0x03, 0x15, 0x4D, 0xFF, 0xD9,
    ]

    /// A 2×3 RGB PNG, 73 bytes.
    package static let png: [UInt8] = [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
        0x44, 0x52, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x03, 0x08, 0x02, 0x00, 0x00,
        0x00, 0x36, 0x88, 0x49, 0xD6, 0x00, 0x00, 0x00, 0x10, 0x49, 0x44, 0x41, 0x54, 0x78,
        0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x44, 0x0C, 0x28, 0x14, 0x00, 0x44, 0xD0, 0x05,
        0xFB, 0xA4, 0xCF, 0xDE, 0x80, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
    ]

    /// A 2×3 GIF87a, 49 bytes.
    package static let gif: [UInt8] = [
        0x47, 0x49, 0x46, 0x38, 0x37, 0x61, 0x02, 0x00, 0x03, 0x00, 0x91, 0x00, 0x00, 0x00,
        0x00, 0x00, 0xFF, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x21, 0xF9, 0x04,
        0x04, 0x00, 0x00, 0x00, 0x00, 0x2C, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x03, 0x00,
        0x00, 0x02, 0x02, 0x8C, 0x5F, 0x00, 0x3B,
    ]

    /// A 2×3 lossy WebP (`VP8 `), 68 bytes.
    package static let webp: [UInt8] = [
        0x52, 0x49, 0x46, 0x46, 0x3C, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50, 0x56, 0x50,
        0x38, 0x20, 0x30, 0x00, 0x00, 0x00, 0xD0, 0x01, 0x00, 0x9D, 0x01, 0x2A, 0x02, 0x00,
        0x03, 0x00, 0x02, 0x00, 0x34, 0x25, 0xA0, 0x02, 0x74, 0xBA, 0x01, 0xF8, 0x00, 0x03,
        0xB0, 0x00, 0xFE, 0xF0, 0xC4, 0x0B, 0xFF, 0x20, 0xB9, 0x61, 0x75, 0xC8, 0xD7, 0xFF,
        0x20, 0x3F, 0xE4, 0x07, 0xFC, 0x80, 0xFF, 0xF8, 0xF2, 0x00, 0x00, 0x00,
    ]

    /// A PNG signature and `IHDR` declaring `width` × `height`, and nothing
    /// more: under 100 bytes however large it claims to be. The CRC is not
    /// computed; the sniffer does not read it.
    package static func pngHeader(width: UInt32, height: UInt32) -> [UInt8] {
        // Built a part at a time: one long `+` chain of arrays is more than
        // Swift 6.2's type checker solves in reasonable time.
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D]
        bytes += Array("IHDR".utf8)
        bytes += bigEndian(width)
        bytes += bigEndian(height)
        bytes += [0x08, 0x02, 0x00, 0x00, 0x00]
        bytes += [0, 0, 0, 0]
        return bytes
    }

    /// A GIF89a header and logical screen declaring `width` × `height`.
    package static func gifHeader(width: UInt16, height: UInt16) -> [UInt8] {
        var bytes: [UInt8] = Array("GIF89a".utf8)
        bytes += littleEndian(UInt32(width), bytes: 2)
        bytes += littleEndian(UInt32(height), bytes: 2)
        bytes += [0x00, 0x00, 0x00, 0x3B]
        return bytes
    }

    /// A WebP `VP8X` header declaring `width` × `height` (each 1…2^24).
    package static func webpExtendedHeader(width: Int, height: Int) -> [UInt8] {
        var bytes = riff(size: 22, chunk: "VP8X", chunkSize: 10)
        bytes += [0, 0, 0, 0]
        bytes += littleEndian(UInt32(width - 1), bytes: 3)
        bytes += littleEndian(UInt32(height - 1), bytes: 3)
        return bytes
    }

    /// A WebP `VP8L` header declaring `width` × `height` (each 1…16384).
    package static func webpLosslessHeader(width: Int, height: Int) -> [UInt8] {
        let bits = UInt32(width - 1) | UInt32(height - 1) << 14
        var bytes = riff(size: 18, chunk: "VP8L", chunkSize: 5)
        bytes += [0x2F]
        bytes += littleEndian(bits, bytes: 4)
        bytes += [0, 0, 0]
        return bytes
    }

    /// A WebP `VP8 ` header declaring `width` × `height` (each 1…16383).
    package static func webpLossyHeader(width: Int, height: Int) -> [UInt8] {
        var bytes = riff(size: 22, chunk: "VP8 ", chunkSize: 10)
        bytes += [0x00, 0x00, 0x00, 0x9D, 0x01, 0x2A]
        bytes += littleEndian(UInt32(width), bytes: 2)
        bytes += littleEndian(UInt32(height), bytes: 2)
        return bytes
    }

    /// A JPEG of `metadataSegments` `APP1` segments, each with
    /// `segmentPayload` zero bytes (at most 65,533), then a baseline frame
    /// header (`SOF0`) declaring `width` × `height`, then the end of image.
    package static func jpegHeader(
        width: UInt16, height: UInt16, metadataSegments: Int = 0, segmentPayload: Int = 16
    ) -> [UInt8] {
        var bytes: [UInt8] = [0xFF, 0xD8]
        for _ in 0..<metadataSegments {
            bytes += [0xFF, 0xE1]
            bytes += bigEndian16(UInt16(segmentPayload + 2))
            bytes += [UInt8](repeating: 0, count: segmentPayload)
        }
        bytes += [0xFF, 0xC0, 0x00, 0x11, 0x08]
        bytes += bigEndian16(height)
        bytes += bigEndian16(width)
        bytes += [0x03, 0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01]
        bytes += [0xFF, 0xD9]
        return bytes
    }

    /// `jpeg` with an EXIF `APP1` segment inserted after its `FF D8`: what a
    /// phone photo carries and a variant must not keep (#438). The segment is
    /// a little-endian TIFF block whose first IFD holds `orientation` (tag
    /// `0x0112`), `marker` as the Artist (`0x013B`) and a pointer
    /// (`0x8825`) to a GPS IFD holding a latitude of 51° 30′ N.
    package static func jpegWithExif(_ jpeg: [UInt8], orientation: UInt16, marker: String) -> [UInt8] {
        var bytes = Array(jpeg.prefix(2))
        bytes += exifSegment(orientation: orientation, marker: marker)
        bytes += jpeg.dropFirst(2)
        return bytes
    }

    /// The `APP1` segment ``jpegWithExif(_:orientation:marker:)`` inserts.
    package static func exifSegment(orientation: UInt16, marker: String) -> [UInt8] {
        // Built a statement at a time, as `pngHeader` is: Swift 6.2 does not
        // finish type-checking a long `+` chain of arrays.
        var artist = Array(marker.utf8)
        artist += [0]
        // Offsets are from the start of the TIFF header: 8 bytes of header,
        // then IFD0 (a count, three 12-byte entries, the next-IFD offset).
        let artistOffset = 8 + 2 + 3 * 12 + 4
        let gpsOffset = (artistOffset + artist.count + 1) / 2 * 2
        let latitudeOffset = gpsOffset + 2 + 2 * 12 + 4
        var tiff: [UInt8] = Array("II".utf8)
        tiff += littleEndian(42, bytes: 2)
        tiff += littleEndian(8, bytes: 4)
        tiff += littleEndian(3, bytes: 2)
        tiff += ifdEntry(tag: 0x0112, type: 3, count: 1, value: UInt32(orientation))
        tiff += ifdEntry(tag: 0x013B, type: 2, count: UInt32(artist.count), value: UInt32(artistOffset))
        tiff += ifdEntry(tag: 0x8825, type: 4, count: 1, value: UInt32(gpsOffset))
        tiff += littleEndian(0, bytes: 4)
        tiff += artist
        tiff += [UInt8](repeating: 0, count: gpsOffset - tiff.count)
        // The GPS IFD: GPSLatitudeRef "N" (inline) and GPSLatitude, three
        // rationals after it.
        tiff += littleEndian(2, bytes: 2)
        tiff += ifdEntry(tag: 0x0001, type: 2, count: 2, value: UInt32(UInt8(ascii: "N")))
        tiff += ifdEntry(tag: 0x0002, type: 5, count: 3, value: UInt32(latitudeOffset))
        tiff += littleEndian(0, bytes: 4)
        for degrees: UInt32 in [51, 30, 0] {
            tiff += littleEndian(degrees, bytes: 4)
            tiff += littleEndian(1, bytes: 4)
        }
        var segment: [UInt8] = [0xFF, 0xE1]
        segment += bigEndian16(UInt16(2 + 6 + tiff.count))
        segment += Array("Exif".utf8)
        segment += [0, 0]
        segment += tiff
        return segment
    }

    /// One 12-byte little-endian IFD entry; `value` is the value itself
    /// when it fits in four bytes, else the offset of its data.
    private static func ifdEntry(tag: UInt16, type: UInt16, count: UInt32, value: UInt32) -> [UInt8] {
        var bytes = littleEndian(UInt32(tag), bytes: 2)
        bytes += littleEndian(UInt32(type), bytes: 2)
        bytes += littleEndian(count, bytes: 4)
        bytes += littleEndian(value, bytes: 4)
        return bytes
    }

    /// `RIFF`, the little-endian RIFF `size`, `WEBP`, then the first chunk's
    /// FourCC `chunk` and its little-endian `chunkSize`.
    private static func riff(size: UInt32, chunk: String, chunkSize: UInt32) -> [UInt8] {
        var bytes: [UInt8] = Array("RIFF".utf8)
        bytes += littleEndian(size, bytes: 4)
        bytes += Array("WEBP".utf8)
        bytes += Array(chunk.utf8)
        bytes += littleEndian(chunkSize, bytes: 4)
        return bytes
    }

    private static func bigEndian(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }

    private static func bigEndian16(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    private static func littleEndian(_ value: UInt32, bytes: Int) -> [UInt8] {
        (0..<bytes).map { UInt8(value >> (8 * UInt32($0)) & 0xFF) }
    }
}

import Foundation
import Vapor

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// The types of private file a browser may show on the site instead of
/// downloading: video and audio it plays, and PDFs it opens in its own
/// viewer (ADR 0092 decision 2).
///
/// Rails analogue: `config.active_storage.content_types_allowed_inline`.
/// Where it differs: Rails' list is an array of strings an app may add
/// `text/html` to; this is a closed enum, so an uploaded page, SVG or
/// script can never be sent as something that runs on the site's origin.
/// QuickTime (`.mov`) is not a case, because not every browser plays it.
///
/// ```swift
/// switch bodyFile.file.inlineType?.kind {
/// case .video: …  // <video controls src="…">
/// case .audio: …  // <audio controls src="…">
/// case .pdf: …    // a link to a route that calls `serve`
/// case nil: …     // a link to a route that calls `download`
/// }
/// ```
public enum InlineType: Sendable, Hashable, CaseIterable {
    case mp4, webm
    case m4a, mp3, wav, ogg
    case pdf

    /// How a page shows a file of this type.
    public enum Kind: Sendable, Hashable, CaseIterable {
        /// Plays in a `<video>` element.
        case video
        /// Plays in an `<audio>` element.
        case audio
        /// Opens in the browser's PDF viewer.
        case pdf
    }

    /// How a page shows a file of this type.
    public var kind: Kind {
        switch self {
        case .mp4, .webm: .video
        case .m4a, .mp3, .wav, .ogg: .audio
        case .pdf: .pdf
        }
    }

    /// The `Content-Type` ``AttachmentStore/serve(_:)`` sends.
    public var contentType: HTTPMediaType {
        switch self {
        case .mp4: HTTPMediaType(type: "video", subType: "mp4")
        case .webm: HTTPMediaType(type: "video", subType: "webm")
        case .m4a: HTTPMediaType(type: "audio", subType: "mp4")
        case .mp3: HTTPMediaType(type: "audio", subType: "mpeg")
        case .wav: HTTPMediaType(type: "audio", subType: "wav")
        case .ogg: HTTPMediaType(type: "audio", subType: "ogg")
        case .pdf: HTTPMediaType(type: "application", subType: "pdf")
        }
    }

    /// The case whose content type is exactly `contentType` as stored;
    /// `nil` for one with parameters, a wildcard or any other type.
    init?(storedContentType: String) {
        guard let match = Self.allCases.first(where: { $0.contentType.serialize() == storedContentType })
        else { return nil }
        self = match
    }

    // MARK: Sniffing

    /// How much of a file ``sniff(_:)`` looks at.
    static let sniffedByteCount = 256

    /// The case whose signature the file at `path` starts with, or `nil`.
    /// Throws ``AttachmentError/writeFailed(path:reason:)`` when the file, a
    /// spool file the framework wrote, cannot be opened.
    static func sniff(atPath path: String) throws(AttachmentError) -> InlineType? {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw .writeFailed(path: path, reason: String(cString: strerror(errno)))
        }
        defer { close(descriptor) }
        return sniff(ImageSniffer.File(descriptor: descriptor).read(at: 0, count: sniffedByteCount))
    }

    /// The case whose signature `head`, a file's first bytes, carries.
    ///
    /// It only chooses a label. A file made to match one is sent as that
    /// type with `nosniff`, and no case is a page, script or style type, so
    /// fooling it gains nothing (ADR 0092 decision 3).
    static func sniff(_ head: [UInt8]) -> InlineType? {
        if head.starts(with: "%PDF-".utf8) { return .pdf }
        if head.starts(with: "OggS".utf8) { return .ogg }
        if head.count >= 12, head.starts(with: "RIFF".utf8), head[8..<12].elementsEqual("WAVE".utf8) {
            return .wav
        }
        if head.count >= 12, head[4..<8].elementsEqual("ftyp".utf8) {
            let brand = String(decoding: head[8..<12], as: UTF8.self)
            if brand == "M4A " { return .m4a }
            return mp4Brands.contains(brand) ? .mp4 : nil
        }
        if head.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) {
            return matroskaDocType(head) == "webm" ? .webm : nil
        }
        if isMP3(head) { return .mp3 }
        return nil
    }

    /// The `ftyp` major brands sent as `video/mp4`. `qt  ` (QuickTime) and
    /// the HEIF image brands are left out.
    private static let mp4Brands: Set<String> = [
        "isom", "iso2", "iso3", "iso4", "iso5", "iso6", "iso7", "iso8", "iso9", "mp41", "mp42", "avc1",
        "dash",
        "M4V ", "MSNV",
    ]

    /// An ID3v2 tag, or an MPEG audio frame header for layer III.
    private static func isMP3(_ head: [UInt8]) -> Bool {
        if head.count >= 10, head.starts(with: "ID3".utf8) {
            // Major version 2 to 4, and a size whose bytes keep bit 7 clear.
            return (2...4).contains(head[3]) && head[6..<10].allSatisfy { $0 < 0x80 }
        }
        guard head.count >= 4, head[0] == 0xFF, head[1] & 0xE0 == 0xE0 else { return false }
        let version = (head[1] >> 3) & 0b11
        let layer = (head[1] >> 1) & 0b11
        let bitrate = head[2] >> 4
        let sampleRate = (head[2] >> 2) & 0b11
        return version != 0b01 && layer == 0b01 && bitrate != 0 && bitrate != 0b1111 && sampleRate != 0b11
    }

    /// The `DocType` in an EBML header, which says WebM apart from other
    /// Matroska files; `nil` when it is not within `head`.
    private static func matroskaDocType(_ head: [UInt8]) -> String? {
        guard let (_, body) = variableInteger(head, at: 4) else { return nil }
        var offset = body
        while offset + 2 <= head.count {
            // Every element id in the EBML header is two bytes, except
            // Void (EC) and CRC-32 (BF), which are one.
            let isShort = head[offset] == 0xEC || head[offset] == 0xBF
            let isDocType = head[offset] == 0x42 && head[offset + 1] == 0x82
            guard let (size, start) = variableInteger(head, at: offset + (isShort ? 1 : 2)),
                size <= head.count - start
            else { return nil }
            if isDocType {
                return String(decoding: head[start..<(start + size)].prefix { $0 != 0 }, as: UTF8.self)
            }
            offset = start + size
        }
        return nil
    }

    /// The EBML variable-length size at `offset` and the offset after it.
    private static func variableInteger(_ bytes: [UInt8], at offset: Int) -> (value: Int, next: Int)? {
        guard offset < bytes.count, bytes[offset] != 0 else { return nil }
        let length = bytes[offset].leadingZeroBitCount + 1
        guard offset + length <= bytes.count else { return nil }
        var value = Int(bytes[offset]) & (0xFF >> length)
        for index in 1..<length {
            value = value << 8 | Int(bytes[offset + index])
        }
        return (value, offset + length)
    }
}

extension PrivateAttachment {
    /// How a browser may show this file, or `nil` when it is only ever
    /// downloaded (ADR 0092 decision 2). Read from the stored content type.
    public var inlineType: InlineType? { InlineType(storedContentType: contentType.serialize()) }
}

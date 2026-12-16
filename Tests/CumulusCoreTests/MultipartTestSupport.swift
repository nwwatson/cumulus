import Foundation
import Testing
import Vapor

@testable import CumulusCore

/// Hand-built `multipart/form-data` bodies, for the reader's own tests and
/// for malformed requests `TestBrowser.multipart` will not build. Never
/// parsed with MultipartKit's `FormDataDecoder` (ADR 0069 decision 5).
enum MultipartFixture {
    /// One part as a browser writes it.
    struct Part: Sendable {
        var name: String?
        var filename: String?
        var contentType: String?
        var body: [UInt8]
        /// False for a part with no `Content-Disposition` at all.
        var hasDisposition = true
        /// Header lines written after `Content-Type`, each without its CRLF.
        var extraHeaders: [String] = []
    }

    static func text(_ name: String, _ value: String) -> Part {
        Part(name: name, filename: nil, contentType: nil, body: Array(value.utf8))
    }

    static func file(
        _ name: String, filename: String = "photo.png", contentType: String? = "image/png", bytes: [UInt8]
    ) -> Part {
        Part(name: name, filename: filename, contentType: contentType, body: bytes)
    }

    /// What a browser sends for a file input left empty.
    static func emptyFile(_ name: String) -> Part {
        Part(name: name, filename: "", contentType: "application/octet-stream", body: [])
    }

    /// The whole body: each part, then the closing delimiter and a CRLF.
    static func body(_ parts: [Part], boundary: String = "x") -> [UInt8] {
        var bytes: [UInt8] = []
        for part in parts {
            bytes += Array("--\(boundary)\r\n".utf8)
            if part.hasDisposition {
                var disposition = "Content-Disposition: form-data"
                if let name = part.name { disposition += "; name=\"\(name)\"" }
                if let filename = part.filename { disposition += "; filename=\"\(filename)\"" }
                bytes += Array("\(disposition)\r\n".utf8)
            }
            if let contentType = part.contentType { bytes += Array("Content-Type: \(contentType)\r\n".utf8) }
            for line in part.extraHeaders { bytes += Array("\(line)\r\n".utf8) }
            bytes += Array("\r\n".utf8) + part.body + Array("\r\n".utf8)
        }
        return bytes + Array("--\(boundary)--\r\n".utf8)
    }

    /// The URL-encoded `body` as text parts: split on `&` and the first `=`,
    /// `+` read as a space, then percent-decoded. `nil` when a key or value
    /// does not percent-decode, or a pair has no `=`.
    static func parts(fromURLEncoded body: String) -> [Part]? {
        var parts: [Part] = []
        for pair in body.split(separator: "&") {
            let halves = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard halves.count == 2,
                let name = halves[0].replacingOccurrences(of: "+", with: " ").removingPercentEncoding,
                let value = halves[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding
            else { return nil }
            parts.append(text(name, value))
        }
        return parts
    }

    /// `bytes` as one chunk per element of `sizes` (the rest in a last chunk).
    static func chunks(_ bytes: [UInt8], splitAt offsets: [Int]) -> [ByteBuffer] {
        var result: [ByteBuffer] = []
        var start = 0
        for offset in offsets where offset > start && offset < bytes.count {
            result.append(ByteBuffer(bytes: bytes[start..<offset]))
            start = offset
        }
        result.append(ByteBuffer(bytes: bytes[start...]))
        return result
    }
}

/// `chunks` as the async sequence the reader takes.
func chunkStream(_ chunks: [ByteBuffer]) -> AsyncStream<ByteBuffer> {
    AsyncStream { continuation in
        for chunk in chunks { continuation.yield(chunk) }
        continuation.finish()
    }
}

/// A spool directory under the system temp dir, not yet created (the reader
/// makes it, with its parents), removed with its parent after `body`.
func withSpoolDirectory(_ body: (String) async throws -> Void) async throws {
    let parent = FileManager.default.temporaryDirectory
        .appendingPathComponent("cumulus-uploads-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: parent) }
    try await body(parent.appendingPathComponent("tmp/uploads", isDirectory: true).path + "/")
}

/// The names of the files in `directory`; empty when it does not exist.
func spoolContents(_ directory: String) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
}

/// Reads `bytes` with the multipart reader, in `chunks` pieces.
func readMultipart(
    _ bytes: [UInt8], boundary: String = "x", limit: Int = 10_485_760, spool: String,
    splitAt offsets: [Int] = []
) async throws -> MultipartBody {
    try await MultipartBody.read(
        chunkStream(MultipartFixture.chunks(bytes, splitAt: offsets)), boundary: boundary, limit: limit,
        spoolDirectory: spool)
}

/// Reads `parts` and decodes them as `T`, as `req.form` does on an upload
/// route; the spool files are removed afterwards.
func decodeMultipart<T: Decodable>(_: T.Type, _ parts: [MultipartFixture.Part], spool: String) async throws
    -> T
{
    let body = try await readMultipart(MultipartFixture.body(parts), spool: spool)
    defer { body.removeSpoolFiles() }
    return try FormDecoder.decode(T.self, from: body)
}

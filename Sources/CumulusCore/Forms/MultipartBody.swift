import Foundation
import Vapor

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// A `multipart/form-data` body an upload route has read (ADR 0069
/// decisions 4 and 5): its text parts in order, its file parts by name, and
/// every spool file it made.
///
/// Read once, before the form token, `_method`, the filters and the action;
/// `req.form`, ``FormToken`` and ``MethodOverride`` all read this value, so
/// the three cannot disagree about what was sent.
package struct MultipartBody: Sendable {
    /// What a file part under one name was.
    package enum FileField: Sendable {
        /// A file, spooled to disk.
        case file(UploadedFile)
        /// A file input left empty: `filename=""` and no bytes. No spool
        /// file exists for it.
        case emptyInput
    }

    /// The text parts, in the order sent; a repeated name appears again.
    package fileprivate(set) var textParts: [(name: String, value: String)] = []

    /// The file parts by name; a repeated name keeps the last.
    package fileprivate(set) var files: [String: FileField] = [:]

    /// Every spool file this body created, a replaced repeated file's
    /// included, so ``removeSpoolFiles()`` misses none.
    package fileprivate(set) var spoolPaths: [String] = []

    /// The most parts one body may have. Within a 10 MiB limit a hostile body
    /// could otherwise name about 100,000 tiny file parts, one spool file
    /// each. Not in ADR 0069; an internal bound (#436).
    static let partLimit = 1_000

    /// The most header bytes one part may have, counted from where the part
    /// begins (the body's start, or just after the previous part's
    /// delimiter) until the parser reports its first body byte or its end.
    /// The report can lag the blank line by up to a delimiter's length (an
    /// empty part, or a body that starts with CR). MultipartKit's parser
    /// holds a header line in memory, unbounded, until it ends; a browser's
    /// part header is under 300 bytes. Not in ADR 0069; an internal bound (#436).
    static let headerLimit = 16_384

    /// The value of the last text part named `name`, or `nil` when there is
    /// none, as a URL-encoded form's last repeated value wins.
    package func lastText(named name: String) -> String? {
        textParts.last { $0.name == name }?.value
    }

    /// Removes every spool file this body made. Storage (#437) moves a file
    /// out first; a file already gone is not an error.
    package func removeSpoolFiles() {
        for path in spoolPaths {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    /// The text parts as one URL-encoded form: every byte of each name and
    /// value percent-encoded except RFC 3986's unreserved characters, so the
    /// URL-encoded decoder applies exactly its own rules to them.
    var urlEncodedText: String {
        textParts.map { Self.percentEncode($0.name) + "=" + Self.percentEncode($0.value) }.joined(
            separator: "&")
    }

    private static func percentEncode(_ text: String) -> String {
        let hex = Array("0123456789ABCDEF".utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "."),
                UInt8(ascii: "_"),
                UInt8(ascii: "~"):
                bytes.append(byte)
            default:
                bytes += [UInt8(ascii: "%"), hex[Int(byte >> 4)], hex[Int(byte & 0x0F)]]
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

// MARK: Reading

extension MultipartBody {
    /// Reads `chunks`, a `multipart/form-data` body delimited by `boundary`,
    /// spooling each file part to a new file in `spoolDirectory` as it
    /// arrives and keeping text parts in memory.
    ///
    /// Throws `Abort(.payloadTooLarge)` at the first byte past `limit`, or
    /// when the text parts' names and values, with each file part's name,
    /// declared content type and display filename, together pass 1 MiB
    /// (`formBodyLimit`). Throws ``FormError/unreadable`` for an empty
    /// boundary (before MultipartKit's parser, whose `init` traps on one, is
    /// made), a parser syntax error, a part with no `Content-Disposition` or
    /// no `name`, a part whose headers pass ``headerLimit`` (a file part's
    /// `name` included), a text part that is not UTF-8, more than
    /// ``partLimit`` parts, or a body that does not end with its closing
    /// delimiter (an optional CRLF after it, nothing else). A client that
    /// goes away does not make `chunks` throw: Vapor ends the stream cleanly
    /// (`HTTPServerRequestDecoder.channelInactive`), so the end check below
    /// refuses the body as ``FormError/unreadable``, and that check is the
    /// only thing between a dropped connection and a half-written file
    /// reaching an action. An error `chunks` does throw (Vapor forwards a
    /// channel error through `errorCaught`) is rethrown. Whatever it throws,
    /// the spool files it made are removed first.
    ///
    /// MultipartKit's parser reports no truncation and keeps its state
    /// private, and it ignores everything after the first closing
    /// delimiter. So the end check is this reader's own: the last thing the
    /// parser reported must be a completed part, the first
    /// `\r\n--<boundary>--` in the body must be its end (an optional CRLF
    /// after it, nothing else), and the bytes fed must end with it.
    ///
    /// Each chunk is fed to the parser in slices, so a part's header bytes
    /// are counted and refused at the first byte past
    /// ``headerLimit``, before the rest of the body is read. A slice ends
    /// just after the byte that follows each `\r\n--<boundary>`, where the
    /// parser can complete a part, so the next part's count starts at the
    /// right byte; while a part's headers are not yet known to be complete,
    /// a slice also ends at the first byte past the limit.
    ///
    /// In memory it costs at most 1 MiB of text parts and file-part names and
    /// types, plus 16 KiB of header bytes for the part being read, plus Vapor's
    /// buffered chunks (high-water mark 20), plus the reader's own copies of
    /// the chunk it is handling: a few times that one chunk's size, whatever
    /// the route's limit, freed before the next chunk is read.
    package static func read<Chunks: AsyncSequence>(
        _ chunks: Chunks, boundary: String, limit: Int, spoolDirectory: String
    ) async throws -> MultipartBody where Chunks.Element == ByteBuffer {
        guard !boundary.isEmpty else { throw FormError.unreadable }
        var reader = Reader(
            limit: limit, spoolDirectory: spoolDirectory, closing: Array("--\(boundary)--".utf8))
        do {
            // The parser is a non-`Sendable` class with synchronous
            // callbacks: it and the log live in this one function, and the
            // callbacks only record. The events are applied after each
            // slice is fed, so at most one slice's events are held, and
            // consecutive body bytes are one event.
            let parser = MultipartParser(boundary: boundary)
            let log = EventLog()
            log.listen(to: parser)
            for try await chunk in chunks {
                let cuts = reader.completionCuts(in: chunk)
                var nextCut = 0
                var offset = 0
                while offset < chunk.readableBytes {
                    while nextCut < cuts.count, cuts[nextCut] <= offset { nextCut += 1 }
                    var end = nextCut < cuts.count ? cuts[nextCut] : chunk.readableBytes
                    if reader.inHeaders {
                        end = min(end, offset + MultipartBody.headerLimit + 1 - reader.headerBytes)
                    }
                    guard let slice = chunk.getSlice(at: chunk.readerIndex + offset, length: end - offset)
                    else { throw FormError.unreadable }
                    try reader.count(slice)
                    do {
                        try parser.execute(slice)
                    } catch {
                        throw FormError.unreadable
                    }
                    for event in log.drain() { try reader.apply(event) }
                    try reader.checkHeaders()
                    offset = end
                }
            }
            try reader.finish()
            return reader.body
        } catch {
            reader.abandon()
            throw error
        }
    }
}

/// What the parser reported while it ran over one slice of a chunk.
enum ParseEvent {
    case header(String, String)
    case body(ByteBuffer)
    case complete
}

/// The parser's callbacks write here. Never leaves ``MultipartBody/read``;
/// internal, not private, so the tests can count what one slice logs.
final class EventLog {
    private var events: [ParseEvent] = []

    /// The event list's allocated capacity, for the tests.
    var capacity: Int { events.capacity }

    /// Records what `parser` reports from now on.
    func listen(to parser: MultipartParser) {
        parser.onHeader = { self.events.append(.header($0, $1)) }
        parser.onBody = { self.body($0) }
        parser.onPartComplete = { self.events.append(.complete) }
    }

    /// Appends `bytes` to the last event when it is body bytes too.
    /// MultipartKit reports each CR that is not part of a delimiter as an
    /// event of its own, a new one-byte buffer, so a file of CRs would
    /// otherwise log one event per byte.
    private func body(_ bytes: ByteBuffer) {
        guard case .body(var buffer)? = events.last else {
            events.append(.body(bytes))
            return
        }
        // Removed first, so `buffer` is the only reference and grows in place.
        events.removeLast()
        buffer.writeImmutableBuffer(bytes)
        events.append(.body(buffer))
    }

    /// The events logged since the last call. The log starts again empty,
    /// keeping none of the capacity it grew.
    func drain() -> [ParseEvent] {
        defer { events = [] }
        return events
    }
}

/// The reader's state between chunks.
private struct Reader {
    let limit: Int
    let spoolDirectory: String
    /// `--<boundary>--`.
    let closing: [UInt8]
    /// `\r\n--<boundary>-`: where the parser stops reading parts.
    let close: [UInt8]
    /// `\r\n--<boundary>`: the byte after it is where the parser can
    /// complete a part.
    let delimiter: [UInt8]

    var body = MultipartBody()
    /// Bytes fed so far.
    var total = 0
    /// The text parts' names and values, and the file parts' names,
    /// declared content types and display filenames, so far.
    var textBytes = 0
    /// The last bytes fed, enough for the closing delimiter and a CRLF.
    var tail: [UInt8] = []
    /// Whether the parser's last report was a completed part.
    var lastWasCompletion = false
    /// The offset just past the first ``close``, once seen.
    var closedAt: Int?
    /// The last bytes of the previous chunk, so ``close`` is found across
    /// a chunk boundary.
    var carry: [UInt8] = []
    /// The last bytes of the previous chunk, so ``delimiter`` is found
    /// across a chunk boundary.
    var delimiterCarry: [UInt8] = []
    /// Whether the previous chunk ended with ``delimiter``, so the next
    /// chunk is cut after its first byte.
    var cutAfterFirstByte = false
    var partCount = 0
    /// Bytes fed since the current part began while its headers were not
    /// yet known to be complete.
    var headerBytes = 0

    // The part being read. `name` is nil until its first body byte or its
    // completion, when its headers are known to be complete.
    var headers = HTTPHeaders()
    var name: String?
    var filename: String?
    var text: [UInt8] = []
    var handle: FileHandle?
    var spoolPath: String?
    var fileBytes = 0

    init(limit: Int, spoolDirectory: String, closing: [UInt8]) {
        self.limit = limit
        self.spoolDirectory = spoolDirectory
        self.closing = closing
        self.close = Array("\r\n".utf8) + closing.dropLast()
        self.delimiter = Array("\r\n".utf8) + closing.dropLast(2)
    }

    /// Whether the current part's headers may still be arriving: no body
    /// byte and no completion has been reported for it.
    var inHeaders: Bool { name == nil }

    /// Where `chunk` is cut into slices: just past the byte after each
    /// ``delimiter``, as offsets into `chunk`, in order. A completion is then
    /// always the last byte of a slice, so ``headerBytes`` starts again at
    /// the right byte. A match in a header line or the preamble only adds a
    /// harmless cut.
    mutating func completionCuts(in chunk: ByteBuffer) -> [Int] {
        guard chunk.readableBytes > 0 else { return [] }
        var cuts: [Int] = cutAfterFirstByte ? [1] : []
        cutAfterFirstByte = false
        let bytes: [UInt8] = delimiterCarry + chunk.readableBytesView
        var from = 0
        while let found = ByteSearch.firstRange(of: delimiter, in: bytes, from: from) {
            let cut = found.upperBound - delimiterCarry.count + 1
            if cut > chunk.readableBytes { cutAfterFirstByte = true } else { cuts.append(cut) }
            from = found.upperBound
        }
        delimiterCarry = Array(bytes.suffix(delimiter.count - 1))
        return cuts
    }

    /// Counts `chunk` against the limit, and against the current part's
    /// headers while they may still be arriving, before the parser sees
    /// it, and keeps the tail.
    mutating func count(_ chunk: ByteBuffer) throws {
        let start = total
        total += chunk.readableBytes
        guard total <= limit else { throw Abort(.payloadTooLarge) }
        if inHeaders { headerBytes += chunk.readableBytes }
        if closedAt == nil {
            let bytes: [UInt8] = carry + chunk.readableBytesView
            if let found = ByteSearch.firstRange(of: close, in: bytes) {
                closedAt = start - carry.count + found.upperBound
            } else {
                carry = Array(bytes.suffix(close.count - 1))
            }
        }
        let keep = closing.count + 2
        tail += chunk.readableBytesView.suffix(keep)
        if tail.count > keep { tail.removeFirst(tail.count - keep) }
    }

    /// Refuses a part whose headers have passed ``MultipartBody/headerLimit``
    /// and are still not known to be complete.
    func checkHeaders() throws {
        guard !inHeaders || headerBytes <= MultipartBody.headerLimit else { throw FormError.unreadable }
    }

    mutating func apply(_ event: ParseEvent) throws {
        switch event {
        case .header(let field, let value):
            lastWasCompletion = false
            headers.add(name: field, value: value)
        case .body(let slice):
            lastWasCompletion = false
            try begin()
            try write(slice)
        case .complete:
            lastWasCompletion = true
            try begin()
            try complete()
        }
    }

    /// Starts the current part, once: checks its name and decides whether
    /// it is a file part (a `filename` parameter, empty or not) or text.
    /// Vapor reads a `filename*=` parameter (RFC 5987) into `filename`,
    /// undecoded, so a part with only that one is a file part whose name is
    /// the raw value.
    private mutating func begin() throws {
        guard name == nil else { return }
        partCount += 1
        guard partCount <= MultipartBody.partLimit,
            let disposition = headers.contentDisposition, let found = disposition.name, !found.isEmpty
        else { throw FormError.unreadable }
        name = found
        filename = disposition.filename
        if filename == nil { try addText(found.utf8.count) }
    }

    private mutating func addText(_ count: Int) throws {
        textBytes += count
        guard textBytes <= formBodyLimit else { throw Abort(.payloadTooLarge) }
    }

    private mutating func write(_ slice: ByteBuffer) throws {
        guard filename != nil else {
            try addText(slice.readableBytes)
            text += slice.readableBytesView
            return
        }
        if handle == nil { try createSpoolFile() }
        try slice.withUnsafeReadableBytes { try handle?.write(contentsOf: $0) }
        fileBytes += slice.readableBytes
    }

    private mutating func complete() throws {
        guard let name else { return }
        if let filename {
            if handle == nil {
                guard !filename.isEmpty else {
                    try addText(name.utf8.count)
                    body.files[name] = .emptyInput
                    return reset()
                }
                // A named file with no bytes is a real, empty file.
                try createSpoolFile()
            }
            try handle?.close()
            handle = nil
            // What the body keeps for the request counts with the text
            // parts, so many file parts cannot hold the route's limit in
            // memory under the per-part header cap.
            let displayName = UploadedFile.displayName(filename)
            let contentType = headers.first(name: .contentType)
            try addText(name.utf8.count + displayName.utf8.count + (contentType?.utf8.count ?? 0))
            body.files[name] = .file(
                UploadedFile(
                    filename: displayName, declaredContentType: contentType, byteCount: fileBytes,
                    spoolPath: spoolPath ?? ""))
        } else {
            guard let value = String(validating: text, as: UTF8.self) else { throw FormError.unreadable }
            body.textParts.append((name, value))
        }
        reset()
    }

    private mutating func reset() {
        headers = HTTPHeaders()
        name = nil
        filename = nil
        text = []
        handle = nil
        spoolPath = nil
        fileBytes = 0
        headerBytes = 0
    }

    /// A new spool file: a random 32-hex-digit name, created exclusively
    /// with mode 0600, in a directory made with its parents if missing. The
    /// client's filename plays no part.
    private mutating func createSpoolFile() throws {
        try FileManager.default.createDirectory(atPath: spoolDirectory, withIntermediateDirectories: true)
        var generator = SystemRandomNumberGenerator()
        let random = (0..<16).map { _ in String(UInt8.random(in: .min ... .max, using: &generator), radix: 16)
        }
        .map { $0.count == 1 ? "0" + $0 : $0 }.joined()
        let path = spoolDirectory.hasSuffix("/") ? spoolDirectory + random : spoolDirectory + "/" + random
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw Abort(.internalServerError, reason: "An upload could not be written.")
        }
        body.spoolPaths.append(path)
        spoolPath = path
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    /// The end of the stream: the last report must be a completed part, the
    /// first closing delimiter must end the body, and the bytes must end
    /// with it and at most a CRLF.
    func finish() throws {
        let crlf = Array("\r\n".utf8)
        guard lastWasCompletion, let closedAt, [1, 3].contains(total - closedAt),
            tail.ends(with: closing) || tail.ends(with: closing + crlf)
        else { throw FormError.unreadable }
    }

    /// Closes any open spool file and removes every one made.
    func abandon() {
        try? handle?.close()
        body.removeSpoolFiles()
    }
}

extension Array where Element == UInt8 {
    fileprivate func ends(with suffix: [UInt8]) -> Bool {
        count >= suffix.count && Array(self[(count - suffix.count)...]) == suffix
    }
}

// MARK: The request

/// Where an upload route keeps the body it read.
private struct MultipartBodyKey: StorageKey {
    typealias Value = MultipartBody
}

extension Request {
    /// The `multipart/form-data` body an upload route read before the form
    /// token, `_method`, the filters and the action ran; `nil` on every
    /// other route and for every other content type.
    package internal(set) var multipartBody: MultipartBody? {
        get { storage[MultipartBodyKey.self] }
        set { storage[MultipartBodyKey.self] = newValue }
    }
}

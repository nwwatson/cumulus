import Foundation
import Testing
import Vapor

@testable import CumulusCore

/// The multipart reader and the form decoder behind `req.form` on an upload
/// route (ADR 0069 decisions 4 and 5, #436): chunks in, a parsed body and a
/// Draft out, with no `Request`. Each test spools into its own temp
/// directory and removes it.
@Suite("Multipart decoding")
struct MultipartDecodingTests {
    // MARK: Filenames

    /// Whether `scalar` is a C0 control, DEL or a C1 control.
    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
    }

    @Test(
        "the client's filename is a display name, never a path",
        arguments: [
            ("../../etc/passwd", "passwd"),
            (#"..\..\x.png"#, "x.png"),
            (#"C:\a\b.png"#, "b.png"),
            ("a/b/", "upload"),
            ("..", "upload"),
            (".", "upload"),
            ("a/..", "upload"),
            (".\u{0}.", "upload"),
            ("...", "..."),
            (".png", ".png"),
            ("..png", "..png"),
            ("a\u{0}b.png", "ab.png"),
            ("a\r\nb.png", "ab.png"),
            ("a\u{85}b\u{9F}c\u{7F}.png", "abc.png"),
            ("", "upload"),
            ("\u{1}\u{2}", "upload"),
            ("photo.png", "photo.png"),
            ("Café Ölçü.jpg", "Café Ölçü.jpg"),
        ])
    func filenameIsNotAPath(raw: String, expected: String) {
        let name = UploadedFile.displayName(raw)
        #expect(name == expected)
        #expect(!name.unicodeScalars.contains { $0 == "/" || $0 == "\\" || Self.isControl($0) })
    }

    @Test("a long filename is cut to 255 bytes of UTF-8, on a scalar boundary")
    func longFilenameIsCut() {
        let ascii = UploadedFile.displayName(String(repeating: "a", count: 300) + ".png")
        #expect(ascii.utf8.count == 255)
        // "é" is two bytes: 128 of them are 256 bytes, so the last is dropped
        // whole rather than split.
        let accented = UploadedFile.displayName(String(repeating: "é", count: 128))
        #expect(accented.utf8.count == 254)
        #expect(accented == String(repeating: "é", count: 127))
        // A four-byte scalar straddling byte 255 is dropped whole too.
        let emoji = UploadedFile.displayName(String(repeating: "a", count: 253) + "😀")
        #expect(emoji == String(repeating: "a", count: 253))
    }

    // MARK: The Draft rules

    /// Rows of ``FormDecodingTests/cases`` that have no multipart form, each
    /// named so a new row cannot vanish silently.
    private static func hasNoMultipartForm(_ row: DecodeCase) -> Bool {
        let base = FormDecodingTests.base
        return [
            // A bad percent escape in a value or a key: multipart has no escapes.
            base + "&subtitle=%zz",
            base + "&%zz=1",
            // A bare `&featured` with no `=`: every multipart part has a value.
            base + "&featured",
            // The 200-deep bracket key: bracketed multipart names are not promised.
            base + "&a" + String(repeating: "[b]", count: 200) + "=1",
            // No fields at all: a multipart body that is only the closing
            // delimiter is refused as unreadable (#436 plan, internal choices).
            "",
        ].contains(row.body)
    }

    @Test("a multipart form decodes as its URL-encoded twin does")
    func multipartDraftMatchesURLEncoded() async throws {
        var skipped = 0
        try await withSpoolDirectory { spool in
            for row in FormDecodingTests.cases {
                if Self.hasNoMultipartForm(row) {
                    skipped += 1
                    continue
                }
                let parts = try #require(MultipartFixture.parts(fromURLEncoded: row.body), "\(row.body)")
                switch row.expected {
                case .value(let expected):
                    let found = try await decodeMultipart(DecodingDraft.self, parts, spool: spool)
                    #expect(found == expected, "\(row.body)")
                case .error(let error):
                    await #expect(throws: error, "\(row.body)") {
                        try await decodeMultipart(DecodingDraft.self, parts, spool: spool)
                    }
                }
            }
        }
        #expect(skipped == 5)
    }

    /// Compared as UTF-8, as ``FormDecodingTests/crlfBecomesLF()`` is.
    @Test("every text part has CRLF turned into LF, and nothing else")
    func multipartCRLFBecomesLF() async throws {
        try await withSpoolDirectory { spool in
            let draft = try await decodeMultipart(
                DecodingDraft.self,
                [
                    MultipartFixture.text("title", "a\r\nb\r\n"),
                    MultipartFixture.text("subtitle", "a\nb\rc"),
                    MultipartFixture.text("status", "draft"), MultipartFixture.text("slug", "x\r\ny"),
                    MultipartFixture.text("price", "0"),
                ], spool: spool)
            #expect(Array(draft.title.utf8) == Array("a\nb\n".utf8))
            #expect(Array(draft.subtitle!.utf8) == [97, 10, 98, 13, 99])
            #expect(Array(draft.slug.value.utf8) == Array("x\ny".utf8))
        }
    }

    // MARK: Files

    private struct OptionalFileDraft: Decodable {
        var name: String
        var avatar: UploadedFile?
    }

    private struct RequiredFileDraft: Decodable {
        var name: String
        var avatar: UploadedFile
    }

    @Test("an empty file input is nil when optional and missing when required, and spools nothing")
    func emptyFileInputIsNil() async throws {
        try await withSpoolDirectory { spool in
            for parts in [
                [MultipartFixture.text("name", "Ada"), MultipartFixture.emptyFile("avatar")],
                [MultipartFixture.text("name", "Ada")],
            ] {
                let draft = try await decodeMultipart(OptionalFileDraft.self, parts, spool: spool)
                #expect(draft.avatar == nil)
                #expect(draft.name == "Ada")
                await #expect(throws: FormError.missing(field: "avatar")) {
                    try await decodeMultipart(RequiredFileDraft.self, parts, spool: spool)
                }
            }
            let body = try await readMultipart(
                MultipartFixture.body([MultipartFixture.emptyFile("avatar")]), spool: spool)
            #expect(body.spoolPaths.isEmpty)
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("a file part decodes into an UploadedFile whose spool file holds its bytes")
    func filePartIsSpooled() async throws {
        try await withSpoolDirectory { spool in
            let bytes = (0..<5_000).map { UInt8(truncatingIfNeeded: $0) }
            let body = try await readMultipart(
                MultipartFixture.body([
                    MultipartFixture.text("name", "Ada"),
                    MultipartFixture.file(
                        "avatar", filename: "../me.png", contentType: "image/png", bytes: bytes),
                ]), spool: spool)
            defer { body.removeSpoolFiles() }
            let draft = try FormDecoder.decode(RequiredFileDraft.self, from: body)
            #expect(draft.avatar.filename == "me.png")
            #expect(draft.avatar.declaredContentType == "image/png")
            #expect(draft.avatar.byteCount == 5_000)
            #expect(draft.avatar.spoolPath.hasPrefix(spool))
            #expect(!draft.avatar.spoolPath.contains("me"))
            #expect(Array(try Data(contentsOf: URL(fileURLWithPath: draft.avatar.spoolPath))) == bytes)
            let mode = try FileManager.default.attributesOfItem(atPath: draft.avatar.spoolPath)[
                .posixPermissions]
            #expect((mode as? NSNumber)?.intValue == 0o600)
            // A filename with zero bytes is a real, empty file.
            let empty = try await readMultipart(
                MultipartFixture.body([
                    MultipartFixture.text("name", "Ada"), MultipartFixture.file("avatar", bytes: []),
                ]), spool: spool)
            defer { empty.removeSpoolFiles() }
            #expect(empty.spoolPaths.count == 1)
            #expect(try FormDecoder.decode(OptionalFileDraft.self, from: empty).avatar?.byteCount == 0)
        }
    }

    private struct TextDraft: Decodable {
        var title: String
        var subtitle: String?
        var count: Int?
        var featured: Bool
    }

    @Test(
        "a file part for a text field, or a text part for a file field, is invalid",
        arguments: ["title", "subtitle", "count", "featured"])
    func filePartInTextFieldIsInvalid(field: String) async throws {
        try await withSpoolDirectory { spool in
            let all: [MultipartFixture.Part] = [
                MultipartFixture.text("title", "T"), MultipartFixture.text("featured", "1"),
            ]
            var parts = all.filter { $0.name != Optional(field) }
            parts.append(MultipartFixture.file(field, bytes: Array("x".utf8)))
            await #expect(throws: FormError.invalid(field: field)) {
                try await decodeMultipart(TextDraft.self, parts, spool: spool)
            }
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("a text part for an UploadedFile field, or a name sent as both, is invalid")
    func textPartInFileFieldIsInvalid() async throws {
        try await withSpoolDirectory { spool in
            let text = [MultipartFixture.text("name", "Ada"), MultipartFixture.text("avatar", "photo.png")]
            await #expect(throws: FormError.invalid(field: "avatar")) {
                try await decodeMultipart(OptionalFileDraft.self, text, spool: spool)
            }
            await #expect(throws: FormError.invalid(field: "avatar")) {
                try await decodeMultipart(RequiredFileDraft.self, text, spool: spool)
            }
            let both = text + [MultipartFixture.file("avatar", bytes: [1, 2, 3])]
            await #expect(throws: FormError.invalid(field: "avatar")) {
                try await decodeMultipart(OptionalFileDraft.self, both, spool: spool)
            }
            await #expect(throws: FormError.invalid(field: "name")) {
                try await decodeMultipart(
                    OptionalFileDraft.self, both + [MultipartFixture.file("name", bytes: [1])], spool: spool)
            }
            // A file for a field the Draft does not have is ignored, like
            // `role=admin`, and its spool file is still removed.
            let draft = try await decodeMultipart(
                OptionalFileDraft.self,
                [MultipartFixture.text("name", "Ada"), MultipartFixture.file("role", bytes: [1, 2])],
                spool: spool)
            #expect(draft.name == "Ada")
            #expect(draft.avatar == nil)
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("a repeated file name keeps the last file, and every spool file is removed")
    func repeatedFileKeepsTheLast() async throws {
        try await withSpoolDirectory { spool in
            let body = try await readMultipart(
                MultipartFixture.body([
                    MultipartFixture.text("name", "Ada"),
                    MultipartFixture.file("avatar", filename: "a.png", bytes: [1]),
                    MultipartFixture.file("avatar", filename: "b.png", bytes: [1, 2]),
                ]), spool: spool)
            #expect(body.spoolPaths.count == 2)
            let draft = try FormDecoder.decode(RequiredFileDraft.self, from: body)
            #expect(draft.avatar.filename == "b.png")
            body.removeSpoolFiles()
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("a URL-encoded body gives nil for an optional file and missing for a required one")
    func urlEncodedHasNoFile() throws {
        #expect(try FormDecoder.decode(OptionalFileDraft.self, fromURLEncoded: "name=Ada").avatar == nil)
        #expect(throws: FormError.missing(field: "avatar")) {
            try FormDecoder.decode(RequiredFileDraft.self, fromURLEncoded: "name=Ada")
        }
    }

    /// #502: a blank text value for an `UploadedFile` field, and an empty
    /// file input for a field of any other type, are each a blank value:
    /// `nil` when optional, invalid when required. Documented on `req.form`.
    @Test("a blank text part for a file field, or an empty file input for a text field, is nil when optional")
    func blankCrossTypeShapesAreNil() async throws {
        try await withSpoolDirectory { spool in
            let blankText = [MultipartFixture.text("name", "Ada"), MultipartFixture.text("avatar", "")]
            #expect(try await decodeMultipart(OptionalFileDraft.self, blankText, spool: spool).avatar == nil)
            await #expect(throws: FormError.invalid(field: "avatar")) {
                try await decodeMultipart(RequiredFileDraft.self, blankText, spool: spool)
            }
            #expect(spoolContents(spool).isEmpty)
            // A URL-encoded body answers the same.
            #expect(
                try FormDecoder.decode(OptionalFileDraft.self, fromURLEncoded: "name=Ada&avatar=").avatar
                    == nil)
            #expect(throws: FormError.invalid(field: "avatar")) {
                try FormDecoder.decode(RequiredFileDraft.self, fromURLEncoded: "name=Ada&avatar=")
            }
            let required = [MultipartFixture.text("title", "T"), MultipartFixture.text("featured", "1")]
            let subtitle = try await decodeMultipart(
                TextDraft.self, required + [MultipartFixture.emptyFile("subtitle")], spool: spool)
            #expect(subtitle.subtitle == nil)
            #expect(subtitle.title == "T")
            let count = try await decodeMultipart(
                TextDraft.self, required + [MultipartFixture.emptyFile("count")], spool: spool)
            #expect(count.count == nil)
            await #expect(throws: FormError.invalid(field: "title")) {
                try await decodeMultipart(
                    TextDraft.self,
                    [MultipartFixture.text("featured", "1"), MultipartFixture.emptyFile("title")],
                    spool: spool)
            }
            await #expect(throws: FormError.invalid(field: "featured")) {
                try await decodeMultipart(
                    TextDraft.self,
                    [MultipartFixture.text("title", "T"), MultipartFixture.emptyFile("featured")],
                    spool: spool)
            }
            #expect(spoolContents(spool).isEmpty)
        }
    }

    /// #502: Vapor reads an RFC 5987 `filename*=` parameter into
    /// `filename`, undecoded, so a part that has only that one is a file
    /// part whose display name is the raw value.
    @Test("a part with only filename*= is a file part named by the raw, undecoded value")
    func filenameStarIsAFilePart() async throws {
        try await withSpoolDirectory { spool in
            let part = MultipartFixture.Part(
                name: nil, filename: nil, contentType: "image/png", body: [1, 2, 3], hasDisposition: false,
                extraHeaders: [
                    #"Content-Disposition: form-data; name="avatar"; filename*=UTF-8''caf%C3%A9.png"#
                ])
            let body = try await readMultipart(MultipartFixture.body([part]), spool: spool)
            defer { body.removeSpoolFiles() }
            #expect(body.textParts.isEmpty)
            guard case .file(let file) = body.files["avatar"] else {
                Issue.record("no file part: \(String(describing: body.files["avatar"]))")
                return
            }
            #expect(file.byteCount == 3)
            #expect(file.filename == "UTF-8''caf%C3%A9.png")
            #expect(spoolContents(spool).count == 1)
        }
    }

    @Test("an UploadedFile cannot be decoded from anything but a file part")
    func uploadedFileFromJSONThrows() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(OptionalFileDraft.self, from: Data(#"{"name":"a","avatar":{}}"#.utf8))
        }
    }

    // MARK: The reader

    /// Two text parts and a file part.
    private static let sample = MultipartFixture.body([
        MultipartFixture.text("name", "Ada Lovelace"),
        // Near-misses of the delimiter, which must stay file bytes.
        MultipartFixture.file("avatar", filename: "a.png", bytes: Array("\r\n--y-\r\n-x\r\n- PNG\r\n".utf8)),
        MultipartFixture.text("_method", "patch"),
    ])

    /// What ``sample`` reads as, for comparison.
    private static func summary(_ body: MultipartBody) throws -> String {
        let texts = body.textParts.map { "\($0.name)=\($0.value)" }.joined(separator: "&")
        let files = try body.files.sorted { $0.key < $1.key }.map { name, field in
            switch field {
            case .emptyInput: return "\(name):empty"
            case .file(let file):
                let bytes = try Data(contentsOf: URL(fileURLWithPath: file.spoolPath))
                return "\(name):\(file.filename):\(file.byteCount):\(Array(bytes))"
            }
        }
        return texts + " " + files.joined(separator: ",")
    }

    @Test("every split point gives the same body, and so does one byte at a time")
    func everySplitPointGivesTheSameBody() async throws {
        try await withSpoolDirectory { spool in
            let whole = try await readMultipart(Self.sample, spool: spool)
            let expected = try Self.summary(whole)
            whole.removeSpoolFiles()
            #expect(expected.hasPrefix("name=Ada Lovelace&_method=patch avatar:a.png:"))
            for offset in 1..<Self.sample.count {
                let split = try await readMultipart(Self.sample, spool: spool, splitAt: [offset])
                #expect(try Self.summary(split) == expected, "split at \(offset)")
                split.removeSpoolFiles()
            }
            let single = try await readMultipart(
                Self.sample, spool: spool, splitAt: Array(1..<Self.sample.count))
            #expect(try Self.summary(single) == expected)
            single.removeSpoolFiles()
            #expect(spoolContents(spool).isEmpty)
        }
    }

    /// #502: a body whose last part is followed by `--x\r\n` and then the
    /// close. The parser completes the last part at the first delimiter, so
    /// a completed last part does not prove the parser reached the end of
    /// the body; here it did not, and no data is lost either way. Without a
    /// CRLF after the close the reader's end check accepts it; with one,
    /// the parser is reading a header name and CR is not a header-name byte.
    @Test("a body ending \\r\\n--x\\r\\n--x-- is read; with a CRLF after it, it is unreadable")
    func emptyDelimiterLineBeforeTheClose() async throws {
        let whole = MultipartFixture.body([MultipartFixture.text("name", "Ada")])
        let head = Array(whole.dropLast(Array("--x--\r\n".utf8).count))
        let bare = head + Array("--x\r\n--x--".utf8)
        let crlf = bare + Array("\r\n".utf8)
        #expect(String(decoding: bare, as: UTF8.self).hasSuffix("Ada\r\n--x\r\n--x--"))
        try await withSpoolDirectory { spool in
            var chunkings: [[Int]] = [[], Array(1..<bare.count)]
            for offset in 1..<bare.count { chunkings.append([offset]) }
            for offsets in chunkings {
                let body = try await readMultipart(bare, spool: spool, splitAt: offsets)
                #expect(
                    body.textParts.map { "\($0.name)=\($0.value)" } == ["name=Ada"], "split at \(offsets)")
                #expect(body.files.isEmpty, "split at \(offsets)")
                #expect(body.spoolPaths.isEmpty, "split at \(offsets)")
            }
            for offsets in chunkings + [[bare.count]] {
                await #expect(throws: FormError.unreadable, "split at \(offsets)") {
                    try await readMultipart(crlf, spool: spool, splitAt: offsets)
                }
            }
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("a body of exactly the limit is read, and one byte over is a 413 that leaves no file")
    func limitIsExact() async throws {
        try await withSpoolDirectory { spool in
            let body = try await readMultipart(Self.sample, limit: Self.sample.count, spool: spool)
            body.removeSpoolFiles()
            for offsets in [[], [40], Array(1..<Self.sample.count)] {
                await #expect(throws: Abort.self) {
                    try await readMultipart(
                        Self.sample, limit: Self.sample.count - 1, spool: spool, splitAt: offsets)
                }
                #expect(spoolContents(spool).isEmpty)
            }
            let error = await #expect(throws: Abort.self) {
                try await readMultipart(Self.sample, limit: 10, spool: spool)
            }
            #expect(error?.status == .payloadTooLarge)
        }
    }

    @Test("text parts over 1 MiB together are a 413, whatever the route's limit")
    func textOverOneMiBIs413() async throws {
        try await withSpoolDirectory { spool in
            let half = String(repeating: "a", count: 530_000)
            let bytes = MultipartFixture.body([
                MultipartFixture.file("avatar", bytes: [1, 2, 3]),
                MultipartFixture.text("a", half), MultipartFixture.text("b", half),
            ])
            let error = await #expect(throws: Abort.self) {
                try await readMultipart(bytes, spool: spool)
            }
            #expect(error?.status == .payloadTooLarge)
            #expect(spoolContents(spool).isEmpty)
            // A file of the same size is fine.
            let file = try await readMultipart(
                MultipartFixture.body([
                    MultipartFixture.file("avatar", bytes: Array(repeating: 7, count: 1_100_000))
                ]),
                spool: spool)
            file.removeSpoolFiles()
        }
    }

    /// Review 2 of PR #490's probes: file parts whose kept names or content
    /// types, each under the 16 KiB header cap, add up to the route's limit.
    @Test(
        "file parts' names and content types count against the 1 MiB text cap: a 413 that leaves no file",
        arguments: [
            "644 empty file inputs with 16,200-byte names", "645 files with 16,150-byte content types",
            "644 files with 16,200-byte names",
        ])
    func filePartMetadataOverOneMiBIs413(row: String) async throws {
        let parts: [MultipartFixture.Part]
        if row == "644 empty file inputs with 16,200-byte names" {
            parts = (0..<644).map { index in
                let name = String(format: "%05d", index) + String(repeating: "n", count: 16_195)
                return MultipartFixture.Part(name: name, filename: "", contentType: nil, body: [])
            }
        } else if row == "644 files with 16,200-byte names" {
            // A named file, so only the `name` term of a file part's count
            // can refuse it (review 3 of PR #490).
            parts = (0..<644).map { index in
                let name = String(format: "%05d", index) + String(repeating: "n", count: 16_195)
                return MultipartFixture.Part(name: name, filename: "a.png", contentType: nil, body: [])
            }
        } else {
            parts = (0..<645).map { index in
                MultipartFixture.file(
                    "f\(index)", contentType: String(repeating: "t", count: 16_150), bytes: [])
            }
        }
        let bytes = MultipartFixture.body(parts)
        // Under the route's limit, so the only 413 is the text cap's.
        let limit = 10_485_760
        #expect(bytes.count <= limit)
        try await withSpoolDirectory { spool in
            let error = await #expect(throws: Abort.self) {
                try await readMultipart(
                    bytes, limit: limit, spool: spool,
                    splitAt: Array(stride(from: 65_536, to: bytes.count, by: 65_536)))
            }
            #expect(error?.status == .payloadTooLarge)
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("file parts counting exactly 1 MiB are read; one more byte of name is a 413 that leaves no file")
    func filePartMetadataLimitIsExact() async throws {
        // Each part counts its name and its display filename "a.png": 8,192
        // bytes, 128 parts, 1,048,576 in all.
        func parts(extra: Int) -> [MultipartFixture.Part] {
            (0..<128).map { index in
                let pad = 8_182 + (index == 127 ? extra : 0)
                let name = String(format: "%05d", index) + String(repeating: "n", count: pad)
                return MultipartFixture.Part(name: name, filename: "a.png", contentType: nil, body: [1])
            }
        }
        try await withSpoolDirectory { spool in
            let exact = try await readMultipart(MultipartFixture.body(parts(extra: 0)), spool: spool)
            #expect(exact.files.count == 128)
            #expect(exact.textParts.isEmpty)
            exact.removeSpoolFiles()
            let error = await #expect(throws: Abort.self) {
                try await readMultipart(MultipartFixture.body(parts(extra: 1)), spool: spool)
            }
            #expect(error?.status == .payloadTooLarge)
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("a thousand parts are read; the thousand and first is unreadable")
    func partCountIsCapped() async throws {
        try await withSpoolDirectory { spool in
            let parts = (0..<1_000).map { MultipartFixture.text("f\($0)", "v") }
            let body = try await readMultipart(MultipartFixture.body(parts), spool: spool)
            #expect(body.textParts.count == 1_000)
            await #expect(throws: FormError.unreadable) {
                try await readMultipart(
                    MultipartFixture.body(parts + [MultipartFixture.file("f", bytes: [1])]), spool: spool)
            }
            #expect(spoolContents(spool).isEmpty)
        }
    }

    /// Bodies the parser accepts or stops on without complaint, which the
    /// reader must refuse itself.
    @Test(
        "a truncated, empty or boundary-less body, or a part with no name, is unreadable",
        arguments: [
            "cut mid-file", "cut after the last part's data", "cut at --x", "cut at --x-", "no name",
            "empty name", "no Content-Disposition", "LF line endings", "empty body", "name=Ada",
            "only the closing delimiter", "an epilogue", "an early closing delimiter", "not UTF-8",
        ])
    func malformedBodiesAreUnreadable(name: String) async throws {
        let file = MultipartFixture.file("avatar", bytes: Array(repeating: 65, count: 300))
        let whole = MultipartFixture.body([MultipartFixture.text("name", "Ada"), file])
        let closing = Array("--x--\r\n".utf8)
        let bytes: [UInt8] =
            switch name {
            case "cut mid-file": Array(whole.prefix(whole.count - 100))
            case "cut after the last part's data": Array(whole.prefix(whole.count - closing.count - 2))
            case "cut at --x": Array(whole.prefix(whole.count - 4))
            case "cut at --x-": Array(whole.prefix(whole.count - 3))
            case "no name":
                MultipartFixture.body([
                    MultipartFixture.text("name", "Ada"),
                    MultipartFixture.Part(name: nil, filename: nil, contentType: nil, body: [65]),
                ])
            case "empty name": MultipartFixture.body([MultipartFixture.text("", "Ada")])
            case "no Content-Disposition":
                MultipartFixture.body([
                    MultipartFixture.Part(
                        name: "a", filename: nil, contentType: "text/plain", body: [65], hasDisposition: false
                    )
                ])
            case "LF line endings":
                Array(
                    String(decoding: whole, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n").utf8)
            case "empty body": []
            case "name=Ada": Array("name=Ada".utf8)
            case "only the closing delimiter": closing
            case "an epilogue": whole + Array("trailing words\r\n".utf8)
            // The parser stops at the first closing delimiter and ignores
            // the rest; a body that closes twice would lose its later parts.
            case "an early closing delimiter":
                MultipartFixture.body([MultipartFixture.text("a", "A")])
                    + MultipartFixture.body([MultipartFixture.text("b", "B")])
            default: MultipartFixture.body([MultipartFixture.Part(name: "a", body: [0xFF, 0xFE])])
            }
        try await withSpoolDirectory { spool in
            await #expect(throws: FormError.unreadable) {
                try await readMultipart(bytes, spool: spool)
            }
            #expect(spoolContents(spool).isEmpty)
        }
    }

    /// A body whose third part has headers past 16 KiB, and where in the
    /// body the long header starts. A spooled file comes first, so the
    /// refusal must remove it.
    private static func longHeaderBody(_ row: String) -> (bytes: [UInt8], headerStart: Int) {
        let pad = String(repeating: "a", count: 40_000)
        let before = MultipartFixture.body([
            MultipartFixture.text("name", "Ada"),
            MultipartFixture.file("avatar", bytes: Array(repeating: 66, count: 1_000)),
        ])
        // The first two parts, without the closing delimiter.
        let head = Array(before.prefix(before.count - Array("--x--\r\n".utf8).count))
        let fileBytes: [UInt8] = Array(repeating: 67, count: 100_000)
        let long: [UInt8]
        switch row {
        case "file part, long header value":
            var part = MultipartFixture.file("other", bytes: fileBytes)
            part.extraHeaders = ["X-Pad: " + pad]
            long = MultipartFixture.body([part])
        case "file part, long name":
            long = MultipartFixture.body([MultipartFixture.file(pad, bytes: fileBytes)])
        case "text part, long header value":
            var part = MultipartFixture.text("note", "hello")
            part.extraHeaders = ["X-Pad: " + pad]
            long = MultipartFixture.body([part])
        default:
            // A header name that never ends: no colon, no CRLF.
            long = Array("--x\r\n".utf8) + Array(pad.utf8) + Array(repeating: 65, count: 100_000)
        }
        return (head + long, head.count)
    }

    @Test(
        "a part whose headers pass 16 KiB is unreadable before the rest of the body is read",
        arguments: [
            "file part, long header value", "file part, long name", "text part, long header value",
            "a header name that never ends",
        ])
    func longPartHeaderIsUnreadable(row: String) async throws {
        struct ReadTooFar: Error {}
        let (bytes, headerStart) = Self.longHeaderBody(row)
        try await withSpoolDirectory { spool in
            // In one chunk: the reader slices it, so nothing is accepted.
            await #expect(throws: FormError.unreadable) {
                try await readMultipart(bytes, spool: spool)
            }
            #expect(spoolContents(spool).isEmpty)
            // In chunks that stop 17 KiB into the long header: had the
            // reader asked for more, it would see `ReadTooFar`.
            let cut = headerStart + 17_408
            for offsets in [[headerStart], [headerStart + 8_000], [headerStart + 16_000]] {
                let stream = AsyncThrowingStream<ByteBuffer, any Error> { continuation in
                    for chunk in MultipartFixture.chunks(Array(bytes.prefix(cut)), splitAt: offsets) {
                        continuation.yield(chunk)
                    }
                    continuation.finish(throwing: ReadTooFar())
                }
                await #expect(throws: FormError.unreadable, "split at \(offsets)") {
                    try await MultipartBody.read(
                        stream, boundary: "x", limit: 10_485_760, spoolDirectory: spool)
                }
                #expect(spoolContents(spool).isEmpty)
            }
        }
    }

    @Test("a part's headers of exactly 16 KiB are read; one byte more is unreadable")
    func partHeaderLimitIsExact() async throws {
        // A first part's headers run from the body's start to the end of
        // the blank line, its delimiter line included.
        func body(headerBytes: Int) -> [UInt8] {
            var part = MultipartFixture.file("avatar", bytes: Array(repeating: 65, count: 50))
            part.extraHeaders = ["X-Pad: "]
            let overhead = MultipartFixture.body([part]).count - 50 - Array("\r\n--x--\r\n".utf8).count
            part.extraHeaders = ["X-Pad: " + String(repeating: "a", count: headerBytes - overhead)]
            return MultipartFixture.body([part, MultipartFixture.text("name", "Ada")])
        }
        let exact = body(headerBytes: MultipartBody.headerLimit)
        let over = body(headerBytes: MultipartBody.headerLimit + 1)
        #expect(over.count == exact.count + 1)
        try await withSpoolDirectory { spool in
            for offsets in [[], [8_000], [16_383], [16_384], [16_385]] {
                let read = try await readMultipart(exact, spool: spool, splitAt: offsets)
                #expect(read.textParts.count == 1, "split at \(offsets)")
                read.removeSpoolFiles()
                await #expect(throws: FormError.unreadable, "split at \(offsets)") {
                    try await readMultipart(over, spool: spool, splitAt: offsets)
                }
            }
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test(
        "a part after a file part has 16 KiB of headers read and one byte more unreadable, the delimiter split across chunks"
    )
    func laterPartHeaderLimitIsExact() async throws {
        let file = MultipartFixture.file("avatar", bytes: Array(repeating: 66, count: 1_000))
        // The file part, without the closing delimiter: it ends with the
        // CRLF that begins the next part's `\r\n--x`.
        let first = MultipartFixture.body([file])
        let head = Array(first.prefix(first.count - Array("--x--\r\n".utf8).count))
        // The second part's headers run from the byte after the CR that
        // follows `\r\n--x` to the end of the blank line.
        func body(headerBytes: Int) -> [UInt8] {
            var part = MultipartFixture.text("name", "Ada")
            part.extraHeaders = ["X-Pad: "]
            let overhead =
                MultipartFixture.body([part]).count - Array("--x\r".utf8).count
                - Array("Ada\r\n--x--\r\n".utf8).count
            part.extraHeaders = ["X-Pad: " + String(repeating: "a", count: headerBytes - overhead)]
            return head + MultipartFixture.body([part])
        }
        let exact = body(headerBytes: MultipartBody.headerLimit)
        let over = body(headerBytes: MultipartBody.headerLimit + 1)
        #expect(over.count == exact.count + 1)
        // `\r\n--x` spans head.count - 2 ..< head.count + 3.
        let delimiterEnd = head.count + 3
        try await withSpoolDirectory { spool in
            let splits: [[Int]] = [
                [], [head.count - 1], [head.count], [head.count + 2], [delimiterEnd], [delimiterEnd + 1],
            ]
            for offsets in splits {
                let read = try await readMultipart(exact, spool: spool, splitAt: offsets)
                #expect(read.textParts.count == 1, "split at \(offsets)")
                #expect(read.files.count == 1, "split at \(offsets)")
                read.removeSpoolFiles()
                await #expect(throws: FormError.unreadable, "split at \(offsets)") {
                    try await readMultipart(over, spool: spool, splitAt: offsets)
                }
            }
            #expect(spoolContents(spool).isEmpty)
        }
    }

    // MARK: Body events

    /// Review 3 of PR #490: MultipartKit reports each CR that is not part of
    /// a delimiter as a body event of its own, a new one-byte buffer.
    @Test("64 KiB of CR in one chunk is spooled byte-exact, and the parser logs a few events for it")
    func carriageReturnsAreCoalesced() async throws {
        let data = [UInt8](repeating: 0x0D, count: 65_536)
        let parser = MultipartParser(boundary: "x")
        let log = EventLog()
        log.listen(to: parser)
        try parser.execute(
            Array("--x\r\nContent-Disposition: form-data; name=\"f\"; filename=\"a.bin\"\r\n\r\n".utf8))
        _ = log.drain()
        try parser.execute(data)
        let events = log.drain()
        #expect(events.count <= 2, "\(events.count) events")
        // The last CR may begin a delimiter, so the parser holds it back.
        let logged = events.reduce(0) { total, event in
            guard case .body(let buffer) = event else { return total }
            return total + buffer.readableBytes
        }
        #expect(logged == data.count - 1)
        try await withSpoolDirectory { spool in
            let body = try await readMultipart(
                MultipartFixture.body([MultipartFixture.file("f", bytes: data)]), spool: spool)
            defer { body.removeSpoolFiles() }
            guard case .file(let file) = body.files["f"] else {
                Issue.record("no file part")
                return
            }
            #expect(try Array(Data(contentsOf: URL(fileURLWithPath: file.spoolPath))) == data)
        }
    }

    /// #502: a slice that logs many events must not leave the log holding
    /// their capacity until the request ends.
    @Test("draining the event log frees the list it grew")
    func drainFreesTheEventList() throws {
        let parser = MultipartParser(boundary: "x")
        let log = EventLog()
        log.listen(to: parser)
        try parser.execute(Array("--x\r\n".utf8) + Array(String(repeating: "a: b\r\n", count: 2_000).utf8))
        // The positive control: a log that never grew would pass the last check.
        #expect(log.capacity >= 2_000)
        #expect(log.drain().count == 2_000)
        #expect(log.capacity == 0)
    }

    @Test("a file of CRs, CRLFs and near-miss delimiters is spooled byte-exact however it is chunked")
    func nearMissDelimitersAreSpooledExactly() async throws {
        // Boundary "xyz", so `\r\n--x` and `\r\n--xy` are near-misses too.
        let data = Array(
            ("\r" + "A\r\n" + "B\r\r\n" + "\r\n-C" + "\r\n--D" + "\r\n--xq" + "\r\n--xy\r"
                + "\r\n--x\r\n--xyw" + "\r\r\r\n" + "\r\n-\r\n--\r\n--x" + "-\r\n--xy-" + "E\r").utf8)
        let bytes = MultipartFixture.body(
            [MultipartFixture.text("name", "Ada"), MultipartFixture.file("f", bytes: data)], boundary: "xyz")
        var chunkings: [[Int]] = [[], Array(1..<bytes.count)]
        for stride in [2, 3, 7, 64] {
            chunkings.append(Array(Swift.stride(from: stride, to: bytes.count, by: stride)))
        }
        for offset in 1..<bytes.count { chunkings.append([offset]) }
        try await withSpoolDirectory { spool in
            for offsets in chunkings {
                let body = try await readMultipart(bytes, boundary: "xyz", spool: spool, splitAt: offsets)
                guard case .file(let file) = body.files["f"] else {
                    Issue.record("no file part, split at \(offsets)")
                    continue
                }
                let spooled = try Array(Data(contentsOf: URL(fileURLWithPath: file.spoolPath)))
                #expect(spooled == data, "split at \(offsets)")
                #expect(body.lastText(named: "name") == "Ada")
                body.removeSpoolFiles()
            }
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("an empty boundary is refused before any parser exists")
    func emptyBoundaryIsUnreadable() async throws {
        try await withSpoolDirectory { spool in
            await #expect(throws: FormError.unreadable) {
                try await readMultipart(Self.sample, boundary: "", spool: spool)
            }
        }
    }

    /// The rethrow path: an error `chunks` throws, as Vapor forwards a
    /// channel error. A dropped connection does not take it; Vapor ends the
    /// stream cleanly and the end check refuses the body. The "cut" rows of
    /// ``malformedBodiesAreUnreadable(name:)`` and
    /// `MultipartRequestTests.droppedPartWayIsRefused` are the proof for that.
    @Test("a stream that fails part-way removes the files it made and rethrows")
    func failingStreamRemovesFiles() async throws {
        struct Disconnected: Error {}
        try await withSpoolDirectory { spool in
            let half = Array(Self.sample.prefix(Self.sample.count - 20))
            let stream = AsyncThrowingStream<ByteBuffer, any Error> { continuation in
                continuation.yield(ByteBuffer(bytes: half))
                continuation.finish(throwing: Disconnected())
            }
            await #expect(throws: Disconnected.self) {
                try await MultipartBody.read(stream, boundary: "x", limit: 1_000_000, spoolDirectory: spool)
            }
            #expect(spoolContents(spool).isEmpty)
        }
    }
}

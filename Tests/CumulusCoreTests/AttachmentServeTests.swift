import CumulusTesting
import Foundation
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// `storePrivate(_: UploadedFile)` and `req.attachments.serve` (#255, ADR
/// 0092): an upload's type comes from its bytes, a listed type is shown
/// with byte ranges, and everything else is only a download. No MongoDB.
@Suite("Attachment serve")
struct AttachmentServeTests {
    private struct UploadForm: Decodable, Sendable { var file: UploadedFile }

    private final class Box: Sendable {
        let file = Mutex<PrivateAttachment?>(nil)
    }

    /// Storage at a temporary root, with `GET /show` serving `box`'s file.
    private func withServe(_ body: (Application, String, Box) async throws -> Void) async throws {
        try await withApp { app in
            let root = try app.cumulus.attachments.configureTemporaryRoot()
            let box = Box()
            app.get("show") { req async throws -> Response in
                guard let file = box.file.withLock({ $0 }) else { throw Abort(.notFound) }
                return try await req.attachments.serve(file)
            }
            try await body(app, root, box)
        }
    }

    /// Stores `bytes` as an upload the way the form reader leaves one.
    private func upload(
        _ bytes: [UInt8], filename: String, declared: String?, to app: Application, root: String
    ) async throws -> (file: PrivateAttachment, spool: String) {
        let directory = root + "tmp/uploads/"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let spool = directory + UUID().uuidString
        #expect(FileManager.default.createFile(atPath: spool, contents: Data(bytes)))
        let file = try await app.cumulus.attachments.storePrivate(
            UploadedFile(
                filename: filename, declaredContentType: declared, byteCount: bytes.count, spoolPath: spool))
        return (file, spool)
    }

    private func path(_ file: PrivateAttachment, root: String) -> String {
        let key = file.key.description
        return root + "private/\(key.prefix(2))/\(key.dropFirst(2).prefix(2))/\(key)/original"
    }

    @Test("an upload is moved into private storage, not copied, and has no public original")
    func uploadIsMoved() async throws {
        try await withServe { app, root, _ in
            let bytes = Array("%PDF-1.7 hello".utf8)
            let directory = root + "tmp/uploads/"
            let (file, spool) = try await upload(
                bytes, filename: "report.pdf", declared: nil, to: app, root: root)
            #expect(!FileManager.default.fileExists(atPath: spool))
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory).isEmpty)
            #expect(FileManager.default.contents(atPath: path(file, root: root)) == Data(bytes))
            #expect(file.filename == "report.pdf")
            #expect(file.byteSize == bytes.count)
            #expect(file.contentType.serialize() == "application/pdf")
            #expect(!FileManager.default.fileExists(atPath: root + "public"))
        }
    }

    @Test("the declared type and the extension play no part in the stored type")
    func declaredTypeIsIgnored() async throws {
        try await withServe { app, root, _ in
            let page = try await upload(
                Array("<script>alert(1)</script>".utf8), filename: "clip.mp4", declared: "video/mp4", to: app,
                root: root)
            #expect(page.file.contentType.serialize() == "application/octet-stream")
            #expect(page.file.inlineType == nil)
            let video = try await upload(
                InlineTypeTests.ftyp("isom"), filename: "clip.html", declared: "text/html", to: app,
                root: root)
            #expect(video.file.inlineType == .mp4)
        }
    }

    @Test("storing before configure throws and leaves the spool file to the request")
    func notConfigured() async throws {
        try await withApp { app in
            let file = UploadedFile(
                filename: "a", declaredContentType: nil, byteCount: 0, spoolPath: "/nowhere")
            await #expect(throws: AttachmentError.notConfigured) {
                try await app.cumulus.attachments.storePrivate(file)
            }
        }
    }

    @Test("a file posted to an upload route is stored and served")
    func uploadThroughARoute() async throws {
        try await withServe { app, _, box in
            app.on(.POST, "files", body: .stream) { req async throws -> Response in
                try await UploadBody.reading(limit: 1 << 20, collectLimit: 1 << 20) { req in
                    let form = try req.form(UploadForm.self)
                    let file = try await req.attachments.storePrivate(form.file)
                    box.file.withLock { $0 = file }
                    return Response(status: .created)
                }(req)
            }
            let body =
                "--b\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.pdf\"\r\n"
                + "Content-Type: text/html\r\n\r\n%PDF-1.7 body\r\n--b--\r\n"
            try await app.testing().test(
                .POST, "/files", headers: ["Content-Type": "multipart/form-data; boundary=b"],
                body: ByteBuffer(string: body)
            ) { #expect($0.status == .created) }
            try await app.testing().test(.GET, "/show") { response in
                #expect(response.headers.first(name: .contentType) == "application/pdf")
                #expect(response.body.string == "%PDF-1.7 body")
            }
        }
    }

    @Test(
        "a listed type is shown with its own type, nosniff, inline and an ETag",
        arguments: InlineTypeTests.heads)
    func shownHeaders(type: InlineType, bytes: [UInt8]) async throws {
        try await withServe { app, root, box in
            let stored = try await upload(bytes, filename: "my file", declared: nil, to: app, root: root)
            box.file.withLock { $0 = stored.file }
            try await app.testing().test(.GET, "/show") { response in
                #expect(response.status == .ok)
                #expect(response.headers[.contentType] == [type.contentType.serialize()])
                #expect(response.headers["X-Content-Type-Options"] == ["nosniff"])
                #expect(response.headers[.contentDisposition] == [#"inline; filename="my_file""#])
                #expect(response.headers[.cacheControl] == ["private, no-cache"])
                #expect(response.headers[.acceptRanges] == ["bytes"])
                #expect(response.headers.first(name: .eTag) != nil)
                #expect(Array(response.body.readableBytesView) == bytes)
            }
        }
    }

    @Test(
        "an uploaded page, image document or script is only ever a download, whatever it is called",
        arguments: [
            "<!DOCTYPE html><script>alert(1)</script>",
            "<svg xmlns=\"http://www.w3.org/2000/svg\" onload=\"alert(1)\"/>",
            "alert(document.cookie)",
        ])
    func scriptsDownload(content: String) async throws {
        try await withServe { app, root, box in
            for (name, declared) in [
                ("a.html", "text/html"), ("a.pdf", "application/pdf"), ("a.js", "text/javascript"),
            ] {
                let stored = try await upload(
                    Array(content.utf8), filename: name, declared: declared, to: app, root: root)
                box.file.withLock { $0 = stored.file }
                try await app.testing().test(.GET, "/show", headers: ["Range": "bytes=0-3"]) { response in
                    #expect(response.status == .partialContent)
                    #expect(response.body.string == String(content.prefix(4)))
                    #expect(response.headers[.contentType] == ["application/octet-stream"])
                    #expect(response.headers["X-Content-Type-Options"] == ["nosniff"])
                    #expect(response.headers[.contentDisposition] == ["attachment; filename=\"\(name)\""])
                }
            }
        }
    }

    @Test("a page disguised as a PDF is sent as a PDF, never as a page")
    func disguisedPage() async throws {
        try await withServe { app, root, box in
            let stored = try await upload(
                Array("%PDF-1.7\n<html><script>alert(1)</script></html>".utf8), filename: "a.html",
                declared: "text/html", to: app, root: root)
            box.file.withLock { $0 = stored.file }
            try await app.testing().test(.GET, "/show") { response in
                #expect(response.headers[.contentType] == ["application/pdf"])
                #expect(response.headers["X-Content-Type-Options"] == ["nosniff"])
            }
        }
    }

    @Test("a file the app stored with a type of its own that is not listed downloads")
    func exportDownloads() async throws {
        try await withServe { app, _, box in
            for type in [HTTPMediaType.zip, .html, .plainText] {
                let file = try await app.cumulus.attachments.storePrivate(
                    Data("x".utf8), filename: "a", contentType: type)
                box.file.withLock { $0 = file }
                try await app.testing().test(.GET, "/show") { response in
                    #expect(response.headers.first(name: .contentDisposition) == #"attachment; filename="a""#)
                    #expect(response.headers.first(name: .cacheControl) == "private, no-store")
                }
            }
        }
    }

    @Test("data the app stored as a listed type is shown as that type, whatever its bytes are")
    func appNamedType() async throws {
        try await withServe { app, _, box in
            let file = try await app.cumulus.attachments.storePrivate(
                Data("<script>alert(1)</script>".utf8), filename: "a.pdf", contentType: .pdf)
            box.file.withLock { $0 = file }
            try await app.testing().test(.GET, "/show") { response in
                #expect(response.headers[.contentType] == ["application/pdf"])
                #expect(response.headers["X-Content-Type-Options"] == ["nosniff"])
                #expect(response.headers[.contentDisposition] == [#"inline; filename="a.pdf""#])
            }
        }
    }

    @Test("a part, a 416 and a 304 carry the same safety headers as the whole file")
    func headersOnEveryStatus() async throws {
        try await withServe { app, root, box in
            let stored = try await upload(
                Array("%PDF-1.7 body".utf8), filename: "a.pdf", declared: nil, to: app, root: root)
            box.file.withLock { $0 = stored.file }
            var eTag = ""
            try await app.testing().test(.GET, "/show") { eTag = $0.headers.first(name: .eTag) ?? "" }
            let cases: [(HTTPHeaders, HTTPStatus)] = [
                (["Range": "bytes=0-3"], .partialContent),
                (["Range": "bytes=999-"], .rangeNotSatisfiable),
                (["If-None-Match": eTag], .notModified),
            ]
            for (headers, status) in cases {
                try await app.testing().test(.GET, "/show", headers: headers) { response in
                    #expect(response.status == status)
                    #expect(response.headers["X-Content-Type-Options"] == ["nosniff"], "\(status)")
                    #expect(
                        response.headers[.contentDisposition] == [#"inline; filename="a.pdf""#], "\(status)")
                    #expect(response.headers[.cacheControl] == ["private, no-cache"], "\(status)")
                }
            }
        }
    }

    @Test("ranges: the parts Safari and seeking ask for, past the end, and If-Range")
    func ranges() async throws {
        try await withServe { app, root, box in
            // Past one 128 KiB read, so a part starts and ends mid-chunk.
            var bytes = InlineTypeTests.ftyp("isom")
            bytes += (0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) }
            let size = bytes.count
            let stored = try await upload(bytes, filename: "a.mp4", declared: nil, to: app, root: root)
            box.file.withLock { $0 = stored.file }

            for (header, part) in [
                ("bytes=0-1", 0..<2), ("bytes=0-", 0..<size), ("bytes=140000-280000", 140_000..<280_001),
                ("bytes=-500", (size - 500)..<size), ("bytes=299999-9999999", 299_999..<size),
            ] {
                try await app.testing().test(.GET, "/show", headers: ["Range": header]) { response in
                    #expect(response.status == .partialContent)
                    #expect(
                        response.headers[.contentRange] == [
                            "bytes \(part.lowerBound)-\(part.upperBound - 1)/\(size)"
                        ])
                    #expect(response.headers[.contentLength] == ["\(part.count)"])
                    #expect(response.headers[.contentType] == ["video/mp4"])
                    #expect(response.headers[.acceptRanges] == ["bytes"])
                    #expect(Array(response.body.readableBytesView) == Array(bytes[part]), "\(header)")
                }
            }
            try await app.testing().test(.GET, "/show", headers: ["Range": "bytes=\(size)-"]) { response in
                #expect(response.status == .rangeNotSatisfiable)
                #expect(response.headers[.contentRange] == ["bytes */\(size)"])
                #expect(response.body.readableBytes == 0)
            }
            for header in ["bytes=0-1,5-6", "bytes=x"] {
                try await app.testing().test(.GET, "/show", headers: ["Range": header]) { response in
                    #expect(response.status == .ok)
                    #expect(response.body.readableBytes == size)
                }
            }
            try await app.testing().test(
                .GET, "/show", headers: ["Range": "bytes=0-1", "Range": "bytes=4-5"]
            ) { response in
                #expect(response.status == .ok)
                #expect(response.body.readableBytes == size)
            }

            var eTag = ""
            try await app.testing().test(.GET, "/show") { eTag = $0.headers.first(name: .eTag) ?? "" }
            try await app.testing().test(
                .GET, "/show", headers: ["Range": "bytes=0-1", "If-Range": eTag]
            ) { #expect($0.status == .partialContent) }
            try await app.testing().test(
                .GET, "/show", headers: ["Range": "bytes=0-1", "If-Range": "\"old\""]
            ) { #expect($0.status == .ok) }
            try await app.testing().test(
                .GET, "/show", headers: ["Range": "bytes=0-1", "If-None-Match": eTag]
            ) { #expect($0.status == .notModified) }
        }
    }

    @Test("a part, the whole file and a HEAD go out over a real socket")
    func overASocket() async throws {
        try await withServe { app, root, box in
            let bytes = InlineTypeTests.ftyp("isom") + [UInt8](repeating: 7, count: 200_000)
            let stored = try await upload(bytes, filename: "a.mp4", declared: nil, to: app, root: root)
            box.file.withLock { $0 = stored.file }
            try await app.testing(method: .running(port: 0)).test(
                .GET, "/show", headers: ["Range": "bytes=8-11"]
            ) { response in
                #expect(response.status == .partialContent)
                #expect(response.body.string == "isom")
            }
            try await app.testing(method: .running(port: 0)).test(.GET, "/show") { response in
                #expect(response.body.readableBytes == bytes.count)
            }
            try await app.testing(method: .running(port: 0)).test(
                .HEAD, "/show", headers: ["Range": "bytes=8-11"]
            ) { response in
                #expect(response.status == .ok)
                #expect(response.headers[.contentLength] == ["\(bytes.count)"])
                #expect(response.body.readableBytes == 0)
            }
        }
    }

    @Test("a file not on disk is a 404, and serve needs a request")
    func missingFile() async throws {
        try await withServe { app, root, box in
            let stored = try await upload(
                Array("%PDF-1.7".utf8), filename: "a", declared: nil, to: app, root: root)
            await #expect(throws: AttachmentError.downloadOutsideRequest) {
                try await app.cumulus.attachments.serve(stored.file)
            }
            await app.cumulus.attachments.purge(stored.file)
            box.file.withLock { $0 = stored.file }
            try await app.testing().test(.GET, "/show") { #expect($0.status == .notFound) }
        }
    }
}

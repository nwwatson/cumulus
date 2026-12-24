import CumulusTesting
import Foundation
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

#if canImport(Darwin)
    import Darwin
#endif

/// `req.attachments.download` (#437, ADR 0069 decision 7, ADR 0082
/// decision 7): a private file streamed as a download, never held in
/// memory. No MongoDB.
@Suite("Attachment download")
struct AttachmentDownloadTests {
    /// The private file the `/download` route sends.
    private final class Box: Sendable {
        let file = Mutex<PrivateAttachment?>(nil)
        /// Whether the response the route returned had its body in memory.
        let buffered = Mutex<Bool?>(nil)
    }

    /// An application with storage at a temporary root and `GET /download`
    /// returning `req.attachments.download` of `box`'s file.
    private func withDownload(_ body: (Application, String, Box) async throws -> Void) async throws {
        try await withApp { app in
            let root = try app.cumulus.attachments.configureTemporaryRoot()
            let box = Box()
            app.get("download") { req async throws -> Response in
                guard let file = box.file.withLock({ $0 }) else { throw Abort(.notFound) }
                let response = try await req.attachments.download(file)
                box.buffered.withLock { $0 = response.body.buffer != nil }
                return response
            }
            try await body(app, root, box)
        }
    }

    @Test("a download carries the stored type, nosniff, attachment with a safe filename, and no-store")
    func downloadHeaders() async throws {
        try await withDownload { app, _, box in
            let bytes = Data("PK\u{3}\u{4} not really a zip".utf8)
            let file = try await app.cumulus.attachments.storePrivate(
                bytes, filename: "Export \"2026\"\r\n.zip", contentType: .zip)
            box.file.withLock { $0 = file }
            try await app.testing().test(.GET, "/download") { response in
                #expect(response.status == .ok)
                #expect(response.headers.first(name: .contentType) == "application/zip")
                #expect(response.headers.first(name: "X-Content-Type-Options") == "nosniff")
                #expect(
                    response.headers.first(name: .contentDisposition)
                        == #"attachment; filename="Export__2026_.zip""#)
                #expect(response.headers.first(name: .cacheControl) == "private, no-store")
                #expect(Data(response.body.readableBytesView) == bytes)
            }
        }
    }

    @Test("a private file not on disk is a 404 with nothing logged")
    func missingFileIs404() async throws {
        try await withDownload { app, _, box in
            let logs = LogRecorder()
            app.logger = Logger(label: "cumulus.download.test") { _ in CapturingLogHandler(recorder: logs) }
            let file = try await app.cumulus.attachments.storePrivate(
                Data([1]), filename: "a", contentType: .zip)
            await app.cumulus.attachments.purge(file)
            box.file.withLock { $0 = file }
            try await app.testing().test(.GET, "/download") { response in
                #expect(response.status == .notFound)
            }
            #expect(logs.errors.isEmpty, "\(logs.errors)")
        }
    }

    /// The open is the check (#580), so a purge can only come before it (the
    /// 404 above) or after it, here: once the response exists and before one
    /// byte of its body is read. Vapor opened the path again at that point
    /// and failed a response already promised.
    @Test("a file purged after the response exists is still sent whole, with nothing logged")
    func purgedBeforeTheBodyIsRead() async throws {
        try await withDownload { app, root, box in
            let logs = LogRecorder()
            app.logger = Logger(label: "cumulus.download.test") { _ in CapturingLogHandler(recorder: logs) }
            // More than two 128 KiB reads.
            let bytes = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            let file = try await app.cumulus.attachments.storePrivate(
                bytes, filename: "a.zip", contentType: .zip)
            box.file.withLock { $0 = file }
            let path = DiskLayout(root: root).privateOriginal(file.key)
            app.middleware.use(UnlinkAfterResponding(path: path), at: .beginning)
            try await app.testing().test(.GET, "/download") { response in
                #expect(response.status == .ok)
                #expect(Data(response.body.readableBytesView) == bytes)
            }
            #expect(!FileManager.default.fileExists(atPath: path))  // the unlink ran
            #expect(logs.errors.isEmpty, "\(logs.errors)")
        }
    }

    @Test("a download resumes: one range is a 206 with those bytes, still an attachment")
    func resumes() async throws {
        try await withDownload { app, _, box in
            let bytes = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            let file = try await app.cumulus.attachments.storePrivate(
                bytes, filename: "a.zip", contentType: .zip)
            box.file.withLock { $0 = file }
            var eTag = ""
            try await app.testing().test(.GET, "/download") { response in
                #expect(response.headers[.acceptRanges] == ["bytes"])
                eTag = response.headers.first(name: .eTag) ?? ""
            }
            // A client that resumes sends what it has as `If-Range`.
            for (headers, part) in [
                (["Range": "bytes=140000-"], 140_000..<300_000),
                (["Range": "bytes=140000-", "If-Range": eTag], 140_000..<300_000),
                (["Range": "bytes=10-19"], 10..<20),
                (["Range": "bytes=299999-9999999"], 299_999..<300_000),
            ] as [(HTTPHeaders, Range<Int>)] {
                try await app.testing().test(.GET, "/download", headers: headers) { response in
                    #expect(response.status == .partialContent)
                    #expect(
                        response.headers[.contentRange] == [
                            "bytes \(part.lowerBound)-\(part.upperBound - 1)/300000"
                        ])
                    #expect(response.headers[.contentDisposition] == [#"attachment; filename="a.zip""#])
                    #expect(response.headers[.cacheControl] == ["private, no-store"])
                    #expect(Data(response.body.readableBytesView) == bytes[part])
                }
            }
            try await app.testing().test(
                .GET, "/download", headers: ["Range": "bytes=10-19", "If-Range": "\"old\""]
            ) { response in
                #expect(response.status == .ok)
                #expect(response.body.readableBytes == bytes.count)
            }
            try await app.testing().test(.GET, "/download", headers: ["Range": "bytes=300000-"]) { response in
                #expect(response.status == .rangeNotSatisfiable)
                #expect(response.headers[.contentRange] == ["bytes */300000"])
            }
        }
    }

    /// 64 MiB written in 1 MiB chunks, never held whole by the test, and
    /// fetched over a real socket. The route records that the response it
    /// returned had no body in memory, which a read-then-send download
    /// fails. Peak RSS is printed for the PR (macOS reports bytes, Linux
    /// kilobytes); suites share the process, so it is not asserted.
    @Test("a 64 MiB private file is streamed, not loaded")
    func downloadStreamsLargeFile() async throws {
        try await withDownload { app, root, box in
            let chunk = 1 << 20
            let chunks = 64
            let spool = root + "tmp/uploads/"
            try FileManager.default.createDirectory(atPath: spool, withIntermediateDirectories: true)
            let path = spool + "large-download"
            #expect(FileManager.default.createFile(atPath: path, contents: nil))
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
            var pattern = [UInt8]((0..<chunk).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            var expected = SHA256()
            for index in 0..<chunks {
                pattern[0] = UInt8(index)
                expected.update(data: pattern)
                try handle.write(contentsOf: pattern)
            }
            try handle.close()
            let file = try app.cumulus.attachments.storePrivate(
                movingFileAt: path, filename: "large.bin", contentType: .binary)
            #expect(file.byteSize == chunk * chunks)
            box.file.withLock { $0 = file }

            let before = peakResidentSize()
            // A real socket: VaporTesting's running tester collects at most
            // 1 MiB, so the server is started here and Vapor's own client
            // collects the whole body (the one client-side copy).
            try await app.asyncBoot()
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let response: ClientResponse
            do {
                let port = try #require(app.http.server.shared.localAddress?.port)
                response = try await app.client.get(URI(string: "http://127.0.0.1:\(port)/download"))
            } catch {
                await app.server.shutdown()
                throw error
            }
            await app.server.shutdown()
            let after = peakResidentSize()
            #expect(response.status == .ok)
            #expect(response.headers.first(name: .contentLength) == "\(chunk * chunks)")
            let body = try #require(response.body)
            #expect(body.readableBytes == chunk * chunks)
            var received = SHA256()
            body.withUnsafeReadableBytes { received.update(bufferPointer: $0) }
            #expect(received.finalize() == expected.finalize())
            #expect(box.buffered.withLock { $0 } == false)
            print(
                "downloadStreamsLargeFile: \(chunk * chunks) bytes; peak RSS before \(before), after \(after) "
                    + "(peak RSS: bytes on macOS, KiB on Linux)")
            // Do not leave 64 MiB behind until shutdown.
            await app.cumulus.attachments.purge(file)
        }
    }
}

/// The process's peak resident size so far: `getrusage(RUSAGE_SELF).ru_maxrss`
/// on macOS (bytes); on Linux the `VmHWM` line of `/proc/self/status`
/// (kilobytes, the same high-water mark `ru_maxrss` reports there), read
/// as text so no Glibc spelling of `getrusage` is needed.
private func peakResidentSize() -> Int {
    #if canImport(Darwin)
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Int(usage.ru_maxrss)
    #else
        let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
        let line = status.split(separator: "\n").first { $0.hasPrefix("VmHWM:") } ?? ""
        let fields = line.split { $0 == " " || $0 == "\t" }
        return fields.count > 1 ? Int(fields[1]) ?? -1 : -1
    #endif
}

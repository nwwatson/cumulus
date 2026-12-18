import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// The file `/uploads/` streams from (#558, ADR 0084 amended 2026-12-17):
/// opened once, sent from that descriptor, closed when dropped.
@Suite("An opened file")
struct OpenedFileTests {
    /// A fresh temporary directory, removed afterwards.
    private func withDirectory(_ body: (String) async throws -> Void) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "cumulus-opened-file-\(UUID().uuidString)", isDirectory: true
        ).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        try await body(url.path + "/")
    }

    /// A testing application, shut down afterwards.
    private func withApp(_ body: (Application) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        do {
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    @Test("a missing path, or one through a regular file, is nil")
    func missingFileIsNil() async throws {
        try await withDirectory { directory in
            #expect(try OpenedFile.open(directory + "absent.png") == nil)
            try Data("x".utf8).write(to: URL(fileURLWithPath: directory + "file"))
            #expect(try OpenedFile.open(directory + "file/below.png") == nil)  // ENOTDIR
        }
    }

    @Test("a directory is nil")
    func directoryIsNil() async throws {
        try await withDirectory { directory in
            try FileManager.default.createDirectory(
                atPath: directory + "folder", withIntermediateDirectories: false)
            #expect(try OpenedFile.open(directory + "folder") == nil)
        }
    }

    @Test("a symlink to a regular file opens it, with the target's size")
    func opensThroughASymlink() async throws {
        try await withDirectory { directory in
            let bytes = Data(TestImages.png)
            try bytes.write(to: URL(fileURLWithPath: directory + "target.png"))
            try FileManager.default.createSymbolicLink(
                atPath: directory + "link.png", withDestinationPath: directory + "target.png")
            let opened = try #require(try OpenedFile.open(directory + "link.png"))
            #expect(opened.size == bytes.count)
        }
    }

    @Test("a file unlinked after it was opened is still sent whole")
    func unlinkedAfterOpenStillReads() async throws {
        try await withDirectory { directory in
            // More than two 128 KiB chunks, so the loop and its offsets run.
            let bytes = Data((0..<(300 * 1024)).map { UInt8($0 % 251) })
            let path = directory + "big.png"
            try bytes.write(to: URL(fileURLWithPath: path))
            let opened = try #require(try OpenedFile.open(path))
            #expect(unlink(path) == 0)
            #expect(!FileManager.default.fileExists(atPath: path))
            try await withApp { app in
                app.get("file") { request in opened.response(mediaType: .png, on: request) }
                try await app.testing().test(.GET, "/file") { response in
                    #expect(response.status == .ok)
                    #expect(response.headers.first(name: .contentLength) == "\(bytes.count)")
                    #expect(response.headers.first(name: .contentType) == "image/png")
                    #expect(Data(response.body.readableBytesView) == bytes)
                }
            }
        }
    }

    @Test("dropping it closes its descriptor")
    func droppingItClosesTheDescriptor() async throws {
        try await withDirectory { directory in
            let path = directory + "a.png"
            try Data(TestImages.png).write(to: URL(fileURLWithPath: path))
            // A `flock` belongs to its open file description and is released
            // only when that closes, so B can take it exactly when A is gone.
            var first = try OpenedFile.open(path)
            let second = try #require(try OpenedFile.open(path))
            #expect(first != nil)
            #expect(flock(first?.descriptor ?? -1, LOCK_EX | LOCK_NB) == 0)
            let refused = flock(second.descriptor, LOCK_EX | LOCK_NB)
            let code = errno
            #expect(refused == -1)
            #expect(code == EWOULDBLOCK)
            first = nil
            #expect(flock(second.descriptor, LOCK_EX | LOCK_NB) == 0)
        }
    }

    @Test("its ETag, Last-Modified and Content-Length are Vapor's asyncStreamFile's, byte for byte")
    func headersMatchVaporsStreamFile() async throws {
        // A changed ETag format would send every cached image back as a
        // full 200 once, so the format is pinned against Vapor itself.
        try await withDirectory { directory in
            let path = directory + "a.png"
            try Data(TestImages.png).write(to: URL(fileURLWithPath: path))
            try await withApp { app in
                app.get("ours") { request in
                    guard let opened = try OpenedFile.open(path) else { return Response(status: .notFound) }
                    return opened.response(mediaType: .png, on: request)
                }
                app.get("vapor") { request in
                    try await request.fileio.asyncStreamFile(at: path, mediaType: .png)
                }
                let ours = try await app.testing().sendRequest(.GET, "/ours")
                let vapor = try await app.testing().sendRequest(.GET, "/vapor")
                #expect(ours.status == .ok)
                #expect(vapor.status == .ok)
                for name: HTTPHeaders.Name in [.eTag, .lastModified, .contentLength] {
                    #expect(ours.headers.first(name: name) != nil, "\(name)")
                    #expect(ours.headers.first(name: name) == vapor.headers.first(name: name), "\(name)")
                }
            }
        }
    }

    @Test("If-None-Match equal to the ETag is a 304 with the ETag, Last-Modified and the length")
    func notModifiedCarriesTheLength() async throws {
        try await withDirectory { directory in
            let path = directory + "a.png"
            try Data(TestImages.png).write(to: URL(fileURLWithPath: path))
            try await withApp { app in
                app.get("file") { request in
                    guard let opened = try OpenedFile.open(path) else { return Response(status: .notFound) }
                    return opened.response(mediaType: .png, on: request)
                }
                var etag: String?
                var lastModified: String?
                try await app.testing().test(.GET, "/file") { response in
                    #expect(response.status == .ok)
                    etag = response.headers.first(name: .eTag)
                    lastModified = response.headers.first(name: .lastModified)
                }
                let tag = try #require(etag)
                #expect(lastModified != nil)
                try await app.testing().test(.GET, "/file", headers: ["If-None-Match": tag]) { response in
                    #expect(response.status == .notModified)
                    #expect(response.headers.first(name: .eTag) == tag)
                    #expect(response.headers.first(name: .lastModified) == lastModified)
                    #expect(response.headers.first(name: .contentLength) == "\(TestImages.png.count)")
                    #expect(response.body.readableBytes == 0)
                }
            }
        }
    }
}

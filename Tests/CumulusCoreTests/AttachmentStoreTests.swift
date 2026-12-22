import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// The Disk store (#437, ADR 0069 decisions 2, 8 and 9; ADR 0082 decisions
/// 1, 2, 6 and 10): where `store`, `storePrivate`, `exists` and `purge` put
/// and take files, and what a failure leaves. Every test writes under a
/// `configureTemporaryRoot()` directory. No MongoDB.
@Suite("Attachment store")
struct AttachmentStoreTests {
    @Test("store writes each type to public/<k0k1>/<k2k3>/<key>/original.<ext>, 0600 in 0700 directories")
    func storesEachType() async throws {
        try await withApp { app in
            let root = try app.cumulus.attachments.configureTemporaryRoot()
            for (bytes, type) in [
                (TestImages.jpeg, ImageType.jpeg), (TestImages.png, .png), (TestImages.gif, .gif),
                (TestImages.webp, .webp),
            ] {
                let stored = try await app.cumulus.attachments.store(
                    Data(bytes), filename: "../photos/cat.\(type.fileExtension)", accepting: .images)
                #expect(stored.contentType == type)
                #expect(stored.byteSize == bytes.count)
                #expect(stored.filename == "cat.\(type.fileExtension)")
                let key = stored.key.description
                let directory = root + "public/\(key.prefix(2))/\(key.dropFirst(2).prefix(2))/\(key)/"
                let path = directory + "original.\(type.fileExtension)"
                #expect(FileManager.default.contents(atPath: path) == Data(bytes))
                #expect(stored.url.description == "/uploads/\(key)/original.\(type.fileExtension)")
                #expect(try permissions(path) == 0o600)
                #expect(try permissions(directory) == 0o700)
                #expect(await app.cumulus.attachments.exists(stored))
            }
            #expect(contents(root + "tmp/uploads/").isEmpty)
        }
    }

    @Test("a refused store leaves no directory and no spool file")
    func refusedStoreLeavesNothing() async throws {
        try await withApp { app in
            let root = try app.cumulus.attachments.configureTemporaryRoot()
            await #expect(throws: AttachmentRefused.empty) {
                try await app.cumulus.attachments.store(Data(), filename: "empty.png", accepting: .images)
            }
            await #expect(throws: AttachmentRefused.notAnImage) {
                try await app.cumulus.attachments.store(
                    Data("GIF8".utf8), filename: "a.gif", accepting: .images)
            }
            #expect(contents(root + "public/").isEmpty)
            #expect(contents(root + "tmp/uploads/").isEmpty)
        }
    }

    @Test("an application's store works with no request: a job's path")
    func storeWithoutARequest() async throws {
        try await withApp { app in
            let root = try app.cumulus.attachments.configureTemporaryRoot()
            let store = app.cumulus.attachments
            #expect(store.request == nil)
            let file = try await store.storePrivate(
                Data("PK\u{3}\u{4} zip bytes".utf8), filename: "export 2026/12.zip", contentType: .zip)
            #expect(file.filename == "12.zip")
            #expect(file.byteSize == 14)
            let key = file.key.description
            let path = root + "private/\(key.prefix(2))/\(key.dropFirst(2).prefix(2))/\(key)/original"
            #expect(FileManager.default.contents(atPath: path) == Data("PK\u{3}\u{4} zip bytes".utf8))
            #expect(try permissions(path) == 0o600)
            let image = try await store.store(Data(TestImages.gif), filename: "a.gif", accepting: .images)
            #expect(await store.exists(image))
            await #expect(throws: AttachmentError.downloadOutsideRequest) { try await store.download(file) }
        }
    }

    @Test("storage used before configure, or with a relative root, is a typed error")
    func notConfigured() async throws {
        try await withApp { app in
            await #expect(throws: AttachmentError.notConfigured) {
                try await app.cumulus.attachments.store(
                    Data(TestImages.png), filename: "a.png", accepting: .images)
            }
            await #expect(throws: AttachmentError.notConfigured) {
                try await app.cumulus.attachments.storePrivate(Data([1]), filename: "a", contentType: .zip)
            }
            #expect(throws: AttachmentError.rootNotAbsolute(root: "storage/")) {
                try app.cumulus.attachments.configure(root: "storage/")
            }
            #expect(
                AttachmentError.notConfigured.description.contains("app.cumulus.attachments.configure(root:"))
        }
    }

    @Test("configure normalises the root and moves the upload spool under it")
    func configureMovesTheSpool() async throws {
        try await withApp { app in
            let parent = FileManager.default.temporaryDirectory.appendingPathComponent(
                "cumulus-configure-\(UUID().uuidString)"
            ).path
            defer { try? FileManager.default.removeItem(atPath: parent) }
            try app.cumulus.attachments.configure(root: parent + "/storage")
            #expect(app.cumulus.attachments.configuration?.layout.root == parent + "/storage/")
            #expect(app.cumulus.uploadSpoolDirectory == parent + "/storage/tmp/uploads/")
            // Nothing is created until something is stored, and then the
            // root's missing parents too.
            #expect(!FileManager.default.fileExists(atPath: parent))
            _ = try await app.cumulus.attachments.store(
                Data(TestImages.png), filename: "a.png", accepting: .images)
            #expect(FileManager.default.fileExists(atPath: parent + "/storage/public"))
        }
    }

    @Test("exists is true only for a stored public original")
    func exists() async throws {
        try await withApp { app in
            let store = app.cumulus.attachments
            let stray = try #require(AttachmentKey("0123456789abcdef0123456789abcdef"))
            let unconfigured = CumulusCore.Attachment(
                key: stray, filename: "a.png", contentType: .png, byteSize: 1)
            #expect(await store.exists(unconfigured) == false)
            try store.configureTemporaryRoot()
            let stored = try await store.store(Data(TestImages.png), filename: "a.png", accepting: .images)
            #expect(await store.exists(stored))
            #expect(await store.exists(unconfigured) == false)
            let wrongType = CumulusCore.Attachment(
                key: stored.key, filename: "a.jpg", contentType: .jpeg, byteSize: 1)
            #expect(await store.exists(wrongType) == false)
            let secret = try await store.storePrivate(Data([1, 2, 3]), filename: "a.png", contentType: .png)
            let forged = CumulusCore.Attachment(
                key: secret.key, filename: "a.png", contentType: .png, byteSize: 3)
            #expect(await store.exists(forged) == false)
        }
    }

    @Test("read returns a public original's bytes, from a job's store and a request's")
    func readReturnsTheBytes() async throws {
        try await withApp { app in
            try app.cumulus.attachments.configureTemporaryRoot()
            let stored = try await app.cumulus.attachments.store(
                Data(TestImages.webp), filename: "a.webp", accepting: .images)
            #expect(try await app.cumulus.attachments.read(stored) == Data(TestImages.webp))
            app.get("read", ":key") { req async throws -> Response in
                let key = try #require(AttachmentKey(try req.parameters.require("key")))
                let attachment = CumulusCore.Attachment(
                    key: key, filename: "a.webp", contentType: .webp, byteSize: 0)
                let bytes = try await req.attachments.read(attachment)
                return Response(status: .ok, body: .init(data: bytes ?? Data()))
            }
            try await app.testing().test(.GET, "/read/\(stored.key)") { response in
                #expect(Data(buffer: response.body) == Data(TestImages.webp))
            }
        }
    }

    @Test("read is nil for an unknown, purged, private or wrong-type key")
    func readMissingIsNil() async throws {
        try await withApp { app in
            let store = app.cumulus.attachments
            try store.configureTemporaryRoot()
            let stray = try #require(AttachmentKey("0123456789abcdef0123456789abcdef"))
            #expect(
                try await store.read(
                    CumulusCore.Attachment(key: stray, filename: "a.png", contentType: .png, byteSize: 1))
                    == nil)
            let stored = try await store.store(Data(TestImages.png), filename: "a.png", accepting: .images)
            #expect(
                try await store.read(
                    CumulusCore.Attachment(
                        key: stored.key, filename: "a.jpg", contentType: .jpeg, byteSize: 1))
                    == nil)
            await store.purge(stored)
            #expect(try await store.read(stored) == nil)
            let secret = try await store.storePrivate(Data([1, 2, 3]), filename: "a.png", contentType: .png)
            #expect(
                try await store.read(
                    CumulusCore.Attachment(key: secret.key, filename: "a.png", contentType: .png, byteSize: 3)
                )
                    == nil)
        }
    }

    @Test(
        "read before configure is notConfigured; a directory, a FIFO or an unreadable original is readFailed")
    func readFailuresAreTyped() async throws {
        try await withApp { app in
            let store = app.cumulus.attachments
            let stray = try #require(AttachmentKey("0123456789abcdef0123456789abcdef"))
            let attachment = CumulusCore.Attachment(
                key: stray, filename: "a.png", contentType: .png, byteSize: 1)
            await #expect(throws: AttachmentError.notConfigured) { try await store.read(attachment) }
            let root = try store.configureTemporaryRoot()
            let key = stray.description
            let original = root + "public/\(key.prefix(2))/\(key.dropFirst(2).prefix(2))/\(key)/original.png"
            try FileManager.default.createDirectory(atPath: original, withIntermediateDirectories: true)
            let error = await #expect(throws: AttachmentError.self) { try await store.read(attachment) }
            #expect(error == .readFailed(path: original, reason: "not a regular file"))
            #expect(error?.description.contains(original) == true)

            // A FIFO is refused without waiting for a writer (`O_NONBLOCK`).
            try FileManager.default.removeItem(atPath: original)
            #expect(mkfifo(original, 0o600) == 0)
            let fifo = await #expect(throws: AttachmentError.self) { try await store.read(attachment) }
            #expect(fifo == .readFailed(path: original, reason: "not a regular file"))
            try FileManager.default.removeItem(atPath: original)

            // An unreadable file is a failure, not `nil`. Root reads a mode
            // 000 file anyway (the Linux container runs as root), so the row
            // only means something for another user.
            let stored = try await store.store(Data(TestImages.png), filename: "a.png", accepting: .images)
            let storedKey = stored.key.description
            let storedPath =
                root
                + "public/\(storedKey.prefix(2))/\(storedKey.dropFirst(2).prefix(2))/\(storedKey)/original.png"
            #expect(chmod(storedPath, 0) == 0)
            defer { _ = chmod(storedPath, 0o600) }
            if geteuid() != 0 {
                let denied = await #expect(throws: AttachmentError.self) { try await store.read(stored) }
                #expect(denied == .readFailed(path: storedPath, reason: String(cString: strerror(EACCES))))
            }
        }
    }

    @Test("purge removes the key's directory and leaves the shards; nil and a missing key do nothing")
    func purge() async throws {
        try await withApp { app in
            let store = app.cumulus.attachments
            let root = try store.configureTemporaryRoot()
            await store.purge(Optional<CumulusCore.Attachment>.none)
            await store.purge(Optional<PrivateAttachment>.none)
            let stored = try await store.store(Data(TestImages.png), filename: "a.png", accepting: .images)
            let key = stored.key.description
            let shard = root + "public/\(key.prefix(2))/\(key.dropFirst(2).prefix(2))/"
            await store.purge(stored)
            #expect(!FileManager.default.fileExists(atPath: shard + key))
            #expect(FileManager.default.fileExists(atPath: shard))
            #expect(await store.exists(stored) == false)
            await store.purge(stored)  // already gone: nothing to do

            let secret = try await store.storePrivate(Data([1]), filename: "a", contentType: .zip)
            let privateKey = secret.key.description
            await store.purge(secret)
            #expect(
                !FileManager.default.fileExists(
                    atPath: root
                        + "private/\(privateKey.prefix(2))/\(privateKey.dropFirst(2).prefix(2))/\(privateKey)"
                ))
        }
    }

    @Test("purge removes the original and the variants even when the directory cannot be removed")
    func purgeRemovesTheFilesItCan() async throws {
        try await withApp { app in
            let store = app.cumulus.attachments
            let root = try store.configureTemporaryRoot()
            let layout = DiskLayout(root: root)
            let stored = try await store.store(Data(TestImages.png), filename: "a.png", accepting: .images)
            let directory = layout.publicDirectory(for: stored.key)
            try Data(TestImages.webp).write(to: URL(fileURLWithPath: directory + "limit-w768-webp80.webp"))
            // A directory cannot be unlinked (EPERM on macOS, EISDIR on Linux).
            try FileManager.default.createDirectory(
                atPath: directory + "stuck", withIntermediateDirectories: false)
            await store.purge(stored)
            #expect(contents(directory) == ["stuck"])
            #expect(await store.exists(stored) == false)

            // A rebuilt value with the wrong type still removes the real original.
            let other = try await store.store(Data(TestImages.png), filename: "b.png", accepting: .images)
            let wrongType = CumulusCore.Attachment(
                key: other.key, filename: "b.jpg", contentType: .jpeg, byteSize: 1)
            await store.purge(wrongType)
            #expect(!FileManager.default.fileExists(atPath: layout.publicOriginal(other.key, .png)))
            #expect(!FileManager.default.fileExists(atPath: layout.publicDirectory(for: other.key)))
            #expect(await store.exists(other) == false)
        }
    }

    @Test("a root under a regular file is a typed write failure, and nothing is left in the spool")
    func storageFailureIsTyped() async throws {
        try await withApp { app in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(
                "cumulus-not-a-directory-\(UUID().uuidString)")
            try Data("x".utf8).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            try app.cumulus.attachments.configure(root: file.path + "/storage/")
            do {
                _ = try await app.cumulus.attachments.store(
                    Data(TestImages.png), filename: "a.png", accepting: .images)
                Issue.record("stored under a regular file")
            } catch let error as AttachmentError {
                guard case .writeFailed(let path, _) = error else {
                    Issue.record("unexpected \(error)")
                    return
                }
                #expect(path.hasPrefix(file.path))
                #expect(error.description.contains("writable"))
            }
        }
    }

    @Test("the download filename keeps ASCII letters, digits and . _ - + @, at most 64 of them")
    func headerFilename() {
        #expect(AttachmentStore.headerFilename("export-2026_12.zip") == "export-2026_12.zip")
        #expect(AttachmentStore.headerFilename("a\"b\r\nc;d é.zip") == "a_b__c_d__.zip")
        #expect(AttachmentStore.headerFilename("") == "download")
        #expect(AttachmentStore.headerFilename(String(repeating: "x", count: 100)).count == 64)
        #expect(AttachmentStore.headerFilename("ada+report@prose.zip") == "ada+report@prose.zip")
        // A long name keeps a short extension (ADR 0092 decision 5).
        let x = { String(repeating: "x", count: $0) }
        #expect(AttachmentStore.headerFilename(x(60) + ".pdf") == x(60) + ".pdf")
        #expect(AttachmentStore.headerFilename(x(61) + ".pdf") == x(60) + ".pdf")
        #expect(AttachmentStore.headerFilename(x(70) + ".abcdefghij") == x(53) + ".abcdefghij")
        #expect(AttachmentStore.headerFilename(x(70) + ".abcdefghijk") == x(64))
        #expect(AttachmentStore.headerFilename(x(70) + ".") == x(64))
        #expect(AttachmentStore.headerFilename(x(70) + ".p\"f") == x(64))
    }

    @Test("a refused store inside Group(errors: .json) answers 422 with the sentence")
    func refusedStoreIsJSON422() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.attachments.configureTemporaryRoot()
            try app.cumulus.routes(StoreJSONRoutes.self)
            try await app.testing().test(
                .POST, "/api/assets", headers: ["Content-Type": "application/json"],
                body: ByteBuffer(string: #"{"name":"x"}"#)
            ) { response in
                #expect(response.status == .unprocessableEntity)
                #expect(
                    response.body.string == #"{"error":"The file must be a JPEG, PNG, GIF or WebP image"}"#)
            }
        }
    }
}

private struct StoreJSONOK: Codable, Sendable {
    var url: String
}

private struct StoreJSONController: Controller {
    func create(_ req: Request) async throws -> JSONResponse<StoreJSONOK> {
        let image = try await req.attachments.store(
            Data("<svg/>".utf8), filename: "x.svg", accepting: .images)
        return .created(StoreJSONOK(url: image.url.description))
    }
}

private enum StoreJSONRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(formToken: .skip, errors: .json) {
            PostRoute("api/assets", StoreJSONController.create)
        }
    }
}

/// The permission bits of `path`.
func permissions(_ path: String) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: path)
    return (attributes[.posixPermissions] as? Int ?? 0) & 0o777
}

/// The names in `directory`; empty when it does not exist.
private func contents(_ directory: String) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
}

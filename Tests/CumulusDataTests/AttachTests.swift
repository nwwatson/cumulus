import CumulusCore
import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

/// A model whose `save` most of these tests stand in for. The suite is the
/// only writer of `attach_probes` and drops it around every case.
@Model("attach_probes")
private struct AttachProbe {
    var id: ObjectID
    var title: String
    var image: CumulusCore.Attachment?

    static var readonlyFields: [PartialKeyPath<AttachProbe>] { [\.image] }
}

/// Runs `body` with a testing app connected to the test database, with no
/// probes stored.
private func withProbes(_ body: (Application, Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        try? await db.mongo[AttachProbe.collection].drop()
        do {
            try await body(app, db)
        } catch {
            try? await db.mongo[AttachProbe.collection].drop()
            throw error
        }
        try? await db.mongo[AttachProbe.collection].drop()
    }
}

/// Writes `bytes` to a new spool file under `root` and returns the upload
/// `req.form` would have decoded for it.
func spooledUpload(_ bytes: [UInt8], under root: String, filename: String = "photo.png") throws
    -> UploadedFile
{
    let spool = root + "tmp/uploads/"
    try FileManager.default.createDirectory(atPath: spool, withIntermediateDirectories: true)
    let path = spool + UUID().uuidString
    try Data(bytes).write(to: URL(fileURLWithPath: path))
    return UploadedFile(
        filename: filename, declaredContentType: "image/png", byteCount: bytes.count, spoolPath: path)
}

/// Every key directory under `root`'s `public/` (depth three: two shards,
/// then the key).
func keyDirectories(under root: String) -> [String] {
    let manager = FileManager.default
    var found: [String] = []
    let base = root + "public/"
    for first in (try? manager.contentsOfDirectory(atPath: base)) ?? [] {
        for second in (try? manager.contentsOfDirectory(atPath: base + first)) ?? [] {
            found += (try? manager.contentsOfDirectory(atPath: base + first + "/" + second)) ?? []
        }
    }
    return found.sorted()
}

/// `attach(_:to:of:on:accepting:save:)`'s order (#437, ADR 0069 decision 9,
/// ADR 0094): what runs, what is stored and what is purged around the `save`
/// closure.
@Suite(
    "Attach", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct AttachTests {
    @Test("a refused file is a ValidationFailed on the field, and save never runs")
    func refusedFileIsAFieldError() async throws {
        try await withProbes { app, db in
            let root = try app.cumulus.attachments.configureTemporaryRoot()
            var probe = AttachProbe(id: ObjectID(), title: "A", image: nil)
            var saves = 0
            for (bytes, message) in [
                (Array("<svg/>".utf8), "Image must be a JPEG, PNG, GIF or WebP image"),
                ([], "Image must be a JPEG, PNG, GIF or WebP image"),
                (
                    TestImages.pngHeader(width: 50_000, height: 50_000),
                    "Image has too many pixels (the limit is 40 megapixels)"
                ),
            ] {
                let upload = try spooledUpload(bytes, under: root)
                do {
                    try await app.cumulus.attachments.attach(upload, to: \.image, of: &probe, on: db) { _ in
                        saves += 1
                    }
                    Issue.record("attached \(bytes.count) bytes")
                } catch let failed as ValidationFailed<AttachProbe> {
                    #expect(failed.errors.fullMessages == [message])
                    #expect(failed.errors[\.image].count == 1)
                }
            }
            #expect(saves == 0)
            #expect(probe.image == nil)
            #expect(keyDirectories(under: root).isEmpty)
        }
    }

    @Test("a nil file runs save once and stores nothing")
    func nilFileSavesOnly() async throws {
        try await withProbes { app, db in
            let root = try app.cumulus.attachments.configureTemporaryRoot()
            let kept = try await app.cumulus.attachments.store(
                Data(TestImages.png), filename: "kept.png", accepting: .images)
            var probe = AttachProbe(id: ObjectID(), title: "A", image: kept)
            var saves = 0
            try await app.cumulus.attachments.attach(nil, to: \.image, of: &probe, on: db) { probe in
                saves += 1
                probe.title = "B"
            }
            #expect(saves == 1)
            #expect(probe.title == "B")
            #expect(probe.image == kept)
            #expect(keyDirectories(under: root) == [kept.key.description])
        }
    }

    @Test("save sees the new value; after it returns, the replaced file is purged")
    func replacedFileIsPurgedAfterSave() async throws {
        try await withProbes { app, db in
            let store = app.cumulus.attachments
            let root = try store.configureTemporaryRoot()
            let old = try await store.store(Data(TestImages.png), filename: "old.png", accepting: .images)
            var probe = AttachProbe(id: ObjectID(), title: "A", image: old)
            try await probe.create(on: db)
            try await store.attach(
                try spooledUpload(TestImages.gif, under: root), to: \.image, of: &probe, on: db
            ) {
                probe in
                #expect(probe.image?.contentType == .gif)
                #expect(await store.exists(old))
            }
            let new = try #require(probe.image)
            #expect(new.contentType == .gif)
            #expect(await store.exists(new))
            #expect(await store.exists(old) == false)
            #expect(keyDirectories(under: root) == [new.key.description])
        }
    }

    @Test("when save throws, the new file is removed, the old value restored, and the error rethrown")
    func failedSaveRestores() async throws {
        struct SaveFailed: Error {}
        try await withProbes { app, db in
            let store = app.cumulus.attachments
            let root = try store.configureTemporaryRoot()
            let old = try await store.store(Data(TestImages.png), filename: "old.png", accepting: .images)
            var probe = AttachProbe(id: ObjectID(), title: "A", image: old)
            await #expect(throws: SaveFailed.self) {
                try await store.attach(
                    try spooledUpload(TestImages.jpeg, under: root), to: \.image, of: &probe, on: db
                ) {
                    _ in throw SaveFailed()
                }
            }
            #expect(probe.image == old)
            #expect(keyDirectories(under: root) == [old.key.description])
        }
    }

    @Test("a storage failure is rethrown before save runs")
    func storageFailureSkipsSave() async throws {
        try await withProbes { app, db in
            let root = try app.cumulus.attachments.configureTemporaryRoot()
            let upload = try spooledUpload(TestImages.png, under: root)
            // `public` is a regular file: no key directory can be made.
            try Data("x".utf8).write(to: URL(fileURLWithPath: root + "public"))
            var probe = AttachProbe(id: ObjectID(), title: "A", image: nil)
            var saves = 0
            do {
                try await app.cumulus.attachments.attach(upload, to: \.image, of: &probe, on: db) { _ in
                    saves += 1
                }
                Issue.record("attached under a regular file")
            } catch let error as AttachmentError {
                guard case .writeFailed = error else {
                    Issue.record("unexpected \(error)")
                    return
                }
            }
            #expect(saves == 0)
            #expect(probe.image == nil)
        }
    }
}

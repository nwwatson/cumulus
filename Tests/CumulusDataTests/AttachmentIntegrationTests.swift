import CumulusCore
import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// Attachments against a real server (#437, ADR 0069 decisions 3 and 9): the
// field round-trips as a four-key sub-document, `attach` purges only after
// the save, a failed save leaves no orphan, and a storage failure writes no
// document. The suite is the only writer of `attachment_probe_posts` and
// `attachment_probe_exports` and drops both at the start and the end of
// every case.

@Model("attachment_probe_posts")
private struct ProbePost {
    var id: ObjectID
    var title: String
    var featuredImage: CumulusCore.Attachment?

    static var readonlyFields: [PartialKeyPath<ProbePost>] { [\.featuredImage] }

    static var validations: [ValidationRule<ProbePost>] {
        [.presence(\.title)]
    }
}

@Model("attachment_probe_exports")
private struct ProbeExport {
    var id: ObjectID
    var file: PrivateAttachment?
}

private func drop(_ db: Database) async {
    try? await db.mongo[ProbePost.collection].drop()
    try? await db.mongo[ProbeExport.collection].drop()
}

/// Runs `body` with a testing app whose storage is at a temporary root,
/// connected to the test database with both collections empty.
private func withAttachments(_ body: (Application, Database, String) async throws -> Void) async throws {
    try await withApp { app in
        let root = try app.cumulus.attachments.configureTemporaryRoot()
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        await drop(db)
        do {
            try await body(app, db, root)
        } catch {
            await drop(db)
            throw error
        }
        await drop(db)
    }
}

private struct ProbeUploadDraft: Decodable, Sendable {
    var title: String
    var image: UploadedFile?
}

private struct ProbeUploadsController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        let draft = try req.form(ProbeUploadDraft.self)
        var post = ProbePost(id: ObjectID(), title: draft.title, featuredImage: nil)
        try await req.attachments.attach(draft.image, to: \.featuredImage, of: &post, on: req.db) {
            try await $0.create(on: req.db)
        }
        return .redirect(to: ProbeUploadRoutes.posts.path())
    }
}

private enum ProbeUploadRoutes: RouteDefinition {
    static let posts = PostRoute("probe_posts", ProbeUploadsController.create).acceptingUploads(upTo: "1mb")
    static var body: some RouteContent {
        CumulusCore.Group(formToken: .skip) { posts }
    }
}

@Suite(
    "Attachment integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct AttachmentIntegrationTests {
    @Test("Attachment? and PrivateAttachment? round-trip as four keys, and nil is queryable")
    func attachmentFieldRoundTrips() async throws {
        try await withAttachments { app, db, _ in
            let store = app.cumulus.attachments
            let image = try await store.store(Data(TestImages.webp), filename: "cat.webp", accepting: .images)
            var with = ProbePost(id: ObjectID(), title: "With", featuredImage: image)
            var without = ProbePost(id: ObjectID(), title: "Without", featuredImage: nil)
            try await with.create(on: db)
            try await without.create(on: db)

            let raw = try #require(try await db.mongo[ProbePost.collection].findOne(["_id": with.id]))
            let stored = try #require(raw["featuredImage"] as? Document)
            #expect(Set(stored.keys) == ["key", "filename", "contentType", "byteSize"])
            #expect(stored["key"] as? String == image.key.description)
            #expect(stored["contentType"] as? String == "image/webp")

            #expect(try await ProbePost.find(\.id, with.id, on: db).featuredImage == image)
            #expect(try await ProbePost.where(\.featuredImage == nil).all(on: db).map(\.id) == [without.id])
            #expect(try await ProbePost.where(\.featuredImage != nil).all(on: db).map(\.id) == [with.id])

            let file = try await store.storePrivate(
                Data("zip".utf8), filename: "export.zip", contentType: .zip)
            var export = ProbeExport(id: ObjectID(), file: file)
            try await export.create(on: db)
            let rawExport = try #require(
                try await db.mongo[ProbeExport.collection].findOne(["_id": export.id]))
            let storedFile = try #require(rawExport["file"] as? Document)
            #expect(Set(storedFile.keys) == ["key", "filename", "contentType", "byteSize"])
            #expect(storedFile["contentType"] as? String == "application/zip")
            #expect(try await ProbeExport.find(\.id, export.id, on: db).file == file)
        }
    }

    @Test("a replaced file is removed only after the save; delete then purges the last one")
    func replacePurgesOldFile() async throws {
        try await withAttachments { app, db, root in
            let store = app.cumulus.attachments
            var post = ProbePost(id: ObjectID(), title: "Post", featuredImage: nil)
            try await store.attach(
                try spooledUpload(TestImages.png, under: root), to: \.featuredImage, of: &post, on: db
            ) {
                try await $0.create(on: db)
            }
            let old = try #require(post.featuredImage)
            #expect(try await ProbePost.find(\.id, post.id, on: db).featuredImage == old)

            try await store.attach(
                try spooledUpload(TestImages.jpeg, under: root), to: \.featuredImage, of: &post, on: db
            ) {
                #expect(await store.exists(old), "the old file went before the save")
                try await $0.save(on: db)
            }
            let new = try #require(post.featuredImage)
            #expect(new != old)
            #expect(await store.exists(old) == false)
            #expect(await store.exists(new))
            #expect(try await ProbePost.find(\.id, post.id, on: db).featuredImage == new)
            #expect(keyDirectories(under: root) == [new.key.description])

            #expect(try await post.delete(on: db))
            await store.purge(post.featuredImage)
            #expect(keyDirectories(under: root).isEmpty)
        }
    }

    @Test("a save that fails validation keeps the old file and leaves no orphan of the new one")
    func failedSaveLeavesNoOrphan() async throws {
        try await withAttachments { app, db, root in
            let store = app.cumulus.attachments
            var post = ProbePost(id: ObjectID(), title: "Post", featuredImage: nil)
            try await store.attach(
                try spooledUpload(TestImages.png, under: root), to: \.featuredImage, of: &post, on: db
            ) {
                try await $0.create(on: db)
            }
            let old = try #require(post.featuredImage)

            post.title = ""
            await #expect(throws: ValidationFailed<ProbePost>.self) {
                try await store.attach(
                    try spooledUpload(TestImages.gif, under: root), to: \.featuredImage, of: &post, on: db
                ) {
                    try await $0.save(on: db)
                }
            }
            #expect(post.featuredImage == old)
            #expect(await store.exists(old))
            #expect(keyDirectories(under: root) == [old.key.description])
            #expect(try await ProbePost.find(\.id, post.id, on: db).featuredImage == old)

            // With no old file: nothing at all is left.
            var fresh = ProbePost(id: ObjectID(), title: "", featuredImage: nil)
            await #expect(throws: ValidationFailed<ProbePost>.self) {
                try await store.attach(
                    try spooledUpload(TestImages.gif, under: root), to: \.featuredImage, of: &fresh, on: db
                ) {
                    try await $0.create(on: db)
                }
            }
            #expect(fresh.featuredImage == nil)
            #expect(keyDirectories(under: root) == [old.key.description])
            #expect(try await ProbePost.count(on: db) == 1)
        }
    }

    @Test("a storage failure is a typed error, writes no document, and is the 500 page through a request")
    func storageFailureWritesNoDocument() async throws {
        try await withAttachments { app, db, root in
            // A root under a regular file: nothing can be made there.
            let file = root + "not-a-directory"
            try Data("x".utf8).write(to: URL(fileURLWithPath: file))
            let upload = try spooledUpload(TestImages.png, under: root)
            try app.cumulus.attachments.configure(root: file + "/storage/")
            var post = ProbePost(id: ObjectID(), title: "Post", featuredImage: nil)
            do {
                try await app.cumulus.attachments.attach(upload, to: \.featuredImage, of: &post, on: db) {
                    try await $0.create(on: db)
                }
                Issue.record("attached under a regular file")
            } catch let error as AttachmentError {
                guard case .writeFailed = error else {
                    Issue.record("unexpected \(error)")
                    return
                }
            }
            #expect(try await ProbePost.count(on: db) == 0)
            // A request removes its own spool files; this hand-made one is the test's.
            try FileManager.default.removeItem(atPath: upload.spoolPath)

            // Through a request: the spool works, `public` is a regular file.
            try app.cumulus.attachments.configure(root: root)
            try Data("x".utf8).write(to: URL(fileURLWithPath: root + "public"))
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(ProbeUploadRoutes.self)
            let form = TestBrowser().multipart(
                fields: ["title": "Post"],
                files: ["image": .init(filename: "a.png", contentType: "image/png", bytes: TestImages.png)])
            try await app.testing().test(.POST, "/probe_posts", headers: form.headers, body: form.body) {
                response in
                #expect(response.status == .internalServerError)
            }
            #expect(try await ProbePost.count(on: db) == 0)
            #expect((try? FileManager.default.contentsOfDirectory(atPath: root + "tmp/uploads")) ?? [] == [])
        }
    }
}

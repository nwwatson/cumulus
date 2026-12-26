import CumulusCore
import CumulusData
import CumulusQueue
import CumulusTesting
import Foundation
import Testing
import Vapor

// ADR 0069's `storeFromJobContext` (#437): a job stores a private file and a
// public image with `job.application.cumulus.attachments`, no `Request`
// anywhere, and the documents it saves refer to files on disk. Lives here,
// not in CumulusDataTests, because that target does not depend on
// CumulusQueue. Runs in its own scratch database (`withQueue`).

@Model("attachment_job_exports")
private struct JobExport {
    var id: ObjectID
    var file: PrivateAttachment?
    var cover: CumulusCore.Attachment?

    static var readonlyFields: [PartialKeyPath<JobExport>] { [\.cover] }
}

/// Builds an export's bytes and stores them, as Prose's export job does.
private struct BuildExportJob: Job {
    var exportID: ObjectID

    func perform(_ job: JobContext) async throws {
        guard var export = try await JobExport.where(\.id == exportID).first(on: job.db) else { return }
        let attachments = job.application.cumulus.attachments
        export.file = try await attachments.storePrivate(
            Data("PK\u{3}\u{4} export".utf8), filename: "export.zip", contentType: .zip)
        let cover = try await attachments.store(
            Data(TestImages.png), filename: "cover.png", accepting: .images)
        try await attachments.attach(cover, to: \.cover, of: &export, on: job.db) {
            try await $0.save(on: job.db)
        }
    }
}

@Suite(
    "Attachments in a job",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() },
    .timeLimit(.minutes(1))
)
struct AttachmentJobTests {
    @Test("a job stores a private file and an image with no request")
    func storeFromJobContext() async throws {
        try await withQueue(jobs: [BuildExportJob.self]) { app, db in
            let root = try app.cumulus.attachments.configureTemporaryRoot()
            var export = JobExport(id: ObjectID(), file: nil, cover: nil)
            try await export.create(on: db)

            try await app.cumulus.queue.enqueue(BuildExportJob(exportID: export.id))
            try await app.cumulus.queue.performEnqueued()

            let stored = try await JobExport.find(\.id, export.id, on: db)
            let file = try #require(stored.file)
            let cover = try #require(stored.cover)
            let key = file.key.description
            let path = root + "private/\(key.prefix(2))/\(key.dropFirst(2).prefix(2))/\(key)/original"
            #expect(FileManager.default.contents(atPath: path) == Data("PK\u{3}\u{4} export".utf8))
            #expect(await app.cumulus.attachments.exists(cover))
            #expect(cover.contentType == .png)
        }
    }
}

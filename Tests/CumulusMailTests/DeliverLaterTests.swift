import CumulusData
import CumulusQueue
import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusMail

// ADR 0042 decision 6, ADR 0043 decisions 2 and 5: `deliverLater` stores one
// job; a worker (here `performEnqueued()`) sends it. The Mongo cases run on
// the real queue against a scratch database each; the only stand-in is the
// delivery adapter, the test seam of ADR 0042 decision 8.

private let mongoReachable = ConditionTrait.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") {
    await TestDatabase.isReachable()
}

/// Every stored job.
private func storedJobs(_ db: Database) async throws -> [JobRecord] {
    try await JobRecord.all(on: db)
}

/// The one stored job.
private func onlyJob(_ db: Database) async throws -> JobRecord {
    let jobs = try await storedJobs(db)
    try #require(jobs.count == 1)
    return jobs[0]
}

let retryable: [MailDeliveryError] = [
    .unavailable(status: 503), .transport("connection reset"),
    .notWritten(path: "/tmp/mail", reason: "disk full"),
]

/// How each unretryable case arises: the delivery throws it, or the sender
/// is changed after the enqueue.
enum Unretryable: CaseIterable, CustomTestStringConvertible {
    case rejected, noSender, unsafeHeader

    var testDescription: String { "\(self)" }

    var expected: MailDeliveryError {
        switch self {
        case .rejected: .rejected(status: 400, body: "bad recipient")
        case .noSender: .noSender
        case .unsafeHeader: .unsafeHeaderValue(field: .fromAddress)
        }
    }
}

@Suite("deliverLater")
struct DeliverLaterTests {
    @Test("deliverLater stores one job and delivers nothing", mongoReachable)
    func deliverLaterDoesNotDeliverInline() async throws {
        try await withQueuedMailApp { app, db in
            let outbox = app.cumulus.mail.recording()
            let mail = greeting()
            try await mail.deliverLater(on: app.cumulus.queue)

            #expect(outbox.all.isEmpty)
            let job = try await onlyJob(db)
            #expect(job.name == "Cumulus.DeliverMail")
            #expect(job.state == .ready)
            #expect(job.attempts == 0)
            let queued = try await app.cumulus.queue.enqueued(DeliverMailJob.self)
            #expect(queued.map(\.mail) == [mail])
        }
    }

    @Test(
        "a queued mail equals the mail deliverNow sends", mongoReachable,
        arguments: [
            greeting(
                to: "ada@例え.example", name: "Ada \"The Countess\" Lovelace", subject: "Grüße — ✓",
                listUnsubscribe: "https://example.com/u?t=abc&x=1"),
            greeting(),
            {
                var mail = greeting()
                mail.metadata = ["newsletter_id": "65f0a1b2c3d4e5f6a7b8c9d0", "list.id": "7"]
                mail.tracking = [.opens, .clicks]
                return mail
            }(),
        ])
    func queuedMailEqualsImmediateMail(mail: Mail) async throws {
        try await withQueuedMailApp { app, _ in
            let outbox = app.cumulus.mail.recording()
            try await mail.deliverNow(on: app.cumulus.mail)
            try await mail.deliverLater(on: app.cumulus.queue)
            try await app.cumulus.queue.performEnqueued()

            #expect(outbox.all.count == 2)
            let now = try #require(outbox.all.first)
            let later = try #require(outbox.all.last)
            #expect(later.mail == now.mail)
            #expect(later.mail == mail)
            #expect(later.from == now.from)
            #expect(later.linkPaths == now.linkPaths)
        }
    }

    /// The codec a real queued job goes through, with no Mongo.
    @Test("a job encoded before metadata existed decodes with both empty")
    func mailJobEncodedBeforeMetadataDecodes() throws {
        var document = try BSONEncoder().encode(DeliverMailJob(mail: greeting()))
        var mail = try #require(document["mail"] as? Document)
        mail["metadata"] = nil
        mail["tracking"] = nil
        try #require(Set(mail.keys) == ["to", "subject", "html", "text"])
        document["mail"] = mail
        let job = try BSONDecoder().decode(DeliverMailJob.self, from: document)
        #expect(job.mail == greeting())
    }

    @Test("a job queued before metadata existed is delivered", mongoReachable)
    func jobQueuedBeforeMetadataIsDelivered() async throws {
        try await withQueuedMailApp { app, db in
            let outbox = app.cumulus.mail.recording()
            try await greeting().deliverLater(on: app.cumulus.queue)
            _ = try await db.mongo["cumulus_jobs"].updateMany(
                where: [:],
                to: ["$unset": ["payload.mail.metadata": 1, "payload.mail.tracking": 1]])
            let stored = try await onlyJob(db)
            let mail = try #require(stored.payload["mail"] as? Document)
            try #require(mail["metadata"] == nil && mail["tracking"] == nil)
            try await app.cumulus.queue.performEnqueued()
            #expect(outbox.all.count == 1)
            #expect(outbox.all.first?.mail == greeting())
        }
    }

    @Test("performEnqueued delivers without a worker", mongoReachable)
    func performEnqueuedDeliversWithoutAWorker() async throws {
        try await withQueuedMailApp { app, db in
            let outbox = app.cumulus.mail.recording()
            #expect(app.cumulus.queue.worker == nil)
            try await greeting().deliverLater(on: app.cumulus.queue)
            try await app.cumulus.queue.performEnqueued()
            #expect(outbox.all.count == 1)
            #expect(try await storedJobs(db).isEmpty)
        }
    }

    @Test("a retryable delivery error is left to the queue's retry", mongoReachable, arguments: retryable)
    func retryableErrorIsLeftToTheQueue(error: MailDeliveryError) async throws {
        try await withQueuedMailApp { app, db in
            app.cumulus.mail.delivery = RecordingDelivery(failure: error)
            let mail = greeting()
            try await mail.deliverLater(on: app.cumulus.queue)
            let drained = Date()
            let thrown = try await #require(throws: MailDeliveryError.self) {
                try await app.cumulus.queue.performEnqueued(at: drained)
            }
            #expect(thrown == error)

            let job = try await onlyJob(db)
            #expect(job.state == .ready)
            #expect(job.attempts == 1)
            #expect(job.lastError == error.description)
            #expect(try #require(job.availableAt) > drained)

            let outbox = app.cumulus.mail.recording()
            try await app.cumulus.queue.performEnqueued(at: drained.addingTimeInterval(3600))
            #expect(outbox.all.map(\.mail) == [mail])
            #expect(try await storedJobs(db).isEmpty)
        }
    }

    @Test(
        "an unretryable delivery error fails the job at once", mongoReachable, arguments: Unretryable.allCases
    )
    func unretryableErrorFailsTheJobAtOnce(kind: Unretryable) async throws {
        try await withQueuedMailApp { app, db in
            let outbox = app.cumulus.mail.recording()
            try await greeting().deliverLater(on: app.cumulus.queue)
            switch kind {
            case .rejected:
                app.cumulus.mail.delivery = RecordingDelivery(failure: kind.expected)
            case .noSender:
                app.cumulus.mail.defaultFrom = nil
            case .unsafeHeader:
                app.cumulus.mail.defaultFrom = EmailAddress("news@example.com\r\nBcc: x@example.com")
            }
            let drained = Date()
            let thrown = try await #require(throws: UndeliverableMail.self) {
                try await app.cumulus.queue.performEnqueued(at: drained)
            }
            #expect(thrown.error == kind.expected)

            let job = try await onlyJob(db)
            #expect(job.state == .failed)
            #expect(job.attempts == 1)
            #expect(job.availableAt == nil)
            #expect(job.lastError == kind.expected.description)

            try await app.cumulus.queue.performEnqueued(at: drained.addingTimeInterval(3600))
            #expect(try await onlyJob(db).attempts == 1)
            #expect(outbox.all.isEmpty)
        }
    }

    @Test("a declined mail enqueues nothing", mongoReachable)
    func declinedMailEnqueuesNothing() async throws {
        try await withQueuedMailApp { app, db in
            let mail: Mail? = nil
            try await mail?.deliverLater(on: app.cumulus.queue)
            #expect(try await storedJobs(db).isEmpty)
        }
    }

    @Test("the app never lists the mail job", mongoReachable)
    func appDoesNotListTheMailJob() async throws {
        try await withQueuedMailApp { app, db in
            let outbox = app.cumulus.mail.recording()
            #expect(app.cumulus.queue.jobs.isEmpty)
            #expect(app.cumulus.frameworkModels.contains { $0 == JobRecord.self })
            try await greeting().deliverLater(on: app.cumulus.queue)
            try await app.cumulus.queue.performEnqueued()
            #expect(outbox.all.count == 1)
        }
    }

    @Test("assigning jobs before or after the sender does not clobber either", mongoReachable)
    func jobsAssignedAroundTheSender() async throws {
        // Both orders: jobs first then sender, and sender first then jobs
        // (the helper sets the sender after connecting, so assign jobs on a
        // fresh app by hand).
        for jobsFirst in [true, false] {
            let url = try scratchMailDatabaseURL()
            let app = try await Application.make(.testing)
            let db = try await app.cumulus.database.connect(to: url)
            do {
                let sender = EmailAddress("news@example.com")
                if jobsFirst {
                    app.cumulus.queue.jobs = [UnrelatedJob.self]
                    app.cumulus.mail.defaultFrom = sender
                } else {
                    app.cumulus.mail.defaultFrom = sender
                    app.cumulus.queue.jobs = [UnrelatedJob.self]
                }
                let outbox = app.cumulus.mail.recording()
                try await greeting().deliverLater(on: app.cumulus.queue)
                try await app.cumulus.queue.enqueue(UnrelatedJob())
                try await app.cumulus.queue.performEnqueued()
                #expect(outbox.all.count == 1)
                #expect(app.cumulus.queue.jobs.count == 1)
                try await db.mongo.drop()
            } catch {
                try? await db.mongo.drop()
                try? await app.asyncShutdown()
                throw error
            }
            try await app.asyncShutdown()
        }
    }

    @Test(
        "an unsafe header value is refused at enqueue", mongoReachable,
        arguments: [MailHeaderField.toAddress, .toName, .subject, .listUnsubscribe], ["\r\n", "\n"])
    func unsafeHeaderValueIsRefusedAtEnqueue(field: MailHeaderField, breaker: String) async throws {
        try await withQueuedMailApp { app, db in
            var mail = greeting(listUnsubscribe: "https://example.com/u")
            switch field {
            case .toAddress: mail.to = EmailAddress("a\(breaker)b@example.com")
            case .toName: mail.to = EmailAddress("a@example.com", name: "Ada\(breaker)Bcc: x")
            case .subject: mail.subject = "Hi\(breaker)Bcc: x"
            case .listUnsubscribe: mail.listUnsubscribe = "https://example.com\(breaker)x"
            case .fromAddress, .fromName: Issue.record("not a mail field")
            }
            let error = try await #require(throws: MailDeliveryError.self) {
                try await mail.deliverLater(on: app.cumulus.queue)
            }
            #expect(error == .unsafeHeaderValue(field: field))
            #expect(try await storedJobs(db).isEmpty)
        }
    }

    @Test("the sender is not scanned at enqueue", mongoReachable)
    func senderIsNotScannedAtEnqueue() async throws {
        try await withQueuedMailApp(defaultFrom: EmailAddress("news@example.com\r\nBcc: x")) { app, db in
            try await greeting().deliverLater(on: app.cumulus.queue)
            #expect(try await onlyJob(db).state == .ready)
        }
    }

    @Test("an app that never set a sender is refused at enqueue")
    func neverConfiguredSenderIsRefusedAtEnqueue() async throws {
        let app = try await Application.make(.testing)
        do {
            let error = try await #require(throws: MailDeliveryError.self) {
                try await greeting().deliverLater(on: app.cumulus.queue)
            }
            #expect(error == .noSender)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    @Test("setting a sender registers the mail job, once")
    func settingASenderRegistersTheMailJob() async throws {
        let app = try await Application.make(.testing)
        do {
            let queue = app.cumulus.queue
            #expect(queue.registeredType(named: "Cumulus.DeliverMail") == nil)
            app.cumulus.mail.defaultFrom = nil
            #expect(queue.registeredType(named: "Cumulus.DeliverMail") == nil)
            app.cumulus.mail.defaultFrom = EmailAddress("news@example.com")
            app.cumulus.mail.defaultFrom = EmailAddress("other@example.com")
            let registered = try #require(queue.registeredType(named: "Cumulus.DeliverMail"))
            #expect(ObjectIdentifier(registered) == ObjectIdentifier(DeliverMailJob.self))
            #expect(queue.frameworkJobs.count == 1)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    @Test("a sender that was set and cleared is refused at enqueue")
    func clearedSenderIsRefusedAtEnqueue() async throws {
        let app = try await Application.make(.testing)
        do {
            app.cumulus.mail.defaultFrom = EmailAddress("news@example.com")
            app.cumulus.mail.defaultFrom = nil
            let error = try await #require(throws: MailDeliveryError.self) {
                try await greeting().deliverLater(on: app.cumulus.queue)
            }
            #expect(error == .noSender)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    @Test("an app job claiming the mail job's name is refused as noSender, not unregistered")
    func impostorJobIsRefusedAtEnqueue() async throws {
        let app = try await Application.make(.testing)
        do {
            app.cumulus.mail.defaultFrom = EmailAddress("news@example.com")
            app.cumulus.queue.jobs = [ImpostorJob.self]
            #expect(app.cumulus.queue.registeredType(named: "Cumulus.DeliverMail") != nil)
            let error = try await #require(throws: MailDeliveryError.self) {
                try await greeting().deliverLater(on: app.cumulus.queue)
            }
            #expect(error == .noSender)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}

private struct UnrelatedJob: Job {
    func perform(_ job: JobContext) async throws {}
}

private struct ImpostorJob: Job {
    static var name: String { "Cumulus.DeliverMail" }
    func perform(_ job: JobContext) async throws {}
}

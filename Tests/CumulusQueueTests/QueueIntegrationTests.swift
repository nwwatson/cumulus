import ConsoleKit
import CumulusData
import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusQueue

// ADR 0040 decisions 1, 3, 4 and 5 against a real server: enqueue, the
// atomic claim, and the outcome writes. Every case runs in its own scratch
// database (`withQueue`, QueueTestSupport.swift) and pins its instants to
// whole seconds from `t0`, passed as the claim's `now`; nothing sleeps.

/// The one stored job, as the raw document the server holds.
private func rawJob(_ db: Database) async throws -> Document {
    try #require(try await db.mongo[JobRecord.collection].findOne())
}

/// The one stored job, decoded.
private func storedJob(_ db: Database) async throws -> JobRecord {
    try #require(try await JobRecord.first(on: db))
}

private func seconds(_ n: Double) -> Date {
    t0.addingTimeInterval(n)
}

/// Registered under the stored name `Shared`.
private struct SharedNameJob: Job {
    static var name: String { "Shared" }
    func perform(_ job: JobContext) async throws {}
}

/// Never registered, but stored under the same name as ``SharedNameJob``.
private struct ImpostorJob: Job {
    static var name: String { "Shared" }
    func perform(_ job: JobContext) async throws {}
}

@Suite(
    "Queue store and runner",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct QueueIntegrationTests {
    // MARK: Enqueue

    @Test("enqueue writes one cumulus_jobs document whose payload decodes back to the job")
    func enqueueRoundTripsPayload() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let job = RecordingJob(token: newToken(), note: nil, dueAt: seconds(-3600))
            try await app.cumulus.queue.enqueue(job, on: db.withClock { seconds(0) })

            let raw = try await rawJob(db)
            #expect(
                raw.keys.sorted() == [
                    "_id", "attempts", "availableAt", "enqueuedAt", "name", "payload", "state",
                ])
            #expect(raw["name"] as? String == "RecordingJob")
            #expect(raw["state"] as? String == "ready")
            #expect(raw["attempts"] as? Int == 0)
            #expect(raw["availableAt"] as? Date == t0)
            #expect(raw["enqueuedAt"] as? Date == t0)
            let payload = try #require(raw["payload"] as? Document)
            #expect(try BSONDecoder().decode(RecordingJob.self, from: payload) == job)

            // The accessors a controller and boot code use reach the same queue.
            let request = Request(application: app, on: app.eventLoopGroup.next())
            try await request.queue.enqueue(RecordingJob(token: newToken(), note: "via req.queue"))
            try await app.cumulus.queue.enqueue(RecordingJob(token: newToken(), note: "via app"))
            #expect(try await JobRecord.count(on: db) == 3)
        }
    }

    @Test("enqueue of an unregistered type throws and writes nothing")
    func unregisteredJobIsRefusedAtEnqueue() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            await #expect(throws: QueueError.unregistered(name: "NotListedJob")) {
                try await app.cumulus.queue.enqueue(NotListedJob())
            }
            #expect(try await JobRecord.count(on: db) == 0)
        }
    }

    @Test("enqueue of an unregistered type sharing a registered type's stored name throws and writes nothing")
    func sameNameDifferentTypeIsRefusedAtEnqueue() async throws {
        try await withQueue(jobs: [SharedNameJob.self]) { app, db async throws in
            await #expect(throws: QueueError.unregistered(name: "Shared")) {
                try await app.cumulus.queue.enqueue(ImpostorJob())
            }
            #expect(try await JobRecord.count(on: db) == 0)
        }
    }

    @Test("a delayed job is not claimable before its instant and is at it")
    func delayedJobIsNotClaimedBeforeItsInstant() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            app.cumulus.queue.clock = TestClock().now
            let token = newToken()
            try await app.cumulus.queue.enqueue(RecordingJob(token: token), at: seconds(120))

            let stored = try await storedJob(db)
            #expect(stored.state == .ready)
            #expect(stored.availableAt == seconds(120))
            #expect(stored.enqueuedAt == t0)
            #expect(stored.attempts == 0)

            #expect(try await JobStore(db: db).claim(at: seconds(119.999)) == nil)
            let runner = JobRunner(application: app, db: db)
            #expect(try await runner.runNext(at: seconds(120)) == .succeeded)
            #expect(runs(token).count == 1)
        }
    }

    @Test(
        "a delayed job at a past instant is stored as given and claimed after earlier waiting jobs and before later ones"
    )
    func delayedJobInThePastIsClaimableAtOnce() async throws {
        try await withQueue(jobs: [RecordingJob.self, FailingJob.self, SharedNameJob.self]) {
            app, db async throws in
            app.cumulus.queue.clock = TestClock().now
            // One waiting job with an earlier availableAt, one with a later.
            try await app.cumulus.queue.enqueue(SharedNameJob(), availableAt: seconds(-7200), on: db)
            try await app.cumulus.queue.enqueue(FailingJob(token: newToken()))
            try await app.cumulus.queue.enqueue(RecordingJob(token: newToken()), at: seconds(-3600))

            let stored = try #require(try await JobRecord.where(\.name == "RecordingJob").all(on: db).first)
            #expect(stored.availableAt == seconds(-3600))

            let store = JobStore(db: db)
            #expect(try await store.claim(at: t0)?.name == "Shared")
            #expect(try await store.claim(at: t0)?.name == "RecordingJob")
            #expect(try await store.claim(at: t0)?.name == "FailingJob")
        }
    }

    @Test("delayed enqueue of an unregistered type throws and writes nothing")
    func unregisteredJobIsRefusedAtDelayedEnqueue() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            await #expect(throws: QueueError.unregistered(name: "NotListedJob")) {
                try await app.cumulus.queue.enqueue(NotListedJob(), at: seconds(120))
            }
            #expect(try await JobRecord.count(on: db) == 0)
        }
    }

    // MARK: Claim

    @Test("twenty concurrent claims over ten ready jobs claim each job exactly once")
    func concurrentClaimsNeverShareAJob() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let token = newToken()
            for offset in 0..<10 {
                try await app.cumulus.queue.enqueue(
                    RecordingJob(token: token), availableAt: seconds(Double(offset)), on: db)
            }
            let store = JobStore(db: db)
            let claimed = try await withThrowingTaskGroup(of: JobRecord?.self) { group in
                for _ in 0..<20 {
                    group.addTask { try await store.claim(at: seconds(60)) }
                }
                var results: [JobRecord?] = []
                for try await result in group { results.append(result) }
                return results
            }
            let jobs = claimed.compactMap { $0 }
            #expect(claimed.count == 20)
            #expect(jobs.count == 10)
            #expect(Set(jobs.map(\.id)).count == 10)
            #expect(Set(jobs.compactMap(\.claim)).count == 10)
            #expect(jobs.allSatisfy { $0.attempts == 1 && $0.state == .running })
        }
    }

    @Test("claims come out oldest availableAt first")
    func claimsAreFIFO() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let token = newToken()
            var idsByAvailableAt: [Date: ObjectID] = [:]
            for offset in [2.0, 0.0, 3.0, 1.0] {
                try await app.cumulus.queue.enqueue(
                    RecordingJob(token: token), availableAt: seconds(offset), on: db)
                let newest = try #require(
                    try await JobRecord.all(on: db).first { $0.availableAt == seconds(offset) })
                idsByAvailableAt[seconds(offset)] = newest.id
            }
            let store = JobStore(db: db)
            var order: [ObjectID] = []
            while let job = try await store.claim(at: seconds(10)) {
                order.append(job.id)
            }
            #expect(order == [0.0, 1.0, 2.0, 3.0].map { idsByAvailableAt[seconds($0)]! })
        }
    }

    // MARK: Retries

    @Test("a failing job is retried at the claim instant + 3, 18, 83 and 258 s")
    func failedJobIsRetriedWithBackoff() async throws {
        try await withQueue(jobs: [FailingJob.self]) { app, db async throws in
            let token = newToken()
            try await app.cumulus.queue.enqueue(FailingJob(token: token), availableAt: t0, on: db)
            let runner = JobRunner(application: app, db: db)
            var claimAt = t0
            for (attempt, delay) in zip(1..., [3.0, 18, 83, 258]) {
                let outcome = try await runner.runNext(at: claimAt)
                let expected = claimAt.addingTimeInterval(delay)
                #expect(outcome == .retried(availableAt: expected), "attempt \(attempt)")
                let raw = try await rawJob(db)
                #expect(raw["state"] as? String == "ready")
                #expect(raw["claim"] == nil)
                #expect(raw["attempts"] as? Int == attempt)
                #expect((raw["lastError"] as? String)?.contains("boom \(token)") == true)
                #expect(raw["availableAt"] as? Date == expected)
                claimAt = expected
            }
            #expect(runs(token).map(\.attempt) == [1, 2, 3, 4])
        }
    }

    @Test("a retried job is not claimable before its availableAt and is at it")
    func retriedJobIsNotClaimedEarly() async throws {
        try await withQueue(jobs: [FailingJob.self]) { app, db async throws in
            try await app.cumulus.queue.enqueue(FailingJob(token: newToken()), availableAt: t0, on: db)
            let runner = JobRunner(application: app, db: db)
            #expect(try await runner.runNext(at: t0) == .retried(availableAt: seconds(3)))

            let store = JobStore(db: db)
            #expect(try await store.claim(at: seconds(2.999)) == nil)
            let job = try #require(try await store.claim(at: seconds(3)))
            #expect(job.attempts == 2)
        }
    }

    @Test("after maxAttempts the job is parked as failed and never claimed again")
    func exhaustedJobIsParkedAsFailed() async throws {
        try await withQueue(jobs: [FailingJob.self]) { app, db async throws in
            let token = newToken()
            try await app.cumulus.queue.enqueue(FailingJob(token: token), availableAt: t0, on: db)
            let runner = JobRunner(application: app, db: db)
            var claimAt = t0
            for _ in 1...4 {
                guard case .retried(let next) = try await runner.runNext(at: claimAt) else {
                    Issue.record("expected a retry")
                    return
                }
                claimAt = next
            }
            #expect(try await runner.runNext(at: claimAt) == .failed(lastError: "boom \(token)"))

            let raw = try await rawJob(db)
            #expect(raw["state"] as? String == "failed")
            #expect(raw["failedAt"] as? Date == claimAt)
            #expect(raw["lastError"] as? String == "boom \(token)")
            #expect(raw.keys.contains("availableAt") == false)
            #expect(raw.keys.contains("claim") == false)
            #expect(try await runner.runNext(at: claimAt.addingTimeInterval(365 * 86_400)) == nil)
            #expect(runs(token).count == 5)
        }
    }

    @Test("an UnretryableError fails the job on its first attempt")
    func unretryableErrorFailsAtOnce() async throws {
        try await withQueue(jobs: [RefusedJob.self]) { app, db async throws in
            let token = newToken()
            try await app.cumulus.queue.enqueue(RefusedJob(token: token), availableAt: t0, on: db)
            let runner = JobRunner(application: app, db: db)
            #expect(try await runner.runNext(at: t0) == .failed(lastError: "refused for good"))
            let job = try await storedJob(db)
            #expect(job.state == .failed)
            #expect(job.attempts == 1)
            #expect(job.availableAt == nil)
            #expect(runs(token).count == 1)
        }
    }

    // MARK: Stored jobs that cannot run

    @Test("a stored job whose name is not registered is failed, naming it, not dropped")
    func unknownJobTypeFailsLoudly() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            try await JobStore(db: db).insert(
                JobRecord(
                    id: ObjectID(), name: "GhostJob", payload: [:], state: .ready, availableAt: t0,
                    attempts: 0, enqueuedAt: t0))
            let runner = JobRunner(application: app, db: db)
            guard case .failed(let message) = try await runner.runNext(at: t0) else {
                Issue.record("expected a failure")
                return
            }
            #expect(message.contains("GhostJob"))
            let job = try await storedJob(db)
            #expect(job.state == .failed)
            #expect(job.lastError?.contains("GhostJob") == true)
        }
    }

    @Test("a stored job whose payload no longer decodes is failed with the decoding error, not dropped")
    func undecodablePayloadFailsLoudly() async throws {
        try await withQueue(jobs: [StrictJob.self]) { app, db async throws in
            let token = newToken()
            try await JobStore(db: db).insert(
                JobRecord(
                    id: ObjectID(), name: "StrictJob", payload: ["token": token], state: .ready,
                    availableAt: t0, attempts: 0, enqueuedAt: t0))
            let runner = JobRunner(application: app, db: db)
            guard case .failed(let message) = try await runner.runNext(at: t0) else {
                Issue.record("expected a failure")
                return
            }
            #expect(message.contains("requiredField"))
            let job = try await storedJob(db)
            #expect(job.state == .failed)
            #expect(job.lastError?.contains("requiredField") == true)
            #expect(runs(token).isEmpty)
        }
    }

    @Test("a claimed document that does not decode as a job record is failed, not claimed again")
    func undecodableRecordIsFailedNotRelooped() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            // No `name`: claimable by the filter, but not a `JobRecord`.
            let id = ObjectID()
            let inserted: Document = [
                "_id": id, "payload": [:] as Document, "state": "ready", "availableAt": seconds(-60),
                "attempts": 0, "enqueuedAt": seconds(-600),
            ]
            try await db.mongo[JobRecord.collection].insert(inserted)
            let runner = JobRunner(application: app, db: db)
            guard case .failed(let message) = try await runner.runNext(at: t0) else {
                Issue.record("expected a failure")
                return
            }
            #expect(message.contains("does not decode"))

            let raw = try await rawJob(db)
            #expect(raw["_id"] as? ObjectID == id)
            #expect(raw["state"] as? String == "failed")
            #expect(raw["failedAt"] as? Date == t0)
            #expect(raw.keys.contains("availableAt") == false)
            #expect(raw.keys.contains("claim") == false)
            #expect(raw["attempts"] as? Int == 1)
            #expect((raw["lastError"] as? String)?.contains("does not decode") == true)
            #expect(try await runner.runNext(at: seconds(JobStore.lease + 1)) == nil)
        }
    }

    @Test("a claimed job whose attempts already exceed maxAttempts is failed without running")
    func crashLoopingJobIsFailedWithoutRunning() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let token = newToken()
            try await JobStore(db: db).insert(
                JobRecord(
                    id: ObjectID(), name: "RecordingJob",
                    payload: try BSONEncoder().encode(RecordingJob(token: token)), state: .ready,
                    availableAt: seconds(-60), attempts: RecordingJob.maxAttempts, enqueuedAt: seconds(-600)))
            let runner = JobRunner(application: app, db: db)
            guard case .failed(let message) = try await runner.runNext(at: t0) else {
                Issue.record("expected a failure")
                return
            }
            #expect(message.contains("worker lost the job"))
            let job = try await storedJob(db)
            #expect(job.state == .failed)
            #expect(job.attempts == RecordingJob.maxAttempts + 1)
            #expect(runs(token).isEmpty)
        }
    }

    // MARK: Success and stale claims

    @Test("a job that succeeds is deleted, having run once with the claim's context")
    func succeededJobIsDeleted() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let token = newToken()
            let logs = QueueLogs()
            app.logger = Logger(label: "cumulus.queue.test") { _ in QueueLogHandler(logs: logs) }
            try await app.cumulus.queue.enqueue(RecordingJob(token: token), availableAt: t0, on: db)
            let enqueued = try await storedJob(db)
            let runner = JobRunner(application: app, db: db)
            #expect(try await runner.runNext(at: seconds(5)) == .succeeded)
            #expect(try await JobRecord.count(on: db) == 0)
            #expect(runs(token) == [Run(attempt: 1, now: seconds(5), jobsCounted: 1)])
            let lines = logs.entries(.info, containing: "job succeeded in")
            #expect(lines.count == 1)
            #expect(lines.first?.metadata["job.id"] == enqueued.id.hexString)
            #expect(lines.first?.metadata["job.name"] == "RecordingJob")
            #expect(lines.first?.metadata["job.attempt"] == "1")
        }
    }

    @Test("a write carrying a superseded claim matches nothing")
    func staleClaimCannotFinishJob() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            try await app.cumulus.queue.enqueue(RecordingJob(token: newToken()), availableAt: t0, on: db)
            let store = JobStore(db: db)
            let first = try #require(try await store.claim(at: t0))
            let second = try #require(try await store.claim(at: seconds(61)))
            #expect(second.id == first.id)
            #expect(second.attempts == 2)
            let firstClaim = try #require(first.claim)
            let secondClaim = try #require(second.claim)
            #expect(firstClaim != secondClaim)

            func unchanged() async throws {
                let job = try await storedJob(db)
                #expect(job.state == .running)
                #expect(job.claim == secondClaim)
                #expect(job.availableAt == seconds(121))
                #expect(job.lastError == nil)
            }

            #expect(try await store.succeed(id: first.id, claim: firstClaim) == false)
            try await unchanged()
            #expect(
                try await store.retry(id: first.id, claim: firstClaim, availableAt: t0, lastError: "stale")
                    == false)
            try await unchanged()
            #expect(
                try await store.fail(id: first.id, claim: firstClaim, failedAt: t0, lastError: "stale")
                    == false)
            try await unchanged()
        }
    }

    // MARK: Heartbeat and release

    @Test("a heartbeat renews its own claim's lease and matches nothing for another claim")
    func heartbeatRenewsOnlyItsOwnClaim() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            try await app.cumulus.queue.enqueue(RecordingJob(token: newToken()), availableAt: t0, on: db)
            let store = JobStore(db: db)
            let job = try #require(try await store.claim(at: t0))
            let claim = try #require(job.claim)

            #expect(try await store.heartbeat(id: job.id, claim: claim, availableAt: seconds(80)))
            var stored = try await storedJob(db)
            #expect(stored.availableAt == seconds(80))
            #expect(stored.state == .running)
            #expect(stored.claim == claim)
            #expect(stored.attempts == 1)

            #expect(
                try await store.heartbeat(id: job.id, claim: ObjectID(), availableAt: seconds(200)) == false)
            stored = try await storedJob(db)
            #expect(stored.availableAt == seconds(80))
            #expect(stored.claim == claim)
        }
    }

    @Test("a release puts the job back ready, unclaimed and with its attempt uncounted")
    func releaseReturnsJobUncounted() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            try await app.cumulus.queue.enqueue(RecordingJob(token: newToken()), availableAt: t0, on: db)
            let store = JobStore(db: db)
            let job = try #require(try await store.claim(at: t0))
            let claim = try #require(job.claim)

            #expect(try await store.release(id: job.id, claim: ObjectID(), availableAt: seconds(5)) == false)
            var raw = try await rawJob(db)
            #expect(raw["state"] as? String == "running")
            #expect(raw["claim"] as? ObjectID == claim)
            #expect(raw["attempts"] as? Int == 1)
            #expect(raw["availableAt"] as? Date == seconds(JobStore.lease))

            #expect(try await store.release(id: job.id, claim: claim, availableAt: seconds(5)))
            raw = try await rawJob(db)
            #expect(raw["state"] as? String == "ready")
            #expect(raw["availableAt"] as? Date == seconds(5))
            #expect(raw.keys.contains("claim") == false)
            #expect(raw["attempts"] as? Int == 0)

            #expect(try await store.claim(at: seconds(4.999)) == nil)
            let again = try #require(try await store.claim(at: seconds(5)))
            #expect(again.id == job.id)
            #expect(again.attempts == 1)
        }
    }

    // MARK: db prepare

    @Test("db prepare creates cumulus_jobs' sparse availableAt index without the app listing a model")
    func dbPrepareCreatesTheJobsIndex() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            app.cumulus.models = []
            let group = try #require(app.asyncCommands.commands["db"])

            func prepare() async throws -> [String] {
                let console = CapturingConsole()
                var context = CommandContext(
                    console: console, input: CommandInput(arguments: ["App", "prepare"]))
                context.application = app
                try await group.run(using: &context)
                return console.lines
            }

            let first = try await prepare()
            #expect(
                first == [
                    "create     cumulus_jobs.availableAt_1  { availableAt: 1 } sparse", "created 1 index",
                ])
            let indexes = try await db.mongo[JobRecord.collection].listIndexes().drain()
            let index = try #require(indexes.first { $0.name == "availableAt_1" })
            // The server answers the key's direction as Int32 or Int.
            #expect(index.key.keys == ["availableAt"])
            #expect(
                (index.key["availableAt"] as? Int32).map(Int.init) ?? index.key["availableAt"] as? Int == 1)
            #expect(index.sparse == true)
            #expect(app.cumulus.models.isEmpty)

            #expect(try await prepare().last == "nothing to do")
        }
    }
}

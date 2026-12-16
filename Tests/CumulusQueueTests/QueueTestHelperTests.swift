import CumulusData
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusQueue
@testable import CumulusTesting

// ADR 0040 §9 and ADR 0047 against a real server: `enqueued(_:)` and
// `performEnqueued(at:)` from CumulusTesting. Every case runs in its own
// scratch database (`withQueue`); jobs are placed at chosen instants and
// nothing sleeps.

private func seconds(_ n: Double) -> Date {
    t0.addingTimeInterval(n)
}

/// An instant years before any wall clock: a job stamped with the wall clock
/// is never claimable at it.
private let past = Date(timeIntervalSince1970: 1_000_000_000)

/// Places `job` at `availableAt`, as the runner's own tests do.
private func place<J: Job>(_ job: J, at availableAt: Date, on app: Application, _ db: Database) async throws {
    try await app.cumulus.queue.enqueue(job, availableAt: availableAt, on: db.withClock { availableAt })
}

/// Stores a record whose job type the app has not registered.
private func placeGhost(at availableAt: Date, on db: Database) async throws {
    try await JobStore(db: db).insert(
        JobRecord(
            id: ObjectID(), name: "GhostJob", payload: [:], state: .ready, availableAt: availableAt,
            attempts: 0, enqueuedAt: availableAt))
}

/// Stores a `StrictJob` record without its `requiredField`.
private func placeUndecodable(token: String, at availableAt: Date, on db: Database) async throws {
    try await JobStore(db: db).insert(
        JobRecord(
            id: ObjectID(), name: "StrictJob", payload: ["token": token], state: .ready,
            availableAt: availableAt, attempts: 0, enqueuedAt: availableAt))
}

/// The only stored job of `name`.
private func storedJob(named name: String, _ db: Database) async throws -> JobRecord {
    let all = try await JobRecord.where(\.name == name).all(on: db)
    #expect(all.count == 1)
    return try #require(all.first)
}

/// Records its run, then enqueues itself with one less to go.
private struct ChainJob: Job {
    var token: String
    var remaining: Int

    func perform(_ job: JobContext) async throws {
        try await RecordingJob(token: token).perform(job)
        if remaining > 0 {
            try await job.queue.enqueue(ChainJob(token: token, remaining: remaining - 1))
        }
    }
}

/// Retries at once: three attempts, no delay. Throws ``Boom``.
private struct ImpatientJob: Job {
    var token: String

    static var maxAttempts: Int { 3 }

    static func retryDelay(after attempt: Int) -> Duration { .zero }

    func perform(_ job: JobContext) async throws {
        try await RecordingJob(token: token).perform(job)
        throw Boom(token: token)
    }
}

/// Records its run, then enqueues a recording job `delay` seconds from its
/// own `now`.
private struct DelayingJob: Job {
    var token: String
    var followUp: String
    var delay: Double

    func perform(_ job: JobContext) async throws {
        try await job.queue.enqueue(
            RecordingJob(token: followUp), at: job.now.addingTimeInterval(delay))
    }
}

@Suite(
    "Queue test helpers",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() },
    .timeLimit(.minutes(1))
)
struct QueueTestHelperTests {
    // MARK: Delayed enqueue (ADR 0080)

    @Test("enqueued lists a job enqueued for later, with its instant stored")
    func enqueuedListsADelayedJob() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let due = Date().addingTimeInterval(120)
            let job = RecordingJob(token: newToken())
            try await app.cumulus.queue.enqueue(job, at: due)

            #expect(try await app.cumulus.queue.enqueued(RecordingJob.self) == [job])
            let stored = try await storedJob(named: "RecordingJob", db)
            #expect(stored.availableAt == due.snappedToBSONMillisecond)
        }
    }

    @Test("performEnqueued leaves a delayed job until a drain at or after its instant")
    func performEnqueuedLeavesADelayedJobUntilItsInstant() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let job = RecordingJob(token: newToken())
            try await app.cumulus.queue.enqueue(job, at: Date().addingTimeInterval(120))
            let due = try #require(try await storedJob(named: "RecordingJob", db).availableAt)

            try await app.cumulus.queue.performEnqueued()
            try await app.cumulus.queue.performEnqueued(at: due.addingTimeInterval(-0.001))
            #expect(runs(job.token).isEmpty)
            #expect(try await app.cumulus.queue.enqueued(RecordingJob.self) == [job])

            try await app.cumulus.queue.performEnqueued(at: due)
            #expect(runs(job.token).map(\.now) == [due])
            #expect(try await JobRecord.count(on: db) == 0)
        }
    }

    @Test("a job that delays an enqueue from job.now stores that instant plus the delay")
    func delayedEnqueueFromAJobDelaysFromItsNow() async throws {
        try await withQueue(jobs: [DelayingJob.self, RecordingJob.self]) { app, db async throws in
            let followUp = newToken()
            let x = seconds(10)
            try await place(
                DelayingJob(token: newToken(), followUp: followUp, delay: 120), at: past, on: app, db)

            try await app.cumulus.queue.performEnqueued(at: x)
            let stored = try await storedJob(named: "RecordingJob", db)
            #expect(stored.availableAt == x.addingTimeInterval(120))
            #expect(runs(followUp).isEmpty)

            try await app.cumulus.queue.performEnqueued(at: x.addingTimeInterval(120))
            #expect(runs(followUp).map(\.now) == [x.addingTimeInterval(120)])
            #expect(try await JobRecord.count(on: db) == 0)
        }
    }

    // MARK: reset() (ADR 0049)

    @Test("reset deletes every job, whatever its state, and every schedule's record")
    func resetEmptiesTheQueue() async throws {
        let job = RecordingJob(token: newToken())
        let schedule = Recurring.everyMinute(job)
        try await withQueue(jobs: [RecordingJob.self, FailingJob.self], recurring: [schedule]) {
            app, db async throws in
            // A recorded tick, a ready job, a failed job and a running one.
            try await app.cumulus.queue.runRecurring(at: t0)
            #expect(try await lastRunAt(schedule.key, on: db) == t0)
            try await place(FailingJob(token: newToken()), at: past, on: app, db)
            for state in [JobRecord.State.failed, .running] {
                try await JobStore(db: db).insert(
                    JobRecord(
                        id: ObjectID(), name: "RecordingJob", payload: try BSONEncoder().encode(job),
                        state: state, availableAt: state == .running ? seconds(60) : nil, attempts: 1,
                        enqueuedAt: past))
            }
            #expect(try await JobRecord.count(on: db) == 4)

            try await app.cumulus.queue.reset()

            #expect(try await JobRecord.count(on: db) == 0)
            #expect(try await recurringDocument(schedule.key, on: db) == nil)
            // The schedule runs the same tick again: it is as if it never ran.
            try await app.cumulus.queue.runRecurring(at: t0)
            #expect(try await app.cumulus.queue.enqueued(RecordingJob.self) == [job])
        }
    }

    @Test("reset on an empty queue does nothing")
    func resetOnAnEmptyQueue() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            try await app.cumulus.queue.reset()
            #expect(try await JobRecord.count(on: db) == 0)
        }
    }

    // MARK: enqueued(_:)

    @Test("enqueued returns the ready jobs of one type, decoded, oldest availableAt first")
    func enqueuedReturnsReadyJobsOldestFirst() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let token = newToken()
            let late = RecordingJob(token: token, note: "late")
            let first = RecordingJob(token: token, note: "first")
            let middle = RecordingJob(token: token, note: "middle")
            // `enqueuedAt` runs the other way, so only `availableAt` orders them.
            for (job, availableAt, enqueuedAt) in [(late, 20.0, 0.0), (first, 0, 20), (middle, 10, 10)] {
                try await JobStore(db: db).insert(
                    JobRecord(
                        id: ObjectID(), name: "RecordingJob", payload: try BSONEncoder().encode(job),
                        state: .ready, availableAt: seconds(availableAt), attempts: 0,
                        enqueuedAt: seconds(enqueuedAt)))
            }

            #expect(try await app.cumulus.queue.enqueued(RecordingJob.self) == [first, middle, late])
        }
    }

    @Test("enqueued ignores the jobs of other types")
    func enqueuedIgnoresOtherTypes() async throws {
        try await withQueue(jobs: [RecordingJob.self, FailingJob.self]) { app, db async throws in
            let recording = RecordingJob(token: newToken())
            let failing = FailingJob(token: newToken())
            try await place(recording, at: t0, on: app, db)
            try await place(failing, at: t0, on: app, db)

            #expect(try await app.cumulus.queue.enqueued(RecordingJob.self) == [recording])
            #expect(try await app.cumulus.queue.enqueued(FailingJob.self).map(\.token) == [failing.token])
        }
    }

    @Test("enqueued ignores running and failed jobs")
    func enqueuedIgnoresRunningAndFailedJobs() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let token = newToken()
            let running = RecordingJob(token: token, note: "running")
            let failed = RecordingJob(token: token, note: "failed")
            let waiting = RecordingJob(token: token, note: "waiting")
            try await place(running, at: t0, on: app, db)
            let store = JobStore(db: db)
            _ = try #require(try await store.claim(at: t0))
            try await place(failed, at: seconds(1), on: app, db)
            let claimed = try #require(try await store.claim(at: seconds(1)))
            _ = try await store.fail(
                id: claimed.id, claim: try #require(claimed.claim), failedAt: seconds(1), lastError: "no")
            try await place(waiting, at: seconds(100), on: app, db)

            #expect(try await JobRecord.count(on: db) == 3)
            #expect(try await app.cumulus.queue.enqueued(RecordingJob.self) == [waiting])
        }
    }

    @Test("enqueued lists a job that is waiting for a retry")
    func enqueuedListsAJobWaitingForRetry() async throws {
        try await withQueue(jobs: [FailingJob.self]) { app, db async throws in
            let job = FailingJob(token: newToken())
            try await place(job, at: t0, on: app, db)
            await #expect(throws: Boom.self) { try await app.cumulus.queue.performEnqueued(at: t0) }

            #expect(try await app.cumulus.queue.enqueued(FailingJob.self).map(\.token) == [job.token])
        }
    }

    @Test("enqueued on an empty queue is empty")
    func enqueuedOnAnEmptyQueueIsEmpty() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, _ async throws in
            #expect(try await app.cumulus.queue.enqueued(RecordingJob.self).isEmpty)
        }
    }

    @Test("enqueued throws when a stored payload does not decode")
    func enqueuedThrowsWhenAPayloadDoesNotDecode() async throws {
        try await withQueue(jobs: [StrictJob.self]) { app, db async throws in
            try await placeUndecodable(token: newToken(), at: t0, on: db)

            await #expect(throws: (any Error).self) {
                _ = try await app.cumulus.queue.enqueued(StrictJob.self)
            }
        }
    }

    // MARK: performEnqueued(at:)

    @Test("performEnqueued runs every job claimable at the instant, with the instant as JobContext.now")
    func performsEveryJobClaimableAtTheInstant() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let early = RecordingJob(token: newToken())
            let onTime = RecordingJob(token: newToken())
            let later = RecordingJob(token: newToken())
            try await place(early, at: t0, on: app, db)
            try await place(onTime, at: seconds(5), on: app, db)
            try await place(later, at: seconds(60), on: app, db)

            try await app.cumulus.queue.performEnqueued(at: seconds(5))

            #expect(runs(early.token) == [Run(attempt: 1, now: seconds(5), jobsCounted: 3)])
            #expect(runs(onTime.token).map(\.now) == [seconds(5)])
            #expect(runs(onTime.token).map(\.attempt) == [1])
            #expect(runs(later.token).isEmpty)
            #expect(try await JobRecord.count(on: db) == 1)
            #expect(try await app.cumulus.queue.enqueued(RecordingJob.self) == [later])
        }
    }

    @Test("performEnqueued runs the jobs that jobs enqueue, stamped with the instant")
    func performsJobsEnqueuedByJobs() async throws {
        try await withQueue(jobs: [ChainJob.self]) { app, db async throws in
            let token = newToken()
            try await place(ChainJob(token: token, remaining: 3), at: past, on: app, db)

            try await app.cumulus.queue.performEnqueued(at: past)

            // Four links: the job at `past`, and three it enqueued in turn.
            let ran = runs(token)
            #expect(ran.count == 4)
            #expect(ran.allSatisfy { $0.now == past })
            #expect(try await JobRecord.count(on: db) == 0)
        }
    }

    @Test("performEnqueued puts the queue clock back, on success and on a throw")
    func restoresTheQueueClock() async throws {
        try await withQueue(jobs: [RecordingJob.self, FailingJob.self]) { app, db async throws in
            let queue = app.cumulus.queue
            #expect(queue.clock == nil)
            try await queue.performEnqueued(at: past)
            #expect(queue.clock == nil)

            try await place(FailingJob(token: newToken()), at: t0, on: app, db)
            await #expect(throws: Boom.self) { try await queue.performEnqueued(at: t0) }
            #expect(queue.clock == nil)

            let clock = TestClock()
            queue.clock = clock.now
            try await queue.performEnqueued(at: past)
            let job = RecordingJob(token: newToken())
            try await queue.enqueue(job)
            let record = try await storedJob(named: "RecordingJob", db)
            #expect(record.availableAt == t0)
            #expect(record.enqueuedAt == t0)
        }
    }

    @Test("a throwing job is recorded as a worker records a retry, and its own error is rethrown")
    func throwingJobIsRetriedAndRethrown() async throws {
        try await withQueue(jobs: [FailingJob.self]) { app, db async throws in
            let job = FailingJob(token: newToken())
            try await place(job, at: t0, on: app, db)

            let error = await #expect(throws: Boom.self) {
                try await app.cumulus.queue.performEnqueued(at: t0)
            }
            #expect(error?.token == job.token)

            let stored = try await storedJob(named: "FailingJob", db)
            #expect(stored.state == .ready)
            #expect(stored.attempts == 1)
            #expect(stored.availableAt == seconds(3))
            #expect(stored.lastError?.contains("boom \(job.token)") == true)
            #expect(stored.claim == nil)
        }
    }

    @Test("an unretryable error fails the job and is rethrown")
    func unretryableErrorFailsTheJobAndIsRethrown() async throws {
        try await withQueue(jobs: [RefusedJob.self]) { app, db async throws in
            try await place(RefusedJob(token: newToken()), at: t0, on: app, db)

            await #expect(throws: Refused.self) { try await app.cumulus.queue.performEnqueued(at: t0) }

            let stored = try await storedJob(named: "RefusedJob", db)
            #expect(stored.state == .failed)
            #expect(stored.failedAt == t0)
            #expect(stored.availableAt == nil)
        }
    }

    @Test("the drain goes on after a throwing job")
    func drainContinuesPastAThrowingJob() async throws {
        try await withQueue(jobs: [FailingJob.self, RecordingJob.self]) { app, db async throws in
            let recording = RecordingJob(token: newToken())
            try await place(FailingJob(token: newToken()), at: t0, on: app, db)
            try await place(recording, at: seconds(1), on: app, db)

            await #expect(throws: Boom.self) { try await app.cumulus.queue.performEnqueued(at: seconds(1)) }

            #expect(runs(recording.token).count == 1)
            #expect(try await app.cumulus.queue.enqueued(RecordingJob.self).isEmpty)
            #expect(try await JobRecord.count(on: db) == 1)
        }
    }

    @Test("the first error thrown is the one rethrown")
    func firstThrownErrorIsTheOneRethrown() async throws {
        try await withQueue(jobs: [FailingJob.self, RefusedJob.self]) { app, db async throws in
            let failing = FailingJob(token: newToken())
            let refused = RefusedJob(token: newToken())
            try await place(failing, at: t0, on: app, db)
            try await place(refused, at: seconds(1), on: app, db)

            let error = await #expect(throws: Boom.self) {
                try await app.cumulus.queue.performEnqueued(at: seconds(1))
            }
            #expect(error?.token == failing.token)
            #expect(runs(failing.token).count == 1)
            #expect(runs(refused.token).count == 1)
        }
    }

    @Test("a stored job with no registered type is failed, and JobNotPerformed is thrown after the drain")
    func unregisteredStoredJobThrowsAfterTheDrain() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let recording = RecordingJob(token: newToken())
            try await placeGhost(at: t0, on: db)
            try await place(recording, at: seconds(1), on: app, db)

            let error = await #expect(throws: JobNotPerformed.self) {
                try await app.cumulus.queue.performEnqueued(at: seconds(1))
            }
            #expect(error?.name == "GhostJob")
            #expect(error?.reason.contains("GhostJob") == true)
            #expect(error?.reason.contains("not registered") == true)
            #expect(try await storedJob(named: "GhostJob", db).state == .failed)
            #expect(runs(recording.token).count == 1)
            #expect(try await JobRecord.count(on: db) == 1)
        }
    }

    @Test("a stored payload that no longer decodes throws JobNotPerformed after the drain")
    func undecodablePayloadThrowsAfterTheDrain() async throws {
        try await withQueue(jobs: [StrictJob.self, RecordingJob.self]) { app, db async throws in
            let recording = RecordingJob(token: newToken())
            try await placeUndecodable(token: newToken(), at: t0, on: db)
            try await place(recording, at: seconds(1), on: app, db)

            let error = await #expect(throws: JobNotPerformed.self) {
                try await app.cumulus.queue.performEnqueued(at: seconds(1))
            }
            #expect(error?.name == "StrictJob")
            #expect(error?.reason.contains("requiredField") == true)
            #expect(try await storedJob(named: "StrictJob", db).state == .failed)
            #expect(runs(recording.token).count == 1)
        }
    }

    @Test("a job the worker lost is failed without running, and JobNotPerformed is thrown after the drain")
    func lostJobThrowsJobNotPerformedAfterTheDrain() async throws {
        try await withQueue(jobs: [FailingJob.self, RecordingJob.self]) { app, db async throws in
            let lost = FailingJob(token: newToken())
            let recording = RecordingJob(token: newToken())
            // Its attempts already reach the limit, so the claim pushes it past.
            try await JobStore(db: db).insert(
                JobRecord(
                    id: ObjectID(), name: "FailingJob", payload: try BSONEncoder().encode(lost),
                    state: .ready, availableAt: t0, attempts: FailingJob.maxAttempts, enqueuedAt: t0))
            try await place(recording, at: seconds(1), on: app, db)

            let error = await #expect(throws: JobNotPerformed.self) {
                try await app.cumulus.queue.performEnqueued(at: seconds(1))
            }
            #expect(error?.name == "FailingJob")
            #expect(error?.reason.contains("worker lost the job") == true)
            #expect(runs(lost.token).isEmpty)
            let stored = try await storedJob(named: "FailingJob", db)
            #expect(stored.state == .failed)
            #expect(stored.attempts == FailingJob.maxAttempts + 1)
            #expect(runs(recording.token).count == 1)
        }
    }

    @Test("a stored document that is not a job record throws JobNotPerformed with no name")
    func storedDocumentThatIsNotAJobThrowsWithNoName() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let recording = RecordingJob(token: newToken())
            let inserted: Document = [
                "_id": ObjectID(), "payload": [:] as Document, "state": "ready", "availableAt": t0,
                "attempts": 0, "enqueuedAt": t0,
            ]
            try await db.mongo[JobRecord.collection].insert(inserted)
            try await place(recording, at: seconds(1), on: app, db)

            let error = await #expect(throws: JobNotPerformed.self) {
                try await app.cumulus.queue.performEnqueued(at: seconds(1))
            }
            #expect(error?.name == nil)
            #expect(error?.reason.contains("does not decode") == true)
            #expect(runs(recording.token).count == 1)
        }
    }

    @Test("the first failure in claim order is thrown, whatever its kind")
    func firstFailureInClaimOrderWinsWhateverItsKind() async throws {
        try await withQueue(jobs: [FailingJob.self]) { app, db async throws in
            let failing = FailingJob(token: newToken())
            try await placeGhost(at: t0, on: db)
            try await place(failing, at: seconds(1), on: app, db)

            await #expect(throws: JobNotPerformed.self) {
                try await app.cumulus.queue.performEnqueued(at: seconds(1))
            }
            #expect(runs(failing.token).count == 1)
            #expect(try await storedJob(named: "GhostJob", db).state == .failed)
        }
        try await withQueue(jobs: [FailingJob.self]) { app, db async throws in
            let failing = FailingJob(token: newToken())
            try await place(failing, at: t0, on: app, db)
            try await placeGhost(at: seconds(1), on: db)

            let error = await #expect(throws: Boom.self) {
                try await app.cumulus.queue.performEnqueued(at: seconds(1))
            }
            #expect(error?.token == failing.token)
            #expect(runs(failing.token).count == 1)
            #expect(try await storedJob(named: "GhostJob", db).state == .failed)
        }
    }

    @Test("JobNotPerformed describes itself, with the job's name or without one")
    func jobNotPerformedDescribesItself() {
        #expect(
            JobNotPerformed(name: "GhostJob", reason: "gone").description
                == "job GhostJob was failed without running: gone")
        #expect(
            JobNotPerformed(name: nil, reason: "gone").description
                == "a stored job was failed without running: gone")
    }

    @Test("a job with no retry delay runs every attempt in one call, then fails")
    func zeroRetryDelayRunsEveryAttemptThenFails() async throws {
        try await withQueue(jobs: [ImpatientJob.self]) { app, db async throws in
            let job = ImpatientJob(token: newToken())
            try await place(job, at: t0, on: app, db)

            await #expect(throws: Boom.self) { try await app.cumulus.queue.performEnqueued(at: t0) }

            #expect(runs(job.token).map(\.attempt) == [1, 2, 3])
            #expect(try await storedJob(named: "ImpatientJob", db).state == .failed)
        }
    }

    @Test("the default instant runs a job enqueued now")
    func defaultInstantRunsAJobEnqueuedNow() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            let job = RecordingJob(token: newToken())
            let before = Date()
            try await app.cumulus.queue.enqueue(job)
            try await app.cumulus.queue.performEnqueued()
            let after = Date()

            let ran = try #require(runs(job.token).first)
            #expect(runs(job.token).count == 1)
            #expect(ran.now >= before.addingTimeInterval(-0.001) && ran.now <= after)
            #expect(try await JobRecord.count(on: db) == 0)
        }
    }

    @Test("an empty queue returns, and a second drain is a no-op")
    func emptyQueueReturnsAndASecondDrainIsANoOp() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            try await app.cumulus.queue.performEnqueued(at: t0)

            let job = RecordingJob(token: newToken())
            try await place(job, at: t0, on: app, db)
            try await app.cumulus.queue.performEnqueued(at: t0)
            try await app.cumulus.queue.performEnqueued(at: t0)
            #expect(runs(job.token).count == 1)
        }
    }
}

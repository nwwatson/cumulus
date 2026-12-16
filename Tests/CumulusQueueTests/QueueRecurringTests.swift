import ConsoleKit
import CumulusData
import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusQueue

// ADR 0040 §6 and §9 against a real server: one scheduler pass at a chosen
// instant (`runDueSchedules(at:unseen:on:)`), the conditional claim on
// `cumulus_recurring` that makes a tick enqueue once across processes, the
// first-sight insert, and `runRecurring(at:)` from CumulusTesting. Every
// case runs in its own scratch database (`withQueue`) and passes its
// instants explicitly; nothing sleeps.

private func seconds(_ n: Double) -> Date {
    t0.addingTimeInterval(n)
}

/// Every stored job, decoded, oldest `enqueuedAt` first.
private func storedJobs(_ db: Database) async throws -> [JobRecord] {
    try await JobRecord.all(on: db).sorted { $0.enqueuedAt < $1.enqueuedAt }
}

/// Every `cumulus_recurring` document, by `_id`.
private func recurringDocuments(_ db: Database) async throws -> [Document] {
    try await db.mongo[RecurringStore.collection].find().drain()
        .sorted { ($0["_id"] as? String ?? "") < ($1["_id"] as? String ?? "") }
}

/// The stored state a pass leaves: the recurring documents, and the jobs'
/// names, payloads and instants (not their fresh ids).
private func storedState(_ db: Database) async throws -> ([Document], [String]) {
    let jobs = try await storedJobs(db).map {
        "\($0.name) \($0.payload) \(String(describing: $0.availableAt)) \($0.enqueuedAt) \($0.state)"
    }
    return (try await recurringDocuments(db), jobs)
}

/// Runs `command` against `db` and requires `ok: 1`.
private func runCommand(_ command: Document, on db: Database) async throws {
    let connection = try await db.mongo.pool.next(for: .writable)
    try await connection.executeEncodable(
        command, namespace: db.mongo.commandNamespace, sessionId: connection.implicitSessionId
    ).assertOK()
}

/// Makes the server refuse every job insert: a validator on `cumulus_jobs`
/// that no job matches (no job's `name` is an int). Not `db.close()`: an
/// operation on a closed connection is failed only after the driver's 30 s
/// timeout.
private func refuseJobInserts(on db: Database) async throws {
    try await runCommand(
        [
            "create": JobRecord.collection,
            "validator": ["name": ["$type": "int"] as Document] as Document,
        ], on: db)
}

/// Removes ``refuseJobInserts(on:)``'s validator.
private func acceptJobInserts(on db: Database) async throws {
    try await runCommand(["collMod": JobRecord.collection, "validator": [:] as Document], on: db)
}

/// What ``AlwaysFailsToEncodeJob`` throws.
private struct EncodeRefused: Error {}

/// A job whose payload never encodes, so every enqueue of it fails before
/// anything is written — a schedule that fails every pass, beside schedules
/// that work.
private struct AlwaysFailsToEncodeJob: Job {
    init() {}

    init(from decoder: any Decoder) throws {}

    func encode(to encoder: any Encoder) throws {
        throw EncodeRefused()
    }

    func perform(_ job: JobContext) async throws {}
}

@Suite(
    "Queue recurring ticks",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() },
    .timeLimit(.minutes(1))
)
struct QueueRecurringTests {
    // MARK: One scheduler

    @Test("a schedule with no cumulus_recurring document records its latest past tick and enqueues nothing")
    func newScheduleDoesNotRunPastTick() async throws {
        let schedule = Recurring.everyMinute(RecordingJob(token: newToken()))
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            try await app.cumulus.queue.runDueSchedules(at: seconds(30), unseen: .recordOnly, on: db)

            #expect(try await JobRecord.count(on: db) == 0)
            let raw = try #require(try await recurringDocument(schedule.key, on: db))
            #expect(raw.keys.sorted() == ["_id", "lastRunAt"])
            #expect(raw["_id"] as? String == "RecordingJob everyMinute")
            #expect(raw["lastRunAt"] as? Date == t0)
        }
    }

    @Test("a due tick is claimed and enqueues its job once, stamped with the instant of the pass")
    func dueScheduleEnqueuesOnce() async throws {
        let job = RecordingJob(token: newToken(), note: "scheduled")
        let schedule = Recurring.everyMinute(job)
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            let queue = app.cumulus.queue
            try await queue.runDueSchedules(at: t0, unseen: .recordOnly, on: db)
            #expect(try await JobRecord.count(on: db) == 0)

            try await queue.runDueSchedules(at: seconds(60), unseen: .recordOnly, on: db)
            let stored = try await storedJobs(db)
            #expect(stored.count == 1)
            let record = try #require(stored.first)
            #expect(record.name == "RecordingJob")
            #expect(record.state == .ready)
            #expect(record.availableAt == seconds(60))
            #expect(record.enqueuedAt == seconds(60))
            #expect(try BSONDecoder().decode(RecordingJob.self, from: record.payload) == job)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(60))

            // The same tick again, and a later instant within it: nothing more.
            try await queue.runDueSchedules(at: seconds(60), unseen: .recordOnly, on: db)
            try await queue.runDueSchedules(at: seconds(90), unseen: .recordOnly, on: db)
            #expect(try await JobRecord.count(on: db) == 1)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(60))
        }
    }

    @Test(
        "a daily schedule records its past tick, then enqueues one job per daily tick, and once for several missed days"
    )
    func dailyScheduleEnqueuesOncePerDay() async throws {
        let schedule = Recurring.daily(hour: 8, RecordingJob(token: newToken()))
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            let queue = app.cumulus.queue
            try await queue.runDueSchedules(at: seconds(-1), unseen: .recordOnly, on: db)
            #expect(try await JobRecord.count(on: db) == 0)
            let raw = try #require(try await recurringDocument(schedule.key, on: db))
            #expect(raw["_id"] as? String == "RecordingJob daily 08:00")
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(-86_400))

            try await queue.runDueSchedules(at: t0, unseen: .recordOnly, on: db)
            let first = try await storedJobs(db)
            #expect(first.count == 1)
            #expect(first.first?.availableAt == t0)
            #expect(try await lastRunAt(schedule.key, on: db) == t0)

            for offset in [3_600.0, 86_399] {
                try await queue.runDueSchedules(at: seconds(offset), unseen: .recordOnly, on: db)
                #expect(try await JobRecord.count(on: db) == 1)
                #expect(try await lastRunAt(schedule.key, on: db) == t0)
            }

            try await queue.runDueSchedules(at: seconds(86_400), unseen: .recordOnly, on: db)
            #expect(try await JobRecord.count(on: db) == 2)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(86_400))

            try await queue.runDueSchedules(at: seconds(4 * 86_400 + 5), unseen: .recordOnly, on: db)
            #expect(try await JobRecord.count(on: db) == 3)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(4 * 86_400))
        }
    }

    @Test("a pass after ten missed ticks enqueues the job once, for the latest past tick")
    func missedTicksRunOnceLate() async throws {
        let schedule = Recurring.everyMinute(RecordingJob(token: newToken()))
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            let queue = app.cumulus.queue
            try await queue.runDueSchedules(at: t0, unseen: .recordOnly, on: db)
            try await queue.runDueSchedules(at: seconds(615), unseen: .recordOnly, on: db)

            #expect(try await JobRecord.count(on: db) == 1)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(600))
        }
    }

    @Test("a claim never moves lastRunAt back: an earlier instant after a later tick enqueues nothing")
    func claimNeverMovesLastRunAtBack() async throws {
        let schedule = Recurring.everyMinute(RecordingJob(token: newToken()))
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            let queue = app.cumulus.queue
            try await queue.runDueSchedules(at: t0, unseen: .recordOnly, on: db)
            try await queue.runDueSchedules(at: seconds(600), unseen: .recordOnly, on: db)
            let before = try await recurringDocuments(db)

            try await queue.runDueSchedules(at: seconds(60), unseen: .recordOnly, on: db)
            #expect(try await JobRecord.count(on: db) == 1)
            #expect(try await recurringDocuments(db) == before)
        }
    }

    @Test("a scheduled type enqueues without being in jobs, from a tick and directly")
    func scheduledJobNeedsNoListing() async throws {
        let token = newToken()
        let schedule = Recurring.everyMinute(RecordingJob(token: token))
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            let queue = app.cumulus.queue
            #expect(queue.jobs.isEmpty)
            try await queue.runDueSchedules(at: t0, unseen: .recordOnly, on: db)
            try await queue.runDueSchedules(at: seconds(60), unseen: .recordOnly, on: db)
            #expect(try await JobRecord.count(on: db) == 1)

            try await queue.enqueue(RecordingJob(token: token))
            #expect(try await JobRecord.count(on: db) == 2)
        }
    }

    @Test("one job type under two cadences keeps two documents, claimed independently")
    func sameJobTwoSchedulesTickSeparately() async throws {
        let weekly = Recurring.weekly(on: .friday, hour: 8, RecordingJob(token: newToken(), note: "weekly"))
        let monthly = Recurring.monthly(
            on: 15, hour: 8, minute: 1, RecordingJob(token: newToken(), note: "monthly"))
        try await withQueue(jobs: [], recurring: [weekly, monthly]) { app, db async throws in
            let queue = app.cumulus.queue
            // `t0` is Friday 2027-01-15 08:00, the weekly tick; the monthly
            // one is a minute later.
            try await queue.runDueSchedules(at: seconds(-1), unseen: .recordOnly, on: db)
            #expect(try await recurringDocuments(db).count == 2)
            #expect(try await lastRunAt(weekly.key, on: db) == seconds(-7 * 86_400))
            #expect(try await lastRunAt(monthly.key, on: db) == seconds(60 - 31 * 86_400))

            try await queue.runDueSchedules(at: t0, unseen: .recordOnly, on: db)
            var stored = try await storedJobs(db)
            #expect(stored.count == 1)
            #expect(
                try stored.map { try BSONDecoder().decode(RecordingJob.self, from: $0.payload).note } == [
                    "weekly"
                ])
            #expect(try await lastRunAt(weekly.key, on: db) == t0)
            #expect(try await lastRunAt(monthly.key, on: db) == seconds(60 - 31 * 86_400))

            try await queue.runDueSchedules(at: seconds(60), unseen: .recordOnly, on: db)
            stored = try await storedJobs(db)
            #expect(
                try stored.map { try BSONDecoder().decode(RecordingJob.self, from: $0.payload).note }
                    == ["weekly", "monthly"])
            #expect(try await lastRunAt(monthly.key, on: db) == seconds(60))
        }
    }

    @Test("a failed enqueue releases its claim, and the next pass at the same instant enqueues the tick once")
    func failedEnqueueReleasesTheTick() async throws {
        let schedule = Recurring.everyMinute(RecordingJob(token: newToken()))
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            let queue = app.cumulus.queue
            try await queue.runDueSchedules(at: t0, unseen: .recordOnly, on: db)

            try await refuseJobInserts(on: db)
            await #expect(throws: (any Error).self) {
                try await queue.runDueSchedules(at: seconds(60), unseen: .recordOnly, on: db)
            }
            #expect(try await JobRecord.count(on: db) == 0)
            #expect(try await lastRunAt(schedule.key, on: db) == t0)

            try await acceptJobInserts(on: db)
            try await queue.runDueSchedules(at: seconds(60), unseen: .recordOnly, on: db)
            #expect(try await JobRecord.count(on: db) == 1)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(60))

            try await queue.runDueSchedules(at: seconds(60), unseen: .recordOnly, on: db)
            #expect(try await JobRecord.count(on: db) == 1)
        }
    }

    @Test("a failed enqueue after missed ticks releases to the tick before the claimed one, not further")
    func failedEnqueueReleasesToThePreviousTickAfterMissedTicks() async throws {
        let schedule = Recurring.everyMinute(RecordingJob(token: newToken()))
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            let queue = app.cumulus.queue
            try await queue.runDueSchedules(at: seconds(-60), unseen: .recordOnly, on: db)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(-60))

            // Eleven minutes stale; the claim at t0+600 fails to enqueue.
            try await refuseJobInserts(on: db)
            await #expect(throws: (any Error).self) {
                try await queue.runDueSchedules(at: seconds(600), unseen: .recordOnly, on: db)
            }
            #expect(try await JobRecord.count(on: db) == 0)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(540))

            try await acceptJobInserts(on: db)
            try await queue.runDueSchedules(at: seconds(600), unseen: .recordOnly, on: db)
            #expect(try await JobRecord.count(on: db) == 1)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(600))
        }
    }

    @Test("a schedule that always fails to enqueue does not stop the schedules after it")
    func failingScheduleDoesNotStarveTheRest() async throws {
        let failing = Recurring.everyMinute(AlwaysFailsToEncodeJob())
        let recording = Recurring.everyMinute(RecordingJob(token: newToken()))
        try await withQueue(jobs: [], recurring: [failing, recording]) { app, db async throws in
            let queue = app.cumulus.queue
            try await queue.runDueSchedules(at: t0, unseen: .recordOnly, on: db)

            // One failure: its own error, unchanged.
            await #expect(throws: EncodeRefused.self) {
                try await queue.runDueSchedules(at: seconds(60), unseen: .recordOnly, on: db)
            }
            #expect(try await JobRecord.count(on: db) == 1)
            #expect(try await storedJobs(db).map(\.name) == ["RecordingJob"])
            #expect(try await lastRunAt(recording.key, on: db) == seconds(60))
            #expect(try await lastRunAt(failing.key, on: db) == t0)

            await #expect(throws: EncodeRefused.self) {
                try await queue.runDueSchedules(at: seconds(60), unseen: .recordOnly, on: db)
            }
            #expect(try await storedJobs(db).map(\.name) == ["RecordingJob"])
            #expect(try await lastRunAt(failing.key, on: db) == t0)
        }
    }

    @Test("a pass where two schedules fail throws one error naming both keys")
    func twoFailingSchedulesAreBothNamed() async throws {
        let everyMinute = Recurring.everyMinute(AlwaysFailsToEncodeJob())
        let weekly = Recurring.weekly(on: .friday, hour: 8, AlwaysFailsToEncodeJob())
        try await withQueue(jobs: [], recurring: [everyMinute, weekly]) { app, db async throws in
            let queue = app.cumulus.queue
            // `t0` is Friday 08:00, the weekly tick.
            try await queue.runDueSchedules(at: seconds(-1), unseen: .recordOnly, on: db)

            let error = await #expect(throws: RecurringPassFailed.self) {
                try await queue.runDueSchedules(at: t0, unseen: .recordOnly, on: db)
            }
            let failed = try #require(error)
            #expect(failed.failures.map(\.key) == [everyMinute.key, weekly.key])
            #expect(failed.failures.allSatisfy { $0.error is EncodeRefused })
            #expect(failed.description.contains(everyMinute.key))
            #expect(failed.description.contains(weekly.key))
            #expect(try await JobRecord.count(on: db) == 0)
            #expect(try await lastRunAt(everyMinute.key, on: db) == seconds(-60))
            #expect(try await lastRunAt(weekly.key, on: db) == seconds(-7 * 86_400))
        }
    }

    @Test("a release conditioned on an earlier tick does not undo a later claim")
    func releaseDoesNotUndoALaterClaim() async throws {
        try await withQueue(jobs: []) { _, db async throws in
            let store = RecurringStore(db: db)
            let key = "RecordingJob everyMinute"
            #expect(try await store.insertIfAbsent(key: key, lastRunAt: t0))
            #expect(try await store.claim(key: key, tick: seconds(60)))
            #expect(try await store.claim(key: key, tick: seconds(120)))

            #expect(try await store.release(key: key, tick: seconds(60), back: t0) == false)
            #expect(try await lastRunAt(key, on: db) == seconds(120))
        }
    }

    // MARK: Many schedulers

    @Test("twenty concurrent passes at one due instant enqueue one job")
    func concurrentTicksEnqueueOnce() async throws {
        let schedule = Recurring.everyMinute(RecordingJob(token: newToken()))
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            let queue = app.cumulus.queue
            try await queue.runDueSchedules(at: t0, unseen: .recordOnly, on: db)
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<20 {
                    group.addTask {
                        try await queue.runDueSchedules(at: seconds(60), unseen: .recordOnly, on: db)
                    }
                }
                try await group.waitForAll()
            }
            #expect(try await JobRecord.count(on: db) == 1)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(60))
        }
    }

    @Test("twenty concurrent first sightings record one document, enqueue nothing and throw nothing")
    func concurrentFirstSightRecordsOnce() async throws {
        let schedule = Recurring.everyMinute(RecordingJob(token: newToken()))
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            let queue = app.cumulus.queue
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<20 {
                    group.addTask {
                        try await queue.runDueSchedules(at: seconds(30), unseen: .recordOnly, on: db)
                    }
                }
                try await group.waitForAll()
            }
            #expect(try await JobRecord.count(on: db) == 0)
            let documents = try await recurringDocuments(db)
            #expect(documents.count == 1)
            #expect(documents.first?["lastRunAt"] as? Date == t0)
        }
    }

    // MARK: runRecurring (CumulusTesting)

    @Test("runRecurring twice at one instant enqueues once, and again at the next tick (ADR 0040 §9)")
    func runRecurringEnqueuesOncePerTick() async throws {
        let schedule = Recurring.everyMinute(RecordingJob(token: newToken()))
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            let queue = app.cumulus.queue
            try await queue.runRecurring(at: seconds(30))
            try await queue.runRecurring(at: seconds(30))
            #expect(try await JobRecord.count(on: db) == 1)
            #expect(try await lastRunAt(schedule.key, on: db) == t0)

            try await queue.runRecurring(at: seconds(90))
            #expect(try await JobRecord.count(on: db) == 2)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(60))
        }
    }

    @Test("once a schedule is recorded, runRecurring leaves the state the scheduler's pass leaves")
    func runRecurringMatchesTheScheduler() async throws {
        let job = RecordingJob(token: newToken())
        let schedules: [Recurring] = [.everyMinute(job), .weekly(on: .friday, hour: 8, minute: 5, job)]
        try await withQueue(jobs: [], recurring: schedules) { testingApp, testingDB async throws in
            try await withQueue(jobs: [], recurring: schedules) { serveApp, serveDB async throws in
                let testing = testingApp.cumulus.queue
                let serve = serveApp.cumulus.queue
                try await testing.runDueSchedules(at: t0, unseen: .recordOnly, on: testingDB)
                try await serve.runDueSchedules(at: t0, unseen: .recordOnly, on: serveDB)
                // Not due, then due for one schedule, then for both.
                for instant in [seconds(30), seconds(60), seconds(300)] {
                    try await testing.runRecurring(at: instant)
                    try await serve.runDueSchedules(at: instant, unseen: .recordOnly, on: serveDB)
                    let (testingDocuments, testingJobs) = try await storedState(testingDB)
                    let (serveDocuments, serveJobs) = try await storedState(serveDB)
                    #expect(testingDocuments == serveDocuments, "at \(instant)")
                    #expect(testingJobs == serveJobs, "at \(instant)")
                }
                #expect(try await JobRecord.count(on: serveDB) == 3)
            }
        }
    }

    @Test("twenty concurrent runRecurring calls on a new schedule enqueue one job")
    func concurrentRunRecurringOnFirstSightEnqueuesOnce() async throws {
        let schedule = Recurring.everyMinute(RecordingJob(token: newToken()))
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            let queue = app.cumulus.queue
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<20 {
                    group.addTask { try await queue.runRecurring(at: seconds(30)) }
                }
                try await group.waitForAll()
            }
            #expect(try await JobRecord.count(on: db) == 1)
            #expect(try await recurringDocuments(db).count == 1)
        }
    }

    @Test(
        "runRecurring on first sight releases the tick when its enqueue fails, and the next call enqueues it")
    func runRecurringReleasesOnFirstSightFailure() async throws {
        let schedule = Recurring.everyMinute(RecordingJob(token: newToken()))
        try await withQueue(jobs: [], recurring: [schedule]) { app, db async throws in
            let queue = app.cumulus.queue
            try await refuseJobInserts(on: db)
            await #expect(throws: (any Error).self) {
                try await queue.runRecurring(at: t0)
            }
            #expect(try await JobRecord.count(on: db) == 0)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(-60))

            try await acceptJobInserts(on: db)
            try await queue.runRecurring(at: t0)
            #expect(try await JobRecord.count(on: db) == 1)
            #expect(try await lastRunAt(schedule.key, on: db) == t0)
        }
    }

    // MARK: db prepare

    @Test("db prepare creates cumulus_jobs' index for an app with schedules and no listed jobs")
    func dbPrepareCreatesTheJobsIndexForRecurringOnly() async throws {
        let url = try scratchDatabaseURL()
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: url)
            do {
                app.cumulus.queue.recurring = [.everyMinute(RecordingJob(token: newToken()))]
                let group = try #require(app.asyncCommands.commands["db"])
                let console = CapturingConsole()
                var context = CommandContext(
                    console: console, input: CommandInput(arguments: ["App", "prepare"]))
                context.application = app
                try await group.run(using: &context)
                #expect(
                    console.lines == [
                        "create     cumulus_jobs.availableAt_1  { availableAt: 1 } sparse", "created 1 index",
                    ])
                let indexes = try await db.mongo[JobRecord.collection].listIndexes().drain()
                #expect(indexes.contains { $0.name == "availableAt_1" })
            } catch {
                try? await db.mongo.drop()
                throw error
            }
            try await db.mongo.drop()
        }
    }
}

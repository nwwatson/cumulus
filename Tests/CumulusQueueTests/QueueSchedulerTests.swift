import CumulusCore
import CumulusData
import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusQueue

// ADR 0040 §6 and §7 against a real server: the recurring scheduler `App
// serve` starts beside its worker, one job per tick across two processes,
// the catch-up at start, no scheduler under any other command, and a
// shutdown that neither claims a tick after it nor splits a claim from its
// enqueue. Apps come from `withServingApps` with a shared `TestClock` and a
// 10 ms scheduler slice; every wait is an `eventually` on the scheduler's
// pass counter, the worker's claim counter or the journal.

private func seconds(_ n: Double) -> Date {
    t0.addingTimeInterval(n)
}

/// A root holding one stylesheet, for `App assets build`.
private func assetRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("cumulus-queue-assets-\(UUID().uuidString)", isDirectory: true)
    let stylesheet = root.appendingPathComponent("app/assets/stylesheets/app.css")
    try FileManager.default.createDirectory(
        at: stylesheet.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("body { color: red; }\n".utf8).write(to: stylesheet)
    return root
}

private func recurringCount(_ db: Database) async throws -> Int {
    try await db.mongo[RecurringStore.collection].count()
}

/// Sets `cumulus_recurring`'s validator (`[:]` removes it); existing
/// documents are checked on update, so a claim the validator refuses comes
/// back as a write error.
private func setRecurringValidator(_ validator: Document, on db: Database) async throws {
    let connection = try await db.mongo.pool.next(for: .writable)
    try await connection.executeEncodable(
        ["collMod": RecurringStore.collection, "validator": validator] as Document,
        namespace: db.mongo.commandNamespace, sessionId: connection.implicitSessionId
    ).assertOK()
}

/// Waits until `scheduler` has finished more than `count` passes, ending
/// the test when it has not within 30 s: the steps after a pass depend on
/// what it wrote (#592). Under gate load a startup pass has taken over 10 s.
private func passes(
    _ scheduler: RecurringScheduler, beyond count: Int, sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    try #require(
        await eventually(
            within: .seconds(30), "the scheduler finished a pass", sourceLocation: sourceLocation
        ) {
            scheduler.passesCompleted > count
        },
        sourceLocation: sourceLocation)
}

/// Waits until `worker` has issued two more claims — enough time for a job
/// enqueued before the call to have been claimed.
private func twoMoreClaims(_ worker: QueueWorker, sourceLocation: SourceLocation = #_sourceLocation)
    async throws
{
    let base = worker.claimsIssued
    try await eventually("the worker claimed twice more", sourceLocation: sourceLocation) {
        worker.claimsIssued >= base + 2
    }
}

@Suite(
    "Queue scheduler",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() },
    .timeLimit(.minutes(1))
)
struct QueueSchedulerTests {
    // MARK: Which commands run the scheduler

    @Test("serve runs the scheduler: a new schedule is recorded at start and runs at its next tick, unlisted")
    func schedulerEnqueuesAtTheTick() async throws {
        let token = newToken()
        let schedule = Recurring.everyMinute(RecordingJob(token: token))
        let clock = TestClock()
        try await withServingApps(
            jobs: [], recurring: [schedule], configure: { $0.cumulus.queue.clock = clock.now }
        ) { apps, db in
            let served = apps[0]
            try await served.app.startup()
            let scheduler = try #require(served.app.cumulus.queue.scheduler)
            let worker = try #require(served.worker)
            try await passes(scheduler, beyond: 0)
            #expect(try await lastRunAt(schedule.key, on: db) == t0)
            try await twoMoreClaims(worker)
            #expect(runs(token).isEmpty)

            clock.set(seconds(60))
            try await eventually("the scheduled job ran") { runs(token).count == 1 }
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(60))
            #expect(runs(token).first?.now == seconds(60))
            #expect(
                served.logs.entries(.info, containing: "running 1 recurring schedule in this process").count
                    == 1)
        }
    }

    @Test("two schedulers on one database at the same ticks enqueue one job per tick between them")
    func twoSchedulersEnqueueOneJob() async throws {
        let token = newToken()
        let schedule = Recurring.everyMinute(RecordingJob(token: token))
        let clock = TestClock()
        try await withServingApps(
            2, jobs: [], recurring: [schedule], configure: { $0.cumulus.queue.clock = clock.now }
        ) { apps, db in
            for served in apps { try await served.app.startup() }
            let schedulers = try apps.map { try #require($0.app.cumulus.queue.scheduler) }
            let workers = try apps.map { try #require($0.worker) }
            for scheduler in schedulers { try await passes(scheduler, beyond: 0) }

            for tick in 1...5 {
                let before = schedulers.map(\.passesCompleted)
                clock.set(seconds(Double(60 * tick)))
                for (scheduler, count) in zip(schedulers, before) {
                    try await passes(scheduler, beyond: count)
                }
                // Both passes at this tick have returned, so every job they
                // enqueued is stored: all run and none left means exactly
                // `tick` were ever enqueued.
                try await eventually("tick \(tick)'s one job ran") {
                    let stored = try await JobRecord.count(on: db)
                    return runs(token).count == tick && stored == 0
                }
            }
            for worker in workers { try await twoMoreClaims(worker) }
            #expect(runs(token).count == 5)
            #expect(try await JobRecord.count(on: db) == 0)
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(300))
        }
    }

    @Test("two schedulers, two schedules, ten ticks: each schedule's job runs ten times, not twenty")
    func twoSchedulersTenTicksEnqueueTenJobsPerSchedule() async throws {
        let a = newToken()
        let b = newToken()
        // Two job types: a schedule's key is its stored name and cadence.
        let first = Recurring.everyMinute(RecordingJob(token: a))
        let second = Recurring.everyMinute(StrictJob(token: b, requiredField: 1))
        let clock = TestClock()
        try await withServingApps(
            2, jobs: [], recurring: [first, second], configure: { $0.cumulus.queue.clock = clock.now }
        ) { apps, db in
            for served in apps { try await served.app.startup() }
            let schedulers = try apps.map { try #require($0.app.cumulus.queue.scheduler) }
            let workers = try apps.map { try #require($0.worker) }
            for scheduler in schedulers { try await passes(scheduler, beyond: 0) }

            for tick in 1...10 {
                let before = schedulers.map(\.passesCompleted)
                clock.set(seconds(Double(60 * tick)))
                for (scheduler, count) in zip(schedulers, before) {
                    try await passes(scheduler, beyond: count)
                }
                // Both passes at this tick have returned, so every job they
                // enqueued is stored: all run and none left means exactly
                // `tick` of each were ever enqueued. A run past `tick` ends
                // the wait at once: a double enqueue fails here, by count.
                try await eventually("tick \(tick)'s two jobs ran") {
                    if runs(a).count > tick || runs(b).count > tick { return true }
                    let stored = try await JobRecord.count(on: db)
                    return runs(a).count == tick && runs(b).count == tick && stored == 0
                }
                #expect(runs(a).count == tick, "tick \(tick)")
                #expect(runs(b).count == tick, "tick \(tick)")
                if runs(a).count != tick || runs(b).count != tick { break }
            }
            for worker in workers { try await twoMoreClaims(worker) }
            #expect(runs(a).count == 10)
            #expect(runs(b).count == 10)
            #expect(try await JobRecord.count(on: db) == 0)
            #expect(try await lastRunAt(first.key, on: db) == seconds(600))
            #expect(try await lastRunAt(second.key, on: db) == seconds(600))
        }
    }

    @Test("a scheduler starting after ten missed ticks enqueues the job once")
    func schedulerCatchesUpAtStart() async throws {
        let token = newToken()
        let schedule = Recurring.everyMinute(RecordingJob(token: token))
        let clock = TestClock()
        try await withServingApps(
            jobs: [], recurring: [schedule], configure: { $0.cumulus.queue.clock = clock.now }
        ) { apps, db in
            try await db.mongo[RecurringStore.collection].insert([
                "_id": schedule.key, "lastRunAt": seconds(-600),
            ])
            let served = apps[0]
            try await served.app.startup()
            let worker = try #require(served.worker)
            try await eventually("the missed tick ran") {
                let stored = try await JobRecord.count(on: db)
                return runs(token).count == 1 && stored == 0
            }
            try await twoMoreClaims(worker)
            #expect(runs(token).count == 1)
            #expect(try await lastRunAt(schedule.key, on: db) == t0)
        }
    }

    @Test(
        "db prepare, db seed, routes and assets build start no scheduler",
        arguments: [
            ["App", "db", "prepare"], ["App", "db", "seed"], ["App", "routes"], ["App", "assets", "build"],
        ]
    )
    func nonServeCommandsStartNoScheduler(arguments: [String]) async throws {
        let root = try assetRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try await withServingApps(
            arguments: arguments, jobs: [], recurring: [.everyMinute(RecordingJob(token: newToken()))],
            configure: { app in
                if arguments.contains("assets") {
                    app.directory = DirectoryConfiguration(workingDirectory: root.path + "/")
                    app.assets.configure()
                }
            }
        ) { apps, db in
            let app = apps[0].app
            try await app.startup()
            #expect(app.cumulus.queue.scheduler == nil)
            #expect(try await recurringCount(db) == 0)
        }
    }

    @Test("an application booted for tests starts no scheduler")
    func testBootedAppStartsNoScheduler() async throws {
        try await withQueue(jobs: [], recurring: [.everyMinute(RecordingJob(token: newToken()))]) {
            app, db async throws in
            app.get("plain") { _ in "ok" }
            try await app.testing().test(.GET, "plain") { response in
                #expect(response.status == .ok)
            }
            try await app.testing(method: .running(port: 0)).test(.GET, "plain") { response in
                #expect(response.status == .ok)
            }
            #expect(app.cumulus.queue.scheduler == nil)
            #expect(try await recurringCount(db) == 0)
        }
    }

    @Test("serve with jobs but no schedules starts no scheduler")
    func noSchedulesStartNoScheduler() async throws {
        try await withServingApps(jobs: [RecordingJob.self]) { apps, db in
            let served = apps[0]
            try await served.app.startup()
            #expect(served.worker != nil)
            #expect(served.app.cumulus.queue.scheduler == nil)
            #expect(try await recurringCount(db) == 0)
        }
    }

    // MARK: Shutdown

    @Test("after shutdown the scheduler claims no tick")
    func schedulerClaimsNothingAfterShutdown() async throws {
        let schedule = Recurring.everyMinute(RecordingJob(token: newToken()))
        let clock = TestClock()
        try await withServingApps(
            jobs: [], recurring: [schedule], configure: { $0.cumulus.queue.clock = clock.now }
        ) { apps, db in
            let served = apps[0]
            try await served.app.startup()
            let scheduler = try #require(served.app.cumulus.queue.scheduler)
            try await passes(scheduler, beyond: 0)
            try await served.app.asyncShutdown()
            let passed = scheduler.passesCompleted

            clock.set(seconds(120))
            // Nothing to wait for: give a running scheduler twenty slices to
            // have claimed.
            try await Task.sleep(for: .milliseconds(200))
            #expect(scheduler.passesCompleted == passed)
            #expect(try await lastRunAt(schedule.key, on: db) == t0)
            #expect(try await JobRecord.count(on: db) == 0)
        }
    }

    @Test("shutdown during a pass never leaves a claimed tick without its job")
    func shutdownNeverSplitsClaimFromEnqueue() async throws {
        let days: [Recurring.Weekday] = [
            .monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday,
        ]
        let old = seconds(-60 * 86_400)
        for round in 0..<10 {
            let token = newToken()
            // 40 distinct (day, hour) pairs: 40 keys, all due at start.
            let schedules = (0..<40).map {
                Recurring.weekly(on: days[$0 % 7], hour: $0 / 7, RecordingJob(token: token))
            }
            let clock = TestClock()
            try await withServingApps(
                jobs: [], recurring: schedules, configure: { $0.cumulus.queue.clock = clock.now }
            ) { apps, db in
                for schedule in schedules {
                    try await db.mongo[RecurringStore.collection].insert([
                        "_id": schedule.key, "lastRunAt": old,
                    ])
                }
                let served = apps[0]
                try await served.app.startup()
                // Poll without sleeping, so shutdown lands while the pass
                // is still working through the 40 schedules.
                let deadline = ContinuousClock.now.advanced(by: .seconds(10))
                while runs(token).isEmpty, try await JobRecord.count(on: db) == 0 {
                    try #require(ContinuousClock.now < deadline, "round \(round): no scheduled job appeared")
                }
                try await served.app.asyncShutdown()

                let documents = try await db.mongo[RecurringStore.collection].find().drain()
                let moved = documents.filter { $0["lastRunAt"] as? Date != old }.count
                let jobs = try await JobRecord.count(on: db)
                #expect(moved == runs(token).count + jobs, "round \(round): \(moved) claimed")
                #expect(moved >= 1)
            }
        }
    }

    @Test("shutdown is bounded when the connection drops while a pass is running")
    func schedulerStopIsBoundedWhenTheConnectionDropsMidPass() async throws {
        let days: [Recurring.Weekday] = [
            .monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday,
        ]
        let old = seconds(-60 * 86_400)
        var hits = 0
        for _ in 0..<40 {
            let token = newToken()
            let schedules = (0..<40).map {
                Recurring.weekly(on: days[$0 % 7], hour: $0 / 7, RecordingJob(token: token))
            }
            let clock = TestClock()
            try await withServingApps(
                jobs: [], recurring: schedules,
                configure: {
                    $0.cumulus.queue.clock = clock.now
                    $0.cumulus.queue.timings = WorkerTimings(
                        heartbeatInterval: .milliseconds(50), shutdownGrace: .milliseconds(200),
                        shutdownMargin: .milliseconds(300), schedulerSlice: .milliseconds(10))
                }
            ) { apps, db in
                for schedule in schedules {
                    try await db.mongo[RecurringStore.collection].insert([
                        "_id": schedule.key, "lastRunAt": old,
                    ])
                }
                let served = apps[0]
                try await served.app.startup()
                let deadline = ContinuousClock.now.advanced(by: .seconds(10))
                while runs(token).isEmpty, try await JobRecord.count(on: db) == 0 {
                    try #require(ContinuousClock.now < deadline, "no scheduled job appeared")
                }
                try await #require(served.app.cumulus.database.current).close()
                try await served.app.asyncShutdown()
                if !served.logs.entries(.error, containing: "the recurring scheduler did not stop within")
                    .isEmpty
                {
                    hits += 1
                }
            }
            if hits > 0 { break }
        }
        #expect(hits >= 1, "no round caught a pass in flight at close()")
    }

    // MARK: Failure

    @Test(
        "a failed pass is logged and tried again after pollInterval, and the next pass that succeeds runs the tick"
    )
    func schedulerRetriesAfterAFailedTick() async throws {
        let token = newToken()
        let schedule = Recurring.everyMinute(RecordingJob(token: token))
        let clock = TestClock()
        try await withServingApps(
            jobs: [], recurring: [schedule], configure: { $0.cumulus.queue.clock = clock.now }
        ) { apps, db in
            let served = apps[0]
            try await served.app.startup()
            let scheduler = try #require(served.app.cumulus.queue.scheduler)
            try await passes(scheduler, beyond: 0)
            // `collMod` needs the collection, which the startup pass creates
            // when it records the schedule (#592): wait for that record
            // rather than assume the pass that finished was the one that
            // wrote it.
            try #require(
                await eventually(within: .seconds(30), "the startup pass recorded the schedule") {
                    try await recurringCount(db) == 1
                })

            // The server refuses every claim — a validator `lastRunAt` cannot
            // meet. Not `db.close()`: the test needs the server to refuse and
            // then accept again, and a closed database never comes back.
            try await setRecurringValidator(["lastRunAt": ["$type": "string"] as Document], on: db)
            clock.set(seconds(60))
            try #require(
                await eventually(within: .seconds(30), "two failed passes were logged") {
                    served.logs.entries(.error, containing: "recurring scheduler pass failed").count >= 2
                })
            let failures = served.logs.entries(.error, containing: "recurring scheduler pass failed")
            #expect(failures.allSatisfy { $0.message.contains("trying again in") })
            #expect(failures.allSatisfy { $0.message.contains("RecordingJob everyMinute") })
            #expect(runs(token).isEmpty)
            #expect(try await lastRunAt(schedule.key, on: db) == t0)

            try await setRecurringValidator([:], on: db)
            try #require(
                await eventually(within: .seconds(30), "the tick ran once the server accepted the claim") {
                    runs(token).count == 1
                })
            #expect(try await lastRunAt(schedule.key, on: db) == seconds(60))
            try await served.app.asyncShutdown()
        }
    }
}

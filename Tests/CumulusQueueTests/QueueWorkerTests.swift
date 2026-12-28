import CumulusCore
import CumulusData
import CumulusTesting
import Foundation
import MongoKitten
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusQueue

// ADR 0040 §4 and §7 against a real server: the worker `App serve` starts,
// its concurrency limit and polling, the lease's heartbeat, recovery of a
// dead worker's claim, and the shutdown that releases what is still
// running. Every case serves real apps on ephemeral ports against its own
// scratch database (`withServingApps`, QueueTestSupport.swift), with short
// real durations for the sleeps and a `TestClock` for stored instants.
// Every wait is an `eventually`; a case asserting that nothing happened
// first waits for the worker to have claimed at least twice more.

private func seconds(_ n: Double) -> Date {
    t0.addingTimeInterval(n)
}

/// The one stored job, decoded.
private func storedJob(_ db: Database) async throws -> JobRecord? {
    try await JobRecord.first(on: db)
}

/// The URL of `path` on the port `served` bound.
private func url(_ served: ServingApp, _ path: String) throws -> URI {
    let port = try #require(served.port, "the app has not bound a port")
    return URI(string: "http://127.0.0.1:\(port)\(path)")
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

@Suite(
    "Queue worker",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct QueueWorkerTests {
    // MARK: Which commands run the worker

    @Test("a running serve performs an enqueued job without the test calling perform")
    func workerRunsEnqueuedJob() async throws {
        try await withServingApps(jobs: [RecordingJob.self], configure: { $0.get("plain") { _ in "ok" } }) {
            apps, db in
            let served = apps[0]
            try await served.app.startup()
            #expect(served.worker != nil)

            let token = newToken()
            try await served.app.cumulus.queue.enqueue(RecordingJob(token: token))
            try await eventually("the job ran") { runs(token).count == 1 }
            try await eventually("the job was deleted") { try await JobRecord.count(on: db) == 0 }
            #expect(runs(token).count == 1)

            let response = try await served.app.client.get(url(served, "/plain"))
            #expect(response.status == .ok)
        }
    }

    @Test("a bare App, whose default command is serve, runs the worker")
    func defaultCommandStartsWorker() async throws {
        try await withServingApps(arguments: ["App"], jobs: [RecordingJob.self]) { apps, db in
            let served = apps[0]
            try await served.app.startup()
            #expect(served.worker != nil)

            let token = newToken()
            try await served.app.cumulus.queue.enqueue(RecordingJob(token: token))
            try await eventually("the job ran") { runs(token).count == 1 }
            try await eventually("the job was deleted") { try await JobRecord.count(on: db) == 0 }
        }
    }

    @Test(
        "db prepare, db seed, routes and assets build start no worker",
        arguments: [
            ["App", "db", "prepare"], ["App", "db", "seed"], ["App", "routes"], ["App", "assets", "build"],
        ]
    )
    func nonServeCommandsStartNoWorker(arguments: [String]) async throws {
        let root = try assetRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try await withServingApps(
            arguments: arguments, jobs: [RecordingJob.self],
            configure: { app in
                if arguments.contains("assets") {
                    app.directory = DirectoryConfiguration(workingDirectory: root.path + "/")
                    app.cumulus.assets.configure()
                }
            }
        ) { apps, db in
            let app = apps[0].app
            try await app.cumulus.queue.enqueue(RecordingJob(token: newToken()))
            try await app.startup()
            #expect(app.cumulus.queue.worker == nil)
            let job = try #require(try await storedJob(db))
            #expect(job.state == .ready)
            #expect(job.attempts == 0)
        }
    }

    @Test("an application booted for tests starts no worker")
    func testBootedAppStartsNoWorker() async throws {
        try await withQueue(jobs: [RecordingJob.self]) { app, db async throws in
            app.get("plain") { _ in "ok" }
            try await app.cumulus.queue.enqueue(RecordingJob(token: newToken()))
            try await app.testing().test(.GET, "plain") { response in
                #expect(response.status == .ok)
            }
            try await app.testing(method: .running(port: 0)).test(.GET, "plain") { response in
                #expect(response.status == .ok)
            }
            #expect(app.cumulus.queue.worker == nil)
            let job = try #require(try await storedJob(db))
            #expect(job.state == .ready)
            #expect(job.attempts == 0)
        }
    }

    // MARK: Concurrency and polling

    @Test("with concurrency N no more than N jobs are in perform at once")
    func workerHonoursConcurrency() async throws {
        try await withServingApps(jobs: [GatedJob.self], configure: { $0.cumulus.queue.concurrency = 2 }) {
            apps, db in
            let served = apps[0]
            let token = newToken()
            for _ in 0..<6 {
                try await served.app.cumulus.queue.enqueue(GatedJob(token: token))
            }
            try await served.app.startup()
            let worker = try #require(served.worker)

            try await eventually("two jobs are in flight") { gate(token).inFlight == 2 }
            let claimed = try await JobRecord.all(on: db).filter { $0.state == .running }
            #expect(claimed.count == 2)
            // A heartbeat landing proves time passed with the worker full.
            let leases = Dictionary(uniqueKeysWithValues: claimed.map { ($0.id, $0.availableAt) })
            try await eventually("a heartbeat renewed a lease") {
                try await JobRecord.all(on: db).contains {
                    $0.state == .running && leases[$0.id] != $0.availableAt
                }
            }
            let states = try await JobRecord.all(on: db).map(\.state)
            #expect(states.filter { $0 == .running }.count == 2)
            #expect(states.filter { $0 == .ready }.count == 4)
            #expect(worker.claimsIssued == 2)

            for next in 3...6 {
                openGate(token)
                try await eventually("job \(next) started") { gate(token).started == next }
            }
            openGateForAll(token)
            try await eventually("all six ran") { runs(token).count == 6 }
            try await eventually("all six were deleted") { try await JobRecord.count(on: db) == 0 }
            #expect(gate(token).maxInFlight == 2)
        }
    }

    @Test("an idle worker issues no more than one claim per pollInterval")
    func idleWorkerClaimsOncePerPollInterval() async throws {
        try await withServingApps(
            jobs: [RecordingJob.self],
            configure: {
                $0.cumulus.queue.pollInterval = .milliseconds(200)
                $0.cumulus.queue.concurrency = 3
            }
        ) { apps, _ in
            let served = apps[0]
            let start = ContinuousClock.now
            try await served.app.startup()
            let worker = try #require(served.worker)
            // Waiting for the count, not sleeping: the lower bound no longer
            // depends on scheduling. A worker that stops polling never gets
            // here.
            try await eventually("the idle worker claimed three times") { worker.claimsIssued >= 3 }
            // The count before the clock: time read after the count can only
            // be longer, so the bound holds under any load.
            let claims = worker.claimsIssued
            let elapsed = start.duration(to: .now)
            // A sleep never returns early, so claim k+1 starts at least k
            // intervals after the first.
            #expect(claims <= Int(elapsed / .milliseconds(200)) + 1, "\(claims) claims in \(elapsed)")
        }
    }

    @Test("an enqueue wakes an idle worker, which does not wait for pollInterval and does not spin")
    func enqueueWakesIdleWorker() async throws {
        try await withServingApps(
            jobs: [RecordingJob.self], configure: { $0.cumulus.queue.pollInterval = .seconds(600) }
        ) { apps, _ in
            let served = apps[0]
            try await served.app.startup()
            let worker = try #require(served.worker)
            try await eventually("the first claim found nothing") { worker.claimsReturned == 1 }

            // `eventually` gives up long before the poll interval passes.
            for _ in 0..<5 {
                let token = newToken()
                try await served.app.cumulus.queue.enqueue(RecordingJob(token: token))
                try await eventually("the job ran") { runs(token).count == 1 }
            }
            #expect(worker.wakes == 5)
            // Each wake costs the claim that takes the job, the claim that
            // finds no other, and at most one for a wake that came while a
            // claim was in flight.
            #expect(worker.claimsIssued <= 1 + 5 * 3)
        }
    }

    @Test("a poll that ends by itself leaves the worker polling at the interval, and still wakeable")
    func workerIsWakeableAfterPolling() async throws {
        try await withServingApps(
            jobs: [RecordingJob.self], configure: { $0.cumulus.queue.pollInterval = .milliseconds(200) }
        ) { apps, _ in
            let served = apps[0]
            let start = ContinuousClock.now
            try await served.app.startup()
            let worker = try #require(served.worker)
            try await eventually("the worker polled twice") { worker.claimsIssued >= 3 }
            let token = newToken()
            try await served.app.cumulus.queue.enqueue(RecordingJob(token: token))
            try await eventually("the job ran") { runs(token).count == 1 }
            let base = worker.claimsIssued
            try await eventually("the worker polled twice more") { worker.claimsIssued >= base + 2 }
            let claims = worker.claimsIssued
            let elapsed = start.duration(to: .now)
            // One per interval, the first, and at most three for the wake.
            #expect(claims <= Int(elapsed / .milliseconds(200)) + 4, "\(claims) claims in \(elapsed)")
        }
    }

    @Test("a job enqueued for later does not wake the worker")
    func laterJobDoesNotWake() async throws {
        try await withServingApps(
            jobs: [RecordingJob.self], configure: { $0.cumulus.queue.pollInterval = .seconds(600) }
        ) { apps, _ in
            let served = apps[0]
            try await served.app.startup()
            let worker = try #require(served.worker)
            let queue = served.app.cumulus.queue
            try await queue.enqueue(RecordingJob(token: newToken()), at: Date().addingTimeInterval(3600))
            #expect(worker.wakes == 0)
            try await queue.enqueue(RecordingJob(token: newToken()), at: Date().addingTimeInterval(-3600))
            #expect(worker.wakes == 1)
        }
    }

    // MARK: Leases

    @Test("a running job's lease is renewed, so a job outliving 60 s is not handed to a second worker")
    func longJobIsNotStolen() async throws {
        let clock = TestClock()
        try await withServingApps(2, jobs: [GatedJob.self], configure: { $0.cumulus.queue.clock = clock.now })
        {
            apps, db in
            let (first, second) = (apps[0], apps[1])
            let token = newToken()
            try await first.app.cumulus.queue.enqueue(GatedJob(token: token))
            try await first.app.startup()
            try await eventually("the first worker started the job") { gate(token).started == 1 }
            #expect(try await storedJob(db)?.availableAt == seconds(60))

            clock.set(seconds(59))
            try await eventually("a heartbeat renewed the lease from t0 + 59") {
                try await storedJob(db)?.availableAt == seconds(119)
            }
            try await second.app.startup()
            let secondWorker = try #require(second.worker)
            clock.set(seconds(100))
            let base = secondWorker.claimsIssued
            try await eventually("the second worker claimed twice more") {
                secondWorker.claimsIssued >= base + 2
            }
            #expect(gate(token).started == 1)

            openGateForAll(token)
            try await eventually("the job ran") { runs(token).count == 1 }
            try await eventually("the job was deleted") { try await JobRecord.count(on: db) == 0 }
            #expect(runs(token).count == 1)
            #expect(gate(token).started == 1)
        }
    }

    @Test(
        "a claim abandoned by a dead worker is claimed again once its lease expires, with its attempt counted"
    )
    func staleClaimIsRecovered() async throws {
        let clock = TestClock()
        clock.set(seconds(59))
        try await withServingApps(
            jobs: [RecordingJob.self], configure: { $0.cumulus.queue.clock = clock.now }
        ) {
            apps, db in
            let served = apps[0]
            let token = newToken()
            try await served.app.cumulus.queue.enqueue(RecordingJob(token: token), availableAt: t0, on: db)
            // The dead worker: claims at t0 and never writes again.
            _ = try #require(try await JobStore(db: db).claim(at: t0))

            try await served.app.startup()
            let worker = try #require(served.worker)
            let base = worker.claimsIssued
            try await eventually("the worker claimed twice more") { worker.claimsIssued >= base + 2 }
            #expect(runs(token).isEmpty)

            clock.set(seconds(60))
            try await eventually("the job ran again") { runs(token).count == 1 }
            #expect(runs(token) == [Run(attempt: 2, now: seconds(60), jobsCounted: 1)])
            try await eventually("the job was deleted") { try await JobRecord.count(on: db) == 0 }
        }
    }

    @Test("a job that succeeds is logged once at info with its id, name, attempt and duration")
    func succeededJobIsLoggedAtInfo() async throws {
        try await withServingApps(jobs: [GatedJob.self]) { apps, db in
            let served = apps[0]
            let token = newToken()
            try await served.app.cumulus.queue.enqueue(GatedJob(token: token))
            let id = try #require(try await JobRecord.all(on: db).first).id
            try await served.app.startup()
            try await eventually("the job started") { gate(token).started == 1 }
            try await Task.sleep(for: .milliseconds(50))
            openGateForAll(token)

            func succeeded() -> [QueueLogs.Entry] {
                served.logs.entries(.info, containing: "job succeeded in")
            }
            try await eventually("the success line was logged") { succeeded().count == 1 }
            let entry = try #require(succeeded().first)
            #expect(entry.metadata["job.name"] == "GatedJob")
            #expect(entry.metadata["job.id"] == id.hexString)
            #expect(entry.metadata["job.attempt"] == "1")

            let prefix = "job succeeded in "
            let suffix = " ms"
            #expect(entry.message.hasPrefix(prefix) && entry.message.hasSuffix(suffix))
            let number = String(entry.message.dropFirst(prefix.count).dropLast(suffix.count))
            let parts = number.split(separator: ".", omittingEmptySubsequences: false)
            #expect(parts.count == 2 && parts[1].count == 1 && number.allSatisfy { $0.isNumber || $0 == "." })
            // Only a lower bound: a sleep never returns early, however loaded the machine is.
            #expect((Double(number) ?? 0) >= 50.0)

            try await eventually("the job was deleted") { try await JobRecord.count(on: db) == 0 }
            #expect(succeeded().count == 1)
        }
    }

    @Test("a heartbeat that matches nothing warns once, naming the job, and lets it finish")
    func lostLeaseIsWarnedAndJobFinishes() async throws {
        try await withServingApps(jobs: [GatedJob.self]) { apps, db in
            let served = apps[0]
            let token = newToken()
            try await served.app.cumulus.queue.enqueue(GatedJob(token: token))
            try await served.app.startup()
            let worker = try #require(served.worker)
            try await eventually("the job started") { gate(token).started == 1 }

            // Another worker took the job.
            let id = try #require(try await storedJob(db)).id
            let other = ObjectID()
            try await db.mongo[JobRecord.collection].updateOne(
                where: ["_id": id], to: ["$set": ["claim": other] as Document])

            func lostLease() -> [QueueLogs.Entry] {
                served.logs.entries(.warning, containing: "lost its lease").filter {
                    $0.message.contains("GatedJob") && $0.message.contains(id.hexString)
                }
            }
            try await eventually("the heartbeat warned") { lostLease().count == 1 }
            // Twenty polls of 20 ms span several 50 ms heartbeat intervals.
            let base = worker.claimsIssued
            try await eventually("the worker kept polling") { worker.claimsIssued >= base + 20 }
            #expect(lostLease().count == 1)

            openGateForAll(token)
            try await eventually("the job ran to its end") { runs(token).count == 1 }
            try await eventually("its outcome write matched nothing") {
                !served.logs.entries(.warning, containing: "superseded").isEmpty
            }
            #expect(served.logs.entries(.info, containing: "job succeeded").isEmpty)
            let job = try #require(try await storedJob(db))
            #expect(job.claim == other)
            #expect(job.state == .running)
        }
    }

    // MARK: Shutdown

    @Test("shutdown releases running jobs' claims, uncounted, before they return; none is left running")
    func shutdownLeavesNoOrphanedClaim() async throws {
        let clock = TestClock()
        try await withServingApps(
            jobs: [GatedJob.self, RecordingJob.self],
            configure: {
                $0.cumulus.queue.clock = clock.now
                $0.cumulus.queue.concurrency = 2
            }
        ) { apps, db in
            let served = apps[0]
            let (cooperative, stubborn, unclaimed) = (newToken(), newToken(), newToken())
            let queue = served.app.cumulus.queue
            try await queue.enqueue(GatedJob(token: cooperative), availableAt: t0, on: db)
            try await queue.enqueue(GatedJob(token: stubborn, stubborn: true), availableAt: t0, on: db)
            try await queue.enqueue(RecordingJob(token: unclaimed), availableAt: seconds(1), on: db)
            try await served.app.startup()
            try await eventually("both gated jobs are in flight") {
                gate(cooperative).inFlight == 1 && gate(stubborn).inFlight == 1
            }

            clock.set(seconds(5))
            let shutdown = Task { try await served.app.asyncShutdown() }
            try await eventually("no job is running") {
                try await JobRecord.all(on: db).allSatisfy { $0.state != .running }
            }
            let raw = try await db.mongo[JobRecord.collection].find().drain()
            #expect(raw.count == 3)
            for document in raw {
                #expect(document["state"] as? String == "ready")
                #expect(document["attempts"] as? Int == 0)
                #expect(document.keys.contains("claim") == false)
            }
            let released = raw.filter { ($0["name"] as? String) == "GatedJob" }
            #expect(released.count == 2)
            #expect(released.allSatisfy { $0["availableAt"] as? Date == seconds(5) })
            // The release landed while the stubborn job is still in perform.
            #expect(gate(stubborn).inFlight == 1)

            openGateForAll(stubborn)
            try await shutdown.value
            let after = try await JobRecord.all(on: db)
            #expect(after.count == 3)
            #expect(after.allSatisfy { $0.state == .ready && $0.attempts == 0 && $0.claim == nil })
            #expect(runs(cooperative).isEmpty)
            #expect(
                served.logs.entries(.info, containing: "job succeeded").allSatisfy {
                    $0.metadata["job.name"] != "GatedJob"
                })
            #expect(runs(unclaimed).isEmpty)
        }
    }

    @Test("shutdown lets a running job that finishes within the grace record its outcome")
    func shutdownLetsRunningJobFinish() async throws {
        try await withServingApps(
            jobs: [GatedJob.self],
            configure: {
                $0.cumulus.queue.timings = WorkerTimings(
                    heartbeatInterval: .milliseconds(50), shutdownGrace: .seconds(60))
            }
        ) { apps, db in
            let served = apps[0]
            let token = newToken()
            try await served.app.cumulus.queue.enqueue(GatedJob(token: token))
            try await served.app.startup()
            let worker = try #require(served.worker)
            try await eventually("the job started") { gate(token).started == 1 }

            let shutdown = Task { try await served.app.asyncShutdown() }
            // The worker has stopped claiming: five poll intervals without a
            // claim.
            try await eventually("the worker stopped claiming") {
                let before = worker.claimsIssued
                try await Task.sleep(for: .milliseconds(100))
                return worker.claimsIssued == before
            }
            openGateForAll(token)
            let opened = ContinuousClock.now
            try await shutdown.value
            // Shutdown returned because the job finished, not because the 60 s
            // grace ran out; 30 s of slack says so under any load.
            #expect(opened.duration(to: .now) < .seconds(30))
            #expect(served.logs.entries(.error, containing: "did not stop within").isEmpty)
            #expect(runs(token).count == 1)
            #expect(try await JobRecord.count(on: db) == 0)
        }
    }

    @Test("the runner takes its claim back when perform returns, before the heartbeat has stopped")
    func claimIsTakenBackBeforeTheHeartbeatStops() async throws {
        try await withQueue(jobs: [GatedJob.self]) { app, db in
            let token = newToken()
            try await app.cumulus.queue.enqueue(GatedJob(token: token), availableAt: t0, on: db)
            let runner = JobRunner(application: app, db: db)
            let record = try #require(try await runner.store.claim(at: t0))

            let clock = HoldingClock()
            clock.hold()
            defer { clock.letGo() }
            let taken = Mutex(false)
            let supervision = JobSupervision(
                heartbeatInterval: .milliseconds(1), clock: clock.now,
                stillHeld: {
                    taken.withLock { $0 = true }
                    return true
                })
            let run = Task { try await runner.run(record, claimedAt: t0, supervision: supervision) }
            try await eventually("a renewal is in progress") { clock.held }
            #expect(taken.withLock { $0 } == false)

            openGateForAll(token)
            try await eventually("the claim was taken back while the renewal is in progress") {
                taken.withLock { $0 }
            }
            // The outcome waits for the heartbeat, so a renewal cannot race it.
            #expect(try await JobRecord.count(on: db) == 1)

            clock.letGo()
            #expect(try await run.value == .succeeded)
            #expect(try await JobRecord.count(on: db) == 0)
        }
    }

    @Test("a job that finished before the grace ended is not released while its heartbeat stops")
    func finishedJobIsNotReleasedWhileItsHeartbeatStops() async throws {
        let clock = HoldingClock()
        try await withServingApps(
            jobs: [GatedJob.self],
            configure: {
                $0.cumulus.queue.clock = clock.now
                // One slot: while the job runs, only its heartbeat reads the clock.
                $0.cumulus.queue.concurrency = 1
                $0.cumulus.queue.timings = WorkerTimings(
                    heartbeatInterval: .milliseconds(50), shutdownGrace: .milliseconds(200),
                    shutdownMargin: .seconds(30))
            }
        ) { apps, db in
            let served = apps[0]
            let token = newToken()
            defer { clock.letGo() }
            try await served.app.cumulus.queue.enqueue(GatedJob(token: token), availableAt: t0, on: db)
            try await served.app.startup()
            try await eventually("the job started") { gate(token).started == 1 }
            clock.hold()
            try await eventually("a renewal is in progress") { clock.held }
            openGateForAll(token)
            try await eventually("the job finished") { runs(token).count == 1 }

            // The worker reads the clock once more when the grace ends.
            let readings = clock.readings
            let shutdown = Task { try await served.app.asyncShutdown() }
            try await eventually("the grace ended") { clock.readings > readings }
            clock.letGo()
            try await shutdown.value

            #expect(served.logs.entries(.warning, containing: "still running at shutdown").isEmpty)
            #expect(served.logs.entries(.error, containing: "did not stop within").isEmpty)
            #expect(served.logs.entries(.info, containing: "job succeeded").count == 1)
            #expect(runs(token).count == 1)
            #expect(try await JobRecord.count(on: db) == 0)
        }
    }

    @Test("a released job that finishes late leaves another worker's claim on it alone")
    func lateFinishLeavesAnotherWorkersClaimAlone() async throws {
        let clock = TestClock()
        try await withServingApps(
            jobs: [GatedJob.self],
            configure: {
                $0.cumulus.queue.clock = clock.now
                $0.cumulus.queue.timings = WorkerTimings(
                    heartbeatInterval: .milliseconds(50), shutdownGrace: .milliseconds(200),
                    shutdownMargin: .seconds(30))
            }
        ) { apps, db in
            let served = apps[0]
            let token = newToken()
            defer { openGateForAll(token) }
            try await served.app.cumulus.queue.enqueue(
                GatedJob(token: token, stubborn: true), availableAt: t0, on: db)
            try await served.app.startup()
            try await eventually("the job started") { gate(token).started == 1 }

            let shutdown = Task { try await served.app.asyncShutdown() }
            try await eventually("the job was released") { try await storedJob(db)?.state == .ready }
            // The other worker claims it while it is still in `perform` here.
            let claimed = try #require(try await JobStore(db: db).claim(at: t0))
            #expect(gate(token).inFlight == 1)

            openGateForAll(token)
            try await shutdown.value
            #expect(runs(token).count == 1)
            let stored = try #require(try await storedJob(db))
            #expect(stored.state == .running)
            #expect(stored.claim == claimed.claim)
            #expect(stored.attempts == claimed.attempts)
            #expect(stored.availableAt == claimed.availableAt)
        }
    }

    @Test("stop gives up on a job that ignores cancellation, after the grace and the margin")
    func stopGivesUpOnAJobThatNeverReturns() async throws {
        try await withServingApps(
            jobs: [GatedJob.self],
            configure: {
                $0.cumulus.queue.timings = WorkerTimings(
                    heartbeatInterval: .milliseconds(50), shutdownGrace: .milliseconds(200),
                    // A margin of seconds, not 600 ms (#583): the release is
                    // written after the grace, and `asyncShutdown` closes the
                    // pool once `stop()` gives up, so a release still in
                    // flight then fails. Under load 600 ms was not enough.
                    shutdownMargin: .milliseconds(2800), schedulerSlice: .milliseconds(10))
            }
        ) { apps, db in
            let served = apps[0]
            let token = newToken()
            try await served.app.cumulus.queue.enqueue(GatedJob(token: token, stubborn: true))
            try await served.app.startup()
            try await eventually("the job is in flight") { gate(token).inFlight == 1 }

            let start = ContinuousClock.now
            let done = Mutex(false)
            let shutdown = Task {
                defer { done.withLock { $0 = true } }
                try await served.app.asyncShutdown()
            }
            // An unbounded `stop()` is a recorded issue here, not a hung run.
            let returned = try await eventually(
                within: .seconds(60), "shutdown returned with the job still running"
            ) {
                done.withLock { $0 }
            }
            let elapsed = start.duration(to: .now)
            let jobStillRunning = gate(token).inFlight == 1
            if !returned { openGateForAll(token) }
            try await shutdown.value
            #expect(jobStillRunning, "shutdown returned only after the job did")
            #expect(elapsed >= .milliseconds(3000))
            #expect(served.logs.entries(.error, containing: "the worker did not stop within").count == 1)

            // The loop writes the release after the grace; `stop()` gives up
            // at grace + margin whether or not MongoDB has acknowledged it
            // (its documented limit), and `asyncShutdown` then closes the
            // pool. So the loop logs one of two lines, maybe after `stop()`
            // returned (#583): the release acknowledged, or the release
            // failed on the closed pool, the documented loss. Wait for
            // whichever it logs, with the job still held by the gate.
            let releasedLine = "released to run again without using an attempt"
            let failedLine = "still running at shutdown: cancelled, but releasing it failed"
            try #require(
                await eventually(
                    within: .seconds(60), "the loop logged the stubborn job's release or its failure"
                ) {
                    !served.logs.entries(.warning, containing: releasedLine).isEmpty
                        || !served.logs.entries(.error, containing: failedLine).isEmpty
                })
            #expect(gate(token).inFlight == 1)

            let raw = try await db.mongo[JobRecord.collection].find().drain()
            #expect(raw.count == 1)
            let state = raw.first?["state"] as? String
            let attempts = raw.first?["attempts"] as? Int
            let claimed = raw.first?.keys.contains("claim")
            if !served.logs.entries(.warning, containing: releasedLine).isEmpty {
                // Acknowledged: back in the queue, uncounted, unclaimed.
                #expect(state == "ready")
                #expect(attempts == 0)
                #expect(claimed == false)
            } else {
                // The documented loss. A release whose reply was lost to the
                // close may still have been applied, so the record is either
                // still held (it comes back when its lease expires, with this
                // attempt counted) or fully released, never in between.
                // "shutdown releases running jobs' claims, uncounted, before
                // they return" pins the release itself.
                let held = state == "running" && attempts == 1 && claimed == true
                let released = state == "ready" && attempts == 0 && claimed == false
                #expect(
                    held || released,
                    "state \(state ?? "nil"), attempts \(attempts ?? -1), claim \(claimed ?? false)")
            }

            openGateForAll(token)
            try await eventually("the job returned") { gate(token).inFlight == 0 }
        }
    }

    @Test("stop is bounded when the connection drops while the worker drains a backlog")
    func stopIsBoundedWhenTheConnectionDropsMidDrain() async throws {
        var hits = 0
        for _ in 0..<40 {
            try await withServingApps(
                jobs: [RecordingJob.self],
                configure: {
                    $0.cumulus.queue.timings = WorkerTimings(
                        heartbeatInterval: .milliseconds(50), shutdownGrace: .milliseconds(200),
                        shutdownMargin: .milliseconds(500), schedulerSlice: .milliseconds(10))
                }
            ) { apps, db in
                let served = apps[0]
                let token = newToken()
                for _ in 0..<300 {
                    try await served.app.cumulus.queue.enqueue(RecordingJob(token: token), on: db)
                }
                try await served.app.startup()
                try await eventually("five jobs ran") { runs(token).count >= 5 }
                try await #require(served.app.cumulus.database.current).close()
                try await served.app.asyncShutdown()
                if !served.logs.entries(.error, containing: "the worker did not stop within").isEmpty {
                    hits += 1
                }
            }
            if hits > 0 { break }
        }
        #expect(hits >= 1, "no round caught a call in flight at close()")
    }

    // MARK: The job's context

    @Test("perform gets a working database, the claim instant, and a queue that can enqueue")
    func jobCanEnqueue() async throws {
        let clock = TestClock()
        try await withServingApps(
            jobs: [EnqueuingJob.self, RecordingJob.self], configure: { $0.cumulus.queue.clock = clock.now }
        ) { apps, db in
            let served = apps[0]
            let (token, childToken) = (newToken(), newToken())
            try await served.app.cumulus.queue.enqueue(EnqueuingJob(token: token, childToken: childToken))
            // Public `enqueue` stamps with the queue's clock, not the wall clock.
            let parent = try #require(try await storedJob(db))
            #expect(parent.enqueuedAt == t0)
            #expect(parent.availableAt == t0)
            try await served.app.startup()

            try await eventually("the enqueued child ran") { runs(childToken).count == 1 }
            #expect(runs(token) == [Run(attempt: 1, now: t0, jobsCounted: 1)])
            #expect(runs(childToken).map(\.now) == [t0])
            try await eventually("both were deleted") { try await JobRecord.count(on: db) == 0 }
        }
    }

    @Test("perform's now is the instant the claim was made at, though the clock has moved on since")
    func nowIsTheClaimInstantNotALaterReading() async throws {
        let clock = SteppingClock()
        try await withServingApps(
            jobs: [GatedJob.self],
            configure: {
                $0.cumulus.queue.clock = clock.now
                // No heartbeat during the case: the stored lease stays the claim's own write.
                $0.cumulus.queue.timings = WorkerTimings(
                    heartbeatInterval: .seconds(60), shutdownGrace: .milliseconds(200))
            }
        ) { apps, db in
            let served = apps[0]
            let token = newToken()
            try await served.app.cumulus.queue.enqueue(GatedJob(token: token))
            try await served.app.startup()
            try await eventually("the job started") { gate(token).started == 1 }

            let held = try #require(try await storedJob(db))
            #expect(held.state == .running)
            let claimedAt = try #require(held.availableAt).addingTimeInterval(-JobStore.lease)
            #expect(claimedAt > held.enqueuedAt)

            openGateForAll(token)
            try await eventually("the job ran") { runs(token).count == 1 }
            #expect(runs(token) == [Run(attempt: 1, now: claimedAt, jobsCounted: 1)])
        }
    }

    // MARK: Failures

    @Test(
        "a claimed document that is not a job record is parked and logged, and the worker claims again at once"
    )
    func undecodableRecordIsParkedAndWorkerCarriesOn() async throws {
        let clock = TestClock()
        clock.set(seconds(10))
        try await withServingApps(
            jobs: [RecordingJob.self],
            configure: {
                $0.cumulus.queue.clock = clock.now
                $0.cumulus.queue.concurrency = 1
                // Longer than every wait below: a worker that slept after the
                // bad document would not reach the next job in time.
                $0.cumulus.queue.pollInterval = .seconds(60)
            }
        ) { apps, db in
            let served = apps[0]
            // No `name`: claimable by the filter, but not a `JobRecord`.
            let badID = ObjectID()
            let bad: Document = [
                "_id": badID, "payload": [:] as Document, "state": "ready", "availableAt": t0,
                "attempts": 0, "enqueuedAt": t0,
            ]
            try await db.mongo[JobRecord.collection].insert(bad)
            let next = newToken()
            try await served.app.cumulus.queue.enqueue(
                RecordingJob(token: next), availableAt: seconds(1), on: db)
            try await served.app.startup()
            let worker = try #require(served.worker)

            // Stop at the first timeout: the waits below would each time out too.
            let ran = try await eventually("the next job ran") { runs(next).count == 1 }
            guard ran else { return }
            try await eventually("the next job was deleted") { try await JobRecord.count(on: db) == 1 }
            // The bad document, the next job, and the claim that found nothing.
            try await eventually("the worker went idle") { worker.claimsIssued == 3 }

            let raw = try #require(try await db.mongo[JobRecord.collection].findOne(["_id": badID]))
            #expect(raw["state"] as? String == "failed")
            #expect(raw["failedAt"] as? Date == seconds(10))
            #expect(raw.keys.contains("availableAt") == false)
            #expect(raw.keys.contains("claim") == false)
            #expect(raw["attempts"] as? Int == 1)
            #expect((raw["lastError"] as? String)?.contains("stored job does not decode") == true)

            let errors = served.logs.entries.filter { $0.level == .error }
            #expect(errors.count == 1)
            #expect(errors.first?.metadata["job.id"] == badID.hexString)
            #expect(errors.first?.message.contains("job failed: stored job does not decode") == true)
            #expect(served.logs.entries(.error, containing: "job claim failed").isEmpty)
            #expect(served.logs.entries(.warning, containing: "superseded").isEmpty)
        }
    }

    @Test("a throwing job is logged at error with its id, name and attempt, and the worker carries on")
    func throwingJobIsLoggedAndWorkerCarriesOn() async throws {
        let clock = TestClock()
        clock.set(seconds(10))
        try await withServingApps(
            jobs: [FailingJob.self, RecordingJob.self],
            configure: {
                $0.cumulus.queue.clock = clock.now
                $0.cumulus.queue.concurrency = 1
            }
        ) { apps, db in
            let served = apps[0]
            let (failing, next) = (newToken(), newToken())
            let queue = served.app.cumulus.queue
            try await queue.enqueue(FailingJob(token: failing), availableAt: t0, on: db)
            try await queue.enqueue(RecordingJob(token: next), availableAt: seconds(1), on: db)
            let failingID = try #require(try await JobRecord.all(on: db).first { $0.name == "FailingJob" }).id
            try await served.app.startup()

            try await eventually("the next job ran") { runs(next).count == 1 }
            try await eventually("the next job's success line was logged") {
                served.logs.entries(.info, containing: "job succeeded in").filter {
                    $0.metadata["job.name"] == "RecordingJob"
                }.count == 1
            }
            #expect(
                served.logs.entries(.info, containing: "job succeeded").allSatisfy {
                    $0.metadata["job.name"] != "FailingJob"
                })
            let errors = served.logs.entries.filter {
                $0.level == .error && $0.metadata["job.name"] == "FailingJob"
            }
            #expect(errors.count == 1)
            #expect(errors.first?.metadata["job.id"] == failingID.hexString)
            #expect(errors.first?.metadata["job.attempt"] == "1")
            #expect(errors.first?.message.contains("boom \(failing)") == true)

            let job = try #require(try await JobRecord.all(on: db).first { $0.id == failingID })
            #expect(job.state == .ready)
            #expect(job.lastError?.contains("boom \(failing)") == true)
        }
    }

    @Test(
        "with MongoDB unreachable the worker logs each failed claim and keeps polling; serve keeps answering")
    func unreachableDatabaseIsLoggedAndPollingContinues() async throws {
        try await withServingApps(
            jobs: [RecordingJob.self],
            configure: { app in
                app.get("plain") { _ in "ok" }
                // The generated HealthController's body.
                app.get("up") { request async -> Response in
                    do {
                        try await request.db.ping()
                        return Response(status: .ok, body: .init(string: "ok"))
                    } catch {
                        return Response(status: .serviceUnavailable, body: .init(string: "unavailable"))
                    }
                }
                app.cumulus.queue.pollInterval = .milliseconds(500)
            }
        ) { apps, _ in
            let served = apps[0]
            try await served.app.startup()
            let worker = try #require(served.worker)
            #expect(try await served.app.client.get(url(served, "/up")).status == .ok)

            // Close between two claims: a claim in flight at `close()` is
            // failed by the driver only after its 30 s query timeout, and the
            // next one is about 500 ms away.
            let seen = worker.claimsIssued
            try await eventually("a claim returned") {
                worker.claimsReturned > seen && worker.claimsReturned == worker.claimsIssued
            }
            try await #require(served.app.cumulus.database.current).close()
            // 45 s: if a claim is in flight at `close()` after all, the driver
            // fails it after 30 s, and this must pass then too.
            try await eventually(within: .seconds(45), "three failed claims were logged") {
                served.logs.entries(.error, containing: "job claim failed").count >= 3
            }
            let base = worker.claimsIssued
            try await eventually("the worker kept claiming") { worker.claimsIssued > base }
            #expect(try await served.app.client.get(url(served, "/plain")).status == .ok)
            #expect(try await served.app.client.get(url(served, "/up")).status == .serviceUnavailable)
        }
    }
}

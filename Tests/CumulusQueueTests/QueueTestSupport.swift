import ConsoleKit
import CumulusData
import CumulusQueue
import CumulusTesting
import Foundation
import MongoKitten
import Synchronization
import Testing
import Vapor
import VaporTesting

#if canImport(Darwin)
    import Darwin
#endif

// Shared by the Mongo-backed queue cases.
//
// Isolation: the claim takes the oldest claimable job in the whole
// collection, so two cases sharing `cumulus_jobs` would steal each other's
// jobs while Swift Testing runs them in parallel. Every case therefore gets
// its own database, `cumulus_test_queue_<12 hex>`, dropped when the case
// ends. A test process killed mid-case leaves its database behind; they are
// all named `cumulus_test_queue_*` and safe to drop by hand.

extension Tag {
    /// The volume suite (`QueueSoakTests`), run by `bin/check`'s own soak
    /// step with `CUMULUS_QUEUE_SOAK=1` and skipped elsewhere (#305).
    @Tag static var soak: Self
}

/// A whole-second instant every case measures from, so stored instants
/// reload equal and nothing sleeps.
let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// `TestDatabase.url` with its database replaced by a fresh scratch name.
func scratchDatabaseURL() throws -> String {
    var components = try #require(
        URLComponents(string: TestDatabase.url),
        "CUMULUS_TEST_MONGO_URL is not a single-host URL; cannot derive a scratch database")
    let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)
    components.path = "/cumulus_test_queue_\(suffix)"
    return try #require(components.string)
}

/// Runs `body` with an app connected to a scratch database, `jobs`
/// registered and `recurring` scheduled (when not empty), then drops the
/// database — on the failure path too.
func withQueue(
    jobs: [any Job.Type], recurring: [Recurring] = [], _ body: (Application, Database) async throws -> Void
) async throws {
    let url = try scratchDatabaseURL()
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: url)
        app.cumulus.queue.jobs = jobs
        if !recurring.isEmpty {
            app.cumulus.queue.recurring = recurring
        }
        do {
            try await body(app, db)
        } catch {
            try? await db.mongo.drop()
            throw error
        }
        try await db.mongo.drop()
    }
}

// MARK: Serving apps

/// One app the serving helper made, with the log lines it recorded.
struct ServingApp {
    let app: Application
    let logs: QueueLogs

    /// The worker `serve` started; `nil` before `startup()` and under any
    /// other command.
    var worker: QueueWorker? { app.cumulus.queue.worker }

    /// The port the server bound, once `startup()` returned.
    var port: Int? { app.http.server.shared.localAddress?.port }
}

/// Makes `count` apps on one scratch database — "two `Application`s in one
/// test process stand in for two containers" — each with `arguments` as its
/// command line, bound to an ephemeral port on 127.0.0.1, connected, with
/// `jobs` registered, `recurring` scheduled (when not empty) and the suite's
/// short timings (poll 20 ms, heartbeat 50 ms, grace 200 ms, scheduler
/// slice 10 ms); `configure` then adjusts each. `beforeJobs` runs on each
/// app before `jobs` is set, for a case that must configure something
/// first (the shutdown order, #440). The apps are handed
/// to `body` not yet started: the body calls `try await app.startup()`.
///
/// `body` also gets a separate connection to the same database, which
/// outlives the apps' own. Cleanup runs on the failure path too: every app
/// not already shut down is shut down (an app dropped without
/// `asyncShutdown()` crashes the process), the database is dropped, and on
/// Darwin SIGINT and SIGTERM are restored to their defaults (`serve` leaves
/// them ignored).
func withServingApps(
    _ count: Int = 1, arguments: [String] = ["App", "serve"], jobs: [any Job.Type],
    recurring: [Recurring] = [], beforeJobs: (Application) async throws -> Void = { _ in },
    configure: (Application) async throws -> Void = { _ in },
    _ body: ([ServingApp], Database) async throws -> Void
) async throws {
    let url = try scratchDatabaseURL()
    let inspector = try await TestDatabase.connect(to: url)
    var apps: [ServingApp] = []
    func cleanUp() async {
        for served in apps where !served.app.didShutdown {
            try? await served.app.asyncShutdown()
        }
        try? await inspector.mongo.drop()
        await inspector.close()
        #if canImport(Darwin)
            signal(SIGINT, SIG_DFL)
            signal(SIGTERM, SIG_DFL)
        #endif
    }
    do {
        for _ in 0..<count {
            let logs = QueueLogs()
            let app = try await Application.make(
                Environment(name: "testing", arguments: arguments),
                logger: Logger(label: "cumulus.queue.worker-test") { _ in QueueLogHandler(logs: logs) })
            apps.append(ServingApp(app: app, logs: logs))
            app.http.server.configuration.hostname = "127.0.0.1"
            app.http.server.configuration.port = 0
            app.console = CapturingConsole()
            try await app.cumulus.database.connect(to: url)
            try await beforeJobs(app)
            app.cumulus.queue.jobs = jobs
            if !recurring.isEmpty {
                app.cumulus.queue.recurring = recurring
            }
            app.cumulus.queue.pollInterval = .milliseconds(20)
            app.cumulus.queue.timings = WorkerTimings(
                heartbeatInterval: .milliseconds(50), shutdownGrace: .milliseconds(200),
                schedulerSlice: .milliseconds(10))
            try await configure(app)
        }
        try await body(apps, inspector)
    } catch {
        await cleanUp()
        throw error
    }
    await cleanUp()
}

// MARK: Recurring

/// The raw `cumulus_recurring` document stored under `key`, or `nil`.
func recurringDocument(_ key: String, on db: Database) async throws -> Document? {
    try await db.mongo[RecurringStore.collection].findOne("_id" == key)
}

/// The stored `lastRunAt` of the schedule under `key`, or `nil`.
func lastRunAt(_ key: String, on db: Database) async throws -> Date? {
    try await recurringDocument(key, on: db)?["lastRunAt"] as? Date
}

// MARK: Clock and waiting

/// A settable clock for `app.cumulus.queue.clock`, starting at `t0`.
final class TestClock: Sendable {
    private let instant = Mutex(t0)

    func set(_ date: Date) {
        instant.withLock { $0 = date }
    }

    var now: @Sendable () -> Date {
        { self.instant.withLock { $0 } }
    }
}

/// A clock for `app.cumulus.queue.clock` that moves on one second at every
/// reading, starting at `t0`: no two readings are equal, so a value read at
/// the wrong moment is a different instant.
final class SteppingClock: Sendable {
    private let readings = Mutex(0)

    var now: @Sendable () -> Date {
        {
            self.readings.withLock { count in
                defer { count += 1 }
                return t0.addingTimeInterval(TimeInterval(count))
            }
        }
    }
}

/// A clock fixed at `t0` whose next reading after ``hold()`` blocks its
/// caller until ``letGo()``. The heartbeat reads the clock before each
/// renewal, so a held reading is a renewal still in progress (#621). Only
/// that one reading blocks. It holds a thread, so let go in a `defer`.
final class HoldingClock: Sendable {
    private struct State {
        var armed = false
        var readings = 0
        var held = false
    }

    private let state = Mutex(State())
    private let gate = DispatchSemaphore(value: 0)

    /// How many readings have begun, the held one included.
    var readings: Int { state.withLock { $0.readings } }

    /// Whether a reading has been held (it stays `true` once let go).
    var held: Bool { state.withLock { $0.held } }

    func hold() {
        state.withLock { $0.armed = true }
    }

    /// Lets the held reading, or the one still to come, return.
    func letGo() {
        gate.signal()
    }

    var now: @Sendable () -> Date {
        {
            let blocks = self.state.withLock { state in
                state.readings += 1
                guard state.armed else { return false }
                state.armed = false
                state.held = true
                return true
            }
            if blocks { self.gate.wait() }
            return t0
        }
    }
}

/// Polls `condition` every 10 ms until it holds, recording an issue and
/// returning `false` when `within` passes first. Every wait in the worker
/// suite is one of these.
@discardableResult
func eventually(
    within limit: Duration = .seconds(10), _ comment: Comment,
    sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async throws -> Bool
) async throws -> Bool {
    let deadline = ContinuousClock.now.advanced(by: limit)
    while ContinuousClock.now < deadline {
        if try await condition() { return true }
        try await Task.sleep(for: .milliseconds(10))
    }
    if try await condition() { return true }
    Issue.record("timed out after \(limit): \(comment)", sourceLocation: sourceLocation)
    return false
}

// MARK: Logs

/// Log lines with their level and metadata (the handler's own merged with
/// the event's): `JobRunner` puts `job.id`, `job.name` and `job.attempt` in
/// metadata, not in the message.
final class QueueLogs: Sendable {
    struct Entry: Sendable {
        var level: Logger.Level
        var message: String
        var metadata: [String: String]
    }

    private let recorded = Mutex<[Entry]>([])

    var entries: [Entry] { recorded.withLock { $0 } }

    func append(_ entry: Entry) {
        recorded.withLock { $0.append(entry) }
    }

    func entries(_ level: Logger.Level, containing text: String) -> [Entry] {
        entries.filter { $0.level == level && $0.message.contains(text) }
    }
}

struct QueueLogHandler: LogHandler {
    let logs: QueueLogs
    var metadata: Logger.Metadata = [:]
    var metadataProvider: Logger.MetadataProvider?
    var logLevel: Logger.Level = .info

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        let merged = metadata.merging(event.metadata ?? [:]) { $1 }
        logs.append(
            QueueLogs.Entry(
                level: event.level, message: event.message.description,
                metadata: merged.mapValues { "\($0)" }))
    }
}

// MARK: Journal

/// One run of a test job, as `perform` saw it.
struct Run: Equatable, Sendable {
    var attempt: Int
    var now: Date
    /// How many `cumulus_jobs` documents `job.db` counted during the run —
    /// proof the context's database reads.
    var jobsCounted: Int
}

/// What each case's jobs ran, keyed by the per-case token carried in the
/// jobs' payloads: the journal is shared by parallel cases.
private let journal = Mutex<[String: [Run]]>([:])

func runs(_ token: String) -> [Run] {
    journal.withLock { $0[token] ?? [] }
}

private func record(_ token: String, _ job: JobContext) async throws {
    let counted = try await JobRecord.count(on: job.db)
    journal.withLock {
        $0[token, default: []].append(Run(attempt: job.attempt, now: job.now, jobsCounted: counted))
    }
}

/// A fresh journal token.
func newToken() -> String { UUID().uuidString }

// MARK: Test jobs

/// Succeeds, recording its run. Carries an `ObjectID`, an optional and a
/// `Date`, so its payload round trip covers each.
struct RecordingJob: Job, Equatable {
    var token: String
    var targetID: ObjectID
    var note: String?
    var dueAt: Date

    init(token: String, targetID: ObjectID = ObjectID(), note: String? = nil, dueAt: Date = t0) {
        self.token = token
        self.targetID = targetID
        self.note = note
        self.dueAt = dueAt
    }

    func perform(_ job: JobContext) async throws {
        try await record(token, job)
    }
}

struct Boom: Error, CustomStringConvertible {
    var token: String
    var description: String { "boom \(token)" }
}

/// Records its run, then always throws ``Boom``.
struct FailingJob: Job {
    var token: String

    func perform(_ job: JobContext) async throws {
        try await record(token, job)
        throw Boom(token: token)
    }
}

struct Refused: UnretryableError, CustomStringConvertible {
    var description: String { "refused for good" }
}

/// Records its run, then throws an ``UnretryableError``.
struct RefusedJob: Job {
    var token: String

    func perform(_ job: JobContext) async throws {
        try await record(token, job)
        throw Refused()
    }
}

/// Needs `requiredField`, so a payload without it does not decode.
struct StrictJob: Job {
    var token: String
    var requiredField: Int

    func perform(_ job: JobContext) async throws {
        try await record(token, job)
    }
}

/// Never registered.
struct NotListedJob: Job {
    func perform(_ job: JobContext) async throws {}
}

// MARK: Gated jobs

/// What the ``GatedJob``s of one token have done.
struct GateState: Sendable {
    var started = 0
    var inFlight = 0
    var maxInFlight = 0
    var finished = 0
    /// How many more jobs may pass the gate; `Int.max` once opened for all.
    var permits = 0
}

private let gates = Mutex<[String: GateState]>([:])

func gate(_ token: String) -> GateState {
    gates.withLock { $0[token] ?? GateState() }
}

/// Lets `count` waiting ``GatedJob``s of `token` through.
func openGate(_ token: String, count: Int = 1) {
    gates.withLock { $0[token, default: GateState()].permits += count }
}

/// Lets every ``GatedJob`` of `token` through, now and later.
func openGateForAll(_ token: String) {
    gates.withLock { $0[token, default: GateState()].permits = .max }
}

/// Records that it started, raises its token's in-flight count (keeping the
/// maximum), then waits, checking every 5 ms, until the test opens the
/// token's gate; then records its run. The cooperative form waits with
/// `try await Task.sleep`, which throws on cancellation; the stubborn form
/// waits through a detached task, which cancellation does not interrupt.
struct GatedJob: Job {
    var token: String
    var stubborn = false

    func perform(_ job: JobContext) async throws {
        gates.withLock { all in
            all[token, default: GateState()].started += 1
            all[token, default: GateState()].inFlight += 1
            let state = all[token, default: GateState()]
            all[token, default: GateState()].maxInFlight = max(state.maxInFlight, state.inFlight)
        }
        defer { gates.withLock { $0[token, default: GateState()].inFlight -= 1 } }
        while !passGate() {
            if stubborn {
                await Task.detached { try? await Task.sleep(for: .milliseconds(5)) }.value
            } else {
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        gates.withLock { $0[token, default: GateState()].finished += 1 }
        try await record(token, job)
    }

    private func passGate() -> Bool {
        gates.withLock { all in
            let permits = all[token, default: GateState()].permits
            guard permits > 0 else { return false }
            if permits != .max { all[token, default: GateState()].permits = permits - 1 }
            return true
        }
    }
}

/// Records its run, then enqueues a ``RecordingJob`` with `childToken`
/// through `job.queue`.
struct EnqueuingJob: Job {
    var token: String
    var childToken: String

    func perform(_ job: JobContext) async throws {
        try await record(token, job)
        try await job.queue.enqueue(RecordingJob(token: childToken))
    }
}

// MARK: Console

/// A console that records what a command prints.
final class CapturingConsole: Console {
    private let recorded = Mutex<[String]>([])
    private let info = Mutex<[AnySendableHashable: any Sendable]>([:])

    var lines: [String] { recorded.withLock { $0 } }

    var userInfo: [AnySendableHashable: any Sendable] {
        get { info.withLock { $0 } }
        set { info.withLock { $0 = newValue } }
    }

    var size: (width: Int, height: Int) { (80, 24) }

    func input(isSecure: Bool) -> String { "" }

    func output(_ output: ConsoleText, newLine: Bool) {
        recorded.withLock { $0.append(output.description) }
    }

    func report(error: String, newLine: Bool) {
        recorded.withLock { $0.append(error) }
    }

    func clear(_ type: ConsoleClear) {}
}

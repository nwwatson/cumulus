import ConsoleKit
import CumulusData
import CumulusQueue
import CumulusTesting
import Foundation
import Synchronization
import Testing
import Vapor
import VaporTesting

// Shared by the Mongo-backed queue cases.
//
// Isolation: the claim takes the oldest claimable job in the whole
// collection, so two cases sharing `cumulus_jobs` would steal each other's
// jobs while Swift Testing runs them in parallel. Every case therefore gets
// its own database, `cumulus_test_queue_<12 hex>`, dropped when the case
// ends. A test process killed mid-case leaves its database behind; they are
// all named `cumulus_test_queue_*` and safe to drop by hand.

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

/// Runs `body` with an app connected to a scratch database and `jobs`
/// registered, then drops the database — on the failure path too.
func withQueue(
    jobs: [any Job.Type], _ body: (Application, Database) async throws -> Void
) async throws {
    let url = try scratchDatabaseURL()
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: url)
        app.cumulus.queue.jobs = jobs
        do {
            try await body(app, db)
        } catch {
            try? await db.mongo.drop()
            throw error
        }
        try await db.mongo.drop()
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

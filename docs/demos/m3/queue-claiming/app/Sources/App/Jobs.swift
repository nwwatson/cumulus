import CumulusData
import CumulusQueue
import Foundation
import Vapor

/// The container's hostname: its short container id, so the probe can
/// `docker kill` the host a row names.
let probeHost = ProcessInfo.processInfo.hostName

/// The job id `JobRunner` puts in the job's logger metadata: the same id the
/// worker's `recording its outcome failed` line names, so a duplicate can be
/// matched to that line.
private func jobID(_ job: JobContext) -> String {
    job.logger[metadataKey: "job.id"].map { "\($0)" } ?? "?"
}

/// One row per soak job. The unique index on `jobKey` is the issue's
/// "collection with a unique index": a second run of a job is refused.
@Model("probe_rows")
struct ProbeRow {
    var id: ObjectID
    var jobKey: Int
    var host: String
    var jobID: String

    static var indexes: [Index<ProbeRow>] { [Index(\.jobKey, unique: true)] }
}

/// A soak job that found its row already written: counted in Mongo, across
/// processes.
@Model("probe_duplicates")
struct ProbeDuplicate {
    var id: ObjectID
    var jobKey: Int
    var host: String
    var attempt: Int
    var jobID: String
}

/// One phase of one run of a ``SlowJob``. No unique index: runs are counted.
@Model("probe_runs")
struct ProbeRun {
    var id: ObjectID
    var jobKey: Int
    var host: String
    var attempt: Int
    var phase: String
    var jobID: String
    var at: Date
}

/// One run of the every-minute ``TickJob``.
@Model("probe_ticks")
struct ProbeTick {
    var id: ObjectID
    var at: Date
    var host: String
}

/// Sleeps if asked, then inserts its row. A duplicate key is recorded in
/// `probe_duplicates` and the job returns normally, so it is not retried.
struct SoakJob: Job {
    var n: Int
    var sleepMilliseconds: Int

    func perform(_ job: JobContext) async throws {
        if sleepMilliseconds > 0 {
            try await Task.sleep(for: .milliseconds(sleepMilliseconds))
        }
        do {
            try await ProbeRow(id: ObjectID(), jobKey: n, host: probeHost, jobID: jobID(job)).insert(on: job.db)
        } catch let error as InsertFailed<ProbeRow> where error.failures.contains(where: { $0.code == 11000 }) {
            try await ProbeDuplicate(
                id: ObjectID(), jobKey: n, host: probeHost, attempt: job.attempt, jobID: jobID(job)
            ).insert(on: job.db)
        }
    }
}

/// Records that it started, sleeps `seconds` (cancellable), then records
/// that it finished.
struct SlowJob: Job {
    var n: Int
    var seconds: Int

    func perform(_ job: JobContext) async throws {
        try await record("started", job)
        try await Task.sleep(for: .seconds(seconds))
        try await record("finished", job)
    }

    private func record(_ phase: String, _ job: JobContext) async throws {
        try await ProbeRun(
            id: ObjectID(), jobKey: n, host: probeHost, attempt: job.attempt, phase: phase, jobID: jobID(job),
            at: Date()
        ).insert(on: job.db)
    }
}

/// Scheduled every minute: records the tick it ran for.
struct TickJob: Job {
    func perform(_ job: JobContext) async throws {
        try await ProbeTick(id: ObjectID(), at: job.now, host: probeHost).insert(on: job.db)
    }
}

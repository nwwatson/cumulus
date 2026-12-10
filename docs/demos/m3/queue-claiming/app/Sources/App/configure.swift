import CumulusCore
import CumulusData
import CumulusQueue
import Vapor

/// The probe app: two jobs, one every-minute schedule, `GET /up` and the
/// `enqueue` command. Everything else a generated app has (views, assets,
/// mail) is left out: the probe attacks the queue only.
func configure(_ app: Application) async throws {
    // MONGO_URL, from compose.yaml.
    try await app.cumulus.database.connect()

    // `db prepare` creates probe_rows' unique index on jobKey and
    // cumulus_jobs' sparse availableAt index.
    app.cumulus.models = [ProbeRow.self, ProbeDuplicate.self, ProbeRun.self, ProbeTick.self]

    app.cumulus.queue.jobs = [SoakJob.self, SlowJob.self]
    app.cumulus.queue.recurring = [.everyMinute(TickJob())]
    app.cumulus.queue.concurrency = Environment.get("QUEUE_CONCURRENCY").flatMap(Int.init) ?? 4

    app.get("up") { request async throws -> String in
        try await request.db.ping()
        return "ok"
    }

    // Not `serve`, so it starts no worker (ADR 0040 §7).
    app.asyncCommands.use(EnqueueCommand(), as: "enqueue")
}

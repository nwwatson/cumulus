import CumulusData
import Foundation
import MongoKitten
import Vapor

/// What became of one claimed job.
package enum JobOutcome: Equatable, Sendable {
    /// `perform` returned; the job was deleted and a line logged at info.
    case succeeded
    /// `perform` threw; the job is claimable again from `availableAt`.
    case retried(availableAt: Date)
    /// The job was parked as failed, with `lastError`.
    case failed(lastError: String)
    /// The outcome write matched nothing: the claim had been superseded
    /// (the lease expired and another claim took the job). Nothing was
    /// written.
    case superseded
    /// The worker released the claim at shutdown while `perform` ran
    /// (ADR 0040 §7): the release already put the job back, uncounted, so
    /// the runner wrote nothing.
    case released
}

/// One run's outcome with what `perform` threw, which ``JobOutcome`` keeps
/// only as a string. Package-scoped: the test helpers of ADR 0040 §9 rethrow
/// it.
package struct JobRun: Sendable {
    package var outcome: JobOutcome
    /// What `perform` threw; `nil` when it returned, was never called (an
    /// unregistered name, attempts past `maxAttempts`, a payload that does
    /// not decode) or the claimed document was not a job record.
    package var thrown: (any Error)?
    /// The record's stored name; `nil` only when the claimed document was
    /// not a job record, so there was none to read.
    package var name: String?
}

/// What a worker gives ``JobRunner/run(_:claimedAt:supervision:)`` to watch
/// over a running job: the lease's heartbeat and the shutdown release.
package struct JobSupervision: Sendable {
    /// How often the job's lease is renewed while `perform` runs.
    package var heartbeatInterval: Duration
    /// The clock each renewal measures the new lease end from.
    package var clock: @Sendable () -> Date
    /// Called once, as soon as `perform` returned or threw and before the
    /// heartbeat is stopped: `true` takes the claim back from the worker,
    /// which then no longer releases it at shutdown (#621); `false` means
    /// the worker had already released it, so the runner must write nothing.
    package var stillHeld: @Sendable () -> Bool

    package init(
        heartbeatInterval: Duration, clock: @escaping @Sendable () -> Date,
        stillHeld: @escaping @Sendable () -> Bool
    ) {
        self.heartbeatInterval = heartbeatInterval
        self.clock = clock
        self.stillHeld = stillHeld
    }
}

/// Runs claimed jobs and records their outcomes (ADR 0040 §4, §5).
/// Package-scoped: the worker loop (``QueueWorker``) and the test helpers of
/// ADR 0040 §9 wrap it.
package struct JobRunner: Sendable {
    package let application: Application
    package let store: JobStore

    package init(application: Application, db: Database) {
        self.application = application
        self.store = JobStore(db: db)
    }

    /// Claims the oldest job claimable at `now` and runs it; `nil` when
    /// nothing is claimable. A claimed document that is not a job record at
    /// all is failed by the claim and reported here as failed, so a worker
    /// loop keeps draining.
    package func runNext(at now: Date) async throws -> JobOutcome? {
        try await runNextReporting(at: now)?.outcome
    }

    /// ``runNext(at:)``, also reporting what `perform` threw and the job's
    /// stored name.
    package func runNextReporting(at now: Date) async throws -> JobRun? {
        let now = now.snappedToBSONMillisecond
        let record: JobRecord
        do {
            guard let claimed = try await store.claim(at: now) else { return nil }
            record = claimed
        } catch JobStore.ClaimError.undecodableRecord(let id, let lastError, let parked) {
            var logger = application.logger
            logger[metadataKey: "job.id"] = "\(id.hexString)"
            logger.error("job failed: \(lastError)")
            return JobRun(
                outcome: parked ? .failed(lastError: lastError) : superseded(logger), thrown: nil, name: nil)
        }
        return try await runReporting(record, claimedAt: now)
    }

    /// Runs `record`, which a claim at `now` returned, and records its
    /// outcome through the store, in ADR 0040's order:
    ///
    /// 1. a stored name no registered type has → failed;
    /// 2. `attempts` past the type's `maxAttempts` (its workers kept dying)
    ///    → failed without running, "worker lost the job";
    /// 3. a payload that does not decode → failed, with the decoding error;
    /// 4. `perform` returns → deleted, and logged at info with its duration;
    /// 5. `perform` throws an ``UnretryableError``, or throws on the last
    ///    attempt → failed;
    /// 6. `perform` throws otherwise → retried at `now` +
    ///    `retryDelay(after: attempts)`.
    ///
    /// With `supervision` (a worker's run), `perform` runs beside a
    /// heartbeat that renews the lease every
    /// ``JobSupervision/heartbeatInterval``. After `perform`, the claim is
    /// taken back from the worker first, then the heartbeat is stopped, then
    /// the outcome is written; a claim the worker had already released
    /// returns ``JobOutcome/released`` without writing.
    ///
    /// Throws only when a store write itself fails.
    package func run(_ record: JobRecord, claimedAt now: Date, supervision: JobSupervision? = nil)
        async throws -> JobOutcome
    {
        try await runReporting(record, claimedAt: now, supervision: supervision).outcome
    }

    /// ``run(_:claimedAt:supervision:)``, also reporting what `perform`
    /// threw and the job's stored name.
    package func runReporting(_ record: JobRecord, claimedAt now: Date, supervision: JobSupervision? = nil)
        async throws -> JobRun
    {
        guard let claim = record.claim else {
            preconditionFailure("JobRunner.run given an unclaimed job \(record.id)")
        }
        var logger = application.logger
        logger[metadataKey: "job.id"] = "\(record.id.hexString)"
        logger[metadataKey: "job.name"] = "\(record.name)"
        logger[metadataKey: "job.attempt"] = "\(record.attempts)"

        func report(_ outcome: JobOutcome, thrown: (any Error)? = nil) -> JobRun {
            JobRun(outcome: outcome, thrown: thrown, name: record.name)
        }

        func fail(_ message: String, thrown: (any Error)? = nil) async throws -> JobRun {
            logger.error("job failed: \(message)")
            let matched = try await store.fail(id: record.id, claim: claim, failedAt: now, lastError: message)
            return report(matched ? .failed(lastError: message) : superseded(logger), thrown: thrown)
        }

        let queue = application.cumulus.queue
        guard let type = queue.registeredType(named: record.name) else {
            return try await fail(
                "job type \(record.name) is not registered in this process; cannot run it. For an app job, "
                    + "add it to app.cumulus.queue.jobs; for a framework job, set the configuration that "
                    + "registers it (for Cumulus.DeliverMail, app.cumulus.mail.defaultFrom)")
        }
        guard record.attempts <= type.maxAttempts else {
            return try await fail(
                "worker lost the job: claimed \(record.attempts) times, maxAttempts is \(type.maxAttempts)")
        }
        let job: any Job
        do {
            job = try Self.decode(type, from: record.payload)
        } catch {
            return try await fail("payload of \(record.name) does not decode: \(error)")
        }

        let context = JobContext(
            application: application, db: store.db, queue: queue, logger: logger, attempt: record.attempts,
            now: now)
        let thrown: (any Error)?
        let elapsed: Duration
        if let supervision {
            let held: Bool
            (thrown, elapsed, held) = await performWithHeartbeat(
                job, context, record: record, claim: claim, supervision: supervision, logger: logger)
            guard held else { return report(.released, thrown: thrown) }
        } else {
            (thrown, elapsed) = await Self.timedPerform(job, context)
        }
        if let error = thrown {
            let message = String(describing: error)
            if error is any UnretryableError || record.attempts >= type.maxAttempts {
                return try await fail(message, thrown: error)
            }
            let delay = type.retryDelay(after: record.attempts)
            let availableAt = now.addingTimeInterval(Self.seconds(delay)).snappedToBSONMillisecond
            logger.error("job failed, retrying at \(availableAt): \(message)")
            let matched = try await store.retry(
                id: record.id, claim: claim, availableAt: availableAt, lastError: message)
            return report(matched ? .retried(availableAt: availableAt) : superseded(logger), thrown: error)
        }
        let matched = try await store.succeed(id: record.id, claim: claim)
        guard matched else { return report(superseded(logger)) }
        logger.info("\(Self.succeededMessage(after: elapsed))")
        return report(.succeeded)
    }

    /// The line logged for a job that succeeded: `perform`'s duration in
    /// milliseconds, one decimal, truncated. Rails analogue: Active Job's
    /// "Performed … in 12.3ms".
    package static func succeededMessage(after duration: Duration) -> String {
        let (seconds, attoseconds) = duration.components
        let tenths = seconds * 10_000 + attoseconds / 100_000_000_000_000
        return "job succeeded in \(tenths / 10).\(tenths % 10) ms"
    }

    /// Runs `perform`, and returns what it threw and how long it took.
    private static func timedPerform(_ job: any Job, _ context: JobContext) async -> (
        thrown: (any Error)?, elapsed: Duration
    ) {
        let started = ContinuousClock.now
        do {
            try await job.perform(context)
            return (nil, ContinuousClock.now - started)
        } catch {
            return (error, ContinuousClock.now - started)
        }
    }

    /// Runs `perform` with a sibling task renewing the lease, and returns
    /// what `perform` threw, how long `perform` alone took (stopping the
    /// heartbeat is not counted) and whether the claim was still held when it
    /// returned. That is asked before the heartbeat is stopped: a renewal in
    /// progress can outlast shutdown's grace, and the worker would release a
    /// job that had already finished (#621). The heartbeat is cancelled and awaited before
    /// this returns, so it cannot race the outcome write (a renewal landing
    /// after the success delete would warn of a lease that was not lost).
    private func performWithHeartbeat(
        _ job: any Job, _ context: JobContext, record: JobRecord, claim: ObjectID,
        supervision: JobSupervision, logger: Logger
    ) async -> (thrown: (any Error)?, elapsed: Duration, held: Bool) {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await heartbeat(record: record, claim: claim, supervision: supervision, logger: logger)
            }
            let outcome = await Self.timedPerform(job, context)
            let held = supervision.stillHeld()
            group.cancelAll()
            await group.waitForAll()
            return (outcome.thrown, outcome.elapsed, held)
        }
    }

    /// Renews the lease every interval until cancelled. A renewal that
    /// matches nothing means another worker took the job: warn once, stop
    /// renewing, and let the job finish (ADR 0040 §4). A renewal that throws
    /// is warned about and tried again next interval.
    private func heartbeat(record: JobRecord, claim: ObjectID, supervision: JobSupervision, logger: Logger)
        async
    {
        let interval = supervision.heartbeatInterval
        while true {
            do {
                try await Task.sleep(for: interval)
            } catch {
                return
            }
            let availableAt = supervision.clock().addingTimeInterval(JobStore.lease).snappedToBSONMillisecond
            do {
                if try await store.heartbeat(id: record.id, claim: claim, availableAt: availableAt) {
                    continue
                }
                if Task.isCancelled { return }
                logger.warning(
                    """
                    job \(record.name) \(record.id.hexString) lost its lease: its heartbeat matched nothing, \
                    so another worker may run it too; letting it finish
                    """)
                return
            } catch {
                if Task.isCancelled { return }
                logger.warning(
                    "job \(record.name) \(record.id.hexString) heartbeat failed: \(error); trying again in \(interval)"
                )
            }
        }
    }

    private func superseded(_ logger: Logger) -> JobOutcome {
        logger.warning("job's claim was superseded by another worker; its outcome was not recorded")
        return .superseded
    }

    /// Decodes `payload` as `J`; called with an `any Job.Type`, which Swift
    /// opens to `J`.
    private static func decode<J: Job>(_ type: J.Type, from payload: Document) throws -> any Job {
        try BSONDecoder().decode(J.self, from: payload)
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        let (seconds, attoseconds) = duration.components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}

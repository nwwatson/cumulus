import CumulusData
import Foundation
import MongoKitten
import Vapor

/// What became of one claimed job.
package enum JobOutcome: Equatable, Sendable {
    /// `perform` returned; the job was deleted.
    case succeeded
    /// `perform` threw; the job is claimable again from `availableAt`.
    case retried(availableAt: Date)
    /// The job was parked as failed, with `lastError`.
    case failed(lastError: String)
    /// The outcome write matched nothing: the claim had been superseded
    /// (the lease expired and another claim took the job). Nothing was
    /// written.
    case superseded
}

/// Runs claimed jobs and records their outcomes (ADR 0040 §4, §5).
/// Package-scoped: the worker loop (#293) and the test helpers of ADR 0040
/// §9 wrap it.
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
        let now = now.snappedToBSONMillisecond
        let record: JobRecord
        do {
            guard let claimed = try await store.claim(at: now) else { return nil }
            record = claimed
        } catch JobStore.ClaimError.undecodableRecord(let id, let lastError, let parked) {
            var logger = application.logger
            logger[metadataKey: "job.id"] = "\(id.hexString)"
            logger.error("job failed: \(lastError)")
            return parked ? .failed(lastError: lastError) : superseded(logger)
        }
        return try await run(record, claimedAt: now)
    }

    /// Runs `record`, which a claim at `now` returned, and records its
    /// outcome through the store, in ADR 0040's order:
    ///
    /// 1. a stored name no registered type has → failed;
    /// 2. `attempts` past the type's `maxAttempts` (its workers kept dying)
    ///    → failed without running, "worker lost the job";
    /// 3. a payload that does not decode → failed, with the decoding error;
    /// 4. `perform` returns → deleted;
    /// 5. `perform` throws an ``UnretryableError``, or throws on the last
    ///    attempt → failed;
    /// 6. `perform` throws otherwise → retried at `now` +
    ///    `retryDelay(after: attempts)`.
    ///
    /// Throws only when a store write itself fails.
    package func run(_ record: JobRecord, claimedAt now: Date) async throws -> JobOutcome {
        guard let claim = record.claim else {
            preconditionFailure("JobRunner.run given an unclaimed job \(record.id)")
        }
        var logger = application.logger
        logger[metadataKey: "job.id"] = "\(record.id.hexString)"
        logger[metadataKey: "job.name"] = "\(record.name)"
        logger[metadataKey: "job.attempt"] = "\(record.attempts)"

        func fail(_ message: String) async throws -> JobOutcome {
            logger.error("job failed: \(message)")
            let matched = try await store.fail(id: record.id, claim: claim, failedAt: now, lastError: message)
            return matched ? .failed(lastError: message) : superseded(logger)
        }

        let queue = application.cumulus.queue
        guard let type = queue.registeredType(named: record.name) else {
            return try await fail(
                "job type \(record.name) is not registered in app.cumulus.queue.jobs; cannot run it")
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
        do {
            try await job.perform(context)
        } catch {
            let message = String(describing: error)
            if error is any UnretryableError || record.attempts >= type.maxAttempts {
                return try await fail(message)
            }
            let delay = type.retryDelay(after: record.attempts)
            let availableAt = now.addingTimeInterval(Self.seconds(delay)).snappedToBSONMillisecond
            logger.error("job failed, retrying at \(availableAt): \(message)")
            let matched = try await store.retry(
                id: record.id, claim: claim, availableAt: availableAt, lastError: message)
            return matched ? .retried(availableAt: availableAt) : superseded(logger)
        }
        let matched = try await store.succeed(id: record.id, claim: claim)
        return matched ? .succeeded : superseded(logger)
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

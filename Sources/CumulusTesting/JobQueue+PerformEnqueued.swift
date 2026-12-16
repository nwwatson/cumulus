import CumulusCore
import CumulusData
import CumulusQueue
import Foundation

extension JobQueue {
    /// Runs every job claimable at `instant` against the app's real test
    /// database (ADR 0040 §9, ADR 0047), including jobs those jobs enqueue,
    /// until none is left. `instant` defaults to now.
    ///
    /// ```swift
    /// try await app.cumulus.queue.runRecurring(at: newsletter.scheduledFor!)
    /// try await app.cumulus.queue.performEnqueued(at: newsletter.scheduledFor!)
    /// ```
    ///
    /// `JobContext.now` is `instant` truncated to whole milliseconds (BSON
    /// date precision), as a worker sees it. Jobs enqueued during the drain are
    /// stamped with `instant`, so they are claimable at it. Outcomes are
    /// recorded as a worker records them: a job that returns is deleted; one
    /// that throws is retried with backoff, or failed when its error is an
    /// `UnretryableError` or it was its last attempt.
    ///
    /// A throwing job does not stop the drain. After the last job, the call
    /// throws for the first failed job in claim order: what its `perform`
    /// threw, unchanged, or ``JobNotPerformed`` when the job was failed
    /// without running (an unregistered name, an undecodable payload). The
    /// other failures are in the log and in each job's `lastError`.
    ///
    /// Limits. A job enqueued with `enqueue` is stamped with the wall clock,
    /// so an `instant` before it does not run that job; `runRecurring(at:)`
    /// stamps with its own instant. A job enqueued `at:` a later instant is
    /// left for a drain at or after it (ADR 0080). A job type whose `retryDelay` is zero runs
    /// all its attempts in one call. A job that enqueues another every time it
    /// runs never drains; there is no cap. Jobs run one at a time in claim
    /// order, with no heartbeat and no concurrency, and there is no inline
    /// mode. The drain sets the application's queue clock for its length, so
    /// drain from one task at a time.
    ///
    /// Calling it before `app.cumulus.database.connect()` is a programmer
    /// error and traps, as `enqueue` does. Rails analogue:
    /// `perform_enqueued_jobs`, which raises at the first failure and stops,
    /// and works on the test adapter.
    public func performEnqueued(at instant: Date = Date()) async throws {
        guard let db = application.cumulus.database.current else {
            preconditionFailure(
                "queue.performEnqueued used before app.cumulus.database.connect() — call it in configure(_:)")
        }
        let previousClock = clock
        clock = { instant }
        defer { clock = previousClock }

        let runner = JobRunner(application: application, db: db)
        var firstFailure: (any Error)?
        while let run = try await runner.runNextReporting(at: instant) {
            guard firstFailure == nil else { continue }
            if let thrown = run.thrown {
                firstFailure = thrown
            } else if case .failed(let lastError) = run.outcome {
                firstFailure = JobNotPerformed(name: run.name, reason: lastError)
            }
        }
        if let firstFailure { throw firstFailure }
    }
}

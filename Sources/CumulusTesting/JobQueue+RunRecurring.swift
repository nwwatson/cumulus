import CumulusCore
import CumulusData
import CumulusQueue
import Foundation

extension JobQueue {
    /// Does what `App serve`'s scheduler does at `instant`, against the
    /// app's real test database (ADR 0040 §9): for each schedule in
    /// ``JobQueue/recurring``, claims its latest tick at or before `instant`
    /// and, when that tick had not run, enqueues its job, stamped with
    /// `instant`. Run the enqueued jobs with `performEnqueued(at:)`.
    ///
    /// ```swift
    /// try await app.cumulus.queue.runRecurring(at: newsletter.scheduledFor!)
    /// try await app.cumulus.queue.runRecurring(at: newsletter.scheduledFor!)   // the same tick: no second job
    /// ```
    ///
    /// One difference from the scheduler, so the call above enqueues on an
    /// empty test database: a schedule with no `cumulus_recurring` record
    /// yet runs the tick it is called at, where the scheduler only records
    /// it (a deploy does not run a schedule's past tick). So the first call
    /// in a test enqueues every declared schedule's job — the digests
    /// included. Once a schedule is recorded the two behave the same. The
    /// record outlives the test, so call ``JobQueue/reset()`` first in any
    /// test that ticks a schedule (ADR 0049).
    ///
    /// Calling it before `app.cumulus.database.connect()` is a programmer
    /// error and traps, as `enqueue` does. Rails analogue: none in Solid
    /// Queue's test support; the nearest is performing the recurring task's
    /// job directly in a test.
    public func runRecurring(at instant: Date) async throws {
        guard let db = application.cumulus.database.current else {
            preconditionFailure(
                "queue.runRecurring used before app.cumulus.database.connect() — call it in configure(_:)")
        }
        try await runDueSchedules(at: instant, unseen: .run, on: db)
    }
}

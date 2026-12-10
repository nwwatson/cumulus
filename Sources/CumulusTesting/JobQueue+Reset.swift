import CumulusCore
import CumulusData
import CumulusQueue
import Vapor

extension JobQueue {
    /// Empties the queue in the app's real test database (ADR 0049). It
    /// deletes every job, whether ready, running or failed, and every
    /// schedule's record, so each schedule is as if it had never run.
    ///
    /// ```swift
    /// try await app.cumulus.queue.reset()   // no jobs, and no schedule has run
    /// try await app.cumulus.queue.runRecurring(at: monday8am)
    /// try await app.cumulus.queue.performEnqueued(at: monday8am)
    /// ```
    ///
    /// Call it before ``runRecurring(at:)`` in any test that ticks a
    /// schedule. Otherwise the record an earlier test run left can make
    /// the tick a no-op. Also call it before counting jobs with
    /// ``enqueued(_:)``.
    ///
    /// The first ``runRecurring(at:)`` after a reset runs every schedule's
    /// latest past tick, as on a fresh database. To show that only one
    /// schedule fires at an instant, tick once at an earlier instant first
    /// and drain it with ``performEnqueued(at:)``.
    ///
    /// It empties the queue for every test that shares this database, so
    /// tests that run in parallel on one database must not call it.
    ///
    /// Indexes stay; only documents are deleted. Calling it on an app whose
    /// environment is not `.testing`, or before
    /// `app.cumulus.database.connect()`, is a programmer error and traps.
    /// Rails analogue: `ActiveJob::TestHelper` clearing `enqueued_jobs` in
    /// `before_setup`. The difference is that the call is explicit and
    /// empties the real collections, because there is no test adapter.
    public func reset() async throws {
        guard application.environment == .testing else {
            preconditionFailure(
                "queue.reset empties the queue and runs only in the .testing environment, "
                    + "not \(application.environment.name)")
        }
        guard let db = application.cumulus.database.current else {
            preconditionFailure(
                "queue.reset used before app.cumulus.database.connect() — call it in configure(_:)")
        }
        try await JobStore(db: db).removeAll()
        try await RecurringStore(db: db).removeAll()
    }
}

import CumulusCore
import CumulusData
import CumulusQueue

extension JobQueue {
    /// The jobs of type `J` waiting in the app's real test database (ADR 0040
    /// §9), decoded, oldest `availableAt` first.
    ///
    /// ```swift
    /// let jobs = try await app.cumulus.queue.enqueued(SendNewsletterJob.self)
    /// #expect(jobs == [SendNewsletterJob(newsletterID: newsletter.id)])
    /// ```
    ///
    /// "Waiting" means the stored state `ready` (ADR 0047): a job waiting
    /// for a retry is listed, and so is a job whose `availableAt` is still
    /// in the future. Running and failed jobs, and jobs of other types, are
    /// left out. Two jobs with the same `availableAt` to the millisecond come
    /// back in no promised order, so do not compare them to an ordered array
    /// literal. Throws when a stored payload does not decode; it is never
    /// skipped.
    ///
    /// Calling it before `app.cumulus.database.connect()` is a programmer
    /// error and traps, as `enqueue` does. Rails analogue: `ActiveJob::TestHelper`'s
    /// `enqueued_jobs` and `assert_enqueued_with`; the difference is that this
    /// reads the real collection, there is no test adapter.
    public func enqueued<J: Job>(_ type: J.Type) async throws -> [J] {
        guard let db = application.cumulus.database.current else {
            preconditionFailure(
                "queue.enqueued used before app.cumulus.database.connect() — call it in configure(_:)")
        }
        return try await readyJobs(type, on: db)
    }
}

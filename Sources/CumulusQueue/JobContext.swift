import CumulusData
import Foundation
import Vapor

/// What a running job is given: the database, the queue, a logger, the
/// attempt number and the claim instant (ADR 0040 §2).
///
/// ```swift
/// func perform(_ job: JobContext) async throws {
///     for var post in try await Post.readyToPublish(at: job.now).all(on: job.db) {
///         try await post.publish(on: job.db)
///     }
/// }
/// ```
///
/// Rails analogue: none as a value — an ActiveJob reaches the database,
/// `Rails.logger` and `executions` through globals and `self`. Here the
/// database stays explicit (ADR 0013 §10), as `req.db` is for a controller.
public struct JobContext: Sendable {
    /// The application, for app services such as mail delivery and
    /// settings — as `Request.application` is for a controller.
    public let application: Application

    /// The application's database. Rails analogue:
    /// `ActiveRecord::Base.connection`.
    public let db: Database

    /// The application's queue, to enqueue further jobs.
    public let queue: JobQueue

    /// A logger carrying the job's id and stored name as metadata. Rails
    /// analogue: `ActiveJob::Base.logger` with its tagged job id.
    public let logger: Logger

    /// Which attempt this is: 1 on the first run. Rails analogue:
    /// `executions`.
    public let attempt: Int

    /// The instant the job was claimed. Compare due times against it, not
    /// `Date()`, so a test can run the job at a chosen instant.
    public let now: Date

    package init(
        application: Application, db: Database, queue: JobQueue, logger: Logger, attempt: Int, now: Date
    ) {
        self.application = application
        self.db = db
        self.queue = queue
        self.logger = logger
        self.attempt = attempt
        self.now = now
    }
}

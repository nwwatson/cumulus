import CumulusCore
import CumulusData
import Foundation
import MongoKitten
import Vapor

extension Application.Cumulus {
    /// The application's job queue: register job types with
    /// ``JobQueue/jobs`` in `configure(_:)` and enqueue with
    /// ``JobQueue/enqueue(_:)`` (ADR 0040). Rails analogue: ActiveJob's
    /// `perform_later`, backed by Solid Queue.
    public var queue: JobQueue {
        JobQueue(application: application)
    }
}

extension Request {
    /// The application's job queue, for enqueueing from a controller:
    /// `try await req.queue.enqueue(SendNewsletterJob(newsletterID: id))`.
    /// Rails analogue: `SendNewsletterJob.perform_later(id)`.
    public var queue: JobQueue {
        application.cumulus.queue
    }
}

/// The application's job queue — `app.cumulus.queue` and `req.queue`
/// (ADR 0040).
///
/// ```swift
/// // configure(_:)
/// app.cumulus.queue.jobs = [SendNewsletterJob.self, SendPostNotificationsJob.self]
///
/// // a controller action
/// try await req.queue.enqueue(SendNewsletterJob(newsletterID: newsletter.id))
/// ```
///
/// Rails analogue: ActiveJob with Solid Queue. Jobs are stored in the
/// `cumulus_jobs` collection of the application's database; there is no
/// Redis (ADR 0003).
public struct JobQueue: Sendable {
    /// The application whose database and registry this queue uses.
    package let application: Application

    package init(application: Application) {
        self.application = application
    }

    /// The job types the app runs. Set it once in `configure(_:)`:
    ///
    /// ```swift
    /// app.cumulus.queue.jobs = [SendNewsletterJob.self, SendPostNotificationsJob.self]
    /// ```
    ///
    /// Swift cannot turn a stored name back into a type at runtime, so a
    /// worker finds a job's type here by its ``Job/name``. ``enqueue(_:)``
    /// refuses a type that is not listed, and the app refuses to boot when
    /// two listed types share a stored name, naming both. Setting it also
    /// registers `cumulus_jobs` with `db prepare`, which creates the
    /// collection's index.
    ///
    /// Rails analogue: none needed in Rails, which constantizes the stored
    /// class name in the worker; `app.cumulus.models` is the Cumulus
    /// precedent. Defaults to empty.
    public var jobs: [any Job.Type] {
        get { application.storage[JobsKey.self] ?? [] }
        nonmutating set {
            application.storage[JobsKey.self] = newValue
            application.cumulus.registerFrameworkModel(JobRecord.self)
            if application.storage[QueueConfiguredKey.self] != true {
                application.storage[QueueConfiguredKey.self] = true
                application.lifecycle.use(QueueBootHandler())
            }
        }
    }

    /// Every job type a stored name can resolve to: today ``jobs``. The one
    /// list ``enqueue(_:)``, the boot check and the runner consult, so a
    /// later source of types (scheduled jobs, the framework's own) is added
    /// here once.
    package var registeredTypes: [any Job.Type] {
        jobs
    }

    /// The first registered type stored under `name` — how a worker turns
    /// a stored job back into a type.
    package func registeredType(named name: String) -> (any Job.Type)? {
        registeredTypes.first { $0.name == name }
    }

    /// Stores `job` to run as soon as a worker is free.
    ///
    /// ```swift
    /// try await req.queue.enqueue(SendNewsletterJob(newsletterID: newsletter.id))
    /// ```
    ///
    /// Throws ``QueueError/unregistered(name:)``, writing nothing, when
    /// `J` is not in ``jobs``. Calling it before
    /// `app.cumulus.database.connect()` is a programmer error and traps, as
    /// `req.db` does. Rails analogue: `perform_later`.
    public func enqueue<J: Job>(_ job: J) async throws {
        guard let db = application.cumulus.database.current else {
            preconditionFailure(
                "queue.enqueue used before app.cumulus.database.connect() — call it in configure(_:)")
        }
        try await enqueue(job, availableAt: nil, on: db)
    }

    /// ``enqueue(_:)`` on an explicit database, claimable from `availableAt`
    /// (the database's clock when `nil`). Package-scoped: there is no public
    /// delayed enqueue in M3 (ADR 0040 §11).
    package func enqueue<J: Job>(_ job: J, availableAt: Date? = nil, on db: Database) async throws {
        // By name, then by identity: a worker resolves the stored name to the
        // first registered type of that name, so that type must be `J`.
        guard let registered = registeredType(named: J.name),
            ObjectIdentifier(registered) == ObjectIdentifier(J.self)
        else {
            throw QueueError.unregistered(name: J.name)
        }
        let now = db.clock().snappedToBSONMillisecond
        let record = JobRecord(
            id: ObjectID(), name: J.name, payload: try BSONEncoder().encode(job), state: .ready,
            availableAt: availableAt?.snappedToBSONMillisecond ?? now, attempts: 0, enqueuedAt: now)
        try await JobStore(db: db).insert(record)
    }

    /// Throws ``QueueError/duplicateName(name:first:second:)`` for the first
    /// two distinct registered types that share a stored name. The same
    /// type listed twice is not a duplicate.
    package func checkRegistry() throws(QueueError) {
        var seen: [String: any Job.Type] = [:]
        for type in registeredTypes {
            if let earlier = seen[type.name] {
                guard ObjectIdentifier(earlier) != ObjectIdentifier(type) else { continue }
                throw .duplicateName(
                    name: type.name, first: String(reflecting: earlier), second: String(reflecting: type))
            }
            seen[type.name] = type
        }
    }
}

private struct JobsKey: StorageKey {
    typealias Value = [any Job.Type]
}

/// Whether `jobs`' setter has installed the boot check.
private struct QueueConfiguredKey: StorageKey {
    typealias Value = Bool
}

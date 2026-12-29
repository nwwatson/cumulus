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
    /// worker finds a job's type here by its ``Job/name``. A type scheduled
    /// in ``recurring`` is registered by being scheduled and need not be
    /// listed too. ``enqueue(_:)`` refuses a type that is neither listed nor
    /// scheduled, and the app refuses to boot when two registered types
    /// share a stored name, naming both. Setting it also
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
            installOnce()
        }
    }

    /// The schedules the app runs (ADR 0040 §6). Set it once in
    /// `configure(_:)`:
    ///
    /// ```swift
    /// app.cumulus.queue.recurring = [
    ///     .everyMinute(PublishScheduledPostsJob()),
    ///     .daily(hour: 3, SyncStripeSubscriptionJob()),
    ///     .weekly(on: .monday, hour: 8, SendDigestsJob(frequency: .weekly)),
    ///     .monthly(on: 1, hour: 8, SendDigestsJob(frequency: .monthly)),
    /// ]
    /// ```
    ///
    /// A scheduled job type is registered by being scheduled; it need not be
    /// in ``jobs``. Every process running `App serve` runs a scheduler that
    /// enqueues each schedule's job once per tick between all of them; no
    /// other command runs one, and neither do tests (which call
    /// `runRecurring(at:)` from CumulusTesting). All schedules are in UTC.
    ///
    /// - A tick missed while the app was down runs once, late: ten missed
    ///   minutes enqueue an every-minute job once, not ten times.
    /// - A schedule seen for the first time does not run its past tick: it
    ///   records it and runs from the next one.
    /// - Two schedules with the same key — the job's stored name and the
    ///   cadence, not its arguments — are refused at boot, naming both. One
    ///   job type under two cadences is fine.
    /// - A schedule's record in `cumulus_recurring` outlives the schedule:
    ///   removing a schedule leaves it behind, harmlessly, and renaming a
    ///   job's stored name makes a new schedule, whose past tick is not run.
    ///
    /// Setting it also registers `cumulus_jobs` with `db prepare`. Rails
    /// analogue: Solid Queue's `config/recurring.yml`. Defaults to empty.
    public var recurring: [Recurring] {
        get { application.storage[RecurringKey.self] ?? [] }
        nonmutating set {
            application.storage[RecurringKey.self] = newValue
            application.cumulus.registerFrameworkModel(JobRecord.self)
            installOnce()
        }
    }

    /// Installs, once per application, what an app with jobs needs: the
    /// boot check and the worker's shutdown (``QueueBootHandler``), and
    /// `serve` wrapped so it starts the worker (``ServeCommandWithWorkers``).
    /// Called by every setter that gives the queue something to run.
    ///
    /// It also hands the closing of broadcast streams to the queue's
    /// shutdown, so a job finishing inside its grace still reaches the open
    /// pages (ADR 0071 decision 9).
    package func installOnce() {
        guard application.storage[QueueConfiguredKey.self] != true else { return }
        application.storage[QueueConfiguredKey.self] = true
        application.cumulus.streams.closesAfterQueue = true
        application.lifecycle.use(QueueBootHandler())
        let commands = application.asyncCommands
        if let serve = commands.commands["serve"] {
            application.asyncCommands.use(
                ServeCommandWithWorkers(serve: serve), as: "serve",
                isDefault: commands.defaultCommand is ServeCommand)
        }
    }

    /// The worker `App serve` started; `nil` under any other command, in a
    /// test-booted app, and before `serve` runs.
    package internal(set) var worker: QueueWorker? {
        get { application.storage[WorkerKey.self] }
        nonmutating set { application.storage[WorkerKey.self] = newValue }
    }

    /// The recurring scheduler `App serve` started beside the worker; `nil`
    /// when there are no schedules, under any other command, in a
    /// test-booted app, and before `serve` runs.
    package internal(set) var scheduler: RecurringScheduler? {
        get { application.storage[SchedulerKey.self] }
        nonmutating set { application.storage[SchedulerKey.self] = newValue }
    }

    /// How many jobs this process runs at once. Set it in `configure(_:)`:
    ///
    /// ```swift
    /// app.cumulus.queue.concurrency = 20
    /// ```
    ///
    /// At most this many jobs are in `perform` at the same time. Defaults to
    /// 10: a job that waits for a mail service or the database holds no
    /// thread. Set it lower when jobs compute for a long time, because they
    /// share the processor with the app's requests. Read once, when `App serve` starts its worker, so its place in
    /// `configure(_:)` does not matter. A value below 1 is a programmer
    /// error and traps, naming the value.
    ///
    /// Rails analogue: `threads` in Solid Queue's `config/queue.yml` (Prose's
    /// `JOB_CONCURRENCY`).
    public var concurrency: Int {
        get { application.storage[ConcurrencyKey.self] ?? 10 }
        nonmutating set {
            precondition(newValue >= 1, "app.cumulus.queue.concurrency must be at least 1, got \(newValue)")
            application.storage[ConcurrencyKey.self] = newValue
        }
    }

    /// How long a worker with a free slot waits after a claim found nothing
    /// (or failed, as when MongoDB is unreachable) before claiming again.
    /// Set it in `configure(_:)`:
    ///
    /// ```swift
    /// app.cumulus.queue.pollInterval = .seconds(1)
    /// ```
    ///
    /// A job enqueued by this process does not wait for it: the enqueue wakes
    /// the worker. The interval bounds how late a job starts when another
    /// process enqueued it, or when it became due by itself
    /// (``enqueue(_:at:)``, a retry).
    ///
    /// Defaults to 1 second. Read once, when `App serve` starts its worker,
    /// so its place in `configure(_:)` does not matter. Zero or less is a
    /// programmer error and traps, naming the value.
    ///
    /// Rails analogue: `polling_interval` in Solid Queue's
    /// `config/queue.yml`.
    public var pollInterval: Duration {
        get { application.storage[PollIntervalKey.self] ?? .seconds(1) }
        nonmutating set {
            precondition(
                newValue > .zero, "app.cumulus.queue.pollInterval must be greater than zero, got \(newValue)")
            application.storage[PollIntervalKey.self] = newValue
        }
    }

    /// The worker's heartbeat cadence, shutdown grace and margin. Package-scoped:
    /// tests shorten them; apps cannot change them (ADR 0040 §4, §7).
    package var timings: WorkerTimings {
        get { application.storage[TimingsKey.self] ?? WorkerTimings() }
        nonmutating set { application.storage[TimingsKey.self] = newValue }
    }

    /// The clock the worker claims with and both public enqueues,
    /// ``enqueue(_:)`` and ``enqueue(_:at:)``, stamp with; `nil`, the default, means the database's own clock (the wall
    /// clock). Package-scoped: tests set it so a job enqueued from inside a
    /// running job is stamped on the same clock the worker claims with.
    /// `performEnqueued(at:)` sets it for the length of a drain.
    package var clock: (@Sendable () -> Date)? {
        get { application.storage[ClockKey.self] }
        nonmutating set { application.storage[ClockKey.self] = newValue }
    }

    /// The job types other framework targets register for themselves, such
    /// as CumulusMail's `DeliverMailJob` (ADR 0042 decision 6). Not part of
    /// ``jobs``: an app never lists them. Empty by default.
    package var frameworkJobs: [any Job.Type] {
        application.storage[FrameworkJobsKey.self] ?? []
    }

    /// Registers `type` as a framework job, once, and does what setting
    /// ``jobs`` does: registers `cumulus_jobs` with `db prepare` and installs
    /// the queue. Called from `configure(_:)`-time settings of the owning
    /// target, never from an enqueue (ADR 0040 §1).
    package func registerFrameworkJob(_ type: any Job.Type) {
        var types = frameworkJobs
        if !types.contains(where: { ObjectIdentifier($0) == ObjectIdentifier(type) }) {
            types.append(type)
            application.storage[FrameworkJobsKey.self] = types
        }
        application.cumulus.registerFrameworkModel(JobRecord.self)
        installOnce()
    }

    /// Every job type a stored name can resolve to: ``jobs``, then each
    /// scheduled type in ``recurring``, then the framework's own
    /// (``frameworkJobs``). The one list ``enqueue(_:)``, the boot check and
    /// the runner consult.
    package var registeredTypes: [any Job.Type] {
        jobs + recurring.map(\.jobType) + frameworkJobs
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
    /// `J` is not in ``jobs``, not scheduled in ``recurring`` and not a
    /// framework job. Calling it before
    /// `app.cumulus.database.connect()` is a programmer error and traps, as
    /// `req.db` does. Rails analogue: `perform_later`.
    public func enqueue<J: Job>(_ job: J) async throws {
        try await enqueue(job, availableAt: nil, on: connectedDatabase())
    }

    /// Stores `job` to run no sooner than `instant`.
    ///
    /// ```swift
    /// // Prose: a post's ActivityPub Update waits two minutes, so edits coalesce.
    /// try await req.queue.enqueue(
    ///     FederatePostJob(postID: post.id, kind: .update, updatedAt: post.updatedAt),
    ///     at: Date().addingTimeInterval(120))
    /// ```
    ///
    /// The job is an ordinary `cumulus_jobs` record, claimed, leased and
    /// retried like any other; no worker claims it before `instant`. The
    /// guarantee is "not before", never "exactly at": the poll interval and
    /// worker load add to it. Throws ``QueueError/unregistered(name:)``,
    /// writing nothing, when `J` is not registered, as ``enqueue(_:)`` does.
    /// An `instant` in the past is stored as given: the job is claimable at
    /// once, after waiting jobs with an earlier `availableAt` and before those
    /// with a later one (claims go oldest `availableAt` first). Inside a job, build `instant`
    /// from `job.now`, not `Date()`. Calling it before
    /// `app.cumulus.database.connect()` is a programmer error and traps.
    ///
    /// Rails analogue: `set(wait_until: instant).perform_later` and
    /// `set(wait: d).perform_later` (`instant` is `now + d`). Unlike Solid
    /// Queue there is no separate scheduled-job table (ADR 0080).
    public func enqueue<J: Job>(_ job: J, at instant: Date) async throws {
        try await enqueue(job, availableAt: instant, on: connectedDatabase())
    }

    /// The database to stamp an enqueue with: the connected one, on the
    /// queue's ``clock`` when one is set. Traps before `connect()`.
    private func connectedDatabase() -> Database {
        guard let db = application.cumulus.database.current else {
            preconditionFailure(
                "queue.enqueue used before app.cumulus.database.connect() — call it in configure(_:)")
        }
        return clock.map { db.withClock($0) } ?? db
    }

    /// ``enqueue(_:)`` on an explicit database, claimable from `availableAt`
    /// (the database's clock when `nil`). The single implementation behind
    /// both public calls, ``enqueue(_:)`` and ``enqueue(_:at:)`` (ADR 0080).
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
        // A job due later is left to polling: a claim now would not find it.
        if record.availableAt.map({ $0 <= now }) ?? false { worker?.wake() }
    }

    /// The stored jobs of type `J` whose state is `ready`, decoded, oldest
    /// `availableAt` first. A payload that does not decode throws. Package-
    /// scoped: CumulusTesting's `enqueued(_:)` wraps it, because that target
    /// may not import the driver's types.
    package func readyJobs<J: Job>(_ type: J.Type, on db: Database) async throws -> [J] {
        try await JobStore(db: db).ready(named: J.name).map {
            try BSONDecoder().decode(J.self, from: $0.payload)
        }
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

    /// Throws ``QueueError/duplicateSchedule(key:first:second:)`` for the
    /// first two entries of ``recurring`` with the same key. The entries are
    /// named by index and type, never by their job value, whose arguments
    /// may hold data that should not reach a log.
    package func checkSchedules() throws(QueueError) {
        let schedules = recurring
        var seen: [String: Int] = [:]
        for (index, schedule) in schedules.enumerated() {
            if let earlier = seen[schedule.key] {
                throw .duplicateSchedule(
                    key: schedule.key,
                    first: "recurring[\(earlier)] \(String(reflecting: schedules[earlier].jobType))",
                    second: "recurring[\(index)] \(String(reflecting: schedule.jobType))")
            }
            seen[schedule.key] = index
        }
    }
}

private struct JobsKey: StorageKey {
    typealias Value = [any Job.Type]
}

private struct RecurringKey: StorageKey {
    typealias Value = [Recurring]
}

/// Whether ``JobQueue/installOnce()`` has run.
private struct QueueConfiguredKey: StorageKey {
    typealias Value = Bool
}

private struct ConcurrencyKey: StorageKey {
    typealias Value = Int
}

private struct PollIntervalKey: StorageKey {
    typealias Value = Duration
}

private struct TimingsKey: StorageKey {
    typealias Value = WorkerTimings
}

private struct ClockKey: StorageKey {
    typealias Value = @Sendable () -> Date
}

private struct WorkerKey: StorageKey {
    typealias Value = QueueWorker
}

private struct SchedulerKey: StorageKey {
    typealias Value = RecurringScheduler
}

private struct FrameworkJobsKey: StorageKey {
    typealias Value = [any Job.Type]
}

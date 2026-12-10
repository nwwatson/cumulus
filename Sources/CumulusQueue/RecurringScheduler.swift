import CumulusData
import Foundation
import Synchronization
import Vapor

/// What a pass does with a schedule that has no `cumulus_recurring`
/// document yet.
package enum UnseenSchedule: Sendable {
    /// Record the latest past tick and enqueue nothing — the scheduler's
    /// rule (ADR 0040 §6): deploying on a Wednesday does not send Monday's
    /// digest.
    case recordOnly
    /// Record the latest past tick and enqueue the job — `runRecurring(at:)`
    /// (ADR 0040 §9), whose first call on an empty test database runs the
    /// tick it is called at.
    case run
}

/// What a scheduler pass throws when more than one schedule failed: every
/// failing schedule's key and error, in declaration order. A pass with one
/// failure throws that error itself.
package struct RecurringPassFailed: Error, CustomStringConvertible {
    package var failures: [(key: String, error: any Error)]

    package var description: String {
        "\(failures.count) recurring schedules failed: "
            + failures.map { "\($0.key): \($0.error)" }.joined(separator: "; ")
    }
}

extension JobQueue {
    /// One scheduler pass at `instant` (ADR 0040 §6): for each schedule in
    /// ``recurring``, in declaration order, claims its latest tick at or
    /// before `instant` with the conditional update on `cumulus_recurring`
    /// and, when the claim matched, enqueues its job. A schedule without a
    /// document gets one, with that tick as `lastRunAt`; `unseen` says
    /// whether its job is enqueued too. Two processes passing at once
    /// enqueue each tick once between them.
    ///
    /// The job is enqueued with `availableAt` and `enqueuedAt` at `instant`,
    /// not at the tick. Every schedule is attempted on each pass: an error
    /// from one (its claim, insert, enqueue or release) does not stop the
    /// rest. After the loop the pass throws if any schedule failed — that
    /// schedule's error unchanged when it was the only one, else a
    /// ``RecurringPassFailed`` naming every failed key.
    ///
    /// When the enqueue after a claim throws, the claim is released —
    /// `lastRunAt` goes back to the schedule's previous tick, if it still
    /// equals this one — so the next pass retries the tick. A tick can be
    /// enqueued twice when an insert landed but its reply was lost; that is
    /// acceptable because jobs are idempotent (ADR 0040 §4). A tick can
    /// still be lost in ADR 0040 §6's crash window, between a claim and its
    /// enqueue.
    package func runDueSchedules(at instant: Date, unseen: UnseenSchedule, on db: Database) async throws {
        let store = RecurringStore(db: db)
        let stamped = db.withClock { instant }
        var failures: [(key: String, error: any Error)] = []
        for schedule in recurring {
            do {
                try await runDue(schedule, at: instant, unseen: unseen, on: stamped, store: store)
            } catch {
                failures.append((key: schedule.key, error: error))
            }
        }
        if failures.count == 1 {
            throw failures[0].error
        }
        if failures.count > 1 {
            throw RecurringPassFailed(failures: failures)
        }
    }

    /// One schedule's share of a pass: claims its latest tick at or before
    /// `instant`, or records it on first sight, and enqueues when it should.
    private func runDue(
        _ schedule: Recurring, at instant: Date, unseen: UnseenSchedule, on db: Database,
        store: RecurringStore
    ) async throws {
        let key = schedule.key
        let tick = schedule.latestTick(atOrBefore: instant)
        if try await store.claim(key: key, tick: tick) {
            try await enqueueClaimed(schedule, tick: tick, at: instant, on: db, store: store)
            return
        }
        guard try await store.insertIfAbsent(key: key, lastRunAt: tick) else { return }
        switch unseen {
        case .recordOnly:
            application.logger.info(
                "queue: recurring \(key) seen for the first time; recorded \(tick), runs from the next tick"
            )
        case .run:
            try await enqueueClaimed(schedule, tick: tick, at: instant, on: db, store: store)
        }
    }

    /// Enqueues the job for a tick this pass has claimed. If the enqueue
    /// throws, releases the claim back to the schedule's previous tick, logs
    /// whether the tick will be retried or is lost, and rethrows the
    /// enqueue's error.
    private func enqueueClaimed(
        _ schedule: Recurring, tick: Date, at instant: Date, on db: Database, store: RecurringStore
    ) async throws {
        do {
            try await enqueue(schedule, tick: tick, at: instant, on: db)
        } catch {
            let key = schedule.key
            let back = schedule.latestTick(atOrBefore: tick.addingTimeInterval(-1))
            do {
                if try await store.release(key: key, tick: tick, back: back) {
                    application.logger.error(
                        "queue: recurring \(key) failed to enqueue for its tick at \(tick): \(error); released the claim, the tick is retried on the next pass"
                    )
                } else {
                    application.logger.error(
                        "queue: recurring \(key) failed to enqueue for its tick at \(tick): \(error); the claim was no longer held — another process claimed a later tick or the document is gone — so the tick at \(tick) is not retried here"
                    )
                }
            } catch let releaseError {
                application.logger.error(
                    "queue: recurring \(key) failed to enqueue for its tick at \(tick): \(error); releasing the claim failed: \(releaseError), the tick at \(tick) may be lost"
                )
            }
            throw error
        }
    }

    private func enqueue(_ schedule: Recurring, tick: Date, at instant: Date, on db: Database) async throws {
        try await enqueue(schedule.job, availableAt: instant, on: db)
        application.logger.info("queue: recurring \(schedule.key) enqueued for its tick at \(tick)")
    }
}

/// The in-process scheduler `App serve` starts beside its worker (ADR 0040
/// §6, §7): a pass at start, which claims each schedule's latest past tick
/// if it has not run, then a pass at every later tick of any schedule.
/// Between passes it sleeps in slices of at most
/// ``WorkerTimings/schedulerSlice``, re-reading the clock after each, so a
/// wall-clock jump during a long wait is noticed within one slice. A pass
/// that fails is logged and tried again after `pollInterval`; the scheduler
/// never exits on an error.
///
/// ``stop()`` is an event, not a cancellation: no pass starts after it, a
/// pass in flight finishes (so every tick it claimed is enqueued), and a
/// sleeping scheduler stops at once.
///
/// Package-scoped: an app declares schedules in ``JobQueue/recurring`` and
/// never sees this. Rails analogue: Solid Queue's scheduler process, run
/// inside Puma (`SOLID_QUEUE_IN_PUMA`).
package final class RecurringScheduler: Sendable {
    private let task: Task<Void, Never>
    private let stopSignal: AsyncStream<Void>.Continuation
    private let stopped = Mutex(false)
    private let passes: SchedulerPasses
    private let stopLimit: Duration
    private let logger: Logger

    /// How many passes have finished, successfully or not — read by tests to
    /// wait for the scheduler to have looked, instead of sleeping.
    package var passesCompleted: Int {
        passes.count.withLock { $0 }
    }

    private init(loop: SchedulerLoop) {
        let (signal, continuation) = AsyncStream<Void>.makeStream()
        self.stopSignal = continuation
        self.passes = loop.passes
        self.stopLimit = loop.stopLimit
        self.logger = loop.logger
        self.task = Task { await loop.run(until: signal) }
    }

    /// Starts the scheduler on the application's database, reading the
    /// queue's schedules and settings once. Returns `nil` when there are no
    /// schedules or no database is connected (the worker has already warned
    /// about the latter).
    package static func start(application: Application) -> RecurringScheduler? {
        let queue = application.cumulus.queue
        let schedules = queue.recurring
        guard !schedules.isEmpty, var db = application.cumulus.database.current else { return nil }
        if let clock = queue.clock {
            db = db.withClock(clock)
        }
        let loop = SchedulerLoop(
            queue: queue, schedules: schedules, db: db, clock: db.clock, pollInterval: queue.pollInterval,
            slice: queue.timings.schedulerSlice, stopLimit: queue.timings.shutdownMargin,
            logger: application.logger, passes: SchedulerPasses())
        application.logger.info(
            "queue: running \(schedules.count) recurring schedule\(schedules.count == 1 ? "" : "s") in this process"
        )
        return RecurringScheduler(loop: loop)
    }

    /// Stops the scheduler: no pass starts after this call, a pass in
    /// flight finishes, and the call returns when it has, or when
    /// ``WorkerTimings/shutdownMargin`` has passed, whichever is first. A
    /// second call returns at once.
    ///
    /// A pass in flight waits on the driver as ``QueueWorker/stop()``'s
    /// claim does, and the driver may not return (up to its query timeout,
    /// or never once the task is cancelled). When the limit is reached
    /// `stop()` logs an error and returns, leaving the loop task running: a
    /// tick that pass claimed and has not enqueued may be lost, the loss ADR
    /// 0040 §6 accepts for a crash. `QueueBootHandler.shutdownAsync` awaits
    /// the scheduler before it stops the worker, so this limit comes before
    /// the worker's grace period starts.
    package func stop() async {
        let first = stopped.withLock { stopped in
            defer { stopped = true }
            return !stopped
        }
        guard first else { return }
        stopSignal.yield()
        stopSignal.finish()
        if await !finished(task, within: stopLimit) {
            logger.error(
                """
                queue: the recurring scheduler did not stop within \(stopLimit): a pass has not returned. \
                Giving up; a tick that pass claimed and has not enqueued may be lost
                """)
        }
    }

    /// Cancels the scheduler without waiting. A pass cut between a claim
    /// and its enqueue loses that tick — the loss ADR 0040 §6 accepts for a
    /// crash.
    package func cancel() {
        task.cancel()
    }
}

/// The pass counter the loop shares with ``RecurringScheduler``.
private final class SchedulerPasses: Sendable {
    let count = Mutex(0)
}

/// What one of the scheduler loop's child tasks reports.
private enum SchedulerEvent: Sendable {
    /// A pass at `instant` returned, or threw.
    case passFinished(Result<Void, any Error>, instant: Date)
    /// A sleep (a slice, or the wait after a failed pass) ended.
    case woke
    /// `stop()` was called (or the scheduler was cancelled).
    case stopRequested
    /// A sleep was cancelled before it ended.
    case sleepCancelled
}

/// The scheduler's supervisor, shaped like the worker's: one task group
/// whose children report events — one long-lived child waiting on the stop
/// signal, at most one pass, at most one sleep — and a loop over those
/// events holding its state in locals.
private struct SchedulerLoop: Sendable {
    let queue: JobQueue
    let schedules: [Recurring]
    let db: Database
    let clock: @Sendable () -> Date
    let pollInterval: Duration
    let slice: Duration
    let stopLimit: Duration
    let logger: Logger
    let passes: SchedulerPasses

    /// After a sleep: pass when the clock reaches `tick`, or at once.
    private enum Wake {
        case at(Date)
        case now
    }

    func run(until stopSignal: AsyncStream<Void>) async {
        await withTaskGroup(of: SchedulerEvent.self) { group in
            group.addTask {
                for await _ in stopSignal { break }
                return .stopRequested
            }
            var stopping = false
            var passing = false
            var wake = Wake.now

            func pass(_ group: inout TaskGroup<SchedulerEvent>) {
                passing = true
                let instant = clock()
                group.addTask { [queue, db] in
                    do {
                        try await queue.runDueSchedules(at: instant, unseen: .recordOnly, on: db)
                        return .passFinished(.success(()), instant: instant)
                    } catch {
                        return .passFinished(.failure(error), instant: instant)
                    }
                }
            }

            func sleep(for duration: Duration, _ group: inout TaskGroup<SchedulerEvent>) {
                group.addTask {
                    do {
                        try await Task.sleep(for: duration)
                        return .woke
                    } catch {
                        return .sleepCancelled
                    }
                }
            }

            /// Passes if the wake-up is due, else sleeps one more slice.
            func passOrSleep(_ group: inout TaskGroup<SchedulerEvent>) {
                switch wake {
                case .now:
                    pass(&group)
                case .at(let tick):
                    let remaining = tick.timeIntervalSince(clock())
                    if remaining <= 0 {
                        pass(&group)
                    } else {
                        let untilTick = Duration.milliseconds(Int64((remaining * 1000).rounded(.up)))
                        sleep(for: min(untilTick, slice), &group)
                    }
                }
            }

            pass(&group)
            while let event = await group.next() {
                switch event {
                case .passFinished(.success, let instant):
                    passing = false
                    passes.count.withLock { $0 += 1 }
                    let next = schedules.map { $0.nextTick(after: instant) }.min() ?? instant
                    wake = .at(next)
                    if !stopping { passOrSleep(&group) }
                case .passFinished(.failure(let error), _):
                    passing = false
                    passes.count.withLock { $0 += 1 }
                    if !stopping {
                        logger.error(
                            "queue: recurring scheduler pass failed: \(error); trying again in \(pollInterval)"
                        )
                        wake = .now
                        sleep(for: pollInterval, &group)
                    }
                case .woke:
                    if !stopping { passOrSleep(&group) }
                case .stopRequested:
                    stopping = true
                case .sleepCancelled:
                    break
                }
                if stopping && !passing { break }
            }
            // Only a sleep and the spent stop waiter can remain.
            group.cancelAll()
        }
    }
}

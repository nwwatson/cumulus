import CumulusData
import Foundation
import MongoKitten
import Synchronization
import Vapor

/// The worker's and the scheduler's fixed real-time durations (ADR 0040 §4,
/// §6, §7). Package-scoped:
/// tests shorten them; an app cannot.
package struct WorkerTimings: Sendable, Equatable {
    /// How often a running job's lease is renewed. ADR 0040 §4: every 20 s,
    /// a third of the 60-second lease.
    package var heartbeatInterval: Duration
    /// How long running jobs are given at shutdown before they are
    /// cancelled and their claims released. ADR 0040 §7: 8 s. Whatever stops
    /// the process must give it at least the grace plus a margin; the
    /// generated `stop_grace_period` is 30 s, which covers the whole stop
    /// (ADR 0040 §7, #345).
    package var shutdownGrace: Duration
    /// How long ``QueueWorker/stop()`` waits beyond the grace for releases to
    /// be written and cancelled jobs to return, and how long the recurring
    /// scheduler's `stop()` waits for a pass, before giving up and logging
    /// (ADR 0040 §7). 2 s, inside the 30 s stop timeouts of
    /// `cumulus dev` and the generated app.
    package var shutdownMargin: Duration
    /// The longest the recurring scheduler sleeps before reading the clock
    /// again while it waits for the next tick: 30 s, so a wall-clock jump
    /// during a month-long wait is noticed within half a minute.
    package var schedulerSlice: Duration

    package init(
        heartbeatInterval: Duration = .seconds(20), shutdownGrace: Duration = .seconds(8),
        shutdownMargin: Duration = .seconds(2), schedulerSlice: Duration = .seconds(30)
    ) {
        self.heartbeatInterval = heartbeatInterval
        self.shutdownGrace = shutdownGrace
        self.shutdownMargin = shutdownMargin
        self.schedulerSlice = schedulerSlice
    }
}

/// The in-process worker `App serve` starts (ADR 0040 §7): it claims jobs
/// one at a time, runs at most `concurrency` of them at once, waits
/// `pollInterval` after a claim that found nothing or failed (or until this
/// process enqueues a job that is due, ``wake()``), renews each
/// running job's lease, and at shutdown stops claiming, gives running jobs
/// the grace period, then cancels them and releases their claims.
///
/// A job whose `perform` returns before the grace ends is not released, and
/// has its outcome written before ``stop()`` returns normally (#621). A job
/// released at the end of the grace may still finish after the cancellation
/// (a driver call is not interrupted). Its record is then `ready`,
/// unclaimed, the attempt taken back, and the next claim runs it again
/// (ADR 0040 §4, §7).
///
/// Package-scoped: an app configures it through ``JobQueue/concurrency``
/// and ``JobQueue/pollInterval`` and never sees it. Rails analogue: Solid
/// Queue's worker running inside Puma (`SOLID_QUEUE_IN_PUMA`).
package final class QueueWorker: Sendable {
    private let task: Task<Void, Never>
    private let stopSignal: AsyncStream<Void>.Continuation
    private let stopped = Mutex(false)
    private let state: WorkerState
    private let stopLimit: Duration
    private let logger: Logger

    /// How many claims have returned, with a record, nothing or an error —
    /// read by tests to know that no claim is in flight.
    package var claimsReturned: Int {
        state.claimsReturned.withLock { $0 }
    }

    /// How many claims this worker has issued — read by tests to wait for
    /// the worker to have looked, instead of sleeping.
    package var claimsIssued: Int {
        state.claimsIssued.withLock { $0 }
    }

    /// How many times ``wake()`` has been called — read by tests to know
    /// that an enqueue did, or did not, wake the worker.
    package var wakes: Int {
        state.wakes.withLock { $0 }
    }

    private init(loop: WorkerLoop) {
        let (signal, continuation) = AsyncStream<Void>.makeStream()
        self.stopSignal = continuation
        self.state = loop.state
        self.stopLimit = loop.timings.shutdownGrace + loop.timings.shutdownMargin
        self.logger = loop.logger
        self.task = Task { await loop.run(until: signal) }
    }

    /// Starts a worker on the application's database, reading the queue's
    /// settings once. Returns `nil`, having logged a warning, when no
    /// database is connected.
    package static func start(application: Application) -> QueueWorker? {
        let queue = application.cumulus.queue
        guard var db = application.cumulus.database.current else {
            application.logger.warning(
                """
                queue: not running jobs: the app has jobs to run (app.cumulus.queue.jobs, recurring, or mail's \
                defaultFrom) but no database is connected; \
                call app.cumulus.database.connect() in configure(_:)
                """)
            return nil
        }
        if let clock = queue.clock {
            db = db.withClock(clock)
        }
        let loop = WorkerLoop(
            runner: JobRunner(application: application, db: db), concurrency: queue.concurrency,
            pollInterval: queue.pollInterval, timings: queue.timings, clock: db.clock,
            logger: application.logger, state: WorkerState())
        application.logger.info(
            "queue: running jobs in this process, concurrency \(loop.concurrency), polling every \(loop.pollInterval)"
        )
        return QueueWorker(loop: loop)
    }

    /// Ends the idle wait, so the worker claims now instead of when
    /// `pollInterval` has passed. ``JobQueue/enqueue(_:)`` calls it for a job
    /// that is due. Never needed for correctness: a job enqueued by another
    /// process, or due later, is found by polling (ADR 0040 §7).
    package func wake() {
        state.wakes.withLock { $0 += 1 }
        state.wakeSignal.signal()
    }

    /// Stops claiming, gives running jobs the grace period, cancels and
    /// releases what is still running, and returns when every job has
    /// returned, or when the grace plus ``WorkerTimings/shutdownMargin`` has
    /// passed, whichever is first. A second call returns at once.
    ///
    /// A job whose `perform` returns before the grace ends is not released,
    /// and has its outcome written before this returns normally (#621). A
    /// job released at the end of the grace may still finish after the
    /// cancellation: it has run, yet its record is `ready`, unclaimed, the
    /// attempt taken back, and the next claim runs it again (#603).
    ///
    /// The limit exists because a MongoKitten (7.16.3) call does not return
    /// when it should: cancelling its task does not interrupt it and removes
    /// its query timeout, and a call whose connection is closed under it
    /// fails only at the driver's 30-second query timeout. When MongoDB
    /// accepts connections but does not answer, a claim can take 30 to about
    /// 41 s to fail (#305's probe). A job may also ignore cancellation. When
    /// the limit is reached `stop()` logs an error and returns, leaving the
    /// loop task running (cancelling it would cancel the calls still in
    /// flight): what is lost is what a kill loses. A release not yet written
    /// is never written, so each running job comes back when its lease
    /// expires, with its attempt counted. The worst case with
    /// `QueueBootHandler.shutdownAsync` is the scheduler's margin, then this
    /// limit: 12 s. That is the queue's share of shutdown: Vapor stops its
    /// HTTP server after the lifecycle handlers, which can add up to its
    /// `shutdownTimeout` (10 s by default) with requests in flight: 22 s
    /// at worst, inside the generated 30 s stop timeout (ADR 0040 §7). The
    /// measurements are in `docs/demos/m3/queue-claiming/transcript.txt`
    /// (P7).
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
                queue: the worker did not stop within \(stopLimit): a job has not returned or a MongoDB call \
                has not returned. Giving up. A job that ignored cancellation had its claim released, so it may \
                be claimed again while it is still running here (no attempt is counted); a claim or release \
                that was not written leaves the job running until its lease expires, then it runs again with \
                that attempt counted
                """)
        }
    }

    /// Cancels the worker and every running job without waiting or
    /// releasing: their claims are recovered when their leases expire.
    package func cancel() {
        task.cancel()
    }
}

/// State the supervisor shares with the running jobs' tasks.
private final class WorkerState: Sendable {
    /// A running job's claim and stored name, by job id.
    struct Held: Sendable {
        var claim: ObjectID
        var name: String
    }

    /// The jobs in `perform` whose claims this worker still holds. A job
    /// leaves it when its `perform` returns (it records its own outcome) or
    /// when the grace period expires (the worker releases it).
    let running = Mutex<[ObjectID: Held]>([:])
    let claimsIssued = Mutex(0)
    let claimsReturned = Mutex(0)
    let wakes = Mutex(0)
    /// Ends the idle wait early.
    let wakeSignal = WakeSignal()
}

/// What one of the supervisor's child tasks reports.
private enum WorkerEvent: Sendable {
    /// A claim at `now` returned a job, nothing, or an error.
    case claimed(Result<JobRecord?, any Error>, now: Date)
    /// A job's task returned.
    case jobFinished
    /// The poll interval passed, or an enqueue ended the wait early.
    case idleWaitEnded
    /// `stop()` was called (or the worker was cancelled).
    case stopRequested
    /// The shutdown grace passed.
    case graceExpired
    /// A timer was cancelled before it fired.
    case timerCancelled
}

/// The supervisor: one task group whose children report events, and a loop
/// over those events holding the loop's state in locals. Stopping is an
/// event, not a cancellation, so the worker can stop claiming without
/// cancelling its jobs.
private struct WorkerLoop: Sendable {
    let runner: JobRunner
    let concurrency: Int
    let pollInterval: Duration
    let timings: WorkerTimings
    let clock: @Sendable () -> Date
    let logger: Logger
    let state: WorkerState

    private var store: JobStore { runner.store }

    func run(until stopSignal: AsyncStream<Void>) async {
        await withTaskGroup(of: WorkerEvent.self) { group in
            group.addTask {
                for await _ in stopSignal { break }
                return .stopRequested
            }
            var jobsRunning = 0
            var claiming = false
            var polling = false
            var stopping = false

            func claimIfFree(_ group: inout TaskGroup<WorkerEvent>) {
                guard !stopping, !claiming, !polling, jobsRunning < concurrency, !Task.isCancelled else {
                    return
                }
                claiming = true
                state.claimsIssued.withLock { $0 += 1 }
                let now = clock().snappedToBSONMillisecond
                group.addTask { [store, state] in
                    defer { state.claimsReturned.withLock { $0 += 1 } }
                    do {
                        return .claimed(.success(try await store.claim(at: now)), now: now)
                    } catch {
                        return .claimed(.failure(error), now: now)
                    }
                }
            }

            func startIdleWait(_ group: inout TaskGroup<WorkerEvent>) {
                guard !stopping else { return }
                polling = true
                group.addTask { [pollInterval, state] in
                    await withTaskGroup(of: Void.self) { wait in
                        wait.addTask { try? await Task.sleep(for: pollInterval) }
                        wait.addTask { await state.wakeSignal.wait() }
                        await wait.next()
                        wait.cancelAll()
                    }
                    return Task.isCancelled ? .timerCancelled : .idleWaitEnded
                }
            }

            claimIfFree(&group)
            while let event = await group.next() {
                switch event {
                case .claimed(.success(let record?), let now):
                    claiming = false
                    if stopping {
                        await release(record)
                    } else {
                        start(record, claimedAt: now, in: &group)
                        jobsRunning += 1
                    }
                case .claimed(.success(nil), _):
                    claiming = false
                    startIdleWait(&group)
                case .claimed(
                    .failure(JobStore.ClaimError.undecodableRecord(let id, let lastError, let parked)), _):
                    // A job was consumed and parked, not a failed claim: log it
                    // as `JobRunner.runNext` does and claim again at once.
                    claiming = false
                    var logger = logger
                    logger[metadataKey: "job.id"] = "\(id.hexString)"
                    logger.error("job failed: \(lastError)")
                    if !parked {
                        logger.warning(
                            "job's claim was superseded by another worker; its outcome was not recorded")
                    }
                case .claimed(.failure(let error), _):
                    // A claim cancelled at grace expiry is not interrupted:
                    // MongoKitten (7.16.3) awaits the reply without checking
                    // cancellation, so the claim returns its record (released
                    // above), fails with a driver error, or waits for a reply
                    // that never comes (`stop()` gives up on it, #329). If the server
                    // committed the `findAndModify` and the reply never
                    // reached the client (the driver timed out, or the
                    // connection dropped), this branch sees only an error and
                    // cannot name the job: it stays `running`, its attempt
                    // counted, until its lease expires and the ordinary claim
                    // takes it — what a worker killed mid-claim leaves, and
                    // `QueueWorkerTests.staleClaimIsRecovered` pins the
                    // recovery. Nothing is lost; one attempt is used. #305's
                    // probe never saw a claim throw `CancellationError`, and
                    // none reaches the caller on the driver's claim path, so
                    // the check below only keeps a future driver's
                    // cancellation out of the log.
                    claiming = false
                    if !(stopping && error is CancellationError) {
                        logger.error("job claim failed: \(error); trying again in \(pollInterval)")
                    }
                    startIdleWait(&group)
                case .jobFinished:
                    jobsRunning -= 1
                case .idleWaitEnded:
                    polling = false
                case .stopRequested:
                    stopping = true
                    if jobsRunning > 0 || claiming {
                        group.addTask { [grace = timings.shutdownGrace] in
                            do {
                                try await Task.sleep(for: grace)
                                return .graceExpired
                            } catch {
                                return .timerCancelled
                            }
                        }
                    }
                case .graceExpired:
                    await releaseRunningJobs(cancelling: &group)
                case .timerCancelled:
                    break
                }
                if stopping {
                    if jobsRunning == 0 && !claiming { break }
                } else {
                    claimIfFree(&group)
                }
            }
            // Only timers and the spent stop waiter can remain.
            group.cancelAll()
        }
    }

    /// Starts `record`'s job as a child task, registered as held.
    private func start(_ record: JobRecord, claimedAt now: Date, in group: inout TaskGroup<WorkerEvent>) {
        guard let claim = record.claim else {
            preconditionFailure("the claim returned an unclaimed job \(record.id)")
        }
        let id = record.id
        state.running.withLock { $0[id] = WorkerState.Held(claim: claim, name: record.name) }
        let supervision = JobSupervision(
            heartbeatInterval: timings.heartbeatInterval, clock: clock,
            stillHeld: { [state] in state.running.withLock { $0.removeValue(forKey: id) != nil } })
        group.addTask { [runner, state, logger] in
            do {
                _ = try await runner.run(record, claimedAt: now, supervision: supervision)
            } catch {
                var logger = logger
                logger[metadataKey: "job.id"] = "\(id.hexString)"
                logger[metadataKey: "job.name"] = "\(record.name)"
                logger[metadataKey: "job.attempt"] = "\(record.attempts)"
                logger.error(
                    """
                    job \(record.name) \(id.hexString): recording its outcome failed: \(error); \
                    it stays running until its lease expires
                    """)
            }
            // A job failed before `perform` (unknown type, bad payload) never
            // reached `stillHeld`.
            state.running.withLock { _ = $0.removeValue(forKey: id) }
            return .jobFinished
        }
    }

    /// The grace period is over: mark every held job released (so its
    /// runner writes nothing), cancel the jobs, write the releases, then
    /// let the loop keep awaiting the jobs' tasks. Releasing before the jobs
    /// return puts a job that ignores cancellation back in the queue even
    /// if the process is then killed.
    private func releaseRunningJobs(cancelling group: inout TaskGroup<WorkerEvent>) async {
        let taken = state.running.withLock { running in
            defer { running.removeAll() }
            return running
        }
        group.cancelAll()
        let now = clock().snappedToBSONMillisecond
        for (id, held) in taken {
            var logger = logger
            logger[metadataKey: "job.id"] = "\(id.hexString)"
            logger[metadataKey: "job.name"] = "\(held.name)"
            do {
                let matched = try await store.release(id: id, claim: held.claim, availableAt: now)
                logger.warning(
                    matched
                        ? "job \(held.name) \(id.hexString) still running at shutdown: cancelled, and released to run again without using an attempt"
                        : "job \(held.name) \(id.hexString) still running at shutdown: cancelled; its claim had already been superseded, so nothing was released"
                )
            } catch {
                logger.error(
                    """
                    job \(held.name) \(id.hexString) still running at shutdown: cancelled, but releasing it failed: \
                    \(error); it stays running until its lease expires
                    """)
            }
        }
    }

    /// A claim that returned after shutdown began: put the job straight
    /// back, uncounted, without running it.
    private func release(_ record: JobRecord) async {
        guard let claim = record.claim else { return }
        var logger = logger
        logger[metadataKey: "job.id"] = "\(record.id.hexString)"
        logger[metadataKey: "job.name"] = "\(record.name)"
        do {
            _ = try await store.release(
                id: record.id, claim: claim, availableAt: clock().snappedToBSONMillisecond)
        } catch {
            logger.error(
                """
                job \(record.name) \(record.id.hexString) was claimed as shutdown began, but releasing it failed: \
                \(error); it stays running until its lease expires
                """)
        }
    }
}

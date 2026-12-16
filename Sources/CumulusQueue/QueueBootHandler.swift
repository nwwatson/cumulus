import CumulusCore
import Vapor

/// Refuses to boot an app whose registered job types share a stored name,
/// or whose schedules share a key, naming both (ADR 0040 §1, §6), and stops
/// the scheduler and worker `App serve` started when the app shuts down
/// (ADR 0040 §7). Installed by
/// ``JobQueue/installOnce()``, so an app without jobs never runs it.
///
/// Vapor boots before it dispatches a command, so the check also stops
/// `db prepare` and `routes`: a broken registry should stop every command.
///
/// Only the sync `didBoot` is implemented: the async default forwards to it,
/// and `VaporTesting`'s `app.testing()` calls only the sync path (as
/// `AssetBootHandler` does).
struct QueueBootHandler: LifecycleHandler {
    func didBoot(_ application: Application) throws {
        try application.cumulus.queue.checkRegistry()
        try application.cumulus.queue.checkSchedules()
    }

    /// Stops the scheduler — letting a pass in flight enqueue what it
    /// claimed — then stops claiming jobs, gives running jobs the grace
    /// period, and cancels and releases them. Each stop is bounded (ADR 0040
    /// §7): the scheduler's margin, then the worker's grace and margin, 2 + 8
    /// + 2 = 12 s at worst. That is the queue's share of shutdown: Vapor
    /// stops its HTTP server after the lifecycle handlers, which can add up
    /// to its `shutdownTimeout` (10 s by default) with requests in flight
    /// (22 s at worst, inside the generated 30 s stop timeout: ADR 0040 §7).
    /// Lifecycle handlers
    /// shut down before application storage does, so the database is still
    /// open for these writes.
    ///
    /// Last, it ends every open broadcast stream (ADR 0071 decision 9), so a
    /// job that finished inside the grace has reached the open pages and
    /// Vapor's quiesce finds no stream in flight. Closing is immediate, so
    /// the 22 s worst case stands.
    func shutdownAsync(_ application: Application) async {
        await application.cumulus.queue.scheduler?.stop()
        await application.cumulus.queue.worker?.stop()
        application.cumulus.streams.close()
    }

    /// The sync path, used only by apps on Vapor's deprecated sync API. It
    /// cannot wait out the grace period: it cancels the worker and its jobs
    /// without releasing their claims, which are recovered when their
    /// leases expire (ADR 0040 §4), and cancels the scheduler, which loses
    /// a tick cut between its claim and its enqueue (ADR 0040 §6's accepted
    /// crash loss). Implemented because the protocol's
    /// default `shutdownAsync` would otherwise forward here.
    func shutdown(_ application: Application) {
        application.cumulus.queue.scheduler?.cancel()
        application.cumulus.queue.worker?.cancel()
        application.cumulus.streams.close()
    }
}

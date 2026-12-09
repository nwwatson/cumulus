import Vapor

/// Refuses to boot an app whose registered job types share a stored name,
/// naming both (ADR 0040 §1), and stops the worker `App serve` started when
/// the app shuts down (ADR 0040 §7). Installed by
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
    }

    /// Stops claiming, gives running jobs the grace period, then cancels
    /// and releases them. Lifecycle handlers shut down before application
    /// storage does, so the database is still open for the release writes.
    func shutdownAsync(_ application: Application) async {
        await application.cumulus.queue.worker?.stop()
    }

    /// The sync path, used only by apps on Vapor's deprecated sync API. It
    /// cannot wait out the grace period: it cancels the worker and its jobs
    /// without releasing their claims, which are recovered when their
    /// leases expire (ADR 0040 §4). Implemented because the protocol's
    /// default `shutdownAsync` would otherwise forward here.
    func shutdown(_ application: Application) {
        application.cumulus.queue.worker?.cancel()
    }
}

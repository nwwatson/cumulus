import Vapor

/// Refuses to boot an app whose registered job types share a stored name,
/// naming both (ADR 0040 §1). Installed by `app.cumulus.queue.jobs`' setter,
/// so an app without jobs never runs it.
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
}

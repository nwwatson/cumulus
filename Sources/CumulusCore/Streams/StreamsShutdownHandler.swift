import Vapor

/// Ends every open broadcast stream on shutdown, so Vapor's quiesce finds no
/// request in flight and does not wait out its 10 s `shutdownTimeout`
/// (ADR 0071 decision 9).
///
/// Installed by `routes(_:)`. In an app with a queue it stands down:
/// CumulusQueue sets `streams.closesAfterQueue` and closes the streams
/// itself once the worker has stopped, so a job finishing inside its grace
/// still reaches the open pages. Vapor runs shutdown handlers in reverse
/// order of registration, so this cannot rely on running after the queue's.
struct StreamsShutdownHandler: LifecycleHandler {
    func shutdownAsync(_ application: Application) async {
        closeUnlessQueued(application)
    }

    /// The sync path, for apps on Vapor's deprecated sync API. Implemented
    /// because the protocol's default `shutdownAsync` forwards here.
    func shutdown(_ application: Application) {
        closeUnlessQueued(application)
    }

    private func closeUnlessQueued(_ application: Application) {
        let streams = application.cumulus.streams
        guard !streams.closesAfterQueue else { return }
        streams.close()
    }
}

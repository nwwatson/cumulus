import CumulusQueue
import Vapor

/// The longest a generated app's `App serve` takes to stop (ADR 0040 §7):
/// the queue's own stop, then Vapor's HTTP server waiting for requests in
/// flight. Its own file so `import Vapor` does not meet
/// `@testable import cumulus_cli` names.
enum StopBudget {
    /// Scheduler margin, worker grace, worker margin: 2 + 8 + 2 seconds.
    static let queue: Duration = {
        let timings = WorkerTimings()
        return timings.shutdownMargin + timings.shutdownGrace + timings.shutdownMargin
    }()
    /// Vapor's default `HTTPServer.Configuration.shutdownTimeout`.
    static let httpServer = Duration.nanoseconds(HTTPServer.Configuration().shutdownTimeout.nanoseconds)
    static let worstCase = queue + httpServer
    /// Above the worst case, for a loaded host.
    static let headroom = Duration.seconds(5)
}

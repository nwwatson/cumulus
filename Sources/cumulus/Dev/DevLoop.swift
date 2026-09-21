/// The `cumulus dev` state machine: fed what happened (a watcher tick, a
/// finished build, a server exit, Ctrl-C), it answers with what to do next.
/// Rails analogue: none directly — `bin/dev` delegates to Foreman and Rails
/// reloads code in-process; a compiled app has to rebuild and restart
/// instead, so this loop decides *when*.
///
/// Pure on purpose: no Foundation, no clocks, no processes. `DevRunner`
/// executes the effects; the debounce, coalescing and keep-serving-on-failure
/// rules live here, where they can be tested without a build.
struct DevLoop {
    enum Phase: Equatable {
        /// Nothing built yet, or the server exited and nothing is serving.
        case idle
        /// A build is running.
        case building
        /// A server from the last good build is running.
        case serving
        /// The last build failed and there is no server to keep.
        case failed
    }

    enum Event: Equatable {
        /// One watcher poll: the paths that changed since the previous poll.
        case tick(changes: [String])
        case buildFinished(succeeded: Bool, duration: Duration)
        /// The server exited on its own (not because the runner stopped it).
        case serverExited(status: Int32)
        case shutdownRequested
    }

    enum Effect: Equatable {
        case startBuild
        /// Stop the current server, if any, and launch the fresh binary.
        case restartServer
        case print(String)
        case stopChildren
    }

    private(set) var phase: Phase = .idle
    /// A change has been seen that no started build includes yet.
    private(set) var dirty = false
    /// Shutdown was requested; every later event is ignored.
    private(set) var isFinished = false
    private var serverRunning = false
    private var hasBuilt = false

    /// The first build, run as soon as the command starts.
    mutating func start() -> [Effect] {
        guard !isFinished, phase != .building else { return [] }
        phase = .building
        dirty = false
        return [.print("building App…"), .startBuild]
    }

    mutating func handle(_ event: Event) -> [Effect] {
        guard !isFinished else { return [] }

        switch event {
        case .tick(let changes):
            // The debounce: a build starts on the first quiet tick after a
            // change, so a burst of writes across ticks becomes one build.
            if !changes.isEmpty {
                dirty = true
                return []
            }
            guard dirty, phase != .building else { return [] }
            dirty = false
            phase = .building
            return [.startBuild]

        case .buildFinished(let succeeded, let duration):
            let elapsed = Self.format(duration)
            if succeeded {
                let verb = hasBuilt ? "rebuilt" : "built"
                hasBuilt = true
                serverRunning = true
                phase = .serving
                return [.print("\(verb) in \(elapsed)"), .restartServer]
            }
            if serverRunning {
                phase = .serving
                return [.print("build failed after \(elapsed) — still serving the previous build")]
            }
            phase = .failed
            return [.print("build failed after \(elapsed) — nothing to serve yet; save a change to rebuild")]

        case .serverExited(let status):
            guard serverRunning else { return [] }
            serverRunning = false
            if phase == .serving { phase = .idle }
            // No automatic relaunch: a crash-looping server would spam.
            return [.print("server exited (status \(status)); waiting for a change to rebuild")]

        case .shutdownRequested:
            isFinished = true
            return [.stopChildren]
        }
    }

    /// `84.2s` — one decimal place, rounded. `docs/issues/m0/04-m0-demo-script.md`
    /// (#27) greps `built in ` / `rebuilt in `, so keep the shape stable.
    static func format(_ duration: Duration) -> String {
        let (seconds, attoseconds) = duration.components
        let tenths = seconds * 10 + (attoseconds + 50_000_000_000_000_000) / 100_000_000_000_000_000
        return "\(tenths / 10).\(tenths % 10)s"
    }
}

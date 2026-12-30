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
        /// Carries the generation the runner launched it with; a mismatch is
        /// a server this loop already asked to be replaced, and is ignored.
        /// `takenPort` is the port another program holds, when that is why
        /// the server could not start.
        case serverExited(generation: Int, status: Int32, takenPort: UInt16? = nil)
        case shutdownRequested
    }

    enum Effect: Equatable {
        case startBuild
        /// Stop the current server, if any, and launch the fresh binary,
        /// tagging its exit with this generation.
        case restartServer(generation: Int)
        case print(String)
        case stopChildren
    }

    private(set) var phase: Phase = .idle
    /// A change has been seen that no started build includes yet.
    private(set) var dirty = false
    /// Shutdown was requested; every later event is ignored.
    private(set) var isFinished = false
    /// Incremented per launch; a server exit tagged with an older value is
    /// one the runner itself replaced, not a crash of the current server.
    private(set) var generation = 0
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
                generation += 1
                return [.print("\(verb) in \(elapsed)"), .restartServer(generation: generation)]
            }
            if serverRunning {
                phase = .serving
                return [.print("build failed after \(elapsed) — still serving the previous build")]
            }
            phase = .failed
            return [.print("build failed after \(elapsed) — nothing to serve yet; save a change to rebuild")]

        case .serverExited(let exited, let status, let takenPort):
            guard serverRunning, exited == generation else { return [] }
            serverRunning = false
            if phase == .serving { phase = .idle }
            // No automatic relaunch: a crash-looping server would spam.
            if let takenPort {
                return [.print(Self.portTaken(takenPort))]
            }
            return [.print("server exited (status \(status)); waiting for a change to rebuild")]

        case .shutdownRequested:
            isFinished = true
            return [.stopChildren]
        }
    }

    /// The line for a port another program holds. The app's own log above it
    /// has only the system's words for this (`Address already in use`).
    static func portTaken(_ port: UInt16) -> String {
        "port \(port) is in use by another program, so the app did not start — "
            + "stop that program, then run `cumulus dev` again"
    }

    /// `84.2s` — one decimal place, rounded. The output contract, including
    /// `built in ` / `rebuilt in `, is recorded in `docs/cli/dev-output.md`
    /// (#27 greps it), so keep the shape stable.
    static func format(_ duration: Duration) -> String {
        let (seconds, attoseconds) = duration.components
        let tenths = seconds * 10 + (attoseconds + 50_000_000_000_000_000) / 100_000_000_000_000_000
        return "\(tenths / 10).\(tenths % 10)s"
    }
}

import Foundation
import Synchronization

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// A process `cumulus dev` supervises — the app's server or Tailwind's
/// watcher. Rails analogue: one line of `Procfile.dev` under Foreman.
///
/// Its stdout and stderr are inherited, so the child's logs reach the
/// terminal as it writes them. `Process` is not `Sendable`; it lives inside
/// the `Mutex` and never escapes a `withLock` closure, and the lock is never
/// held while waiting for the child to exit.
///
/// Stopping always waits for the exit: the next server must be able to bind
/// the port the old one held, and Ctrl-C must leave no child behind. Signals
/// are never blocked with `pthread_sigmask` — children inherit the mask, and
/// a blocked mask was seen to hang a later wait on Linux.
final class ChildProcess: Sendable {
    private struct State {
        var process: Process
        var started = false
        var stopRequested = false
        var exited = false
        var terminationReason: Process.TerminationReason?
    }

    let label: String
    private let state: Mutex<State>
    /// Signalled once, by the termination handler, after `onExit` returns.
    private let exitSignal = DispatchSemaphore(value: 0)

    init(label: String, executable: URL, arguments: [String], currentDirectory: URL) {
        self.label = label
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        self.state = Mutex(State(process: process))
    }

    /// Whether the child was started and has not exited yet.
    var isRunning: Bool {
        state.withLock { $0.started && !$0.exited }
    }

    /// How the child ended (`.exit` or `.uncaughtSignal`), once it has.
    var terminationReason: Process.TerminationReason? {
        state.withLock { $0.terminationReason }
    }

    /// Launches the child. `onExit` runs once, on an arbitrary thread, with
    /// the exit status (or the signal number, for a child killed by one) —
    /// including when the exit was caused by `stop`.
    func start(onExit: @escaping @Sendable (Int32) -> Void) throws {
        try state.withLock { state in
            guard !state.started else { return }
            state.process.terminationHandler = { [self] process in
                let status = process.terminationStatus
                let reason = process.terminationReason
                self.state.withLock {
                    $0.exited = true
                    $0.terminationReason = reason
                    // Breaks the process → handler → self → process cycle.
                    $0.process.terminationHandler = nil
                }
                onExit(status)
                self.exitSignal.signal()
            }
            try state.process.run()
            state.started = true
        }
    }

    /// Sends SIGTERM, waits up to `gracePeriod`, then SIGKILLs, and returns
    /// only once the child has exited. A no-op for a child that never
    /// started, already exited, or is being stopped already.
    func stop(gracePeriod: Duration) {
        let pid: pid_t? = state.withLock { state in
            guard state.started, !state.stopRequested, !state.exited else { return nil }
            state.stopRequested = true
            // `terminate()` on a process that is not running raises on macOS.
            if state.process.isRunning { state.process.terminate() }
            return state.process.processIdentifier
        }
        guard let pid else { return }

        let (seconds, attoseconds) = gracePeriod.components
        let milliseconds = Int(seconds) * 1_000 + Int(attoseconds / 1_000_000_000_000_000)
        if exitSignal.wait(timeout: .now() + .milliseconds(milliseconds)) == .timedOut {
            kill(pid, SIGKILL)
            exitSignal.wait()
        }
        // Already exited by now; this only makes Foundation's own
        // bookkeeping agree before the caller moves on.
        state.withLock { $0.process.waitUntilExit() }
    }
}

/// Runs `process` to completion and returns its exit status.
///
/// `Process.waitUntilExit()` must not be the *first* thing that waits on a
/// child: on Linux (swift-corelibs-foundation, probed in `swift:6.2-noble`)
/// calling it straight after `run()` never returns — the child exits, is
/// reaped, and the run loop the implementation spins keeps polling. Waiting
/// on the termination handler first works on both platforms, so every wait
/// in `cumulus dev` goes through this function or `ChildProcess.stop`, which
/// does the same thing.
func runToCompletion(_ process: Process, whileRunning: () -> Void = {}) throws -> Int32 {
    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    try process.run()
    whileRunning()
    exited.wait()
    process.waitUntilExit()
    process.terminationHandler = nil
    return process.terminationStatus
}

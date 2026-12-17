import Dispatch
import Foundation
import Synchronization

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// Runs one executable as a child process for the variant builder (ADR 0069
/// decision 1, ADR 0084): an argument array, never a shell string; an
/// environment that replaces the server's, never merges with it; stdout
/// discarded and stderr written to a file, not a pipe, so a chatty child has
/// nothing to fill and cannot deadlock.
///
/// The async form never blocks a thread. The `Process` is made and started
/// inside a checked continuation that its `terminationHandler` resumes,
/// the shape `Tests/CumulusTestSubprocess/TestSubprocess.swift` proves on
/// macOS and Linux. Never `waitUntilExit()` first: as the first wait on a
/// child it hangs on Linux (`Sources/cumulus/Subprocess.swift`).
///
/// The child inherits the server's signal dispositions; NIO ignores
/// `SIGPIPE`, which a child writing only to files never meets.
enum ChildCommand {
    /// How a child ended.
    enum Outcome: Sendable, Equatable {
        /// It exited with `status`.
        case exited(status: Int32)
        /// A signal ended it, and not the builder's timeout kill.
        case signalled(signal: Int32)
        /// It ran past the timeout and was killed with `SIGKILL`.
        case timedOut
        /// It never started: the executable is missing or not executable,
        /// or the stderr file could not be opened.
        case spawnFailed(reason: String)
    }

    /// Runs `executable` with `arguments` and exactly `environment`, stderr
    /// to `standardError` (created or truncated, mode `0600`; `nil`
    /// discards it), and suspends until it ends. Past `timeout` the child
    /// is sent `SIGKILL` and the outcome is ``Outcome/timedOut``.
    ///
    /// The timer is a `DispatchQueue.global()` item that holds only the
    /// child's pid: `Process` is not `Sendable`. A shared ``Tracker`` makes
    /// "exited" and "timed out" exclusive. One window remains: between the
    /// kernel reaping the child and the termination handler taking the lock,
    /// a few microseconds, the timer could signal a pid the kernel has
    /// already handed to a new process. It is the price of not sharing the
    /// `Process` with the timer, and needs the pid to be reused in that
    /// window.
    static func run(
        _ executable: String, arguments: [String], environment: [String: String], standardError: String?,
        timeout: Duration
    ) async -> Outcome {
        var errorHandle: FileHandle?
        if let standardError {
            let descriptor = open(standardError, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else {
                return .spawnFailed(reason: "\(standardError): \(String(cString: strerror(errno)))")
            }
            errorHandle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        }
        // Only a handle opened here is closed: never the shared null device.
        defer { try? errorHandle?.close() }
        let tracker = Tracker()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errorHandle ?? FileHandle.nullDevice
            process.terminationHandler = { finished in
                let timedOut = tracker.markExited()
                if timedOut {
                    continuation.resume(returning: .timedOut)
                } else if finished.terminationReason == .uncaughtSignal {
                    continuation.resume(returning: .signalled(signal: finished.terminationStatus))
                } else {
                    continuation.resume(returning: .exited(status: finished.terminationStatus))
                }
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: .spawnFailed(reason: "\(executable): \(error)"))
                return
            }
            let pid = process.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout.dispatchInterval) {
                if tracker.markTimedOut() { kill(pid, SIGKILL) }
            }
        }
    }

    /// Runs `executable` with `arguments` and exactly `environment`,
    /// discarding its output, and **blocks the calling thread** until it
    /// ends or `timeout` passes (then `SIGKILL`). For the boot check only:
    /// `didBoot` is synchronous, and `vips --version` takes milliseconds.
    /// The wait is the termination handler's semaphore, as
    /// `Sources/CumulusAssets/Tailwind.swift` waits.
    static func runBlocking(
        _ executable: String, arguments: [String], environment: [String: String], timeout: Duration
    ) -> Outcome {
        let ended = DispatchSemaphore(value: 0)
        let result = Ended()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { finished in
            let outcome: Outcome =
                finished.terminationReason == .uncaughtSignal
                ? .signalled(signal: finished.terminationStatus)
                : .exited(status: finished.terminationStatus)
            result.outcome.withLock { $0 = outcome }
            ended.signal()
        }
        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            return .spawnFailed(reason: "\(executable): \(error)")
        }
        if ended.wait(timeout: .now() + timeout.dispatchInterval) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            ended.wait()
            return .timedOut
        }
        return result.outcome.withLock { $0 } ?? .exited(status: process.terminationStatus)
    }

    /// The first `limit` bytes of the file at `path` as text (invalid UTF-8
    /// repaired), or `""`.
    static func head(of path: String, limit: Int = 4096) -> String {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return "" }
        defer { close(descriptor) }
        var bytes = [UInt8](repeating: 0, count: limit)
        let count = bytes.withUnsafeMutableBytes { read(descriptor, $0.baseAddress!, limit) }
        guard count > 0 else { return "" }
        return String(decoding: bytes[0..<count], as: UTF8.self)
    }

    /// How a blocking run's child ended, set by its termination handler.
    private final class Ended: Sendable {
        let outcome = Mutex<Outcome?>(nil)
    }

    /// Whether the child has exited or been timed out, whichever came
    /// first. Its only stored state is a `Mutex`, so it is `Sendable`.
    private final class Tracker: Sendable {
        private enum State {
            case running, exited, timedOut
        }

        private let state = Mutex(State.running)

        /// Marks the child exited; returns whether the timeout came first.
        func markExited() -> Bool {
            state.withLock { state in
                if state == .timedOut { return true }
                state = .exited
                return false
            }
        }

        /// Marks the child timed out if it is still running; returns
        /// whether it was (and so should be killed).
        func markTimedOut() -> Bool {
            state.withLock { state in
                guard state == .running else { return false }
                state = .timedOut
                return true
            }
        }
    }
}

extension Duration {
    /// This duration as a Dispatch interval, in whole milliseconds.
    fileprivate var dispatchInterval: DispatchTimeInterval {
        let (seconds, attoseconds) = components
        return .milliseconds(Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000))
    }
}

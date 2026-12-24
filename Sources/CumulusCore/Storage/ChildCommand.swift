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
/// It calls `posix_spawn` itself instead of Foundation's `Process`, which on
/// Linux crashes the whole server (#562): `Process.run()` lists
/// `/proc/self/fd` and copies 256 bytes out of each directory entry, past the
/// end of `readdir`'s 32 KiB buffer once the process holds about 1,350
/// descriptors, and dies with `SIGSEGV` when the next page is not mapped. A
/// server reaches that count with open connections alone. Fixed upstream in
/// swiftlang/swift-corelibs-foundation#5472, which ships in Swift 6.5 and in
/// no 6.2, 6.3 or 6.4 release up to 6.4.4. Here nothing lists descriptors:
/// the C library closes everything above stderr in the child
/// (``closeInherited(_:_:)``).
///
/// Each child is waited for on a thread of its own, so the async form blocks
/// no thread of the cooperative pool; the builder runs two children at once.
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
    /// A shared ``Tracker`` makes "exited" and "timed out" exclusive, and the
    /// child is reaped only after it is marked exited: the timer never signals
    /// a pid the kernel has handed to another process.
    static func run(
        _ executable: String, arguments: [String], environment: [String: String], standardError: String?,
        timeout: Duration
    ) async -> Outcome {
        var errorDescriptor: Int32?
        if let standardError {
            let descriptor = open(standardError, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else {
                return .spawnFailed(reason: "\(standardError): \(String(cString: strerror(errno)))")
            }
            errorDescriptor = descriptor
        }
        defer { if let errorDescriptor { close(errorDescriptor) } }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
            start(
                executable, arguments: arguments, environment: environment, standardError: errorDescriptor,
                timeout: timeout
            ) { continuation.resume(returning: $0) }
        }
    }

    /// Runs `executable` with `arguments` and exactly `environment`,
    /// discarding its output, and **blocks the calling thread** until it
    /// ends or `timeout` passes (then `SIGKILL`). For the boot check only:
    /// `didBoot` is synchronous, and `vips --version` takes milliseconds.
    static func runBlocking(
        _ executable: String, arguments: [String], environment: [String: String], timeout: Duration
    ) -> Outcome {
        let ended = DispatchSemaphore(value: 0)
        let result = Mutex<Outcome?>(nil)
        start(
            executable, arguments: arguments, environment: environment, standardError: nil, timeout: timeout
        ) { outcome in
            result.withLock { $0 = outcome }
            ended.signal()
        }
        ended.wait()
        return result.withLock { $0 } ?? .spawnFailed(reason: "\(executable): no outcome")
    }

    /// Starts the child and returns; `onEnd` is called once with how it
    /// ended, on another thread, or before `start` returns when it could not
    /// be started.
    private static func start(
        _ executable: String, arguments: [String], environment: [String: String], standardError: Int32?,
        timeout: Duration, onEnd: @escaping @Sendable (Outcome) -> Void
    ) {
        let pid: pid_t
        switch spawn(executable, arguments: arguments, environment: environment, standardError: standardError)
        {
        case .success(let started): pid = started
        case .failure(let failure):
            onEnd(.spawnFailed(reason: "\(executable): \(String(cString: strerror(failure.code)))"))
            return
        }
        let tracker = Tracker()
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout.dispatchInterval) {
            tracker.timeOut { kill(pid, SIGKILL) }
        }
        Thread.detachNewThread {
            // Wait without reaping (`WNOWAIT`): until `waitpid` below, the
            // pid stays this child's and the timer may still signal it.
            var info = siginfo_t()
            while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) == -1, errno == EINTR {}
            let timedOut = tracker.markExited()
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1, errno == EINTR {}
            // `WIFSIGNALED` and `WEXITSTATUS` are macros Swift cannot import:
            // the low seven bits are the signal, the next byte the status.
            let signal = status & 0x7f
            if timedOut {
                onEnd(.timedOut)
            } else if signal != 0 {
                onEnd(.signalled(signal: signal))
            } else {
                onEnd(.exited(status: (status >> 8) & 0xff))
            }
        }
    }

    /// The `errno` value a spawn call returned.
    private struct SpawnError: Error {
        var code: Int32
    }

    /// `posix_spawn`s `executable` in a process group of its own, as
    /// Foundation does: stdin and stdout `/dev/null`, stderr `standardError`
    /// or `/dev/null`, and no other descriptor of the server's.
    private static func spawn(
        _ executable: String, arguments: [String], environment: [String: String], standardError: Int32?
    ) -> Result<pid_t, SpawnError> {
        #if canImport(Darwin)
            var actions: posix_spawn_file_actions_t?
            var attributes: posix_spawnattr_t?
        #else
            var actions = posix_spawn_file_actions_t()
            var attributes = posix_spawnattr_t()
        #endif
        var code = posix_spawn_file_actions_init(&actions)
        guard code == 0 else { return .failure(SpawnError(code: code)) }
        defer { posix_spawn_file_actions_destroy(&actions) }
        code = posix_spawnattr_init(&attributes)
        guard code == 0 else { return .failure(SpawnError(code: code)) }
        defer { posix_spawnattr_destroy(&attributes) }

        // stderr first: opening 0 and 1 could replace its descriptor.
        if let standardError {
            code = posix_spawn_file_actions_adddup2(&actions, standardError, STDERR_FILENO)
        } else {
            code = posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        }
        if code == 0 {
            code = posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        }
        if code == 0 {
            code = posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        }
        if code == 0 { code = closeInherited(&actions, &attributes) }
        guard code == 0 else { return .failure(SpawnError(code: code)) }

        var argv: [UnsafeMutablePointer<CChar>?] = ([executable] + arguments).map { strdup($0) }
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") }
        argv.append(nil)
        envp.append(nil)
        defer { for pointer in argv + envp { free(pointer) } }
        var pid = pid_t()
        code = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        return code == 0 ? .success(pid) : .failure(SpawnError(code: code))
    }

    // Each platform's way to leave the server's other descriptors out of the
    // child, and the spawn flags that go with it. Returns 0 or an `errno`.
    #if canImport(Darwin)
        private static func closeInherited(
            _ actions: inout posix_spawn_file_actions_t?, _ attributes: inout posix_spawnattr_t?
        ) -> Int32 {
            posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        }
    #else
        private static func closeInherited(
            _ actions: inout posix_spawn_file_actions_t, _ attributes: inout posix_spawnattr_t
        ) -> Int32 {
            #if canImport(Glibc)
                // glibc 2.34 or later: one `close_range`, no listing.
                let code = posix_spawn_file_actions_addclosefrom_np(&actions, STDERR_FILENO + 1)
                guard code == 0 else { return code }
            #endif
            // musl has no such action: there the child is left what was not
            // opened with `O_CLOEXEC`.
            return posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
        }
    #endif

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

        /// Marks the child timed out and calls `kill`, unless it has exited.
        /// `kill` runs under the lock, so before the child is reaped.
        func timeOut(kill: () -> Void) {
            state.withLock { state in
                guard state == .running else { return }
                state = .timedOut
                kill()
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

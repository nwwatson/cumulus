import CumulusAssets
import Foundation
import Synchronization

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// The impure half of `cumulus dev`: polls the tree, owns the child
/// processes and the signal handlers, and executes what `DevLoop` decides.
/// Kept thin on purpose — the rules live in `DevLoop`, where they are tested.
///
/// The loop is synchronous: a build runs on the loop's own thread, so a
/// change saved during a build is simply seen by the next poll.
struct DevRunner {
    let app: URL
    /// How the app is built. `Builder` in production; `DevRunnerTests`
    /// scripts it so the loop runs without SwiftPM.
    let builder: any AppBuilding
    /// The poll period, and so the debounce: a build starts on the first
    /// poll that sees no change after one that did. Shortening it splits
    /// editors' write-then-rename saves into two builds.
    var pollInterval: Duration = .milliseconds(500)
    /// How long a stopped child gets between SIGTERM and SIGKILL.
    /// Thirty seconds: `App serve` gives running jobs 8 seconds before it
    /// cancels them and puts them back, then the HTTP server waits up to 10
    /// seconds for requests in flight (ADR 0040 §7). A clean stop with a job
    /// running took about 9 seconds in the #304 probes (one with none is
    /// near-instant); the worst case, with MongoDB silent, is 22 seconds
    /// (#345). A server killed sooner leaves its jobs claimed until their
    /// leases expire. It is also the generated compose file's
    /// `stop_grace_period`, so a restart here behaves as a deploy does.
    var gracePeriod: Duration = .seconds(30)
    /// The port `App serve` uses when it is not told another.
    var port = PortProbe.defaultPort

    init(app: URL, builder: (any AppBuilding)? = nil) {
        self.app = app
        self.builder = builder ?? Builder(app: app)
    }

    /// What other threads (signal handlers, termination handlers) report to
    /// the loop. They only ever push here.
    enum Message: Equatable, Sendable {
        case shutdown
        case serverExited(generation: Int, status: Int32)
        case tailwindExited(status: Int32)
    }

    final class Inbox: Sendable {
        private let messages = Mutex<[Message]>([])

        func push(_ message: Message) {
            messages.withLock { $0.append(message) }
        }

        func drain() -> [Message] {
            messages.withLock { messages in
                let drained = messages
                messages.removeAll()
                return drained
            }
        }
    }

    func run() throws {
        let inbox = Inbox()
        // Must be the first thing that happens: nothing may be spawned before
        // the sources are registered (see `installSignalHandlers`).
        let signalSources = Self.installSignalHandlers { inbox.push(.shutdown) }
        defer { signalSources.forEach { $0.cancel() } }
        try loop(inbox)
    }

    /// The loop proper, with the inbox injected so tests can drive it without
    /// signals: they push messages a handler would have pushed.
    func loop(_ inbox: Inbox) throws {
        var loop = DevLoop()
        var server: ChildProcess?
        let tailwind = startTailwind(inbox)
        defer {
            server?.stop(gracePeriod: gracePeriod)
            tailwind?.stop(gracePeriod: gracePeriod)
        }

        var snapshot = takeSnapshot()
        var pending = loop.start()

        /// Turns what other threads reported into loop events. The
        /// generation filter lives in `DevLoop`, not here.
        func dispatch(_ messages: [Message]) -> [DevLoop.Effect] {
            messages.flatMap { message -> [DevLoop.Effect] in
                switch message {
                case .shutdown:
                    return loop.handle(.shutdownRequested)
                case .serverExited(let generation, let status):
                    // The server is gone, so a taken port is another program's.
                    let takenPort = status != 0 && PortProbe.isTaken(port) ? port : nil
                    return loop.handle(
                        .serverExited(generation: generation, status: status, takenPort: takenPort))
                case .tailwindExited(let status):
                    Self.say("tailwind exited (status \(status)); continuing without it")
                    return []
                }
            }
        }

        while true {
            while !pending.isEmpty {
                switch pending.removeFirst() {
                case .print(let line):
                    Self.say(line)

                case .startBuild:
                    let result = try builder.build()
                    // Anything reported during the build is acted on before
                    // its result: a Ctrl-C ends the loop here (and `DevLoop`
                    // then drops the `buildFinished` below) rather than one
                    // poll later, and a server that died is reported first.
                    pending += dispatch(inbox.drain())
                    // Re-snapshot so the build's own writes to watched files
                    // are absorbed; anything else that changed was saved
                    // during the build and still needs a rebuild.
                    let after = takeSnapshot()
                    let changedDuringBuild = Self.changesDuringBuild(before: snapshot, after: after)
                    snapshot = after
                    pending += loop.handle(
                        .buildFinished(succeeded: result.succeeded, duration: result.duration))
                    if !changedDuringBuild.isEmpty {
                        pending += loop.handle(.tick(changes: changedDuringBuild))
                    }

                case .restartServer(let launched):
                    server?.stop(gracePeriod: gracePeriod)
                    let binary: URL
                    do {
                        binary = try builder.binaryPath()
                    } catch {
                        // Ctrl-C reaches `swift build --show-bin-path` through
                        // the process group too; a failure while shutdown is
                        // pending is not news.
                        pending += dispatch(inbox.drain())
                        if loop.isFinished { continue }
                        throw error
                    }
                    let child = ChildProcess(
                        label: "App", executable: binary, arguments: ["serve"], currentDirectory: app)
                    try child.start { status in
                        inbox.push(.serverExited(generation: launched, status: status))
                    }
                    server = child

                case .stopChildren:
                    server?.stop(gracePeriod: gracePeriod)
                    tailwind?.stop(gracePeriod: gracePeriod)
                }
            }
            if loop.isFinished { return }

            Thread.sleep(forTimeInterval: Self.seconds(pollInterval))

            pending += dispatch(inbox.drain())

            let current = takeSnapshot()
            pending += loop.handle(.tick(changes: FileSnapshot.changes(from: snapshot, to: current)))
            snapshot = current
        }
    }

    /// What a build left behind that still needs another build. `swift build`
    /// rewrites `Package.resolved` on first resolve, so a change to it
    /// *during a build* is the build's own; a change to it between polls is
    /// still a user edit and still rebuilds.
    static func changesDuringBuild(before: FileSnapshot, after: FileSnapshot) -> [String] {
        FileSnapshot.changes(from: before, to: after).filter { $0 != "Package.resolved" }
    }

    private func takeSnapshot() -> FileSnapshot {
        // `take` skips entries that vanish mid-walk; a failure here would
        // only mean an unreadable tree, which the next poll retries.
        (try? FileSnapshot.take(
            root: app, watching: FileSnapshot.watchedPaths, excluding: FileSnapshot.excludedPaths))
            ?? FileSnapshot(entries: [:])
    }

    /// Starts Tailwind's watcher when the app has an entry stylesheet and a
    /// usable binary can be found; otherwise says why not, once, and carries
    /// on.
    private func startTailwind(_ inbox: Inbox) -> ChildProcess? {
        guard let input = Tailwind.configuration(in: app) else { return nil }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let binary: URL
        do {
            binary = try Tailwind.locateUsable(in: app, path: path)
        } catch {
            Self.say(Self.tailwindSkipped(because: error))
            return nil
        }
        let command = Tailwind.watchCommand(binary: binary, input: input, output: Tailwind.output(in: app))
        let child = ChildProcess(
            label: "tailwind", executable: binary, arguments: Array(command.dropFirst()),
            currentDirectory: app)
        do {
            try child.start { status in inbox.push(.tailwindExited(status: status)) }
        } catch {
            Self.say("tailwind: could not start \(binary.path) (\(error)); continuing without it")
            return nil
        }
        Self.say("tailwind: watching \(Tailwind.entryPath) into \(Tailwind.outputPath)")
        return child
    }

    /// The one line that says why no CSS is built. Its wording is recorded
    /// verbatim in `docs/cli/dev-output.md` and pinned by `DevRunnerTests`.
    static func tailwindSkipped(because error: any Error) -> String {
        if case AssetError.tailwindNotFound = error {
            return "tailwind: no tailwindcss binary in bin/ or on PATH; skipping CSS "
                + "(install the standalone CLI to build \(Tailwind.outputPath))"
        }
        return "tailwind: \(error); skipping CSS"
    }

    /// SIGINT (Ctrl-C) and SIGTERM (a script) request shutdown. `SIG_IGN`
    /// is set first so a signal arriving before the source is registered
    /// does not kill the process (on macOS the kqueue source never changes
    /// the disposition, so the ignore is what keeps us alive). On Linux
    /// swift-corelibs-foundation does not reset dispositions in children,
    /// so a child spawned while `SIGTERM` is ignored ignores it too and
    /// every `stop()` would escalate to SIGKILL. What saves us is that
    /// libdispatch on Linux installs its own `sigaction` handler when the
    /// source is *registered* (asynchronously, ~1 ms after `resume()`),
    /// and handlers reset to default on exec. Hence the two rules this
    /// function enforces and `DevRunnerTests` pins: (1) it returns only
    /// after every source is registered, so nothing spawned afterwards
    /// inherits `SIG_IGN`; (2) it must be the first thing `run()` does —
    /// no child before it. Also: never block signals with
    /// `pthread_sigmask` (children inherit the mask), and never install
    /// these twice in one process (libdispatch registers its handler once
    /// per signal; a second `SIG_IGN` sticks).
    static func installSignalHandlers(onSignal: @escaping @Sendable () -> Void) -> [any DispatchSourceSignal]
    {
        let queue = DispatchQueue(label: "cumulus.dev.signals")
        return [SIGINT, SIGTERM].map { signalNumber in
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: queue)
            source.setEventHandler { onSignal() }
            let registered = DispatchSemaphore(value: 0)
            source.setRegistrationHandler { registered.signal() }
            source.resume()
            // Bounded, so a libdispatch that never calls back cannot hang
            // startup; on timeout we are no worse off than before the wait.
            _ = registered.wait(timeout: .now() + .seconds(1))
            return source
        }
    }

    /// Writes a line unbuffered, so it interleaves correctly with the
    /// children's output even when stdout is a pipe (the #27 demo script).
    private static func say(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        let (seconds, attoseconds) = duration.components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}

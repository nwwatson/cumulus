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
    /// The poll period, and so the debounce: a build starts on the first
    /// poll that sees no change after one that did. Shortening it splits
    /// editors' write-then-rename saves into two builds.
    var pollInterval: Duration = .milliseconds(500)
    var gracePeriod: Duration = .seconds(5)

    /// What other threads (signal handlers, termination handlers) report to
    /// the loop. They only ever push here.
    private enum Message: Equatable, Sendable {
        case shutdown
        case serverExited(generation: Int, status: Int32)
        case tailwindExited(status: Int32)
    }

    private final class Inbox: Sendable {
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

        var shutdownPending: Bool {
            messages.withLock { $0.contains(.shutdown) }
        }
    }

    func run() throws {
        let inbox = Inbox()
        let signalSources = Self.installSignalHandlers(inbox)
        defer { signalSources.forEach { $0.cancel() } }

        let builder = Builder(app: app)
        var loop = DevLoop()
        var server: ChildProcess?
        // Each launch gets a generation, so the exit of a server the runner
        // itself replaced is not mistaken for a crash of the current one.
        var generation = 0
        let tailwind = startTailwind(inbox)
        defer {
            server?.stop(gracePeriod: gracePeriod)
            tailwind?.stop(gracePeriod: gracePeriod)
        }

        var snapshot = takeSnapshot()
        var pending = loop.start()

        while true {
            while !pending.isEmpty {
                switch pending.removeFirst() {
                case .print(let line):
                    Self.say(line)

                case .startBuild:
                    let result = try builder.build()
                    // Ctrl-C reaches `swift build` too; its failure is not news.
                    if inbox.shutdownPending { continue }
                    // Re-snapshot so the build's own writes to watched files
                    // (`swift build` rewrites Package.resolved on first
                    // resolve) are absorbed; anything else that changed was
                    // saved during the build and still needs one.
                    let after = takeSnapshot()
                    let changedDuringBuild = FileSnapshot.changes(from: snapshot, to: after)
                        .filter { $0 != "Package.resolved" }
                    snapshot = after
                    pending += loop.handle(
                        .buildFinished(succeeded: result.succeeded, duration: result.duration))
                    if !changedDuringBuild.isEmpty {
                        pending += loop.handle(.tick(changes: changedDuringBuild))
                    }

                case .restartServer:
                    server?.stop(gracePeriod: gracePeriod)
                    let binary = try builder.binaryPath()
                    generation += 1
                    let launched = generation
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

            let messages = inbox.drain()
            if messages.contains(.shutdown) {
                pending = loop.handle(.shutdownRequested)
                continue
            }
            for message in messages {
                switch message {
                case .serverExited(let exited, let status) where exited == generation:
                    pending += loop.handle(.serverExited(status: status))
                case .tailwindExited(let status):
                    Self.say("tailwind exited (status \(status)); continuing without it")
                case .serverExited, .shutdown:
                    break
                }
            }

            let current = takeSnapshot()
            pending += loop.handle(.tick(changes: FileSnapshot.changes(from: snapshot, to: current)))
            snapshot = current
        }
    }

    private func takeSnapshot() -> FileSnapshot {
        // `take` skips entries that vanish mid-walk; a failure here would
        // only mean an unreadable tree, which the next poll retries.
        (try? FileSnapshot.take(
            root: app, watching: FileSnapshot.watchedPaths, excluding: FileSnapshot.excludedPaths))
            ?? FileSnapshot(entries: [:])
    }

    /// Starts Tailwind's watcher when the app has an entry stylesheet and a
    /// binary can be found; otherwise says why not, once, and carries on.
    private func startTailwind(_ inbox: Inbox) -> ChildProcess? {
        guard let input = Tailwind.configuration(in: app) else { return nil }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        guard let binary = Tailwind.locate(in: app, path: path) else {
            Self.say(
                "tailwind: no tailwindcss binary in bin/ or on PATH; skipping CSS "
                    + "(install the standalone CLI to build \(Tailwind.outputPath))")
            return nil
        }
        let command = Tailwind.command(binary: binary, input: input, output: Tailwind.output(in: app))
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

    /// SIGINT (Ctrl-C) and SIGTERM (a script) request shutdown. The default
    /// action is ignored first so the dispatch source is the only handler —
    /// the same pattern Vapor's `serve` uses. Signals are not blocked with
    /// `pthread_sigmask`: children inherit the mask.
    private static func installSignalHandlers(_ inbox: Inbox) -> [any DispatchSourceSignal] {
        let queue = DispatchQueue(label: "cumulus.dev.signals")
        return [SIGINT, SIGTERM].map { signalNumber in
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: queue)
            source.setEventHandler { inbox.push(.shutdown) }
            source.resume()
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

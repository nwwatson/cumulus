import CumulusAssets
import CumulusQueue
import CumulusTestSubprocess
import Foundation
import Synchronization
import Testing

@testable import cumulus_cli

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

@Suite("cumulus dev runner", .timeLimit(.minutes(1)))
struct DevRunnerTests {
    @Test("Package.resolved changed by the build is absorbed")
    func packageResolvedChangedByTheBuildIsAbsorbed() {
        let before = Self.snapshot(["Package.resolved": 1, "app/a.swift": 1])
        let resolvedOnly = Self.snapshot(["Package.resolved": 2, "app/a.swift": 1])
        let both = Self.snapshot(["Package.resolved": 2, "app/a.swift": 2])

        #expect(DevRunner.changesDuringBuild(before: before, after: resolvedOnly) == [])
        #expect(DevRunner.changesDuringBuild(before: before, after: both) == ["app/a.swift"])

        // The filter is post-build only: between polls, the same edit is a
        // user's and still rebuilds.
        #expect(FileSnapshot.changes(from: before, to: resolvedOnly) == ["Package.resolved"])
        #expect(FileSnapshot.changes(from: before, to: both) == ["Package.resolved", "app/a.swift"])
    }

    /// The wording is contract: `docs/cli/dev-output.md` records it.
    @Test("a missing or old Tailwind is one line that says why")
    func tailwindSkippedLines() {
        #expect(
            DevRunner.tailwindSkipped(because: AssetError.tailwindNotFound(path: "/usr/bin"))
                == "tailwind: no tailwindcss binary in bin/ or on PATH; skipping CSS "
                + "(install the standalone CLI to build app/assets/builds/tailwind.css)")
        #expect(
            DevRunner.tailwindSkipped(
                because: AssetError.tailwindTooOld(version: "3.4.19", binary: "/opt/bin/tailwindcss"))
                == "tailwind: /opt/bin/tailwindcss is Tailwind 3.4.19, but "
                + "app/assets/tailwind/application.css needs Tailwind 4 or later — download the "
                + "standalone CLI from https://github.com/tailwindlabs/tailwindcss/releases and save it "
                + "as bin/tailwindcss, which is used before PATH; skipping CSS")
    }

    @Test("shutdown during the build ends the loop without launching")
    func shutdownDuringTheBuildEndsTheLoop() async throws {
        let app = try Self.temporaryApp()
        defer { try? FileManager.default.removeItem(at: app) }
        let inbox = DevRunner.Inbox()
        let builder = ScriptedBuilder(
            build: {
                inbox.push(.shutdown); return (true, .seconds(1))
            },
            binaryPath: { URL(fileURLWithPath: "/x/App") })

        // `loop` blocks, so it runs off the cooperative pool (#379); `DevRunner`
        // is not `Sendable`, so it is built there too.
        try await onBlockingThread { try Self.runner(app: app, builder: builder).loop(inbox) }

        #expect(builder.buildCount == 1)
        #expect(builder.binaryPathCount == 0)
    }

    @Test("shutdown during --show-bin-path is quiet")
    func shutdownDuringShowBinPathIsQuiet() async throws {
        let app = try Self.temporaryApp()
        defer { try? FileManager.default.removeItem(at: app) }
        let inbox = DevRunner.Inbox()
        let builder = ScriptedBuilder(
            build: { (true, .seconds(1)) },
            binaryPath: {
                // Ctrl-C reached `swift build --show-bin-path` through the
                // process group; its failure is the shutdown, not an error.
                inbox.push(.shutdown)
                throw DevError.binaryNotFound("/x/App")
            })

        // `loop` blocks, so it runs off the cooperative pool (#379); `DevRunner`
        // is not `Sendable`, so it is built there too.
        try await onBlockingThread { try Self.runner(app: app, builder: builder).loop(inbox) }

        #expect(builder.binaryPathCount == 1)
    }

    @Test("a missing binary without shutdown is still an error")
    func missingBinaryWithoutShutdownStillThrows() async throws {
        let app = try Self.temporaryApp()
        defer { try? FileManager.default.removeItem(at: app) }
        let inbox = DevRunner.Inbox()
        let builder = ScriptedBuilder(
            build: { (true, .seconds(1)) },
            binaryPath: { throw DevError.binaryNotFound("/x/App") })

        // Off the cooperative pool (#379); `DevRunner` is built there.
        await #expect(throws: DevError.binaryNotFound("/x/App")) {
            try await onBlockingThread { try Self.runner(app: app, builder: builder).loop(inbox) }
        }
    }

    @Test("a source saved during the build queues exactly one more build")
    func sourceSavedDuringTheBuildQueuesOneMoreBuild() async throws {
        let app = try Self.temporaryApp()
        defer { try? FileManager.default.removeItem(at: app) }
        let inbox = DevRunner.Inbox()
        let builder = ScriptedBuilder(
            build: { count in
                if count == 1 {
                    try? "let x = 1\n".write(
                        to: app.appendingPathComponent("app/a.swift"), atomically: true, encoding: .utf8)
                } else {
                    inbox.push(.shutdown)
                }
                // Deliberately failed, so nothing is ever launched.
                return (false, .seconds(1))
            },
            binaryPath: { URL(fileURLWithPath: "/x/App") })

        // `loop` blocks, so it runs off the cooperative pool (#379); `DevRunner`
        // is not `Sendable`, so it is built there too.
        try await onBlockingThread { try Self.runner(app: app, builder: builder).loop(inbox) }

        #expect(builder.buildCount == 2)
        #expect(builder.binaryPathCount == 0)
    }

    @Test("only Package.resolved written during the build does not rebuild")
    func packageResolvedWrittenDuringTheBuildDoesNotRebuild() async throws {
        let app = try Self.temporaryApp()
        defer { try? FileManager.default.removeItem(at: app) }
        let inbox = DevRunner.Inbox()
        let builder = ScriptedBuilder(
            build: { _ in
                try? "{}\n".write(
                    to: app.appendingPathComponent("Package.resolved"), atomically: true, encoding: .utf8)
                return (false, .seconds(1))
            },
            binaryPath: { URL(fileURLWithPath: "/x/App") })
        // At a 20 ms poll a spurious rebuild would have started by ~40 ms.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { inbox.push(.shutdown) }

        // `loop` blocks, so it runs off the cooperative pool (#379); `DevRunner`
        // is not `Sendable`, so it is built there too.
        try await onBlockingThread { try Self.runner(app: app, builder: builder).loop(inbox) }

        #expect(builder.buildCount == 1)
    }

    @Test("children spawned after the signal handlers are installed still honour SIGTERM")
    func childrenSpawnedAfterInstallHonourSIGTERM() async throws {
        // The one and only test in this process that calls
        // `installSignalHandlers`: libdispatch on Linux installs its
        // `sigaction` handler once per signal per process, so a second
        // install would leave `SIG_IGN` in place permanently — for this test
        // and every later one. Do not add another.
        //
        // The whole sequence blocks (the install's registration wait, `stop`,
        // the semaphores), so it runs in order on one thread off the
        // cooperative pool (#379). The sources are not `Sendable` and never
        // leave it; the expectations stay on the test's task.
        let outcome = try await onBlockingThread {
            let signalled = DispatchSemaphore(value: 0)
            let sources = DevRunner.installSignalHandlers { signalled.signal() }
            defer {
                sources.forEach { $0.cancel() }
                signal(SIGINT, SIG_DFL)
                signal(SIGTERM, SIG_DFL)
            }

            // No sleep: `installSignalHandlers` returns only once the sources are
            // registered, so this child cannot inherit `SIG_IGN`.
            let statuses = Mutex<[Int32]>([])
            let cooperative = ChildProcessTests.shell(#"trap "exit 3" TERM; while true; do sleep 0.1; done"#)
            try cooperative.start { status in statuses.withLock { $0.append(status) } }
            // Let the shell install its trap before the SIGTERM arrives.
            Thread.sleep(forTimeInterval: 0.3)
            cooperative.stop(gracePeriod: .seconds(5))

            // The `sleep` lets the spawn settle: on Linux a self-directed signal
            // issued in the first instant after `posix_spawn` is unreliably
            // delivered (probed: the same script with no sleep survives, with
            // one it is killed), which is a property of corelibs' spawn path,
            // not of the disposition. A leaked `SIG_IGN` is not time-dependent,
            // so the delay costs this assertion nothing.
            let exited = DispatchSemaphore(value: 0)
            let selfSignalling = ChildProcessTests.shell("sleep 0.1; kill -TERM $$; echo survived; exit 9")
            try selfSignalling.start { _ in exited.signal() }
            let exitedInTime = exited.wait(timeout: .now() + .seconds(5)) == .success
            let reason = selfSignalling.terminationReason

            // The registration wait is what makes an immediate self-signal safe.
            kill(getpid(), SIGTERM)
            let signalledInTime = signalled.wait(timeout: .now() + .seconds(1)) == .success
            return (
                statuses: statuses.withLock { $0 }, exitedInTime: exitedInTime,
                reason: reason, signalledInTime: signalledInTime
            )
        }

        #expect(outcome.statuses == [3])
        #expect(outcome.exitedInTime)
        #expect(outcome.reason == .uncaughtSignal)
        #expect(outcome.signalledInTime)
    }

    @Test("the default grace period outlasts the queue's and the HTTP server's worst-case stop")
    func defaultGraceOutlastsTheWorstCaseStop() {
        let runner = DevRunner(app: URL(fileURLWithPath: "/x"))
        #expect(StopBudget.queue == .seconds(12))
        #expect(StopBudget.httpServer == .seconds(10))
        #expect(runner.gracePeriod >= StopBudget.worstCase + StopBudget.headroom)
    }

    @Test("a restart lets the old server finish stopping before the next one starts")
    func restartLetsTheOldServerFinishStopping() async throws {
        let app = try Self.temporaryApp()
        defer { try? FileManager.default.removeItem(at: app) }
        let script = app.appendingPathComponent("FakeApp")
        let log = app.appendingPathComponent("FakeApp.log")
        try await TestScript.write(
            """
            #!/bin/sh
            trap 'sleep 1; echo stopped >> "$0.log"; exit 0' TERM
            echo started >> "$0.log"
            while true; do sleep 0.1; done

            """, to: script)

        @Sendable func lines() -> [String] {
            ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
                .split(separator: "\n").map(String.init)
        }
        @Sendable func waitForStarts(_ count: Int, seconds: Double) {
            let deadline = Date().addingTimeInterval(seconds)
            while lines().filter({ $0 == "started" }).count < count, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }

        let inbox = DevRunner.Inbox()
        let builder = ScriptedBuilder(
            build: { count in
                if count == 1 {
                    try? "let x = 1\n".write(
                        to: app.appendingPathComponent("app/a.swift"), atomically: true, encoding: .utf8)
                } else {
                    waitForStarts(1, seconds: 10)
                }
                return (true, .seconds(1))
            },
            binaryPath: { script })
        Thread.detachNewThread {
            waitForStarts(2, seconds: 30)
            inbox.push(.shutdown)
        }

        // `loop` blocks, so it runs off the cooperative pool (#379); `DevRunner`
        // is not `Sendable`, so it is built there too.
        try await onBlockingThread {
            var runner = DevRunner(app: app, builder: builder)
            runner.pollInterval = .milliseconds(20)
            runner.gracePeriod = .seconds(5)
            try runner.loop(inbox)
        }

        #expect(lines() == ["started", "stopped", "started", "stopped"])
        #expect(builder.buildCount == 2)
        #expect(builder.binaryPathCount == 2)
    }

    @Test("the probe sees a port another socket listens on, and only while it does")
    func probeSeesATakenPort() throws {
        #if canImport(Glibc)
            let stream = Int32(SOCK_STREAM.rawValue)
        #else
            let stream = SOCK_STREAM
        #endif
        let descriptor = socket(AF_INET, stream, 0)
        try #require(descriptor >= 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = UInt32(0x7f00_0001).bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        // Port 0: the system picks a free one, read back with `getsockname`.
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, length) == 0 && listen(descriptor, 1) == 0
                    && getsockname(descriptor, $0, &length) == 0
            }
        }
        let port = UInt16(bigEndian: address.sin_port)
        let whileListening = PortProbe.isTaken(port)
        close(descriptor)

        try #require(bound)
        #expect(whileListening)
        #expect(!PortProbe.isTaken(port))
    }

    private static func runner(app: URL, builder: any AppBuilding) -> DevRunner {
        var runner = DevRunner(app: app, builder: builder)
        runner.pollInterval = .milliseconds(20)
        runner.gracePeriod = .seconds(1)
        return runner
    }

    private static func temporaryApp() throws -> URL {
        let app = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-dev-runner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: app.appendingPathComponent("app"), withIntermediateDirectories: true)
        try "// package\n".write(
            to: app.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        return app
    }

    private static func snapshot(_ sizes: [String: Int]) -> FileSnapshot {
        let epoch = Date(timeIntervalSince1970: 0)
        return FileSnapshot(entries: sizes.mapValues { FileSnapshot.Entry(modified: epoch, size: $0) })
    }
}

/// A build scripted by the test: no SwiftPM, no app, just the two answers
/// `DevRunner` asks for, with call counts.
private final class ScriptedBuilder: AppBuilding, Sendable {
    private let buildScript: @Sendable (Int) throws -> (succeeded: Bool, duration: Duration)
    private let binaryPathScript: @Sendable () throws -> URL
    private let builds = Mutex<Int>(0)
    private let binaryPaths = Mutex<Int>(0)

    init(
        build: @escaping @Sendable () throws -> (succeeded: Bool, duration: Duration),
        binaryPath: @escaping @Sendable () throws -> URL
    ) {
        self.buildScript = { _ in try build() }
        self.binaryPathScript = binaryPath
    }

    init(
        build: @escaping @Sendable (Int) throws -> (succeeded: Bool, duration: Duration),
        binaryPath: @escaping @Sendable () throws -> URL
    ) {
        self.buildScript = build
        self.binaryPathScript = binaryPath
    }

    var buildCount: Int { builds.withLock { $0 } }
    var binaryPathCount: Int { binaryPaths.withLock { $0 } }

    func build() throws -> (succeeded: Bool, duration: Duration) {
        let count = builds.withLock { count -> Int in
            count += 1
            return count
        }
        return try buildScript(count)
    }

    func binaryPath() throws -> URL {
        binaryPaths.withLock { $0 += 1 }
        return try binaryPathScript()
    }
}

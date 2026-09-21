import Foundation
import Synchronization
import Testing

@testable import cumulus_cli

@Suite("child process", .timeLimit(.minutes(1)))
struct ChildProcessTests {
    @Test("stop terminates a cooperative child and waits")
    func stopTerminatesACooperativeChild() throws {
        let statuses = Mutex<[Int32]>([])
        let child = Self.shell(#"trap "exit 3" TERM; while true; do sleep 0.1; done"#)
        try child.start { status in statuses.withLock { $0.append(status) } }
        #expect(child.isRunning)
        // Let the shell install its trap before the SIGTERM arrives.
        Thread.sleep(forTimeInterval: 0.3)

        child.stop(gracePeriod: .seconds(5))

        #expect(!child.isRunning)
        #expect(statuses.withLock { $0 } == [3])
    }

    @Test("stop escalates to SIGKILL after the grace period")
    func stopEscalatesToSIGKILL() throws {
        let child = Self.shell(#"trap "" TERM; while true; do sleep 0.1; done"#)
        try child.start { _ in }
        // Let the shell install its trap before the SIGTERM arrives.
        Thread.sleep(forTimeInterval: 0.3)

        let clock = ContinuousClock()
        let elapsed = clock.measure { child.stop(gracePeriod: .milliseconds(300)) }

        #expect(!child.isRunning)
        #expect(child.terminationReason == .uncaughtSignal)
        #expect(elapsed < .seconds(3))
    }

    @Test("stop is idempotent")
    func stopIsIdempotent() throws {
        let statuses = Mutex<[Int32]>([])
        let child = Self.shell("while true; do sleep 0.1; done")
        try child.start { status in statuses.withLock { $0.append(status) } }

        child.stop(gracePeriod: .seconds(5))
        let clock = ContinuousClock()
        let elapsed = clock.measure { child.stop(gracePeriod: .seconds(5)) }

        #expect(!child.isRunning)
        #expect(elapsed < .milliseconds(100))
        #expect(statuses.withLock { $0.count } == 1)
    }

    @Test("stop before start is a no-op")
    func stopBeforeStartIsANoOp() {
        let child = Self.shell("exit 0")
        child.stop(gracePeriod: .seconds(5))
        #expect(!child.isRunning)
    }

    @Test("onExit fires when the child exits on its own")
    func onExitFiresWhenTheChildExitsOnItsOwn() async throws {
        let child = Self.shell("exit 7")
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            do {
                try child.start { status in continuation.resume(returning: status) }
            } catch {
                continuation.resume(throwing: error)
            }
        }

        #expect(status == 7)
        #expect(!child.isRunning)
        // Stopping a child that already exited is a no-op.
        child.stop(gracePeriod: .seconds(5))
    }

    @Test("runToCompletion returns the status without hanging")
    func runToCompletionReturnsTheStatus() throws {
        // `Process.waitUntilExit()` on its own never returns on Linux; this
        // is the regression test for the wait `Builder` uses instead.
        #expect(try runToCompletion(Self.process("exit 5")) == 5)
        #expect(try runToCompletion(Self.process("exit 0")) == 0)
    }

    @Test("runToCompletion drains the child's output while it runs")
    func runToCompletionDrainsOutput() throws {
        let process = Self.process("echo hello")
        let pipe = Pipe()
        process.standardOutput = pipe
        var data = Data()

        let status = try runToCompletion(process) {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
        }

        #expect(status == 0)
        #expect(String(decoding: data, as: UTF8.self) == "hello\n")
    }

    private static func process(_ script: String) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        return process
    }

    private static func shell(_ script: String) -> ChildProcess {
        ChildProcess(
            label: "sh",
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script],
            currentDirectory: FileManager.default.temporaryDirectory
        )
    }
}

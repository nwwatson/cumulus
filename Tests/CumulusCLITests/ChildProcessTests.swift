import CumulusTestSubprocess
import Foundation
import Synchronization
import Testing

@testable import cumulus_cli

@Suite("child process", .timeLimit(.minutes(1)))
struct ChildProcessTests {
    @Test("stop terminates a cooperative child and waits")
    func stopTerminatesACooperativeChild() async throws {
        let child = Self.shell(#"trap "exit 3" TERM; while true; do sleep 0.1; done"#)
        // `stop` blocks until the child exits, so the sequence runs off the
        // cooperative pool (#379); the expectations stay on the test's task.
        let (wasRunning, statuses) = try await onBlockingThread {
            let statuses = Mutex<[Int32]>([])
            try child.start { status in statuses.withLock { $0.append(status) } }
            let wasRunning = child.isRunning
            // Let the shell install its trap before the SIGTERM arrives.
            Thread.sleep(forTimeInterval: 0.3)

            child.stop(gracePeriod: .seconds(5))
            return (wasRunning, statuses.withLock { $0 })
        }

        #expect(wasRunning)
        #expect(!child.isRunning)
        #expect(statuses == [3])
    }

    @Test("stop escalates to SIGKILL after the grace period")
    func stopEscalatesToSIGKILL() async throws {
        let child = Self.shell(#"trap "" TERM; while true; do sleep 0.1; done"#)
        // Off the cooperative pool (#379); the clock times `stop` alone, not
        // the thread's start-up.
        let elapsed = try await onBlockingThread {
            try child.start { _ in }
            // Let the shell install its trap before the SIGTERM arrives.
            Thread.sleep(forTimeInterval: 0.3)

            let clock = ContinuousClock()
            return clock.measure { child.stop(gracePeriod: .milliseconds(300)) }
        }

        #expect(!child.isRunning)
        #expect(child.terminationReason == .uncaughtSignal)
        #expect(elapsed < .seconds(3))
    }

    @Test("stop is idempotent")
    func stopIsIdempotent() async throws {
        let child = Self.shell("while true; do sleep 0.1; done")
        // Off the cooperative pool (#379); the clock times the second `stop`
        // alone, not the thread's start-up.
        let (elapsed, exits) = try await onBlockingThread {
            let statuses = Mutex<[Int32]>([])
            try child.start { status in statuses.withLock { $0.append(status) } }

            child.stop(gracePeriod: .seconds(5))
            let clock = ContinuousClock()
            let elapsed = clock.measure { child.stop(gracePeriod: .seconds(5)) }
            return (elapsed, statuses.withLock { $0.count })
        }

        #expect(!child.isRunning)
        #expect(elapsed < .milliseconds(100))
        #expect(exits == 1)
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

    static func shell(_ script: String) -> ChildProcess {
        ChildProcess(
            label: "sh",
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script],
            currentDirectory: FileManager.default.temporaryDirectory
        )
    }
}

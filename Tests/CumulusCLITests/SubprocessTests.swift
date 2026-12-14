import CumulusTestSubprocess
import Foundation
import Testing

@testable import cumulus_cli

@Suite("subprocess", .timeLimit(.minutes(1)))
struct SubprocessTests {
    @Test("runToCompletion returns the status without hanging")
    func runToCompletionReturnsTheStatus() async throws {
        // `Process.waitUntilExit()` on its own never returns on Linux; this
        // is the regression test for the wait `Builder` uses instead. The
        // wait blocks, so it runs off the cooperative pool (#379).
        let statuses = try await onBlockingThread {
            [try runToCompletion(Self.process("exit 5")), try runToCompletion(Self.process("exit 0"))]
        }
        #expect(statuses == [5, 0])
    }

    @Test("runToCompletion drains the child's output while it runs")
    func runToCompletionDrainsOutput() async throws {
        // `Process` is not `Sendable`, so it is built on the blocking thread.
        let (status, data) = try await onBlockingThread {
            let process = Self.process("echo hello")
            let pipe = Pipe()
            process.standardOutput = pipe
            var data = Data()
            let status = try runToCompletion(process) {
                data = pipe.fileHandleForReading.readDataToEndOfFile()
            }
            return (status, data)
        }

        #expect(status == 0)
        #expect(String(decoding: data, as: UTF8.self) == "hello\n")
    }

    @Test("runToCompletion waits for a child that outlives the drain")
    func runToCompletionWaitsForAChildThatOutlivesTheDrain() async throws {
        // The child is still running when `whileRunning` starts draining,
        // and the pipe closes only at exit — the shape the probe showed
        // hanging under a drain-then-wait sequence even when a quick child
        // sometimes slipped through (docs/plans/issue-56.md).
        let (status, data) = try await onBlockingThread {
            let process = Self.process("sleep 0.3; echo late; exit 3")
            let pipe = Pipe()
            process.standardOutput = pipe
            var data = Data()
            let status = try runToCompletion(process) {
                data = pipe.fileHandleForReading.readDataToEndOfFile()
            }
            return (status, data)
        }

        #expect(status == 3)
        #expect(String(decoding: data, as: UTF8.self) == "late\n")
    }

    private static func process(_ script: String) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        return process
    }
}
